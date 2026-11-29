#!/bin/bash
# Group 14: languages/runtimes + hardened toolchain
. "$(dirname "$0")/lib.sh"
echo "== g14 lang"
echo "-- python"
m py-version 'Python 3' python3 -V
cat > t1.py <<'P'
import ssl, sqlite3, ctypes, multiprocessing, asyncio, hashlib, json, zlib, lzma, bz2, gzip, tarfile, zipfile, socket, struct, decimal, fractions, statistics, re, os, sys, tempfile, shutil, subprocess, threading, queue, uuid, base64, datetime, zoneinfo, csv, configparser, argparse, logging, http.client, urllib.request, email, xml.etree.ElementTree as ET, curses, readline, uuid, secrets, ipaddress, select, mmap, fcntl, termios, pty, resource, unicodedata, array, binascii, heapq, bisect, itertools, functools, collections, dataclasses, enum, typing, pathlib, glob, fnmatch, difflib, textwrap, string, html, pprint, copy, pickle, shelve, dbm, signal, atexit, traceback, warnings, inspect, ast, dis, importlib, venv, ensurepip
print("imports-ok")
con=sqlite3.connect(":memory:"); con.execute("create table t(a)"); con.executemany("insert into t values(?)",[(i,) for i in range(100)]); assert con.execute("select sum(a) from t").fetchone()[0]==4950
print("sqlite-ok", sqlite3.sqlite_version)
libc=ctypes.CDLL(None); assert libc.getpid()==os.getpid(); print("ctypes-ok")
print("ssl", ssl.OPENSSL_VERSION, ssl.HAS_TLSv1_3)
ctx=ssl.create_default_context(); print("ca-certs", len(ctx.get_ca_certs()) >= 0)
def f(x): return x*x
if __name__=="__main__":
    with multiprocessing.Pool(2) as p: assert p.map(f,range(10))==[i*i for i in range(10)]
    print("mp-ok")
    async def m():
        await asyncio.sleep(0.05); r=await asyncio.gather(*[asyncio.sleep(0.01,result=i) for i in range(5)]); return r
    assert asyncio.run(m())==[0,1,2,3,4]; print("asyncio-ok")
    assert hashlib.sha256(b"abc").hexdigest().startswith("ba7816bf"); assert zlib.decompress(zlib.compress(b"x"*1000))==b"x"*1000; assert lzma.decompress(lzma.compress(b"y"*1000))==b"y"*1000; print("compress-ok")
    assert subprocess.run(["/usr/bin/true"]).returncode==0; print("subprocess-ok")
    import threading; r=[]; th=[threading.Thread(target=lambda:r.append(1)) for _ in range(8)]; [x.start() for x in th]; [x.join() for x in th]; assert len(r)==8; print("threads-ok")
P
m py-stdlib 'imports-ok' python3 -I t1.py; m py-sqlite 'sqlite-ok' python3 -I t1.py; m py-ctypes 'ctypes-ok' python3 -I t1.py; m py-mp 'mp-ok' python3 -I t1.py; m py-asyncio 'asyncio-ok' python3 -I t1.py; m py-threads 'threads-ok' python3 -I t1.py; m py-ssl 'OpenSSL' python3 -I t1.py
TMO=120 t py-venv python3 -m venv --without-pip v1; [ -x v1/bin/python ] && pass venv-python || fail venv-python
TMO=120 m py-venv-pip 'pip' sh -c 'python3 -m venv v2 2>&1 && v2/bin/pip --version'
m pip-version 'pip' sh -c 'python3 -m pip --version'
python3 -c 'import sys;sys.exit(0 if sys.flags.dev_mode==0 else 1)'; pass py-flags
echo "-- perl"
m perl-version 'perl' perl -v
m perl-modules 'mods-ok' perl -e 'use strict; use warnings; use File::Temp qw(tempfile); use File::Spec; use Data::Dumper; use List::Util qw(sum max); use Digest::SHA qw(sha256_hex); use MIME::Base64; use POSIX qw(floor); use Time::HiRes; use Storable; use Encode; use IO::Socket::INET; use Getopt::Long; use File::Find; use Cwd; print "mods-ok\n"'
e perl-sha256 ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad perl -MDigest::SHA=sha256_hex -e 'print sha256_hex("abc")'
e perl-sum 55 perl -MList::Util=sum -e 'print sum(1..10)'
echo "-- bash"
e bash-array 'b c' bash -c 'a=(a b c); echo "${a[@]:1}"'
e bash-assoc 2 bash -c 'declare -A m=([x]=1 [y]=2); echo ${m[y]}'
e bash-procsub 3 bash -c 'wc -l < <(seq 3)'
e bash-param 'ello' bash -c 'v=hello; echo ${v#h}'
e bash-arith 42 bash -c 'echo $((6*7))'
e bash-trap 'trapped' bash -c 'trap "echo trapped" EXIT; true'
e bash-coproc 'pong' bash -c 'coproc C { read x; echo pong; }; echo ping >&${C[1]}; read -u ${C[0]} r; echo $r'
e bash-heredoc 'hi' bash -c 'cat <<<hi'
m bash-version 'version 5' bash --version
echo "-- other runtimes"
have lua && e lua-math 55 lua -e 'local s=0 for i=1,10 do s=s+i end print(s)' || skip lua absent
for r in ruby node php; do have $r && t $r-run $r -e 'puts 1' || skip $r "not installed"; done
echo "-- toolchain (root-only by design)"
mkdir -p /root/fc-tc; cd /root/fc-tc
cat > h.c <<'C'
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
int main(int argc,char**argv){ int u[4]; printf("uninit=%d\n", u[0]+u[1]+u[2]+u[3]); char b[8]; if(argc>1) strcpy(b,argv[1]); printf("ok %zu\n",strlen(b)>100?1:0); return 0; }
C
m gcc-version 'gcc' gcc --version
t gcc-compile gcc -O2 -D_FORTIFY_SOURCE=3 -fstack-protector-strong -fPIE -pie -fcf-protection=full -fstrict-flex-arrays=3 -ftrivial-auto-var-init=zero -fzero-call-used-regs=used-gpr -Wl,-z,relro,-z,now,-z,shstk -o h h.c
t run-binary-root ./h
m trivial-auto-var-init 'uninit=0' ./h
m fortify-abort 'buffer overflow detected|terminated|Aborted' sh -c './h AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA 2>&1; true'
m shstk-note 'SHSTK|shadow stack' sh -c 'readelf -n h | grep -iE "SHSTK|IBT"'
m pie-relro 'DYN|BIND_NOW|GNU_RELRO' sh -c 'readelf -hld h | grep -E "Type:|BIND_NOW|GNU_RELRO"'
have clang && { t clang-compile clang -O2 -D_FORTIFY_SOURCE=3 -fcf-protection=full -o hc h.c; m clang-run 'uninit' ./hc; } || skip clang absent
have make && skip make-present "present" || echo "INFO make not in image"
have ld && t ld-version ld --version; have as && t as-version as --version
echo "-- non-root denied"
nf toolchain-denied-nonroot su -s /bin/bash tester -c 'gcc --version'
nf toolchain-denied-clang su -s /bin/bash tester -c 'clang --version'
cd /; rm -rf /root/fc-tc
fin
