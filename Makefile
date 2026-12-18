CC      := clang
ASFLAGS := -arch arm64 -mcpu=native -Isrc -MMD -MP
LDFLAGS := -arch arm64

BUILD   := build
OBJ     := $(BUILD)/obj

LIB_SRCS := \
	src/io.S src/vector_print.S \
	src/file_io.S \
	src/process.S src/run.S \
	src/network.S \
	src/host_lib.S src/ort.S src/metal.S \
	src/aead.S src/digest.S \
	src/compression.S \
	src/tls.S \
	src/quic.S \
	src/math.S src/simd.S src/bitmaps.S src/vectors.S src/matvec.S src/topk.S src/gather.S src/scatter.S src/template.S \
	src/runtime.S \
	src/reactor.S \
	src/code_mode.S \
	src/debugger.S \
	src/codegen_x64.S \
	src/comptime.S \
	src/lexer.S src/tokens.S \
	src/jit_compiler.S

LIB_OBJS := $(patsubst src/%.S,$(OBJ)/%.o,$(LIB_SRCS))

.PHONY: all mcp test test-reload bench clean dirs

all: $(BUILD)/rush $(BUILD)/librush_asm.dylib $(BUILD)/rush-mcp

mcp: $(BUILD)/rush $(BUILD)/rush-mcp

dirs:
	@mkdir -p $(OBJ)

$(OBJ)/%.o: src/%.S | dirs
	$(CC) $(ASFLAGS) -c $< -o $@

$(OBJ)/jit_compiler.o: $(wildcard std/*.r)

$(OBJ)/main.o: src/main.S VERSION | dirs
	$(CC) $(ASFLAGS) -DRUSH_VERSION='"$(shell cat VERSION)"' -c $< -o $@

$(OBJ)/test_main.o: tests/test_main.S | dirs
	$(CC) $(ASFLAGS) -c $< -o $@

$(OBJ)/bench_main.o: bench/bench_main.S | dirs
	$(CC) $(ASFLAGS) -c $< -o $@

# Replacing members of an existing archive preserves their old order.
# Always assemble the same complete list, with deterministic member dates.
$(BUILD)/librush_asm.a: $(LIB_OBJS) Makefile
	@set -eu; work=$$(mktemp -d "$(BUILD)/archive.XXXXXX"); \
	trap 'rm -f "$$work/lib.a"; rmdir "$$work"' EXIT; \
	ZERO_AR_DATE=1 ar rcs "$$work/lib.a" $(LIB_OBJS); \
	mv "$$work/lib.a" "$@"

$(BUILD)/librush_asm.dylib: $(LIB_OBJS)
	$(CC) $(LDFLAGS) -dynamiclib \
		-Wl,-install_name,$(abspath $(BUILD)/librush_asm.dylib) \
		-Wl,-exported_symbol,_rush_asm_compile \
		-Wl,-exported_symbol,_rush_asm_exec \
		-Wl,-exported_symbol,_rush_asm_free \
		-Wl,-exported_symbol,_rush_code_mode_set_handler \
		$^ -o $@

$(BUILD)/rush: $(OBJ)/main.o $(LIB_OBJS)
	$(CC) $(LDFLAGS) $^ -o $@

$(BUILD)/rush-mcp: tools/rush_mcp.c | dirs
	$(CC) $(LDFLAGS) -O2 -Wall -Wextra $< -o $@

$(BUILD)/rush-test: $(OBJ)/test_main.o $(LIB_OBJS)
	$(CC) $(LDFLAGS) $^ -o $@

$(BUILD)/rush-bench: $(OBJ)/bench_main.o $(LIB_OBJS)
	$(CC) $(LDFLAGS) $^ -o $@

test: $(BUILD)/rush $(BUILD)/rush-test
	$(BUILD)/rush-test
	@test "$$($(BUILD)/rush tests/std_checks.r)" = 1337
	@test "$$($(BUILD)/rush tests/structures.r)" = 1337
	@test "$$($(BUILD)/rush tests/generics_checks.r)" = 1337
	@test "$$($(BUILD)/rush tests/comptime_checks.r)" = 1337
	@test "$$($(BUILD)/rush tests/inline_asm.r)" = 1337
	@test "$$($(BUILD)/rush tests/try_op.r)" = 1337
	@test "$$($(BUILD)/rush --io tests/metal_unified.r)" = 1337

# Optional macOS process-level check. Keep Python out of the core build and test.
test-reload: $(BUILD)/librush_asm.dylib
	python3 -B tests/reload.py $<

bench: $(BUILD)/rush $(BUILD)/rush-bench
	./$(BUILD)/rush-bench

clean:
	rm -rf $(BUILD)

# Rust is only needed for this comparison, never for the engine or make bench.
RUST_BENCH = --locked --manifest-path bench/rust/Cargo.toml --target-dir $(BUILD)/rust

.PHONY: test-rust bench-rust
test-rust: $(BUILD)/librush_asm.a
	cargo test $(RUST_BENCH)

bench-rust: $(BUILD)/rush $(BUILD)/librush_asm.a
	RUSTFLAGS="-C target-cpu=native" cargo build --release $(RUST_BENCH)
	./$(BUILD)/rust/release/rush-vs-rust

-include $(wildcard $(OBJ)/*.d)

.PHONY: test-io test-aot test-metal
test-metal: all
	@set -e; test "$$($(BUILD)/rush --io tests/metal_checks.r)" = 1337; $(BUILD)/rush --io --emit-asm tests/metal_checks.r > $(BUILD)/metal_checks.s; $(CC) $(LDFLAGS) $(BUILD)/metal_checks.s $(OBJ)/aot_main.o $(BUILD)/librush_asm.a -o $(BUILD)/metal_checks; test "$$($(BUILD)/metal_checks)" = 1337; echo "Metal JIT and AOT passed"
test-aot: all
	python3 -B tests/test_aot.py $(BUILD)

test-io: $(BUILD)/rush
	python3 -B tests/test_io.py $<

.PHONY: dist
dist: all
	python3 -B tools/std_api.py --check
	python3 -B tools/dist.py $(BUILD)

.PHONY: test-std test-pkg test-generics test-enum test-tuple test-record test-const test-region test-concurrency-mut test-diagnostics test-trace-reflect test-async test-http
test-const: all
	python3 -B tests/test_const.py $(BUILD)
test-region: all
	python3 -B tests/test_region.py $(BUILD)
test-concurrency-mut: all
	python3 -B tests/test_concurrency_mut.py $(BUILD)
test-diagnostics: all
	python3 -B tests/test_diagnostics.py $(BUILD)
test-debug: $(BUILD)/rush
	python3 -B tests/test_debugger.py $(BUILD)
test-trace-reflect: all
	python3 -B tests/test_trace_reflect.py $(BUILD)
test-generics: all
	python3 -B tests/test_generics.py $(BUILD)

test-enum: all
	python3 -B tests/test_enum.py $(BUILD)

test-tuple: all
	python3 -B tests/test_tuple.py $(BUILD)

test-record: all
	python3 -B tests/test_record.py $(BUILD)

test-async: all
	python3 -B tests/test_async_net.py $(BUILD)

test-http: all
	python3 -B tests/test_http23.py $(BUILD)

test-pkg: all
	python3 -B tests/test_packages.py $(BUILD)

test-x64: all
	python3 -B tests/test_x64.py $(BUILD)

test-std: all
	python3 -B tools/std_api.py --check
	python3 -B tests/test_std.py $(BUILD)

.PHONY: pkg test-rush-pkg test-packages
pkg: $(BUILD)/rush-pkg

$(BUILD)/rush-pkg: tools/rush-pkg/Cargo.toml $(wildcard tools/rush-pkg/src/*.rs) $(wildcard tools/rush-pkg/src/*/*.rs) | dirs
	cargo build --release --locked --manifest-path tools/rush-pkg/Cargo.toml
	cp tools/rush-pkg/target/release/rush-pkg $(BUILD)/rush-pkg

test-rush-pkg:
	cargo test --locked --manifest-path tools/rush-pkg/Cargo.toml

test-packages: $(BUILD)/rush $(BUILD)/rush-pkg
	python3 -B tests/test_std_packages.py $(BUILD)
