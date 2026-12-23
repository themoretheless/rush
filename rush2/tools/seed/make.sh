#!/bin/sh
# make.sh   makes the compiler that compiles this one: Rush 1 at commit 3515673 with seed.patch, in build/seed
# RUSH1_GIT = the repository of Rush 1 (default: the repository that holds this folder). Needs git, make and clang.
set -e
cd "$(dirname "$0")/../.."
[ -x build/seed/build/rush ] && { echo "build/seed is there"; exit 0; }
from=${RUSH1_GIT:-$(git rev-parse --show-toplevel)}
mkdir -p build
rm -rf build/seed.new
git clone -q --no-checkout "$from" build/seed.new
(cd build/seed.new && git checkout -q 3515673 && git apply ../../tools/seed/seed.patch && make -j4 all >../seed.log 2>&1) || { echo "the seed cannot be made, see build/seed.log" >&2; exit 1; }
mv build/seed.new build/seed
echo "build/seed is made"
