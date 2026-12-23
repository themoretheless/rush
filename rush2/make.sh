#!/bin/sh
# make.sh   builds build/rush: first the old compiler (once, about a minute), then this one
set -e
cd "$(dirname "$0")"
sh tools/seed/make.sh
RUSH1="$PWD/build/seed" NODBG=1 sh tools/build_rush.sh </dev/null
echo "build/rush is made"
