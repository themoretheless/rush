XDIR := src/native/x86_64
BUILD := build/x86_64
XCC := clang -arch x86_64
XAS := $(XCC) -include src/native/x86_64/text_start.inc -Isrc/compiler
# Ordered LPT-first (largest translation units first) for parallel builds.
CORE := $(addprefix $(BUILD)/,lexer.o compiler.o io.o report.o scheduler.o runtime.o emit.o diagnostics.o threads.o parallel.o session.o channel.o host.o json.o packed.o simd.o exec.o lazy_imports.o)
.PHONY: all test test-all clean
all: $(BUILD)/rush $(BUILD)/aot_main.o $(BUILD)/librush_asm.a $(BUILD)/librush_asm.dylib
$(BUILD):
	mkdir -p $@
$(BUILD)/%.o: $(XDIR)/%.S | $(BUILD)
	$(XAS) -MMD -MP -MF $@.dep -DRUSH_VERSION='"$(shell cat VERSION)"' -c $< -o $@
	mv -f $@.dep $(@:.o=.d)
$(BUILD)/main.o: VERSION
$(BUILD)/lexer.o $(BUILD)/probe-lexer.o: $(STD_SOURCES)
$(BUILD)/print.o: $(XDIR)/print.s | $(BUILD)
	$(XCC) -c $< -o $@
include $(XDIR)/arm64/backend.mk
include $(XDIR)/arm64/launch_test.mk
all: arm64-runtime
CLI_OBJECTS := $(BUILD)/backend.o $(BUILD)/launch.o $(BUILD)/cross.o $(BUILD)/decode.o $(BUILD)/disasm.o $(BUILD)/tools.o $(BUILD)/debug.o $(BUILD)/timeout.o $(BUILD)/main.o $(BUILD)/print.o $(CORE)
$(BUILD)/rush: $(CLI_OBJECTS) | arm64-runtime
	$(XCC) -Wl,-dead_strip $^ -o $@
$(BUILD)/librush_asm.a: $(CORE) $(BUILD)/print.o
	ZERO_AR_DATE=1 libtool -static -o $@ $^
$(BUILD)/librush_asm.dylib: $(CORE)
	$(XCC) -dynamiclib -Wl,-install_name,@rpath/librush_asm.dylib $^ -o $@
-include $(wildcard $(BUILD)/*.d)

NATIVE_CASES := x64 native_x64 native_io native_numbers tuple record enum native_arrays native_io_more native_codegen native_types native_modules native_kernels native_diagnostics impl_ops_collections native_views native_region_scope native_parallel
$(BUILD)/native-tests.o: tests/asm/native_x64.S $(addprefix tests/cases/,$(addsuffix .cases,$(NATIVE_CASES))) | $(BUILD)
	$(XAS) -MMD -MP -c $< -o $@
$(BUILD)/test-static: $(BUILD)/native-tests.o $(BUILD)/librush_asm.a
	$(XCC) $^ -o $@
$(BUILD)/test-dynamic: $(BUILD)/native-tests.o $(BUILD)/librush_asm.dylib
	$(XCC) $^ -Wl,-rpath,@loader_path -o $@
test: all $(BUILD)/test-static $(BUILD)/test-dynamic
	env -u RUSH_TOOL_MOCK $(BUILD)/test-static
	env -u RUSH_TOOL_MOCK $(BUILD)/test-dynamic
	@test "$$($(BUILD)/rush --isa)" = x86_64
	@test "$$(printf '40 + 2' | $(BUILD)/rush -)" = 42
	@test "$$(PATH=/nonexistent $(BUILD)/rush -e '1.5 + 2.5')" = 4
	@$(BUILD)/rush --check -e '1/0'
	@$(BUILD)/rush --status -e '42'; test $$? -eq 42
$(BUILD)/test-loops: tests/asm/native_x64.S tests/cases/loops.cases $(BUILD)/librush_asm.a src/compiler/defs.inc
	$(XCC) -Isrc/compiler -DLOOP_CASES $< $(BUILD)/librush_asm.a -o $@
.PHONY: test-loops
test-loops: $(BUILD)/test-loops
	env -u RUSH_TOOL_MOCK $(BUILD)/test-loops
# A private import must point downwards. Check the actual Mach-O objects,
# including the CLI, so a new reverse edge fails before it can form a cycle.
.PHONY: test-dag
test-dag: $(BUILD)/aot_main.o $(CLI_OBJECTS)
	@nm -g $^ | awk 'BEGIN { \
	    level["main"]=7; level["debug"]=level["session"]=level["aot_main"]=6; level["runtime"]=5; \
	    level["compiler"]=level["emit"]=4; level["exec"]=level["parallel"]=3; \
	    level["cross"]=3; level["launch"]=level["disasm"]=level["threads"]=level["channel"]=level["io"]=2; \
	    split("backend decode tools timeout json diagnostics report print lexer packed simd scheduler host", leaves, " "); level["lazy_imports"]=0; \
	    for (i in leaves) level[leaves[i]]=1 \
	} /\.o:$$/ { \
	    obj=$$0; sub(/^.*\//,"",obj); sub(/\.o:$$/,"",obj); seen[obj]=1; next \
	} $$NF ~ /^_(rush|rx)_/ && $$NF!="_rush_aot_program" { \
	    if ($$1=="U") { from[++n]=obj; sym[n]=$$NF } else owner[$$NF]=obj \
	} END { \
	    for (obj in level) if (!(obj in seen)) { print "Missing object",obj; bad=1 } \
	    for (i=1;i<=n;i++) { \
	        dep=owner[sym[i]]; \
	        if (!(dep in level) || level[from[i]]<=level[dep]) { \
	            print "Invalid dependency",from[i],"->",dep,sym[i]; bad=1 \
	        } \
	    } \
	    exit (bad || !n) \
	}'
test-all: test test-loops test-dag test-alloc test-c-abi
clean:
	$(RM) $(ARM_DIR)/obj/*.o $(ARM_DIR)/obj/*.d $(ARM_DIR)/aot_main.o $(ARM_DIR)/librush_asm.a
	$(RM) $(ARM_DIR)/backend.s $(ARM_DIR)/backend.s.tmp $(ARM_DIR)/*.list $(ARM_DIR)/*.pp $(ARM_DIR)/*.pp.d $(ARM_DIR)/*.mc $(ARM_DIR)/*.raw
	$(RM) $(addprefix $(LIBEXEC)/,pkg mcp doctor hub) $(addprefix $(BUILD)/,mcp.s doctor.s hub.s hub.r)
	$(RM) $(BUILD)/*.o $(BUILD)/*.d $(BUILD)/*.dep $(BUILD)/rush $(BUILD)/rush-small $(BUILD)/librush_asm.a $(BUILD)/librush_asm.dylib $(BUILD)/test-static $(BUILD)/test-dynamic $(BUILD)/test-loops $(BUILD)/test-ownership $(BUILD)/bench-native $(BUILD)/bench-arena $(BUILD)/bench-single


include $(XDIR)/aot_test.mk
include $(XDIR)/io_test.mk
include $(XDIR)/io_network_test.mk
include $(XDIR)/io_tls_test.mk
include $(XDIR)/debug_test.mk $(XDIR)/metal_test.mk $(XDIR)/scheduler_test.mk
include $(XDIR)/ownership_test.mk
# Instrument only direct allocator calls from Rush, never libSystem internals.
PROBES := -D_malloc=_rx_malloc_probe -D_calloc=_rx_calloc_probe -D_mmap=_rx_mmap_probe
PROBE_CORE := $(patsubst $(BUILD)/%.o,$(BUILD)/probe-%.o,$(CORE))
$(BUILD)/probe-%.o: $(XDIR)/%.S | $(BUILD)
	$(XAS) -MMD -MP $(PROBES) -c $< -o $@
$(BUILD)/bench-native: tests/asm/bench_x64.S $(PROBE_CORE)
	$(XCC) -DRX_COUNT $^ -o $@
$(BUILD)/bench-arena: tests/asm/bench_x64.S $(PROBE_CORE)
	$(XCC) -DRX_COUNT -DCOUNT=64 -DREPEATS=8 $^ -o $@
$(BUILD)/bench-single: tests/asm/bench_x64.S $(PROBE_CORE)
	$(XCC) -DRX_COUNT -DCOUNT=1 -DREPEATS=4096 $^ -o $@
SCALAR_EXPR := let x=7; x*6
BUFFER_EXPR := mut a=i64_buf(16);a[1]=a[1]+42;a[1]
STRING_EXPR := let a="*";a[0]
FUNCTION_EXPR := fn f(a:int,b:int)->int{return a*b};f(7,6)
ARENA_EXPR := mut n=0;for i in 0..96{mut a=i64_buf(4);a[0]=i;n+=a[0]};n-4518
.PHONY: bench-native bench-single test-alloc
bench-single: $(BUILD)/bench-single
	@set -e; for expr in '$(SCALAR_EXPR)' '$(BUFFER_EXPR)' '$(STRING_EXPR)' '$(FUNCTION_EXPR)' '$(ARENA_EXPR)'; do "$<" "$$expr"; done

bench-native: $(BUILD)/bench-native $(BUILD)/bench-arena
	$(BUILD)/bench-native '$(SCALAR_EXPR)'
	$(BUILD)/bench-arena '$(BUFFER_EXPR)'
	$(BUILD)/bench-arena '$(STRING_EXPR)'
	$(BUILD)/bench-native '$(FUNCTION_EXPR)'
	$(BUILD)/bench-arena '$(ARENA_EXPR)'

# Keep timing out of the pass condition. Check every warmed sample for
# direct heap calls and the number of mappings per compile and per batch.
# Fill every cell at both capacity limits and across the transition. The
# next invocation must see only zeros, including its final partial block.
# Groups of four stay within the trip budget. Buffer misses return zero.
test-alloc: $(BUILD)/bench-arena
	@set -e; check_allocations() { \
	    samples=$$("$<" "$$1"); \
	    printf '%s\n' "$$samples" | awk -v maps="$$2" '\
	        $$3!="compile_heap=0" || $$4!="compile_maps=200" || \
	        $$5!="batch_heap=0" || $$6!=("batch_maps=" maps) { print; bad=1 } \
	        END { exit (bad || NR!=11) }'; \
	}; \
	check_allocations 'let k=40;let f=(x:int)=>x+k;f.call(2)' 0; \
	check_allocations 'range_iter(0,42) | par_count()' 0; \
	check_allocations 'let r=(0..84).step(2).rev();len(r)' 0; \
	check_allocations '(0..84).step(2) | count()' 0; \
	check_allocations 'let a=i64_buf[41,1];a[0]+a[1]' 0; \
	check_allocations 'mut a=i64_buf(8);let b=i64_buf[a[2]+31,11];b[0]+b[1]' 0; \
	check_allocations 'let a=i64_buf[10,20,30];let b=i64_buf[5,7];buf_iter(a)|zip(b)|map((x,y)=>x+y)|sum()' 0; \
	check_allocations 'let a=i64_buf[10,17,29];buf_iter(a)|batch(2)|map(b=>len(b)+b[0])|sum()' 0; \
	check_allocations 'let a=i64_buf[11,31];buf_iter(a)|batch(1)|map(x=>{let b=i64_buf[x[0]];return b[0]})|sum()' 8; \
	check_allocations 'let a=i64_buf[11,31];buf_iter(a)|zip(a)|map((x,y)=>{mut b=i64_buf(1);b[0]=y;return b[0]})|sum()' 8; \
	check_allocations '$(SCALAR_EXPR)' 0; \
	check_allocations 'mut a=i64_buf(14);a[13]=a[13]+42;a[13]' 0; \
	check_allocations 'mut a=i64_buf(15);a[14]=a[14]+42;a[14]' 0; \
	check_allocations 'mut a=i64_buf(4);mut b=i64_buf(7);a[3]=21;b[6]=21;a[3]+b[6]' 0; \
	check_allocations '$(BUFFER_EXPR)' 0; \
	check_allocations 'let n=16;mut a=i64_buf(n);a[1]=a[1]+42;a[1]' 8; \
	check_allocations 'mut a=i64_buf(111);a[110]=42;a[110]' 0; \
	check_allocations 'mut a=i64_buf(1006);a[1005]=42;a[1005]' 0; \
	check_allocations 'mut a=i64_buf(1007);a[1006]=42;a[1006]' 8; \
	check_allocations 'mut a=i64_buf(110);a[109]+=42;a[109]' 0; \
	for n in 110 111 1006; do \
	    check_allocations "mut a=i64_buf($$n);mut stale=0;for i in 0..$$(((n+3)/4)){let j=i*4;stale+=a[j]+a[j+1]+a[j+2]+a[j+3]};buf_fill(a,1);42+stale" 0; \
	done; \
	check_allocations 'mut a=i64_buf(1);mut b=i64_buf(1);b[0]=42;b[0]' 0; \
	check_allocations 'mut n=0;for i in 0..3{mut b=i64_buf(1);i+=1;n+=21};n' 8; \
	check_allocations 'mut n=0;for i in 0..150{mut b=i64_buf(4);b[1]=42;n=b[1]};n' 8; \
	check_allocations '$(FUNCTION_EXPR)' 0; \
	check_allocations '$(ARENA_EXPR)' 0; \
	check_allocations '$(STRING_EXPR)' 0

# Force both retry paths without reducing the production code limit.
$(BUILD)/short-runtime.o: $(XDIR)/runtime.S | $(BUILD)
	$(XAS) -MMD -MP -DSHORT_CODE=4096 -DSHORT_FNS=2 -c $< -o $@
$(BUILD)/rush-small: $(subst $(BUILD)/runtime.o,$(BUILD)/short-runtime.o,$(CLI_OBJECTS))
	$(XCC) -Wl,-dead_strip $^ -o $@
.PHONY: test-code-window
test-all: test-code-window test-explain test-tables test-same-helpers test-kernels test-coverage test-fmt test-comptime-scan
test-code-window: $(BUILD)/rush $(BUILD)/rush-small
	@set -eu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	body=$$(awk 'BEGIN {for(i=0;i<185;i++)printf "b[0];"}'); \
	for src in 'fn a(){1};fn b(){2};fn c(){39};a()+b()+c()' 'len(type_name(1))+39' "mut b=i64_buf(1);b[0]=42;$$body b[0]"; do \
	    test "$$($(BUILD)/rush-small -e "$$src")" = 42; \
	    "$<" --emit-asm -e "$$src" >"$$dir/full"; \
	    $(BUILD)/rush-small --emit-asm -e "$$src" >"$$dir/short"; \
	    cmp "$$dir/full" "$$dir/short"; \
	done

include $(XDIR)/shared_test.mk
include $(XDIR)/parity_test.mk
include $(XDIR)/cross_parity.mk
include $(XDIR)/package.mk
include $(XDIR)/cross_test.mk
