import sys, struct, bisect, pickle
from elftools.elf.elffile import ELFFile
from capstone import *
from capstone.arm import *
path=sys.argv[1]
data=open(path,'rb').read()
f=ELFFile(open(path,'rb'))
sec={s.name:s for s in f.iter_sections()}
def va2off(va):
    for s in f.iter_sections():
        a=s['sh_addr']
        if a and a<=va<a+s['sh_size'] and s['sh_type']!='SHT_NOBITS': return s['sh_offset']+va-a
    return None
def cstr(va):
    o=va2off(va)
    if o is None: return None
    e=data.find(b'\0',o)
    try: return data[o:e].decode()
    except: return None
# function starts from .ARM.exidx (prel31)
ex=sec['.ARM.exidx']; exa=ex['sh_addr']; exd=data[ex['sh_offset']:ex['sh_offset']+ex['sh_size']]
starts=set()
for i in range(0,len(exd),8):
    w=struct.unpack_from('<I',exd,i)[0]
    off=w&0x7fffffff
    if off&0x40000000: off-=0x80000000
    starts.add((exa+i+off)&0xffffffff)
dyn={}
for s in sec['.dynsym'].iter_symbols():
    if s.name and s['st_value']: dyn[s['st_value']&~1]=s.name
starts|=set(dyn)
starts=sorted(starts)
# PLT names via .rel.plt
plt={}
relplt=sec['.rel.plt']; dsym=sec['.dynsym']
pltsec=sec['.plt']
for i,r in enumerate(relplt.iter_relocations()):
    name=dsym.get_symbol(r['r_info_sym']).name
    plt[pltsec['sh_addr']+20+i*12]=name   # ARM PLT: 20-byte header, 12-byte entries
t=sec['.text']; ta=t['sh_addr']; td=data[t['sh_offset']:t['sh_offset']+t['sh_size']]
md=Cs(CS_ARCH_ARM,CS_MODE_ARM); md.detail=True; md.skipdata=True
insns=[]
for ins in md.disasm(td,ta):
    insns.append((ins.address,ins.size,ins.mnemonic,ins.op_str,bytes(ins.bytes)))
pickle.dump({'insns':insns,'starts':starts,'dyn':dyn,'plt':plt},open(sys.argv[2],'wb'))
print(len(insns),'insns',len(starts),'functions',len(plt),'plt')
