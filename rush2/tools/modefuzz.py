# modefuzz.py COUNT [SEED [RUSHC [INTERP]]]   random programs about tasks and parallel loops: each is one of tests/lower/run with numbers changed, lines
# removed, doubled or exchanged, `par` added or removed; some have damaged tokens instead, and every second one is made of parallel loops with random indices. rushc (tests/lower.sh builds it, build/rushc) may refuse a
# program, but not crash or hang, and what it accepts does the same in all modes (plain, -b, -c, -m, with proofs) and
# without `par` in the strict interpreter, which runs the pieces of a parallel loop from the last to the first. What is wrong is kept
# in build/modefuzz. Run it in the root of the repository
import random,re,subprocess,sys,glob,os,collections
count=int(sys.argv[1]); rnd=random.Random(int(sys.argv[2]) if len(sys.argv)>2 else 1)
rushc=sys.argv[3] if len(sys.argv)>3 else 'build/rushc'; interp=sys.argv[4] if len(sys.argv)>4 else 'build/interp'
lib=sorted(subprocess.run("find -L std -name '*.rush'",shell=True,capture_output=True,text=True).stdout.split())
srcs=[open(p).read() for p in sorted(glob.glob('tests/lower/run/*.rush')) if re.search(r'par_|task|attempt|shared|channel|lent|ends|once|statics|dyn_',p) and 'par_names' not in p and 'par_fails' not in p]
tok=re.compile(r'\s+|f?"(?:[^"\\]|\\.)*"|\w+|[^\w\s]')
def damage(s):
    t=tok.findall(s); idx=[i for i,x in enumerate(t) if not x.isspace()]
    for _ in range(rnd.choice([1,1,1,2,3])):
        i=rnd.choice(idx); k=rnd.randrange(6)
        if k==0: t[i]=''
        elif k==1: t[i]=t[i]+' '+t[i]
        elif k==2: j=rnd.choice(idx); t[i],t[j]=t[j],t[i]
        elif k==3: t[i]=t[rnd.choice(idx)]
        elif k==4: t[i]=rnd.choice(['par','spawn','attempt','scope','mut','0','1','-1','n','i','x','(',')','[]','None','lock','join','{','}','..','..=','?','return','break','9223372036854775807'])
        else:
            o=tok.findall(rnd.choice(srcs)); a=rnd.randrange(len(o)); t[i]=t[i]+''.join(o[a:a+rnd.randrange(1,12)])
    return ''.join(t)
def change(s):
    for _ in range(rnd.choice([1,1,2,3])):
        l=s.split('\n'); body=[i for i,x in enumerate(l) if x.startswith('    ')]
        i=rnd.choice(body); k=rnd.randrange(8)
        one=l[i].count('{')==l[i].count('}')
        if k==0 and one: del l[i]
        elif k==1 and one and not re.match(r'\s*(let|mut|static)\b',l[i]): l.insert(i,l[i])
        elif k==2 and i+1<len(l) and one and l[i+1].count('{')==l[i+1].count('}'): l[i],l[i+1]=l[i+1],l[i]
        s='\n'.join(l)
        if k==3:
            m=list(re.finditer(r'(?<![\w.])\d+(?![\w.])',s))
            if m: q=rnd.choice(m); s=s[:q.start()]+rnd.choice(['0','1','2','3','7','16','17','33','100'])+s[q.end():]
        elif k==4:
            m=list(re.finditer(r'\bpar for\b',s))
            if m: q=rnd.choice(m); s=s[:q.start()]+'for'+s[q.end():]
        elif k==5:
            m=list(re.finditer(r'(?<!par )(?<!\)\ )\bfor (?=\w+ in )',s))
            if m: q=rnd.choice(m); s=s[:q.start()]+'par '+s[q.start():]
        elif k>=6:
            m=list(re.finditer(r'\[(i|x|k|y)\]',s))
            if m: q=rnd.choice(m); v=q.group(1); s=s[:q.start()]+'['+rnd.choice(['%s / 2','2 * %s','%s + 1','n - 1 - %s','%s %% 3','(%s * 7) %% n','0','%s * 2 + 1','n - %s','9 - %s']).replace('%s',v).replace('%%','%')+']'+s[q.end():]
    return s
# A program of parallel loops with random indices: with a wrong proof two rounds meet, and the result differs from the one without par
def loops():
    def e(): return rnd.choice(['i','i','n - 1 - i','2 * i','2 * i + 1','i + 1','i / 2','i % 3','i + n','3 * i + 1','i * w + 1','(i * 7) % n','n - i','0','i ^ 1','i & 6']).replace('i',rnd.choice(['i','i','i','(i + 1)']),1)
    def val(): return rnd.choice(['i','i * i + 1','xs[%s] + i'%e(),'xs[%s] * 2 + xs[%s]'%(e(),e()),'ys[%s] - i'%e(),'k + i'])
    def stmt():
        t=rnd.choice(['xs','xs','ys']); q=rnd.randrange(8)
        if q==0: return 'for j in 0..w { %s[i * w + j] = %s + j }'%(t,val())
        if q==1: return 'if %s { %s[%s] = %s }'%(rnd.choice(['i == 3','i % 2 == 0','i > 4','xs[i] > 2']),t,e(),val())
        if q==2: return '%s[%s] += %s'%(t,e(),val())
        if q==3: return '%s[i * w..(i + 1) * w].fill(%s)'%(t,val())
        if q==4: return 'let k = %s; %s[%s] = k'%(val().replace('k','i'),t,e())
        if q==5: return 'zs[%s].push(%s)'%(e(),val())
        return '%s[%s] = %s'%(t,e(),val())
    s='fn go(n: int, w: int, k: int) {\n    mut xs = [0; 300]\n    mut ys = [1; 300]\n    mut zs = [List<int>(); 300]\n    for i in 0..300 { xs[i] = i * 3 % 7; ys[i] = i }\n'
    for _ in range(rnd.randrange(1,4)): s+='    par for i in %s..n { %s }\n'%(rnd.choice(['0','0','1']),'; '.join(stmt() for _ in range(rnd.choice([1,1,2]))))
    return s+'    print(f"{xs[..120]} {ys[..120]}"); print(f"{zs[..50]}")\n}\nfn main() { go(%d, %d, 5); go(%d, 1, 2) }\n'%(rnd.randrange(2,40),rnd.randrange(1,5),rnd.randrange(1,60))
def run(cmd,sec):
    try: r=subprocess.run(['nice','-n','15']+cmd,stdin=subprocess.DEVNULL,capture_output=True,timeout=sec,env=dict(os.environ,RUSH_MEMORY_MB='700')); return r.returncode,r.stdout,r.stderr.decode(errors='replace')
    except subprocess.TimeoutExpired: return 'timeout',b'',''
seen=collections.Counter(); keep='build/modefuzz'; os.makedirs(keep,exist_ok=True); bad=0
for n in range(count):
    s=loops() if n%2 else (damage if n%10==8 else change)(rnd.choice(srcs)); open('build/modefuzz.rush','w').write(s); outs=[]; what=None
    for mode in ([],['-b'],['-c'],['-m'],['-p'],['-p','-m'],'without par'):
        if mode=='without par':
            t=re.sub(r'\bpar(\([^()]*\))? for\b','for',s)
            if t==s: break
            open('build/modefuzz.rush','w').write(t); mode=[]
            if 'refused' in outs: break
        c,out,err=run([rushc]+mode+lib+['build/modefuzz.rush'],40)
        if c=='timeout' or (isinstance(c,int) and (c<0 or c>=100)): what='rushc %s ends with %s'%(mode,c); break
        if c==70 or 'mistake in the compiler' in err: what='E0900: '+err.strip().split('\n')[0][:110]; break
        if c!=0:
            # The proofs may know that two rounds meet (E0701), and -c has no memory analysis (E0402): what the plain mode refuses is refused
            if '-p' not in mode: outs.append('refused')
            if mode==[]: break
            continue
        open('build/modefuzz.rir','wb').write(out)
        d,o,e=run([interp,'run','build/modefuzz.rir','--strict','--steps','60000000'],60); t=e+o.decode(errors='replace')
        if d=='timeout' or re.search(r'runs too long|waits for|simulated memory is full',t): outs.append('long'); continue
        if isinstance(d,int) and d<0: what='interp ends with %s'%d; break
        if d==2: what='interp %s: '%mode+re.sub(r'\d+','N',t.split('\n')[0])[:110]; break
        outs.append((d,re.sub(rb'trap site \d+',b'trap',o)))  # the number of a check depends on what else was lowered
    real=[x for x in outs if x!='long']
    if not what and len(set(map(repr,real)))>1: what='modes differ'+(' (refused in some)' if 'refused' in real else '')
    if what:
        bad+=1; key=re.sub(r'\d+','N',what)
        if seen[key]<20: open('%s/%03d.rush'%(keep,n),'w').write('// %s\n'%what+s); print(n,what,flush=True)
        seen[key]+=1
    elif outs and outs[0]=='refused': seen['refused']+=1
    elif 'long' in outs: seen['too long in at least one mode']+=1
    else: seen['the same everywhere']+=1
for k,v in seen.most_common(): print(v,k)
print('modefuzz:',count,'programs,',bad,'findings')
sys.exit(1 if bad else 0)
