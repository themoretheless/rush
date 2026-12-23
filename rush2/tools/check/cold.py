# cold.py FILES…: programs written by models without help: errors that are left after the certain repairs. Reads only
import subprocess,glob,sys
import os
W=os.path.abspath(os.path.dirname(__file__)+'/../..')+'/'
std=sorted(p[len(W):] for p in glob.glob(W+'std/**/*.rush',recursive=True))
ok=0; n=0
for p in sys.argv[1:]:
    n+=1
    try: o=subprocess.run([W+'build/checktest','-m','-f']+std+[p],cwd=W,capture_output=True,stdin=subprocess.DEVNULL,timeout=20).stdout.decode('utf-8','replace')
    except subprocess.TimeoutExpired: print(p.split('/')[-1],'TIMEOUT'); continue
    e=[l for l in o.split('-- after ')[0].splitlines() if l.startswith('error')]
    if not e: ok+=1
    else: print(p.split('/')[-1],len(e),'|',' ; '.join(' '.join([x.split(' ')[1],x.split(' ')[2].split(':')[-2],' '.join(x.split(' ')[3:])[:70]]) for x in e[:3]))
print(ok,'of',n,'accepted')
