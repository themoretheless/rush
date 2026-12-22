ifeq ($(MAKELEVEL),0)
ifeq (,$(filter -j%,$(MAKEFLAGS)))
ifeq (,$(filter clean,$(MAKECMDGOALS)))
JOBS ?= $(shell sysctl -n hw.ncpu 2>/dev/null || echo 4)
MAKEFLAGS += -j$(JOBS)
endif
endif
endif

STD_SOURCES := $(wildcard std/*.r std/collections/*.r)
ARCH ?= $(shell uname -m)
ifeq ($(ARCH),x86_64)
include src/native/x86_64/build.mk
else ifeq ($(ARCH),arm64)
CC      := clang
MCPU    ?= native
ASFLAGS := -arch arm64 -mcpu=$(MCPU) -Isrc/compiler -Isrc/runtime -Isrc/kernels -MMD -MP
LDFLAGS := -arch arm64

BUILD   ?= build
OBJ     := $(BUILD)/obj
LIBEXEC := $(BUILD)/libexec

vpath %.S src/compiler src/runtime src/net src/kernels

# Ordered LPT-first (longest-assembling files first) for parallel builds.
LIB_SRCS := \
	src/compiler/jit_compiler.S \
	src/runtime/runtime.S \
	src/compiler/lexer.S \
	src/compiler/codegen_x64.S \
	src/runtime/reactor.S \
	src/runtime/io.S \
	src/runtime/file_io.S \
	src/runtime/vector_print.S \
	src/runtime/process.S src/runtime/run.S \
	src/runtime/network.S \
	src/runtime/lazy_imports.S src/runtime/host_lib.S src/kernels/ort.S src/kernels/metal.S \
	src/net/aead.S src/net/digest.S \
	src/net/compression.S \
	src/net/tls.S \
	src/net/quic.S \
	src/kernels/math.S src/kernels/simd.S src/kernels/bitmaps.S src/kernels/vectors.S src/kernels/matvec.S src/kernels/topk.S src/kernels/gather.S src/kernels/scatter.S src/runtime/template.S \
	src/compiler/code_mode.S \
	src/compiler/debugger.S \
	src/compiler/comptime.S \
	src/compiler/tokens.S

LIB_OBJS := $(patsubst %.S,$(OBJ)/%.o,$(notdir $(LIB_SRCS)))

.PHONY: all mcp hub test test-all test-reload bench clean dirs

all: $(BUILD)/rush $(BUILD)/librush_asm.dylib $(LIBEXEC)/mcp $(LIBEXEC)/doctor

mcp: $(BUILD)/rush $(LIBEXEC)/mcp

hub: $(BUILD)/rush $(LIBEXEC)/hub

dirs:
	@mkdir -p $(OBJ) $(LIBEXEC)

$(OBJ)/%.o: %.S | dirs
	$(CC) $(ASFLAGS) -c $< -o $@

$(OBJ)/jit_compiler.o: $(STD_SOURCES)

$(OBJ)/main.o: src/compiler/main.S src/compiler/x64/driver.s src/native/x86_64/print.s VERSION | dirs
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
		-Wl,-install_name,@rpath/librush_asm.dylib \
		-Wl,-exported_symbol,_rush_abi_version \
		-Wl,-exported_symbol,_rush_asm_compile \
		-Wl,-exported_symbol,_rush_asm_exec \
		-Wl,-exported_symbol,_rush_asm_free \
		-Wl,-exported_symbol,_rush_code_mode_set_handler \
		$^ -o $@

$(BUILD)/rush: $(OBJ)/main.o $(LIB_OBJS)
	$(CC) $(LDFLAGS) $^ -o $@

$(LIBEXEC)/mcp: tools/mcp.r $(BUILD)/rush $(OBJ)/aot_main.o $(BUILD)/librush_asm.a | dirs
	$(BUILD)/rush --io --status --emit-asm $< > $(OBJ)/mcp.s
	$(CC) $(LDFLAGS) -Wl,-dead_strip $(OBJ)/mcp.s $(OBJ)/aot_main.o $(BUILD)/librush_asm.a -o $@

$(LIBEXEC)/doctor: tools/doctor.r $(BUILD)/rush $(OBJ)/aot_main.o $(BUILD)/librush_asm.a | dirs
	$(BUILD)/rush --io --status --emit-asm $< > $(OBJ)/doctor.s
	$(CC) $(LDFLAGS) -Wl,-dead_strip $(OBJ)/doctor.s $(OBJ)/aot_main.o $(BUILD)/librush_asm.a -o $@

HUB_SRCS := $(wildcard packages/hub/cli/Rush.toml packages/hub/cli/src/*.r packages/hub/Rush.toml packages/hub/src/*.r packages/json/src/*.r packages/log/src/*.r packages/otlp/src/*.r)
$(LIBEXEC)/hub: $(HUB_SRCS) $(BUILD)/rush $(LIBEXEC)/pkg $(OBJ)/aot_main.o $(BUILD)/librush_asm.a | dirs
	$(BUILD)/rush pkg --manifest-dir packages/hub/cli bundle --emit-program $(OBJ)/hub.r >/dev/null
	$(BUILD)/rush --io --status --emit-asm $(OBJ)/hub.r > $(OBJ)/hub.s
	$(CC) $(LDFLAGS) -Wl,-dead_strip $(OBJ)/hub.s $(OBJ)/aot_main.o $(BUILD)/librush_asm.a -o $@

$(LIBEXEC)/test: $(OBJ)/test_main.o $(LIB_OBJS) | dirs
	$(CC) $(LDFLAGS) $^ -o $@

$(LIBEXEC)/bench: $(OBJ)/bench_main.o $(LIB_OBJS) | dirs
	$(CC) $(LDFLAGS) $^ -o $@

$(LIBEXEC)/reload: tests/asm/reload_main.S | dirs
	$(CC) $(LDFLAGS) $< -o $@

$(LIBEXEC)/cabi: tests/asm/cabi_main.S | dirs
	$(CC) $(LDFLAGS) $< -o $@

test: $(BUILD)/rush $(LIBEXEC)/test
	$(BUILD)/rush test
	@test "$$($(BUILD)/rush tests/rush/std_checks.r)" = 1337
	@test "$$($(BUILD)/rush tests/rush/structures.r)" = 1337
	@test "$$($(BUILD)/rush tests/rush/generics_checks.r)" = 1337
	@test "$$($(BUILD)/rush tests/rush/comptime_checks.r)" = 1337
	@test "$$($(BUILD)/rush tests/rush/wave0_checks.r)" = 1337
	@test "$$($(BUILD)/rush tests/rush/group1_stdlib_checks.r)" = 1337
	@test "$$($(BUILD)/rush --test tests/rush/group1_batch2_checks.r)" = 1337
	@test "$$($(BUILD)/rush tests/rush/inline_asm.r)" = 1337
	@test "$$($(BUILD)/rush tests/rush/try_op.r)" = 1337
	@test "$$($(BUILD)/rush tests/rush/linq_checks.r)" = 1337
	@test "$$($(BUILD)/rush tests/rush/result_option_checks.r)" = 1337
	@test "$$($(BUILD)/rush tests/rush/delegate_signal_checks.r)" = 1337
	@test "$$($(BUILD)/rush tests/rush/forma_reactive_codegen_checks.r)" = 1337
	@test "$$($(BUILD)/rush tests/rush/iter_supertraits_collections.r)" = 1337
	@test "$$(RUSH_CODE_INPUT='{"user":"alex","limit":42}' RUSH_TOOL_MOCK='{"status":"ok","count":7}' $(BUILD)/rush --code-mode tests/rush/code_mode_checks.r)" = '{"ok":true,"result":1337}'
	@test "$$($(BUILD)/rush --io tests/rush/metal_unified.r)" = 1337

# Darwin/arm64 pure-ASM process-level reload check (no Python, no C).
test-reload: $(BUILD)/rush $(LIBEXEC)/reload $(BUILD)/librush_asm.dylib
	$(BUILD)/rush reload $(BUILD)/librush_asm.dylib

# Instructions retired by each kernel, start-up subtracted. Unlike time this
# hardly depends on the load of the machine; it does not show cache misses.
# Any other build can be measured with `make bench-insn RUSH=path/to/rush`.
.PHONY: bench-insn
bench-insn: RUSH ?= $(BUILD)/rush
bench-insn: $(BUILD)/rush
	@set -eu; count() { for i in 1 2 3; do /usr/bin/time -l "$$@" 2>&1 >/dev/null | awk '/instructions retired/ { print $$1 }'; done | sort -n | head -1; }; \
	base=$$(count "$(RUSH)" --io -e 1); \
	for f in bench/insn/*.r; do "$(RUSH)" --io "$$f" >/dev/null; n=$$(count "$(RUSH)" --io "$$f"); awk -v f="$$f" -v n="$$n" -v b="$$base" 'BEGIN { sub(".*/", "", f); printf "%-12s %9.1f M\n", f, (n - b) / 1000000 }'; done

bench: $(BUILD)/rush $(LIBEXEC)/bench
	$(BUILD)/rush bench

include bench/samples.mk

clean:
	rm -rf $(BUILD)

.PHONY: determinism-check
determinism-check:
	@set -eu; \
	d1=$$(mktemp -d /tmp/rush_det1.XXXXXX); \
	d2=$$(mktemp -d /tmp/rush_det2.XXXXXX); \
	trap 'rm -rf "$$d1" "$$d2"' EXIT; \
	$(MAKE) --no-print-directory ARCH=arm64 MCPU=apple-m1 BUILD="$$d1" "$$d1/librush_asm.a"; \
	$(MAKE) --no-print-directory ARCH=arm64 MCPU=apple-m1 BUILD="$$d2" "$$d2/librush_asm.a"; \
	h1=$$(shasum -a 256 "$$d1/librush_asm.a" | awk '{print $$1}'); \
	h2=$$(shasum -a 256 "$$d2/librush_asm.a" | awk '{print $$1}'); \
	echo "det1=$$h1"; echo "det2=$$h2"; \
	test "$$h1" = "$$h2"

# Rust is only needed for this comparison, never for the engine or make bench.
RUST_BENCH = --locked --manifest-path bench/rust/Cargo.toml --target-dir $(BUILD)/rust

.PHONY: test-rust bench-rust
test-rust: $(BUILD)/librush_asm.a
	cargo test $(RUST_BENCH)

bench-rust: $(BUILD)/rush $(BUILD)/librush_asm.a
	RUSTFLAGS="-C target-cpu=native" cargo build --release $(RUST_BENCH)
	./$(BUILD)/rust/release/rush-vs-rust

# C-ABI stays a report: inc/1000 and dot/1M are near parity.
# Embedded and batched must hold scenario_holds (wins, except those two within 2x).
.PHONY: bench-rust-gate
bench-rust-gate: $(BUILD)/rush $(BUILD)/librush_asm.a
	RUSTFLAGS="-C target-cpu=native" cargo build --release $(RUST_BENCH)
	./$(BUILD)/rust/release/rush-vs-rust
	RUSH_EMBEDDED=1 RUSH_REQUIRE_WINS=1 ./$(BUILD)/rust/release/rush-vs-rust
	RUSH_BATCHED=1 RUSH_REQUIRE_WINS=1 ./$(BUILD)/rust/release/rush-vs-rust

-include $(wildcard $(OBJ)/*.d)

.PHONY: test-io test-aot test-metal
include tests/metal.mk
test-aot: all
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD) tests/cases/aot.cases

test-io: $(BUILD)/rush
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD) tests/cases/io_snippets.cases
	$(BUILD)/rush --io tests/rush/test_io.r -- $(BUILD)/rush
	@test "$$($(BUILD)/rush --io tests/rush/bitmap_checks.r)" = 1337
	@test "$$($(BUILD)/rush --io tests/rush/gather_checks.r)" = 1337
	@test "$$($(BUILD)/rush --io tests/rush/scatter_checks.r)" = 1337
	@test "$$($(BUILD)/rush --io tests/rush/template_checks.r)" = 1337
	@test "$$($(BUILD)/rush --io tests/rush/vector_checks.r)" = 1337

.PHONY: dist
dist: all $(OBJ)/aot_main.o $(BUILD)/librush_asm.a $(LIBEXEC)/pkg $(LIBEXEC)/hub
	$(BUILD)/rush --io tools/std_api.r -- --check
	$(BUILD)/rush --io tools/dist.r -- $(BUILD)

.PHONY: test-std test-loops test-generics test-enum test-tuple test-record test-const test-region test-concurrency-mut test-diagnostics test-trace-reflect test-debug test-traits test-impl-ops test-async test-http test-x64
test-const: all
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD) tests/cases/const.cases

test-region: all
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD) tests/cases/region.cases
test-concurrency-mut: all
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD) tests/cases/concurrency_mut.cases
test-diagnostics: all
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD) tests/cases/diagnostics.cases
test-debug: $(BUILD)/rush
	$(BUILD)/rush --io tests/rush/test_debugger.r -- $(BUILD)
test-trace-reflect: all
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD) tests/cases/trace_reflect.cases
test-generics: all
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD) tests/cases/generics.cases

test-traits: all
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD) tests/cases/traits_dyn.cases

test-impl-ops: all
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD) tests/cases/impl_ops_collections.cases

test-enum: all
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD) tests/cases/enum.cases

test-tuple: all
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD) tests/cases/tuple.cases

test-record: all
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD) tests/cases/record.cases

test-loops: all
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD) tests/cases/loops.cases
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD) tests/cases/ir_calls.cases

# The loop backend against itself with five registers instead of sixteen, where
# nearly every nest has to keep values on the stack, and against the plain
# first pass: the suite of loops, then random programs.
FUZZ_PROGRAMS ?= 400
FUZZ_SEED     ?= 1
LOOP_VARIANTS := $(BUILD)/loops-few/rush $(BUILD)/loops-off/rush
$(BUILD)/loops-few/obj/jit_compiler.o: VARIANT := -DIR_FREE_REGS=0x1F
$(BUILD)/loops-off/obj/jit_compiler.o: VARIANT := -DIR_OFF
$(LOOP_VARIANTS:/rush=/obj/jit_compiler.o): src/compiler/jit_compiler.S $(STD_SOURCES) Makefile
	@mkdir -p $(@D)
	$(CC) $(ASFLAGS) $(VARIANT) -c $< -o $@
$(LOOP_VARIANTS): %/rush: %/obj/jit_compiler.o $(OBJ)/main.o $(LIB_OBJS)
	$(CC) $(LDFLAGS) $(filter-out $(OBJ)/jit_compiler.o,$^) -o $@
-include $(LOOP_VARIANTS:/rush=/obj/jit_compiler.d)

.PHONY: test-loop-registers
test-loop-registers: all $(LOOP_VARIANTS)
	cp $(BUILD)/librush_asm.a $(BUILD)/loops-few/
	cp $(OBJ)/aot_main.o $(BUILD)/loops-few/obj/
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD)/loops-few tests/cases/loops.cases
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD)/loops-few tests/cases/ir_calls.cases
	$(BUILD)/rush --io tests/rush/fuzz_loops.r -- $(BUILD)/loops-few $(FUZZ_PROGRAMS) $(FUZZ_SEED) $(BUILD)/loops-off/rush $(BUILD)/rush $(BUILD)/loops-few/rush

# Waiting must not cost a core: these waits took billions of instructions when
# they were spinning, and take about a tenth of a billion asleep.
.PHONY: test-idle
# A virtual machine has no instruction counter: the CPU time decides there.
test-idle: all
	@/usr/bin/time -l $(BUILD)/rush --io --threads 2 tests/rush/idle_wait.r 2>&1 >/dev/null | awk ' \
	  $$2 == "real" { cpu = $$3 + $$5; timed = 1 } \
	  /instructions retired/ { n = $$1 } \
	  END { \
	    if (n) { print "idle waits: " n " instructions"; exit !(n < 600000000) } \
	    if (!timed) { print "idle waits: no measurement"; exit 1 } \
	    print "idle waits: " cpu " s of CPU time"; exit !(cpu < 0.4) }'

test-async: all
	$(BUILD)/rush --io --threads 4 tests/rush/test_async_net.r -- $(BUILD)

test-http: all
	$(BUILD)/rush --io --threads 4 tests/rush/test_http23.r -- $(BUILD)

test-x64: all
	@test "$$($(BUILD)/rush --target=x86_64 -e 'asm("incq %rax", 41)')" = 42
	@$(BUILD)/rush --target=x86_64 --status -e '42'; test $$? -eq 42
	@$(BUILD)/rush --target=x86_64 --check -e '1.25 + 3'
	@! $(BUILD)/rush --target=x86_64 --check -e 'let x = 1; x = 2' 2>/dev/null
	@! $(BUILD)/rush --target=x86 --emit-asm -e 1 >/dev/null
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD) tests/cases/x64.cases

.PHONY: test-pipelines
test-pipelines: all
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD) tests/cases/tensor_pipeline.cases
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD) tests/cases/pipeline_par.cases
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD) tests/cases/pipeline_windows.cases
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD) tests/cases/parallel_config.cases

test-std: all $(LIBEXEC)/pkg $(LIBEXEC)/cabi test-pipelines
	$(BUILD)/rush --io tools/std_api.r -- --check
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD) tests/cases/std_diag.cases
	$(BUILD)/rush --io --threads 4 tests/rush/test_std.r -- $(BUILD)
	$(BUILD)/rush cabi $(BUILD)/librush_asm.dylib tests/rush/std_checks.r tests/rush/structures.r

.PHONY: pkg test-rush-pkg test-packages
pkg: $(LIBEXEC)/pkg

$(LIBEXEC)/pkg: tools/pkg/Cargo.toml $(wildcard tools/pkg/src/*.rs) $(wildcard tools/pkg/src/*/*.rs) | dirs
	cargo build --release --locked --manifest-path tools/pkg/Cargo.toml --target-dir $(BUILD)/pkg-target
	cp $(BUILD)/pkg-target/release/pkg $(LIBEXEC)/pkg

test-rush-pkg:
	cargo test --locked --manifest-path tools/pkg/Cargo.toml --target-dir $(BUILD)/pkg-target

test-packages: $(BUILD)/rush $(LIBEXEC)/pkg
	$(BUILD)/rush --io --threads 8 tests/rush/test_std_packages.r -- $(BUILD)

# Parsers of data from outside against damaged inputs, each package in a
# process of its own
PARSERS := json yaml compress crypto mail
.PHONY: test-parsers $(PARSERS:%=test-parsers-%)
test-parsers: $(PARSERS:%=test-parsers-%)
$(PARSERS:%=test-parsers-%): test-parsers-%: $(BUILD)/rush $(LIBEXEC)/pkg
	@mkdir -p $(BUILD)/fuzz
	$(BUILD)/rush pkg --manifest-dir packages/$* bundle --emit-program $(BUILD)/fuzz/$*.lib.r >/dev/null
	cat $(BUILD)/fuzz/$*.lib.r tests/fuzz/mutate.r tests/fuzz/$*.r > $(BUILD)/fuzz/$*.r
	@test "$$($(BUILD)/rush $(BUILD)/fuzz/$*.r)" = 0

.PHONY: test-callback test-lexer
test-callback: $(BUILD)/test-callback
	$(BUILD)/test-callback

test-lexer: $(BUILD)/test-lexer all
	$(BUILD)/test-lexer
	$(BUILD)/rush --io tests/rush/harness.r -- $(BUILD) tests/cases/lexer.cases

$(BUILD)/test-callback: tests/asm/callback_arm64.S $(BUILD)/librush_asm.a src/compiler/defs.inc
	$(CC) $(LDFLAGS) $< $(BUILD)/librush_asm.a -o $@

$(BUILD)/test-lexer: tests/asm/lexer_arm64.S $(BUILD)/librush_asm.a src/compiler/defs.inc
	$(CC) $(LDFLAGS) $< $(BUILD)/librush_asm.a -o $@

.PHONY: test-ci test-all
include src/native/x86_64/shared_test.mk
test-ci: test-explain test-tables test-same-helpers test-kernels test-coverage test-fmt test-comptime-scan test-listed test-callback test-lexer test-c-abi test test-std test-aot test-x64 test-generics test-traits test-impl-ops test-enum test-tuple test-record test-loops test-loop-registers test-idle test-parsers test-const test-region test-concurrency-mut test-diagnostics test-trace-reflect test-debug test-io test-rush-pkg test-packages test-rust
test-all: test-ci test-metal test-async test-http

else
$(error Unsupported ARCH=$(ARCH))
endif

.PHONY: native-x64 test-native-x64
native-x64:
	$(MAKE) ARCH=x86_64 all
test-native-x64:
	$(MAKE) ARCH=x86_64 test-all

# Optional format probe only. No Linux sysroot or target execution required.
ELF_LD ?= ld.lld
ELF_NM ?= llvm-nm
.PHONY: test-elf-kernels
test-elf-kernels:
	@set -eu; d=$$(mktemp -d); trap 'rm -rf "$$d"' EXIT; \
	for arch in aarch64 x86_64; do \
	    assemble() { clang -target "$$arch-unknown-linux-gnu" -Isrc/compiler -c "$$@"; }; \
	    if test "$$arch" = aarch64; then \
	        assemble src/kernels/gather.S -o "$$d/gather.o"; \
	        assemble -include defs.inc -x assembler-with-cpp src/kernels/records.inc -o "$$d/records.o"; \
	        set -- "$$d/gather.o" "$$d/records.o"; \
	    else \
	        assemble src/native/x86_64/packed.S -o "$$d/packed.o"; \
	        set -- "$$d/packed.o"; \
	    fi; \
	    $(ELF_LD) -shared -z noexecstack --no-undefined "$$@" -o "$$d/$$arch.so"; \
	    $(ELF_NM) -D --defined-only "$$d/$$arch.so" >"$$d/symbols"; \
	    for name in io_concat8 io_gather8 io_ramp64 io_token8 io_words8 asm_u8_count_records; do \
	        grep -q " T rush_$$name$$" "$$d/symbols" || exit 1; \
	    done; \
	    file "$$d/$$arch.so"; \
	done
