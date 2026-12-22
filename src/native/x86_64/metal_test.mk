include tests/metal.mk

.PHONY: test-metal-bytes
test-all: test-metal-bytes
test-metal-bytes: tests/asm/metal_bytes_x64.S $(XDIR)/io_scratch.inc $(XDIR)/text_start.inc
	@set -eu; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	$(XAS) -I$(XDIR) "$<" -o "$$dir/bytes"; "$$dir/bytes"
