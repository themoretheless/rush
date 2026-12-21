# The native runner checks the compile half of the shared fail_both cases.
.PHONY: test-ownership
test-all: test-ownership
test-ownership: $(BUILD)/test-ownership
	$(BUILD)/test-ownership

$(BUILD)/test-ownership: tests/asm/ownership_x64.S tests/cases/const.cases src/compiler/defs.inc $(BUILD)/librush_asm.a
	$(XCC) -Isrc/compiler -DEXPECT_REJECTIONS=$(shell grep -c '^=== case: .* | mode: fail_both ' tests/cases/const.cases) $< $(BUILD)/librush_asm.a -o $@
