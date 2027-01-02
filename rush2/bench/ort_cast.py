"""Run the Rush session lifecycle test on an isolated 1x3 INT64 -> FLOAT graph."""
from pathlib import Path
import subprocess
import sys
import tempfile
import time

def field(tag, value):
    # Only one-byte protobuf keys, lengths and scalar values occur here.
    if isinstance(value, int):
        return bytes([tag << 3, value])
    assert len(value) < 128
    return bytes([tag << 3 | 2, len(value)]) + value

def tensor(name, kind):
    shape = b''.join(field(1, field(1, d)) for d in (1, 3))
    return field(1, name) + field(2, field(1, field(1, kind) + field(2, shape)))

def model():
    attr = field(1, b'to') + field(3, 1) + bytes([0xa0, 1, 2])  # attribute type INT
    node = field(1, b'in') + field(2, b'out') + field(4, b'Cast') + field(5, attr)
    graph = field(1, node) + field(2, b'cast') + field(11, tensor(b'in', 7)) + field(12, tensor(b'out', 1))
    return field(1, 8) + field(7, graph) + field(8, field(2, 13))

if __name__ == '__main__':
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / 'cast.onnx'
        path.write_bytes(model())
        binary = Path(tmp) / 'cast'
        subprocess.run([sys.argv[1], 'build', 'tests/ort_cast.rush', '-o', binary], check=True)
        print('round,process_ns')
        for i in range(5):
            start = time.perf_counter_ns()
            out = subprocess.check_output([binary, path])
            elapsed = time.perf_counter_ns() - start
            if out != b'8 ONNX session cycles passed\n':
                raise ValueError(out)
            print(f'{i},{elapsed}')
