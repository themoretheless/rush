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
	src/debugger.S \
	src/codegen_x64.S \
	src/lexer.S src/tokens.S \
	src/jit_compiler.S

LIB_OBJS := $(patsubst src/%.S,$(OBJ)/%.o,$(LIB_SRCS))

.PHONY: all test test-reload bench clean dirs

all: $(BUILD)/rush $(BUILD)/librush_asm.dylib

# Build the package manager in Rush using the native bootstrap compiler.
PKG_SRCS := $(addprefix tools/pkg/,base.r versions.r git.r manifest.r resolve.r source.r commands.r main.r)

$(BUILD)/pkg.r: $(PKG_SRCS) VERSION Makefile | dirs
	@{ printf 'fn rush_version() -> str {return "%s"}\n' "$$(cat VERSION)"; cat $(PKG_SRCS); } > $@.tmp
	@mv $@.tmp $@

$(BUILD)/pkg.s: $(BUILD)/pkg.r $(BUILD)/rush-asm
	@$(BUILD)/rush-asm --io --status --check $<
	@$(BUILD)/rush-asm --io --status --emit-asm $< > $@.tmp
	@mv $@.tmp $@

$(BUILD)/rush: $(BUILD)/pkg.s $(OBJ)/aot_main.o $(BUILD)/librush_asm.a
	$(CC) $(LDFLAGS) -Wl,-dead_strip $^ -o $@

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
		$^ -o $@

$(BUILD)/rush-asm: $(OBJ)/main.o $(LIB_OBJS)
	$(CC) $(LDFLAGS) $^ -o $@

$(BUILD)/rush-asm-test: $(OBJ)/test_main.o $(LIB_OBJS)
	$(CC) $(LDFLAGS) $^ -o $@

$(BUILD)/rush-asm-bench: $(OBJ)/bench_main.o $(LIB_OBJS)
	$(CC) $(LDFLAGS) $^ -o $@

test: $(BUILD)/rush-asm $(BUILD)/rush-asm-test
	$(BUILD)/rush-asm-test
	@test "$$($(BUILD)/rush-asm tests/std_checks.r)" = 1337
	@test "$$($(BUILD)/rush-asm tests/structures.r)" = 1337
	@test "$$($(BUILD)/rush-asm tests/generics_checks.r)" = 1337

# Optional macOS process-level check. Keep Python out of the core build and test.
test-reload: $(BUILD)/librush_asm.dylib
	python3 -B tests/reload.py $<

bench: $(BUILD)/rush-asm $(BUILD)/rush-asm-bench
	./$(BUILD)/rush-asm-bench

clean:
	rm -rf $(BUILD)

# Rust is only needed for this comparison, never for the engine or make bench.
RUST_BENCH = --locked --manifest-path bench/rust/Cargo.toml --target-dir $(BUILD)/rust

.PHONY: test-rust bench-rust
test-rust: $(BUILD)/librush_asm.a
	cargo test $(RUST_BENCH)

bench-rust: $(BUILD)/rush-asm $(BUILD)/librush_asm.a
	RUSTFLAGS="-C target-cpu=native" cargo build --release $(RUST_BENCH)
	./$(BUILD)/rust/release/rush-vs-rust

-include $(wildcard $(OBJ)/*.d)

.PHONY: test-io test-aot test-metal
test-metal: all
	@set -e; test "$$($(BUILD)/rush-asm --io tests/metal_checks.r)" = 1337; $(BUILD)/rush-asm --io --emit-asm tests/metal_checks.r > $(BUILD)/metal_checks.s; $(CC) $(LDFLAGS) $(BUILD)/metal_checks.s $(OBJ)/aot_main.o $(BUILD)/librush_asm.a -o $(BUILD)/metal_checks; test "$$($(BUILD)/metal_checks)" = 1337; echo "Metal JIT and AOT passed"
test-aot: all
	python3 -B tests/test_aot.py $(BUILD)

test-io: $(BUILD)/rush-asm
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
test-debug: $(BUILD)/rush-asm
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
