"""Offline only. Serve three synthetic sites over a loopback SOCKS fixture.
No forwarding, no real Tor, no credentials retained outside the test process.
"""
import json
import os
from pathlib import Path
import socket
import socketserver
import threading
import time


class Driver:
    def __init__(self):
        for _ in range(120):
            try:
                self.conn = socket.create_connection(("127.0.0.1", 2828), timeout=20)
                break
            except ConnectionRefusedError:
                time.sleep(0.25)
        else:
            raise RuntimeError("Marionette unavailable")
        self.stream = self.conn.makefile("rb")
        self.index = 0
        self.read()
        self.cmd("WebDriver:NewSession", {"capabilities": {"alwaysMatch": {}}})
        self.cmd("WebDriver:SetTimeouts", {"pageLoad": 12000})

    def read(self):
        header = bytearray()
        while (c := self.stream.read(1)) != b":":
            if not c or not c.isdigit() or len(header) > 9:
                raise RuntimeError("bad Marionette header")
            header.extend(c)
        return json.loads(self.stream.read(int(header)))

    def cmd(self, name, params=None):
        self.index += 1
        msg = json.dumps([0, self.index, name, params or {}]).encode()
        self.conn.sendall(str(len(msg)).encode() + b":" + msg)
        while True:
            r = self.read()
            if r[:2] == [1, self.index]:
                if r[2]:
                    raise RuntimeError(str(r[2])[:320])
                return r[3]

    def script(self, code, args=None):
        return self.cmd("WebDriver:ExecuteScript", {"script": code, "args": args or []})["value"]


events = []
reply = 4
onion = "duckduckgogg42xjoc72x3sjasowoarfbgcmvfimaftt6twagswzczad.onion"
PAGE = b"""<!doctype html><title>static</title>
<img src="http://shared.test/pixel">
<script>
const check = () => typeof WebAssembly;
// (func (export "f") (result i32) i32.const 42): runs only if WebAssembly can compile here.
const wasm = () => { try { return new WebAssembly.Instance(new WebAssembly.Module(new Uint8Array([0,97,115,109,1,0,0,0,
  1,5,1,96,0,1,127,3,2,1,0,7,5,1,1,102,0,0,10,6,1,4,0,65,42,11]))).exports.f(); } catch (e) { return 'none'; } };
const worker = new Worker(URL.createObjectURL(new Blob(['postMessage(('+check+')())'],
  {type:'text/javascript'})));
document.title='pending';
worker.onmessage = e => {
 let sum=0; for(let i=0;i<300000;i++)sum+=i%17;
 document.title=[sum, check(), e.data, typeof RTCPeerConnection, wasm()].join('/');
 worker.terminate();
};
</script>"""


# All text of the page: document body plus every open shadow root below it (net-error-card).
PAGE_TEXT = """const out = [document.body.innerText];
const walk = root => { for (const e of root.querySelectorAll('*')) if (e.shadowRoot) { out.push(e.shadowRoot.textContent); walk(e.shadowRoot); } };
walk(document);
return [document.documentURI, out.join('\\n')];"""


class Socks(socketserver.StreamRequestHandler):
    def handle(self):
        self.connection.settimeout(10)
        read, write = self.rfile.read, self.wfile.write
        if read(1) != b"\x05":
            return
        auth = 2 in read(read(1)[0])
        write(bytes([5, 2 if auth else 0]))
        key = None
        if auth:
            if read(1) != b"\x01":
                return
            key = (read(read(1)[0]), read(read(1)[0]))
            write(b"\x01\x00")
        if read(4) != bytes([5, 1, 0, 3]):
            return
        host = read(read(1)[0]).decode("ascii")
        port = int.from_bytes(read(2), "big")
        if host == onion:
            events.append((host, key))
        ok = host in ("a.test", "b.test", "shared.test") and port == 80
        write(bytes([5, 0 if ok else reply, 0, 1, 0, 0, 0, 0, 0, 0]))
        if not ok:
            return
        request = read_request = self.rfile.readline(8192)
        while read_request and read_request != b"\r\n":
            read_request = self.rfile.readline(8192)
        if request.startswith((b"GET /page ", b"GET /pixel ")):
            events.append((host, key))
        body = b"" if host == "shared.test" else PAGE
        write(b"HTTP/1.1 200 OK\r\nConnection: close\r\nCache-Control: no-store\r\n"
              b"Content-Type: text/html\r\nContent-Length: %d\r\n\r\n" % len(body) + body)


def check(m):
    global reply
    mode = os.environ["ARCHVM_BROWSER_MODE"]
    wasm = os.environ.get("ARCHVM_BROWSER_WASM") == "1"
    overlay = os.environ.get("PREBUILD") == "1"
    # The two switches of librewolf-archvm.cfg, as the launcher sets them.
    switches = {"archvmScripts": mode == "hardened", "archvmWasm": mode == "hardened" and wasm}
    m.cmd("Marionette:SetContext", {"value": "chrome"})
    try:
        want = {}
        for line in Path("/tmp/lock").read_text().splitlines():
            if line.startswith("lockPref(") and line.endswith(");"):
                name, val = line[9:-2].split(",", 1)
                val = val.strip()
                want[json.loads(name)] = switches[val] if val in switches else json.loads(val)
        if not {"javascript.enabled", "javascript.options.wasm"} <= want.keys():
            raise RuntimeError("lock file lacks the mode switches")
        got = m.script("""const p=Services.prefs;
        return Object.fromEntries(arguments[0].map(k=>[k,[
          ({128:()=>p.getBoolPref(k),64:()=>p.getIntPref(k),32:()=>p.getStringPref(k)})[p.getPrefType(k)]?.(),
          p.prefIsLocked(k)]]));""", [list(want)])
        bad = [k for k,v in want.items() if got.get(k) != [v, True]]
        if bad:
            raise RuntimeError("preference mismatches: "+str(bad))
        print(mode, len(want), "locked preferences")
    finally:
        m.cmd("Marionette:SetContext", {"value": "content"})
    for host in ("a.test", "b.test", "a.test"):
        start = len(events)
        m.cmd("WebDriver:Navigate", {"url": "http://" + host + "/page"})
        for _ in range(50):
            title = m.cmd("WebDriver:GetTitle")["value"]
            if title != "pending":
                break
            time.sleep(.1)
        print(host, title, [h for h,_ in events[start:]])
        expected = ("static" if mode == "strict" else
                    "2399992/object/object/undefined/42" if wasm else "2399992/undefined/undefined/undefined/none")
        if title != expected:
            raise RuntimeError("page mode, worker or WebAssembly switch failed: want " + expected)
        requests = events[start:]
        if {h for h,_ in requests} != {host, "shared.test"}:
            raise RuntimeError("page or third-party image did not go through the SOCKS proxy")
        # No per-site circuits (owner, 2026-12-22): the browser must not send SOCKS credentials.
        if {key for _,key in requests} != {None}:
            raise RuntimeError("unexpected SOCKS credentials")
    print("PASS", mode, "wasm" if wasm else "no-wasm", "page, worker and image through SOCKS without credentials")
    if not overlay:
        for reply in [4, *range(240, 248)]:
            start = len(events)
            try:
                m.cmd("WebDriver:Navigate", {"url": "https://" + onion + "/" + str(reply)})
            except RuntimeError:
                pass  # navigation to a network error page normally raises
            # The note sits in the page body on the legacy error page (161) and inside the shadow root of the
            # net-error-card element on the felt-privacy page (162): read the text of both. It is added after the
            # page script has run, so poll for it (KI-AV-049).
            uri, text = m.script(PAGE_TEXT)
            if reply != 4:
                for _ in range(60):
                    if "0x%02X" % reply in text:
                        break
                    time.sleep(.25)
                    uri, text = m.script(PAGE_TEXT)
            if not any(h == onion for h,_ in events[start:]) or not uri.startswith("about:neterror?"):
                raise RuntimeError("missing onion error response")
            if reply == 4:
                if "e=dnsNotFound" not in uri:
                    raise RuntimeError("generic SOCKS error changed")
                if len(text.strip()) < 40:
                    raise RuntimeError("generic error page shows no text: " + repr(text[:80]))
            elif "0x%02X" % reply not in text:
                raise RuntimeError("missing onion diagnostic %02X (page text: %r)" % (reply, text[:160]))
        print("PASS generic and eight extended SOCKS errors")


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


if __name__ == "__main__":
    with Server(("127.0.0.1", 9150), Socks) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        driver = Driver()
        try:
            check(driver)
        finally:
            driver.cmd("Marionette:Quit", {"flags": ["eAttemptQuit"]})
