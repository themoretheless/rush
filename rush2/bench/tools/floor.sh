#!/bin/zsh
# What the core allows for the array loops of the suite: builds and runs tools/floor.c.
# -mcpu, not -march=armv9: the M4 has SVE only in streaming mode, ordinary code with SVE stops with SIGILL.
set -e
cd ${0:A:h}/..
mkdir -p build
clang -O3 -mcpu=apple-m4 -fno-vectorize -fno-slp-vectorize -o build/floor tools/floor.c
build/floor
