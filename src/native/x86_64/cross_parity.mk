# Strict cross-host qualification needs an independent native ARM64 CLI.
# The reference is never used to build or run the Intel compiler.
ARM_REF ?= build/rush
# Refresh the default CLI with its own dependency graph. An explicit
# ARM_REF is a prebuilt reference and must never be overwritten.
.PHONY: arm64-reference test-cross-parity
ifeq ($(shell sysctl -n hw.optional.arm64 2>/dev/null),1)
test-systems: test-cross-parity
endif
ifneq ($(filter test-cross-parity test-cross-projects arm64-reference test-systems,$(MAKECMDGOALS)),)
ifeq ($(abspath $(ARM_REF)),$(abspath $(BUILD)/rush))
$(error ARM_REF and the x86_64 compiler must use separate paths)
endif
endif
ifeq ($(origin ARM_REF),file)
arm64-reference:
	$(MAKE) --no-print-directory ARCH=arm64 BUILD=build build/rush
else
arm64-reference: $(ARM_REF)
endif

# ARM64 --emit-asm can reject incomplete literals (0x, 0b) silently.
# Always compare stderr byte for byte and require a diagnostic on --check.
test-cross-parity: $(BUILD)/rush arm64-runtime arm64-reference docs/audit/rush/x86_64-parity.tsv $(NEGATIVE_SOURCES)
	@set -efu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	test "$$(lipo -archs "$<")" = x86_64; test "$$(lipo -archs "$(ARM_REF)")" = arm64; \
	unset RUSH_CODE_INPUT RUSH_TOOL_MOCK; \
	fail_case() { \
	    echo "ARM64 mismatch in $$suite/$$name $$action ($$1)" >&2; \
	    head -n 5 "$$dir/ref.err" "$$dir/cross.err" >&2; exit 1; \
	}; \
	compare_case() { \
	    ref_rc=0; "$(ARM_REF)" "$$@" </dev/null >"$$dir/ref.out" 2>"$$dir/ref.err" || ref_rc=$$?; \
	    rc=0; "$<" --target=arm64 "$$@" </dev/null >"$$dir/cross.out" 2>"$$dir/cross.err" || rc=$$?; \
	    test "$$rc" = "$$ref_rc" || fail_case "exit $$rc, expected $$ref_rc"; \
	    cmp "$$dir/ref.out" "$$dir/cross.out" || fail_case stdout; \
	    cmp "$$dir/ref.err" "$$dir/cross.err" || fail_case stderr; \
	}; \
	require_messages() { \
	    while IFS= read -r msg; do \
	        grep -qF -- "$$msg" "$$dir/cross.err" || fail_case "missing $$msg"; \
	    done <"$$dir/stderr_has"; \
	}; \
	awk -F '\t' 'NR>1 { \
	    if (NF!=10 || $$7!=0 || $$9!=0 || seen[$$1,$$2]++) exit 1; \
	    print $$1 "|" $$2 "|" $$4 "|" $$5 "|" $$6 "|positive" \
	}' docs/audit/rush/x86_64-parity.tsv >"$$dir/list"; \
	$(NEGATIVE_PARITY_CASES) >>"$$dir/list"; \
	emitted=0; ran=0; checked=0; rejected=0; diag=0; \
	while IFS='|' read -r suite name flags input sha mode code line; do \
	    $(PREPARE_PARITY_CASE); \
	    if test "$$mode" = positive; then \
	        printf '%s  %s\n' "$$sha" "$$src" | shasum -a 256 -c -s || { echo "Source changed in $$suite $$name"; exit 1; }; \
	    fi; \
	    test "$$flags" != - || flags=; \
	    case "$$input" in eval) set -- -e "$$(cat "$$src")";; file) set -- "$$src";; *) exit 1;; esac; \
	    if test -s "$$dir/args"; then set -- "$$@" -- $$(cat "$$dir/args"); fi; \
	    case "$$mode" in \
	        positive|fail_both) actions='--check --emit-asm';; \
	        fail_emit) actions=--emit-asm;; \
	        fail_check) actions=--check;; \
	        diag) actions=--check; printf '"code":"%s"\n"line":%s,\n' "$$code" "$$line" >>"$$dir/stderr_has";; \
	        *) exit 1;; \
	    esac; \
	    for action in $$actions; do \
	        compare_case "$$action" $$flags "$$@"; \
	        if test "$$mode" != positive; then \
	            test "$$rc" = 1 && test ! -s "$$dir/cross.out" || fail_case rejection; \
	            test "$$action" = --emit-asm || test -s "$$dir/cross.err" || fail_case diagnostic; \
	            if grep -Eq '^(Usage:|rush \[)' "$$dir/cross.err"; then fail_case usage; fi; \
	            require_messages; \
	            if test "$$mode" = diag; then diag=$$((diag+1)); \
	            elif test "$$action" = --check; then checked=$$((checked+1)); \
	            else rejected=$$((rejected+1)); fi; \
	        elif test "$$action" = --check; then \
	            test "$$rc" = 0 && test ! -s "$$dir/cross.out" || fail_case check; \
	        else \
	            test "$$rc" = 0 && grep -qx '_rush_aot_program:' "$$dir/cross.out" || fail_case emission; \
	            emitted=$$((emitted+1)); \
	        fi; \
	    done; \
	    if test "$$mode" = positive; then \
	        action=run; compare_case $$flags "$$@"; \
	        test "$$rc" = "$$(cat "$$dir/rc")" && cmp "$$dir/expected" "$$dir/cross.out" || fail_case execution; \
	        require_messages; \
	        ran=$$((ran+1)); \
	    fi; \
	    if test "$$flags" = --code-mode; then unset RUSH_CODE_INPUT RUSH_TOOL_MOCK; fi; \
	done <"$$dir/list"; \
	test "$$emitted" -ge 294 && test "$$ran" = "$$emitted" || exit 1; \
	test "$$checked" -ge 482 && test "$$rejected" -ge 359 && test "$$diag" -ge 30 || exit 1; \
	echo "ARM64 parity: $$emitted identical images, $$ran executions, $$checked check rejections, $$rejected emission rejections, $$diag diagnostics"

# Compare larger programs and the shared f64/i64 Metal entry point. Build
# without a GPU, but require the real device tests in the system suite.
# native_metal additionally checks the x86-only 256 MiB cap, so compare
# its target-specific result with native ARM and test aliasing separately.
.PHONY: test-cross-projects
test-cross-parity: test-cross-projects
test-cross-projects: $(BUILD)/rush arm64-runtime arm64-reference tools/doctor.r tools/mcp.r $(METAL_CASES)
	@set -efu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	for src in tools/doctor.r tools/mcp.r $(METAL_CASES); do \
	    "$(ARM_REF)" --io --emit-asm "$$src" >"$$dir/ref.s"; \
	    PATH=/nonexistent "$<" --target=arm64 --io --emit-asm "$$src" >"$$dir/output.s"; \
	    cmp "$$dir/ref.s" "$$dir/output.s" || { echo "ARM64 mismatch in $$src"; exit 1; }; \
	    clang -arch arm64 -Wl,-dead_strip "$$dir/output.s" "$(ARM_DIR)/aot_main.o" "$(ARM_DIR)/librush_asm.a" -o "$$dir/test"; \
	    case "$$src" in tests/*) \
	        if test "$(REQUIRE_SYSTEMS)" = 1; then \
	            ref=$$("$(ARM_REF)" --io "$$src"); actual=$$("$$dir/test"); \
	            test "$$actual" = "$$ref" || { echo "$$src expected $$ref, got $$actual"; exit 1; }; \
	            case "$$src" in \
	                tests/rush/native_metal.r) ;; \
	                *) test "$$actual" = 1337;; \
	            esac; \
	        fi;; \
	    esac; \
	done; \
	if test "$(REQUIRE_SYSTEMS)" = 1; then \
	    src='let d=io_mtl_open();let a=io_mtl_buffer(d,16);mut f=io_mtl_view_f64(a);f[0]=3.25;let v=io_mtl_view_i64(a);if v[0]==io_bits(3.25){1337}else{0}'; \
	    test "$$("$<" --target=arm64 --io -e "$$src")" = 1337; \
	fi
