#!/usr/bin/env python3
"""Split-horizon DNS for the fully-offline Blue Archive setup.

Game hostnames are answered with 127.0.0.2 (redirected to the local proxy by
iptables). Every other lookup is forwarded to the phone's normal resolvers so
other apps keep working.
"""
import select
import socket
import struct
import sys

LISTEN = ("127.0.0.1", 5353)
GAME_NAMES = {
    "prod-game.bluearchiveyostar.com",
    "prod-gateway.bluearchiveyostar.com",
    "prod-notice.bluearchiveyostar.com",
    "prod-noticeindex.bluearchiveyostar.com",
    "prod-clientpatch.bluearchiveyostar.com",
    "prod-logcollector.bluearchiveyostar.com",
    "yostar-serverinfo.bluearchiveyostar.com",
    "jp-sdk-api.yostarplat.com",
    "jp-sdk-api-bk.yostarplat.com",
    "sdk-callback.yo-star.com",
    "bluearchive.jp",
    "ba-account-migration.yostar.co.jp",
    "d2vaidpni345rp.cloudfront.net",
    "yostar-oversea-client-logging.ap-southeast-1.log.aliyuncs.com",
    "ap-southeast-1.log.aliyuncs.com",
    "android.bugly.qq.com",
    "app.adjust.com",
    "app.adjust.io",
    "firebaselogging.googleapis.com",
    "firebaselogging-pa.googleapis.com",
    "crashlyticsreports-pa.googleapis.com",
    "ba.dn.nexoncdn.co.kr",
    "www.google.com",
    "storage.googleapis.com",
}
UPSTREAMS = [
    ("198.18.0.2", 53),      # Clash VPN DNS
    ("43.239.172.1", 53),    # carrier DNS observed on this phone
    ("43.239.172.2", 53),
    ("223.5.5.5", 53),       # AliDNS
    ("8.8.8.8", 53),
]
GAME_IP = socket.inet_aton("127.0.0.2")


def question_end(packet):
    if len(packet) < 12:
        return None
    qd = struct.unpack_from("!H", packet, 4)[0]
    if qd < 1:
        return None
    off = 12
    labels = []
    while True:
        if off >= len(packet):
            return None
        ln = packet[off]
        off += 1
        if ln == 0:
            break
        if ln & 0xC0:
            return None
        if off + ln > len(packet):
            return None
        labels.append(packet[off:off + ln].decode("ascii", "ignore"))
        off += ln
    if off + 4 > len(packet):
        return None
    return ".".join(labels).lower().rstrip("."), off


def game_reply(query, name, qend):
    qtype, qclass = struct.unpack_from("!HH", query, qend)
    # Preserve ID, RD and opcode, set QR=1 and RA=1.
    flags = (struct.unpack_from("!H", query, 2)[0] & 0x0100) | 0x8080
    question = query[12:qend + 4]
    answers = b""
    ancount = 0
    if qtype == 1:  # A
        answers = b"\xc0\x0c" + struct.pack("!HHIH", 1, qclass, 60, 4) + GAME_IP
        ancount = 1
    # AAAA and other types: NOERROR and no answers.
    hdr = struct.pack("!HHHHHH", struct.unpack_from("!H", query, 0)[0], flags, 1, ancount, 0, 0)
    return hdr + question + answers


def forward(query):
    # Try upstreams in parallel and return the first sane response.
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setblocking(False)
    try:
        for addr in UPSTREAMS:
            try:
                s.sendto(query, addr)
            except OSError:
                pass
        deadline = 1.2
        import time
        end = time.monotonic() + deadline
        while time.monotonic() < end:
            r, _, _ = select.select([s], [], [], end - time.monotonic())
            if not r:
                break
            data, _ = s.recvfrom(4096)
            if len(data) >= 12 and data[:2] == query[:2]:
                return data
    except OSError:
        pass
    finally:
        s.close()
    return None


def handle_packet(data):
    info = question_end(data)
    if info is None:
        return None
    name, qend = info
    if name in GAME_NAMES:
        print("LOCAL", name, flush=True)
        return game_reply(data, name, qend)
    resp = forward(data)
    if resp:
        return resp
    flags = (struct.unpack_from("!H", data, 2)[0] & 0x0100) | 0x8082
    print("UPSTREAM_FAIL", name, flush=True)
    return (
        struct.pack("!HHHHHH", struct.unpack_from("!H", data, 0)[0], flags, 1, 0, 0, 0)
        + data[12:qend + 4]
    )


def tcp_serve():
    import threading
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(LISTEN)
    srv.listen(16)
    while True:
        conn, _ = srv.accept()
        def worker(c):
            try:
                while True:
                    hdr = c.recv(2)
                    if len(hdr) < 2:
                        break
                    n = struct.unpack("!H", hdr)[0]
                    data = b""
                    while len(data) < n:
                        chunk = c.recv(n - len(data))
                        if not chunk:
                            return
                        data += chunk
                    resp = handle_packet(data)
                    if resp:
                        c.sendall(struct.pack("!H", len(resp)) + resp)
            except OSError:
                pass
            finally:
                c.close()
        threading.Thread(target=worker, args=(conn,), daemon=True).start()


def serve():
    import threading
    threading.Thread(target=tcp_serve, daemon=True).start()
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.bind(LISTEN)
    print("offline_dns listening on", LISTEN, flush=True)
    while True:
        data, addr = sock.recvfrom(4096)
        try:
            resp = handle_packet(data)
            if resp:
                sock.sendto(resp, addr)
        except Exception as exc:
            print("ERR", repr(exc), flush=True)


if __name__ == "__main__":
    serve()
