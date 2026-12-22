// The build puts this ahead of every assembly file. A call to an L label
// needs a symbol somewhere before the label: without one the assembler emits a
// relocation against the section, which the linker of Xcode 16 rejects.
.text
_rx_text:
