"""Exercise the actual MCP server against an isolated two-file project."""
import json
import pathlib
import signal
import subprocess
import sys
import tempfile
signal.alarm(40)
with tempfile.TemporaryDirectory() as tmp:
    root=pathlib.Path(tmp)
    (root/'main.rush').write_text('fn main() {}\n')
    files=[root/p for p in ['a/a.rush','b/b.rush']]
    for f in files:
        f.parent.mkdir()
        f.write_text('fn original() {}\n')
    p=subprocess.Popen([pathlib.Path(sys.argv[1]).resolve(),'mcp','--play'],cwd=tmp,stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True)
    def send(method,params,id=None):
        msg=dict(jsonrpc='2.0',method=method,params=params)
        if id: msg['id']=id
        print(json.dumps(msg),file=p.stdin,flush=True)
        if id:
            while True:
                res=json.loads(p.stdout.readline())
                if res.get('id')==id:return res
    def edit(i,edits):
        res=send('tools/call',dict(name='edit',arguments=dict(edits=edits)),i)

        return res['result']
    try:
        send('initialize',dict(protocolVersion='2025-11-25',capabilities={},clientInfo=dict(name='test',version='1')),1)
        send('notifications/initialized',{})
        res=edit(2,[dict(op='insert',target=str(f.relative_to(root)),text='fn more() {}') for f in files])
        data=res['structuredContent']
        assert data['status']=='applied'
        saved=[f.read_bytes() for f in files]
        undo=[dict(op='undo',target=data['rev'])]
        files[1].parent.chmod(0o555)
        res=edit(3,undo)
        assert res['isError'] and 'b/b.rush' in str(res), res
        if '--rollback-failure' in sys.argv:
            assert 'Rollback failed for a/a.rush' in str(res), res
            assert files[0].read_bytes() != saved[0] and files[1].read_bytes() == saved[1]
            assert edit(4,undo)['structuredContent']['status'] == 'conflict'
            print('MCP detected partial rollback and refreshed the project')
            sys.exit(0)
        assert [f.read_bytes() for f in files] == saved
        files[1].parent.chmod(0o755)
        assert edit(4,undo)['structuredContent']['status']=='applied'
        assert all(f.read_text()=='fn original() {}\n' for f in files)
        print('MCP undo rolled back and retried the same revision')
    finally:
        files[1].parent.chmod(0o755)
        p.stdin.close()
        p.wait(timeout=8)
