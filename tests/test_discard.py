"""Discard and answers given elsewhere, with the real hook talking to a real broker over a socket."""
import asyncio
import contextlib
import datetime
import importlib.machinery
import importlib.util
import io
import json
import os
import runpy
import sys
import tempfile
import time
import unittest
from pathlib import Path

sys.dont_write_bytecode = True
RES = Path(__file__).resolve().parent.parent / "Resources"
hq = runpy.run_path(str(RES / "bridge.py"), run_name="hq_check")
loader = importlib.machinery.SourceFileLoader("hq_hook", str(RES / "hq-hook"))
hook = importlib.util.module_from_spec(importlib.util.spec_from_loader("hq_hook", loader))
loader.exec_module(hook)
hud = runpy.run_path(str(RES / "Fallback" / "hud-hook"), run_name="hud_check")
SID = "11111111-2222-4333-8444-555555555555"
OPTIONS = [dict(label="Yes", description=""), dict(label="No", description="")]
QUESTION = ("AskUserQuestion", dict(questions=[dict(header="Pick", question="Ship it?", multiSelect=False, options=OPTIONS)]))
BASH = ("Bash", dict(command="ls", description="List"))
SWAPPED = ("Bash", dict(description="List", command="ls"))  # the same call, as the transcript orders it
SECRET = ("Bash", dict(command="echo password"))


def record(kind, block, at, **extra):
    ts = datetime.datetime.fromtimestamp(at, datetime.timezone.utc).isoformat().replace("+00:00", "Z")
    return json.dumps(dict(type=kind, timestamp=ts, message=dict(content=[block]), **extra)) + "\n"


def asked(tool, tid="t1", at=None, **extra):
    return record("assistant", dict(type="tool_use", id=tid, name=tool[0], input=tool[1]), at or time.time() - 5, **extra)


def reply(tid="t1", at=None, **extra):
    return record("user", dict(type="tool_result", tool_use_id=tid, content="x"), at or time.time() + 5, **extra)


class Discard(unittest.TestCase):
    def run_hook(self, tool, act, old=False, transcript=""):
        """Start the hook on `tool`, let act(broker, key, step) run, return (decision, HUD opened, buffered states)."""
        async def go():
            with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
                os.chmod(tmp, 0o700)
                sock, path = Path(tmp) / "s", Path(tmp) / f"{SID}.jsonl"
                path.write_text(transcript)
                broker, opened = hq["Broker"](), []
                broker.rows = [dict(id=SID, host="VS Code", state="attention", time=time.time() - 1, reminder=None, summary="Question waiting")]
                server = await asyncio.start_unix_server(broker.handle, str(sock))
                panel = dict(hud, run_panel=lambda request, env: (opened.append(1), 0), parse_panel_output=lambda *_: None, decide=lambda request, result, args: result and hud["decide"](request, result, args))
                payload = dict(session_id=SID, cwd="/x", tool_name=tool[0], tool_input=tool[1])
                real = hook.prepare
                if old:
                    hook.prepare = lambda p, r: {k: v for k, v in real(p, r).items() if k != "aside"}
                try:
                    task = asyncio.create_task(asyncio.to_thread(hook.route, panel, payload, sock, {}))
                    while not broker.pending:
                        await asyncio.sleep(0.01)
                    await act(broker, next(iter(broker.pending)), path, task)
                    server.close()
                    for _, future, _ in list(broker.pending.values()):  # HQ quits
                        if not future.done():
                            future.cancel()
                    for event in list(broker.aside.values()):
                        event.set()
                    return await asyncio.wait_for(task, 5), bool(opened)
                finally:
                    hook.prepare = real
        with contextlib.redirect_stdout(io.StringIO()):
            return asyncio.run(go())

    def seen(self, broker):
        out, broker.sent = io.StringIO(), None
        with contextlib.redirect_stdout(out):
            broker.emit()
        state = json.loads(out.getvalue())
        return len(state["prompts"]), state["rows"][0]["state"]

    def test_discard_hides_it_and_decides_nothing(self):
        for tool in (QUESTION, BASH, SECRET):
            async def act(broker, key, path, task):
                self.assertEqual(self.seen(broker)[0], 1)
                broker.decide(dict(id=key, action="discard"))
                broker.decide(dict(id=key, action="allow"))  # too late: it was put aside
                self.assertEqual(self.seen(broker), (0, "idle"))
                await asyncio.sleep(0.2)
                self.assertFalse(task.done(), "the hook must keep waiting, so Claude's prompt is untouched")
                broker.rows = [dict(broker.rows[0], time=time.time() + 1)]
                self.assertEqual(self.seen(broker), (0, "attention"), "a later request must show")
            self.assertEqual(self.run_hook(tool, act), (None, False), tool[0])

    def test_older_hook_is_only_hidden(self):
        async def act(broker, key, path, task):
            broker.decide(dict(id=key, action="discard"))
            await asyncio.sleep(0.1)
            self.assertFalse(broker.pending[key][1].done())
            self.assertEqual(self.seen(broker), (0, "idle"))
        self.assertEqual(self.run_hook(QUESTION, act, old=True), (None, True))  # it opens the HUD when HQ quits, as before

    def test_answer_elsewhere_clears_it(self):
        for tool, recorded in ((QUESTION, QUESTION), (BASH, SWAPPED)):
            async def act(broker, key, path, task):
                paths = {SID: path}
                self.assertEqual(broker.settled(paths), [])
                with path.open("a") as f:  # the answer, then something far bigger than the part normally read
                    f.write(reply(at=answer) + json.dumps(dict(type="user", big="x" * 900000)) + "\n")
                os.utime(path, (time.time() + 9, time.time() + 9))
                (found, when), = broker.settled(paths)
                self.assertEqual((found, round(when)), (key, round(answer)))
                broker.discard(key, answered=when)
                self.assertEqual(self.seen(broker), (0, "idle"))
                broker.rows = [dict(broker.rows[0], time=answer + 0.5)]
                self.assertEqual(self.seen(broker), (0, "attention"), "a request right after the answer must show")
                self.assertEqual(await asyncio.wait_for(asyncio.shield(task), 5), None)
                await asyncio.sleep(0.05)
                self.assertEqual((broker.pending, broker.aside), ({}, {}))
            answer = time.time() + 3
            self.assertEqual(self.run_hook(tool, act, transcript=asked(recorded)), (None, False), tool[0])

    def test_no_second_alert_once_claude_closes_it(self):
        async def go():
            broker = hq["Broker"]()
            broker.rows = [dict(id=SID, host="VS Code", state="attention", time=time.time() - 1, reminder=None, summary="Question waiting")]
            with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
                server = await asyncio.start_unix_server(broker.handle, tmp + "/s")
                _, writer = await asyncio.open_unix_connection(tmp + "/s")
                event = dict(id="a" * 32, session=SID, folder="x", tool="Bash", detail='"ls"', questions=[], handoff=False, aside=True)
                writer.write((json.dumps(event) + "\n").encode())
                while not broker.pending:
                    await asyncio.sleep(0.01)
                writer.close()
                while broker.pending:
                    await asyncio.sleep(0.01)
                server.close()
            return self.seen(broker)
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(asyncio.run(go()), (0, "idle"))

    def test_a_normal_answer_still_gets_through(self):
        async def act(broker, key, path, task):
            broker.decide(dict(id=key, action="allow"))
            await asyncio.wait_for(asyncio.shield(task), 5)
        decision, opened = self.run_hook(BASH, act)
        self.assertEqual((decision["behavior"], opened), ("allow", False))

    def test_only_this_request_counts_as_answered(self):
        now = time.time()
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "t.jsonl"
            prompt = hook.prepare(dict(session_id=SID, tool_name=QUESTION[0], tool_input=QUESTION[1]),
                                  hud["build_request"](dict(session_id=SID, cwd="/x", tool_name=QUESTION[0], tool_input=QUESTION[1])))
            other = ("AskUserQuestion", dict(questions=[dict(header="Pick", question="Delete it?", options=OPTIONS)]))
            cases = [
                ("answered", True, asked(QUESTION) + reply()),
                ("still open", False, asked(QUESTION)),
                ("same question, answered before this one", False, asked(QUESTION, at=now - 90) + reply(at=now - 60) + asked(QUESTION, "t2")),
                ("another question answered", False, asked(QUESTION) + asked(other, "t2") + reply("t2")),
                ("the same question twice, one still open", False, asked(QUESTION) + asked(QUESTION, "t2") + reply()),
                ("a result without its question", False, reply("t9")),
                ("a subagent's copy", False, asked(QUESTION, isSidechain=True) + reply()),
                ("broken lines", False, '{"tool_result"\n[]\n' + json.dumps(dict(timestamp=1, message='"tool_result"')) + "\n" + record("user", "tool_result", now + 5)),
                ("odd input", False, record("assistant", dict(type="tool_use", id="t1", name="AskUserQuestion", input=dict(questions=[None, 3])), now) + reply()),
            ]
            for name, want, text in cases:
                path.write_text(text)
                self.assertIs(bool(hq["answered"](path, prompt, now)), want, name)


if __name__ == "__main__":
    unittest.main()
