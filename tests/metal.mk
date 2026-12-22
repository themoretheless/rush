METAL_MAIN := $(if $(filter arm64,$(ARCH)),$(OBJ),$(BUILD))/aot_main.o
# Link every fixture even when the host has no GPU. An unavailable
# device is a skip only for test-all. The explicit test-metal is strict.
METAL_CASES := tests/rush/metal_checks.r tests/rush/metal_unified.r tests/rush/native_metal.r
.PHONY: test-metal test-metal-available
# The GPU of a virtual machine. An x86_64 process gets success and wrong data
# from its first dispatch over pages the program owns, without Rush as well.
METAL_BROKEN_X64 := Apple Paravirtual device
ifeq ($(ARCH),x86_64)
test-all: test-metal-available
endif
test-metal test-metal-available: $(BUILD)/rush $(METAL_MAIN) $(BUILD)/librush_asm.a $(METAL_CASES)
	@set -efu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	rc=0; "$<" --check -e 'io_mtl_open()' >"$$dir/out" 2>"$$dir/err" || rc=$$?; \
	test "$$rc" = 1; test ! -s "$$dir/out"; \
	probe=$$("$<" --io -e 'let d=io_mtl_open();if d>0 {io_mtl_close(d)} else {d}'); \
	if test "$(ARCH)$$probe" = x86_640 && test "$$("$<" --io -e 'io_mtl_name(io_mtl_open())')" = "$(METAL_BROKEN_X64)"; then \
	    echo '$(METAL_BROKEN_X64) reads stale host pages under Rosetta'; probe=-19; fi; \
	case "$$probe" in 0|-19) ;; *) echo "Metal probe failed ($$probe)"; exit 1;; esac; \
	for src in $(METAL_CASES); do \
	    "$<" --io --check "$$src"; \
	    "$<" --io --emit-asm "$$src" >"$$dir/out.s"; \
	    "$<" --io --emit-asm "$$src" >"$$dir/again.s"; cmp "$$dir/out.s" "$$dir/again.s"; \
	    $(CC) -arch $(ARCH) "$$dir/out.s" $(METAL_MAIN) $(BUILD)/librush_asm.a -o "$$dir/program"; \
	    test "$$probe" = 0 || continue; \
	    jit=$$("$<" --io "$$src"); aot=$$(PATH=/nonexistent "$$dir/program"); \
	    test "$$jit" = 1337 && test "$$aot" = 1337 || { echo "$$src JIT=$$jit AOT=$$aot"; exit 1; }; \
	done; \
	if test "$$probe" = -19; then echo 'No Metal device available. GPU execution skipped.'; test "$@" != test-metal && test "$(REQUIRE_SYSTEMS)" != 1; \
	else echo 'Native $(ARCH) Metal JIT and AOT passed on' "$$("$<" --io -e 'io_mtl_name(io_mtl_open())')"; fi

# Time only the warmed command path. Each sample also checks the entire
# output of both kernels outside the timed interval.
.PHONY: bench-metal bench-metal-bytes
bench-metal: tests/rush/native_metal_bench.r
bench-metal-bytes: tests/rush/native_metal_bytes_bench.r
bench-metal bench-metal-bytes: $(BUILD)/rush $(METAL_MAIN) $(BUILD)/librush_asm.a
	@set -efu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	src=$(filter %.r,$^); \
	"$<" --io --emit-asm "$$src" >"$$dir/bench.s"; \
	$(CC) -arch $(ARCH) "$$dir/bench.s" $(METAL_MAIN) $(BUILD)/librush_asm.a -o "$$dir/bench"; \
	for mode in sync overlap; do \
	    set --; if test "$$mode" = overlap; then set -- overlap; fi; \
	    for n in 1 2 3 4 5 6 7 8 9; do \
	        jit=$$("$<" --io "$$src" -- "$$@"); aot=$$(PATH=/nonexistent "$$dir/bench" "$$@"); \
	        test "$$jit" -gt 0 && test "$$aot" -gt 0 || { echo "Metal $$mode JIT=$$jit AOT=$$aot"; exit 1; }; \
	        echo "$$jit" >>"$$dir/$$mode.jit"; echo "$$aot" >>"$$dir/$$mode.aot"; \
	    done; \
	    for path in jit aot; do \
	        median=$$(sort -n "$$dir/$$mode.$$path" | sed -n '5p'); \
	        echo "Metal $$mode $$path median $$median ns/dispatch"; \
	    done; \
	done
