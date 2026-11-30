#!/usr/bin/env python3
"""Drive a VM over its serial socket. usage: vmsh.py SOCK [--login hard|stock] [--timeout S] [--wait-boot S] -- 'cmd1' 'cmd2' ...
Each command is sent with a unique completion marker; its output and exit code are printed. Log in on demand
(hard: LUKS passphrase prompt, then tester login; stock: autologin root)."""
import socket, sys, time, re, argparse
LUKS = 'correct horse battery staple 2026'; UPW = 'Hq7-Rw2x!m'
ap = argparse.ArgumentParser(); ap.add_argument("sock"); ap.add_argument("--login", default=None)
ap.add_argument("--timeout", type=float, default=120); ap.add_argument("--boot-wait", type=float, default=300)
ap.add_argument("--quiet", action="store_true"); ap.add_argument("--put", action="append", default=[], help="LOCAL:REMOTE (base64 over the console)"); ap.add_argument("cmds", nargs="*")
a = ap.parse_intermixed_args()
s = socket.socket(socket.AF_UNIX); s.connect(a.sock); s.settimeout(0.5)
buf = b""; N = [int(time.time()) % 100000]
def rd():
    global buf
    try:
        d = s.recv(65536)
        if d: buf += d
        return bool(d)
    except socket.timeout: return False
def expect(pat, timeout):
    global buf
    end = time.time() + timeout; r = re.compile(pat.encode() if isinstance(pat, str) else pat)
    while time.time() < end:
        rd(); m = r.search(buf)
        if m:
            out = buf[:m.start()]; buf = buf[m.end():]; return out, m
    return None, None
def send(x): s.sendall(x.encode() + b"\r")
def sh(cmd, timeout):
    N[0] += 1; mk = "__MK%d__" % N[0]
    send('%s; echo __MK$((%d))__:$?' % (cmd, N[0]))
    out, m = expect(r"__MK%d__:(\d+)" % N[0], timeout)
    if out is None: return None, None
    txt = out.decode("utf-8", "replace").replace("\r", "")
    txt = re.sub(r"\x1b\][^\x07\x1b]*(\x07|\x1b\\)", "", txt); txt = re.sub(r"\x1b\[\?2004[hl]", "", txt)
    lines = txt.split("\n")
    return "\n".join(lines[1:]), int(m.group(1))     # drop the echoed command line
def ensure_login():
    # poke the console, work out what state it is in
    send("")
    t0 = time.time()
    while time.time() - t0 < a.boot_wait:
        rd()
        low = buf.lower()
        if b"passphrase" in low and a.login == "hard":
            send(LUKS); buf_clear(); continue
        if re.search(rb"login: ?$", buf.split(b"\n")[-1] if buf else b"") or buf.rstrip().endswith(b"login:"):
            if a.login == "hard":
                send("tester"); out, m = expect(r"(?i)password:", 20); send(UPW); out, m = expect(r"[$#] ?$", 30); time.sleep(1); return True
        if re.search(rb"[$#] $", buf[-12:]) and b"login:" not in buf[-30:]: return True
        if time.time() - t0 > 20 and int(time.time() - t0) % 20 == 0: send("")
        time.sleep(0.5)
    return False
def buf_clear():
    global buf; buf = b""
if a.login:
    ok = ensure_login()
    if not ok: print("LOGIN-FAILED; tail:", buf[-300:]); sys.exit(2)
    send("stty -echo 2>/dev/null; unset PROMPT_COMMAND; bind 'set enable-bracketed-paste off' 2>/dev/null; export PS1='$ ' LC_ALL=C"); time.sleep(0.5); buf_clear()
import base64, os
for spec in a.put:
    lo, re_ = spec.split(":", 1)
    b = base64.b64encode(open(lo, "rb").read()).decode()
    sh("rm -f %s.b64; mkdir -p $(dirname %s)" % (re_, re_), 30)
    for i in range(0, len(b), 1500):
        send("printf %%s '%s' >> %s.b64" % (b[i:i+1500], re_)); time.sleep(0.02)
        if i % 60000 == 0: sh("true", 30)
    out, rc = sh("base64 -d %s.b64 > %s && rm %s.b64 && chmod +x %s && wc -c %s" % (re_, re_, re_, re_, re_), 60)
    print("put", lo, "->", re_, (out or "?").strip(), rc)
for c in a.cmds:
    out, rc = sh(c, a.timeout)
    if out is None: print("### TIMEOUT:", c[:80]); sys.exit(3)
    if not a.quiet: print("### rc=%d: %s" % (rc, c[:100]))
    print(out.rstrip())
