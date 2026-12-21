# Cross-link even on Intel. The live path requires an ARM64-capable kernel.
.PHONY: test-cross-launch
test-all: test-cross-launch
test-cross-launch: $(BUILD)/rush arm64-runtime
	@set -eu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	cli="$$dir/rush link"; ln -s "$(abspath $(BUILD))/rush" "$$cli"; \
	run() { PATH=/nonexistent RUSH_THREADS=11 "$$cli" --target=arm64 "$$@"; }; \
	run --code-mode --emit-asm -e '6.75' >"$$dir/code.s"; \
	grep -Eq '^\.quad Lrush_entry,[0-9]+,[0-9]+,0,[13],4104,0,0$$' "$$dir/code.s"; \
	run --status --emit-asm -e '42' >"$$dir/status.s"; \
	grep -Eq '^\.quad Lrush_entry,[0-9]+,[0-9]+,0,[13],12,0,0$$' "$$dir/status.s"; \
	sed 's/,12,0,0$$/,0,4/' "$$dir/status.s" >"$$dir/legacy.s"; \
	for name in code status legacy; do \
	    clang -arch arm64 -Wl,-dead_strip "$$dir/$$name.s" "$(BUILD)/arm64/aot_main.o" \
	        "$(BUILD)/arm64/librush_asm.a" -o "$$dir/$$name"; \
	    test "$$(lipo -archs "$$dir/$$name")" = arm64; \
	done; \
	if test "$$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" != 1; then exit 0; fi; \
	expect_status() { \
	    want=$$1; shift; rc=0; "$$@" >"$$dir/out" || rc=$$?; \
	    test "$$rc" = "$$want"; test ! -s "$$dir/out"; \
	}; \
	expect_status 42 "$$dir/legacy"; expect_status 42 "$$dir/status"; \
	expect_status 255 run --status -e 255; expect_status 1 run --status -e 256; \
	test "$$("$$dir/code")" = '{"ok":true,"result":6.75}'; \
	test "$$(run --code-mode -e '6.75')" = '{"ok":true,"result":6.75}'; \
	printf '%s' 'io_source()' >"$$dir/путь тест.r"; \
	test "$$(run --io "$$dir/путь тест.r")" = "$$dir/путь тест.r"; \
	test "$$(run --io -e 'len(io_source())')" = 0; \
	test "$$(printf '%s' 'io_source()' | run --io -)" = -; \
	test "$$(run -e '')" = 0; \
	src='assert(io_env("RUSH_THREADS")=="11");assert(io_arg(0)=="--status");io_argc()*10+num_threads()'; \
	test "$$(run --io --threads 7 -e "$$src" -- --status "")" = 27

# Move the CLI alone to an empty directory. Neither the reference CLI nor
# the target archive can be used for validation or assembly output.
.PHONY: test-cross-host
test-all: test-cross-host
test-cross-host: $(BUILD)/rush $(BUILD)/backend.o
	@set -efu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	nm -u "$(BUILD)/backend.o" >"$$dir/imports"; \
	if grep -Eq '_(malloc|calloc|realloc|free|mprotect|posix_spawn|system|execve|fork|dlopen)$$' "$$dir/imports"; then exit 1; fi; \
	cp "$<" "$$dir/rush"; cd "$$dir"; \
	run() { PATH=/nonexistent ./rush --target=arm64 "$$@"; }; \
	for src in '' 'fn f(a){return a};f(42)' 'asm("add x0, x0, #1", 41)' 'use math;vec2(3,4).length()'; do \
	    run --check -e "$$src"; \
	    run --emit-asm -e "$$src" >out.s; grep -qx '_rush_aot_program:' out.s; \
	    clang -arch arm64 -c out.s -o out.o; test "$$(lipo -archs out.o)" = arm64; \
	done; \
	awk 'BEGIN {printf "%4194304s", "42"}' >limit.r; \
	run --check limit.r; printf ' ' >>limit.r; \
	rc=0; run --emit-asm limit.r >out.s 2>err || rc=$$?; test "$$rc" = 1; test ! -s out.s
