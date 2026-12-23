# names.py FOLDER   the names that the objects of the runtime for Linux need and nobody of them defines: all have to be names of glibc, which
# has no underscore in front as macOS does. Code that runs on into the next section would be lost by the linker, so every section of code has
# to end with an instruction behind which nothing goes on
import struct,glob,os,sys
defs=set(); need={}; bad=0; sections=0
ends=lambda w: w==0xD65F03C0 or w>>26==5 or w&0xFFFFFC1F==0xD61F0000 or w>>21==0x6A1 or w>>16==0 or w==0xD4000001
for p in sorted(glob.glob(sys.argv[1]+'/*.o')):
    b=open(p,'rb').read(); so=struct.unpack_from('<Q',b,0x28)[0]; n=struct.unpack_from('<H',b,0x3c)[0]; at=struct.unpack_from('<H',b,0x3e)[0]
    S=[struct.unpack_from('<IIQQQQIIQQ',b,so+64*i) for i in range(n)]
    text=lambda q: b[q:b.index(b'\0',q)].decode()
    calls=set()
    for s in S:
        if s[1]==4:
            for k in range(s[5]//24):
                off,info,_=struct.unpack_from('<QQq',b,s[4]+24*k)
                if info&0xffffffff==283: calls.add((s[7],off))
        if s[1]!=2: continue
        for k in range(s[5]//24):
            name,info,_,sh,_,_=struct.unpack_from('<IBBHQQ',b,s[4]+24*k); x=text(S[s[6]][4]+name)
            if info>>4==0: continue
            if sh==0: need.setdefault(x,set()).add(os.path.basename(p))
            else: defs.add(x)
    for i,s in enumerate(S):
        if text(S[at][4]+s[0])!='rt_code' or s[5]==0: continue
        sections+=1; w=struct.unpack_from('<I',b,s[4]+s[5]-4)[0]
        # a call of a routine that does not come back may be the last one: _abort, rt__fatal and others end the process
        if not ends(w) and (i,s[5]-4) not in calls: bad+=1; print(f'FAILED {os.path.basename(p)}: section {i} of code runs on behind its end, last word {w:08x}')
for x in sorted(need):
    if x not in defs and (x.startswith('_rt') or x.startswith('_rk') or x.startswith('_os') or x.startswith('_pthread') or x.startswith('_mach') or x.startswith('_dispatch')): bad+=1; print('FAILED name of macOS:',x,sorted(need[x]))
if not sections: print('FAILED no code'); bad+=1
sys.exit(bad>0)
