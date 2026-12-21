# The existing resolver is a separately installed tool on both hosts.
# The compiler, CLI and runtime do not depend on Cargo or a Rust library.
LIBEXEC := $(BUILD)/libexec
PKG_TARGET := x86_64-apple-darwin
PKG_OUT ?= $(abspath $(BUILD))/pkg-target
PKG_SOURCES := tools/pkg/Cargo.toml tools/pkg/Cargo.lock $(wildcard tools/pkg/src/*.rs tools/pkg/src/*/*.rs tools/pkg/src/*/*/*.rs)
$(LIBEXEC):
	mkdir -p $@
.PHONY: pkg test-packages test-rush-pkg
pkg: $(LIBEXEC)/pkg
$(LIBEXEC)/pkg: $(PKG_SOURCES) | $(LIBEXEC)
	cargo build --locked --release --target $(PKG_TARGET) --target-dir "$(PKG_OUT)" --manifest-path tools/pkg/Cargo.toml
	cp "$(PKG_OUT)/$(PKG_TARGET)/release/pkg" "$@.tmp"
	mv "$@.tmp" "$@"
test-rush-pkg:
	PATH="$$(dirname "$$(xcrun --find git)"):$$PATH" cargo test --locked --target $(PKG_TARGET) --target-dir "$(PKG_OUT)" --manifest-path tools/pkg/Cargo.toml
test-packages: all pkg
	$(BUILD)/rush --io --threads 8 tests/rush/test_std_packages.r -- $(BUILD)

.PHONY: mcp doctor test-packages-aot test-package-loader
all: mcp doctor
mcp: $(LIBEXEC)/mcp
doctor: $(LIBEXEC)/doctor
$(LIBEXEC)/mcp $(LIBEXEC)/doctor: $(LIBEXEC)/%: tools/%.r $(BUILD)/rush $(BUILD)/aot_main.o $(BUILD)/librush_asm.a | $(LIBEXEC)
	$(BUILD)/rush --io --status --emit-asm $< >$(BUILD)/$*.s
	$(XCC) -Wl,-dead_strip $(BUILD)/$*.s $(BUILD)/aot_main.o $(BUILD)/librush_asm.a -o $@

test-packages-aot: all pkg
	@SDKROOT="$$(xcrun --show-sdk-path)" RUSH_TEST_CLANG="$$(xcrun --find clang)" $(BUILD)/rush --io --threads 8 tests/rush/test_std_packages.r -- "$(abspath $(BUILD))" --aot-x86_64

test-package-loader: $(BUILD)/rush pkg $(BUILD)/aot_main.o $(BUILD)/librush_asm.a
	@set -eu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	mkdir -p "$$dir/bin" "$$dir/libexec/rush"; cp "$<" "$$dir/bin/rush"; \
	ln -s "$(abspath $(LIBEXEC))/pkg" "$$dir/libexec/rush/pkg"; \
	ln "$$dir/bin/rush" "$$dir/libexec/rush/alias"; \
	ln -s "$$dir/bin/rush" "$$dir/launch"; \
	PATH=/nonexistent "$$dir/launch" pkg --cache-dir "$$dir/cache" workspace list >"$$dir/installed"; \
	"$<" pkg --cache-dir "$$dir/cache" workspace list >"$$dir/local"; \
	cmp "$$dir/local" "$$dir/installed"; grep -q uuid "$$dir/local"; \
	(cd "$$dir"; rc=0; bin/rush alias 2>/dev/null || rc=$$?; test "$$rc" = 1); \
	"$<" pkg --cache-dir "$$dir/cache" workspace check
	@set -eu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	export RUSH_HOME="$$dir/home"; unset RUSH_BIN; \
	cli="$(abspath $(BUILD))/rush"; cd "$$dir"; \
	"$$cli" new --bin app; cd app; "$$cli" pkg sync; "$$cli" pkg sync --offline --frozen; \
	"$$cli" pkg check --offline; test "$$("$$cli" run --offline)" = 0; \
	"$$cli" pkg build --offline --emit-asm -o "$$dir/app.s"; \
	$(XCC) "$$dir/app.s" "$(abspath $(BUILD))/aot_main.o" "$(abspath $(BUILD))/librush_asm.a" -o "$$dir/native"; \
	test "$$("$$dir/native")" = 0

.PHONY: hub test-systems
HUB_SRCS := $(wildcard packages/hub/cli/Rush.toml packages/hub/cli/src/*.r packages/hub/Rush.toml packages/hub/src/*.r packages/json/src/*.r packages/log/src/*.r packages/otlp/src/*.r)
hub: $(LIBEXEC)/hub
$(LIBEXEC)/hub: $(HUB_SRCS) $(BUILD)/rush $(LIBEXEC)/pkg $(BUILD)/aot_main.o $(BUILD)/librush_asm.a
	$(BUILD)/rush pkg --manifest-dir packages/hub/cli bundle --emit-program $(BUILD)/hub.r >/dev/null
	$(BUILD)/rush --io --status --emit-asm $(BUILD)/hub.r >$(BUILD)/hub.s
	$(XCC) -Wl,-dead_strip $(BUILD)/hub.s $(BUILD)/aot_main.o $(BUILD)/librush_asm.a -o $@

test-systems: REQUIRE_SYSTEMS := 1
# HTTP exercises a 20 ms token refill. Run the network suite after other
# compiler and linker workloads, preserving the same timing assertions.
test-systems: test-all test-package-loader test-rush-pkg test-parity-exec hub
	$(MAKE) --no-print-directory test-packages-aot
