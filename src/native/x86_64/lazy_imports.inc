// The names src/runtime/lazy_imports.inc keeps out of the import table. Three
// of them carry a suffix on x86-64, which the preprocessor cannot name:
// io_directory.inc calls _rush_lazy_readdir and the like itself.
#include "../../runtime/lazy_imports.inc"
