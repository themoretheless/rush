# Under Rosetta the system Homebrew prefix usually contains arm64 libraries.
# Use the Intel build's own test fixture only in tests. Never change the
# runtime loader or override an explicit path supplied by the caller.
ifeq ($(origin RUSH_SSL_DYLIB),undefined)
ifneq ($(wildcard $(BUILD)/openssl/libssl.3.dylib),)
test-packages test-packages-aot test-io-tls test-http test-quic: export RUSH_SSL_DYLIB := $(abspath $(BUILD)/openssl/libssl.3.dylib)
endif
endif

# Use a short-lived self-signed test identity on a local ephemeral port.
# Even when OpenSSL is absent, compile and link every intrinsic in both modes.
.PHONY: test-io-tls
test-all: test-io-tls
test-io-tls: $(BUILD)/rush $(BUILD)/aot_main.o $(BUILD)/librush_asm.a tests/rush/native_tls.r
	@set -eu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	src=tests/rush/native_tls.r; \
	"$<" --io --check "$$src"; \
	"$<" --io --emit-asm "$$src" >"$$dir/main.s"; \
	$(XCC) "$$dir/main.s" $(BUILD)/aot_main.o $(BUILD)/librush_asm.a -o "$$dir/program"; \
	probe=$$("$<" --io -e 'let c=io_tls_make(2,"","");if c>0 {io_tls_free(c)} else {c}'); \
	if test "$$probe" = -2; then echo 'Native TLS compiled, loopback skipped (x86_64 OpenSSL 3 unavailable)'; test "$(REQUIRE_SYSTEMS)" != 1; exit 0; fi; \
	test "$$probe" = 0; \
	printf '%s\n' '[req]' 'distinguished_name=dn' 'prompt=no' 'x509_extensions=ext' \
	    '[dn]' 'CN=localhost' '[ext]' 'subjectAltName=DNS:localhost,IP:127.0.0.1' >"$$dir/ssl.cnf"; \
	openssl req -config "$$dir/ssl.cnf" -newkey rsa:2048 -nodes -x509 -days 1 \
	    -keyout "$$dir/key" -out "$$dir/cert" 2>"$$dir/log" || { cat "$$dir/log"; exit 1; }; \
	openssl req -config "$$dir/ssl.cnf" -newkey rsa:2048 -nodes -x509 -days 1 \
	    -keyout "$$dir/other-key" -out "$$dir/other" 2>"$$dir/log" || { cat "$$dir/log"; exit 1; }; \
	cp "$$dir/cert" "$$dir/bundle"; \
	printf '%s\n' '-----BEGIN CERTIFICATE-----' '!!' '-----END CERTIFICATE-----' >>"$$dir/bundle"; \
	run_peer() { \
	    test "$$("$<" --io --timeout-ms 8000 "$$src" -- "$$dir/cert" "$$dir/key" "$$@")" = 42; \
	    test "$$(PATH=/nonexistent "$$dir/program" "$$dir/cert" "$$dir/key" "$$@")" = 42; \
	}; \
	run_peer localhost file; run_peer 127.0.0.1 memory "$$dir/bundle"; \
	run_peer incorrect.test memory "$$dir/bundle"; run_peer localhost nocert; \
	run_peer localhost optional; run_peer localhost untrusted "$$dir/other"; \
	echo 'Native TLS and mTLS loopback passed in JIT and AOT'
