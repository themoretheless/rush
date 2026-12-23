# python3 native.py OUT MODULE...   for each module two programs in OUT: MODULE_tests.rush calls its test blocks, which are functions in a
# copy of the library (OUT/std), because `rush test` does not run tests inside of the library; MODULE_examples.rush runs the examples of
# its comments. Each prints the name in front of what it runs, and how many there were at the end
import os, re, shutil, sys
out, mods = sys.argv[1], sys.argv[2:]
shutil.rmtree(out + '/std', ignore_errors=True); shutil.copytree('std', out + '/std')
def program(name, runs, more=''):
    calls = ''.join(f'    eprint({t!r})\n    {c}\n'.replace("'", '"') for t, c in runs)
    open(f'{out}/{name}.rush', 'w').write(f'{more}fn main() ! Error {{\n{calls}    print("{len(runs)} right")\n}}\n')
def quoted(t): return re.sub(r'[^\w ,.:-]', ' ', t)
for m in mods:
    p = f'{out}/std/{m}.rush'; s = open(p).read(); names = re.findall(r'^test "(.*)" \{', s, re.M); n = iter(range(len(names)))
    s = re.sub(r'^test ".*" \{', lambda x: f'pub fn native_{next(n)}() ! Error {{', s, flags=re.M); open(p, 'w').write(s)
    program(m + '_tests', [(f'{m}: {quoted(t)}', f'{m}.native_{i}()?') for i, t in enumerate(names)])
    # an example: ```expression``` is true; `a; b` in it: b is true
    more, runs = '', []
    for k, line in enumerate(open(f'std/{m}.rush'), 1):
        for e in re.findall(r'```(.+?)```', line) if line.strip().startswith('///') else ():
            parts = [x.strip() for x in re.split(r';\s+(?![^{]*\})', e)]
            more += f'fn example_{k}() ! Error {{\n' + ''.join(f'    {x}\n' for x in parts[:-1]) + f'    assert {parts[-1]}\n}}\n'; runs.append((f'{m}, example of line {k}', f'example_{k}()?'))
    program(m + '_examples', runs, more)
