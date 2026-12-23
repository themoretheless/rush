# In the container: every program prints and ends as on macOS
ok=0; bad=0; cd build/linux/programs || exit 1
for w in *.want; do
  n=${w%.want}; [ -f "$n" ] || continue
  ./$n </dev/null >out 2>&1; echo "status $?" >>out
  if cmp -s out $w; then ok=$((ok + 1)); else bad=$((bad + 1)); [ $bad -le 15 ] && { echo "FAILED $n"; diff $w out | head -6; }; fi
done
echo "passed: $ok"; [ $bad = 0 ]
