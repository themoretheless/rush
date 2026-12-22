# A script of tools/ or tests/rush cannot import a file, so each carries its own
# copy of the byte buffer helpers. The copies have to be the same: a fix made in
# one of them is a fix for all.
/^fn buf_[a-z0-9_]*\(/ {
    name = $2
    sub(/\(.*/, "", name)
    body = ""
    inside = 1
}
inside { body = body $0 "\n" }
inside && /^}/ {
    inside = 0
    if (!(name in first)) {
        first[name] = body
        where[name] = FILENAME
    } else if (body != first[name]) {
        print FILENAME ": " name " differs from the copy in " where[name]
        bad = 1
    }
    count++
}
END {
    if (inside) { print "a helper on one line is not compared: put } on a line of its own"; bad = 1 }
    if (count < 40) { print "only " count " helpers found"; bad = 1 }
    exit bad
}
