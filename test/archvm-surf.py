#!/usr/bin/env python3
"""Minimal Marionette client plus the real-browsing scenario for archvm-librewolf-surf.sh (standard library only).

Run as: python3 -I archvm-surf.py --out DIR [--only name,name] [--skip-video] [--sites FILE]
--dns-check CFG reads every lockPref of CFG (world/patches/librewolf-archvm.cfg) from the running browser in chrome
context and requires the same value and locked state (the browser needs --remote-allow-system-access).
--sites FILE replaces the built-in list with a TSV (name, url, category, flaky, proof_url; '#' lines are comments),
as test/onion-sites.tsv for archvm-librewolf-onion.sh.
Connects to Marionette on 127.0.0.1:2828, visits a list of sites through the browser's Tor SOCKS proxy and writes
DIR/report.json plus one PNG per site. It also inspects /proc: every librewolf process must map libhardened_malloc.
"""
import base64, hashlib, json, os, socket, subprocess, sys, time

D = "/usr/lib/librewolf"
OUT = "/out"
ONLY = None
SKIP_VIDEO = False
SITES_FILE = None
DNS_CHECK = None
args = sys.argv[1:]
while args:
    a = args.pop(0)
    if a == "--out": OUT = args.pop(0)
    elif a == "--only": ONLY = set(args.pop(0).split(","))
    elif a == "--skip-video": SKIP_VIDEO = True
    elif a == "--sites": SITES_FILE = args.pop(0)
    elif a == "--dns-check": DNS_CHECK = args.pop(0)
    else: sys.exit("unknown argument " + a)


class MarionetteError(Exception):
    def __init__(self, err):
        self.err = err if isinstance(err, dict) else {"error": str(err), "message": ""}
        super().__init__("%s: %s" % (self.err.get("error"), (self.err.get("message") or "")[:300]))


class Marionette:
    def __init__(self, host="127.0.0.1", port=2828, wait=90):
        end = time.time() + wait
        while True:
            try:
                self.s = socket.create_connection((host, port), timeout=5)
                break
            except OSError:
                if time.time() > end: raise
                time.sleep(0.5)
        self.s.settimeout(200)
        self.buf = b""
        self.id = 0
        self.hello = self._read()

    def _read(self):
        while b":" not in self.buf:
            self._fill()
        n, _, rest = self.buf.partition(b":")
        n = int(n)
        self.buf = rest
        while len(self.buf) < n:
            self._fill()
        body, self.buf = self.buf[:n], self.buf[n:]
        return json.loads(body.decode("utf-8"))

    def _fill(self):
        d = self.s.recv(65536)
        if not d: raise ConnectionError("marionette socket closed")
        self.buf += d

    def cmd(self, name, params=None):
        self.id += 1
        msg = json.dumps([0, self.id, name, params or {}]).encode()
        self.s.sendall(str(len(msg)).encode() + b":" + msg)
        while True:
            m = self._read()
            if m[0] == 1 and m[1] == self.id:
                if m[2]: raise MarionetteError(m[2])
                return m[3]

    def script(self, js, a=None):
        r = self.cmd("WebDriver:ExecuteScript", {"script": js, "args": a or []})
        return r.get("value") if isinstance(r, dict) else r

    def ascript(self, js, a=None):
        r = self.cmd("WebDriver:ExecuteAsyncScript", {"script": js, "args": a or []})
        return r.get("value") if isinstance(r, dict) else r

    def shot(self, path):
        r = self.cmd("WebDriver:TakeScreenshot", {"full": False, "hash": False, "scroll": False})
        open(path, "wb").write(base64.b64decode(r["value"]))


def onion_v3_ok(url):
    host = url.split("//", 1)[-1].split("/")[0].split(":")[0]
    if not host.endswith(".onion"): return None
    h = host[:-6].split(".")[-1]
    if len(h) != 56: return False
    try: raw = base64.b32decode(h.upper())
    except Exception: return False
    pk, ck, ver = raw[:32], raw[32:34], raw[34:]
    return ver == b"\x03" and hashlib.sha3_256(b".onion checksum" + pk + ver).digest()[:2] == ck


# ---- process check: every librewolf process maps libhardened_malloc once libc is mapped (same rule as the malloc test)
procs = {}  # pid -> {role, mapped, rss_kb}
def scan_procs():
    new, rss, pss = [], 0, 0
    global last_per
    per = last_per = []
    for p in os.listdir("/proc"):
        if not p.isdigit(): continue
        pid = int(p)
        try:
            cmd = open("/proc/%d/cmdline" % pid, "rb").read().replace(b"\0", b" ").decode("utf-8", "replace").strip()
            if not cmd.startswith(D + "/librewolf"): continue
            st = open("/proc/%d/status" % pid).read()
            for l in st.splitlines():
                if l.startswith("VmRSS:"): rss += int(l.split()[1])
            for l in open("/proc/%d/smaps_rollup" % pid):
                if l.startswith("Pss:"):
                    pss += int(l.split()[1]); per.append((pid, int(l.split()[1])))
            if pid in procs: continue
            maps = open("/proc/%d/maps" % pid).read()
        except OSError:
            continue
        if "/libc.so.6" not in maps: continue
        role = "tab" if " -contentproc " in " " + cmd and cmd.split()[-1] == "tab" else (
            cmd.split()[-1] if " -contentproc " in " " + cmd else ("forkserver" if " -forkserver" in cmd else "parent"))
        procs[pid] = {"role": role, "mapped": "/libhardened_malloc.so" in maps}
        new.append((pid, role, procs[pid]["mapped"]))
    return new, rss, pss

last_per = []
peak_rss = 0
peak_pss = 0


# Tor SOCKS5 reply codes (tor-spec socks-extensions; 0xF0.. need "ExtendedErrors" on the SocksPort)
SOCKS_REPLY = {1: "general failure", 2: "not allowed", 3: "network unreachable", 4: "host unreachable",
               5: "connection refused", 6: "TTL expired (circuit/stream timeout)", 7: "command not supported",
               8: "address type not supported",
               0xF0: "onion descriptor not found (service offline or not published)", 0xF1: "onion descriptor invalid",
               0xF2: "onion introduction failed", 0xF3: "onion rendezvous failed",
               0xF4: "onion needs client authorization", 0xF5: "onion client authorization wrong",
               0xF6: "onion address invalid", 0xF7: "onion introduction timed out"}


def socks_reason(curl_out):
    import re
    m = re.search(r"SOCKS5[^()]*\((\d+)\)", curl_out or "")
    if not m: return None
    c = int(m.group(1))
    return "SOCKS5 %d (0x%02X): %s" % (c, c, SOCKS_REPLY.get(c, "unknown"))


def curl_diag(url):
    try:
        r = subprocess.run(["curl", "-sS", "-I", "-o", "/dev/null", "-w", "%{http_code}", "--max-time", "60",
                            "--socks5-hostname", "127.0.0.1:9150", url], capture_output=True, text=True, timeout=75)
        out = "curl rc=%d http=%s %s" % (r.returncode, r.stdout.strip(), r.stderr.strip()[:200])
        if r.returncode == 35:
            v = subprocess.run(["curl", "-sv", "-o", "/dev/null", "--max-time", "60", "--socks5-hostname", "127.0.0.1:9150", url],
                               capture_output=True, text=True, timeout=75)
            for tag, extra in (("tls1.2-only", ["--tlsv1.2", "--tls-max", "1.2"]), ("tls1.3-only", ["--tlsv1.3"])):
                v2 = subprocess.run(["curl", "-s", "-o", "/dev/null", "--max-time", "60", "--socks5-hostname", "127.0.0.1:9150"] + extra + [url],
                                    capture_output=True, text=True, timeout=75)
                out += " | %s rc=%d" % (tag, v2.returncode)
            out += " | verbose: " + " / ".join(l.strip() for l in v.stderr.splitlines() if "TLS" in l or "SSL" in l or "alert" in l)[:600]
        return out
    except Exception as e:
        return "curl failed: %s" % e


INFO_JS = """const n=(performance.getEntriesByType('navigation')||[])[0]||{};
const b=document.body;
return {url:location.href, docURI:document.documentURI, title:document.title, ready:document.readyState,
 bodyLen:b?b.innerText.length:0, status:n.responseStatus, proto:n.nextHopProtocol,
 text:b?b.innerText.replace(/\\s+/g,' ').slice(0,300):'', errCode:(()=>{try{
  if (document.getFailedCertSecurityInfo) return document.getFailedCertSecurityInfo().errorCodeString;
  if (document.getNetErrorInfo) return document.getNetErrorInfo().errorCodeString;}catch(e){return 'unavailable: '+e} return null})()};"""


PREFS_JS = """const P=Services.prefs, r={};
for (const n of arguments[0]) { const t=P.getPrefType(n); let v=null;
  try { if (t==P.PREF_INT) v=P.getIntPref(n); else if (t==P.PREF_BOOL) v=P.getBoolPref(n); else if (t==P.PREF_STRING) v=P.getStringPref(n); } catch(e) { v='ERR '+e; }
  r[n]={v, locked:P.prefIsLocked(n), user:P.prefHasUserValue(n)}; }
let pol=null; try { const a=Services.policies.getActivePolicies()||{}; pol={status:Services.policies.status, DNSOverHTTPS:a.DNSOverHTTPS||null, Proxy:a.Proxy||null}; } catch(e) { pol={error:String(e)}; }
return {prefs:r, policies:pol};"""


def dns_check(m, cfg):
    """Every lockPref of cfg must be locked in the browser with the same value."""
    import re
    # The mode switches of librewolf-archvm.cfg; this driver starts the browser without the launcher's variables.
    mode = os.environ.get("ARCHVM_BROWSER_MODE", "")
    scripts = mode in ("", "hardened")
    vars_ = {"archvmScripts": scripts, "archvmWasm": scripts and os.environ.get("ARCHVM_BROWSER_WASM") == "1"}
    want, unknown = {}, []
    for l in open(cfg, encoding="utf-8"):
        mm = re.match(r'\s*lockPref\("([^"]+)",\s*(.*)\);', l)
        if not mm: continue
        v = mm.group(2).strip()
        if v in vars_: want[mm.group(1)] = vars_[v]
        else:
            try: want[mm.group(1)] = json.loads(v)
            except ValueError: unknown.append("%s: cannot evaluate %r" % (mm.group(1), v))
    res = {"expected": len(want)}
    try:
        m.cmd("Marionette:SetContext", {"value": "chrome"})
        got = m.script(PREFS_JS, [sorted(want)])
    finally:
        try: m.cmd("Marionette:SetContext", {"value": "content"})
        except Exception: pass
    bad = list(unknown)
    for n, v in sorted(want.items()):
        g = got["prefs"].get(n, {})
        if g.get("v") != v or not g.get("locked"): bad.append("%s want %r locked, got %r locked=%s" % (n, v, g.get("v"), g.get("locked")))
    pol = got.get("policies") or {}
    if not (pol.get("DNSOverHTTPS") or {}).get("Locked"): bad.append("policy DNSOverHTTPS not active and locked: %r" % pol.get("DNSOverHTTPS"))
    if not (pol.get("Proxy") or {}).get("Locked"): bad.append("policy Proxy not active and locked: %r" % pol.get("Proxy"))
    res.update({"ok": not bad, "mismatches": bad, "policies": pol, "prefs": got["prefs"]})
    return res


def info(m):
    try:
        return m.script(INFO_JS)
    except Exception as e:
        try:
            return {"url": m.cmd("WebDriver:GetCurrentURL").get("value"), "script_error": str(e)[:200]}
        except Exception as e2:
            return {"script_error": str(e)[:200], "url_error": str(e2)[:200]}


def classify(r):
    i = r.get("info", {})
    doc = i.get("docURI") or ""
    text = ((i.get("text") or "") + " " + (i.get("title") or "")).lower().replace("\u2019", "'")
    if r.get("crashed") or doc.startswith("about:tabcrashed"): return "crash", doc
    if doc.startswith("about:certerror"): return "cert-error", "%s %s" % (i.get("errCode") or "?", doc[:120])
    if doc.startswith("about:neterror"): return "network-error", doc[:160]
    if doc.startswith("about:httpsonly"): return "librewolf-https-only", doc[:160]
    if r.get("nav_error") and "timeout" in r["nav_error"].lower(): return "timeout", r["nav_error"][:160]
    if r.get("nav_error") and not doc.startswith("http"): return "nav-error", r["nav_error"][:160]
    for k in ("captcha", "unusual traffic", "verify you are human", "just a moment", "attention required",
              "access denied", "are you a robot", "not a robot", "confirm you're not a bot", "checking your browser"):
        if k in text: return "bot-wall", k
    # The page itself loads but the site refuses to serve it (YouTube embed over Tor: "Error 153").
    for k in ("video player configuration error", "error 153", "video unavailable",
              "playback on other websites has been disabled"):
        if k in text: return "site-refusal", k
    for k in ("before you continue", "consent", "accept all cookies", "cookie"):
        if k in text and (i.get("bodyLen") or 0) < 3000: return "consent-page", k
    st = i.get("status")
    if isinstance(st, int) and st >= 400: return "http-%d" % st, ""
    if (i.get("bodyLen") or 0) == 0: return "empty-page", "readyState=%s" % i.get("ready")
    return "ok", ""


def wait_nav(m, old, timeout=60):
    end = time.time() + timeout
    time.sleep(1)
    while time.time() < end:
        try:
            u = m.cmd("WebDriver:GetCurrentURL").get("value")
            rs = m.script("return document.readyState")
            if u != old and rs == "complete": return u
        except Exception:
            pass
        time.sleep(1)
    return None


# ---- sites
DDG_ONION = "duckduckgogg42xjoc72x3sjasowoarfbgcmvfimaftt6twagswzczad.onion"
SITES = [
    ("check-tor", "https://check.torproject.org/", "clearnet", "tor"),
    ("wikipedia-article", "https://en.wikipedia.org/wiki/Tor_(network)", "clearnet", ""),
    ("wikipedia-search", "https://en.wikipedia.org/wiki/Main_Page", "clearnet", "wiki-search"),
    ("wikipedia-click", "https://en.wikipedia.org/wiki/Onion_routing", "clearnet", "wiki-click"),
    ("github-repo", "https://github.com/torvalds/linux", "clearnet", ""),
    ("youtube-watch", "https://www.youtube.com/watch?v=jNQXAC9IVRw", "clearnet", "video"),
    ("youtube-embed", "https://www.youtube-nocookie.com/embed/jNQXAC9IVRw", "clearnet", "video"),
    ("duckduckgo", "https://duckduckgo.com/", "clearnet", ""),
    ("archlinux", "https://archlinux.org/", "clearnet", ""),
    ("hackernews", "https://news.ycombinator.com/", "clearnet", ""),
    ("openstreetmap", "https://www.openstreetmap.org/#map=5/51.5/10", "clearnet", "wait8"),
    ("bbc", "https://www.bbc.com/", "clearnet", ""),
    ("mozilla", "https://www.mozilla.org/", "clearnet", ""),
    ("commons-webm", "https://commons.wikimedia.org/wiki/File:Big_Buck_Bunny_4K.webm", "clearnet", "video"),
    ("commons-webm-direct", "https://commons.wikimedia.org/wiki/File:Big_Buck_Bunny_4K.webm", "clearnet", "video-direct"),
    ("ddg-onion", "https://" + DDG_ONION + "/", "onion-https", "ddg-search"),
    ("facebook-onion", "https://facebookwkhpilnemxj7asaniu7vnjjbiltxjqhye3mhbshg7kx5tfyd.onion/", "onion-https", ""),
    ("nyt-onion", "https://www.nytimesn7cgmftshazwhfgzm37qxb44r64ytbb2dj3x62d2lljsciiyd.onion/", "onion-https", ""),
    ("bbc-onion", "https://www.bbcnewsd73hkzno2ini43t4gblxvycyac5aw4gnv7t2rccijh7745uqd.onion/", "onion-https", ""),
    ("proton-onion", "https://protonmailrmez3lotccipshtkleegetolb73fuirgj7r4o4vfu7ozyd.onion/", "onion-https", ""),
    ("torproject-onion-http", "http://2gzyxa5ihm7nsggfxnu52rck2vv4rvmdlkiu3zzui5du4xyclen53wid.onion/", "onion-http", ""),
]

VIDEO_START = """const vs=[...document.querySelectorAll('video')]; const v=vs.find(x=>x.currentSrc)||vs[vs.length-1]; if(!v) return {found:false};
v.muted=true; window.__playErr=null; try{v.play().catch(e=>{window.__playErr=String(e)});}catch(e){window.__playErr=String(e)}
return {found:true, src:v.currentSrc.slice(0,120)};"""
VIDEO_STATE = """const vs=[...document.querySelectorAll('video')]; const v=vs.find(x=>x.currentSrc)||vs[vs.length-1]; if(!v) return {found:false};
const q=v.getVideoPlaybackQuality?v.getVideoPlaybackQuality():{};
return {found:true, currentTime:v.currentTime, paused:v.paused, readyState:v.readyState, networkState:v.networkState,
 currentSrc:v.currentSrc.slice(0,200), error:v.error?{code:v.error.code,message:v.error.message}:null,
 width:v.videoWidth, height:v.videoHeight, totalFrames:q.totalVideoFrames, droppedFrames:q.droppedVideoFrames,
 playErr:window.__playErr};"""
PLAY_CLICK = """const e=document.querySelector('.mw-tmh-play,.vjs-big-play-button,.ytp-large-play-button,button[aria-label*=Play i],[class*=play i][role=button]');
if(!e) return null; e.click(); return e.outerHTML.slice(0,160);"""
DOM_DUMP = """const v=document.querySelector('video');
return {video:v?v.outerHTML.slice(0,400):null, buttons:[...document.querySelectorAll('button,[role=button]')].map(e=>e.outerHTML.slice(0,100)).filter(h=>/play/i.test(h)).slice(0,6)};"""
CODEC_JS = """const t={VP9:'video/webm; codecs="vp9"',AV1_webm:'video/webm; codecs="av01.0.05M.08"',AV1_mp4:'video/mp4; codecs="av01.0.05M.08"',
VP8:'video/webm; codecs="vp8"',Opus:'audio/webm; codecs="opus"',Vorbis:'audio/webm; codecs="vorbis"',
H264:'video/mp4; codecs="avc1.42E01E"',AAC:'audio/mp4; codecs="mp4a.40.2"',MP3:'audio/mpeg'};
const v=document.createElement('video'),r={};
for(const k in t){r[k]={type:t[k],mse:window.MediaSource?MediaSource.isTypeSupported(t[k]):null,canPlayType:v.canPlayType(t[k])||'(empty)'}}
r._mediaSource=!!window.MediaSource; r._webgl=(()=>{try{return !!document.createElement('canvas').getContext('webgl')}catch(e){return false}})();
return r;"""
WASM_JS = """const cb=arguments[arguments.length-1];
const b=new Uint8Array([0,97,115,109,1,0,0,0,1,7,1,96,2,127,127,1,127,3,2,1,0,7,7,1,3,97,100,100,0,0,10,9,1,7,0,32,0,32,1,106,11]);
if(typeof WebAssembly==='undefined'){cb({error:'no WebAssembly'});return;}
WebAssembly.instantiate(b).then(r=>cb({sum:r.instance.exports.add(2,3)}),e=>cb({error:String(e)}));"""


def action(m, name, r, base):
    """Extra steps after the plain load. Returns a dict that goes into the result."""
    a = {}
    if name == "tor":
        t = (r["info"].get("text") or "")
        a["congratulations"] = "congratulations" in t.lower()
    elif name == "wait8":
        time.sleep(8)
        a["tiles"] = m.script("return document.querySelectorAll('img.leaflet-tile, .leaflet-tile').length")
    elif name in ("wiki-search", "ddg-search"):
        old = m.cmd("WebDriver:GetCurrentURL").get("value")
        q = "onion routing"
        # real typing: find the box, send keys, press Enter (works for form-less JS search boxes too)
        ok = False
        try:
            el = None
            # most specific selector first: Wikipedia's donation banner has an earlier text input in the DOM
            for sel in ("input[name=search]", "input[name=q]", "input[type=search]", "[role=combobox]", "[role=searchbox]", "textarea",
                        "input:not([type]):not([aria-hidden])", "input[type=text]"):
                try: el = m.cmd("WebDriver:FindElement", {"using": "css selector", "value": sel})["value"]; break
                except MarionetteError: continue
            if el is None: raise MarionetteError("no search box found")
            eid = list(el.values())[0]
            m.cmd("WebDriver:ElementClick", {"id": eid})
            m.cmd("WebDriver:ElementSendKeys", {"id": eid, "text": q + "\ue007"})
            ok = True
        except Exception as e:
            a["form_error"] = str(e)[:200]
            a["inputs"] = m.script("return [...document.querySelectorAll('input:not([type=hidden]):not([type=checkbox]),textarea,[contenteditable],[role=combobox],[role=searchbox]')].slice(0,12).map(e=>e.outerHTML.slice(0,160))")
        a["form_found"] = ok
        if ok:
            u = wait_nav(m, old)
            a["after_url"] = u
            a["after"] = info(m)
            m.shot(base + "-after.png")
    elif name == "wiki-click":
        old = m.cmd("WebDriver:GetCurrentURL").get("value")
        href = m.script("const l=[...document.querySelectorAll('#mw-content-text p a')].find(x=>{const u=new URL(x.href);"
                        "return u.pathname.startsWith('/wiki/')&&!u.pathname.includes(':')&&u.hash===''});"
                        "if(!l) return null; const h=l.href; l.click(); return h;")
        a["clicked"] = href
        if not href:
            a["dbg"] = m.script("const c=document.querySelector('#mw-content-text'),o=document.querySelector('.mw-parser-output');"
                                "return {content:!!c, out:!!o, outP:o?o.querySelectorAll(':scope > p').length:-1, allP:document.querySelectorAll('#mw-content-text p').length,"
                                "links:[...document.querySelectorAll('#mw-content-text p a')].slice(0,5).map(x=>x.getAttribute('href'))}")
        if href:
            u = wait_nav(m, old)
            a["after_url"] = u
            a["after"] = info(m)
            m.shot(base + "-after.png")
    elif name in ("video", "video-direct"):
        if SKIP_VIDEO: return a
        if name == "video-direct":
            u = m.script("const l=document.querySelector('.fullMedia a'); return l?l.href:null")
            a["media_url"] = u
            if not u: return a
            m.cmd("WebDriver:Navigate", {"url": u})
            a["media_doc"] = info(m)
        a["consent_click"] = m.script("const b=document.querySelector('button[aria-label*=\"Reject all\" i]'); if(!b) return null; b.click(); return true;")
        if a["consent_click"]: time.sleep(3)
        a["start"] = m.script(VIDEO_START)
        if not a["start"].get("src"):
            # no source yet: players like Commons' load it on the play button
            a["clicked_play"] = m.script(PLAY_CLICK)
            time.sleep(6)
            a["start"] = m.script(VIDEO_START)
            if not a["start"].get("src"): a["dom"] = m.script(DOM_DUMP)
        time.sleep(15)
        a["state"] = m.script(VIDEO_STATE)
        m.shot(base + "-playing.png")
    return a


def main():
    os.makedirs(OUT, exist_ok=True)
    report = {"started": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "sites": [], "unmapped": [], "errors": []}
    m = Marionette()
    report["hello"] = m.hello
    report["session"] = m.cmd("WebDriver:NewSession", {"capabilities": {"alwaysMatch": {"acceptInsecureCerts": False}}}).get("capabilities", {})
    m.cmd("WebDriver:SetTimeouts", {"pageLoad": 90000, "script": 60000})
    try: m.cmd("WebDriver:SetWindowRect", {"width": 1280, "height": 900})
    except Exception as e: report["errors"].append("SetWindowRect: %s" % e)

    if DNS_CHECK:
        try: report["dns_check"] = dns_check(m, DNS_CHECK)
        except Exception as e: report["dns_check"] = {"ok": False, "mismatches": ["dns check failed: %s: %s" % (type(e).__name__, str(e)[:300])]}
        d = report["dns_check"]
        print("dns-check: %s, %d prefs expected, %d mismatches" % ("ok" if d.get("ok") else "FAIL", d.get("expected", 0), len(d.get("mismatches", []))))
        for x in d.get("mismatches", [])[:40]: print("  " + x)
    # about:blank checks: WebAssembly and codecs
    m.cmd("WebDriver:Navigate", {"url": "about:blank"})
    try: report["wasm"] = m.ascript(WASM_JS)
    except Exception as e: report["wasm"] = {"error": str(e)[:300]}
    try: report["codecs"] = m.script(CODEC_JS)
    except Exception as e: report["codecs"] = {"error": str(e)[:300]}
    new, rss, pss = scan_procs()
    global peak_rss, peak_pss
    peak_rss = max(peak_rss, rss)
    peak_pss = max(peak_pss, pss)
    report["procs_at_start"] = [{"pid": p, "role": r_, "mapped": mp} for p, r_, mp in new]

    sites = SITES
    if SITES_FILE:
        sites, extra = [], {}
        for line in open(SITES_FILE, encoding="utf-8"):
            if not line.strip() or line.startswith("#"): continue
            f = line.rstrip("\n").split("\t") + [""] * 5
            kind = "onion-http" if f[1].startswith("http:") else "onion-https"
            if ".onion" not in f[1]: kind = "clearnet"
            sites.append((f[0], f[1], kind, ""))
            extra[f[0]] = {"category": f[2], "flaky_upstream": f[3] == "flaky", "proof_url": f[4]}
        report["sites_file"] = SITES_FILE
    for idx, (name, url, kind, act) in enumerate(sites):
        if ONLY and name not in ONLY: continue
        base = "%s/%02d-%s" % (OUT, idx, name)
        r = {"name": name, "url": url, "kind": kind}
        if SITES_FILE: r.update(extra.get(name, {}))
        if kind.startswith("onion"): r["onion_v3_checksum_ok"] = onion_v3_ok(url)
        t0 = time.time()
        try:
            m.cmd("WebDriver:Navigate", {"url": url})
        except MarionetteError as e:
            r["nav_error"] = str(e)
        except Exception as e:
            r["nav_error"] = "%s: %s" % (type(e).__name__, e)
            r["crashed_or_lost"] = True
        r["load_seconds"] = round(time.time() - t0, 1)
        time.sleep(1)
        r["info"] = info(m)
        if kind.startswith("onion") and (r["info"].get("docURI") or "").startswith("about:neterror"):
            # onion descriptors are sometimes not found on the first try: wait and retry once
            r["first_error"] = r["info"]["docURI"][:100]
            time.sleep(20)
            try: m.cmd("WebDriver:Navigate", {"url": url}); r.pop("nav_error", None)
            except MarionetteError as e: r["nav_error"] = str(e)
            r["retried"] = True
            r["info"] = info(m)
        try: m.shot(base + ".png")
        except Exception as e: r["shot_error"] = str(e)[:200]
        try: r["action"] = action(m, act, r, base)
        except Exception as e: r["action_error"] = "%s: %s" % (type(e).__name__, str(e)[:300])
        new, rss, pss = scan_procs()
        peak_rss = max(peak_rss, rss)
        peak_pss = max(peak_pss, pss)
        r["pss_kb"] = pss
        r["pss_by_proc_mb"] = {"%d(%s)" % (p, procs.get(p, {}).get("role", "?")): k // 1024 for p, k in last_per}
        r["new_procs"] = [{"pid": p, "role": r_, "mapped": mp} for p, r_, mp in new]
        r["rss_kb"] = rss
        for p, r_, mp in new:
            if not mp: report["unmapped"].append("%d(%s) after %s" % (p, r_, name))
        r["class"], r["cause"] = classify(r)
        if r["class"] != "ok" and kind != "clearnet" or r["class"] in ("network-error", "nav-error", "timeout"):
            r["curl"] = curl_diag(url)
            r["socks_reason"] = socks_reason(r["curl"])
        report["sites"].append(r)
        print("%-24s %-14s %5.1fs %s | %s%s" % (name, r["class"], r["load_seconds"], r["info"].get("title", "")[:40],
              r["cause"][:100], (" | " + r["socks_reason"]) if r.get("socks_reason") else ""), flush=True)
        json.dump(report, open(OUT + "/report.json", "w"), indent=1)

    report["peak_rss_kb"] = peak_rss
    report["peak_pss_kb"] = peak_pss
    try:
        m.cmd("Marionette:Quit", {"flags": ["eAttemptQuit"]})
    except Exception as e:
        report["quit"] = "%s: %s" % (type(e).__name__, str(e)[:200])
    ct = [s for s in report["sites"] if s["name"] == "check-tor"]
    report["check_tor_ok"] = bool(ct[0].get("action", {}).get("congratulations")) if ct else None
    json.dump(report, open(OUT + "/report.json", "w"), indent=1)
    by = {}
    for x in report["sites"]: by.setdefault(x["class"], []).append(x)
    print("summary: %d sites; %s" % (len(report["sites"]), ", ".join("%s %d" % (k, len(v)) for k, v in sorted(by.items()))))
    for k in ("http", "https"):
        xs = [x for x in report["sites"] if x["kind"] == "onion-" + k]
        if xs: print("  onion %s: %d of %d ok" % (k, sum(x["class"] == "ok" for x in xs), len(xs)))
    print("peak RSS sum %d MB (shared pages counted per process), peak PSS sum %d MB, unmapped %s, check-tor %s" % (peak_rss // 1024, peak_pss // 1024, report["unmapped"] or "none", report["check_tor_ok"]))


try:
    main()
except Exception as e:
    print("DRIVER FATAL: %s: %s" % (type(e).__name__, e), file=sys.stderr)
    sys.exit(3)
