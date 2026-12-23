# In the container: the tests of tests/sys/harness.c
gcc -O1 -g -D_GNU_SOURCE -w -Iruntime/arm64 -o h tests/sys/harness.c build/linux/objects/test_call.o build/runtime_linux/*.o -ldl -lm -lutil -lpthread || { echo "FAILED to build"; exit 1; }
PATH=/usr/bin:/bin ./h </dev/null; s=$?
[ $s = 0 ] && echo "passed: 1"; exit $s
