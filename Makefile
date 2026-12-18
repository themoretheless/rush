CC      := clang
ASFLAGS := -arch arm64 -mcpu=native -Isrc/compiler -Isrc/runtime -Isrc/kernels -MMD -MP
LDFLAGS := -arch arm64

BUILD   := build
OBJ     := $(BUILD)/obj

vpath %.S src/compiler src/runtime src/net src/kernels

LIB_SRCS := \
	src/runtime/io.S src/runtime/vector_print.S \
	src/runtime/file_io.S \
	src/runtime/process.S src/runtime/run.S \
	src/runtime/network.S \
	src/runtime/host_lib.S src/kernels/ort.S src/kernels/metal.S \
	src/net/aead.S src/net/digest.S \
	src/net/compression.S \
	src/net/tls.S \
	src/net/quic.S \
	src/kernels/math.S src/kernels/simd.S src/kernels/bitmaps.S src/kernels/vectors.S src/kernels/matvec.S src/kernels/topk.S src/kernels/gather.S src/kernels/scatter.S src/runtime/template.S \
	src/runtime/runtime.S \
	src/runtime/reactor.S \
	src/compiler/code_mode.S \
	src/compiler/debugger.S \
	src/compiler/codegen_x64.S \
	src/compiler/comptime.S \
	src/compiler/lexer.S src/compiler/tokens.S \
	src/compiler/jit_compiler.S

LIB_OBJS := $(patsubst %.S,$(OBJ)/%.o,$(notdir $(LIB_SRCS)))

.PHONY: all mcp test test-all test-reload bench clean dirs

all: $(BUILD)/rush $(BUILD)/librush_asm.dylib $(BUILD)/rush-mcp

mcp: $(BUILD)/rush $(BUILD)/rush-mcp

dirs:
	@mkdir -p $(OBJ)

$(OBJ)/%.o: %.S | dirs
	$(CC) $(ASFLAGS) -c $< -o $@

$(OBJ)/jit_compiler.o: $(wildcard std/*.r)

$(OBJ)/main.o: src/compiler/main.S VERSION | dirs
	$(CC) $(ASFLAGS) -DRUSH_VERSION='"$(shell cat VERSION)"' -c $< -o $@

$(OBJ)/test_main.o: tests/asm/test_main.S | dirs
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

$(BUILD)/rush-mcp: tools/rush_mcp.r $(BUILD)/rush $(OBJ)/aot_main.o $(BUILD)/librush_asm.a | dirs
	$(BUILD)/rush --io --status --emit-asm $< > $(OBJ)/rush_mcp.s
	$(CC) $(LDFLAGS) -Wl,-dead_strip $(OBJ)/rush_mcp.s $(OBJ)/aot_main.o $(BUILD)/librush_asm.a -o $@

$(BUILD)/rush-test: $(OBJ)/test_main.o $(LIB_OBJS)
	$(CC) $(LDFLAGS) $^ -o $@

$(BUILD)/rush-bench: $(OBJ)/bench_main.o $(LIB_OBJS)
	$(CC) $(LDFLAGS) $^ -o $@

test: $(BUILD)/rush $(BUILD)/rush-test
	$(BUILD)/rush-test
	@test "$$($(BUILD)/rush tests/rush/std_checks.r)" = 1337
	@test "$$($(BUILD)/rush tests/rush/structures.r)" = 1337
	@test "$$($(BUILD)/rush tests/rush/generics_checks.r)" = 1337
	@test "$$($(BUILD)/rush tests/rush/comptime_checks.r)" = 1337
	@test "$$($(BUILD)/rush tests/rush/inline_asm.r)" = 1337
	@test "$$($(BUILD)/rush tests/rush/try_op.r)" = 1337
	@test "$$($(BUILD)/rush tests/rush/linq_checks.r)" = 1337
	@test "$$($(BUILD)/rush tests/rush/result_option_checks.r)" = 1337
	@test "$$($(BUILD)/rush tests/rush/delegate_signal_checks.r)" = 1337
	@test "$$($(BUILD)/rush tests/rush/forma_reactive_codegen_checks.r)" = 1337
	@test "$$($(BUILD)/rush tests/rush/iter_supertraits_collections.r)" = 1337
	@test "$$(RUSH_CODE_INPUT='{"user":"alex","limit":42}' RUSH_TOOL_MOCK='{"status":"ok","count":7}' $(BUILD)/rush --code-mode tests/rush/code_mode_checks.r)" = '{"ok":true,"result":1337}'
	@test "$$($(BUILD)/rush --io tests/rush/metal_unified.r)" = 1337

# Optional macOS process-level check. Keep Python out of the core build and test.
test-reload: $(BUILD)/librush_asm.dylib
	python3 -B tests/py/reload.py $<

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
	@set -e; test "$$($(BUILD)/rush --io tests/rush/metal_checks.r)" = 1337; $(BUILD)/rush --io --emit-asm tests/rush/metal_checks.r > $(BUILD)/metal_checks.s; $(CC) $(LDFLAGS) $(BUILD)/metal_checks.s $(OBJ)/aot_main.o $(BUILD)/librush_asm.a -o $(BUILD)/metal_checks; test "$$($(BUILD)/metal_checks)" = 1337; echo "Metal JIT and AOT passed"
test-aot: all
	python3 -B tests/py/test_aot.py $(BUILD)

test-io: $(BUILD)/rush
	python3 -B tests/py/test_io.py $<

.PHONY: dist
dist: all $(OBJ)/aot_main.o $(BUILD)/librush_asm.a $(BUILD)/rush-pkg
	$(BUILD)/rush --io tools/std_api.r -- --check
	$(BUILD)/rush --io tools/dist.r -- $(BUILD)

.PHONY: test-std test-pkg test-generics test-enum test-tuple test-record test-const test-region test-concurrency-mut test-diagnostics test-trace-reflect test-debug test-traits test-impl-ops test-async test-http
test-const: all
	python3 -B tests/py/test_const.py $(BUILD)
test-region: all
	python3 -B tests/py/test_region.py $(BUILD)
test-concurrency-mut: all
	python3 -B tests/py/test_concurrency_mut.py $(BUILD)
test-diagnostics: all
	python3 -B tests/py/test_diagnostics.py $(BUILD)
test-debug: $(BUILD)/rush
	python3 -B tests/py/test_debugger.py $(BUILD)
test-trace-reflect: all
	python3 -B tests/py/test_trace_reflect.py $(BUILD)
test-generics: all
	python3 -B tests/py/test_generics.py $(BUILD)

test-traits: all
	python3 -B tests/py/test_traits_dyn.py $(BUILD)

test-impl-ops: all
	python3 -B tests/py/test_impl_ops_collections.py $(BUILD)

test-enum: all
	python3 -B tests/py/test_enum.py $(BUILD)

test-tuple: all
	python3 -B tests/py/test_tuple.py $(BUILD)

test-record: all
	python3 -B tests/py/test_record.py $(BUILD)

test-async: all
	python3 -B tests/py/test_async_net.py $(BUILD)

test-http: all
	python3 -B tests/py/test_http23.py $(BUILD)

test-pkg: all
	python3 -B tests/py/test_packages.py $(BUILD)

test-x64: all
	python3 -B tests/py/test_x64.py $(BUILD)

test-std: all
	$(BUILD)/rush --io tools/std_api.r -- --check
	python3 -B tests/py/test_std.py $(BUILD)

.PHONY: pkg test-rush-pkg test-packages
pkg: $(BUILD)/rush-pkg

$(BUILD)/rush-pkg: tools/pkg/Cargo.toml $(wildcard tools/pkg/src/*.rs) $(wildcard tools/pkg/src/*/*.rs) | dirs
	cargo build --release --locked --manifest-path tools/pkg/Cargo.toml
	cp tools/pkg/target/release/rush-pkg $(BUILD)/rush-pkg

test-rush-pkg:
	cargo test --locked --manifest-path tools/pkg/Cargo.toml

test-packages: $(BUILD)/rush $(BUILD)/rush-pkg
	python3 -B tests/py/test_std_packages.py $(BUILD)

test-all: test test-std test-aot test-x64 test-generics test-traits test-impl-ops test-enum test-tuple test-record test-const test-region test-concurrency-mut test-diagnostics test-trace-reflect test-debug test-io test-metal test-rush-pkg test-packages test-async test-http test-rust
