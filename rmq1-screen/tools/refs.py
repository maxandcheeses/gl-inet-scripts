import sys, struct, pickle, re, bisect
from elftools.elf.elffile import ELFFile
path=sys.argv[1]; data=open(path,'rb').read(); f=ELFFile(open(path,'rb'))
P=pickle.load(open(sys.argv[2],'rb')); insns=P['insns']
def va2off(va):
    for s in f.iter_sections():
        a=s['sh_addr']
        if a and a<=va<a+s['sh_size'] and s['sh_type']!='SHT_NOBITS': return s['sh_offset']+va-a
def word(va): o=va2off(va); return struct.unpack_from('<I',data,o)[0] if o is not None else None
def cstr(va):
    o=va2off(va)
    if o is None: return None
    e=data.find(b'\0',o,o+300)
    if e<0: return None
    try: s=data[o:e].decode()
    except: return None
    return s if s and all(31<ord(c)<0x10000 for c in s) else None
lit={}   # reg -> (value, idx)
refs=[]  # (addr, target)
for i,(a,sz,mn,op,b) in enumerate(insns):
    m=re.match(r'(r\d+|ip|lr|sb|sl|fp), \[pc, #(-?0x[0-9a-f]+|-?\d+)\]$',op)
    if mn.startswith('ldr') and m:
        imm=int(m.group(2),0); la=a+8+imm; v=word(la)
        if v is not None: lit[m.group(1)]=(v,i)
        continue
    m=re.match(r'(r\d+|ip|lr|sb|sl|fp), pc, (r\d+|ip|lr|sb|sl|fp)$',op)
    if mn=='add' and m and m.group(2) in lit and i-lit[m.group(2)][1]<40:
        refs.append((a,(lit[m.group(2)][0]+a+8)&0xffffffff))
pickle.dump(refs,open(sys.argv[3],'wb'))
strs={}
for a,t in refs:
    s=cstr(t)
    if s: strs.setdefault(s,[]).append(a)
pickle.dump(strs,open(sys.argv[3]+'.strs','wb'))
print(len(refs),'pc-relative refs,',len(strs),'distinct strings referenced')
for k in sorted(strs):
    if re.search(r'cloud|Cloud|^A:home/|ui_screen_home|LAN$|^Remote Access$',k): print(repr(k[:70]),[hex(x) for x in strs[k]][:8])
