#!/bin/sh
# values.sh RUSH   what the compiler has computed about the library that lies inside of it, as objects with which it is linked again: the values
# of its constants (compiler/consts_kept.r) and the tables of the front end behind it (compiler/snap.r). Prints the names of the objects. Without
# them every program computes the constants it uses and reads the library from its texts
made() {   # NAME DEFINE OPTION
  perl -e 'alarm 60; exec @ARGV' "$rush" check $3 </dev/null >build/$1.new 2>build/$1.log && [ -s build/$1.new ] || return
  if ! cmp -s build/$1.new build/$1.bin || [ ! -f build/$1.o ] || [ tools/inside.S -nt build/$1.o ]; then
    mv build/$1.new build/$1.bin
    clang -arch arm64 -D$2=build/$1.bin -c tools/inside.S -o build/$1.o || return
  fi
  echo build/$1.o
}
rush=$1
made values VALUES --constants
made tables TABLES --tables
