# SPDX-License-Identifier: MIT
import re,sys
def bodies(path):
    src=open(path).read().split('\n')
    starts=[]
    for i,l in enumerate(src):
        m=re.match(r"(let rec|let|and) (?:rec )?([a-z_][A-Za-z0-9_']*)",l)
        if m or re.match(r"(let|and|type|module|open|exception) ",l): starts.append((i,m.group(2) if m else None))
    out={}
    for k,(i,n) in enumerate(starts):
        j=starts[k+1][0] if k+1<len(starts) else len(src)
        b=src[i:j]
        # comments at the left margin at the end belong to what follows
        t=len(b)
        for p in range(1,len(b)):
            if b[p].startswith('(*'): t=p; break
        b=b[:t]
        while b and not b[-1].strip(): b.pop()
        if n and n not in out: out[n]=(i+1,b)
    return out
if __name__=='__main__':
    B=bodies(sys.argv[1])
    for n in sys.argv[2:]:
        print('\n'.join(B[n][1]))
