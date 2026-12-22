# Every code in the table of diagnostics has a text of its own. Shared by both
# architectures.
.PHONY: test-explain
test-explain: $(BUILD)/rush
	@set -eu; for code in $$(awk '/^\.Ld_c_e/ { gsub(/"/,"",$$3); print $$3 }' src/compiler/diagnostic_strings.inc); do \
	    "$<" --explain "$$code" | grep -qF "error[$$code]:"; \
	done; \
	rc=0; "$<" --explain E999 >/dev/null 2>&1 || rc=$$?; test "$$rc" = 1

# Both compilers keep these tables for themselves
.PHONY: test-tables test-same-helpers test-comptime-scan test-listed
test-same-helpers:
	@awk -f tests/same_helpers.awk tools/*.r tests/rush/*.r

test-tables:
	@awk -f tests/tables.awk src/compiler/lexer/keywords.inc src/native/x86_64/lexer_scan.inc src/compiler/io_builtins.inc src/native/x86_64/io_signatures.inc src/native/x86_64/metal_signatures.inc

# Room for the expansion is only reserved when the word is found in the source,
# sixteen bytes at a time: try it at every place within a block.
test-comptime-scan: $(BUILD)/rush
	@set -eu; for pad in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 31 32 33; do \
	    got=$$("$<" -e "$$(printf "%$${pad}s" '')comptime fn mk(N) { fn n\$${N}(a: int) -> int { return a * 7 + 1000003 * (a - 3) + 1234567 * (a - 2) } }; mk!(a); mk!(b); mk!(c); mk!(d); mk!(e); mk!(f); mk!(g); mk!(h); mk!(i); mk!(j); na(3) + nj(2)"); \
	    test "$$got" = 234599 || { echo "comptime after $$pad spaces: $$got"; exit 1; }; \
	done

# A new file of checks has to be run by something
test-listed:
	@set -eu; for f in tests/rush/*_checks.r; do grep -q "$$f" Makefile || { echo "$$f is not run by the Makefile"; exit 1; }; done
