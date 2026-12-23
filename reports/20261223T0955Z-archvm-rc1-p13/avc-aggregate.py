import re,sys,collections
rows=collections.Counter()
for f in sys.argv[1:]:
    for l in open(f):
        m=re.match(r'\s*(\d+)\s+(?:AVC )?avc:\s+denied\s+\{ ([^}]*) \}',l)
        if not m: continue
        n=int(m.group(1)); perm=m.group(2).strip()
        sc=re.search(r'scontext=\S+?:\S+?:(\S+?):s0',l); tc=re.search(r'tcontext=\S+?:\S+?:(\S+?):s0',l); cl=re.search(r'tclass=(\S+)',l); cm=re.search(r'comm="?([^" ]+)',l)
        rows[(perm,sc.group(1) if sc else '?',tc.group(1) if tc else '?',cl.group(1) if cl else '?',cm.group(1) if cm else '?')]+=n
for k,v in sorted(rows.items(),key=lambda x:-x[1]): print(v,*k)
