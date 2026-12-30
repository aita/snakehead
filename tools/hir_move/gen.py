# SPDX-License-Identifier: MIT
"""direct(): the lines of check.ml's functions with the substitutions that a script can do. Shims for what is not ported."""
import re,sys
from extract import bodies
from pathlib import Path
R=str(Path(__file__).resolve().parents[2])+'/'
D=R+'compiler/ocaml/src/semantic/'
T=R+'tools/hir_move/'   # this directory
S=R+'build/hir_move/'   # what interfaces.sh writes
NODES="Constant Attribute Subscript Slice Starred BinOp UnaryOp BoolOp Compare IfExp NamedExpr Call List Tuple Set Dict Lambda JoinedStr FormattedValue YieldFrom Yield Await Expr AssignX AugAssign AnnAssign Assign Return Delete If While For With Raise Assert Pass Break Continue".split()
def direct(l):
    l=re.sub(r'\bA\.ListComp _ \| A\.SetComp _ \| A\.DictComp _ \| A\.GeneratorExp _','U.Comp _',l)
    l=re.sub(r'\bA\.ListComp _ \| A\.SetComp _ \| A\.DictComp _','U.Comp ((`List | `Set | `Dict), _, _)',l)
    l=re.sub(r'\bA\.DictComp _ \| A\.SetComp _','U.Comp ((`Dict | `Set), _, _)',l)
    for a,k in (('ListComp','List'),('SetComp','Set'),('DictComp','Dict'),('GeneratorExp','Gen')):
        l=re.sub(r'\bA\.%s _'%a,'U.Comp (`%s, _, _)'%k,l)
        l=re.sub(r'\bA\.%s \((\w+), (\w+)\)'%a,r'U.Comp (`%s, [ \1 ], \2)'%k,l)
    # a name: a pattern takes any scope, a name made is Made
    l=re.sub(r'\bA\.mk \(A\.Name (\([^()]*\)|"[^"]*"|[\w.\']+)\)',r'U.mk (U.Name (\1, Made))',l)
    l=re.sub(r'\bat \(A\.Name (\([^()]*\)|[\w.\']+)\)',r'at (U.Name (\1, Made))',l)
    l=re.sub(r'\bA\.Name _','U.Name _',l)
    l=re.sub(r'\bA\.Name (\((?:"[^"]*"(?: \| )?)+(?: as \w+)?\)|"[^"]*"|[\w.\']+)',r'U.Name (\1, _)',l)
    i=0
    while True:
        i=l.find('A.Name (',i)
        if i<0: break
        j=i+7; d=0
        while j<len(l):
            d+= (l[j]=='(')-(l[j]==')')
            j+=1
            if d==0: break
        made=re.search(r'(mk|at) \($',l[:i])
        l=l[:i]+'U.Name (%s, %s)'%(l[i+7:j],'Made' if made else '_')+l[j:]
    l=re.sub(r'\bA\.(FunctionDef|ClassDef|Try|Match) _',r'U.\1 _',l); l=re.sub(r'\bA\.Global _','U.Scope _',l)
    l=l.replace("{ A.s;","{ U.s;")
    for n in NODES: l=re.sub(r'\bA\.%s\b'%n,'U.'+n,l)
    l=re.sub(r'\bA\.stmt_desc\b','U.stmt_desc',l)
    l=re.sub(r'\bA\.(expr|stmt|keyword|comprehension|withitem|mk)\b',r'U.\1',l)
    l=re.sub(r'\bA\.(arg|value|s|context_expr|loc|desc) =',r'U.\1 =',l)
    l=re.sub(r'\b(\w+)\.A\.loc\b',r'\1.U.loc',l)
    return l
MODS=(('types','Types'),('narrow','Narrow'),('decl','Decl'),('check','Check'))
def shims(ported,mods=MODS):
    out=[]
    def types(f):
        t=open(S+f+'.mli').read()
        t=re.sub(r'\s+',' ',t)
        return re.findall(r'val (\w+) : (.*?)(?= val | type | module | exception | external |$)',t)
    def split(t):
        d=0;parts=[];cur='';i=0
        while i<len(t):
            c=t[i]
            if c in '([<{': d+=1
            if c in ')]>}' and t[i-1]!='-': d-=1
            if d==0 and t[i:i+2]=='->': parts.append(cur.strip());cur='';i+=2;continue
            cur+=c;i+=1
        return parts+[cur.strip()]
    conv={'expr':'Uhir.to_ast','stmt':'Uhir.to_stmt','keyword':'Uhir.to_keyword'}
    back={'expr':'Uhir.of_ast','stmt':'Uhir.of_stmt','keyword':'Uhir.of_keyword'}
    P=r'(?:[A-Z]\w*\.)*A\.(expr|stmt|keyword)\b'
    for f,M in mods:
        res=[]
        for n,t in types(f):
            if f=='check' and n in ported: continue
            t=re.sub(r"^'a\. ",'',t)
            ps=split(t); 
            if not any(re.search(P,p) for p in ps): continue
            if n in ('rebound_globals','check_lambda','host_lambda_ast','host_value_lambda','ann_ty','unquoted','note_ret','comp_form','comp_form_stmt','as_genexp','genexp_mark'): continue
            if len(ps)==1: continue
            names=[];call=[]
            for i,p in enumerate(ps[:-1]):
                m=re.match(r'(\??)(\w+):(.*)$',p); lab,body=('',p)
                if m: lab,body=(m.group(1) or '~')+m.group(2),m.group(3)
                v=lab[1:] if lab else 'a%d'%i
                body=body.strip()
                if lab: names.append(lab)
                elif body=='unit': names.append('()')
                else: names.append(v)
                q=re.sub(P,r'@\1',body)
                m=re.fullmatch(r'@(\w+)( list| option)?( list)?',q)
                if m:
                    c=conv[m.group(1)]; w=v
                    if m.group(2)==' list': w='(List.map %s %s)'%(c,v)
                    elif m.group(2)==' option': w='(Option.map %s %s)'%(c,v)
                    else: w='(%s %s)'%(c,v)
                    if lab.startswith('?'): w='(Option.map %s %s)'%(c if not m.group(2) else '(List.map %s)'%c,v)
                    elif m.group(3): w='(List.map (%s) %s)'%({' list':'List.map ',' option':'Option.map '}[m.group(2)]+c,v)
                    call.append((lab+':' if lab else '')+w)
                elif '@' in q: break
                else: call.append(lab if lab else ('()' if body=='unit' else v))
            else:
                r=re.sub(P,r'@\1',ps[-1])
                m=re.fullmatch(r'@(\w+)( list| option)?',r)
                e='%s.%s %s'%(M,n,' '.join(call))
                if m:
                    b=back[m.group(1)]; k=m.group(2)
                    e=('%s (%s)'%(b,e) if not k else '%s.map %s (%s)'%(k.strip().capitalize(),b,e))
                elif '@' in r: continue
                res.append('let %s %s = %s'%(n,' '.join(names),e))
        out+=res
    return out
def build():
    B=bodies(D+'check.ml')
    names=open(T+'ported.txt').read().split()
    o=[open(T+'header.txt').read()]
    w=shims(set(),(('ast_walk','Syntax.Ast_walk'),))
    for M in ('Anys','Dunders','Dynamic','Typed_loops','Decl','Types','Narrow'): o+=['module %s = struct'%M,'  include '+M]+['  '+x for x in shims(set(),((M.lower(),M),))]+['end']
    o+=['open Types','open Narrow','open Decl','open Check']
    o+=['module W = struct','  include Syntax.Ast_walk']+['  '+x for x in shims(set(),(('ast_walk','Syntax.Ast_walk'),))]+['  let rec exists_expr p e = p e || List.exists (exists_expr p) (children e)','  let blocks s = List.map (List.map Uhir.of_stmt) (Syntax.Ast_walk.blocks (Uhir.to_stmt s))','end']
    o+=['']+shims(set(names),(('check','Check'),))+open(T+'handshims.txt').read().split('\n')+['','(* -- end of the shims *)','']
    for i,n in enumerate(names):
        b=[direct(l) for l in B[n][1]]
        b[0]=re.sub(r'^(let rec|let|and)','let rec' if i==0 else 'and',b[0])
        o+=b+['']
    return '\n'.join(o)+'\n'
if __name__=='__main__': sys.stdout.write(build())
