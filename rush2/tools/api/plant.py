# Plants one mistake at a time and looks whether check.py reports it.
import sys, os, shutil, subprocess
here = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, here); import check
cases = [
 ('1-cad.rush', 'round: 1 * MM', 'rounding: 1 * MM', 'unknown named argument'),
 ('1-cad.rush', 'part.to_mesh(cell: 0.5 * MM)', 'part.to_mesh()', 'missing argument'),
 ('1-cad.rush', 'let part = bracket()?', 'let part = bracket()', 'result not opened'),
 ('1-cad.rush', 'glb.encode(s)', 'glb.encode(part)', 'mesh where a scene is wanted'),
 ('1-cad.rush', '.subtract(bore)', '.merge(bore)', 'method of another type'),
 ('2-game.rush', 'update(mut g, input)', 'update(g, input)', 'mut missing at the call'),
 ('2-game.rush', 'g.world.bodies[b].at\n', 'g.world.bodies[n].at\n', 'handle of another pool'),
 ('2-game.rush', 'mut win = window', 'let win = window', 'change of a let'),
 ('3a-chat.rush', 'llm.load(w, plan)', 'llm.load(plan)', 'argument left out'),
 ('3a-chat.rush', 'model.tokenizer.encode("Once upon a time")', '"Once upon a time"', 'text where tokens are wanted'),
 ('3b-train.rush', 'opt.step(mut net, g)', 'opt.step(mut net)', 'argument left out'),
 ('3b-train.rush', '.randn([n, m], mut rng, scale: 0.02)', '.randn([n, m], rng, scale: 0.02)', 'mut missing'),
 ('4-images.rush', 'sheet.blit(t, c * a.width, y)', 'sheet.blit(c * a.width, y, t)', 'order of arguments'),
 ('4-images.rush', 'fill: Color.BLACK.to_srgb8()', 'fill: "black"', 'text as a colour'),
 ('5-api.rush', 'f"select id, text, done from notes where id = {id}"', 'id', 'text variable where a Template is wanted'),
 ('5-api.rush', 'http.json(note)', 'note', 'value where a Response is wanted'),
 ('6-search.rush', 'term.read_all()?', 'term.read_all()', 'result not opened'),
 ('6-search.rush', 'if found > 0 { 0 } else { 1 }', 'if found > 0 { 0 } else { "none" }', 'types of the branches'),
 ('7-compiler.rush', 'emit(b, vars, mut out)?', 'emit(b, mut out, vars)?', 'order of arguments'),
 ('7-compiler.rush', 'fs.read_text(a.file)?', 'fs.read_bytes(a.file)?', 'bytes where text is wanted'),
 ('8-agent.rush', 'tool(note)', 'note', 'function where a Tool is wanted'),
 ('8-agent.rush', 'Limits(max_rounds: 20)', 'Limits(turns: 20)', 'unknown part'),
 ('8-agent.rush', 'chat.ask<Report>("Sum it up.")', 'chat.ask<Report>()', 'missing argument'),
 ('8-agent.rush', 'Called(c) =>', 'Calling(c) =>', 'unknown variant'),
]
tmp = os.path.join(os.environ.get('TMPDIR', '/tmp'), f'rush-planted-{os.getpid()}')
found = 0
for f, a, b, what in cases:
    shutil.rmtree(tmp, ignore_errors=True)
    shutil.copytree(check.API, f'{tmp}/spec/api'); shutil.copytree(check.PROG, f'{tmp}/tests/programs')
    s = open(f'{tmp}/tests/programs/{f}').read(); assert a in s, (f, a)
    open(f'{tmp}/tests/programs/{f}', 'w').write(s.replace(a, b, 1))
    out = subprocess.run([sys.executable, '-I', f'{here}/check.py'], capture_output=True, text=True, env={**os.environ, 'RUSH_API_ROOT': tmp}).stdout
    bad = [l for l in out.split('\n') if l.startswith('  ')]
    ok = any(f in l for l in bad); found += ok
    if not ok or '-v' in sys.argv: print(('found   ' if ok else 'MISSED  ') + f'{f:18} {what:42} {bad[0].strip()[:110] if bad else ""}')
shutil.rmtree(tmp, ignore_errors=True)
print(f'{found} of {len(cases)} planted mistakes found')
sys.exit(found != len(cases))
