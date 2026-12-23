# three.sh NAME RUST OLD NEW ARGS… : one algorithm in three languages, least of 9 runs taken in turn (cycles, millions)
l=$1; r=$2; o=$3; n=$4; shift 4
cd "$(dirname "$0")/../.." || exit 1; V1=${V1:?folder of the old Rush}; E=build/three; mkdir -p $E
rustc -C opt-level=3 -C target-cpu=native -C panic=abort -A warnings $r -o $E/$l.rust 2>&1 | head -12
./build/rush build --std std -m $n -o $E/$l.new </dev/null 2>&1 | head -4
$V1/build/rush --io --emit-asm $o > $E/$l.s 2>$E/$l.err </dev/null && clang -arch arm64 $E/$l.s $V1/build/obj/aot_main.o $V1/build/librush_asm.a -o $E/$l.old 2>>$E/$l.err || head -3 $E/$l.err
for x in rust old new; do perl -e 'alarm 10; exec @ARGV' $E/$l.$x 20261222 $@ </dev/null; done | sort -u | awk 'END{if(NR!=1)print "DIFFERENT RESULTS"}'
for i in 1 2 3 4 5 6 7 8 9; do for x in rust old new; do /usr/bin/time -l $E/$l.$x 20261222 $@ </dev/null 2>&1 | awk -v x=$x '/cycles e/{print x, $1/1e6}'; done; done | sort -k1,1 -k2,2n | awk -v l=$l '{if(!($1 in a))a[$1]=$2}END{printf "%-15s rust %4.0f  old %4.0f  new %4.0f   new/rust %.2f  new/old %.2f\n",l,a["rust"],a["old"],a["new"],a["new"]/a["rust"],a["new"]/a["old"]}'
