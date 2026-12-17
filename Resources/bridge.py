"""Single-user Claude session observer and request broker. No network or disk history."""
import asyncio
import ctypes
import datetime
import fcntl
import json
import os
from pathlib import Path
import re
import stat
import sys
import time
import runpy
import unicodedata

Index = runpy.run_path(str(Path(__file__).with_name("telemetry.py")))["Index"]
ROOT = Path.home() / ".claude"
BASE = ROOT / "hq"
SOCK = BASE / "events.sock"
PRIVATE = re.compile(r"(?i)(?:password|api[_ -]?key|bearer |authorization|secret|access[_ -]?token|sk-[\w-]{12}|gh[pousr]_|-----BEGIN |codes\.md|[a-z0-9_=-]{48,})")
UUID = re.compile(r"[A-Za-z0-9_-]{1,128}")
DESKTOP_ID = re.compile(r"local_[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}")
lib = ctypes.CDLL(None)
SAME = '{"same":true}'  # HQ.swift startBridge() reads this as "nothing changed, still here"
TOTALS_EVERY = 5.5  # seconds between token totals; session states still refresh every 2


def display(raw, limit=170):
    if not isinstance(raw, str) or not raw:
        return ""
    raw = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", raw)
    raw = re.sub(r"(?m)^#{1,6}\s+|\*\*|" + chr(96), "", raw)
    if PRIVATE.search(raw):
        return "Sensitive content hidden"
    value = " ".join("".join(c for c in raw if unicodedata.category(c) not in ("Cf", "Cs")).split())
    return value if len(value) <= limit else value[:limit - 1] + "…"


def executable(pid):
    if type(pid) is not int or not 1 < pid <= 0x7fffffff:
        return b""
    buf = ctypes.create_string_buffer(4096)
    if lib.proc_pidpath(pid, buf, len(buf)) <= 0:
        return b""
    return buf.value


def claude_binary(path):
    path = path.lower()
    return (b"claude" in os.path.basename(path)
            or re.search(rb"/claude/versions/[0-9]+(?:\.[0-9]+)+(?:[-+][a-z0-9._-]+)?$", path) is not None)


def alive(pid):
    return claude_binary(executable(pid))


def parent_pid(pid):
    # Darwin PROC_PIDTBSDINFO starts with flags, status, xstatus, pid, ppid.
    info = (ctypes.c_uint32 * 64)()
    size = lib.proc_pidinfo(pid, 3, 0, ctypes.byref(info), ctypes.sizeof(info))
    return info[4] if size >= 20 and info[3] == pid else 0


def code_terminal(pid, parent=parent_pid, path=executable):
    # Bound the walk. Never inspect process arguments, environment or terminal text.
    for _ in range(12):
        pid = parent(pid)
        if pid < 2:
            break
        binary = path(pid).lower()
        if any(bundle in binary for bundle in (b"/visual studio code.app/contents/",
                                              b"/visual studio code - insiders.app/contents/")):
            return True
        if not binary or b"/terminal.app/" in binary or b"/iterm.app/" in binary:
            break
    return False


def source(value):
    v = str(value).lower()
    if "vscode" in v or "vs-code" in v:
        return "VS Code"
    if "desktop" in v:
        return "Desktop"
    if v in ("cli", "claude-cli", "terminal"):
        return "Terminal"
    return "Claude Code"


def peer_matches(sock):
    uid, gid = ctypes.c_uint(), ctypes.c_uint()
    return lib.getpeereid(sock.fileno(), ctypes.byref(uid), ctypes.byref(gid)) == 0 and uid.value == os.getuid()


# A Desktop Run button in a completed reply is not a PermissionRequest. Inspect
# prose before display shortening, never the contents of a suggested command.
FENCE = re.compile(r"(?ms)^[ \t]*(?:\x60{3,}|~{3,})([^\n]*)\n.*?(?:^[ \t]*(?:\x60{3,}|~{3,})[ \t]*$|\Z)")
WAITING = re.compile(
    r"\b(?:waiting (?:on|for) you(?:r (?:approval|input|confirmation|decision|reply|action|sign.off))?"
    r"|(?:need|needs|require|requires|awaiting|pending) your (?:approval|input|confirmation|decision|sign.off|action)"
    r"|(?:i (?:still )?need you|you(?:'ll| will)? (?:still )?need) to (?:click|run|execute|confirm|choose|approve|merge|press|select)"
    r"|(?:blocked|waiting) (?:on|for) your (?:approval|input|confirmation|decision|action))\b", re.I)
REQUEST = re.compile(
    r"(?:^|[.!?:]\s+)(?:(?:please|now|next|then|can you|could you|would you|you can now)\s+)*"
    r"(?:run|execute|paste|click|press|approve|confirm|select|choose)\b", re.I)
RESOLVED = re.compile(
    r"\b(?:no longer|not|isn't|aren't|was|were|wasn't|nothing(?: else)?(?: is)?(?: still)?|without)\s+(?:still\s+)?(?:waiting|pending|blocked|awaiting|need|require)"
    r"|\b(?:no (?:further )?action (?:is )?(?:needed|required)|already (?:ran|done|approved|merged)|nothing left to do)\b", re.I)

# "When you update it, you'll need to click ..." is about a later day, not a request.
LATER = re.compile(r"^(?:when(?:ever)?|next time)\b.*\byou(?:'ll| will)\b", re.I)


def manual_action(raw, desktop=False):
    if not isinstance(raw,str):return None
    shell=any(m.group(1).strip().lower() in ("bash","shell","sh","zsh","console","terminal","")
              for m in FENCE.finditer(raw))
    prose=FENCE.sub("\n",raw)
    for line in reversed(prose.splitlines()):
        if line.lstrip().startswith(">"):continue
        clean=re.sub(r"[*_#\x60]","",line).strip().replace("’","'")
        clean=re.sub(r"^(?:[-•]|\d+[.)])\s*","",clean)
        for sentence in reversed(re.split(r"(?<=[.!?])\s+",clean)):
            if RESOLVED.search(sentence) or LATER.search(sentence):continue
            if WAITING.search(sentence) or (shell and REQUEST.search(sentence)):
                # A short redacted reminder only. Never turn prose into an allow action.
                return ("Run in Claude" if shell else "Your input requested", display(sentence,190))
    # Desktop offers a Run control for shell fences, including terse handoffs.
    # Keep quoted examples and already completed work out of Needs you.
    if desktop and not RESOLVED.search(prose) and not re.search(
            r"(?i)\b(?:example|sample|for reference|optional|illustration|already|ran|completed|finished|do not run|don't run)\b", prose):
        for fence in FENCE.finditer(raw):
            if fence.group(1).strip().lower() in ("bash","sh","zsh","shell") and len(fence.group().splitlines())>2:
                return ("Run in Claude","Command ready for you to review in Claude.")
    return None


def latest_request(lines, desktop=False):
    """Walk backwards only as far as the most recent conversational turn."""
    latest=None
    resolved=set()
    texts=[]
    final=False
    for line in reversed(lines):
        if not (b'"assistant"' in line or b'"user"' in line):continue
        try:
            obj=json.loads(line)
            if obj.get("isSidechain") or obj.get("isMeta") or obj.get("isCompactSummary") or obj.get("isVisibleInTranscriptOnly"):continue
            kind=obj.get("type")
            if kind not in ("user","assistant"):continue
            msg=obj.get("message") or {}
            content=msg.get("content")
            if isinstance(content,str):content=[{"type":"text","text":content}]
            blocks=[b for b in content if isinstance(b,dict)]
            if kind=="user":
                if latest is not None:break
                for block in blocks:
                    if block.get("type")=="tool_result":
                        resolved.add(block.get("tool_use_id"))
                    elif block.get("type") in ("text","image","document"):
                        value=str(block.get("text","")).strip()
                        if value.startswith(("<system-reminder>","<task-notification>")):continue
                        return None,False
                continue
            key=msg.get("id") or obj.get("requestId") or obj.get("uuid") or "latest"
            if latest is None:
                latest=key
                final=msg.get("stop_reason")=="end_turn"
            elif key!=latest or key=="latest":
                break
            for block in reversed(blocks):
                if block.get("type")=="tool_use" and block.get("name")=="AskUserQuestion":
                    if block.get("id") and block["id"] not in resolved:return None,True
                if block.get("type")=="text" and isinstance(block.get("text"),str):
                    texts.append(block["text"])
        except (ValueError,TypeError,AttributeError,RecursionError):continue
    if final and texts and not resolved:
        return manual_action("\n".join(reversed(texts)),desktop),False
    return None,False


def pending_ask(lines):
    """What a finished turn left in Desktop's next-step box, until the user replies.

    The question, () when the box asks nothing, or None when the turn has no box.
    """
    final, failed = None, set()
    for line in reversed(lines):
        if not (b'"assistant"' in line or b'"user"' in line):continue
        try:
            obj=json.loads(line)
            if obj.get("isSidechain") or obj.get("isMeta") or obj.get("isCompactSummary") or obj.get("isVisibleInTranscriptOnly"):continue
            kind=obj.get("type")
            if kind not in ("user","assistant"):continue
            msg=obj.get("message") or {}
            content=msg.get("content") or []
            if isinstance(content,str):content=[{"type":"text","text":content}]
            blocks=[b for b in content if isinstance(b,dict)]
            if kind=="user":
                failed.update(b.get("tool_use_id") for b in blocks if b.get("type")=="tool_result" and b.get("is_error"))
                if any(b.get("type")=="tool_result" for b in blocks):continue
                if blocks and all(str(b.get("text","")).lstrip().startswith(("<system-reminder>","<task-notification>")) for b in blocks):continue
                return None
            if final is None:
                final=msg.get("stop_reason")=="end_turn"
                if not final:return None
            for block in blocks:
                if block.get("type")=="tool_use" and block.get("name")=="mcp__ccd_turn__wrap_up" and block.get("id") not in failed:
                    ask=display((block.get("input") or {}).get("ask"),190)
                    return ("Your input requested",ask) if ask and ask.lower().strip(" .") not in ("none","n/a","no action needed","nothing") else ()
        except (ValueError,TypeError,AttributeError,RecursionError):continue
    return None


def digest(path, desktop=False):
    # Never forward user messages, tool outputs, or private reasoning.
    with path.open("rb") as stream:
        offset = max(0, path.stat().st_size - 384 * 1024)
        stream.seek(offset)
        if offset:
            stream.readline(384 * 1024)
        lines = stream.read(384 * 1024).splitlines()
    text, tool, final, stamp, bars, recent = "", "", False, 0, [], []
    action, question_pending = latest_request(lines, desktop)
    box = pending_ask(lines)
    if box is not None:  # the turn says itself whether it needs the user, so do not guess from prose
        action = (action[0] if action else box[0], box[1]) if box else None
    for line in reversed(lines):
        if len(line) > 128 * 1024 or (b'"assistant"' not in line and b'"tool_result"' not in line):
            continue
        try:
            item = json.loads(line)
            if item.get("type") != "assistant" or item.get("isSidechain"):
                continue
            msg = item["message"]
            ts = datetime.datetime.fromisoformat(item["timestamp"].replace("Z", "+00:00")).timestamp()
            if not stamp:
                stamp = ts
                final = msg.get("stop_reason") == "end_turn"
            for block in reversed(msg.get("content", [])):
                if block.get("type") == "tool_use":
                    bars.append(int(ts))
                    if len(recent) < 4:
                        inp = block.get("input") or {}
                        name = display(block.get("name"), 48)
                        target = display(os.path.basename(str(inp.get("file_path", ""))), 60)
                        step = name + (" · " + target if target else "")
                        if not tool:
                            tool = step
                        if step:
                            recent.append(dict(label=step, time=ts))
                elif not text and block.get("type") == "text":
                    text = display(block.get("text"), 560)
        except (KeyError, ValueError, TypeError, AttributeError, OverflowError):
            continue
    reminder = ""
    if action:
        reminder, text = action
    return text, tool, final, stamp, bars, recent, reminder, question_pending


def same_request(block, prompt):
    """Whether this tool call in a transcript is the one hq-hook described in `prompt`."""
    args = block.get("input")
    if block.get("name") != prompt["tool"] or not isinstance(args, dict):
        return False
    if prompt["questions"]:
        asked = args.get("questions")
        return isinstance(asked, list) and [(q.get("header") or "", q.get("question")) for q in asked] == [
            (q["header"], q["question"]) for q in prompt["questions"]]
    # Compared as values: Claude orders the keys differently in the transcript.
    return json.loads(prompt["detail"]) == (args["command"] if block["name"] == "Bash" and set(args) == {"command"} else args)


def answered(path, prompt, since, start=0):
    """When Claude got its answer to this request after `since`, so in VS Code, the terminal or Claude itself. 0 if it has not."""
    with path.open("rb") as stream:
        stream.seek(start)
        lines = stream.read(32 * 1024 * 1024).splitlines()
    results, latest = {}, 0
    for line in reversed(lines):
        if b'"tool_result"' not in line and b'"tool_use"' not in line:
            continue
        try:
            item = json.loads(line)
            if item.get("isSidechain"):
                continue
            ts = datetime.datetime.fromisoformat(item["timestamp"].replace("Z", "+00:00")).timestamp()
            for block in item["message"]["content"]:
                if block.get("type") == "tool_result":
                    results[block.get("tool_use_id")] = ts
                elif block.get("type") == "tool_use" and same_request(block, prompt):
                    if block.get("id") not in results:
                        return 0  # an identical request is still open, and it may be this one
                    if results[block["id"]] > since:
                        latest = max(latest, results[block["id"]])
        except (KeyError, ValueError, TypeError, AttributeError, OverflowError, RecursionError):
            continue
    return latest


class Registry:
    def __init__(self, root=ROOT, check=alive, terminal=code_terminal):
        self.root, self.check, self.terminal = root, check, terminal
        self.paths, self.cache = {}, {}

    def history(self, sid, desktop=False):
        path = self.paths.get(sid)
        if not path or not path.is_file():
            path = next((self.root / "projects").glob("*/" + sid + ".jsonl"), None)
        if not path or path.is_symlink() or path.parent.is_symlink():
            return "", "", False, 0, [], [], "", False
        self.paths[sid] = path
        key = (path.stat().st_mtime_ns,desktop)
        if self.cache.get(sid, (None,))[0] != key:
            self.cache[sid] = key, digest(path,desktop)
        return self.cache[sid][1]

    def collect(self):
        now = time.time()
        rows = {}
        folder = self.root / "sessions"
        for p in folder.glob("*.json"):
            try:
                if not p.stem.isdigit() or p.is_symlink() or p.stat().st_size > 128000:
                    continue
                d = json.loads(p.read_bytes())
                pid, sid = d["pid"], d["sessionId"]
                if not UUID.fullmatch(sid) or str(pid) != p.stem or not self.check(pid):
                    continue
                if d.get("kind") in ("subagent", "worker"):
                    continue
                host = source(d.get("entrypoint"))
                integrated = host == "Terminal" and self.terminal(pid)
                if integrated:
                    host = "VS Code"
                folder_name = display(Path(d.get("cwd") or "/").name, 72) or "Claude Code"
                title = display(d.get("name"), 110) or folder_name
                status = str(d.get("status", "")).lower()
                when = float(d.get("statusUpdatedAt") or d.get("updatedAt") or d.get("startedAt") or 0)
                if when > 1e11:
                    when /= 1000
                try:
                    text, tool, final, stamp, bars, recent, reminder, question_pending = self.history(sid,host=="Desktop")
                except OSError:
                    text, tool, final, stamp, bars, recent, reminder, question_pending = "", "", False, 0, [], [], "", False
                if status in ("waiting", "needs_input", "needs-input", "permission", "blocked", "waiting_for_input", "awaiting_input", "input", "waiting_for_permission", "waiting-for-input", "waiting-for-permission", "requires_action"):
                    state, summary = "attention", "Waiting for input in " + host
                    reminder = ""
                elif question_pending:
                    state, summary = "attention", "Question waiting · Open the session to answer in " + host
                    when = stamp or when  # a question is as old as itself, whatever the session status does next
                elif reminder:
                    state, summary = "attention", text or reminder
                elif status in ("busy", "working", "running", "active", "processing", "thinking"):
                    state, summary = "running", ("Latest tool · " + tool if tool and not final else text) or "Working in " + folder_name
                # "shell": the turn is over but a background command still runs. Any new word: trust the transcript.
                elif final or status in ("idle", "done", "stopped", "completed", "shell"):
                    state = "review" if final and 0 <= now - stamp < 3600 else "idle"
                    summary = text or ("Last tool · " + tool if tool else "No recent assistant update")
                    if status == "shell":
                        summary = "Command still running · " + summary
                else:
                    state, summary = "unknown", "Status unavailable · " + (display(status, 32) or "unknown")
                native = d.get("hostSessionId")
                if host != "Desktop" or not isinstance(native, str) or not DESKTOP_ID.fullmatch(native):
                    native = None
                cwd = d.get("cwd")
                editor = cwd if integrated and isinstance(cwd, str) and os.path.isdir(cwd) else None
                rows[sid] = dict(id=sid, title=title, folder=folder_name, host=host, desktopID=native, editorFolder=editor, integratedTerminal=integrated,
                                 state=state, summary=summary, time=max(when, stamp),
                                 reminder=reminder or None, reminderTime=stamp if reminder else None,
                                 recent=recent, bars=[t for t in bars if now - 3600 < t <= now][:512])
            except (OSError, ValueError, KeyError, TypeError, AttributeError, OverflowError):
                continue
        for sid in set(self.paths) - rows.keys():
            self.cache.pop(sid, None)
            self.paths.pop(sid, None)
        return list(rows.values())


def valid_questions(questions):
    if not isinstance(questions, list) or len(questions) > 4:
        return False
    for q in questions:
        if not isinstance(q, dict) or not all(isinstance(q.get(k), str) for k in ("header", "question")):
            return False
        if not all(isinstance(q.get(k), bool) for k in ("multiSelect", "caution")):
            return False
        if q.get("command") is not None and not isinstance(q["command"], str):
            return False
        choices = q.get("options")
        if not isinstance(choices, list) or not 2 <= len(choices) <= 4:
            return False
        if any(not isinstance(o, dict) or not all(isinstance(o.get(k), str) for k in ("label", "description")) for o in choices):
            return False
    return True


def validated_reply(prompt, obj):
    action = obj.get("action")
    if action == "hud":
        return {"action": "hud"}
    if prompt["handoff"]:
        return None
    qs = prompt["questions"]
    if not qs:
        return {"action": action} if action in ("allow", "deny") else None
    answers = obj.get("answers")
    if action != "answered" or not isinstance(answers, list) or len(answers) != len(qs):
        return None
    result = []
    for q, choice in zip(qs, answers):
        if not isinstance(choice, dict):
            return None
        indices, other = choice.get("selected"), choice.get("other")
        if not isinstance(indices, list) or any(type(i) is not int or not 0 <= i < len(q["options"]) for i in indices):
            return None
        if len(indices) != len(set(indices)):
            return None
        if other is not None and (not isinstance(other, str) or not other.strip() or len(other) > 2000):
            return None
        count = len(indices) + int(other is not None)
        if not count or (not q["multiSelect"] and count != 1):
            return None
        result.append(dict(selected=indices, other=other))
    return {"action": "answered", "answers": result}


class Broker:
    def __init__(self):
        self.pending = {}
        self.rows = []
        self.online = False
        self.usage = {}
        self.meters = {}
        self.limits = {}
        self.indexing = True
        self.sent = None
        self.aside = {}  # requests taken off HQ; the event is set once Claude has its answer
        self.quiet = {}  # session: (until when its "waiting" is dealt with, what to show instead)
        self.read = {}

    def meter(self, data):
        sid = data.get("session")
        if not isinstance(sid,str) or not UUID.fullmatch(sid):return
        now=time.time()
        context=data.get("context")
        if type(context) in (int,float) and 0<=context<=100:
            self.meters[sid]=(now,context)
        # Terminal and Desktop can be signed in to different accounts, so never merge their limits.
        origin=next((r["host"] for r in self.rows if r["id"]==sid),"Other")
        for key in ("five","week"):
            item=data.get(key)
            if not isinstance(item,dict):continue
            pct,reset=item.get("used"),item.get("reset")
            if type(pct) in (int,float) and 0<=pct<=100 and type(reset) in (int,float) and now<reset<now+8*86400:
                self.limits.setdefault(origin,{})[key]=dict(used=pct,reset=reset,stamp=now)


    def emit(self):
        now=time.time()
        fresh={o:{k:v for k,v in d.items() if v["reset"]>now and now-v["stamp"]<86400} for o,d in self.limits.items()}
        self.limits={o:d for o,d in fresh.items() if d}
        latest=max(self.limits.values(),key=lambda d:max(v["stamp"] for v in d.values()),default={})
        self.meters={k:v for k,v in self.meters.items() if now-v[0]<300}
        rows=[]
        for row in self.rows:
            sid=row["id"]
            usage=self.usage.get(sid)
            row=dict(row,usage=usage)
            until,instead=self.quiet.get(sid,(0,""))
            if row["state"]=="attention" and not row.get("reminder") and row["time"]<=until:
                row.update(state="idle",summary=instead+row["host"])
            if usage and sid in self.meters and self.meters[sid][0]>=usage["last"]:
                row["usage"]=dict(usage,reported=self.meters[sid][1])
            if usage:
                last=max((a["last"] for a in usage["agents"] if a["state"]=="active"),default=0)
                if last>row["time"] and row["state"]!="attention":
                    row.update(time=last,state="running",summary="Subagent activity · "+next(a["name"] for a in usage["agents"] if a["last"]==last))
            rows.append(row)
        text=json.dumps(dict(rows=rows, indexing=self.indexing, limits=latest, limitsBySource=self.limits, meterEnabled=meter_enabled(), prompts=[p[0] for k,p in self.pending.items() if k not in self.aside],
                              online=self.online, installed=installed()), allow_nan=False)
        # Hundreds of agents make this a few hundred KB, so an unchanged list is only acknowledged.
        print(SAME if text==self.sent else text, flush=True)
        self.sent=text

    async def handle(self, reader, writer):
        nonce = None
        try:
            if not peer_matches(writer.get_extra_info("socket")):
                return
            data = json.loads(await asyncio.wait_for(reader.readline(), 2))
            if isinstance(data,dict) and data.get("type")=="meter":
                self.meter(data)
                return
            key = data["id"]
            if not re.fullmatch("[0-9a-f]{32}", key) or key in self.pending or len(self.pending) >= 32:
                return
            if not UUID.fullmatch(data["session"]) or not all(isinstance(data[k], str) for k in ("folder", "tool", "detail")):
                return
            if not valid_questions(data.get("questions")) or not isinstance(data.get("handoff"), bool):
                return
            if (data["tool"] == "AskUserQuestion") != bool(data["questions"]):
                return
            future = asyncio.get_running_loop().create_future()
            nonce = key
            started = time.time()
            self.pending[key] = (data, future, started)
            self.emit()
            lost = asyncio.create_task(reader.read(1))
            try:
                done, _ = await asyncio.wait((future, lost), timeout=3400, return_when=asyncio.FIRST_COMPLETED)
                if lost in done and not future.done():  # Claude ended the hook itself: answered or cancelled there
                    self.quiet[data["session"]] = (time.time(), "Closed in ")
                if lost not in done and future in done and not reader.at_eof():
                    writer.write((json.dumps({"id": key, **future.result()}, ensure_ascii=False) + "\n").encode())
                    await writer.drain()
                    if key in self.aside:
                        over = asyncio.create_task(self.aside[key].wait())
                        await asyncio.wait((over, lost), timeout=max(0, 3400 - (time.time() - started)), return_when=asyncio.FIRST_COMPLETED)
                        over.cancel()
            finally:
                lost.cancel()
        except (ValueError, KeyError, TypeError, OSError, asyncio.TimeoutError):
            pass
        finally:
            writer.close()
            if nonce:
                self.pending.pop(nonce, None)
                self.aside.pop(nonce, None)
                self.read.pop(nonce, None)
                self.emit()

    def decide(self, obj):
        if not isinstance(obj, dict) or not isinstance(obj.get("id"), str):
            return
        item = self.pending.get(obj.get("id"))
        if not item:
            return
        if obj.get("action") == "discard":
            self.discard(obj["id"])
            return
        prompt, future, _ = item
        reply = validated_reply(prompt, obj)
        if reply is not None and not future.done():
            if reply["action"] != "hud":
                # Until the next look at this session it still says "waiting"; that is not a new request.
                self.quiet[prompt["session"]] = (time.time(), "Answer sent · ")
            future.set_result(reply)

    def discard(self, key, answered=0):
        """Take a request off HQ without deciding it. Claude's own prompt stays as it is."""
        prompt, future, _ = self.pending[key]
        if key not in self.aside:
            if future.done():
                return
            self.aside[key] = asyncio.Event()
            self.quiet[prompt["session"]] = (answered, "Answered in ") if answered else (time.time(), "Discarded here · Still open in ")
            if prompt.get("aside") is True:  # an older hook would open the HUD, so it is only hidden
                future.set_result({"action": "discard"})
        if answered:
            self.aside[key].set()
        self.emit()

    def settled(self, paths):
        """Requests that were answered somewhere else, and when. Reads a transcript only after it changed."""
        found = []
        for key, (prompt, _, since) in list(self.pending.items()):
            try:
                if prompt["handoff"]:  # hq-hook kept its content back, so there is nothing to compare
                    continue
                path = paths[prompt["session"]]
                info = path.stat()
                changed, start = self.read.get(key, (0, max(0, info.st_size - 384 * 1024)))
                if changed == info.st_mtime_ns:
                    continue
                self.read[key] = info.st_mtime_ns, start
                when = answered(path, prompt, since, start)
                if when:
                    found.append((key, when))
            except (KeyError, OSError):
                continue
        return found

    async def observe(self):
        registry = Registry()
        index = Index()
        work = None
        scanned = -TOTALS_EVERY
        while True:
            self.rows = await asyncio.to_thread(registry.collect)
            for key, when in await asyncio.to_thread(self.settled, dict(registry.paths)) if self.pending else ():
                if key in self.pending:
                    self.discard(key, answered=when)
            if work and work.done():
                try:
                    self.usage = work.result()
                    self.indexing = False
                except Exception:
                    self.usage = {}
                    self.indexing = True
                work = None
            if not work and time.monotonic() - scanned >= TOTALS_EVERY:
                scanned = time.monotonic()
                work = asyncio.create_task(asyncio.to_thread(index.scan,dict(registry.paths)))
            self.emit()
            await asyncio.sleep(2)


def meter_enabled():
    try:
        return json.loads((ROOT/"settings.json").read_bytes())["statusLine"]["command"].startswith("~/.claude/hq/hq-status")
    except (ValueError,OSError,KeyError,TypeError,AttributeError):
        return False


def installed():
    try:
        settings = json.loads((ROOT / "settings.json").read_bytes())
        return any(h.get("command") == "~/.claude/hq/hq-hook"
                   for g in settings["hooks"]["PermissionRequest"] for h in g["hooks"])
    except (ValueError, OSError, KeyError, TypeError, AttributeError):
        return False


def refresh_hook(base=BASE):
    """Claude runs a copy of hq-hook in the HQ folder. Once connected, keep that copy on this version."""
    ours, copy = Path(__file__).with_name("hq-hook"), base / "hq-hook"
    try:
        if installed() and copy.is_file() and copy.read_bytes() != ours.read_bytes():
            install = runpy.run_path(str(Path(__file__).with_name("configure.py")))["install_file"]
            install(ours, copy, b"Route one PermissionRequest to HQ")
    except (OSError, RuntimeError):
        pass


async def main():
    os.umask(0o077)
    BASE.mkdir(mode=0o700, exist_ok=True)
    mode = BASE.lstat()
    if not stat.S_ISDIR(mode.st_mode) or mode.st_uid != os.getuid() or mode.st_mode & 0o077:
        raise PermissionError()
    lock = (BASE / "broker.lock").open("a")
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    if SOCK.exists():
        if not stat.S_ISSOCK(SOCK.lstat().st_mode):
            raise PermissionError()
        SOCK.unlink()
    refresh_hook()
    broker = Broker()
    server = await asyncio.start_unix_server(broker.handle, str(SOCK), limit=65536)
    broker.online = True
    reader = asyncio.StreamReader()
    await asyncio.get_running_loop().connect_read_pipe(lambda: asyncio.StreamReaderProtocol(reader), sys.stdin)
    monitor = asyncio.create_task(broker.observe())
    try:
        async with server:
            while True:
                line = await reader.readline()
                if not line:
                    break
                try:
                    broker.decide(json.loads(line))
                except (TypeError, ValueError, AttributeError):
                    continue
    finally:
        monitor.cancel()
        SOCK.unlink(missing_ok=True)
        lock.close()


if __name__ == "__main__":
    asyncio.run(main())
