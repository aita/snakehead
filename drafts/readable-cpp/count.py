import re,glob,sys,collections
G="$S/integ39/tests/golden/"
files=[f for f in glob.glob(G+"*.cpp") if not f.endswith("_main.cpp")]
hdrs=glob.glob(G+"*.cppm")
C=collections.Counter(); CH=collections.Counter(); PRE=collections.Counter()
red=collections.Counter()
ROOT=re.compile(r'^snakehead::shadow::root(_moved)?<(\d+)>\(snk_roots_, (.*)\);$')
def classify(lines):
    out=[]; i=0; n=len(lines)
    state=None
    while i<n:
        s=lines[i].strip(); i+=1
        if state:
            out.append((state,s))
            if s.endswith(';') or (state=='class:trace_fields' and s=='}'): state=None
            continue
        if not s: k='blank'
        elif s.startswith('//'):
            k='comment:line' if re.match(r'// L\d+:',s) else 'comment:other'
        elif ROOT.match(s): k='gc:root store'
        elif s.startswith('snakehead::shadow::unroot<'): k='gc:unroot'
        elif s.startswith('snakehead::shadow::safe_point'): k='gc:safe_point'
        elif s.startswith('snakehead::shadow::'): k='gc:other shadow'
        elif s.startswith('SNK_ROOTS('):
            k='gc:SNK_ROOTS'
            if not s.endswith(';'): state='gc:SNK_ROOTS'
        elif s.startswith('SNK_CHECK('): k='exc:SNK_CHECK'
        elif s.startswith('SNK_PASS'): k='exc:SNK_PASS'
        elif s.startswith('SNK_SAFEPOINT('): k='exc:SNK_SAFEPOINT'
        elif s.startswith('SNK_REQUIRE('):
            k='exc:SNK_REQUIRE(code)'
            if not s.endswith(';'): state=k
        elif s.startswith('SNK_RAISE('):
            k='code'
            if not s.endswith(';'): state=k
        elif s.startswith('static constexpr snakehead::Function fn_'): k='frame:fn_'
        elif re.match(r'SNK_(LIB_)?FRAME\(',s): k='frame:SNK_FRAME'
        elif re.match(r'SNK_ENTER(_POLL)?\(',s): k='frame:SNK_ENTER'
        elif re.search(r'::trace_fields\(snakehead::Tracer& t\) const$',s) or s=='void trace_fields(snakehead::Tracer& t) const;': 
            k='class:trace_fields'
            if not s.endswith(';'): state=k
        elif re.match(r'(const|static const) snakehead::(GcType|Descriptor) ',s):
            k='class:gc_type/descriptor'
            if not s.endswith(';'): state=k
        elif re.match(r'^[{}]$|^\};?$|^\}\)*;$|^\} else \{$',s): k='brace'
        else: k='code'
        out.append((k,s))
    return out
funcs=0
for fs,tag in ((files,'impl'),(hdrs,'cppm')):
  for f in fs:
    L=open(f).read().split('\n')
    cl=classify(L)
    last={}
    prevk=None
    for k,s in cl:
        C[tag,k]+=1; CH[tag,k]+=len(s); PRE[tag,k]+=s.count('snakehead::')*11
        if tag=='impl':
            if k=='frame:fn_': last={}; funcs+=1
            m=ROOT.match(s)
            if m and not m.group(1):
                slot,x=m.group(2),m.group(3)
                red['root stores']+=1
                if re.fullmatch(r'\w+',x):
                    if last.get(slot)==x: red['same slot, same name, no textual assignment between']+=1
                    last[slot]=x
            elif s.startswith('snakehead::shadow::unroot<'):
                sl=re.match(r'snakehead::shadow::unroot<(\d+)>',s).group(1)
                if prevk and prevk[0]=='gc:root store' and ROOT.match(prevk[1]).group(2)==sl: red['root directly followed by unroot of same slot']+=1
                last.pop(sl,None)
            else:
                for sl,x in list(last.items()):
                    if re.search(r'(?<![\w.>])'+re.escape(x)+r'\s*(=(?!=)|[-+*/%|&^]=|<<=|>>=|\+\+|--)',s) or re.search(r'&'+re.escape(x)+r'\b',s) or re.search(r'[\w>*&] '+re.escape(x)+r'( =|;|\{|\()',s) or 'snk_h_next' in s or '.item' in s or 'item_' in s:
                        del last[sl]
            prevk=(k,s)
for tag in ('impl','cppm'):
    tot=sum(v for (t,k),v in C.items() if t==tag); totc=sum(v for (t,k),v in CH.items() if t==tag)
    sub=sum(v for (t,k),v in C.items() if t==tag and k not in('blank','brace') and not k.startswith('comment'))
    print(f"== {tag}: {tot} lines, {totc} chars; lines not blank/brace/comment: {sub}")
    grp=collections.Counter(); grpc=collections.Counter()
    for (t,k),v in sorted(C.items(), key=lambda kv:-kv[1]):
        if t!=tag: continue
        print(f"  {k:28s} lines {v:7d} {100*v/tot:5.1f}% of all, {100*v/sub:5.1f}% of sub | chars {100*CH[t,k]/totc:5.1f}% | prefix chars {100*PRE[t,k]/totc:5.1f}%")
        grp[k.split(':')[0]]+=v; grpc[k.split(':')[0]]+=CH[t,k]
    print("  groups(lines% of sub / chars% of all):",{g:(round(100*v/sub,1),round(100*grpc[g]/totc,1)) for g,v in grp.items()})
    print("  prefix total % chars:",round(100*sum(v for (t,k),v in PRE.items() if t==tag)/totc,1))
print(red, "functions with fn_:",funcs)
