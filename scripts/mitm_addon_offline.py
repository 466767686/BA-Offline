"""mitmproxy addon used by the offline Blue Archive JP 1.75 setup.

It redirects the official game/gateway endpoints to the local Shittim server
and answers a handful of CDN metadata requests with locally captured files,
so the unmodified client can start up without touching Yostar servers.

Start (transparent proxy on port 18080):

    BA_OFFLINE_DIR=/path/to/ba-offline \
    mitmdump --mode transparent@0.0.0.0:18080 \
             --set confdir=$HOME/.mitmproxy --set http2=false \
             -s scripts/mitm_addon_offline.py
"""
import json
import os
import time

from mitmproxy import http

BASE = os.environ.get("BA_OFFLINE_DIR") or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOG = open(os.path.join(BASE, "logs", "mitm_offline.log"), "a", buffering=1)
CACHE = {}
STRICT_OFFLINE = os.environ.get("BA_STRICT_OFFLINE", "0") == "1"
SDK_MOCK = os.environ.get("BA_SDK_MOCK", "0") == "1"


def log(msg):
    LOG.write(time.strftime("%H:%M:%S ") + msg + "\n")


def readfile(name):
    if name not in CACHE:
        path = os.path.join(BASE, name)
        CACHE[name] = open(path, "rb").read() if os.path.exists(path) else b""
    return CACHE[name]


def reply(flow, code, body, ctype="application/octet-stream"):
    flow.response = http.Response.make(code, body, {"Content-Type": ctype})


def request(flow):
    try:
        host = flow.request.headers.get("Host", "") or ""
        if not host:
            return
        # AnimeGamesProxy-style redirect: 127.0.0.1:5000/5100 -> local game/gateway
        if host.startswith("127.0.0.1"):
            port = "5000" if "5000" in host else ("5100" if "5100" in host else "5000")
            log(f"LOOPBACK {host}{flow.request.path} -> local {port}")
            flow.request.scheme = "http"
            flow.request.host = "127.0.0.1"
            flow.request.port = int(port)
            return
        if "prod-gateway" in host:
            flow.request.scheme = "http"
            flow.request.host = "127.0.0.1"
            flow.request.port = 5100
            log(f"GW {flow.request.path} -> local 5100")
            return
        if "prod-game" in host:
            flow.request.scheme = "http"
            flow.request.host = "127.0.0.1"
            flow.request.port = 5000
            log(f"GAME {flow.request.path} -> local 5000")
            return
        path = flow.request.path
        if "yostar-serverinfo" in host:
            flow.response = http.Response.make(200, readfile("capture/serverinfo.json"), {
                "Content-Type": "application/json",
                "Date": "Tue, 15 Dec 2026 02:25:07 GMT",
                "Server": "AmazonS3",
                "Last-Modified": "Tue, 15 Dec 2026 02:25:07 GMT",
                "ETag": '"39c039d1faf704b8ccf2d609e771503b"',
                "Accept-Ranges": "bytes",
            })
            log(f"SERVERINFO-LOCAL {path}")
            return
        if "prod-noticeindex" in host:
            flow.response = http.Response.make(200, readfile("capture/notice_index.json"), {
                "Content-Type": "application/json",
                "Date": "Sat, 19 Dec 2026 11:00:01 GMT",
                "Server": "AmazonS3",
                "Last-Modified": "Sat, 19 Dec 2026 11:00:01 GMT",
                "ETag": '"b98ef5071bf2d7f4c2e85f72926b4785"',
                "Accept-Ranges": "bytes",
            })
            log(f"NOTICE-LOCAL {path}")
            return
        if "prod-clientpatch" in host:
            if path.endswith("/TableBundles/TableCatalog.hash"):
                reply(flow, 200, b"2120107539\r\n"); log("HASH TableCatalog"); return
            if path.endswith("/MediaResources/Catalog/MediaCatalog.hash"):
                reply(flow, 200, b"1301509738\r\n"); log("HASH MediaCatalog"); return
            if path.endswith("/Android_PatchPack/BundlePackingInfo.hash"):
                reply(flow, 200, b"3460281123"); log("HASH BundlePackingInfo"); return
            if path.endswith("/Android_PatchPack/catalog_Android.hash"):
                reply(flow, 200, b"4fe48118c3650197f01d40f7268f382f"); log("HASH catalog_Android"); return
            if path.endswith("/test.txt"):
                reply(flow, 200, b"test", "text/plain"); log("TEST"); return
            reply(flow, 404, b""); log(f"CLIENTPATCH 404 {path}"); return
        if "prod-notice" in host:
            reply(flow, 200, b"<html></html>", "text/html"); log(f"NOTICEHTML {path}"); return
        if "yostarplat" in host or "yo-star" in host:
            capture_sdk_request(flow)
            if SDK_MOCK:
                mock_sdk(flow, host, path)
                return
            if STRICT_OFFLINE:
                log(f"SDK-OFFLINE-BLOCK {host}{path}")
                reply(flow, 503, b'{"Code":503,"Msg":"offline"}', "application/json")
                return
            log(f"SDK-UPSTREAM {host}{path}")
            return
        reply(flow, 200, b"", "application/json"); log(f"OTHER {host}{path}")
    except Exception as exc:
        log("REQERR " + repr(exc))


def response(flow):
    try:
        if SDK_MOCK:
            return
        host = flow.request.headers.get("Host", "") or ""
        if "yostarplat" in host or "yo-star" in host:
            directory = os.path.join(BASE, "capture", "sdk")
            os.makedirs(directory, exist_ok=True)
            safe = flow.request.path.strip("/").replace("/", "_").replace("?", "_q_")[:120]
            try:
                body = json.loads(flow.response.content or b"{}")
                with open(os.path.join(directory, f"{safe}.json"), "wb") as fh:
                    fh.write(json.dumps(body, ensure_ascii=False).encode())
                log(f"SDK-CAPTURED {flow.request.path} -> {safe}.json")
            except Exception as exc:
                log("SDK-CAPTURE-ERR " + repr(exc))
    except Exception as exc:
        log("RESPERR " + repr(exc))


def tls_clienthello(data):
    try:
        log("TLSHELLO " + (data.client_hello.sni or "(no-sni)"))
    except Exception as exc:
        log("TLSHELLOERR " + repr(exc))


def tls_failed_client(data):
    try:
        err = getattr(data.conn, "error", None)
        log("TLSFAIL " + str(err))
    except Exception as exc:
        log("TLSFAILERR " + repr(exc))


def capture_sdk_request(flow):
    try:
        directory = os.path.join(BASE, "capture", "sdk_req")
        os.makedirs(directory, exist_ok=True)
        safe = flow.request.path.strip("/").replace("/", "_").replace("?", "_q_")[:120]
        host = flow.request.headers.get("Host", "")
        record = {
            "host": host,
            "path": flow.request.path,
            "method": flow.request.method,
            "headers": {k: v for k, v in flow.request.headers.items()},
            "body": flow.request.get_text(strict=False),
        }
        with open(os.path.join(directory, f"{safe}.json"), "w", encoding="utf-8") as fh:
            json.dump(record, fh, ensure_ascii=False, indent=2)
    except Exception as exc:
        log("SDK-REQ-CAPTURE-ERR " + repr(exc))


SDK_RESPONSE_FILES = {
    "/common/config": "common_config.json",
    "/common/client-info": "common_client-info.json",
    "/common/client-log": "common_client-log.json",
    "/common/version": "common_version.json",
    "/user/quick-login": "user_quick-login.json",
    "/user/detail": "user_detail.json",
    "/api/push/callback/fcm/token": "api_push_callback_fcm_token.json",
}


def mock_sdk(flow, host, path):
    try:
        clean = path.split("?", 1)[0]
        name = SDK_RESPONSE_FILES.get(clean)
        body = b""
        if name:
            path_on_disk = os.path.join(BASE, "capture", "sdk", "offline", name)
            if os.path.exists(path_on_disk):
                body = open(path_on_disk, "rb").read()
        if not body:
            if "sdk-callback" in host:
                body = b'{"Code":200,"Msg":"OK","Data":{}}'
            else:
                body = b'{"Code":200,"Data":{},"Msg":"OK"}'
        flow.response = http.Response.make(200, body, {
            "Content-Type": "application/json",
            "Cache-Control": "no-store",
        })
        log(f"SDK-MOCK {host}{path}" + (" file=" + str(name) if name else " generic"))
    except Exception as exc:
        log("SDK-MOCK-ERR " + repr(exc))
        flow.response = http.Response.make(500, b'{"Code":500,"Msg":"mock error"}', {"Content-Type": "application/json"})
