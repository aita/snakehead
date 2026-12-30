# SPDX-License-Identifier: MIT
"""TRIAL (docs/design/hir-check.md): of the functions of check.ml that hir_check.ml has, the lines that are the same, those that
the substitutions of direct() make, those of the trial's bridge to the syntax tree alone, and those written by hand.

    python tools/hir_trial_measure.py [-v]      # -v: the lines written by hand
"""
import difflib, re, sys
from pathlib import Path

D = str(Path(__file__).resolve().parent.parent / "compiler/ocaml/src/semantic") + "/"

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
B=bodies(D+'check.ml'); H=bodies(D+'hir_check.ml')
AREAS={'式の中心':'check_expr check_statement checked check_any check_expr_ check_expr_into check_expr_at comprehension_call check_display',
'演算子・比較':'list_display check_binop_expr beside_any check_unary operand_value check_ifexp check_compare check_compare_ check_in in_tuple same_before_equal check_chain',
'条件・絞り込み':'check_cond told type_is_tests check_cond_ check_walrus static_test surely_read prove check_if',
'名前':'check_name',
'呼び出し':'check_call check_any_call check_call_ call_local_func spread_literals spreads_args bind_args call_global',
'ジェネリック・再検査':'generic_call std_counted_args infer_generic implicit_args template_instance calls_itself gives_value known_part fresh_instance implicit_call instantiate_method check_function monomorphise',
'代入':'check_assign assign_var declare_var bound_by mentions check_aug_assign check_aug_assign_ aug_by_item once inplace_call',
'文の駆動':'check_block check_block_ check_stmt_flagged check_stmt check_unit check_unit_ all_bound check_stmt_counted check_stmt_settled check_stmt_',
'ループ':'check_while loop_else loop_body check_for check_for_ check_for_known computed_range loop_target int_arg range_room range_args for_iterate'}
def code(ls):
    out=[];d=0
    for l in ls:
        t=l.strip(); s=d
        k=re.sub(r'"(\\.|[^"\\])*"','""',l)
        k2=k; 
        # strip comments
        r='';i=0
        while i<len(k):
            if k.startswith('(*',i) and not k.startswith('(*)',i): d+=1;i+=2;continue
            if k.startswith('*)',i) and d: d-=1;i+=2;continue
            if not d: r+=k[i]
            i+=1
        if r.strip(): out.append(l.rstrip())
    return out
tot=[0]*5; hand=[]
for a,ns in AREAS.items():
    c=[0]*5
    for n in ns.split():
        o=code(B[n][1]); o[0]=re.sub('^(let rec|and)','and',o[0]); m=[direct(l) for l in o]; h=code(H[n][1]); h[0]=re.sub('^(let rec|and)','and',h[0])
        if n=='check_function': o=[l for l in o if 'Crossing.function_' not in l]; m=[direct(l) for l in o]
        strip=lambda l: re.sub(r'\s*\(\*.*?\*\)\s*$','',l)
        for op,i1,i2,j1,j2 in difflib.SequenceMatcher(None,m,h,False).get_opcodes():
            if op=='equal':
                for x,y in zip(o[i1:i2],m[i1:i2]): c[0 if x==y else 1]+=1
            else:
                k=max(i2-i1,0); new=h[j1:j2]
                state='\n'.join(new)
                t=any(w in state for w in ('(*T*)','body_of','same_stmt','same_expr','body_ast fs','U.to_stmt','compare_name','U.Match {','U.Try {','U.Scope {','U.FunctionDef','U.Import','U.ClassDef','U.to_ast (e','stmt_call')) or not new and 'let unit' in '\n'.join(m[i1:i2])
                r='ann_ty' in state
                c[4 if r else 2 if t else 3]+=k
                if not t: hand.append((n,m[i1:i2],new))
    print(a,sum(c),c); tot=[x+y for x,y in zip(tot,c)]
print('計',sum(tot),tot,[round(100*x/sum(tot),1) for x in tot],'(unchanged, mechanical, trial-only, hand, design)')
if len(sys.argv)>1:
    for n,a,b in hand: print('==',n); print('\n'.join('- '+x.strip()[:150] for x in a)); print('\n'.join('+ '+x.strip()[:150] for x in b))
