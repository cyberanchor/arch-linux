#!/usr/bin/env python3
"""Minimal HTTP CONNECT proxy that forwards every connection through a SOCKS5 proxy (Tor) with remote DNS.
For tools that only speak HTTP proxies (Mercurial). usage: tor-http-bridge.py [listen_port=8118] [socks_host:port=127.0.0.1:9050]
Each client connection gets its own SOCKS username, so Tor uses a separate circuit per connection. Listens on 127.0.0.1 only."""
import asyncio, os, sys

LISTEN = int(sys.argv[1]) if len(sys.argv) > 1 else 8118
SH, _, SP = (sys.argv[2] if len(sys.argv) > 2 else "127.0.0.1:9050").partition(":")
SP = int(SP)

async def pipe(r, w):
    try:
        while (d := await r.read(65536)):
            w.write(d); await w.drain()
    except Exception:
        pass
    finally:
        try: w.close()
        except Exception: pass

async def socks_connect(host, port):
    r, w = await asyncio.open_connection(SH, SP)
    user = b"hg-" + os.urandom(6).hex().encode()
    w.write(b"\x05\x01\x02"); await w.drain()
    if await r.readexactly(2) != b"\x05\x02": raise OSError("socks auth method refused")
    w.write(b"\x01" + bytes([len(user)]) + user + b"\x01x"); await w.drain()
    if (await r.readexactly(2))[1] != 0: raise OSError("socks auth failed")
    h = host.encode()
    w.write(b"\x05\x01\x00\x03" + bytes([len(h)]) + h + port.to_bytes(2, "big")); await w.drain()
    rep = await r.readexactly(4)
    if rep[1] != 0: raise OSError("socks connect failed rep=%d" % rep[1])
    n = {1: 4, 4: 16}.get(rep[3])
    if n is None: n = (await r.readexactly(1))[0]
    await r.readexactly(n + 2)
    return r, w

async def handle(cr, cw):
    try:
        line = (await cr.readline()).decode("latin1").split()
        while (await cr.readline()) not in (b"\r\n", b"\n", b""): pass
        if len(line) < 2 or line[0] != "CONNECT":
            cw.write(b"HTTP/1.1 405 Only CONNECT\r\n\r\n"); await cw.drain(); cw.close(); return
        host, _, port = line[1].rpartition(":")
        r, w = await socks_connect(host, int(port))
        cw.write(b"HTTP/1.1 200 Connection established\r\n\r\n"); await cw.drain()
        await asyncio.gather(pipe(cr, w), pipe(r, cw))
    except Exception as e:
        try: cw.write(b"HTTP/1.1 502 Bad Gateway\r\n\r\n"); await cw.drain()
        except Exception: pass
        print("bridge:", e, file=sys.stderr)
    finally:
        try: cw.close()
        except Exception: pass

async def main():
    s = await asyncio.start_server(handle, "127.0.0.1", LISTEN)
    async with s: await s.serve_forever()
asyncio.run(main())
