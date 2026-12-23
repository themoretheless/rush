# A client for the tests: starts the server, sends messages of both revisions, checks every answer against the schemas.
import json, os, select, signal, subprocess, time

NEW, OLD = '2026-07-28', '2025-11-25'
P = 'io.modelcontextprotocol/'


class Fail(Exception):
    pass


def check(s, v, path='$'):
    """Validates v against the part of JSON Schema that the tools use."""
    if 'enum' in s and v not in s['enum']:
        raise Fail(f'{path}: {v!r} is not in {s["enum"]}')
    t = s.get('type')
    kinds = {'object': dict, 'array': list, 'string': str, 'boolean': bool}
    if t == 'integer' and (not isinstance(v, int) or isinstance(v, bool)):
        raise Fail(f'{path}: integer expected, {v!r} found')
    if t == 'number' and (not isinstance(v, (int, float)) or isinstance(v, bool)):
        raise Fail(f'{path}: number expected, {v!r} found')
    if t in kinds and not isinstance(v, kinds[t]):
        raise Fail(f'{path}: {t} expected, {v!r} found')
    if t == 'object':
        for k in s.get('required', []):
            if k not in v:
                raise Fail(f'{path}: {k} is missing in {json.dumps(v)[:300]}')
        for k, x in v.items():
            if k in s.get('properties', {}):
                check(s['properties'][k], x, path + '.' + k)
            elif s.get('additionalProperties', True) is False:
                raise Fail(f'{path}: unknown field {k}')
    if t == 'array':
        for i, x in enumerate(v):
            check(s.get('items', {}), x, f'{path}[{i}]')


class Server:
    def __init__(self, prog, cwd, home, conf, args=(), env=None, era=NEW, ask=True, grant='no', limit=20, wrap=(), real=False):
        e = {'PATH': '/usr/bin:/bin:/usr/sbin', 'HOME': os.environ['HOME'], 'TMPDIR': os.environ.get('TMPDIR', '/private/tmp'), 'RUSH_HOME': home, 'RUSH_CONFIG': conf}
        if os.environ.get('RUSH_TEST_INSIDE'):  # the finished program: everything it reads stands inside of it
            del e['RUSH_HOME']
        e.update(env or {})
        self.t0 = time.perf_counter()
        self.p = subprocess.Popen([*wrap, prog, 'mcp', *([] if real else ['--play']), *args], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, cwd=cwd, env=e)
        os.set_blocking(self.p.stdout.fileno(), False)
        os.set_blocking(self.p.stderr.fileno(), False)
        self.buf = b''
        self.err = b''
        self.era, self.ask, self.grant, self.limit = era, ask, grant, limit
        self.ids = 0
        self.answers = {}
        self.notes = []
        self.asked = []
        self.tools = {}
        self.first = None
        self.count = 0
        self.loose = False
        if era == OLD:
            caps = {'elicitation': {'form': {}}} if ask else {}
            self.hello = self.request('initialize', {'protocolVersion': OLD, 'capabilities': caps, 'clientInfo': {'name': 'test', 'version': '1'}})
            self.note('notifications/initialized')

    def raw(self, data):
        fd = self.p.stdin.fileno()
        os.set_blocking(fd, False)
        end = time.time() + self.limit
        while data:
            try:
                data = data[os.write(fd, data[:65536]):]
            except BlockingIOError:
                self.pump(0.01)
            if time.time() > end:
                raise Fail('the server does not read')

    def send(self, m):
        self.raw(json.dumps(m, ensure_ascii=False).encode('utf-8', 'surrogatepass') + b'\n')

    def meta(self, extra=None):
        caps = {'elicitation': {'form': {}}} if self.ask else {}
        m = {P + 'protocolVersion': NEW, P + 'clientInfo': {'name': 'test', 'version': '1'}, P + 'clientCapabilities': caps}
        m.update(extra or {})
        return m

    def note(self, method, params=None):
        m = {'jsonrpc': '2.0', 'method': method}
        if params is not None:
            m['params'] = params
        self.send(m)

    def begin(self, method, params=None, meta=None, rid=None):
        self.ids += 1
        rid = self.ids if rid is None else rid
        params = dict(params or {})
        if self.era == NEW:
            params['_meta'] = self.meta(meta)
        elif meta:
            params['_meta'] = meta
        self.send({'jsonrpc': '2.0', 'id': rid, 'method': method, 'params': params})
        return rid

    def pump(self, wait):
        """Reads what is there; waits at most `wait` seconds for something."""
        r, _, _ = select.select([self.p.stdout, self.p.stderr], [], [], wait)
        if self.p.stderr in r:
            self.err += self.p.stderr.read() or b''
        if self.p.stdout not in r:
            return False
        data = self.p.stdout.read()
        if data == b'':
            if r == [self.p.stdout] or self.p.poll() is not None:
                raise Fail('the server has ended: ' + self.err.decode(errors='replace')[-3000:])
            return False
        if self.first is None:
            self.first = time.perf_counter() - self.t0
        self.buf += data or b''
        *lines, self.buf = self.buf.split(b'\n')
        for x in lines:
            self.count += 1
            m = json.loads(x)
            if m.get('jsonrpc') != '2.0':
                raise Fail('no jsonrpc: ' + str(m)[:200])
            if 'method' in m and 'id' in m:
                self.asked.append(m)
                g = self.grant
                res = {'action': 'accept', 'content': {'grant': g}} if g in ('once', 'for this session') else {'action': 'decline'}
                if g is not None:
                    self.send({'jsonrpc': '2.0', 'id': m['id'], 'result': res})
            elif 'method' in m:
                self.notes.append(m)
            else:
                if m['id'] in self.answers and not self.loose:
                    raise Fail(f'two answers for {m["id"]}')
                self.answers[m['id']] = m
        return True

    def heard(self, text, limit=5):
        """Waits until the server has written this to its log."""
        stop = time.time() + limit
        while text not in self.err.decode(errors='replace'):
            if time.time() > stop:
                return False
            self.pump(max(stop - time.time(), 0))
        return True

    def end(self, rid, limit=None):
        """The answer to a request."""
        stop = time.time() + (limit or self.limit)
        while rid not in self.answers:
            if time.time() > stop:
                raise Fail(f'no answer to {rid}: ' + self.err.decode(errors='replace')[-2000:])
            self.pump(0.2)
        return self.answers.pop(rid)

    def request(self, method, params=None, meta=None, limit=None):
        m = self.end(self.begin(method, params, meta), limit)
        if 'error' in m:
            raise Fail(f'{method}: {m["error"]}')
        r = m['result']
        if self.era == NEW and r.get('resultType') not in ('complete', 'input_required'):
            raise Fail(f'{method}: resultType {r.get("resultType")}')
        return r

    def error(self, method, params=None, meta=None):
        m = self.end(self.begin(method, params, meta))
        if 'error' not in m:
            raise Fail(f'{method}: an error was expected, got {str(m)[:300]}')
        return m['error']

    def schemas(self):
        if not self.tools:
            for t in self.request('tools/list')['tools']:
                self.tools[t['name']] = t
        return self.tools

    def result(self, name, r):
        """Checks a result of tools/call: content and structure, both complete."""
        if r.get('isError'):
            if 'structuredContent' in r:
                raise Fail('an error with structured content')
            return {'error': r['content'][0]['text']}
        s = r['structuredContent']
        check(self.schemas()[name]['outputSchema'], s)
        text = r['content'][0]
        if text['type'] != 'text' or not text['text']:
            raise Fail('no text beside the structured result')
        self.text = text['text']
        self.content = r['content']
        return s

    def tool(self, name, args, meta=None, limit=None):
        self.schemas()
        p = {'name': name, 'arguments': args}
        r = self.request('tools/call', p, meta, limit)
        n = 0
        while r.get('resultType') == 'input_required':
            n += 1
            if n > 6:
                raise Fail('questions without end')
            q = r['inputRequests']
            self.asked.append(q['grant'])
            g = self.grant
            if g is None:
                return {'question': q['grant']['params']['message'], 'state': r['requestState'], 'raw': r}
            a = {'action': 'accept', 'content': {'grant': g}} if g in ('once', 'for this session') else {'action': 'decline'}
            r = self.request('tools/call', dict(p, inputResponses={'grant': a}, requestState=r['requestState']), meta, limit)
        return self.result(name, r)

    def run(self, code, limit=None, **more):
        return self.tool('run', dict(more, code=code), limit=limit)

    def close(self, wait=5):
        """The end as a host does it. Returns the exit status, the last lines and the time."""
        t = time.perf_counter()
        self.p.stdin.close()
        end = time.time() + wait
        while True:
            try:
                if not self.pump(0.05) and self.p.poll() is not None:
                    break
            except Fail:
                break
            if time.time() > end:
                self.p.kill()
                raise Fail('the server does not end')
        self.p.wait()
        return self.p.returncode, time.perf_counter() - t

    def kill(self):
        if self.p.poll() is None:
            self.p.send_signal(signal.SIGKILL)
        self.p.wait()
        for f in (self.p.stdout, self.p.stderr, self.p.stdin):
            try:
                f.close()
            except OSError:
                pass
