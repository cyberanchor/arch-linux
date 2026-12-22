#!/usr/bin/python3 -I
"""archvm-vmshell: keep a DEBUG archvm guest running and run commands in it from other processes (P7 development and tests).
Server:  archvm-vmshell.py serve [--ram MB] [--net user|none] [--pcap FILE] [--out DIR] ISO   (runs until 'quit' or the guest ends)
Client:  archvm-vmshell.py [--sock S] r|u|shot|key|click|quit ARG   r = root console command (sysadm_t), u = command as the desktop user inside
         the session (user_t, through /usr/lib/archvm/uexec), shot NAME = screenshot to OUT/NAME.png, key KEYNAME = QEMU sendkey.
The socket is OUT/vmshell.sock (default OUT /tmp/archvm-vmshell). Needs tools/archvm-run, a debug ISO, pnmtopng."""
import base64, json, os, re, socket, subprocess, sys, time, threading
HERE = os.path.dirname(os.path.abspath(__file__))
args = sys.argv[1:]
def opt(name, default):
    if name in args:
        i = args.index(name); v = args[i + 1]; del args[i:i + 2]; return v
    return default
OUT = opt("--out", "/tmp/archvm-vmshell"); SOCK = opt("--sock", OUT + "/vmshell.sock")
if args[:1] != ["serve"]:
    s = socket.socket(socket.AF_UNIX); s.connect(SOCK)
    import base64
    s.sendall((args[0] + " " + base64.b64encode(" ".join(args[1:]).encode()).decode() + "\n").encode()); s.shutdown(socket.SHUT_WR)
    data = b""
    while True:
        d = s.recv(65536)
        if not d: break
        data += d
    t = data.decode(errors="replace"); m = re.search(r"\nRC (\S+)\n?$", t)
    sys.stdout.write(t[:m.start()] + "\n" if m else t); sys.exit(int(m.group(1)) if m and m.group(1).isdigit() else 1)
ram = opt("--ram", "3072"); net = opt("--net", "user"); pcap = opt("--pcap", None); iso = args[-1]
os.makedirs(OUT, exist_ok=True)
for f in os.listdir(OUT):
    if f.endswith(".sock"): os.unlink(os.path.join(OUT, f))
cmd = [HERE + "/../tools/archvm-run", "--display", "none", "--ram", ram, "--net", net, "--qmp", OUT + "/qmp.sock",
       "--serial-socket", OUT + "/ser.sock", "--serial-log", OUT + "/serial.log"] + (["--pcap", pcap] if pcap else []) + [iso]
qp = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=open(OUT + "/qemu.out", "w"), stderr=subprocess.STDOUT)
def conn(path, n=80):
    s = socket.socket(socket.AF_UNIX)
    for _ in range(n):
        try: s.connect(path); return s
        except OSError: time.sleep(0.5)
    raise SystemExit("cannot connect " + path)
qs = conn(OUT + "/qmp.sock"); qf = qs.makefile("rw")
def qmp(c, **a):
    qf.write(json.dumps({"execute": c, "arguments": a}) + "\n"); qf.flush()
    while True:
        l = json.loads(qf.readline())
        if "return" in l or "error" in l: return l
qf.readline(); qmp("qmp_capabilities")
ser = conn(OUT + "/ser.sock"); ser.settimeout(0.5); buf = b""
def pump():
    global buf
    try:
        d = ser.recv(65536)
        if d: buf += d
    except (socket.timeout, OSError): pass
def expect(pat, timeout, consume=True):
    global buf
    end = time.time() + timeout
    while time.time() < end:
        pump(); m = re.search(pat.encode(), buf)
        if m:
            if consume: buf = buf[m.end():]
            return m
    return None
cn = [0]
def run(c, timeout=120):
    global buf
    cn[0] += 1; n = cn[0]
    ser.sendall(('echo "MA""RK%d-S"; %s\necho "MA""RK%d-E $?"\r' % (n, c, n)).encode())
    m = expect(r"MARK%d-E (\d+)" % n, timeout, consume=False)
    if not m: return None, "TIMEOUT"
    txt = buf[:m.start()].decode(errors="replace"); buf = buf[m.end():]
    i = txt.find("MARK%d-S" % n); txt = txt[i + len("MARK%d-S" % n):] if i >= 0 else txt
    txt = re.sub(r"\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)", "", txt); txt = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", txt).replace("\r", "").strip("\n")
    return int(m.group(1)), re.sub(r"\n?\[root@[^\n]*\]# *$", "", txt)
if not expect(r"(?:root@\S+|\S+)\s*[#\$] ", 400): print("no root console", file=sys.stderr); qp.kill(); sys.exit(1)
time.sleep(1); ser.sendall(b"\r"); time.sleep(1); pump(); buf = b""
run("stty -echo 2>/dev/null; export TERM=dumb")
srv = socket.socket(socket.AF_UNIX); srv.bind(SOCK); srv.listen(2)
print("READY", SOCK, flush=True)
while qp.poll() is None:
    srv.settimeout(1)
    try: c, _ = srv.accept()
    except socket.timeout: continue
    line = c.makefile("rb").readline().decode().rstrip("\n"); verb, _, rest = line.partition(" ")
    rest = base64.b64decode(rest).decode()
    rc, o = 0, ""
    if verb in ("r", "u"):
        # multi-line commands: the script goes to the guest in base64 chunks (a console line is limited to 4096 bytes)
        b = base64.b64encode(rest.encode()).decode(); run(": > /tmp/.vm.b64")
        for i in range(0, len(b), 1000): run("printf %%s '%s' >> /tmp/.vm.b64" % b[i:i + 1000])
        run("base64 -d /tmp/.vm.b64 > /tmp/.vm.sh; chmod 755 /tmp/.vm.sh; rm -f /tmp/.vm.b64")
        rc, o = run("bash /tmp/.vm.sh" if verb == "r" else "/usr/lib/archvm/uexec 'bash /tmp/.vm.sh'", int(os.environ.get("VM_TIMEOUT", "300")))
    elif verb == "shot":
        p = "%s/%s.ppm" % (OUT, rest); qmp("screendump", filename=p)
        subprocess.run("pnmtopng %s > %s.png && rm -f %s" % (p, p[:-4], p), shell=True); o = p[:-4] + ".png"
    elif verb == "click":   # click X Y [W H]: absolute pointer move and left click (virtio-tablet), default screen 1280x800
        a = [int(x) for x in rest.split()]; w, h = (a[2], a[3]) if len(a) >= 4 else (1280, 800)
        qmp("input-send-event", events=[{"type": "abs", "data": {"axis": "x", "value": int(a[0] * 32767 / w)}}, {"type": "abs", "data": {"axis": "y", "value": int(a[1] * 32767 / h)}}])
        time.sleep(0.3)
        qmp("input-send-event", events=[{"type": "btn", "data": {"down": True, "button": "left"}}]); time.sleep(0.1)
        qmp("input-send-event", events=[{"type": "btn", "data": {"down": False, "button": "left"}}]); o = "ok"
    elif verb == "key": qmp("human-monitor-command", **{"command-line": "sendkey " + rest}); o = "ok"
    elif verb == "quit": c.sendall(b"bye\nRC 0\n"); c.close(); break
    c.sendall(("%s\nRC %s\n" % (o, rc)).encode()); c.close()
qp.kill()
