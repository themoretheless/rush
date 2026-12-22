# Every code in the table of diagnostics has a text of its own. Shared by both
# architectures.
.PHONY: test-explain
test-explain: $(BUILD)/rush
	@set -eu; for code in $$(awk '/^\.Ld_c_e/ { gsub(/"/,"",$$3); print $$3 }' src/compiler/diagnostic_strings.inc); do \
	    "$<" --explain "$$code" | grep -qF "error[$$code]:"; \
	done; \
	rc=0; "$<" --explain E999 >/dev/null 2>&1 || rc=$$?; test "$$rc" = 1

# Static table coverage and an independent check of the public token stream.
.PHONY: test-tables test-same-helpers test-comptime-scan test-listed
test-same-helpers:
	@awk -f tests/same_helpers.awk tools/*.r tests/rush/*.r

test-tables: $(BUILD)/rush
	@awk -f tests/tables.awk src/compiler/defs.inc src/compiler/lexer/words.inc src/compiler/lexer/operators.inc src/compiler/io_builtins.inc src/native/x86_64/io_signatures.inc src/native/x86_64/metal_signatures.inc
	@test "$$("$<" --io tests/rush/lexer_checks.r)" = 75

# Room for the expansion is only reserved when the word is found in the source,
# sixteen bytes at a time: try it at every place within a block.
test-comptime-scan: $(BUILD)/rush
	@set -eu; for pad in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 31 32 33; do \
	    got=$$("$<" -e "$$(printf "%$${pad}s" '')comptime fn mk(N) { fn n\$${N}(a: int) -> int { return a * 7 + 1000003 * (a - 3) + 1234567 * (a - 2) } }; mk!(a); mk!(b); mk!(c); mk!(d); mk!(e); mk!(f); mk!(g); mk!(h); mk!(i); mk!(j); na(3) + nj(2)"); \
	    test "$$got" = 234599 || { echo "comptime after $$pad spaces: $$got"; exit 1; }; \
	done

# The kernels over bytes and columns against plain loops, with the arguments
# they have to refuse: one program, one answer on both architectures.
.PHONY: test-kernels
test-kernels: $(BUILD)/rush
	@test "$$("$<" --io tests/rush/kernel_checks.r)" = 1337

# Public functions no test reaches. The limit only goes down: a new function
# comes with a test, or takes the place of one that got its own.
COVERAGE_LIMIT := 0
.PHONY: test-coverage
test-coverage: $(BUILD)/rush
	@"$<" --io tools/coverage.r -- $(COVERAGE_LIMIT) $(wildcard packages/*/src/*.r) $(STD_SOURCES) -- \
	    $(wildcard packages/*/tests/*.r packages/*/examples/*.r packages/*/examples/*/src/*.r tests/*/*.r tests/cases/*.cases examples/*.r)

# The formatter: a sample with everything it knows, twice, since a second run
# has nothing left to do; then the files that are kept in its layout.
.PHONY: test-fmt
test-fmt: $(BUILD)/rush
	@set -eu; dir=$$(mktemp -d); trap 'unlink "$$dir/a.r"; rmdir "$$dir"' EXIT; \
	cp tests/rush/fmt_input.txt "$$dir/a.r"; \
	"$<" --io tools/fmt.r -- "$$dir/a.r" >/dev/null; cmp "$$dir/a.r" tests/rush/fmt_output.txt; \
	"$<" --io tools/fmt.r -- --check "$$dir/a.r"
	@"$<" --io tools/fmt.r -- --check $(wildcard tools/*.r examples/*.r)

# A new file of checks has to be run by something
test-listed:
	@set -eu; for f in tests/rush/*_checks.r; do grep -q "$$f" Makefile tests/metal.mk src/native/x86_64/shared_test.mk || { echo "$$f is not run by the Makefile"; exit 1; }; done

# Test both implementations through the same public header and packed data.
ABI_TESTS := $(addprefix $(BUILD)/abi-,abi_smoke exec_threads gather_alias packed)
$(BUILD)/abi-%: tests/c/%.c include/rush.h $(BUILD)/librush_asm.a
	$(CC) -arch $(ARCH) -std=c11 -Wall -Wextra -Werror -pedantic -Iinclude $< $(BUILD)/librush_asm.a -o $@

.PHONY: test-c-abi
test-c-abi: $(ABI_TESTS)
	@set -e; for bin in $^; do "$$bin"; done
	c++ -arch $(ARCH) -std=c++17 -Wall -Wextra -Werror -Iinclude -x c++ -fsyntax-only include/rush.h
