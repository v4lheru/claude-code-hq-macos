#!/usr/bin/python3
"""Manage local HQ integrations while preserving unrelated Claude settings."""
import json
import os
from pathlib import Path
import stat
import sys
import tempfile

ROOT = Path.home() / ".claude"
OLD = "~/.claude/hud/hud-hook"
NEW = "~/.claude/hq/hq-hook"


def update(raw, enable):
    before, after = (OLD, NEW) if enable else (NEW, OLD)
    settings = json.loads(raw)
    targets = [h for g in settings["hooks"]["PermissionRequest"]
               for h in g["hooks"] if h.get("type") == "command" and h.get("command") in (OLD, NEW)]
    if len(targets) != 1:
        raise RuntimeError("Expected one known HUD or HQ permission hook, no settings changed.")
    if targets[0]["command"] == after:
        return raw
    a, b = json.dumps(before).encode(), json.dumps(after).encode()
    if raw.count(a) != 1:
        raise RuntimeError("Hook was not unique, no settings changed.")
    targets[0]["command"] = after
    result = raw.replace(a, b, 1)
    if json.loads(result) != settings:
        raise RuntimeError("Settings comparison failed.")
    return result


def write_safe(path, data, mode, previous=None):
    temp = None
    try:
        with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as out:
            temp = Path(out.name)
            out.write(data)
            os.fchmod(out.fileno(), mode)
            out.flush()
            os.fsync(out.fileno())
        if previous is not None and path.read_bytes() != previous:
            raise RuntimeError("File changed concurrently, try again.")
        os.replace(temp, path)
    finally:
        if temp:
            temp.unlink(missing_ok=True)


METER = "~/.claude/hq/hq-status"
PRIOR = "~/.claude/statusline.sh"
FRESH = {"hooks":[{"type":"command","command":NEW,"timeout":3600}]}


def permissions(raw, enable, base):
    prefs=json.loads(raw)
    groups=prefs.get("hooks",{}).get("PermissionRequest",[])
    marker=base/"added-permission"
    if marker.is_symlink():raise RuntimeError("Unexpected setup marker.")
    if enable and not groups:
        prefs.setdefault("hooks",{})["PermissionRequest"]=[FRESH]
        write_safe(marker,b"1",0o600)
        return encoded(prefs)
    if not enable and marker.is_file():
        if groups.count(FRESH)!=1:raise RuntimeError("The HQ permission group changed. Review it in Claude settings.")
        groups.remove(FRESH)
        if not groups:del prefs["hooks"]["PermissionRequest"]
        return encoded(prefs)
    if enable and marker.exists() and FRESH not in groups and any(h.get("command")==OLD for g in groups for h in g["hooks"]):
        marker.unlink()
    return update(raw, enable)


def encoded(obj):
    return (json.dumps(obj,ensure_ascii=False,indent=2)+"\n").encode()


def statusline(raw, enable):
    settings=json.loads(raw)
    item=settings.get("statusLine")
    if item is None and enable:
        settings["statusLine"]={"type":"command","command":METER+" --standalone"}
        return encoded(settings)
    if not isinstance(item,dict) or item.get("type")!="command":
        raise RuntimeError("No compatible status line found.")
    cmd=item.get("command")
    if cmd==METER+" --standalone":
        if enable:return raw
        if len(item)!=2:raise RuntimeError("Your status line changed. Review it in Claude settings.")
        del settings["statusLine"]
        return encoded(settings)
    if cmd not in (PRIOR,METER+" | "+PRIOR):
        raise RuntimeError("Your custom status line is unchanged. HQ supports the default line or ~/.claude/statusline.sh.")
    dest=METER+" | "+PRIOR if enable else PRIOR
    if dest==cmd:return raw
    changed=raw.replace(json.dumps(cmd).encode(),json.dumps(dest).encode(),1)
    item["command"]=dest
    if json.loads(changed)!=settings:raise RuntimeError("Could not safely update the status line.")
    return changed


def private_folder(path):
    path.mkdir(mode=0o700,exist_ok=True)
    st=path.lstat()
    if not stat.S_ISDIR(st.st_mode) or st.st_uid!=os.getuid() or st.st_mode & 0o077:
        raise RuntimeError("Expected a user-only HQ directory.")


def install_file(src,dest,signature=None):
    if dest.is_symlink() or (dest.exists() and (dest.stat().st_uid!=os.getuid() or
            (signature and signature not in dest.read_bytes()))):
        raise RuntimeError("Unexpected helper in HQ folder.")
    write_safe(dest,src.read_bytes(),0o700)


def setup(action,root=ROOT,resources=None):
    if not root.exists():root.mkdir(mode=0o700)
    if root.is_symlink() or root.stat().st_uid!=os.getuid():raise RuntimeError("Expected owned Claude folder.")
    settings,base=root/"settings.json",root/"hq"
    if settings.is_symlink() or (settings.exists() and settings.stat().st_uid!=os.getuid()):
        raise RuntimeError("Expected owned settings file.")
    private_folder(base)
    if resources is None:
        resources=Path(__file__).resolve().parent
        if (resources/"Source/hq-hook").exists():resources=resources/"Source"
    raw=settings.read_bytes() if settings.exists() else None
    original=raw if raw is not None else b"{}"
    if action in ("enable","restore"):
        result=permissions(original,action=="enable",base)
        if action=="enable":
            if not all(os.access(root/"hud"/k,os.X_OK) for k in ("hud-hook","hud")):
                fallback=base/"fallback"
                private_folder(fallback)
                for name in ("hud","hud-hook"):
                    install_file(resources/"Fallback"/name,fallback/name)
            install_file(resources/"hq-hook",base/"hq-hook",b"Route one PermissionRequest to HQ")
    elif action in ("meter-on","meter-off"):
        result=statusline(original,action=="meter-on")
        if action=="meter-on":
            install_file(resources/"hq-status",base/"hq-status",b"Forward only numeric plan windows")
    else:raise RuntimeError("Unrecognized HQ setting.")
    if result!=raw:
        if raw is None and settings.exists():raise RuntimeError("Settings changed during setup. Try again.")
        write_safe(settings,result,stat.S_IMODE(settings.stat().st_mode) if raw is not None else 0o600,raw)
    if settings.read_bytes()!=result:raise RuntimeError("Settings could not be verified.")
    if action=="restore":(base/"added-permission").unlink(missing_ok=True)
    print({"enable":"Approvals connected with HUD fallback.","restore":"HQ approval routing removed.",
           "meter-on":"Status line connected. Usage appears after a compatible Claude Code response.",
           "meter-off":"Previous status line restored."}[action]+" Start a fresh session if Claude still uses the previous settings.")


if __name__ == "__main__":
    try:setup(sys.argv[1])
    except RuntimeError as exc:
        print(str(exc))
        sys.exit(1)
    except Exception:
        print("Check your Claude settings and the bundled helpers. Existing integrations were left in place.")
        sys.exit(1)
