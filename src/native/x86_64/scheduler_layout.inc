// Task descriptors belong to the arena and outlive their fiber slots.
// LINK is the caller-owned chain used for scope drainage and handle checks.
#define LINK 0
#define ENTRY 8
#define ARGC 16
#define END_ARENA 24
#define VALUE 32
#define ERROR 40
#define JOINED 48
#define CANCEL 49
#define DONE 52
#define ARGS 56
