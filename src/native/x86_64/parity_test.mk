# Read the canonical .cases source once, including optional prefixes.
# Both the audit matrix and isolated I/O replay use this reader.
EXTRACT_PARITY_CASE = \
    : >"$$dir/stderr_has"; : >"$$dir/args"; : >"$$dir/expected"; \
    awk -v name="$$name" -v d="$$dir" -F ' [|] ' '\
        /^=== / { capture=0; prefix=""; \
            if ($$1 ~ /^=== prefix: /) prefix=substr($$1,13); \
            if ($$1=="=== case: " name) { capture=1; found++; \
                for(i=2;i<=NF;i++) { \
                    if ($$i~/^file: /) { f=substr($$i,7); while ((getline line < f)>0) print line; close(f) } \
                    if ($$i~/^prefix: /) printf "%s",p[substr($$i,9)]; \
                    if ($$i~/^expect: /) { expected=substr($$i,9); has_expected=1 } \
                    if ($$i=="raw: 1") raw=1; \
                    if ($$i~/^rc: /) rc=substr($$i,5); \
                    if ($$i~/^args: /) print substr($$i,7) > (d "/args"); \
                    if ($$i~/^stderr_has: /) print substr($$i,13) > (d "/stderr_has"); \
                } \
            } next \
        } \
        prefix!="" { p[prefix]=p[prefix] $$0 "\n" } capture { printf "%s%s",sep,$$0; sep="\n" } \
        END { if (found!=1) exit 1; print rc+0 > (d "/rc"); \
              if (has_expected) printf "%s%s",expected,(raw?"":"\n") > (d "/expected") }' "tests/cases/$$suite" >"$$src"

PREPARE_PARITY_CASE = \
    src="$$dir/source.r"; \
    if test "$$suite" = checks.r; then \
        src="tests/rush/$$name"; \
        : >"$$dir/stderr_has"; : >"$$dir/args"; echo 0 >"$$dir/rc"; \
        if test "$$flags" = --code-mode; then \
            export RUSH_CODE_INPUT='{"user":"alex","limit":42}' RUSH_TOOL_MOCK='{"status":"ok","count":7}'; \
            echo '{"ok":true,"result":1337}' >"$$dir/expected"; \
        else echo 1337 >"$$dir/expected"; fi; \
    else \
        $(EXTRACT_PARITY_CASE); \
    fi

LINK_PARITY_IMAGE = \
    "$<" --emit-asm $$flags "$$src" >"$$dir/out.s"; \
    "$<" --emit-asm $$flags "$$src" >"$$dir/again.s"; cmp "$$dir/out.s" "$$dir/again.s"; \
    $(XCC) "$$dir/out.s" $(BUILD)/aot_main.o $(BUILD)/librush_asm.a -o "$$dir/program"

# The default gate checks acceptance. The longer replay also verifies the
# reviewed source hash before running the recorded JIT and AOT programs.
# After editing a recorded test, `make ARCH=x86_64 test-parity-files
# ACCEPT_SOURCES=1` runs all of them and stores the new hashes if they pass.
ACCEPT_SOURCES ?= 0
.PHONY: test-parity test-parity-exec test-parity-files test-kernel-parity
test-all: test-parity
test-parity test-parity-exec test-parity-files test-kernel-parity: $(BUILD)/rush docs/audit/rush/x86_64-parity.tsv $(BUILD)/aot_main.o $(BUILD)/librush_asm.a
	@set -efu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	awk -F '\t' 'NR>1 { print $$1 "|" $$2 "|" $$4 "|" $$5 "|" $$6 "|" $$9 "|" $$10 }' docs/audit/rush/x86_64-parity.tsv >"$$dir/list"; \
	ok=0; total=0; jit=0; aot=0; \
	while IFS='|' read -r suite name flags mode sha old run; do \
	    if test "$@" = test-parity-files && test "$$suite" != checks.r; then continue; fi; \
	    if test "$@" = test-kernel-parity && test "$$suite" != native_kernels.cases; then continue; fi; \
	    $(PREPARE_PARITY_CASE); \
	    test -s "$$src"; test "$$flags" != - || flags=; \
	    if test "$$mode" = eval; then set -- -e "$$(cat "$$src")"; else set -- "$$src"; fi; \
	    rc=0; "$<" --check $$flags "$$@" </dev/null >"$$dir/out" 2>"$$dir/error" || rc=$$?; \
	    total=$$((total+1)); \
	    if test "$$rc" = 0; then ok=$$((ok+1)); \
	    elif test "$$old" = 0 || test "$$rc" != 1; then \
	        echo "Unexpected rejection $$suite $$name ($$rc)"; cat "$$dir/error"; exit 1; \
	    fi; \
	    test "$@" != test-parity || continue; \
	    case "$$run" in jit|jit+aot) ;; *) echo "Unverified $$name"; exit 1;; esac; \
	    printf '%s  %s\n' "$$sha" "$$src" | shasum -a 256 -c -s || { \
	        test "$(ACCEPT_SOURCES)" = 1 || { echo "Source changed in $$suite $$name: see ACCEPT_SOURCES in $(XDIR)/parity_test.mk"; exit 1; }; \
	        printf '%s\t%s\t%s\n' "$$suite" "$$name" "$$(shasum -a 256 <"$$src" | cut -d' ' -f1)" >>"$$dir/accepted"; }; \
	    if test -s "$$dir/args"; then set -- "$$@" -- $$(cat "$$dir/args"); fi; \
	    rc=0; "$<" $$flags "$$@" </dev/null >"$$dir/out" 2>"$$dir/error" || rc=$$?; \
	    if test "$$rc" != "$$(cat "$$dir/rc")" || ! cmp -s "$$dir/expected" "$$dir/out"; then \
	        echo "Unexpected JIT result $$suite $$name ($$rc)"; cat "$$dir/out" "$$dir/error"; exit 1; \
	    fi; \
	    while IFS= read -r line; do grep -qF -- "$$line" "$$dir/error" || { echo "Missing diagnostic $$name"; exit 1; }; done <"$$dir/stderr_has"; \
	    if test "$@" = test-kernel-parity; then \
	        "$(ARM_REF)" $$flags "$$@" </dev/null >"$$dir/arm" 2>"$$dir/arm.err"; \
	        cmp "$$dir/arm" "$$dir/out" && cmp "$$dir/arm.err" "$$dir/error" || { echo "ARM64 mismatch $$name"; exit 1; }; \
	    fi; \
	    jit=$$((jit+1)); \
	    $(LINK_PARITY_IMAGE); \
	    set -- $$(cat "$$dir/args"); ar=0; PATH=/nonexistent "$$dir/program" "$$@" </dev/null >"$$dir/aot" 2>"$$dir/err" || ar=$$?; \
	    if test "$$suite/$$name" = io_snippets.cases/io_source_empty; then \
	        samedir=$$(cd "$$dir" && pwd -P); printf '%s' "$$samedir/program" | wc -c | awk '{print $$1}' >"$$dir/out"; \
	    fi; \
	    if test "$$ar" != "$$rc" || ! cmp -s "$$dir/out" "$$dir/aot" || ! cmp -s "$$dir/error" "$$dir/err"; then \
	        echo "JIT and AOT disagree in $$suite $$name"; exit 1; \
	    fi; aot=$$((aot+1)); if test "$$flags" = --code-mode; then unset RUSH_CODE_INPUT RUSH_TOOL_MOCK; fi; \
	done <"$$dir/list"; test "$$total" -gt 0; \
	if test "$@" = test-kernel-parity; then test "$$total" -ge 17; fi; \
	if test "$@" != test-parity; then test "$$jit" = "$$total"; test "$$aot" = "$$total"; echo "Native x86_64 verified $$jit JIT and $$aot AOT results"; fi; \
	if test -s "$$dir/accepted"; then \
	    awk -F '\t' -v OFS='\t' 'NR==FNR { sum[$$1 FS $$2]=$$3; next } ($$1 FS $$2) in sum { $$6=sum[$$1 FS $$2] } { print }' \
	        "$$dir/accepted" docs/audit/rush/x86_64-parity.tsv >"$$dir/table"; \
	    cp "$$dir/table" docs/audit/rush/x86_64-parity.tsv; cut -f1,2 "$$dir/accepted" | sed 's/^/Accepted /'; \
	fi; \
	echo "Native x86_64 --check accepted $$ok/$$total positive cases including standalone checks"

.PHONY: test-workspace
test-all: test-workspace
test-workspace: $(BUILD)/rush
	@set -eu; for n in 63 64 65 1023 1024 1025; do \
	    for expr in 'let a=41;let i=1;a+i' 'let a=4_2.0;int(a)' 'use math;int(vec2(3,4).length())+37' '/*use*/let a=41;a+1'; do \
	        src=$$(printf "%-$${n}s" "$$expr"); \
	        test "$$("$<" -e "$$src")" = 42; \
	        "$<" --check -e "$$src"; "$<" --emit-asm -e "$$src" >/dev/null; \
	    done; \
	done
	@set -eu; for n in 0 1 7 8 15 16 17 31 32 33; do \
	    src=$$(printf '%*s%s' "$$n" '' 'comptime fn value(X){$$X}value!(42)'); \
	    test "$$("$<" -e "$$src")" = 42; \
	done; \
	src=$$(awk 'BEGIN { printf "comptime fn pad(){%4096s}", ""; for(i=0;i<1023;i++) printf "pad!()" }'); \
	test "$$("$<" -e "$${src}42")" = 42; \
	rc=0; "$<" --check -e "$${src}pad!()42" 2>/dev/null || rc=$$?; test "$$rc" = 1

# Side effects stay outside the ordinary source-hash replay. Limit the
# environment, cwd and temporary files to one fresh directory per case.
PARITY_IO_CASES := io_status_utf8 io_run_true realpath_missing env_missing spawn_env_isolated spawn_cat_duplex tcp_loopback_v4 tcp_loopback_v6
.PHONY: test-parity-io
test-all: test-parity-io
test-parity-io: $(BUILD)/rush $(BUILD)/aot_main.o $(BUILD)/librush_asm.a tests/cases/aot.cases tests/cases/io_snippets.cases
	@set -efu; root=$$(mktemp -d); trap 'rm -rf "$$root"' EXIT; \
	rush="$(abspath $<)"; \
	run_io_case() { \
	    rc=0; (cd "$$dir" && env -i PATH=/usr/bin:/bin HOME="$$dir" TMPDIR="$$dir" "$$@") \
	        </dev/null >"$$dir/out" 2>"$$dir/error" || rc=$$?; \
	    if test "$$rc" != "$$(cat "$$dir/rc")" || ! cmp -s "$$dir/expected" "$$dir/out" || test -s "$$dir/error"; then \
	        echo "Unexpected $$mode result $$name ($$rc)"; cat "$$dir/out" "$$dir/error"; exit 1; \
	    fi; \
	    if test "$$name" = io_status_utf8; then test -f "$$dir/created"; unlink "$$dir/created"; fi; \
	}; \
	for name in $(PARITY_IO_CASES); do \
	    dir="$$root/$$name"; mkdir "$$dir"; src="$$dir/source.r"; \
	    suite=io_snippets.cases; flags=--io; \
	    if test "$$name" = io_status_utf8; then suite=aot.cases; flags='--io --status'; fi; \
	    $(EXTRACT_PARITY_CASE); test -s "$$src"; test -s "$$dir/expected"; \
	    "$$rush" --check $$flags "$$src"; \
	    $(LINK_PARITY_IMAGE); test ! -e "$$dir/created"; \
	    set -- $$(cat "$$dir/args"); mode=JIT; \
	    if test "$$name" = io_status_utf8; then \
	        set -- "$$dir/created" "$$2"; \
	        run_io_case "$$rush" --timeout-ms 6000 $$flags "$$src" -- "$$@"; \
	    else \
	        run_io_case "$$rush" --timeout-ms 6000 $$flags -e "$$(cat "$$src")" -- "$$@"; \
	    fi; \
	    mode=AOT; run_io_case "$$dir/program" "$$@"; \
	done; \
	echo "Native x86_64 passed $(words $(PARITY_IO_CASES)) isolated I/O cases in JIT and AOT"

# Inspection must use the checked declarations and must not execute main.
.PHONY: test-inspect
test-all: test-inspect
test-inspect: $(BUILD)/rush tests/cases/trace_reflect.cases
	@set -efu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	suite=trace_reflect.cases; name=inspect_json; src="$$dir/source.r"; \
	$(EXTRACT_PARITY_CASE); \
	test "$$("$<" --inspect-json "$$src")" = '{"structs":[{"name":"Metric","fields":["name","count","total_ns"]}],"functions":[{"name":"compute","async":false},{"name":"fetch_async","async":true}]}'; \
	test "$$("$<" --inspect-json -e 'use math;1/0')" = '{"structs":[],"functions":[]}'; \
	test "$$("$<" --inspect-json -e 'fn f(n){return n};f(2);f(2.5)')" = '{"structs":[],"functions":[{"name":"f","async":false}]}'; \
	rc=0; "$<" --inspect-json -e 'let n=' >"$$dir/out" 2>"$$dir/error" || rc=$$?; \
	test "$$rc" = 1; test ! -s "$$dir/out"; test -s "$$dir/error"

# A command-line error is not a compiler rejection. Use the same source
# reader as positive replay and never execute negative fixtures.
NEGATIVE_SOURCES := $(filter-out tests/cases/native_% tests/cases/x64.cases tests/cases/arm64.cases,$(wildcard tests/cases/*.cases))
NEGATIVE_PARITY_CASES = \
    awk -F ' [|] ' '/^=== case: / { \
        mode=flags=code=line=""; input="file"; \
        for(i=2;i<=NF;i++) { \
            if ($$i~/^mode: /) mode=substr($$i,7); \
            if ($$i~/^flags: /) flags=substr($$i,8); \
            if ($$i=="eval: 1") input="eval"; \
            if ($$i~/^code: /) code=substr($$i,7); \
            if ($$i~/^line: /) line=substr($$i,7); \
        } \
        if (mode~/^(fail_check|fail_both|fail_emit|diag)$$/) { \
            if (mode=="diag") { flags="--error-format json"; input="eval" } \
            split(FILENAME,p,"/"); print p[3] "|" substr($$1,11) "|" flags "|" input "|-|" mode "|" code "|" line \
        } \
    }' $(NEGATIVE_SOURCES)

.PHONY: test-parity-negative
test-all: test-parity-negative
test-parity-negative: $(BUILD)/rush $(NEGATIVE_SOURCES)
	@set -efu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	$(NEGATIVE_PARITY_CASES) >"$$dir/list"; \
	src="$$dir/source.r"; checked=0; rejected=0; diag=0; \
	while IFS='|' read -r suite name flags input sha mode code line; do \
	    $(EXTRACT_PARITY_CASE); \
	    actions=--check; \
	    case "$$mode" in \
	        diag) diag=$$((diag+1)); \
	              printf '"code":"%s"\n"line":%s,\n' "$$code" "$$line" >>"$$dir/stderr_has";; \
	        fail_both) actions='--check --emit-asm';; \
	        fail_emit) actions=--emit-asm;; \
	    esac; \
	    if test "$$input" = eval; then set -- -e "$$(cat "$$src")"; else set -- "$$src"; fi; \
	    for action in $$actions; do \
	        rc=0; "$<" $$flags "$$action" "$$@" </dev/null >"$$dir/out" 2>"$$dir/error" || rc=$$?; \
	        if test "$$rc" != 1 || test -s "$$dir/out" || ! test -s "$$dir/error" || grep -q '^rush \[' "$$dir/error"; then \
	            echo "Expected rejection in $$suite $$name $$action ($$rc)"; cat "$$dir/error"; exit 1; \
	        fi; \
	        while IFS= read -r msg; do \
	            grep -qF -- "$$msg" "$$dir/error" || { echo "Missing $$msg in $$suite $$name $$action"; cat "$$dir/error"; exit 1; }; \
	        done <"$$dir/stderr_has"; \
	    done; \
	    case "$$mode" in fail_check|fail_both) checked=$$((checked+1));; esac; \
	    case "$$mode" in fail_emit|fail_both) rejected=$$((rejected+1));; esac; \
	done <"$$dir/list"; test "$$checked" -ge 482; test "$$rejected" -ge 359; test "$$diag" -ge 30; \
	echo "Native x86_64: $$checked check rejections, $$rejected emission rejections, $$diag diagnostics"

# Large packages exercise each table independently. Check the last valid
# row and the following rejected row, then a diagnostic above offset 2 MiB.
.PHONY: test-workspace-limits
test-all: test-workspace-limits
test-workspace-limits: $(BUILD)/rush
	@set -eu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	check_limit() { \
	    test "$$("$<" "$$dir/valid.r")" = 42; \
	    rc=0; "$<" --check "$$dir/invalid.r" 2>/dev/null || rc=$$?; test "$$rc" = 1; \
	}; \
	for mode in valid invalid; do \
	    extra=0; test "$$mode" = valid || extra=1; \
	    awk -v n="$$((127+extra))" 'BEGIN { for(i=0;i<n;i++) v=v "a"; print "let " v "=42;" v }' >"$$dir/$$mode.r"; \
	done; check_limit; \
	for mode in valid invalid; do \
	    extra=0; test "$$mode" = valid || extra=1; \
	    awk -v n="$$((2048+extra))" 'BEGIN { for(i=0;i<n;i++) printf "fn f%d(){return 42}",i; printf "f%d()\n",n-1 }' >"$$dir/$$mode.r"; \
	done; check_limit; \
	for mode in valid invalid; do \
	    extra=0; test "$$mode" = valid || extra=1; \
	    awk -v n="$$((8192+extra))" 'BEGIN { for(i=0;i<n;i+=64){printf "fn f%d(){",i; for(j=i+1;j<i+64 && j<n;j++) printf "let v%d=1;",j; print "return 42}"} print "f0()" }' >"$$dir/$$mode.r"; \
	done; check_limit; \
	awk 'BEGIN {for(i=0;i<1023;i++) printf "%4096s","";printf "%4096s","42"}' >"$$dir/valid.r"; \
	{ cat "$$dir/valid.r"; echo; } >"$$dir/invalid.r"; check_limit; \
	awk 'BEGIN {for(i=0;i<512;i++) printf "%4096s","";print "\nlet v=42;missing"}' >"$$dir/invalid.r"; \
	rc=0; "$<" --check "$$dir/invalid.r" 2>"$$dir/err" || rc=$$?; test "$$rc" = 1; \
	grep -qF '(line 2, column 10), source byte 2097162' "$$dir/err"
test-kernel-parity: arm64-reference
