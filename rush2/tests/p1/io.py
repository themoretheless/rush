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

# EPERM for the requested modes only. A destination's original 0600 must
# not mask a failure of the final executable or copy permissions.
with tempfile.TemporaryDirectory() as tmp:
    work = pathlib.Path(tmp)
    files = work / 'files'
    files.mkdir()
    lib = work / 'std'
    shutil.copytree('std', lib)
    syslib = lib / 'sys.rush'
    original = syslib.read_text()
    modes = {'executable': 0o755, 'copied': 0o751, 'preserve': 0o641}
    source = files / 'source'
    source.write_bytes(b'new')
    source.chmod(modes['copied'])
    for fallback in (False, True):
        code = original
        if fallback:
            clone = '{ rt_name_clone(fd, folder, mem.text_ptr(name), name.len()) }'
            assert clone in code
            code = code.replace(clone, '{ -45 }')
        for fail in (False, True):
            if fail:
                chmod = '{ rt_fd_mode(fd, bits) }'
                assert chmod in code
                code = code.replace(chmod, '{ if bits != 0o600 { return -1 }; rt_fd_mode(fd, bits) }')
            syslib.write_text(code)
            for name in modes:
                dest = files / name
                dest.write_bytes(b'old')
                dest.chmod(0o641 if name == 'preserve' else 0o600)
            before = {p.name: p.stat() for p in files.iterdir()}
            exe = work / 'modes'
            subprocess.run([rush, '--std', lib, 'build', 'tests/p1/modes.rush', '-o', exe], check=True)
            subprocess.run([exe, 'failure' if fail else 'success'], cwd=files, check=True)
            assert {p.name for p in files.iterdir()} == before.keys()
            for name, mode in modes.items():
                dest = files / name
                assert dest.read_bytes() == (b'old' if fail else b'new')
                if fail:
                    assert dest.stat().st_ino == before[name].st_ino
                    assert dest.stat().st_mode == before[name].st_mode
                else:
                    assert dest.stat().st_mode & 0o777 == mode
            print('EPERM kept originals' if fail else 'permissions set', 'byte copy' if fallback else 'native copy')
