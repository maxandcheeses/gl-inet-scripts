import marshal,dis,sys,types
co=marshal.loads(open(sys.argv[1],'rb').read()[16:])
want=set(sys.argv[2:])
def walk(c,path=''):
    for k in c.co_consts:
        if isinstance(k,types.CodeType):
            p=path+'.'+k.co_name
            if any(w in k.co_name for w in want): print('=====',p); dis.dis(k,depth=0)
            walk(k,p)
walk(co)
