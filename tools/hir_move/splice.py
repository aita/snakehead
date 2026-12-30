# SPDX-License-Identifier: MIT
from gen import *
F=D+'hir_check.ml'
new=build(); cur=open(F).read(); m='(* -- end of the shims *)\n'
open(F,'w').write(new[:new.index(m)]+cur[cur.index(m):]); open(S+'direct.ml','w').write(new)
