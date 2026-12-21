.PHONY: test-debug test-debug-alloc
test-all: test-debug
test-debug: $(BUILD)/rush tests/rush/test_debugger.r test-debug-alloc
	"$<" --io --timeout-ms 30000 tests/rush/test_debugger.r -- "$(BUILD)"
	@set -eu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	printf '%s\n' '{"cmd":"continue"}' \
	    '{"cmd":"set","name":"x","value":9223372036854775808}' \
	    '{"cmd":"set","name":"s","value":3}' \
	    '{"cmd":"eval","code":"1/0"}' '{"cmd":"continue"}' \
	    | "$<" --debug-json -e 'mut x=42; let s="hi"; breakpoint(); x' >"$$dir/out"; \
	test "$$(grep -c '"event":"error"' "$$dir/out")" = 3; \
	grep -qx 42 "$$dir/out"; grep -q '"event":"exited"' "$$dir/out"; \
	printf '%s\n' '{"cmd":quit}' '{"cmd":"continue"}' '{"cmd":"continue"}' \
	    | "$<" --debug-json -e 'let s="Привет"; let b=breakpoint(); 42' >"$$dir/out"; \
	grep -q '"event":"error"' "$$dir/out"; grep -q '"value":"Привет"' "$$dir/out"; \
	grep -q '"reason":"breakpoint"' "$$dir/out"; grep -qx 42 "$$dir/out"; \
	printf '%s\n' '{"cmd":"\u0065val","code":"\"\u20ac\ud83e\udd8a\""}' \
	    '{"cmd":"\udc00"}' '{"cmd":"quit\u0000"}' '{"cmd":"continue"}' \
	    | "$<" --debug-json -e '42' >"$$dir/out"; \
	grep -q '"value":"€🦊"' "$$dir/out"; test "$$(grep -c '"event":"error"' "$$dir/out")" = 2; \
	grep -qx 42 "$$dir/out"; \
	printf 'continue\neval fn step(x) { return 1.25 }\ncontinue\n' \
	    | "$<" --debug -e 'fn step(x){ return x+1 } mut x=41; breakpoint(); step(x)' >"$$dir/out"; \
	grep -q 'incompatible function replacement' "$$dir/out"; grep -q '42$$' "$$dir/out"

# Hold compilation and the number of mappings constant as stop count grows.
test-debug-alloc: $(BUILD)/probe-debug.o $(BUILD)/bench-arena $(BUILD)/print.o tests/asm/debug_alloc_x64.inc
	@set -eu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	$(XCC) -Isrc/compiler -I$(XDIR) -DRX_COUNT -DRX_DEBUG_PROBE tests/asm/bench_x64.S \
	    "$<" $(PROBE_CORE) $(BUILD)/print.o -o "$$dir/probe"; \
	for n in 1 4096; do \
	    awk -v n="$$n" 'BEGIN { for (i=0;i<=n;i++) print "{\"cmd\":\"continue\"}" }' \
	        | "$$dir/probe" "mut i=0; while i<$$n { breakpoint(); i+=1 }; i" >"$$dir/out"; \
	    test "$$(grep -c '"reason":"breakpoint"' "$$dir/out")" = "$$n"; \
	    grep -qx "$$n" "$$dir/out"; grep -qx 'debug_heap=0 debug_maps=2' "$$dir/out"; \
	done
