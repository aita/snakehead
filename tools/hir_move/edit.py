# SPDX-License-Identifier: MIT
import sys
from gen import D
F=D+'hir_check.ml'
def run(edits):
    s=open(F).read(); k=s.index('(* -- end of the shims *)\n')
    a,b=s[:k],s[k:]
    for o,n,*c in edits:
        c=c[0] if c else 1
        if b.count(o)!=c: print('COUNT',b.count(o),'want',c,':',o[:90]); 
        if b.count(o)==0: continue
        b=b.replace(o,n)
    open(F,'w').write(a+b)
