"""Inject EIO in an isolated standard library, including the broker drop protocol."""
import pathlib
import shutil
import subprocess
import sys
import tempfile

rush = pathlib.Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory() as tmp:
    work = pathlib.Path(tmp)
    lib = work / 'std'
    shutil.copytree('std', lib)
    syslib = lib / 'sys.rush'
    syslib.write_text(syslib.read_text().replace('{ rt_fd_sync(fd, how) }', '{ if how == 0 { return -5 }; rt_fd_sync(fd, how) }'))
    files = work / 'files'
    files.mkdir()
    (files / 'source').write_bytes(b'new')
    (files / 'dest').write_bytes(b'old')
    for broker in (False, True):
        if broker:
            door = lib / 'door.rush'
            code = door.read_text().replace('doing, text, Some(s), beside)', 'doing, text, None, beside)')
            hook = '''    if fields[0] == "drop" {
        remove(fields[1], "drop")?
        print("broker drop")
        return Ok(DoorAnswer([], []))
    }
    assert fields[0] != "commit"
'''
            marker = '    let q = question(fields, doing, name)?'
            assert marker in code
            door.write_text(code.replace(marker, hook + marker))
        subprocess.run([rush, '--std', lib, 'build', 'tests/p1/io.rush', '-o', work / 'io'], check=True)
        result = subprocess.run([work / 'io'], cwd=files, capture_output=True, check=True)
        assert sorted(p.name for p in files.iterdir()) == ['dest', 'source']
        assert result.stdout.count(b'broker drop') == (2 if broker else 0)
        print('EIO preserved original and removed temporary files', 'broker mock' if broker else 'direct')
