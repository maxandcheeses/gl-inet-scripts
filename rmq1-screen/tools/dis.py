import sys, pickle, re, bisect
P=pickle.load(open(sys.argv[1],'rb')); I=P['insns']; dyn=P['dyn']; plt=P['plt']; starts=P['starts']
refs=dict(pickle.load(open(sys.argv[2],'rb')))
strs=pickle.load(open(sys.argv[2]+'.strs','rb')); rs={a:s for s,l in strs.items() for a in l}
lo,hi=int(sys.argv[3],16),int(sys.argv[4],16)
addrs=[x[0] for x in I]
for a,sz,mn,op,b in I[bisect.bisect_left(addrs,lo):bisect.bisect_left(addrs,hi)]:
    note=''
    if a in dyn or a in set(starts): note+='   <<< FUNC %s'%dyn.get(a,'')
    m=re.match(r'#(0x[0-9a-f]+)$',op)
    if mn in('bl','blx','b') and m:
        t=int(m.group(1),16); note+='  -> '+(dyn.get(t) or plt.get(t) or hex(t))
    if a in rs: note+='  "%s"'%rs[a][:60]
    elif a in refs: note+='  [&%#x]'%refs[a]
    print('%#07x  %-6s %-30s%s'%(a,mn,op,note))
