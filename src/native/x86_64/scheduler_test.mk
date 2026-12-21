.PHONY: test-async test-scheduler
test-all: test-async test-scheduler
test-async: $(BUILD)/rush $(BUILD)/aot_main.o $(BUILD)/librush_asm.a tests/rush/test_async_net.r
	@SDKROOT="$$(xcrun --show-sdk-path)" "$<" --io --threads 4 --timeout-ms 30000 tests/rush/test_async_net.r -- "$(abspath $(BUILD))" x86_64 "$$(xcrun --find clang)"

# A single worker must be able to unblock its own parent. Test both the
# CLI and C ABI, including reuse of the session after a failed child.
test-scheduler: $(BUILD)/rush $(BUILD)/librush_asm.a $(BUILD)/bench-arena tests/asm/scheduler_x64.S
	@set -eu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	$(XCC) tests/asm/scheduler_x64.S $(BUILD)/librush_asm.a -o "$$dir/session"; \
	"$$dir/session"; \
	for n in 1 2 8 128; do \
	    test "$$("$<" --threads "$$n" -e 'num_threads()')" = "$$n"; \
	    test "$$("$<" --threads "$$n" --timeout-ms 5000 -e 'let c=chan(2);let t=spawn {let r=spawn {recv(c)};let w=spawn {send(c,42);0};await r + await w};await t')" = 42; \
	done; \
	for n in 0 129 -1; do \
	    rc=0; "$<" --threads "$$n" -e 42 >/dev/null 2>&1 || rc=$$?; test "$$rc" = 1; \
	done; \
	rc=0; "$<" --check -e 'let t=spawn {io_sleep(1)};await t' 2>/dev/null || rc=$$?; test "$$rc" = 1; \
	for src in \
	    'fn f(m:Mutex<int>)->int{return m.lock(x=>x)};let m=mutex(0);m.lock(a=>f(m))' \
	    'let c=chan(2);let r=spawn {recv(c)};let t=spawn {1/0};await r' \
	    'let t=spawn {io_sleep(10000)};io_sleep(10);1/0' \
	    'fn dive(n:int)->int {if n<1 {return 0};return 1+dive(n-1)};let t=spawn dive(5000);await t' \
	    'fn nest(d:int)->int {if d<=0 {return 1};let t=spawn nest(d-1);return 1+t};nest(257)'; do \
	    rc=0; "$<" --io --threads 1 --timeout-ms 2000 -e "$$src" 2>"$$dir/err" || rc=$$?; \
	    test "$$rc" = 1; grep -qx 'rush: runtime error' "$$dir/err"; \
	done
	@set -eu; run() { "$<" --io --threads 1 --timeout-ms 5000 -e "$$1"; }; \
	test "$$(run 'mut close=41;let c=chan(2);close(c);close+1')" = 42; \
	test "$$(run 'use math;mut t=cancel_token(0);42+t.cancel_check()')" = 42; \
	test "$$(run 'let m=mutex(0);let a=spawn {m.lock(x=>{io_sleep(10);x+=40;0})};let b=spawn {m.lock(x=>{x+=2;0})};task_all(a,b);m.lock(x=>x)')" = 42; \
	test "$$(run 'let t=spawn {let a=spawn {io_sleep(100);7};let b=spawn {io_sleep(1);42};task_race(a,b)};await t')" = 42; \
	test "$$(run 'io_wait(1,0,0)')" = -22; test "$$(run 'io_sleep(-1)')" = -22; \
	test "$$(run 'let s=io_listen("127.0.0.1",0,4);let p=io_socket(s,1);let a=spawn {io_wait(s,1,2)};let b=spawn {io_wait(s,1,1500)};let c=spawn {io_wait(s,1,1500)};let d=spawn {io_sleep(25);io_net_dial("127.0.0.1",p,500)};let n=(await a)*100+await b+await c;io_close(await d);io_close(s);n')" = 2
	@$(BUILD)/bench-arena 'let t=spawn {42};await t' | awk '\
	    $$3!="compile_heap=0" || $$4!="compile_maps=200" || \
	    $$5!="batch_heap=0" || $$6!="batch_maps=8" { print; bad=1 } \
	    END { exit (bad || NR!=11) }'

# OpenSSL 3.5 adds the QUIC server API. Keep the explicit HTTP target
# strict. A host without that library can still check the ABI and gates.
.PHONY: test-http test-quic
# The HTTP/3 assertions time complete child processes, including startup.
# Run after the suite's linker workloads with the original 800 ms limit.
test-all:
	$(MAKE) --no-print-directory REQUIRE_SYSTEMS="$(REQUIRE_SYSTEMS)" test-quic
test-http: $(BUILD)/rush $(BUILD)/aot_main.o $(BUILD)/librush_asm.a tests/rush/test_http23.r
	@SDKROOT="$$(xcrun --show-sdk-path)" "$<" --io --threads 4 --timeout-ms 45000 tests/rush/test_http23.r -- "$(abspath $(BUILD))" x86_64 "$$(xcrun --find clang)"
test-quic: $(BUILD)/rush $(BUILD)/aot_main.o $(BUILD)/librush_asm.a
	@set -eu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	"$<" --io --emit-asm examples/http3_client.r >"$$dir/main.s"; \
	$(XCC) "$$dir/main.s" $(BUILD)/aot_main.o $(BUILD)/librush_asm.a -o "$$dir/program"; \
	rc=0; "$<" --check -e 'io_quic_ctx(2,"","","h3")' 2>/dev/null || rc=$$?; test "$$rc" = 1; \
	for src in 'io_quic_ctx(5,"","","h3")' 'io_quic_ctx(2,"","","")' 'io_quic_read(-1,u8_buf(8),0,8,1)' \
	    'io_quic_write(-1,u8_buf(4),3,2,1,1)' 'io_quic_port(-1)' 'io_quic_close(0)'; do \
	    test "$$("$<" --io -e "$$src")" = -22; \
	done; \
	probe=$$("$<" --io -e 'let c=io_quic_ctx(2,"","","h3");if c>0 {assert(io_quic_close(c)==0);assert(io_quic_close(c)==-22);0} else {c}'); \
	if test "$$probe" = -2; then echo 'QUIC ABI checked, loopback requires x86_64 OpenSSL 3.5'; test "$(REQUIRE_SYSTEMS)" != 1; exit 0; fi; \
	test "$$probe" = 0; \
	$(MAKE) --no-print-directory test-http
