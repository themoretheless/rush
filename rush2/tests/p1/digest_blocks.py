"""Check all eight result words across padding and block boundaries."""
import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile

compiler = Path(sys.argv[1]).resolve()
source = Path("bench/v2/sha256.rush").read_text().split("fn main()", 1)[0]
source += """fn main() {
    for n in 0..258 {
        let data = (0..n).map(|i| u8.wrapping(i * 137 + n)).collect()
        for word in sha256(data) { print(int(word)) }
    }
}
"""
with tempfile.TemporaryDirectory() as tmp:
    src, exe = Path(tmp, "blocks.rush"), Path(tmp, "blocks")
    src.write_text(source)
    subprocess.run([compiler, "build", "--verify", "-m", src, "-o", exe], check=True)
    words = subprocess.check_output([exe]).split()
    assert len(words) == 8 * 258
    for n in range(258):
        raw = bytes((i * 137 + n) % 256 for i in range(n))
        result = b"".join(int(w).to_bytes(4, "big") for w in words[8*n:8*n+8])
        assert result == hashlib.sha256(raw).digest(), n
print("258 full digests passed")
