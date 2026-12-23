// ptxi_check FILE.ptx...     says whether each file is valid, exit code 1 when one is not
// ptxi_check -cases FILE     many small texts in one file: first the frame of a module with a line BODY, then the cases.
//                            A line "== words" begins one whose message has to hold these words, "== valid" one that has to be
//                            valid; "==! words" brings a whole module of its own
#include "ptxi.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static uint64_t alloc(void *user, uint64_t size, uint64_t align, uint8_t **host) {
    void **list = user, **p = malloc(size + 16); (void)align;     // all pieces hang on one chain
    p[0] = *list; *list = p; *host = (uint8_t *)(p + 2); return (uint64_t)(uintptr_t)*host;
}
static void release(void **list) { while (*list) { void **p = *list; *list = p[0]; free(p); } }
static char *read_all(const char *path, size_t *n) {
    FILE *f = fopen(path, "rb"); if (!f) return 0;
    size_t room = 1 << 16; char *t = malloc(room); *n = 0;
    for (size_t k; (k = fread(t + *n, 1, room - *n - 1, f)) > 0;) { *n += k; if (room - *n < 2) t = realloc(t, room *= 2); }
    fclose(f); t[*n] = 0; return t;
}
static int check(const char *t, size_t n, char *log, size_t room, char *name) {
    void *list = 0; PtxMemory mem = { &list, 0, alloc };
    PtxModule *m = ptx_load(t, n, 0, &mem, log, room);
    if (m && name) snprintf(name, 300, "%s", ptx_entry_name(ptx_entry_at(m, 0)));
    ptx_free(m); release(&list); return m != 0;
}
static int cases(const char *path) {
    size_t n; char *t = read_all(path, &n); if (!t) { printf("%s: cannot read\n", path); return 1; }
    char *p = strstr(t, "\n=="); if (!p) { printf("%s: no cases\n", path); return 1; }
    *p++ = 0;
    char *hole = strstr(t, "BODY"); if (!hole) { printf("%s: no BODY\n", path); return 1; }
    int done = 0, bad = 0; setvbuf(stdout, 0, _IOLBF, 0);
    while (p && *p) {
        int whole = p[2] == '!'; char *words = p + (whole ? 4 : 3), *body = strchr(p, '\n'), *next;
        if (!body) break;
        next = strstr(body, "\n==");                            // it may begin right here: a case without a text
        *body = 0; if (next == body) body = ""; else { body++; if (next) *next = 0; }
        size_t room = strlen(t) + strlen(body) + 8; char *text = malloc(room), log[600] = "", name[300];
        if (whole) snprintf(text, room, "%s\n", body); else snprintf(text, room, "%.*s%s\n%s\n", (int)(hole - t), t, body, hole + 4);
        int good = check(text, strlen(text), log, sizeof log, name), want = !strcmp(words, "valid");
        if (good != want || (!good && !strstr(log, words))) { bad++; printf("%s: expected '%s', got '%s' for\n%s\n", path, words, good ? "valid" : log, body); }
        done++; free(text); p = next ? next + 1 : 0;
    }
    printf("%d texts, %d with another answer than expected\n", done, bad); free(t); return bad > 0 || !done;
}
int main(int n, char **v) {
    if (n == 3 && !strcmp(v[1], "-cases")) return cases(v[2]);
    int bad = 0;
    for (int i = 1; i < n; i++) {
        size_t k; char log[600], name[300], *t = read_all(v[i], &k); if (!t) { printf("%s: cannot read\n", v[i]); bad = 1; continue; }
        if (check(t, k, log, sizeof log, name)) printf("%s: valid, %s\n", v[i], name); else { printf("%s: %s\n", v[i], log); bad = 1; }
        free(t);
    }
    return bad;
}
