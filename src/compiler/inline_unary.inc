// Unary integer aliases shared by the native x86 parser and ARM64 AOT.
// Each alias describes exactly one operation on the result register.
UNARY(incq,   "incq %rax",    9, 0x91000400)
UNARY(decq,   "decq %rax",    9, 0xd1000400)
UNARY(negq,   "negq %rax",    9, 0xcb0003e0)
UNARY(notq,   "notq %rax",    9, 0xaa2003e0)
UNARY(bswapq, "bswapq %rax", 11, 0xdac00c00)
