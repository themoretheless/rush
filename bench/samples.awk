# Parse the normal Assembly bench report without changing its timed loops.
BEGIN {
    if (n == 1)
        print "run,idle_pct,load1,sum_ms,par_sum_ms,folded_ns,fib_ms,par_fib_ms,mpmc_ms,mpmc_mps,dot_ns,compile_us,code_bytes,crc_gib_s,crc_ms,sha_mib_s,sha_ms"
}
/^[1-9]\. / { section = $1 + 0 }
section == 1 && /result=666667333333/ { v[++sums] = $(NF-2) }
/prepared sum \(folded\)/ { v[3] = $4 }
section == 2 && /result=5702887/ { v[3 + ++fibs] = $(NF-2) }
section == 3 && /result=1250050000/ { v[6] = $(NF-2) }
/M msgs\/sec/ { v[7] = $2 }
/ns\/dot/ { v[8] = $2 }
/us\/cycle/ { v[9] = $2; v[10] = $4 }
/GiB\/s/ { v[11] = $2 }
section == 6 && /latency:/ { v[12] = $2 }
/MiB\/s/ { v[13] = $2 }
section == 9 && /latency:/ { v[14] = $2 }
END {
    if (sums != 2 || fibs != 2 || idle < 0 || idle > 100 || load == "") exit 1
    row = n "," idle "," load
    for (i = 1; i <= 14; i++) {
        if (v[i] !~ /^[0-9]+([.][0-9]+)?$/ || v[i] <= 0) exit 1
        row = row "," v[i]
    }
    print row
}
