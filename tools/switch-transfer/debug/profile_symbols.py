import sys,subprocess,bisect,re,collections
elf,log=sys.argv[1],sys.argv[2]
first=int(sys.argv[3]) if len(sys.argv)>3 else 0
out=subprocess.run(['xcrun','llvm-nm','-n','--defined-only','-C',elf],capture_output=True,text=True).stdout
syms=[]
for l in out.splitlines():
    p=l.split(' ',2)
    if len(p)==3 and p[1] in 'tTwW': syms.append((int(p[0],16),p[2]))
base=syms[0][0] if syms else 0
# module offsets are relative to _start
start=[a for a,n in syms if n=='_start'][0]
addrs=[a for a,_ in syms]
def name(off):
    a=off+start; i=bisect.bisect_right(addrs,a)-1
    return syms[i][1][:90] if i>=0 else hex(off)
agg={}
for n,l in enumerate(open(log)):
    if n<first: continue
    m=re.match(r'profile (\w+): (\d+) samples, (\d+) @(?:, (\d+) waiting)?; pc(.*?); stack(.*?)(?:; waits(.*?))?(?:; guest(.*))?$',l)
    if not m: continue
    t=m.group(1); a=agg.setdefault(t,[0,0,collections.Counter(),collections.Counter(),0,collections.Counter(),collections.Counter()])
    a[0]+=int(m.group(2)); a[1]+=int(m.group(3))
    for k,c in re.findall(r'([0-9a-f]+):(\d+)',m.group(5)): a[2][name(int(k,16))]+=int(c)
    for k,c in re.findall(r'([0-9a-f]+):(\d+)',m.group(6)): a[3][name(int(k,16))]+=int(c)
    a[4]+=int(m.group(4) or 0)
    for k,c in re.findall(r'([0-9a-f]+):(\d+)',m.group(7) or ''): a[5][name(int(k,16))]+=int(c)
    for k,c in re.findall(r'([0-9a-f]+):(\d+)',m.group(8) or ''): a[6][k]+=int(c)
for t,(s,o,pc,st,w,ws,gs) in agg.items():
    print(f'== {t}: {s} samples, outside {100*o/s:.1f}%')
    print(' self:'); [print(f'  {100*c/s:5.1f}% {k}') for k,c in pc.most_common(70)]
    print(' on stack:'); [print(f'  {100*c/s:5.1f}% {k}') for k,c in st.most_common(60)]
    print(f' waiting {100*w/s:.1f}%, on stack:'); [print(f'  {100*c/s:5.1f}% {k}') for k,c in ws.most_common(24)]
    # Game functions (GameCube addresses) under the samples outside the module.
    if gs: print(' translated code, by game function:'); [print(f'  {100*c/s:5.1f}% {k}') for k,c in gs.most_common(40)]
