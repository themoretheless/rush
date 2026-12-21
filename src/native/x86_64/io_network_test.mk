# Use only the existing loopback fixtures. The OS chooses a free local port.
.PHONY: test-io-network
test-all: test-io-network
test-io-network: $(BUILD)/rush $(BUILD)/aot_main.o $(BUILD)/librush_asm.a tests/cases/io_snippets.cases
	@set -eu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	extract_network_case() { \
	    awk -v name="$$1" '/^=== / { active=($$3==name); next } active' tests/cases/io_snippets.cases >"$$dir/source.r"; \
	    test -s "$$dir/source.r"; \
	}; \
	for op in listen dial accept socket shutdown; do \
	    extract_network_case "net_gate_$$op"; \
	    for flag in --check --emit-asm; do \
	        rc=0; "$<" "$$flag" "$$dir/source.r" >"$$dir/out" 2>/dev/null || rc=$$?; \
	        test "$$rc" = 1; test ! -s "$$dir/out"; \
	    done; \
	done; \
	run_network_case() { \
	    name=$$1; shift; extract_network_case "$$name"; \
	    expected=$$(awk -v n="$$name" '/^=== case:/ && $$3==n {print $$NF}' tests/cases/io_snippets.cases); \
	    test -n "$$expected"; \
	    result=$$("$<" --io --timeout-ms 6000 "$$dir/source.r" -- "$$@"); \
	    test "$$result" = "$$expected" || { echo "Failed JIT $$name got $$result"; exit 1; }; \
	    "$<" --io --emit-asm "$$dir/source.r" >"$$dir/main.s"; \
	    $(XCC) "$$dir/main.s" $(BUILD)/aot_main.o $(BUILD)/librush_asm.a -o "$$dir/program"; \
	    result=$$(PATH=/nonexistent "$$dir/program" "$$@"); \
	    test "$$result" = "$$expected" || { echo "Failed AOT $$name got $$result"; exit 1; }; \
	}; \
	for i in 1 2 3 4 5 6 7; do run_network_case "net_bad_$$i"; done; \
	run_network_case tcp_loopback_v4 127.0.0.1; \
	run_network_case tcp_loopback_v6 ::1; \
	echo "Native x86_64 TCP passed 5 I/O gates, 7 invalid inputs and IPv4/IPv6 loopback in JIT and AOT"
