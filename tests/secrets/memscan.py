"""Looks for a secret in a running process (root, in the VM tests): memscan.py PID CONTROL SECRET...

Prints how often any 16 bytes of each SECRET (base64) turn up. CONTROL is text that is in there for sure: proof that the
scan works."""

import base64
import json
import sys

pid, control, secrets, data = sys.argv[1], sys.argv[2], sys.argv[3:], b""
for line in open(f"/proc/{pid}/maps"):
    span, perms = line.split()[:2]
    if perms[0] != "r" or "[v" in line: continue
    start, end = (int(x, 16) for x in span.split("-"))
    with open(f"/proc/{pid}/mem", "rb", 0) as mem:
        mem.seek(start)
        try: data += mem.read(end - start) + b"|"
        except OSError: pass


def pieces(secret):
    return sum(data.count(secret[i:i + 16]) for i in range(0, max(1, len(secret) - 15), 8))


print(json.dumps({"control": control.encode() in data, "found": [pieces(base64.b64decode(s)) for s in secrets]}))
