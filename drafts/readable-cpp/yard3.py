import re,glob,os,sys,collections
import conv
src=open('count.py').read(); ns={}
exec(src[:src.index('funcs=0')],ns)
classify=ns['classify']; G=ns['G']
T=collections.Counter()
def is_code(k): return k=='code' or k.startswith('exc:SNK_REQUIRE')
def is_line(k): return k not in('blank','brace') and not k.startswith('comment')
for mp in glob.glob(G+'*.snkmap'):
    cur=None; recs={}; fns={}
    for l in open(mp):
        p=l.rstrip('\n').split(' ',2)
        if p[0]=='file': cur=p[1]; recs[cur]=[]; fns[cur]=[]
        elif p[0]=='f': a=l.split(); fns[cur].append((int(a[1]),int(a[2])))
        elif p[0].isdigit() and cur: recs[cur].append((int(p[0]),int(p[1])))
    for f in recs:
        if not f.endswith('.impl.cpp') or not os.path.exists(G+f) or not fns[f]: continue
        cl=classify(open(G+f).read().split('\n'))
        for (a,b) in fns[f]:
            rs=sorted(r for r in recs[f] if a<=r[0]<=b)
            if not rs: continue
            T['functions']+=1
            pys=[r[1] for r in rs]
            if all(x<=y for x,y in zip(pys,pys[1:])): T['functions in source order']+=1
            blocks=[]
            for i,(c,py) in enumerate(rs):
                e=rs[i+1][0] if i+1<len(rs) else b+1
                seg=cl[c-1:e-1]
                t=sum(1 for k,s in seg if is_line(k)); m=sum(1 for k,s in seg if is_code(k))
                nm=any(re.search(r'snk_h_\w+_\d+_\d+|snk_held_\d+',s) for k,s in seg)
                j=0; fit=0; prevlen=None; run=0
                for k,x in seg+[('code','')]:
                    if not is_line(k): continue
                    if is_code(k):
                        if run:
                            if prevlen is not None and prevlen+2+run-1<=100: fit+=1
                            j+=1
                        run=0; prevlen=len(conv.short(x))+8
                    else:
                        if k=='gc:root store': run+=len(x)-len('snakehead::shadow::root<>(snk_roots_, );')+len('SNK_KEEP(, ); ')
                        elif k=='gc:unroot': run+=4
                        elif k=='gc:safe_point': run+=(0 if run and 'CHECK' in lastk else 12) if x=='snakehead::shadow::safe_point();' else len(conv.short(x))-10
                        elif k=='gc:SNK_ROOTS': run+=len(conv.short(x))
                        elif k.startswith('frame'): run+=0 if k!='frame:fn_' else 200
                        else: run+=len(x)+1
                        lastk=k
                T['cpp lines joined']+=max(m,1)+j; T['stmt <=2 lines joined']+=(max(m,1)+j)<=2
                T['cpp lines fit']+=max(m,1)+j-fit; T['stmt <=2 lines fit']+=(max(m,1)+j-fit)<=2
                T['groups']+=j; T['groups that fit on the line']+=fit
                blocks.append((t,max(m,1),nm,max(m,1)+j,max(m,1)+j-fit))
            head=cl[a-1:rs[0][0]-1]
            T['head lines today']+=sum(1 for k,s in head if is_line(k)); T['head lines margin']+=sum(1 for k,s in head if is_code(k))+1
            for t,m,nm,jn,ft in blocks:
                T['statements']+=1; T['cpp lines today']+=t; T['cpp lines margin']+=m
                T['stmt <=2 lines today']+=t<=2; T['stmt <=2 lines margin']+=m<=2
                T['stmt with a generated name']+=nm
            for k in (3,5):
                for i in range(0,len(blocks)-k+1):
                    w=blocks[i:i+k]; ordered=all(x<=y for x,y in zip(pys[i:i+k],pys[i+1:i+k]))
                    T[f'windows of {k}']+=1
                    T[f'window {k} ok today']+=ordered and sum(x[0] for x in w)<=2*k and not any(x[2] for x in w)
                    T[f'window {k} ok today (size only)']+=sum(x[0] for x in w)<=2*k
                    T[f'window {k} ok code only']+=ordered and sum(x[1] for x in w)<=2*k
                    T[f'window {k} ok joined below']+=ordered and sum(x[3] for x in w)<=2*k
                    T[f'window {k} ok same line if it fits']+=ordered and sum(x[4] for x in w)<=2*k
for k,v in T.items(): print(f"{k:36s} {v}")
s=T['statements']
print("C++ lines per Python statement: today %.2f, margin %.2f"%(T['cpp lines today']/s,T['cpp lines margin']/s))
