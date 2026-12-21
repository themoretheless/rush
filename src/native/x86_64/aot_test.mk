# Reuse ARM64 source and expected values. The standalone image must run
# without a compiler on PATH or an executable-memory dependency.
.PHONY: test-aot test-code-mode
test-all: test-aot test-code-mode test-regions test-threads
AOT_SOURCES := tests/cases/aot.cases tests/cases/impl_ops_collections.cases tests/cases/region.cases tests/cases/io_snippets.cases
AOT_SOURCES += tests/cases/diagnostics.cases tests/cases/std_diag.cases tests/cases/const.cases tests/cases/concurrency_mut.cases
AOT_SOURCES += tests/cases/traits_dyn.cases tests/cases/generics.cases tests/cases/trace_reflect.cases
AOT_SOURCES += tests/cases/native_diagnostics.cases tests/cases/native_region_scope.cases
AOT_CASES := mul float_fn fib30 async_spawn spawn_in_fn par_sum bitwise_str_slice_loop f32_matmul_slice ml_kernels bytesbuf_utf8_jit_aot testable_priv_update assert_dbg signed_div_mod_edges default_params ip_bytes div_mod_pow2_literal assign_keeps_the_declared_type
AOT_CASES += $(shell awk '/^=== case: .*mode: jit_aot/ {print $$3}' tests/cases/impl_ops_collections.cases tests/cases/traits_dyn.cases)
AOT_CASES += region_basic region_hot_loop region_early_exit dual_mut_ok region_str_and_slice lease_nested region_stress
AOT_CASES += d101_declared_scope_let_of_another_type d105_declared_lambda_in_branch d111_declared_lambda_own_local d112_declared_lambda_captures_declared
AOT_CASES += region_multithreaded scope_borrow_spawn par_for_borrow_loop atomics_lse par_chunks_mut_all mutex_shared_writers vis_ok_normal sd_legacy_num
AOT_CASES += let_io_readonly rust_ownership_and_sync
AOT_CASES += reflect_all deep_let_readonly io_template_generic ranges_match_par region_ranges
AOT_CASES += rx_trace_frames rx_trace_offsets rx_trace_worker region_helper_repeat lock_helper_capture lock_copy_readonly
AOT_CASES += lock_record_private_slice lock_nullable_chain lock_nested_copy_out lock_same_type_independent region_constructor_binding region_local_reference_rebind loop_discard_mixed_assignments
AOT_CASES += rx_scratch_loop rx_scratch_keep_result rx_scratch_keep_owner rx_scratch_keep_callback
AOT_CASES += readonly_struct_array_mutex_writers lock_helper_same_name lock_typed_array

test-aot: $(BUILD)/rush $(BUILD)/aot_main.o $(BUILD)/librush_asm.a test-parity-files
	@set -eu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	extract_case() { \
	    awk -v n="$$1" '/^=== / { active=($$3==n); next } active' $(AOT_SOURCES) >"$$dir/source.r"; \
	    test -s "$$dir/source.r"; \
	}; \
	link_image() { \
	    "$<" --emit-asm "$$@" "$$dir/source.r" >"$$dir/main.s"; \
	    "$<" --emit-asm "$$@" "$$dir/source.r" >"$$dir/repeat.s"; \
	    cmp "$$dir/main.s" "$$dir/repeat.s"; \
	    $(XCC) "$$dir/main.s" $(BUILD)/aot_main.o $(BUILD)/librush_asm.a -o "$$dir/program"; \
	    nm "$$dir/program" >"$$dir/symbols"; \
	    if grep -E ' _(rx_(compile|lex)|rush_asm_compile|mprotect)$$' "$$dir/symbols"; then exit 1; fi; \
	}; \
	for name in $(AOT_CASES); do \
	    extract_case "$$name"; \
	    flags=$$(awk -F ' [|] ' -v name="$$name" '$$1=="=== case: " name { for (i=2;i<=NF;i++) if ($$i~/^flags: /) print substr($$i,8) }' $(AOT_SOURCES)); \
	    expected=$$(awk -v n="$$name" '/^=== case:/ && $$3==n {print $$NF}' $(AOT_SOURCES)); \
	    test "$$("$<" $$flags "$$dir/source.r")" = "$$expected" || { echo "Failed JIT $$name"; exit 1; }; \
	    link_image $$flags; \
	    test "$$(PATH=/nonexistent "$$dir/program")" = "$$expected" || { echo "Failed AOT $$name"; exit 1; }; \
	done; \
	printf '%s\n' 'let s="ёж"' 'dbg(s+"!")' >"$$dir/source.r"; \
	printf '%s\n' '[line 2] s+"!" = "ёж!"' >"$$dir/expected"; \
	test "$$("$<" "$$dir/source.r" 2>"$$dir/error")" = 'ёж!'; \
	cmp "$$dir/expected" "$$dir/error"; \
	link_image; test "$$("$$dir/program" 2>"$$dir/error")" = 'ёж!'; \
	cmp "$$dir/expected" "$$dir/error"; \
	printf '%s\n' '"status is integer only"' >"$$dir/source.r"; \
	rc=0; "$<" --status "$$dir/source.r" >"$$dir/out" || rc=$$?; \
	test "$$rc" = 1; test ! -s "$$dir/out"; \
	link_image --status; rc=0; "$$dir/program" >"$$dir/out" || rc=$$?; \
	test "$$rc" = 1; test ! -s "$$dir/out"; \
	printf '%s\n' '/* heading */' 'assert_eq(1_000.5, 2)' >"$$dir/source.r"; \
	link_image; rc=0; "$$dir/program" >"$$dir/out" 2>"$$dir/error" || rc=$$?; \
	test "$$rc" = 1; test ! -s "$$dir/out"; \
	printf '%s\n' 'assertion failed at line 2: 1_000.5, 2' '  left:  1000.5' '  right: 2' >"$$dir/expected"; \
	cmp "$$dir/expected" "$$dir/error"; \
	extract_case io_status_utf8; link_image --io --status; \
	test ! -e "$$dir/created"; rc=0; \
	"$$dir/program" "$$dir/created" -- >"$$dir/out" || rc=$$?; \
	test "$$rc" = 14; test -f "$$dir/created"; \
	printf '%s' 'ёж %x; .globl _main' >"$$dir/expected"; cmp "$$dir/expected" "$$dir/out"; \
	extract_case status_neg_one; link_image --status; rc=0; \
	"$$dir/program" >"$$dir/out" || rc=$$?; test "$$rc" = 1; test ! -s "$$dir/out"; \
	for name in emit_reject_io_argc emit_reject_syntax; do \
	    extract_case "$$name"; rc=0; \
	    "$<" --emit-asm "$$dir/source.r" >"$$dir/out" 2>/dev/null || rc=$$?; \
	    test "$$rc" = 1; test ! -s "$$dir/out"; \
	done; \
	awk 'BEGIN { print "fn wide(n) {mut total=0\nif n {for j in irange(0,n) {"; \
	    for(i=0;i<50000;i++) print "total+=1"; \
	    print "}}\nreturn total}\nfn run(n) {return n || wide(0)}\nrun(1)+wide(0)+wide(2)" }' >"$$dir/source.r"; \
	test "$$("$<" "$$dir/source.r")" = 100001; \
	link_image; test "$$("$$dir/program")" = 100001; \
	echo "Native x86_64 AOT passed $(words $(AOT_CASES)) shared value cases, 16 standalone files, UTF-8 I/O, status and rejection checks"

test-code-mode: $(BUILD)/rush
	@set -eu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	test "$$("$<" --code-mode -e '42')" = '{"ok":true,"result":42}'; \
	test "$$("$<" --code-mode -e '1.25')" = '{"ok":true,"result":1.25}'; \
	test "$$(RUSH_CODE_INPUT=$$(printf 'ёж\n"x') "$<" --code-mode -e 'tool_input()+"!"')" = '{"ok":true,"result":"ёж\u000a\"x!"}'; \
	test "$$(RUSH_CODE_INPUT='{"user":"alex","limit":42}' RUSH_TOOL_MOCK='{"status":"ok","count":7}' "$<" --code-mode tests/rush/code_mode_checks.r)" = '{"ok":true,"result":1337}'; \
	for opts in '--io --code-mode' '--code-mode --io' '--check --emit-asm' '--timeout-ms -2' '--timeout-ms 2147483648'; do \
	    rc=0; "$<" $$opts -e 'io_argc()' >"$$dir/out" 2>/dev/null || rc=$$?; \
	    test "$$rc" = 1; test ! -s "$$dir/out"; \
	done; \
	rc=0; "$<" --code-mode --timeout-ms 40 -e 'mut i=0; while i<500000000 {i+=1};i' >"$$dir/out" 2>"$$dir/error" || rc=$$?; \
	test "$$rc" = 124; test ! -s "$$dir/out"; test "$$(cat "$$dir/error")" = '{"ok":false,"error":"timeout"}'

.PHONY: test-regions test-threads
REJECT_SOURCES := tests/cases/region.cases tests/cases/concurrency_mut.cases tests/cases/traits_dyn.cases tests/cases/generics.cases
test-regions: $(BUILD)/rush
	@set -eu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	reject() { \
	    for mode in --check --emit-asm; do \
	        rc=0; "$<" "$$mode" "$$dir/source.r" >"$$dir/out" 2>/dev/null || rc=$$?; \
	        test "$$rc" = 1 && test ! -s "$$dir/out" || { echo "Expected rejection $$name $$mode"; exit 1; }; \
	    done; \
	}; \
	for name in $$(awk '/^=== case: .*mode: fail_both/ {print $$3}' $(REJECT_SOURCES)); do \
	    awk -v n="$$name" '/^=== / { active=($$3==n); next } active' $(REJECT_SOURCES) >"$$dir/source.r"; \
	    test -s "$$dir/source.r"; reject; \
	done; \
	for name in $$(awk '/^=== case: (used|lease|release|region|reset)_/ {print $$3}' tests/cases/io_snippets.cases); do \
	    awk -v n="$$name" '/^=== / { active=($$3==n); next } active' tests/cases/io_snippets.cases >"$$dir/source.r"; \
	    test -s "$$dir/source.r"; \
	    if test "$$name" = region_gate; then reject; continue; fi; \
	    expected=$$(awk -v n="$$name" '/^=== case:/ && $$3==n {print $$NF}' tests/cases/io_snippets.cases); \
	    test "$$("$<" --io --timeout-ms 5000 "$$dir/source.r")" = "$$expected" || { echo "Failed $$name"; exit 1; }; \
	done

test-threads: $(BUILD)/rush
	@set -eu; for n in 1 3 128; do \
	    test "$$("$<" --threads "$$n" -e 'range_iter(0,10000) | map(x=>2*x+1) | par_sum()')" = 100000000; \
	done; \
	for n in 0 -1 129; do \
	    rc=0; "$<" --threads "$$n" -e '1' >/dev/null 2>&1 || rc=$$?; test "$$rc" = 1; \
	done
