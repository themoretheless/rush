/* Native zero-dependency MCP Code Mode stdio server for Rush (`rush-mcp`). */
#include <ctype.h>
#include <libgen.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

typedef struct {
    char *data;
    size_t len;
    size_t cap;
} StrBuf;

static void sb_init(StrBuf *sb) {
    sb->cap = 256;
    sb->len = 0;
    sb->data = (char *)malloc(sb->cap);
    if (sb->data) sb->data[0] = '\0';
}

static void sb_reserve(StrBuf *sb, size_t extra) {
    if (!sb->data) return;
    if (sb->len + extra + 1 <= sb->cap) return;
    size_t ncap = sb->cap * 2;
    while (ncap < sb->len + extra + 1) ncap *= 2;
    char *nd = (char *)realloc(sb->data, ncap);
    if (!nd) return;
    sb->data = nd;
    sb->cap = ncap;
}

static void sb_append_n(StrBuf *sb, const char *s, size_t n) {
    if (!s || n == 0) return;
    sb_reserve(sb, n);
    memcpy(sb->data + sb->len, s, n);
    sb->len += n;
    sb->data[sb->len] = '\0';
}

static void sb_append(StrBuf *sb, const char *s) {
    if (s) sb_append_n(sb, s, strlen(s));
}

static void sb_append_ch(StrBuf *sb, char c) {
    sb_reserve(sb, 1);
    sb->data[sb->len++] = c;
    sb->data[sb->len] = '\0';
}

static void sb_append_json_str(StrBuf *sb, const char *s, size_t n) {
    sb_append_ch(sb, '"');
    for (size_t i = 0; i < n; i++) {
        unsigned char c = (unsigned char)s[i];
        switch (c) {
        case '"':  sb_append(sb, "\\\""); break;
        case '\\': sb_append(sb, "\\\\"); break;
        case '\b': sb_append(sb, "\\b"); break;
        case '\f': sb_append(sb, "\\f"); break;
        case '\n': sb_append(sb, "\\n"); break;
        case '\r': sb_append(sb, "\\r"); break;
        case '\t': sb_append(sb, "\\t"); break;
        default:
            if (c < 0x20) {
                char buf[8];
                snprintf(buf, sizeof(buf), "\\u%04x", (unsigned)c);
                sb_append(sb, buf);
            } else {
                sb_append_ch(sb, (char)c);
            }
            break;
        }
    }
    sb_append_ch(sb, '"');
}

/* ---------------- Minimal strict JSON navigator ---------------- */

static const char *skip_ws(const char *p) {
    while (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r') p++;
    return p;
}

static const char *skip_str_raw(const char *p) {
    if (*p != '"') return p;
    p++;
    while (*p) {
        if (*p == '\\' && p[1]) {
            p += 2;
        } else if (*p == '"') {
            return p + 1;
        } else {
            p++;
        }
    }
    return p;
}

static const char *skip_val(const char *p) {
    p = skip_ws(p);
    if (*p == '"') return skip_str_raw(p);
    if (*p == '{' || *p == '[') {
        char open = *p;
        char close = (open == '{') ? '}' : ']';
        int depth = 1;
        p++;
        while (*p && depth > 0) {
            if (*p == '"') {
                p = skip_str_raw(p);
            } else {
                if (*p == open) depth++;
                else if (*p == close) depth--;
                p++;
            }
        }
        return p;
    }
    while (*p && *p != ',' && *p != '}' && *p != ']' &&
           !isspace((unsigned char)*p)) {
        p++;
    }
    return p;
}

static char *decode_json_str(const char *p, const char **end_out) {
    p = skip_ws(p);
    if (*p != '"') return NULL;
    p++;
    StrBuf sb;
    sb_init(&sb);
    while (*p && *p != '"') {
        if (*p == '\\' && p[1]) {
            p++;
            switch (*p) {
            case '"':  sb_append_ch(&sb, '"'); p++; break;
            case '\\': sb_append_ch(&sb, '\\'); p++; break;
            case '/':  sb_append_ch(&sb, '/'); p++; break;
            case 'b':  sb_append_ch(&sb, '\b'); p++; break;
            case 'f':  sb_append_ch(&sb, '\f'); p++; break;
            case 'n':  sb_append_ch(&sb, '\n'); p++; break;
            case 'r':  sb_append_ch(&sb, '\r'); p++; break;
            case 't':  sb_append_ch(&sb, '\t'); p++; break;
            case 'u': {
                unsigned code = 0;
                int ok = 1;
                for (int k = 1; k <= 4; k++) {
                    char h = p[k];
                    if (!isxdigit((unsigned char)h)) { ok = 0; break; }
                    code <<= 4;
                    if (h >= '0' && h <= '9') code |= (unsigned)(h - '0');
                    else if (h >= 'a' && h <= 'f') code |= (unsigned)(h - 'a' + 10);
                    else code |= (unsigned)(h - 'A' + 10);
                }
                if (ok) {
                    if (code < 0x80) {
                        sb_append_ch(&sb, (char)code);
                    } else if (code < 0x800) {
                        sb_append_ch(&sb, (char)(0xC0 | (code >> 6)));
                        sb_append_ch(&sb, (char)(0x80 | (code & 0x3F)));
                    } else {
                        sb_append_ch(&sb, (char)(0xE0 | (code >> 12)));
                        sb_append_ch(&sb, (char)(0x80 | ((code >> 6) & 0x3F)));
                        sb_append_ch(&sb, (char)(0x80 | (code & 0x3F)));
                    }
                    p += 5;
                } else {
                    sb_append_ch(&sb, 'u');
                    p++;
                }
                break;
            }
            default:
                sb_append_ch(&sb, *p);
                p++;
                break;
            }
        } else {
            sb_append_ch(&sb, *p);
            p++;
        }
    }
    if (*p == '"') p++;
    if (end_out) *end_out = p;
    return sb.data;
}

static const char *find_obj_field(const char *obj, const char *target_key) {
    const char *p = skip_ws(obj);
    if (*p != '{') return NULL;
    p++;
    while (*p) {
        p = skip_ws(p);
        if (*p == '}' || !*p) break;
        if (*p == ',') { p++; continue; }
        if (*p != '"') break;
        const char *after_key = NULL;
        char *key = decode_json_str(p, &after_key);
        p = skip_ws(after_key ? after_key : p);
        if (*p != ':') {
            free(key);
            break;
        }
        p = skip_ws(p + 1);
        int match = (key && strcmp(key, target_key) == 0);
        free(key);
        if (match) return p;
        p = skip_val(p);
    }
    return NULL;
}

static char *extract_raw_val(const char *val) {
    if (!val) return NULL;
    const char *start = skip_ws(val);
    const char *end = skip_val(start);
    size_t n = (size_t)(end - start);
    char *out = (char *)malloc(n + 1);
    if (!out) return NULL;
    memcpy(out, start, n);
    out[n] = '\0';
    return out;
}

static char *get_obj_str(const char *obj, const char *key) {
    const char *v = find_obj_field(obj, key);
    if (!v) return NULL;
    return decode_json_str(v, NULL);
}

static long long get_obj_int(const char *obj, const char *key, long long def_val) {
    const char *v = find_obj_field(obj, key);
    if (!v) return def_val;
    v = skip_ws(v);
    if (*v != '-' && !isdigit((unsigned char)*v)) return def_val;
    return strtoll(v, NULL, 10);
}

/* ---------------- Rush binary resolution & sandbox execution ---------------- */

static void resolve_rush_bin(char *out, size_t cap) {
    const char *env = getenv("RUSH_BIN");
    if (env && env[0] && access(env, X_OK) == 0) {
        snprintf(out, cap, "%s", env);
        return;
    }
    char exe[PATH_MAX];
    uint32_t sz = (uint32_t)sizeof(exe);
    if (_NSGetExecutablePath(exe, &sz) == 0) {
        char copy[PATH_MAX];
        snprintf(copy, sizeof(copy), "%s", exe);
        char *dir = dirname(copy);
        snprintf(out, cap, "%s/rush", dir);
        if (access(out, X_OK) == 0) return;
    }
    if (access("./build/rush", X_OK) == 0) {
        snprintf(out, cap, "./build/rush");
        return;
    }
    snprintf(out, cap, "rush");
}

static int run_rush_code_mode(const char *rush_bin, const char *code,
                              const char *input_json, long long timeout_ms,
                              StrBuf *out_buf) {
    if (timeout_ms < 10) timeout_ms = 10;
    if (timeout_ms > 60000) timeout_ms = 60000;

    int fds[2];
    if (pipe(fds) != 0) {
        sb_append(out_buf, "{\"ok\":false,\"error\":\"pipe_failed\"}");
        return 1;
    }

    pid_t pid = fork();
    if (pid < 0) {
        close(fds[0]);
        close(fds[1]);
        sb_append(out_buf, "{\"ok\":false,\"error\":\"fork_failed\"}");
        return 1;
    }

    if (pid == 0) {
        close(fds[0]);
        dup2(fds[1], STDOUT_FILENO);
        dup2(fds[1], STDERR_FILENO);
        close(fds[1]);

        if (input_json) {
            setenv("RUSH_CODE_INPUT", input_json, 1);
        } else {
            unsetenv("RUSH_CODE_INPUT");
        }

        char tbuf[32];
        snprintf(tbuf, sizeof(tbuf), "%lld", timeout_ms);
        char *argv[] = {
            (char *)rush_bin,
            (char *)"--code-mode",
            (char *)"--timeout-ms",
            tbuf,
            (char *)"-e",
            (char *)code,
            NULL
        };
        execvp(rush_bin, argv);
        _exit(127);
    }

    close(fds[1]);
    char chunk[4096];
    ssize_t n;
    while ((n = read(fds[0], chunk, sizeof(chunk))) > 0) {
        sb_append_n(out_buf, chunk, (size_t)n);
    }
    close(fds[0]);

    int status = 0;
    if (waitpid(pid, &status, 0) < 0) return 1;
    while (out_buf->len > 0 &&
           (out_buf->data[out_buf->len - 1] == '\n' ||
            out_buf->data[out_buf->len - 1] == '\r')) {
        out_buf->data[--out_buf->len] = '\0';
    }
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    if (WIFSIGNALED(status)) return 128 + WTERMSIG(status);
    return 1;
}

/* ---------------- Built-in Rush Code Mode catalog for `search` ---------------- */

typedef struct {
    const char *topic;
    const char *summary;
} CatalogItem;

static const CatalogItem kCatalog[] = {
    {
        "code_mode builtins",
        "tool_input() -> str              // reads RUSH_CODE_INPUT JSON payload\n"
        "call_tool(name: str, args: str) -> str // invokes host tool (JSON in/out)\n"
        "str_from_u8(buf: u8_buf, off: int, len: int) -> str // byte slice -> str\n"
        "Sandbox: --io and asm() are disabled; --timeout-ms enforces execution limit."
    },
    {
        "use json",
        "json_str(s: str) -> str          // escaped JSON string literal\n"
        "json_int(n: int) -> str          // decimal integer string\n"
        "json_bool(b: int) -> str         // \"true\" / \"false\"\n"
        "json_kv_str(k: str, v: str) -> str / json_kv_int / json_kv_raw\n"
        "json_obj2(a, b) -> str / json_obj3(a, b, c) -> str\n"
        "json_has_key(json, key) -> int / json_get_str(json, key) -> str / json_get_int(json, key) -> int"
    },
    {
        "use result",
        "Option<T> { None, Some(T) }: is_some, is_none, unwrap, unwrap_or, expect, `?` operator, `dyn as? T`\n"
        "Result<T, E> { Ok(T), Err(E) }: is_ok, is_err, unwrap, unwrap_or, unwrap_err, unwrap_err_or, expect, expect_err, `?` operator\n"
        "trait Error { fn kind(self) -> str, fn message(self) -> str, fn code(self) -> int = 0 } + `err is Type` / `err as Type` / `err as? Type`"
    },
    {
        "use linq",
        "Fn1<A, R> / Fn2<A, B, R> monomorphized functors + pipe-friendly .NET 11 LINQ over Vec<T>:\n"
        "where_vec, select, select_many, first, first_where, last, single, element_at, any_vec, any_where, all_where, count_vec, count_where, contains_vec, sequence_equal\n"
        "take, skip, take_last, skip_last, take_while, skip_while, chunk, reverse, concat_vec, append, prepend, zip, index, range_vec, repeat_vec\n"
        "distinct, distinct_by, union_vec, intersect, except, to_set, aggregate, sum_int, sum_float, avg_float, min_int, max_int, min_float, max_float, sum_by_int, min_by_int, max_by_int\n"
        "order_by_int, order_by_int_desc, group_by, count_by, aggregate_by, join, left_join, right_join"
    },
    {
        "use collections",
        "Vec<T>: vec_new(zero), push, pop, get, set, len, clear, v[i], for x in v\n"
        "Map<K, V>: map_new(zk, zv), insert, get, get_or, contains, remove, keys, values, m[k], for e in m\n"
        "Set<T>: set_new(zero), insert, contains, remove, values, len, for x in s\n"
        "Deque<T>: deque_new(zero), push_back, push_front, pop_back, pop_front, front, back, for x in d\n"
        "Heap<T>: heap_new(zero), push, peek, pop, len, is_empty\n"
        "SyncMap<K, V>: sync_map_new(zk, zv), insert, get, get_or, contains, remove, len"
    },
    {
        "use math / tensor / kv / llm / pipe / gfx2d / gfx3d / mesh",
        "math: Vec2/Vec3/Vec4 (+,-,*, dot, cross, length, normalize), Matrix, matmul, solve\n"
        "tensor: Tensor views, tensor2/3/4, reshape, swap_axes, slice_axis, pack_tensor\n"
        "kv/llm: KVCache, softmax, rms_norm, rope_into, swiglu_into, top_tokens, attention\n"
        "pipe: PipeQueue (bounded ring buffer), CancelToken (budgets & deadlines)"
    },
    {
        "traits / generics / concurrency",
        "Traits: trait Name { type Item; fn ... }, trait B: A + C (supertraits), dyn Trait\n"
        "Standard traits (use collections): Iterator, Hash, Display, Eq<T>, Clone<T>\n"
        "Loops: for i in irange(a, b), for x in arr, for x in vec/map/set/deque/iter\n"
        "Concurrency: spawn { ... }, await t, par_for(n, i => ...), mutex(val), m.lock(x => ...)"
    }
};

static int str_contains_ci(const char *hay, const char *needle) {
    if (!needle || !needle[0] || strcmp(needle, "*") == 0) return 1;
    size_t nl = strlen(needle);
    for (const char *h = hay; *h; h++) {
        size_t i = 0;
        while (i < nl && h[i] &&
               tolower((unsigned char)h[i]) == tolower((unsigned char)needle[i])) {
            i++;
        }
        if (i == nl) return 1;
    }
    return 0;
}

static void handle_search(const char *id_raw, const char *args_obj) {
    char *query = args_obj ? get_obj_str(args_obj, "query") : NULL;
    StrBuf txt;
    sb_init(&txt);
    size_t count = sizeof(kCatalog) / sizeof(kCatalog[0]);
    int matched = 0;
    for (size_t i = 0; i < count; i++) {
        if (!query || str_contains_ci(kCatalog[i].topic, query) ||
            str_contains_ci(kCatalog[i].summary, query)) {
            if (matched > 0) sb_append(&txt, "\n\n");
            sb_append(&txt, "## ");
            sb_append(&txt, kCatalog[i].topic);
            sb_append(&txt, "\n");
            sb_append(&txt, kCatalog[i].summary);
            matched++;
        }
    }
    if (matched == 0) {
        sb_append(&txt, "No matching Rush Code Mode entries. Try empty query \"\" for full catalog.");
    }
    free(query);

    StrBuf resp;
    sb_init(&resp);
    sb_append(&resp, "{\"jsonrpc\":\"2.0\",\"id\":");
    sb_append(&resp, id_raw);
    sb_append(&resp, ",\"result\":{\"content\":[{\"type\":\"text\",\"text\":");
    sb_append_json_str(&resp, txt.data, txt.len);
    sb_append(&resp, "}],\"isError\":false}}\n");
    fwrite(resp.data, 1, resp.len, stdout);
    fflush(stdout);
    free(txt.data);
    free(resp.data);
}

static void handle_execute(const char *rush_bin, const char *id_raw, const char *args_obj) {
    char *code = args_obj ? get_obj_str(args_obj, "code") : NULL;
    if (!code) {
        StrBuf resp;
        sb_init(&resp);
        sb_append(&resp, "{\"jsonrpc\":\"2.0\",\"id\":");
        sb_append(&resp, id_raw);
        sb_append(&resp, ",\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"{\\\"ok\\\":false,\\\"error\\\":\\\"missing_code_argument\\\"}\"}],\"isError\":true}}\n");
        fwrite(resp.data, 1, resp.len, stdout);
        fflush(stdout);
        free(resp.data);
        return;
    }
    char *input_json = args_obj ? get_obj_str(args_obj, "input_json") : NULL;
    long long timeout_ms = args_obj ? get_obj_int(args_obj, "timeout_ms", 5000) : 5000;

    StrBuf output;
    sb_init(&output);
    int rc = run_rush_code_mode(rush_bin, code, input_json, timeout_ms, &output);
    if (output.len == 0) {
        sb_append(&output, rc == 0 ? "{\"ok\":true,\"result\":null}" : "{\"ok\":false,\"error\":\"execution_failed\"}");
    }

    StrBuf resp;
    sb_init(&resp);
    sb_append(&resp, "{\"jsonrpc\":\"2.0\",\"id\":");
    sb_append(&resp, id_raw);
    sb_append(&resp, ",\"result\":{\"content\":[{\"type\":\"text\",\"text\":");
    sb_append_json_str(&resp, output.data, output.len);
    sb_append(&resp, "}],\"isError\":");
    sb_append(&resp, rc == 0 ? "false" : "true");
    sb_append(&resp, "}}\n");
    fwrite(resp.data, 1, resp.len, stdout);
    fflush(stdout);

    free(code);
    free(input_json);
    free(output.data);
    free(resp.data);
}

static void handle_tools_list(const char *id_raw) {
    static const char *kToolsList =
        "{\"tools\":["
        "{\"name\":\"search\",\"description\":\"Search Rush Code Mode builtins, stdlib modules (json, collections, math, tensor, kv, llm, pipe), and language syntax.\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"query\":{\"type\":\"string\",\"description\":\"Keyword to filter catalog (empty string returns everything)\"}},\"required\":[\"query\"]}},"
        "{\"name\":\"execute\",\"description\":\"Compile and run a sandboxed Rush script in ARM64 JIT --code-mode with timeout enforcement (blocks file/network --io and inline asm). Returns JSON {ok,result} or structured compiler/runtime error.\",\"inputSchema\":{\"type\":\"object\",\"properties\":{\"code\":{\"type\":\"string\",\"description\":\"Rush source code to compile and evaluate\"},\"input_json\":{\"type\":\"string\",\"description\":\"Optional JSON payload passed to tool_input()\"},\"timeout_ms\":{\"type\":\"integer\",\"description\":\"Execution timeout in ms (10..60000, default 5000)\"}},\"required\":[\"code\"]}}"
        "]}";
    StrBuf resp;
    sb_init(&resp);
    sb_append(&resp, "{\"jsonrpc\":\"2.0\",\"id\":");
    sb_append(&resp, id_raw);
    sb_append(&resp, ",\"result\":");
    sb_append(&resp, kToolsList);
    sb_append(&resp, "}\n");
    fwrite(resp.data, 1, resp.len, stdout);
    fflush(stdout);
    free(resp.data);
}

static void handle_initialize(const char *id_raw) {
    static const char *kInitRes =
        "{\"protocolVersion\":\"2024-11-05\",\"capabilities\":{\"tools\":{}},\"serverInfo\":{\"name\":\"rush-code-mode\",\"version\":\"0.1.0\"}}";
    StrBuf resp;
    sb_init(&resp);
    sb_append(&resp, "{\"jsonrpc\":\"2.0\",\"id\":");
    sb_append(&resp, id_raw);
    sb_append(&resp, ",\"result\":");
    sb_append(&resp, kInitRes);
    sb_append(&resp, "}\n");
    fwrite(resp.data, 1, resp.len, stdout);
    fflush(stdout);
    free(resp.data);
}

static void send_json_error(const char *id_raw, int code, const char *msg) {
    StrBuf resp;
    sb_init(&resp);
    sb_append(&resp, "{\"jsonrpc\":\"2.0\",\"id\":");
    sb_append(&resp, id_raw ? id_raw : "null");
    sb_append(&resp, ",\"error\":{\"code\":");
    char cbuf[24];
    snprintf(cbuf, sizeof(cbuf), "%d", code);
    sb_append(&resp, cbuf);
    sb_append(&resp, ",\"message\":");
    sb_append_json_str(&resp, msg, strlen(msg));
    sb_append(&resp, "}}\n");
    fwrite(resp.data, 1, resp.len, stdout);
    fflush(stdout);
    free(resp.data);
}

int main(void) {
    char rush_bin[PATH_MAX];
    resolve_rush_bin(rush_bin, sizeof(rush_bin));

    char *line = NULL;
    size_t cap = 0;
    ssize_t len;
    while ((len = getline(&line, &cap, stdin)) >= 0) {
        const char *p = skip_ws(line);
        if (!*p) continue;
        char *method = get_obj_str(p, "method");
        const char *id_ptr = find_obj_field(p, "id");
        char *id_raw = extract_raw_val(id_ptr);
        if (!id_raw) {
            /* Notification (no id): ignore silently per JSON-RPC 2.0 */
            free(method);
            continue;
        }
        if (!method) {
            send_json_error(id_raw, -32600, "Invalid Request");
            free(id_raw);
            continue;
        }
        if (strcmp(method, "initialize") == 0) {
            handle_initialize(id_raw);
        } else if (strcmp(method, "ping") == 0) {
            StrBuf resp;
            sb_init(&resp);
            sb_append(&resp, "{\"jsonrpc\":\"2.0\",\"id\":");
            sb_append(&resp, id_raw);
            sb_append(&resp, ",\"result\":{}}\n");
            fwrite(resp.data, 1, resp.len, stdout);
            fflush(stdout);
            free(resp.data);
        } else if (strcmp(method, "tools/list") == 0) {
            handle_tools_list(id_raw);
        } else if (strcmp(method, "tools/call") == 0) {
            const char *params = find_obj_field(p, "params");
            char *tname = params ? get_obj_str(params, "name") : NULL;
            const char *targs = params ? find_obj_field(params, "arguments") : NULL;
            if (tname && strcmp(tname, "search") == 0) {
                handle_search(id_raw, targs);
            } else if (tname && strcmp(tname, "execute") == 0) {
                handle_execute(rush_bin, id_raw, targs);
            } else {
                send_json_error(id_raw, -32601, "Unknown tool");
            }
            free(tname);
        } else {
            send_json_error(id_raw, -32601, "Method not found");
        }
        free(method);
        free(id_raw);
    }
    free(line);
    return 0;
}
