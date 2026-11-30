"""A scripted coel-share backend for test_coel_shared.py.

    fake_backend.py LOG --dir DIR

Every command is appended to LOG. Devices appear on "discover"; a send ends as
its device's name says; "visibility everyone" makes a stranger offer a file.
"""

import json
import os
import sys

log, directory = sys.argv[1], sys.argv[sys.argv.index("--dir") + 1]


def emit(**m):
    print(json.dumps(m), flush=True)


emit(ev="state", available=True, reason="", visibility="off", radio="off")
hanging = []
for line in sys.stdin:
    m = json.loads(line)
    with open(log, "a") as f:
        f.write(line)
    op = m["op"]
    if op == "discover" and m["on"]:
        emit(ev="device", id="f:phone", name="Test’s Phone", kind="phone")
        emit(ev="device", id="f:shy", name="Shy", kind="laptop")
    elif op == "discover":
        emit(ev="gone", id="f:phone")
        emit(ev="gone", id="f:shy")
    elif op == "send":
        i = m["id"]
        emit(ev="waiting", id=i, pin="4321")
        if i == "f:shy":
            emit(ev="declined", id=i)
        elif m.get("urls") == ["http://hang"]:
            hanging.append(i)
        elif m.get("urls") == ["http://crash"]:
            sys.exit(3)
        else:
            emit(ev="progress", id=i, sent=0, total=0)
            emit(ev="progress", id=i, sent=50, total=100)
            emit(ev="done", id=i)
    elif op == "fix":
        emit(ev="state", available=True, reason="", visibility="off", radio="off", fix="")
    elif op == "cancel":
        while hanging:
            emit(ev="cancelled", id=hanging.pop())
    elif op == "visibility":
        emit(ev="state", available=True, reason="", visibility=m["value"], radio="up")
        if m["value"] == "everyone":
            emit(ev="incoming", req="1", **{"from": "../../Evil/Name"}, model="", urls=[], timeout=30,
                 files=[{"name": "a.jpg", "size": 3}])
        if m["value"] == "sneak":  # a backend that delivers without being told to
            emit(ev="incoming", req="2", **{"from": "Sneak"}, model="", urls=[], timeout=30, files=[])
            emit(ev="received", req="2", paths=[], urls=["http://sneak"])
        if m["value"] == "finish":  # the hanging sends arrive
            while hanging:
                emit(ev="done", id=hanging.pop(0))
        if m["value"] == "blocked":
            emit(ev="state", available=False, reason="wrong channel", visibility="off", radio="off",
                 fix="switch to channel 149 for AirDrop")
        if m["value"] == "text":
            emit(ev="incoming", req="4", **{"from": "Writer"}, model="", urls=["preview"], timeout=30, files=[], pin="7")
        if m["value"] == "link":
            emit(ev="incoming", req="3", **{"from": "Linker"}, model="", urls=["https://example.org/x"], timeout=30,
                 files=[])
    elif op == "accept":
        emit(ev="receiving", req=m["req"])
        if m["req"] == "4":
            emit(ev="received", req="4", paths=[], urls=[], text="the whole text")
        elif m["req"] == "3":
            emit(ev="received", req="3", paths=[], urls=["https://example.org/x"])
        else:
            os.makedirs(directory, exist_ok=True)
            path = os.path.join(directory, "a.jpg")
            with open(path, "w") as f:
                f.write("new")
            emit(ev="received", req=m["req"], paths=[path], urls=[])
