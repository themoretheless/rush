#!/bin/sh
# Rule of 9.3: nothing whose time shows depends on a secret (compiler/secret.r). Each line of tests/secrets/refused.rush with "// no" has to be
# refused, no other one; the cryptography of the library passes; the exception of argon2id is shown where a program uses it.
cd "$(dirname "$0")/.." || exit 1
RUSH=${RUSH:-build/rush}
[ -x "$RUSH" ] || { echo "secrets: no compiler at $RUSH, sh tools/build_rush.sh makes it"; exit 1; }
t=$(mktemp -d); trap 'rm -rf $t' EXIT
. tools/parts.sh
mkdir "$t/p"; library_folder "$t/std"
bad=0
fail() { echo "secrets: $1"; bad=$((bad + 1)); }
"$RUSH" check --std "$t/std" tests/secrets/passes.rush </dev/null >"$t/out" 2>&1
grep -q 'E0506' "$t/out" && { head -12 "$t/out"; fail "the library is refused"; }
grep -q 'error' "$t/out" && { head -12 "$t/out"; fail "tests/secrets/passes.rush has mistakes"; }
grep -q 'N506.*argon2id' "$t/out" || fail "the exception of argon2id is not shown"
"$RUSH" check --json --std "$t/std" tests/secrets/exposed.rush </dev/null >"$t/out" 2>&1
tr '{' '\n' <"$t/out" | sed -n 's|.*"code":"N616".*exposed.rush:\([0-9]*\):.*|\1|p' | sort -nu >"$t/got"
grep -n '// note$' tests/secrets/exposed.rush | cut -d: -f1 | sort -nu >"$t/want"
cmp -s "$t/got" "$t/want" || { diff "$t/want" "$t/got"; fail "exposed.rush: other lines have the note"; }
cp tests/secrets/refused.rush "$t/std/refused.rush"
"$RUSH" check --library --all --std "$t/std" </dev/null >"$t/out" 2>&1
grep -v 'E0506\|N506' "$t/out" | grep 'refused.rush' && fail "other mistakes in tests/secrets/refused.rush"
grep 'E0506' "$t/out" | grep -v 'refused.rush' && fail "the library is refused"
sed -n 's|^std/refused.rush:\([0-9]*\):.*E0506.*|\1|p' "$t/out" | sort -nu >"$t/got"
grep -n '// no$' tests/secrets/refused.rush | cut -d: -f1 | sort -nu >"$t/want"
if ! cmp -s "$t/got" "$t/want"; then
  diff "$t/want" "$t/got" | sed -n 's/^< /not refused: line /p; s/^> /refused without reason: line /p'
  fail "refused.rush"
fi
rm "$t/std/refused.rush"; python3 tests/secrets/planted.py "$RUSH" "$t/std" "$t" </dev/null || bad=$((bad + 1))
echo "secrets: $(wc -l <"$t/want" | tr -d ' ') lines to refuse, $bad failed"
[ $bad = 0 ]
