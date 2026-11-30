#!/usr/bin/env python3
"""Loopback-only random / malformed stream fuzzer (stdlib). Refuses non-loopback targets.
  netfuzz.py tcp  127.0.0.1 PORT [--n 2000] [--prefix HEX|banner] [--seed 1]
  netfuzz.py udp  127.0.0.1 PORT [--n 5000] [--template dns|ntp|none]
  netfuzz.py slow 127.0.0.1 PORT [--conns 400] [--hold 20]          (half-open / slowloris style)
  netfuzz.py unix PATH [--n 2000] [--dbus]
Each mode prints one JSON line: counts of connect errors, resets, timeouts, bytes sent, and whether the service still answered a plain connect afterwards."""
import socket, sys, os, random, json, time, struct, argparse
def loop(h):
    if not (h.startswith("127.") or h == "::1" or h == "localhost"): sys.exit("refusing non-loopback target " + h)
ap = argparse.ArgumentParser(); ap.add_argument("mode"); ap.add_argument("target"); ap.add_argument("port", nargs="?", type=int)
ap.add_argument("--n", type=int, default=2000); ap.add_argument("--seed", type=int, default=1); ap.add_argument("--conns", type=int, default=400)
ap.add_argument("--hold", type=float, default=20); ap.add_argument("--template", default="none"); ap.add_argument("--dbus", action="store_true"); ap.add_argument("--prefix", default="")
a = ap.parse_args(); R = random.Random(a.seed)
def junk():
    k = R.randrange(8)
    if k == 0: return bytes(R.getrandbits(8) for _ in range(R.randrange(1, 2000)))
    if k == 1: return b"\x00" * R.randrange(1, 5000)
    if k == 2: return b"A" * R.choice([255, 256, 1024, 4096, 65535, 70000])
    if k == 3: return b"%s%n%x" * R.randrange(1, 300)
    if k == 4: return bytes([R.randrange(256)]) * R.randrange(1, 100) + b"\r\n" * R.randrange(1, 50)
    if k == 5: return (b"\xff" * R.randrange(1, 40)) + bytes(R.getrandbits(8) for _ in range(R.randrange(0, 60)))
    if k == 6: return b"SSH-2.0-" + bytes(R.getrandbits(8) for _ in range(R.randrange(0, 300))) + b"\n"
    return struct.pack(">I", R.getrandbits(32)) * R.randrange(1, 200)
def up(h, p):
    try: s = socket.create_connection((h, p), 3); s.close(); return True
    except OSError: return False
def dns_pkt():
    t = R.randrange(4)
    hdr = struct.pack(">HHHHHH", R.getrandbits(16), R.getrandbits(16) if t else 0x0100, R.choice([0, 1, 2, 65535]), R.choice([0, 1, 65535]), R.choice([0, 1, 65535]), R.choice([0, 1, 65535]))
    if t == 0: return hdr + b"\x07example\x03com\x00\x00\x01\x00\x01"
    if t == 1: return hdr + bytes([R.choice([63, 64, 192, 255])]) * R.randrange(1, 300) + bytes(R.getrandbits(8) for _ in range(R.randrange(0, 40)))
    if t == 2: return hdr + b"\xc0\x0c" * R.randrange(1, 100)              # compression pointer loops
    return bytes(R.getrandbits(8) for _ in range(R.randrange(1, 600)))
def ntp_pkt():
    b = bytearray(R.getrandbits(8) for _ in range(R.choice([0, 4, 12, 48, 48, 48, 68, 90, 500])))
    if len(b) >= 48 and R.random() < .7: b[0] = (R.randrange(8) << 3) | R.randrange(8)
    return bytes(b)
res = {"mode": a.mode, "target": a.target, "port": a.port, "sent": 0, "bytes": 0, "connect_err": 0, "reset": 0, "timeout": 0, "replies": 0}
t0 = time.time()
if a.mode == "tcp":
    loop(a.target); pre = bytes.fromhex(a.prefix) if a.prefix and a.prefix != "banner" else b""
    for i in range(a.n):
        try:
            s = socket.create_connection((a.target, a.port), 3); s.settimeout(0.05)
            if a.prefix == "banner":
                try: s.recv(256)
                except OSError: pass
            d = pre + junk(); s.sendall(d); res["bytes"] += len(d); res["sent"] += 1
            try:
                if s.recv(4096): res["replies"] += 1
            except socket.timeout: res["timeout"] += 1
            except ConnectionError: res["reset"] += 1
            s.close()
        except ConnectionError: res["connect_err"] += 1
        except OSError: res["connect_err"] += 1
    res["alive_after"] = up(a.target, a.port)
elif a.mode == "udp":
    loop(a.target); s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.settimeout(0.05)
    for i in range(a.n):
        d = dns_pkt() if a.template == "dns" else ntp_pkt() if a.template == "ntp" else junk()
        try: s.sendto(d, (a.target, a.port)); res["sent"] += 1; res["bytes"] += len(d)
        except OSError: res["connect_err"] += 1; continue
        try:
            if s.recvfrom(4096): res["replies"] += 1
        except (socket.timeout, ConnectionError): pass
elif a.mode == "slow":
    loop(a.target); ss = []
    for i in range(a.conns):
        try: s = socket.create_connection((a.target, a.port), 3); ss.append(s)
        except OSError: res["connect_err"] += 1
    res["open"] = len(ss); end = time.time() + a.hold
    while time.time() < end:
        for s in ss:
            try: s.send(b"S"); res["bytes"] += 1
            except OSError: res["reset"] += 1
        time.sleep(2)
    res["alive_while_open"] = up(a.target, a.port)
    for s in ss: s.close()
    time.sleep(2); res["alive_after"] = up(a.target, a.port)
elif a.mode == "unix":
    for i in range(a.n):
        try:
            s = socket.socket(socket.AF_UNIX); s.settimeout(0.05); s.connect(a.target)
            if a.dbus:
                s.sendall(b"\0AUTH EXTERNAL " + str(os.getuid()).encode().hex().encode() + b"\r\nBEGIN\r\n"); time.sleep(0.01)
                endian = R.choice([b"l", b"B", b"x"]); body = bytes(R.getrandbits(8) for _ in range(R.randrange(0, 200)))
                hdr = endian + bytes([R.randrange(0, 6), R.randrange(0, 4), R.choice([0, 1, 1, 2])]) + struct.pack("<II", R.choice([len(body), 0, 0xffffffff, 1 << 28]), R.randrange(0, 2**32)) + struct.pack("<I", R.choice([0, 16, 64, 0xffffffff, R.randrange(0, 300)]))
                d = hdr + bytes(R.getrandbits(8) for _ in range(R.randrange(0, 300))) + body
            else: d = junk()
            s.sendall(d); res["bytes"] += len(d); res["sent"] += 1
            try:
                if s.recv(4096): res["replies"] += 1
            except socket.timeout: res["timeout"] += 1
            except ConnectionError: res["reset"] += 1
            s.close()
        except OSError: res["connect_err"] += 1
res["secs"] = round(time.time() - t0, 1)
print(json.dumps(res))
