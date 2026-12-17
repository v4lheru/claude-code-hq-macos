"""Aggregate local request metadata. No raw tool arguments or transcript text retained."""
import collections
import datetime
import hashlib
import json
import os
from pathlib import Path
import re
import time

# Standard USD / million tokens (2026-12-15). Read, 5m write and 1h write differ.
# https://platform.claude.com/docs/en/about-claude/pricing
RATES = {"opus-5-5": (4,20,.20), "opus-5": (5,25,.50), "sonnet-5-5": (2,10,.10),
         "sonnet-5": (2,10,.20), "haiku-4-5": (1,5,.10),
         **{"opus-4-"+str(n): (5,25,.50) for n in range(5,9)},
         **{"sonnet-4-"+str(n): (3,15,.30) for n in (5,6)}}
MILLION = {"opus-5-5","opus-5","sonnet-5","sonnet-5-5","opus-4-8","opus-4-7","opus-4-6","sonnet-4-6"}
FIELDS = ("input","writes","reads","output","requests","cost","unknown","today","recent","errors","calls","prior")
def blank():
    return dict.fromkeys(FIELDS,0)

def count(x):
    return x if type(x) is int and 0 <= x < 10**10 else 0

def stamp(d):
    try:
        return datetime.datetime.fromisoformat(d["timestamp"].replace("Z","+00:00")).timestamp()
    except (KeyError,AttributeError,TypeError,ValueError,OverflowError,OSError):
        return 0

def usage(message):
    u=message["usage"]
    key=re.sub(r"-[0-9]{8}$","",message["model"].removeprefix("claude-"))
    a,w,r,o=[count(u.get(k)) for k in ("input_tokens","cache_creation_input_tokens","cache_read_input_tokens","output_tokens")]
    cache=u.get("cache_creation") or {}
    hour=count(cache.get("ephemeral_1h_input_tokens"))
    short=count(cache.get("ephemeral_5m_input_tokens"))
    rate=RATES.get(key)
    if key=="haiku-5-5":
        rate=(.1,.5,.01) if a+w+r<=100000 else (.5,2.5,.05)
    price=None
    if rate and hour+short==w:
        price=((a+1.25*short+2*hour)*rate[0]+o*rate[1]+r*rate[2])/1e6
    return (a,w,r,o,price,key)

def window(model):
    """The context size Claude Code really uses: autoCompactWindow in settings can be far below the model's maximum."""
    size=1000000 if model in MILLION else 0
    try:
        cap=json.loads((Path.home()/".claude/settings.json").read_bytes()).get("autoCompactWindow")
    except (ValueError,OSError,AttributeError):
        cap=None
    return min(size,cap) if size and type(cap) is int and cap>0 else size

def pretty(key):
    parts=key.split("-")
    return (parts[0].title()+" "+".".join(parts[1:])).strip()[:36]

def safe_label(value, fallback):
    if not isinstance(value,str) or not re.fullmatch(r"[A-Za-z0-9_.: -]{1,72}",value) or re.search(
            r"(?i)secret|token|password|key=|[A-Za-z0-9_=-]{40,}",value):
        return fallback
    return value

class Stream:
    def __init__(self):
        self.pos=0
        self.fingerprint=None
        self.requests={}
        self.calls=collections.Counter()
        self.tools=collections.deque(maxlen=4)
        self.pending={}
        self.errors=0
        self.failed={}
        self.last=0
        self.first=0
        self.ended=False
        self.effort=""
        self.model=""
        self.context=0
        self.partial=False
        self.meta={}
        self.meta_key=None
        self.skip=False

    def read(self,path,sid,child):
        st=path.stat()
        key=(st.st_dev,st.st_ino,st.st_mtime_ns,st.st_size)
        if self.fingerprint and (key[:2]!=self.fingerprint[:2] or st.st_size<self.pos or
                 (key!=self.fingerprint and st.st_size<=self.fingerprint[3])):
            self.__init__()
        if child:
            meta=path.with_suffix(".meta.json")
            try:
                s=meta.lstat()
                if not meta.is_symlink() and s.st_size<131072 and self.meta_key!=s.st_mtime_ns:
                    raw=json.loads(meta.read_bytes())
                    self.meta={k:raw.get(k) for k in ("finished","agentType","name")}
                    self.meta_key=s.st_mtime_ns
            except (ValueError,OSError,AttributeError):
                self.meta={}
        if self.fingerprint==key:
            return
        with path.open("rb") as file:
            file.seek(self.pos)
            while file.tell()<st.st_size:
                line=file.readline(2*1024*1024)
                if not line:break
                if not line.endswith(b"\n"):
                    if len(line)<2*1024*1024: break
                    self.skip=True
                    self.partial=True
                self.pos=file.tell()
                if self.skip:
                    if line.endswith(b"\n"):self.skip=False
                    continue
                if b'"assistant"' not in line and b'"tool_result"' not in line:continue
                try:
                    d=json.loads(line)
                    if d.get("sessionId")!=sid or (not child and d.get("isSidechain")):continue
                    self.event(d)
                except (ValueError,KeyError,AttributeError,TypeError,OverflowError,RecursionError):
                    self.partial=True
        self.fingerprint=key

    def event(self,d):
        msg=d.get("message") or {}
        blocks=msg.get("content")
        ts=stamp(d)
        if not ts:return
        if d.get("type")=="user":
            for z in blocks if isinstance(blocks,list) else []:
                if not isinstance(z,dict) or z.get("type")!="tool_result":continue
                pair=self.pending.pop(z.get("tool_use_id"),None)
                if not pair:continue
                name,signature=pair
                if z.get("is_error") is True:
                    self.errors+=1
                    self.failed[signature]=([t for t in self.failed.get(signature,[]) if t>ts-300]+[ts])[-10:]
                else:
                    self.failed.pop(signature,None)
            return
        if d.get("type")!="assistant" or not str(msg.get("model","")).startswith("claude-"):return
        rid=d.get("requestId") or msg.get("id")
        if rid and isinstance(msg.get("usage"),dict) and msg["usage"]:
            rec=usage(msg)
            self.requests[rid]=(ts,rec)
            if ts>=self.last:
                self.model=rec[-1]
                self.context=sum(rec[:3])
                self.effort=safe_label(d.get("effort"),self.effort)
                self.ended=msg.get("stop_reason")=="end_turn"
                self.last=ts
            if not self.first:self.first=ts
        for z in blocks if isinstance(blocks,list) else []:
            if not isinstance(z,dict) or z.get("type")!="tool_use":continue
            tid=z.get("id")
            if not tid or tid in self.pending:continue
            name=safe_label(z.get("name"),"Tool")
            signature=(name,hashlib.blake2s(json.dumps(z.get("input"),sort_keys=True).encode(),digest_size=12).digest())
            self.pending[tid]=(name,signature)
            self.calls[name]+=1
            self.tools.appendleft(dict(label=name,time=ts))
        if len(self.pending)>256:self.pending=dict(list(self.pending.items())[-128:])

    def stats(self,seen,now,midnight):
        res=blank()
        prior=0
        for rid,(ts,(a,w,r,o,price,_)) in self.requests.items():
            if rid in seen:continue
            seen.add(rid)
            res["input"]+=a
            res["writes"]+=w
            res["reads"]+=r
            res["output"]+=o
            res["requests"]+=1
            res["cost"]+=price or 0
            res["unknown"]+=int(price is None)
            if midnight<=ts<=now+5:res["today"]+=o
            if now-300<=ts<=now+5:res["recent"]+=o
            if now-2100<=ts<now-300:prior+=o
        res["prior"]=prior
        res["calls"]=sum(self.calls.values())
        res["errors"]=self.errors
        return res

    def warning(self,now):
        for (name,_),timestamps in self.failed.items():
            n=sum(t>=now-300 for t in timestamps)
            if n>=3:return f"{name} failed {n} times with the same input in 5 min"
        return ""

class Index:
    REUSE=30  # seconds an untouched session keeps its totals; "active" and "today" also depend on the clock

    def __init__(self):
        self.files={}
        self.done={}

    def scan(self,paths,now=None):
        now=now or time.time()
        midnight=datetime.datetime.fromtimestamp(now).replace(hour=0,minute=0,second=0,microsecond=0).timestamp()
        keep=set()
        result={}
        for sid,p in paths.items():
            folder=p.with_suffix("")/"subagents"
            group=[p]
            if not folder.is_symlink() and not folder.parent.is_symlink():
                group+=sorted(folder.glob("agent-*.jsonl"))
            agents=[]
            seen=set()
            partial=False
            children=blank()
            warning=""
            tool_counts=collections.Counter()
            main=None
            streams=[]
            for file in group:
                if file.is_symlink() or file.parent.is_symlink() or not file.is_file():continue
                keep.add(file)
                stream=self.files.setdefault(file,Stream())
                try:
                    stream.read(file,sid,file!=p)
                except (ValueError,OSError,TypeError):
                    partial=True
                    continue
                streams.append((file,stream))
            key=(partial,midnight,[(str(f),s.fingerprint,s.meta_key) for f,s in streams])
            old=self.done.get(sid)
            if old and old[0]==key and 0<=now-old[1]<self.REUSE:
                if old[2]:result[sid]=old[2]
                continue
            self.done[sid]=(key,now,None)
            for file,stream in streams:
                partial|=stream.partial
                stats=stream.stats(seen,now,midnight)
                tool_counts.update(stream.calls)
                warn=stream.warning(now)
                if file==p:
                    main=stream
                    totals=stats
                    warning=warn
                    continue
                if not stream.last and not stream.meta:continue
                for k in children:children[k]+=stats[k]
                role=safe_label(stream.meta.get("agentType"),"Subagent").split(":")[-1].removeprefix("pact-").replace("-"," ").title()
                name=safe_label(stream.meta.get("name"),role)
                finished=stream.meta.get("finished") is True or stream.ended
                state="done" if finished else "active" if now-120<=stream.last<=now+5 else "quiet"
                if not warning and warn and not finished:warning=name+" · "+warn
                agents.append(dict(id=file.stem[6:],name=name,role=role,model=pretty(stream.model),
                    state=state,start=stream.first,last=stream.last,stats=stats,tools=list(stream.tools)))
            if main is None:continue
            agents.sort(key=lambda x:(x["state"]!="active",-x["last"]))
            recent=totals["recent"]+children["recent"]
            prior=totals["prior"]+children["prior"]
            if not warning and prior>=6000 and recent>=10000 and recent*6>=prior*3:
                warning=f"Output pace {recent*6/prior:.1f}× the previous 30 min"
            result[sid]=dict(main=totals,children=children,agents=agents,
                model=pretty(main.model),effort=main.effort,context=main.context,
                capacity=window(main.model),start=main.first,last=main.last,
                warning=warning,partial=partial,top=[dict(name=k,count=v) for k,v in tool_counts.most_common(6)])
            self.done[sid]=(key,now,result[sid])
        self.done={k:v for k,v in self.done.items() if k in paths}
        self.files={k:v for k,v in self.files.items() if k in keep}
        return result
