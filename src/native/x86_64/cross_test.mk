# Use the same programs and expected outputs in both directions. Even
# hosts without an ARM execution environment must assemble every object.
.PHONY: test-cross test-disasm
test-all: test-cross test-disasm
test-cross: $(BUILD)/rush tests/cases/x64.cases arm64-runtime
	@set -efu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	suite=x64.cases; src="$$dir/in.r"; accepted=0; rejected=0; ran=0; \
	canrun=$$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0); \
	awk -F ' [|] ' '/^=== case: / {print substr($$1,11) "|" substr($$2,7)}' "tests/cases/$$suite" >"$$dir/list"; \
	while IFS='|' read -r name mode; do \
	    $(EXTRACT_PARITY_CASE); \
	    if test "$$mode" = fail_x64; then \
	        for option in --check --emit-asm; do \
	            rc=0; "$<" --target=arm64 "$$option" "$$src" >"$$dir/out" 2>"$$dir/error" || rc=$$?; \
	            test "$$rc" = 1 && test ! -s "$$dir/out" || { echo "Unexpected ARM64 acceptance $$name"; exit 1; }; \
	        done; rejected=$$((rejected+1)); continue; \
	    fi; \
	    "$<" --target=arm64 --check "$$src"; \
	    "$<" --disasm --check "$$src" >"$$dir/text"; \
	    if grep -q '\.byte' "$$dir/text"; then echo "Unknown instruction in $$name"; exit 1; fi; \
	    for n in 1 2; do "$<" --target=arm64 --emit-asm "$$src" >"$$dir/$$n.s"; done; \
	    cmp "$$dir/1.s" "$$dir/2.s"; \
	    clang -arch arm64 -c "$$dir/1.s" -o "$$dir/arm.o"; \
	    test "$$(lipo -archs "$$dir/arm.o")" = arm64; accepted=$$((accepted+1)); \
	    if test "$$canrun" = 1; then \
	        "$<" --target=arm64 "$$src" </dev/null >"$$dir/out"; \
	        cmp "$$dir/expected" "$$dir/out" || { echo "ARM64 result mismatch $$name"; exit 1; }; \
	        ran=$$((ran+1)); \
	    fi; \
	done <"$$dir/list"; \
	test "$$accepted" -ge 38; test "$$rejected" -ge 13; \
	if test "$$canrun" = 1; then \
	    rc=0; "$<" --target=arm64 --status -e 42 || rc=$$?; test "$$rc" = 42; \
	    rc=0; "$<" --target=arm64 -e '1/0' >"$$dir/out" || rc=$$?; test "$$rc" = 1; test ! -s "$$dir/out"; \
	fi; \
	echo "x86_64 -> ARM64: $$accepted assembled, $$ran executed, $$rejected invalid programs rejected"

test-disasm: $(BUILD)/rush
	@set -eu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	"$<" --disasm --check -e 'fn twice(n){ return n+n };twice(21)' >"$$dir/out"; \
	grep -qx '=== x86_64 JIT Disassembly ===' "$$dir/out"; grep -q 'call 0x' "$$dir/out"; \
	grep -q 'add rax, rcx' "$$dir/out"; \
	test "$$("$<" --disasm -e '40+2' | tail -1)" = 42; \
	for args in '--target=arm64 --disasm' '--emit-asm --disasm' '--debug --disasm' '--target=arm64 --inspect-json' '--target=arm64 --debug'; do \
	    rc=0; "$<" $$args -e 1 >/dev/null 2>&1 || rc=$$?; test "$$rc" = 1; \
	done
	@set -eu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	suite=loops.cases; src="$$dir/in.r"; \
	awk '/^=== case: .* mode: disasm / { print $$3 }' "tests/cases/$$suite" >"$$dir/list"; \
	test "$$(wc -l <"$$dir/list")" -ge 6; \
	while read -r name; do \
	    $(EXTRACT_PARITY_CASE); \
	    "$<" --disasm --check "$$src" >"$$dir/out"; \
	    grep -q 'ret$$' "$$dir/out"; grep -Eq 'j[a-z]+ 0x' "$$dir/out"; \
	    if grep -q '\.byte' "$$dir/out"; then echo "Unknown instruction in $$name"; exit 1; fi; \
	done <"$$dir/list"; \
	"$<" --disasm --check -e 'mut a=i64_buf(2);a[0]=42;a[0]' >"$$dir/out"; \
	grep -Fq 'lea rcx, [rax+rdx*8+8]' "$$dir/out"; \
	grep -Fq 'qword ptr [r9-' "$$dir/out"

.PHONY: test-cross-limits
test-all: test-cross-limits
test-cross-limits: $(BUILD)/rush arm64-runtime
	@set -eu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	src='mut n=0;for i in 9223372036854775806..=9223372036854775807 {n+=21};n'; \
	"$<" --target=arm64 --check -e "$$src"; \
	wide='fn sum(a,b,c,d,e,f,g,h){return a+b+c+d+e+f+g+h};sum(1,2,3,4,5,6,7,14)'; \
	"$<" --target=arm64 --check -e "$$wide"; \
	for code in 'mut b=i64_buf(1);b[0]=42;b[0]' 'let t=spawn {42};await t' 'asm("negq %rax", asm("decq %rax", -41))'; do \
	    "$<" --target=arm64 --check --io -e "$$code"; \
	    "$<" --target=arm64 --emit-asm --io -e "$$code" >"$$dir/ok.s"; \
	    clang -arch arm64 -c "$$dir/ok.s" -o "$$dir/ok.o"; \
	    if test "$$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = 1; then \
	        test "$$("$<" --target=arm64 --io -e "$$code")" = 42; \
	    fi; \
	done; \
	for code in 'fn f(a,b,c,d,e,f,g,h,i){return i};f(1,2,3,4,5,6,7,8,9)' \
	    'let b=i64_buf(1);b[0]=1;b[0]' 'asm("incq %raxx", 1)'; do \
	    rc=0; "$<" --target=arm64 --emit-asm -e "$$code" >"$$dir/out" 2>"$$dir/error" || rc=$$?; \
	    test "$$rc" = 1; test ! -s "$$dir/out"; \
	done; \
	if test "$$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = 1; then \
	    test "$$("$<" --timeout-ms 3000 --target=arm64 -e "$$src")" = 42; \
	    test "$$("$<" --target=arm64 -e "$$wide")" = 42; \
	    rc=0; "$<" --timeout-ms 500 --target=arm64 -e 'while 1 {1}' >"$$dir/out" 2>"$$dir/error" || rc=$$?; \
	    test "$$rc" = 124; grep -q timeout "$$dir/error"; \
	fi

.PHONY: test-mode-guards
test-all: test-mode-guards
test-mode-guards: $(BUILD)/rush
	@set -efu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	for target in x86_64 arm64; do \
	    for action in --check --emit-asm; do \
	        reject() { \
	            rc=0; "$<" --target="$$target" "$$action" "$$@" >"$$dir/out" 2>"$$dir/err" || rc=$$?; \
	            test "$$rc" = 1; test ! -s "$$dir/out"; test -s "$$dir/err"; \
	        }; \
	        reject --io --code-mode -e 'io_argc()'; grep -q '"code":"E' "$$dir/err"; \
	        reject --code-mode --io -e 'io_argc()'; \
	        reject --code-mode -e 'asm("incq %rax", 41)'; \
	        reject --test --io -e 'io_argc()'; \
	        "$<" --target="$$target" "$$action" --io -e 'io_argc()' >/dev/null; \
	    done; \
	done
