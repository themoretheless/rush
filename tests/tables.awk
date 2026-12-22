# Every public keyword and operator must be spelled exactly once. The
# companion lexer_checks.r checks actual token IDs, spans and longest matches.
# Compare io_* arity, result and parameter types between the two compilers.
function hex(s,    i, v) {
    if (s in kind) s = kind[s]
    if (s !~ /^0x/) return s + 0
    v = 0
    for (i = 3; i <= length(s); i++) v = v * 16 + index("0123456789abcdef", tolower(substr(s, i, 1))) - 1
    return v
}
function differ(what, a, b) { print "tables differ: " what ": ARM64 " a ", x86-64 " b; bad = 1 }
# TY_U8_BUF|128 and the like -> 7r, a buffer that may be written -> 7w
function type(s,    ro, k) {
    if (s in macro) s = macro[s]
    ro = sub(/\|128\)?$|\|IO_READ_ONLY\)?$/, "", s)
    gsub(/[()]/, "", s)
    k = hex(s)
    return k ((k >= 5 && k <= 7) ? (ro ? "r" : "w") : "")
}
BEGIN { kind["TY_INT"] = 0; kind["TY_FLOAT"] = 1; kind["TY_I64_BUF"] = 5; kind["TY_F64_BUF"] = 6; kind["TY_U8_BUF"] = 7; kind["TY_STR"] = 8 }
/^ *\/\// { next }
FILENAME ~ /defs.inc$/ && /^#define TOK_KW_/ { keywords[$2] = tolower(substr($2, 8)); next }
FILENAME ~ /defs.inc$/ && /^#define TOK_LPAREN / { punctuation = 1 }
FILENAME ~ /defs.inc$/ && punctuation && /^#define TOK_/ && $2 != "TOK_NEWLINE" { operators[$2] = 1 }
FILENAME ~ /words.inc$/ && /^LEX_GROUP/ { group = substr($1, 11, 1) }
FILENAME ~ /words.inc$/ && /^ +LEX_WORD\(/ {
    split($0, f, ","); t = f[2]; s = $0; w = ""
    while (match(s, /'[a-z]'/)) { w = w substr(s, RSTART + 1, 1); s = substr(s, RSTART + RLENGTH) }
    if (!(t in keywords) || keywords[t] != w || word[t]++ || group != length(w) || f[1] !~ ("\\(" group "$")) {
        print "Invalid keyword:", $0; bad = 1
    }
}
FILENAME ~ /operators.inc$/ && /^ +LEX_/ {
    s = $0
    while (match(s, /TOK_[A-Z_]+/)) {
        t = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
        if (!(t in operators) || op[t]++) { print "Invalid operator:", $0; bad = 1 }
    }
}
FILENAME ~ /io_builtins.inc$/ && /^ +IO_ENTRY/ {
    s = $0; sub(/^ +IO_ENTRY(_W)? +/, "", s); gsub(/ /, "", s); n = split(s, f, ",")
    m = hex(f[4]); w = (n > 5) ? hex(f[6]) : 0; out = f[3] " -> " hex(f[5]) ":"
    if (f[5] ~ /CONST/) next
    for (i = 0; i < f[3]; i++) {
        k = m % 16; m = int(m / 16); b = w % 2; w = int(w / 2)
        out = out " " k ((k >= 5 && k <= 7) ? (b ? "w" : "r") : "")
    }
    arm["io_" f[1]] = out
}
FILENAME ~ /_signatures.inc$/ && /^#define [A-Z] / { macro[$2] = $3 }
FILENAME ~ /_signatures.inc$/ && /^ +(IO|BUILTIN[68]?|BYTES|MTL)\(/ {
    s = $0; sub(/^ +/, "", s); form = s; sub(/\(.*/, "", form)
    sub(/^[A-Z0-9]+\(/, "", s); sub(/\) *(\/\/.*)?$/, "", s); gsub(/ /, "", s); split(s, f, ",")
    if (form == "MTL") f[1] = "io_mtl_" f[1]
    p = (form == "IO" || form == "MTL") ? 3 : 4
    if (form == "BYTES" || f[1] !~ /^io_/) next
    out = f[p + 1] " -> " hex((f[p] in macro) ? macro[f[p]] : f[p]) ":"
    # The last parameters of the longest forms are listed in full, five otherwise
    for (i = 1; i <= f[p + 1]; i++) out = out " " type(f[p + 1 + i])
    x64[f[1]] = out
}
END {
    for (t in keywords) { nk++; if (!(t in word)) { print "Missing keyword:", t; bad = 1 } }
    for (t in operators) { no++; if (!(t in op)) { print "Missing operator:", t; bad = 1 } }
    for (n in arm) if (n in x64) { ni++; if (arm[n] != x64[n]) differ(n, arm[n], x64[n]) }
    if (nk < 29 || no < 46 || ni < 60) { print "tables: read only " nk + 0 " keywords, " no + 0 " operators and " ni + 0 " builtins"; bad = 1 }
    if (!bad) print "Tables agree: " nk " keywords, " no " operators, " ni " io builtins"
    exit bad
}
