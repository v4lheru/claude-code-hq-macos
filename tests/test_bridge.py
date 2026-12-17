"""Checks bridge.py and telemetry.py against made-up sessions in a temporary folder."""
import contextlib
import datetime
import io
import json
import runpy
import sys
import tempfile
import time
from pathlib import Path

sys.dont_write_bytecode = True
hq = runpy.run_path(str(Path(__file__).resolve().parent.parent / "Resources" / "bridge.py"), run_name="hq_check")
SID = "11111111-2222-4333-8444-555555555555"
OTHER = "11111111-2222-4333-8444-666666666666"


def line(kind, content, age, **extra):
    ts = datetime.datetime.fromtimestamp(time.time() - age, datetime.timezone.utc).isoformat().replace("+00:00", "Z")
    msg = dict(role=kind, content=content)
    if kind == "assistant":
        msg["stop_reason"] = extra.pop("stop", "tool_use")
    return json.dumps(dict(type=kind, timestamp=ts, message=msg, **extra), separators=(",", ":"))


def turn(ask, reply, age):
    """One finished turn. ask: None = no next-step box, "" = a box that asks nothing, text = its question."""
    out = [line("user", "go", age + 9)]
    if ask is not None:
        out += [line("assistant", [dict(type="tool_use", id="w" + str(age), name="mcp__ccd_turn__wrap_up",
                                        input=dict(recap="r", **({"ask": ask} if ask else {})))], age + 5),
                line("user", [dict(type="tool_result", tool_use_id="w" + str(age), content="ok")], age + 4)]
    return out + [line("assistant", [dict(type="text", text=reply)], age, stop="end_turn")]


def session(lines, entry="claude-desktop", status="idle", vscode=False):
    with tempfile.TemporaryDirectory() as t:
        root = Path(t)
        (root / "sessions").mkdir()
        (root / "projects" / "p").mkdir(parents=True)
        (root / "projects" / "p" / (SID + ".jsonl")).write_text("\n".join(lines) + "\n")
        (root / "sessions" / "4242.json").write_text(json.dumps(dict(
            pid=4242, sessionId=SID, entrypoint=entry, status=status, cwd=str(root))))
        row, = hq["Registry"](root=root, check=lambda pid: True, terminal=lambda pid: vscode).collect()
        return row


def state(lines, entry="claude-desktop", status="idle"):
    return session(lines, entry, status)["state"]


def failed_box():
    """The next-step box was refused, so its question never reached the user."""
    lines = turn("Patch it?", "Done.", 60)
    return [l.replace('"content":"ok"', '"content":"refused","is_error":true') for l in lines]


def place(vscode):
    row = session(turn(None, "Done.", 60), entry="cli", vscode=vscode)
    return row["host"], row["integratedTerminal"], bool(row["editorFolder"])


def limits():
    """Two accounts report; neither may replace the other."""
    b = hq["Broker"]()
    b.rows = [dict(id=SID, host="Terminal", state="idle", time=0), dict(id=OTHER, host="Desktop", state="idle", time=0)]
    reset = time.time() + 3600
    b.meter(dict(session=SID, context=10, five=dict(used=80, reset=reset), week=dict(used=90, reset=reset)))
    b.meter(dict(session=OTHER, context=10, five=dict(used=24, reset=reset), week=dict(used=53, reset=reset)))
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        b.emit()
    return {o: d["week"]["used"] for o, d in json.loads(out.getvalue())["limitsBySource"].items()}


def updates():
    """An unchanged list is only acknowledged; any change sends the whole list again."""
    b = hq["Broker"]()
    b.rows = [dict(id=SID, host="Desktop", state="idle", time=0)]
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        b.emit()
        b.emit()
        b.rows = [dict(id=SID, host="Desktop", state="running", time=0)]
        b.emit()
    return ["same" if json.loads(l) == dict(same=True) else json.loads(l)["rows"][0]["state"] for l in out.getvalue().splitlines()]


def totals():
    """Output tokens after: first read, nothing new, one more request, and half a minute later."""
    def request(n, age):
        return line("assistant", [dict(type="text", text="x")], age, sessionId=SID, requestId=f"r{n}").replace(
            '"role":"assistant"', '"role":"assistant","model":"claude-opus-5-5","usage":{"input_tokens":1,"output_tokens":100}') + "\n"
    with tempfile.TemporaryDirectory() as tmp:
        path, index, now = Path(tmp) / f"{SID}.jsonl", hq["Index"](), time.time()
        path.write_text(request(1, 250))
        first = index.scan({SID: path}, now)[SID]
        again = index.scan({SID: path}, now + 5)[SID]
        with path.open("a") as f:
            f.write(request(2, 240))
        more = index.scan({SID: path}, now + 10)[SID]
        later = index.scan({SID: path}, now + 100)[SID]
    return first["main"]["output"], again is first, more["main"]["output"], more["main"]["recent"], later["main"]["recent"]


cmd = "Run this:\n\n```bash\nsudo thing\n```"
short = "Ready when you are.\n\n```bash\nsudo thing\n```"
later = "When you bring that version here, you'll need to click Open Anyway."
big = line("user", [dict(type="image", data="A" * 200000)], 50)
cases = [
    ("question left open, 3 hours ago", "attention", state(turn("Patch it?", "Done.", 10800))),
    ("command to run, 3 hours ago", "attention", state(turn(None, cmd, 10800))),
    ("finished, nothing asked", "review", state(turn("", "Done.", 60))),
    ("later step mentioned, box asks nothing", "review", state(turn("", later, 60))),
    ("later step mentioned, no box", "review", state(turn(None, later, 60))),
    ("real request in the text, no box", "attention", state(turn(None, "I need you to approve the change.", 60))),
    ("question answered, then short reply", "review", state(turn("Patch it?", "Done.", 600) + turn(None, "Sure.", 60))),
    ("question answered with a big image", "review",
     state(turn("Patch it?", "Done.", 600) + [big, line("assistant", [dict(type="text", text="Nice.")], 40, stop="end_turn")])),
    ("working again after the question", "running",
     state(turn("Patch it?", "Done.", 600) + [line("user", "yes", 5)], status="busy")),
    ("terminal chat with a command in it", "attention", state(turn(None, cmd, 60), entry="cli")),
    ("finished, background command running", "review", state(turn(None, "Done.", 60), entry="cli", status="shell")),
    ("same, over an hour ago", "idle", state(turn(None, "Done.", 7200), entry="cli", status="shell")),
    ("finished, unknown status word", "review", state(turn(None, "Done.", 60), status="newword")),
    ("not finished, unknown status word", "unknown", state([line("user", "go", 5)], status="newword")),
    ("question left open with a background command", "attention", state(turn("Patch it?", "Done.", 60), status="shell")),
    ("short command hand-off in the Claude app", "attention", state(turn(None, short, 60))),
    ("command shown only as an example", "review", state(turn(None, "For example:\n\n" + short, 60))),
    ("question that never reached the user", "review", state(failed_box())),
    ("box that asks \"None.\"", "review", state(turn("None.", "Done.", 60))),
    ("terminal inside VS Code", ("VS Code", True, True), place(True)),
    ("terminal outside VS Code", ("Terminal", False, False), place(False)),
    ("what counts as Claude", [True, True, False, False, False], [hq["claude_binary"](p) for p in (
        b"/Users/x/.local/share/claude/versions/2.1.341", b"/opt/homebrew/bin/claude",
        b"/Users/x/claude/versions/notes/vim", b"/Users/x/claude/versions/2.1.341/bash", b"")]),
    ("unchanged list is not sent again", ["idle", "same", "running"], updates()),
    ("token totals reused only while nothing changed", (100, True, 200, 200, 0), totals()),
    ("limits of two accounts stay apart", {"Terminal": 90, "Desktop": 53}, limits()),
]
failed = 0
for name, want, got in cases:
    failed += got != want
    print("pass" if got == want else "FAIL", "|", name, "|", got)
print(f"{len(cases) - failed} of {len(cases)} as expected")
sys.exit(bool(failed))
