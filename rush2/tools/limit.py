"""limit.py SECONDS COMMAND...: runs a command and ends it with everything it has started after so many seconds, status 142."""
import os
import signal
import subprocess
import sys

p = subprocess.Popen(sys.argv[2:], start_new_session=True)
signal.signal(signal.SIGTERM, lambda *_: (os.killpg(p.pid, signal.SIGKILL), sys.exit(143)))
try:
    s = p.wait(int(sys.argv[1]))
except (subprocess.TimeoutExpired, KeyboardInterrupt):
    s = 142
try:
    os.killpg(p.pid, signal.SIGKILL)
except ProcessLookupError:
    pass
sys.exit(s if s >= 0 else 128 - s)
