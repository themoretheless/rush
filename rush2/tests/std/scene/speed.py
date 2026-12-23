# python3 speed.py STAGE...   processor time and instructions of one round, from runs with 1 and 6 rounds; the clock says nothing on a busy machine
import os, re, subprocess, sys
stages = {
 'ids': ('render.object_ids(s, 1920, 1080, camera).len()', 1), 'raster1': ('render.raster(s, 1920, 1080, camera, samples: 1).len()', 1), 'raster4': ('render.raster(s, 1920, 1080, camera).len()', 1),
 'depthsmall': ('render.depth(s, 64, 36, camera).len()', 1), 'bounds': ('int(many.bounds().size().x * 1000)', 0)}
os.makedirs('build/speed', exist_ok=True); env = dict(os.environ, RUSH_MEMORY_MB='3072')
for st in sys.argv[1:] or stages:
    e, mesh = stages[st]; got = []
    make = '''    let s = Scene.from_mesh(geo.sphere(1, segments: 1000))
    let camera = Camera(Vec3(0, 0.5, 3.2))''' if mesh else '''    mut many = Scene()
    let first = many.add("0", geo.cube(0.01))
    mut parent = first
    for i in 1..100_000 { parent = many.instance(first, "n", at: Vec3(0.001, 0, 0), parent: if i % 10 == 0 { first } else { parent }) }'''
    for n in (1, 6):
        f = f'build/speed/{st}{n}'; open(f + '.rush', 'w').write(f'fn main() {{\n{make}\n    mut t = 0\n    for _ in 0..{n} {{ t += {e} }}\n    print(t)\n}}\n')
        if os.path.exists(f): os.remove(f)
        r = subprocess.run(['nice', '-n', '15', 'build/rush', 'build', '-m', '--std', os.environ.get('LIB', 'std'), '-o', f, f + '.rush'], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=170)
        if not os.path.exists(f): sys.exit(r.stdout + r.stderr)
        runs = []
        for _ in range(3):
            r = subprocess.run(['/usr/bin/time', '-l', f], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=120, env=env)
            num = lambda w: float(re.search(r'([\d.]+)\s+' + w, r.stderr)[1])
            runs.append((num('user') + num('sys'), num('instructions'), num('cycles'), num('maximum'), r.stdout.strip()))
        got.append([min(x[i] for x in runs) for i in range(4)] + [runs[0][4]])
    a, b = got; print(f'{st}: {(b[0] - a[0]) * 200:.0f} ms, {(b[2] - a[2]) / 5e6:.0f} M cycles, {(b[1] - a[1]) / 5e6:.0f} M instructions, {b[3] / 1e6:.0f} MB, printed {b[4]}', flush=True)
