# Run from rush2. Only clean-smoke builds the compiler.
.PHONY: clean-smoke smoke ml-mock tc-emit tc-assemble windows-self
PTXAS ?= ptxas
TC80 := mma_f16 mma_bf16 mma_tf32 wmma_f16 flash_attn_f16
TC89 := mma_fp8

# Only tracked working-tree files belong in this check. Keep the isolated copy and checksums for inspection. The seed needs Git history.
clean-smoke:
	@set -e; root=$$(git rev-parse --show-toplevel); \
	out=$$(mktemp -d "$${TMPDIR:-/tmp}/rush-clean.XXXXXXXX"); \
	echo "Isolated build: $$out"; cd "$$root"; \
	git rev-parse HEAD > "$$out/revision"; \
	git ls-files --cached -z -- rush2 > "$$out/files"; \
	tar -cf "$$out/src.tar" --null -T "$$out/files"; \
	cd "$$out"; tar -xf src.tar; rm src.tar; \
	xargs -0 shasum -a 256 < files > manifest; shasum -a 256 manifest; \
	cd rush2; test ! -e build; \
	$(MAKE) RUSH1_GIT="$$root" RUSH1="$$PWD/build/seed" rush; \
	$(MAKE) -f tests/p1.mk smoke

smoke:
	@set -e; for t in atomic_wait sys/run/blocking_socket ml_complete ptx_tc hw_accel; do \
		echo "== $$t =="; exe="build/p1-$${t##*/}"; \
		./build/rush build "tests/$$t.rush" -o "$$exe"; "$$exe"; \
	done

# Generate the actual compiler package, including the embedded runtimes.
# Cross-building it checks the Windows bootstrap without needing Wine.
windows-self:
	@set -eu; out=$$(mktemp -d build/p1-windows.XXXXXXXX); \
	trap 'rm -rf "$$out"' EXIT; \
	./build/rush --allow fs.read --allow fs.write --allow proc --allow env tools/make.rush self "$$out/self"; \
	./build/rush build --target windows-x86_64 --std "$$out/self/std" "$$out/self/c" -o "$$out/rush.exe"; \
	test -s "$$out/rush.exe"

# Exercise the numerical mocks separately. Missing bindings must fail this target.
ml-mock:
	$(CC) -dynamiclib tests/gpu/fakecuda/fake_ml_libs.c -o build/p1-ml.dylib
	./build/rush build tests/hw_accel.rush -o build/p1-ml
	@set -e; lib="$$PWD/build/p1-ml.dylib"; \
	RUSH_CUBLAS_LIB="$$lib" RUSH_CUDNN_LIB="$$lib" RUSH_NCCL_LIB="$$lib" \
		./build/p1-ml > build/p1-ml.log || { cat build/p1-ml.log; exit 1; }; \
	cat build/p1-ml.log; \
	for name in cuBLAS cuDNN NCCL; do grep -q "^ok $$name " build/p1-ml.log; done

tc-emit:
	@mkdir -p build/tc
	@set -e; for t in $(TC80) $(TC89); do \
		./build/rush kernel --tc "$$t" > "build/tc/$$t.ptx"; \
	done

tc-assemble: tc-emit
	$(PTXAS) --version
	@set -e; for t in $(TC80) $(TC89); do \
		case "$$t" in mma_fp8) arch=sm_89;; *) arch=sm_80;; esac; \
		echo "$$t $$arch"; \
		$(PTXAS) -arch=$$arch "build/tc/$$t.ptx" -o "build/tc/$$t.cubin"; \
	done

# Optional host-only numerical check. No GPU or CUDA SDK needed.
.PHONY: tc-model
tc-model: tc-emit
	python3 tests/gpu/card/tc_check.py

# Trace the runtime return and compare the saved forward pass and gradients.
# Both targets also check the fallback after an injected device error.
.PHONY: flash-cpu flash-metal
flash-cpu:
	python3 tests/p1/flash.py build/rush

flash-metal:
	python3 tests/p1/flash.py build/rush --require-metal

# macOS arm64. Run from a fresh build so both embedded std and MCP are current.
.PHONY: regressions metal-check
regressions: metal-check pipe-drop flash-metal
	python3 tests/p1/run_filter.py build/rush
	python3 tests/p1/cuda_cache.py build/rush
	./build/rush build tests/p1/numbers.rush -o build/p1-numbers
	./build/p1-numbers
	./build/rush --interp tests/p1/numbers.rush
	./build/rush build tests/p1/contracts.rush -o build/p1-contracts
	./build/p1-contracts
	@set -e; for t in length scatter root count shape clamp float overflow both; do \
		case "$$t" in clamp|float) msg='contract not met';; overflow|both) msg='addition overflows';; *) msg='assertion failed';; esac; \
		rc=0; ./build/p1-contracts "$$t" 9 >build/p1-$$t.log 2>&1 || rc=$$?; \
		if [ "$$rc" != 101 ] || ! grep -q "^error: $$msg" build/p1-$$t.log; then cat build/p1-$$t.log; exit 1; fi; \
		echo "ok expected failure $$t"; \
	done
	python3 tests/p1/digest_blocks.py build/rush
	./build/rush build --verify -m bench/run.rush -o build/p1-bench
	python3 bench/test_reports.py build/p1-bench
	python3 tests/p1/shift_fix.py build/rush
	python3 tests/p1/undo.py build/rush
	python3 tests/p1/io.py build/rush
	python3 tests/p1/blocking.py build/rush

metal-check:
	@mkdir -p build
	$(CC) tests/p1/metal.c runtime/arm64/mps.S -o build/p1-metal
	./build/p1-metal
	sed 's/SEND commandStatus/mov x0, #5/' runtime/arm64/mps.S > build/p1-command-error.S
	$(CC) -DFAILED_COMMAND -Iruntime/arm64 tests/p1/metal.c build/p1-command-error.S -o build/p1-metal-error
	./build/p1-metal-error

.PHONY: pipe-drop
pipe-drop:
	./build/rush build tests/p1/drop.rush -o build/p1-drop
	@set -e; exe="$$PWD/build/p1-drop"; tmp=$$(mktemp -d); \
	(cd "$$tmp"; ulimit -n 128; "$$exe"; sleep 3; test ! -f leaked); \
	rmdir "$$tmp"; echo 'ok 64 drops under a 128 descriptor limit'
