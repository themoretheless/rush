# Keep the complete sample, including busy intervals. The strict target
# classifies a whole run, never a selected subset of individual timings.
BENCH_SAMPLES ?= 21
.PHONY: bench-samples bench-quiet
bench-samples bench-quiet: $(BUILD)/rush $(LIBEXEC)/bench bench/samples.awk
	@set -eu; export LC_ALL=C; unset RUSH_THREADS; \
	dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	test "$(BENCH_SAMPLES)" -gt 0; \
	shasum -a 256 "$(LIBEXEC)/bench" >&2; \
	"$<" bench >"$$dir/warmup"; \
	i=0; quiet=1; while test "$$i" -lt "$(BENCH_SAMPLES)"; do \
	    i=$$((i+1)); \
	    top -l 2 -s 1 -n 0 >"$$dir/cpu"; \
	    idle=$$(awk '/CPU usage:/ {v=$$(NF-1)} END {sub(/%/,"",v); if(v=="")exit 1; print v}' "$$dir/cpu"); \
	    load=$$(sysctl -n vm.loadavg | awk '{print $$2}'); \
	    awk -v v="$$idle" 'BEGIN {exit !(v>=90)}' || quiet=0; \
	    "$<" bench >"$$dir/run"; \
	    awk -v n="$$i" -v idle="$$idle" -v load="$$load" -f bench/samples.awk "$$dir/run"; \
	done; \
	if test "$@" = bench-quiet && { test "$$quiet" != 1 || test "$$i" -lt 21; }; then \
	    echo 'Quiet run needs at least 21 samples with >=90% idle before each sample.' >&2; exit 1; \
	fi
