# Reassemble the compiler itself for the host. Only the project's trusted
# sources enter this rule. User programs never pass through the build tools.
ARM_DIR := $(BUILD)/arm64
ARM_SRC := $(XDIR)/arm64
HOST := $(ARM_SRC)/host
HOST_INPUT := jit_compiler lexer comptime tokens io
HOST_LISTS := $(addprefix $(ARM_DIR)/,$(addsuffix .list,$(HOST_INPUT)))
HOST_LIB := $(addprefix $(HOST)/,registers.inc arithmetic.inc bits.inc memory.inc lanes.inc helpers.inc entry.inc)
ARM_FLAGS := -arch arm64 -mcpu=apple-m1 -Isrc/compiler -Isrc/runtime -Isrc/kernels
$(ARM_DIR): | $(BUILD)
	mkdir -p "$@"
vpath %.S src/compiler src/runtime
$(ARM_DIR)/%.pp: %.S $(ARM_SRC)/backend.mk | $(ARM_DIR)
	clang $(ARM_FLAGS) -DRUSH_AOT_ONLY -DRUSH_CROSS_X64 -E -P -MMD -MP -MT $@ -MF $@.d $< -o $@
-include $(wildcard $(ARM_DIR)/*.pp.d)
.SECONDARY: $(HOST_LISTS:.list=.pp)
$(ARM_DIR)/jit_compiler.list: $(STD_SOURCES)
$(ARM_DIR)/%.list: $(ARM_DIR)/%.pp $(ARM_SRC)/backend.mk
	clang -cc1as -triple arm64-apple-macos13 -target-cpu apple-m1 -filetype asm -show-encoding -o $@.mc $<
	@LC_ALL=C sed -E -e '/^[[:space:]]*;/d' -e '/^[[:space:]]*\.ascii/b' \
	    -e '/^Lvo_x1:/,/^\.Lvector_op:/s/^.*; encoding: \[([^]]+)\].*/ .byte \1/' \
	    -e 's/[[:space:]]*;.*//' -e 's/Ltmp([0-9]+)/L$*_tmp\1/g' \
	    -e '/^[[:space:]]*\.(globl|private_extern)/d' $@.mc >$@.raw
	@if test "$*" = io; then \
	    sed -n -e '1,/^_rush_write_i64:/p' -e '/^_rush_write_hex32:/,/^_rush_now_ns:/p' \
	      -e '/^\.Lhex_tbl:/{p;n;p;}' $@.raw >$@; \
	else mv $@.raw $@; fi
	@$(RM) $@.mc $@.raw

# Normalize the integrated assembler's canonical operands for the x86
# macros. Relocations always address local compiler labels or identity
# tokens from its own AOT symbol table. Preserve literal bytes verbatim.
$(ARM_DIR)/backend.s: $(HOST_LISTS) $(XDIR)/text_start.inc $(HOST_LIB) $(XDIR)/checksum_table.inc $(ARM_SRC)/backend.mk
	@cat $(XDIR)/text_start.inc $(HOST_LIB) >$@.tmp
	@echo '.const' >>$@.tmp
	@LC_ALL=C sed -nE 's/^[[:space:]]*\.quad[[:space:]]+(_rush_[a-zA-Z0-9_]+)$$/Ltarget\1: .byte 0/p' $(HOST_LISTS) | \
	    LC_ALL=C sort -u | grep -vE 'Ltarget_rush_(period_reduce|sum_recurrence|io_mtl_view_[fi]64):' >>$@.tmp
	@LC_ALL=C sed -E \
	    -e '/^[[:space:]]*\.ascii/b' \
	    -e 's/^([[:space:]]*\.quad[[:space:]]+)(_rush_)/\1Ltarget\2/' \
	    -e 's/^([[:space:]]*\.quad[[:space:]]+)Ltarget_rush_(period_reduce|sum_recurrence)$$/\1Lhost_rush_\2/' \
	    -e 's/^(_rush_)/Lhost\1/' \
	    -e '/^[[:space:]]*[a-z]/{' \
	    -e 's/^[[:space:]]+([a-z0-9.]+)[[:space:]]*/A_\1 /' \
	    -e 's/^(A_bl? )_/\1Lhost_/' \
	    -e 's/^(A_adrp [^,]+, )(_rush_)/\1Ltarget\2/' \
	    -e 's/___stdoutp/Lstream/g; s/___dso_handle/Lstream/g' \
	    -e '/^A_add .*@PAGEOFF/d; /^A_ldr .*@GOTPAGEOFF/d' \
	    -e 's/^A_adrp (.*)@(GOT)?PAGE$$/A_adr \1/;s/, [^,]*@PAGEOFF\]/]/' \
	    -e 's/^A_b\.([a-z]+) /jump \1,/' \
	    -e 's/^A_orr v/A_vorr v/;s/^A_ld1 /A_ldr /; s/\{ v/v/; s/ \}//' \
	    -e 's/v([0-9]+)\.[0-9]+[bhd]/q\1/g; s/^A_addv b0/A_addv q0/' \
	    -e 's/\], #([^ ]+)$$/, imm, 0, post, \1/; s/\]!/, pre/;s/[][]//g' \
	    -e 's/, (lsl|uxtw) #/, /;s/, lsr #/, -/;s/, uxtw$$//;s/, uxth$$/, -64/' \
	    -e '/^A_(mov|add|sub|subs|and|ands|orr|eor|cmp|cmn|ccmp|tst|lsl|lsr|asr|ror|ldr|ldp|ldur|ldrh|ldrb|str|strb|strh|stp) /s/^([^#]*), #/\1, imm, /' \
	    -e 's/#//g' -e '}' $(HOST_LISTS) >>$@.tmp
	@mv $@.tmp $@
$(BUILD)/backend.o: $(ARM_DIR)/backend.s
	$(XCC) -c -I$(XDIR) $< -o $@

$(BUILD)/launch.o: $(ARM_SRC)/launch.S $(ARM_SRC)/spawn.inc | $(BUILD)
	$(XCC) -Isrc/compiler -MMD -MP -c $< -o $@

.PHONY: arm64-runtime
arm64-runtime:
	$(MAKE) --no-print-directory ARCH=arm64 BUILD="$(ARM_DIR)" ASFLAGS="$(ARM_FLAGS) -MMD -MP" $(ARM_DIR)/obj/aot_main.o $(ARM_DIR)/librush_asm.a
	@cmp -s "$(ARM_DIR)/obj/aot_main.o" "$(ARM_DIR)/aot_main.o" || cp "$(ARM_DIR)/obj/aot_main.o" "$(ARM_DIR)/aot_main.o"
