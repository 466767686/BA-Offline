#!/usr/bin/env python3
"""Local web control panel for the BA JP 1.75 offline stack (Schale Console v2.0)."""
import json
import os
import re
import socket
import subprocess
import threading
import time
import urllib.error
import urllib.request
from datetime import datetime, timedelta
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

BASE = Path(__file__).resolve().parent.parent
DASH = Path(__file__).resolve().parent
PORT = int(os.environ.get("BA_DASHBOARD_PORT", "8787"))
DEMO_MODE = os.environ.get("BA_DASHBOARD_DEMO", "0") == "1"
START_SCRIPT = BASE / "start_services.sh"
STOP_SCRIPT = BASE / "stop_services.sh"
INJECT_LOG = Path("/data/adb/ba-offline/logs/inject_watch.log")
LOGS = {
    "shittim": BASE / "logs" / "shittim.out",
    "mitm": BASE / "logs" / "mitm3.out",
    "localserve": BASE / "logs" / "localserve.out",
    "inject": INJECT_LOG,
    "action": None,
}
ENV = os.environ.copy()
ENV.setdefault("PATH", "/usr/local/bin:/usr/bin:/bin")
ADMIN_BASE = "http://127.0.0.1:5000"
CHEAT_FLAGS_FILE = "/data/user/0/com.YostarJP.BlueArchive/files/ba_cheat_flags"
CURRENCY_IDS = {
    "Gold": 1, "Gem": 4, "ActionPoint": 5, "ArenaTicket": 7, "RaidTicket": 8, "MasterCoin": 18,
    "AcademyTicket": 6, "WorldRaidTicketA": 19, "WorldRaidTicketB": 20, "WorldRaidTicketC": 21,
}
CURRENCY_PRESET = {
    1: 999999999,    # Gold
    4: 999999999,    # Gem (writes GemBonus, zeroes GemPaid)
    5: 9999,         # AP
    7: 9999,         # Arena tickets
    8: 9999,         # Raid tickets
    18: 9999999,     # Master Coin
}
GAME_LOCK = threading.Lock()
GAME_BUSY = {"running": False, "action": None}

STATE_LOCK = threading.Lock()
CACHE_LOCK = threading.Lock()
CACHE = {"at": 0.0, "data": None}
ACTION = {
    "running": False,
    "name": None,
    "started": None,
    "finished": None,
    "ok": None,
    "rc": None,
    "output": "",
}

# Optional in-memory demo state (only active when BA_DASHBOARD_DEMO=1 for UI testing)
DEMO_STATE = {
    "server_up": True,
    "flags": {"cd": True, "kill": False, "god": True},
    "settings": {
        "bypassteam": True,
        "bypasssummon": True,
        "trackpvp": False,
        "usefinal": True,
        "changetime": {"enabled": False, "offset": 0},
    },
    "currencies": {
        "Gem": 999989269,
        "GemBonus": 999989269,
        "Gold": 1000102392,
        "ActionPoint": 9999,
        "ArenaTicket": 9999,
        "RaidTicket": 9999,
        "MasterCoin": 9999999,
    },
    "characterCount": 284,
    "itemCount": 1426,
    "mailCount": 12,
    "level": 90,
}


def load_index_html():
    return (DASH / "index.html").read_text(encoding="utf-8")


INDEX = load_index_html()


def run(args, timeout=12):
    try:
        p = subprocess.run(list(args), cwd=str(BASE), env=ENV, capture_output=True,
                           text=True, errors="replace", timeout=timeout)
        return p.returncode, (p.stdout or "") + (p.stderr or "")
    except Exception as exc:
        return 1, f"{type(exc).__name__}: {exc}"


def proc_running(pattern):
    try:
        p = subprocess.run(["pgrep", "-f", pattern], capture_output=True, text=True, timeout=4)
        return p.returncode == 0
    except Exception:
        return False


def port_open(port):
    try:
        with socket.create_connection(("127.0.0.1", port), timeout=0.35):
            return True
    except OSError:
        return False


def root_status():
    return True


def root_probe():
    cmd = ('p=$(cat /data/local/tmp/inject_ca_watch.pid 2>/dev/null); '
           'if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then echo WATCH_RUNNING; else echo WATCH_STOPPED; fi; '
           'pidof com.YostarJP.BlueArchive >/dev/null 2>&1 && echo GAME_RUNNING || echo GAME_STOPPED')
    rc, out = run(["sh", "-c", cmd], timeout=6)
    return {
        "watcher": rc == 0 and "WATCH_RUNNING" in out,
        "game": rc == 0 and "GAME_RUNNING" in out,
        "root_bridge": True,
        "error": "" if rc == 0 else out.strip()[-400:],
    }


def admin_api(method, path, payload=None, timeout=30):
    data = None
    if payload is not None:
        data = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        ADMIN_BASE + path,
        data=data,
        method=method,
        headers={"Content-Type": "application/json"} if data else {},
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            text = r.read().decode("utf-8", "replace")
            if not text:
                return True, {}
            try:
                return True, json.loads(text)
            except json.JSONDecodeError:
                return True, {"raw": text}
    except urllib.error.HTTPError as e:
        text = e.read().decode("utf-8", "replace")
        try:
            err = json.loads(text).get("error") or f"HTTP {e.code}"
        except Exception:
            err = text.strip() or f"HTTP {e.code}"
        return False, err
    except Exception as exc:
        return False, f"{type(exc).__name__}: {exc}"


def parse_flags(text):
    return {
        "cd": bool(re.search(r"(?m)^0cd=1\s*$", text or "")),
        "kill": bool(re.search(r"(?m)^kill=1\s*$", text or "")),
        "god": bool(re.search(r"(?m)^god=1\s*$", text or "")),
    }


def read_gm_flags():
    try:
        text = Path(CHEAT_FLAGS_FILE).read_text(encoding="utf-8", errors="replace")
        return parse_flags(text), ""
    except Exception as exc:
        return {"cd": False, "kill": False, "god": False}, f"read failed: {exc}"


def write_gm_flags(cd, kill, god):
    content = f"0cd={1 if cd else 0}\nkill={1 if kill else 0}\ngod={1 if god else 0}\nhooks=1\n"
    try:
        p = Path(CHEAT_FLAGS_FILE)
        p.write_text(content, encoding="utf-8")
        uid = 10287
        for d in ("/data/user/0/com.YostarJP.BlueArchive", "/data/data/com.YostarJP.BlueArchive"):
            try:
                uid = os.stat(d).st_uid
                break
            except OSError:
                pass
        os.chown(str(p), uid, uid)
        os.chmod(str(p), 0o600)
    except Exception as exc:
        return False, str(exc)
    flags, err = read_gm_flags()
    if flags != {"cd": bool(cd), "kill": bool(kill), "god": bool(god)}:
        return False, "flag verification failed"
    return True, "GM flags updated"


def pick_account(accounts, preferred=None):
    accounts = accounts or []
    if preferred:
        for a in accounts:
            if int(a.get("serverId", 0)) == int(preferred):
                return int(preferred)
    if accounts:
        return int(accounts[0].get("serverId", 0))
    return None


def get_game_overview(preferred_uid=None):
    if DEMO_MODE:
        if not DEMO_STATE["server_up"]:
            return {"ok": False, "error": "服务器未运行或管理接口不可用"}
        return {
            "ok": True,
            "accounts": [{"serverId": 90000000001, "nickname": "Sensei", "level": DEMO_STATE["level"]}],
            "uid": 90000000001,
            "detail": {
                "serverId": 90000000001,
                "nickname": "Sensei",
                "level": DEMO_STATE["level"],
                "characterCount": DEMO_STATE["characterCount"],
                "itemCount": DEMO_STATE["itemCount"],
                "mailCount": DEMO_STATE["mailCount"],
                "currencies": dict(DEMO_STATE["currencies"]),
            },
            "settings": json.loads(json.dumps(DEMO_STATE["settings"])),
            "flags": dict(DEMO_STATE["flags"]),
            "flag_error": "",
            "server_status": {"online": True, "version": "JP 1.75"},
            "demo": True,
        }

    ok, status = admin_api("GET", "/api/admin/status")
    if not ok:
        return {"ok": False, "error": "服务器未运行或管理接口不可用"}
    ok, accounts = admin_api("GET", "/api/admin/accounts")
    if not ok:
        return {"ok": False, "error": "无法读取账号列表：" + str(accounts)}
    uid = pick_account(accounts, preferred_uid)
    detail = None
    settings = None
    if uid:
        ok, detail = admin_api("GET", f"/api/admin/account/{uid}/detail")
        if not ok:
            detail = {"error": detail}
        ok, st = admin_api("POST", "/dev/api/get_settings", {"UserID": uid})
        settings = st.get("data") if ok and isinstance(st, dict) else {}
    flags, flag_err = read_gm_flags()
    return {
        "ok": True,
        "accounts": accounts,
        "uid": uid,
        "detail": detail,
        "settings": settings or {},
        "flags": flags,
        "flag_error": flag_err,
        "server_status": status,
    }


def run_gm_command(uid, command, timeout=120):
    ok, data = admin_api("POST", "/api/admin/command", {"uid": uid, "command": command}, timeout=timeout)
    if not ok:
        return False, f"{command}: {data}"
    if isinstance(data, dict):
        return True, data.get("output") or f"{command} 已执行"
    return True, str(data)


def set_currency_value(uid, currency_type, amount, timeout=30):
    ok, data = admin_api("POST", "/api/admin/currency/set",
                         {"AccountServerId": uid, "CurrencyType": int(currency_type), "Amount": int(amount)},
                         timeout=timeout)
    if not ok:
        return False, str(data)
    return True, (data.get("message") if isinstance(data, dict) else str(data)) or "currency updated"


def do_demo_game_action(name, uid, args=None):
    args = args or {}
    time.sleep(0.18)
    if name == "gm_flags":
        fl = args.get("flags") or {}
        DEMO_STATE["flags"] = {"cd": bool(fl.get("cd")), "kill": bool(fl.get("kill")), "god": bool(fl.get("god"))}
        return True, f"ba_cheat_flags 已同步：0cd={int(DEMO_STATE['flags']['cd'])}, kill={int(DEMO_STATE['flags']['kill'])}, god={int(DEMO_STATE['flags']['god'])}"
    if name == "set_setting":
        k, v = args.get("key"), args.get("value")
        DEMO_STATE["settings"][k] = (v == "enable")
        return True, f"setting {k} {v} 已生效"
    if name == "set_level":
        level = int(args.get("level", 1))
        if level < 1 or level > 90:
            return False, "老师等级需在 1–90 之间"
        DEMO_STATE["level"] = level
        return True, f"老师等级已设置为 {level}（DEMO）"
    if name == "max_currency":
        DEMO_STATE["currencies"].update({"Gem": 999999999, "GemBonus": 999999999, "Gold": 999999999, "ActionPoint": 9999, "ArenaTicket": 9999, "RaidTicket": 9999, "MasterCoin": 9999999})
        return True, "全部常用货币已拉满"
    if name == "set_currency":
        cid, amt = int(args.get("currencyType", 4)), int(args.get("amount", 0))
        rev = {v: k for k, v in CURRENCY_IDS.items()}
        cname = rev.get(cid, "Gem")
        DEMO_STATE["currencies"][cname] = amt
        if cname == "Gem":
            DEMO_STATE["currencies"]["GemBonus"] = amt
        return True, f"{cname} 已设置为 {amt:,}"
    if name == "time_shift":
        days = int(args.get("days", 0))
        DEMO_STATE["settings"]["changetime"] = {"enabled": days != 0, "offset": days}
        return True, f"游戏时间已偏移 {days:+d} 天"
    if name == "gacha_time":
        days = int(args.get("days", 0))
        DEMO_STATE["settings"]["changetime"] = {"enabled": days != 0, "offset": days}
        return True, f"[DEMO] 已切换到卡池时间（偏移 {days:+d} 天）"
    if name == "time_reset":
        DEMO_STATE["settings"]["changetime"] = {"enabled": False, "offset": 0}
        return True, "已恢复真实服务器时间"
    if name == "custom_command":
        cmd = str(args.get("command") or "").strip()
        if not cmd:
            return False, "命令不能为空"
        return True, f"[DEMO] Executed: {cmd}\nOK."
    return True, f"[DEMO] 操作 {name} 已执行完成"


def do_game_action(name, uid, args=None):
    if not uid:
        return False, "没有可用账号"
    args = args or {}
    if DEMO_MODE:
        return do_demo_game_action(name, uid, args)

    if name == "collect_all":
        return run_gm_command(uid, "inventory add all max")
    if name == "max_all":
        return run_gm_command(uid, "max all")
    if name == "give_items":
        return run_gm_command(uid, "inventory add items")
    if name == "give_equip":
        return run_gm_command(uid, "giveallequip")
    if name == "unlock_characters":
        return run_gm_command(uid, "giveall")
    if name == "unlock_story":
        return run_gm_command(uid, "unlockall story")
    if name == "unlock_campaign":
        return run_gm_command(uid, "unlockall campaign")
    if name == "unlock_cafe":
        return run_gm_command(uid, "unlockall cafe")
    if name == "unlock_extras":
        outs = []
        all_ok = True
        for cmd in ("unlockall weekdungeon", "unlockall schooldungeon", "unlockall battlepass", "unlockall mission"):
            ok, o = run_gm_command(uid, cmd)
            all_ok = all_ok and ok
            outs.append(o)
        return all_ok, "\n".join(outs)
    if name == "unlock_all_content":
        outs = []
        all_ok = True
        for cmd in ("unlockall story", "unlockall campaign", "unlockall weekdungeon",
                    "unlockall schooldungeon", "unlockall mission", "unlockall cafe", "unlockbattlepass"):
            ok, o = run_gm_command(uid, cmd)
            all_ok = all_ok and ok
            outs.append(o)
        return all_ok, "\n".join(outs)
    if name == "unlock_everything":
        ok1, out1 = do_game_action("unlock_all_content", uid, args)
        ok2, out2 = do_game_action("collect_all", uid, args)
        return ok1 and ok2, out1 + "\n" + out2
    if name == "clear_inventory":
        if args.get("confirm") is not True:
            return False, "需要确认清空背包"
        return run_gm_command(uid, "clearinventory")
    if name == "set_level":
        try:
            level = int(args.get("level"))
        except Exception:
            return False, "老师等级无效"
        if level < 1 or level > 90:
            return False, "老师等级需在 1–90 之间"
        ok, data = admin_api("POST", "/api/admin/account/update",
                             {"ServerId": int(uid), "Level": level, "Exp": 0}, timeout=30)
        if not ok:
            return False, str(data)
        return True, f"老师等级已写入 {level}；重新进入游戏后生效"
    if name == "max_currency":
        outs = []
        ok_all = True
        for cid, amount in CURRENCY_PRESET.items():
            ok, o = set_currency_value(uid, cid, amount)
            ok_all = ok_all and ok
            outs.append(o)
        return ok_all, "\n".join(outs)
    if name == "set_currency":
        try:
            cid = int(args.get("currencyType"))
            amount = int(args.get("amount"))
        except Exception:
            return False, "货币类型或数量无效"
        if cid not in CURRENCY_IDS.values():
            return False, "不支持的货币类型"
        if amount < 0 or amount > 999999999999:
            return False, "数量超出范围"
        return set_currency_value(uid, cid, amount)
    if name == "gm_flags":
        flags = args.get("flags") or {}
        ok, msg = write_gm_flags(bool(flags.get("cd")), bool(flags.get("kill")), bool(flags.get("god")))
        return ok, msg
    if name == "set_setting":
        key = args.get("key")
        value = args.get("value")
        if key not in ("trackpvp", "usefinal", "bypassteam", "bypasssummon"):
            return False, "不支持的设置项"
        if value not in ("enable", "disable"):
            return False, "设置值无效"
        return run_gm_command(uid, f"setting {key} {value}", timeout=30)
    if name == "time_shift":
        try:
            days = int(args.get("days"))
        except Exception:
            return False, "天数无效"
        if days < -3650 or days > 3650:
            return False, "天数超出范围"
        return run_gm_command(uid, f"setting changetime {days}", timeout=30)
    if name == "gacha_time":
        try:
            sale_from = datetime.strptime(str(args.get("saleFrom") or ""), "%Y-%m-%d %H:%M:%S")
            sale_to = datetime.strptime(str(args.get("saleTo") or ""), "%Y-%m-%d %H:%M:%S")
        except Exception:
            return False, "卡池上下架时间无效"
        if sale_to < sale_from:
            return False, "卡池上下架时间顺序无效"
        now = datetime.now()
        if sale_from <= now <= sale_to:
            target = now
        elif sale_from > now:
            target = sale_from + timedelta(days=1)
        else:
            target = sale_to - timedelta(days=1)
        if target < sale_from:
            target = sale_from
        if target > sale_to:
            target = sale_to
        days = (target.date() - now.date()).days
        if days < -3650 or days > 3650:
            return False, f"目标时间超出时间机器范围（{days:+d} 天）"
        ok, out = run_gm_command(uid, f"setting changetime {days}", timeout=30)
        return ok, (f"{out} · 目标时间 {target:%Y-%m-%d %H:%M}（偏移 {days:+d} 天）" if ok else out)
    if name == "time_reset":
        return run_gm_command(uid, "setting changetime disable", timeout=30)
    if name == "custom_command":
        cmd = str(args.get("command") or "").strip()
        if not cmd:
            return False, "命令不能为空"
        if len(cmd) > 200 or "\n" in cmd or "\r" in cmd:
            return False, "命令格式无效"
        return run_gm_command(uid, cmd, timeout=60)
    return False, "未知游戏操作"


def build_status(refresh=False):
    global CACHE
    if DEMO_MODE:
        up = DEMO_STATE["server_up"]
        with STATE_LOCK:
            action = dict(ACTION)
        return {
            "ok": True,
            "time": int(time.time()),
            "services": {
                "shittim": up,
                "mitm": up,
                "localserve": up,
                "watcher": up,
                "root_bridge": True,
                "game": False,
            },
            "ports": {"5000": up, "5100": up, "18080": up, "5099": up},
            "root_error": "",
            "action": action,
            "server_running": up,
            "dashboard": True,
            "dashboard_version": "2.0",
            "demo": True,
        }

    if not refresh:
        with CACHE_LOCK:
            if time.time() - CACHE["at"] < 1.2 and CACHE["data"]:
                return CACHE["data"]
    services = {
        "localserve": proc_running("http.server 5099"),
        "mitm": proc_running("mitmdump --mode transparent"),
        "shittim": proc_running("Shittim-Server.dll"),
    }
    probe = root_probe()
    services["watcher"] = probe["watcher"]
    services["root_bridge"] = probe["root_bridge"]
    services["game"] = probe["game"]
    ports = {str(p): port_open(p) for p in (5000, 5100, 18080, 5099)}
    with STATE_LOCK:
        action = dict(ACTION)
    action["output"] = action.get("output", "")[-8000:]
    data = {
        "ok": True,
        "time": int(time.time()),
        "services": services,
        "ports": ports,
        "root_error": probe["error"],
        "action": action,
        "server_running": services["shittim"] and ports["5000"],
        "dashboard": True,
        "dashboard_version": "2.0",
    }
    with CACHE_LOCK:
        CACHE["at"] = time.time()
        CACHE["data"] = data
    return data


def action_snapshot():
    with STATE_LOCK:
        a = dict(ACTION)
    a["output"] = a.get("output", "")[-8000:]
    return a


def run_script_to_log(script, log_name, timeout):
    log_path = BASE / "logs" / log_name
    log_path.parent.mkdir(parents=True, exist_ok=True)
    try:
        with open(log_path, "wb") as f:
            p = subprocess.run(["bash", str(script)], cwd=str(BASE), env=ENV,
                               stdin=subprocess.DEVNULL, stdout=f, stderr=subprocess.STDOUT,
                               timeout=timeout)
            return p.returncode
    except subprocess.TimeoutExpired:
        with open(log_path, "ab") as f:
            f.write(b"\n[action] timeout\n")
        return 124
    except Exception as exc:
        with open(log_path, "ab") as f:
            f.write(f"\n[action] {type(exc).__name__}: {exc}\n".encode("utf-8", "replace"))
        return 1


def _run_action(name):
    started = time.time()
    if DEMO_MODE:
        time.sleep(0.6)
        DEMO_STATE["server_up"] = (name != "stop")
        rc = 0
        output = f"$ {name}_services.sh\n[DEMO] {name} completed cleanly at {time.strftime('%H:%M:%S')}"
    elif name == "restart":
        rc1 = run_script_to_log(STOP_SCRIPT, "dashboard_action_stop.log", 120)
        rc2 = run_script_to_log(START_SCRIPT, "dashboard_action_start.log", 240)
        rc = 0 if rc1 == 0 and rc2 == 0 else 1
        output = (f"$ {STOP_SCRIPT.name}\n" + tail_text(BASE / "logs" / "dashboard_action_stop.log", 400)
                  + f"\n$ {START_SCRIPT.name}\n" + tail_text(BASE / "logs" / "dashboard_action_start.log", 400))
    else:
        script = START_SCRIPT if name == "start" else STOP_SCRIPT
        log_name = "dashboard_action_start.log" if name == "start" else "dashboard_action_stop.log"
        rc = run_script_to_log(script, log_name, 240 if name == "start" else 120)
        output = f"$ {script.name}\n" + tail_text(BASE / "logs" / log_name, 400)
    output = output[-16000:]
    with STATE_LOCK:
        ACTION.update({
            "running": False,
            "name": name,
            "started": started,
            "finished": time.time(),
            "ok": rc == 0,
            "rc": rc,
            "output": output,
        })


def start_action(name):
    if name not in ("start", "stop", "restart"):
        return False, "unknown action"
    with STATE_LOCK:
        if ACTION["running"]:
            return False, "another action is running"
        ACTION.update({
            "running": True,
            "name": name,
            "started": time.time(),
            "finished": None,
            "ok": None,
            "rc": None,
            "output": "",
        })
    threading.Thread(target=_run_action, args=(name,), daemon=True).start()
    return True, ""


def tail_text(path, lines):
    try:
        with open(path, "rb") as f:
            f.seek(0, os.SEEK_END)
            size = f.tell()
            f.seek(max(0, size - 128 * 1024))
            txt = f.read().decode("utf-8", "replace")
        return "\n".join(txt.splitlines()[-lines:])
    except FileNotFoundError:
        return "（暂无日志）"
    except Exception as exc:
        return f"读取日志失败：{type(exc).__name__}: {exc}"


class Handler(BaseHTTPRequestHandler):
    server_version = "SchaleLocalControl/2.0"

    def log_message(self, fmt, *args):
        pass

    def send_bytes(self, code, body, ctype="application/json; charset=utf-8", extra=None):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        if extra:
            for k, v in extra.items():
                self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def j(self, code, data):
        self.send_bytes(code, json.dumps(data, ensure_ascii=False).encode("utf-8"))

    def do_GET(self):
        u = urlparse(self.path)
        path = u.path
        qs = parse_qs(u.query)
        if path == "/":
            self.send_bytes(200, INDEX.encode("utf-8"), "text/html; charset=utf-8", {"Cache-Control": "no-store"})
            return
        if path == "/favicon.ico":
            fav = DASH / "assets" / "icon_96.webp"
            if fav.is_file():
                self.send_bytes(200, fav.read_bytes(), "image/webp", {"Cache-Control": "public, max-age=86400"})
                return
        if path.startswith("/assets/"):
            fname = os.path.basename(path)
            if fname and fname in ("icon.webp", "icon_96.webp", "bg_day.webp", "bg_night.webp"):
                fp = DASH / "assets" / fname
                if fp.is_file():
                    self.send_bytes(200, fp.read_bytes(), "image/webp", {"Cache-Control": "public, max-age=86400"})
                    return
            self.j(404, {"ok": False, "error": "asset not found"})
            return
        if path == "/api/health":
            self.j(200, {"ok": True, "dashboard": True, "port": PORT, "version": "3.0"})
            return
        if path == "/api/status":
            self.j(200, build_status(refresh=qs.get("fresh", ["0"])[0] == "1"))
            return
        if path == "/api/game/overview":
            uid = qs.get("uid", [None])[0]
            try:
                preferred = int(uid) if uid else None
            except ValueError:
                preferred = None
            self.j(200, get_game_overview(preferred))
            return
        if path == "/api/gacha/studio":
            ok, data = admin_api("GET", "/api/admin/gacha/studio")
            self.j(200 if ok else 502, data if isinstance(data, dict) else {"ok": ok, "data": data})
            return
        if path == "/api/logs":
            name = qs.get("name", ["shittim"])[0]
            try:
                lines = max(20, min(800, int(qs.get("lines", ["240"])[0])))
            except ValueError:
                lines = 240
            if DEMO_MODE and name != "action":
                demo_logs = {
                    "shittim": "[19:54:01 INF] Shittim-Server JP 1.75 listening on http://127.0.0.1:5000\n[19:54:02 INF] Gateway RSA-OAEP AES handshake ready\n[19:54:10 INF] Account #90000000001 connected (284 students loaded)\n[19:54:18 INF] EliminateRaid_Lobby state verified OK",
                    "mitm": "[19:54:00] mitmdump transparent proxy listening on :18080\n[19:54:11] -> POST /api/gateway (200 OK, 14ms)",
                    "localserve": "Serving HTTP on 127.0.0.1 port 5099 (local asset mirror) ...\n127.0.0.1 - \"GET /TableBundles/ExcelDB.db HTTP/1.1\" 200 -",
                    "inject": "[19:53:58] CA watcher active · target com.YostarJP.BlueArchive",
                }
                text = demo_logs.get(name, "（暂无日志）")
                self.send_bytes(200, text.encode("utf-8"), "text/plain; charset=utf-8")
                return
            if name == "action":
                text = action_snapshot().get("output") or "（还没有动作输出）"
            elif name in LOGS and LOGS[name] is not None:
                text = tail_text(LOGS[name], lines)
            else:
                self.j(404, {"ok": False, "error": "unknown log"})
                return
            self.send_bytes(200, text.encode("utf-8"), "text/plain; charset=utf-8")
            return
        self.j(404, {"ok": False, "error": "not found"})

    def do_POST(self):
        u = urlparse(self.path)
        try:
            n = int(self.headers.get("Content-Length", "0") or 0)
            raw = self.rfile.read(min(n, 2_000_000)).decode("utf-8", "replace")
            body = json.loads(raw or "{}")
        except Exception:
            self.j(400, {"ok": False, "error": "bad request"})
            return
        if u.path == "/api/gacha/studio":
            payload = body.get("config")
            if not isinstance(payload, dict):
                self.j(400, {"ok": False, "error": "config 不能为空"})
                return
            ok, data = admin_api("POST", "/api/admin/gacha/studio", {"config": payload})
            self.j(200 if ok else 400, data if isinstance(data, dict) else {"ok": ok, "data": data})
            return
        if u.path == "/api/action":
            name = body.get("action")
            ok, why = start_action(name)
            if not ok:
                self.j(409 if "running" in why else 400, {"ok": False, "error": why})
                return
            self.j(202, {"ok": True, "action": name, "message": "started"})
            return
        if u.path == "/api/game/action":
            name = body.get("action")
            try:
                uid = int(body.get("uid")) if body.get("uid") else None
            except Exception:
                uid = None
            if not uid:
                ov = get_game_overview()
                uid = ov.get("uid") if ov.get("ok") else None
            if not uid:
                self.j(400, {"ok": False, "error": "没有可用账号，或服务器未运行"})
                return
            with GAME_LOCK:
                if GAME_BUSY["running"]:
                    self.j(409, {"ok": False, "error": "另一个游戏操作正在执行"})
                    return
                GAME_BUSY.update({"running": True, "action": name})
            try:
                ok, out = do_game_action(name, uid, body)
                self.j(200 if ok else 400, {"ok": ok, "action": name, "output": out})
            except Exception as exc:
                self.j(500, {"ok": False, "error": f"{type(exc).__name__}: {exc}"})
            finally:
                with GAME_LOCK:
                    GAME_BUSY.update({"running": False, "action": None})
            return
        self.j(404, {"ok": False, "error": "not found"})


class Server(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def main():
    print(f"Schale local control panel v2.0: http://127.0.0.1:{PORT}/ (demo={DEMO_MODE})", flush=True)
    Server(("127.0.0.1", PORT), Handler).serve_forever()


if __name__ == "__main__":
    main()
