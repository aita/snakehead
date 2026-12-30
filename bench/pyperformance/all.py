# SPDX-License-Identifier: MIT
"""69 figures of pyperformance's programs without hints, Snakehead beside PyPy: what docs/design/quick-functions.md has.

    python bench/pyperformance/all.py build [NAME ...]                      the programs with TREE's compiler (default: this tree's), J at once
    python bench/pyperformance/all.py measure [-e sh,pypy] [-s SECONDS] [-j N] [-r ROUNDS] [NAME ...]

TREE, OUTD (a directory of builds, under build/pyperformance-all/), J and RES (the JSON of the figures) are read from the environment. A
program is the file of pyperformance's commit in measure.py with its `if __name__ == "__main__":` part taken away: T says what is prepared, the call that
is timed and how many calls it stands for. The arguments are the ones that pyperformance gives. Built with
`snakehead build --dynamic --release --no-debug --cc clang`. A figure is microseconds a call, the fastest of all rounds of a process that
runs for SECONDS (PyPy four times that), and the fastest of ROUNDS processes. decimal_factorial is not run on PyPy: it took more than 300 s,
which stands for its figure. gc_*, typing_runtime_protocols and unpack_sequence are pyperformance's own loops.
"""
import argparse
import concurrent.futures as cf
import json
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "bench"))
import fetch  # noqa: E402

D = ROOT / "build" / "pyperformance-all"
D.mkdir(parents=True, exist_ok=True)
B = fetch.checkout("https://github.com/python/pyperformance", "2ab96f98f98274d07ebfdfd66e4f021723179706") / "pyperformance" / "data-files" / "benchmarks"
TREE = Path(os.environ.get("TREE", str(ROOT)))
OUTD = D / os.environ.get("OUTD", "out")

# name: (file, prepare, call, inner)   call with {n}: returns the seconds of n loops; without: called n times
T = {
 "barnes_hut": ("barnes_hut","","bench_quadtree_nbody({n}, DEFAULT_PARTICLES, DEFAULT_ITERATIONS, DEFAULT_THETA)",1),
 **{"base64_"+k: ("base64","",f"bench_{f}({{n}})",1) for k,f in {"small":"b64_small","large":"b64_large","urlsafe_small":"urlsafe_b64_small","b32_small":"b32_small","b32_large":"b32_large","b16_small":"b16_small","b16_large":"b16_large","a85_small":"a85_small","a85_large":"a85_large","b85_small":"b85_small","b85_large":"b85_large"}.items()},
 "bpe_tokeniser": ("bpe_tokeniser","","bench_bpe_tokeniser({n})",1),
 "chaos": ("chaos","chaos = chaos_game()","chaos.create_image_chaos(DEFAULT_WIDTH, DEFAULT_HEIGHT, DEFAULT_ITERATIONS, None, DEFAULT_RNG_SEED)",1),
 "comprehensions": ("comprehensions","","bench_comprehensions({n})",1),
 "coroutines": ("coroutines","","bench_coroutines({n})",1),
 "decimal_factorial": ("decimal_factorial","","bench_decimal_factorial()",1),
 "decimal_pi": ("decimal_pi","","bench_decimal_pi()",1),
 "deepcopy": ("deepcopy","","benchmark({n})",1),
 "deepcopy_reduce": ("deepcopy","","benchmark_reduce({n})",1),
 "deepcopy_memo": ("deepcopy","","benchmark_memo({n})",1),
 "deltablue": ("deltablue","","delta_blue(100)",1),
 "fannkuch": ("fannkuch","","fannkuch(DEFAULT_ARG)",1),
 "float": ("float","","benchmark(POINTS)",1),
 "gc_collect": ("gc_collect","","benchamark_collection({n}, CYCLES, LINKS)",1),
 "gc_traversal": ("gc_traversal","","benchamark_collection({n}, N_LEVELS)",1),
 "generators": ("generators","","bench_generators({n})",1),
 "go": ("go","","versus_cpu()",1),
 "hexiom": ("hexiom","","main_level({n}, DEFAULT_LEVEL)",1),
 "json_dumps": ("json_dumps","data = [(EMPTY[0], range(EMPTY[1])), (SIMPLE[0], range(SIMPLE[1])), (NESTED[0], range(NESTED[1])), (HUGE[0], range(HUGE[1]))]","bench_json_dumps(data)",1),
 "json_loads": ("json_loads","objs = (json.dumps(DICT), json.dumps(TUPLE), json.dumps(DICT_GROUP))","bench_json_loads(objs)",20),
 **{"logging_"+k: ("logging","stream = io.StringIO(); handler = logging.StreamHandler(stream=stream); logger = logging.getLogger('benchlogger'); logger.propagate = False; logger.addHandler(handler); logger.setLevel(logging.WARNING)",f"{f}({{n}}, logger, stream)",10) for k,f in {"silent":"bench_silent","simple":"bench_simple_output","format":"bench_formatted_output"}.items()},
 "mdp": ("mdp","","bench_mdp({n})",1),
 "meteor_contest": ("meteor_contest","","",1),
 "nbody": ("nbody","","bench_nbody({n}, DEFAULT_REFERENCE, DEFAULT_ITERATIONS)",1),
 "nqueens": ("nqueens","","bench_n_queens(8)",1),
 "pathlib": ("pathlib","tmp_path = setup(NUM_FILES)","bench_pathlib({n}, tmp_path)",1),
 **{k: ("pickle","options = Options()",f"bench_{k}({{n}}, pickle, options)",i) for k,i in {"pickle":20,"unpickle":20,"pickle_list":10,"unpickle_list":10,"pickle_dict":5}.items()},
 "pidigits": ("pidigits","","calc_ndigits(DEFAULT_DIGITS)",1),
 "pprint_pformat": ("pprint","","p.pformat(printable)",1),
 "pprint_safe_repr": ("pprint","","p._safe_repr(printable, {}, None, 0)",1),
 "pyflate": ("pyflate","filename = os.path.join(os.path.dirname(__file__), 'data', 'interpreter.tar.bz2')","bench_pyflake({n}, filename)",1),
 "raytrace": ("raytrace","","bench_raytrace({n}, DEFAULT_WIDTH, DEFAULT_HEIGHT, None)",1),
 "regex_compile": ("regex_compile","","bench_regex_compile({n}, REGEXES)",1),
 "regex_dna": ("regex_dna","seq = init_benchmarks(DEFAULT_INIT_LEN, DEFAULT_RNG_SEED); expected = ([6, 26, 86, 58, 113, 31, 31, 32, 43], 1016745, 1000000, 1336326)","bench_regex_dna({n}, seq, expected)",1),
 "regex_effbot": ("regex_effbot","","bench_regex_effbot({n})",10),
 "regex_v8": ("regex_v8","","bench_regex_v8({n})",1),
 "richards": ("richards","richard = Richards()","richard.run(1)",1),
 "richards_super": ("richards_super","richard = Richards()","richard.run(1)",1),
 "scimark_sor": ("scimark","","bench_SOR({n}, 100, 10, Array2D)",1),
 "scimark_sparse_mat_mult": ("scimark","","bench_SparseMatMult({n}, 1000, 50 * 1000)",1),
 "scimark_monte_carlo": ("scimark","","bench_MonteCarlo({n}, 100 * 1000)",1),
 "scimark_lu": ("scimark","","bench_LU({n}, 100)",1),
 "scimark_fft": ("scimark","","bench_FFT({n}, 1024, 50)",1),
 "spectral_norm": ("spectral_norm","","bench_spectral_norm({n})",1),
 "sqlite_synth": ("sqlite_synth","","bench_sqlite({n})",1),
 "telco": ("telco","filename = rel_path('data', 'telco-bench.b')","bench_telco({n}, filename)",1),
 "typing_runtime_protocols": ("typing_runtime_protocols","","bench_protocols({n})",1),
 "unpack_sequence": ("unpack_sequence","","bench_all({n})",400),
 **{"xml_etree_"+k: ("xml_etree","",f"bench_etree({{n}}, ElementTree, bench_{k})",1) for k in ("parse","iterparse","generate","process")},
}

BENCH='''

def time_@NAME@(budget):
    @PREPARE@
    n = 1
    while True:
@RUN@
        if t >= 0.02 or n >= 1 << 28:
            break
        n *= 2
    best = t / n
    spent = t
    rounds = 1
    while (spent < budget or rounds < 3) and spent < 4 * budget:
@RUN@
        spent += t
        rounds += 1
        if t / n < best:
            best = t / n
    print("@ %.9f" % (best / @INNER@ * 1e6))
'''
MAIN='''

if __name__ == "__main__":
@CASES@
'''
FILES={}
for _n,_t in T.items(): FILES.setdefault(_t[0],[]).append(_n)
def pre(f): return f+'_bench'
def source(f):
    text=(B/f"bm_{f}"/"run_benchmark.py").read_text()
    body=re.split(r"\nif __name__ ==",text)[0]
    body=re.sub(r"(?m)^import pyperf$","import time as pyperf",body)
    if f=="chaos":
        body,_,rest=body.partition("\ndef main(runner, args):\n    splines = [\n")
        body+="\ndef chaos_game():\n    splines = [\n"+rest.partition("\n    ]\n")[0]+"\n    ]\n    return Chaosgame(splines, DEFAULT_THICKNESS)\n"
    if f=="hexiom": body=body.replace("\ndef main(","\ndef main_level(")
    if f=="json_dumps": body=body.partition("\ndef main(")[0]
    if f=="pickle":
        body=body.replace("IS_PYPY = (pyperf.python_implementation() == 'pypy')\n","import pickle\n")
        body+="\nclass Options:\n    def __init__(self):\n        self.protocol = pickle.HIGHEST_PROTOCOL\n"
    if f=="meteor_contest":
        body,_,rest=body.partition("\ndef main():\n")
        rest="\n".join(l for l in rest.split("\n") if "runner" not in l and "bench" not in l and "SOLVE_ARG, fps" not in l)
        prep=rest.strip()
        call=re.sub(r"\s+"," ",re.search(r"bench_time_func\('meteor_contest', bench_meteor_contest,(.*?)\)\n",text,re.S)[1]).strip()
        prep=prep.replace(call,"").strip()
        prep="\n".join(l for l in prep.split("\n") if l.strip() and l.strip() not in(call,call+")",")"))
        call=f"bench_meteor_contest({{n}}, {call})"
    if f=="regex_compile":
        body=body.replace("\nimport re\n","\nimport re\n\nREGEXES = "+regexes()+"\n")
        i=body.index("def capture_regexes"); j=body.index("def bench_regex_compile"); body=body[:i]+body[j:]
    if f=="xml_etree": body="from xml.etree import ElementTree\n"+body
    cases=[]
    for name in FILES[f]:
        _,p1,c1,inner=T[name]
        if f=="meteor_contest": p1,c1=prep,call
        if "{n}" in c1: run="        t = "+c1.replace("{n}","n")
        else: run="        t0 = time.perf_counter()\n        for _ in range(n):\n            "+c1+"\n        t = time.perf_counter() - t0"
        body+=BENCH.replace("@NAME@",name).replace("@PREPARE@",p1.replace("; ","\n    ") or "pass").replace("@RUN@",run).replace("@INNER@",str(inner))
        cases.append(f'    if sys.argv[2] == "{name}":\n        time_{name}(float(sys.argv[1]))')
    body=body.replace("import time as pyperf\n","import time as pyperf\nimport time\nimport sys\n",1)
    p=D/"src"/f/(pre(f)+".py"); p.parent.mkdir(parents=True,exist_ok=True)
    new=body+MAIN.replace("@CASES@","\n".join(cases))
    if not p.exists() or p.read_text()!=new: p.write_text(new)
    if (B/f"bm_{f}"/"data").exists() and not (p.parent/"data").exists(): (p.parent/"data").symlink_to(B/f"bm_{f}"/"data")
    return p
def regexes():
    c=D/"regexes.txt"
    if not c.exists():
        c.write_text(subprocess.run([sys.executable,"-c",f"""
import sys,types,time
import re
sys.modules['pyperf']=types.SimpleNamespace(perf_counter=time.perf_counter)
sys.path[:0]=[{str(B/'bm_regex_effbot')!r}]
import importlib.util
def load(n):
    s=importlib.util.spec_from_file_location(n,{str(B)!r}+'/'+n+'/run_benchmark.py'); m=importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
import re
R=[]; rc,rs,ru=re.compile,re.search,re.sub
def cap(a,b=0): R.append((a,b)); return rc(a,b)
def s(r,t,f=0): R.append((r,f)); return rs(r,t,f)
def u(r,*a,**k): R.append((r,0)); return ru(r,*a,**k)
re.compile,re.search,re.sub=cap,s,u
load('bm_regex_effbot').bench_regex_effbot(1); load('bm_regex_v8').bench_regex_v8(1)
re.compile,re.search,re.sub=rc,rs,ru
print(repr([(a,int(b)) for a,b in R]))
"""],capture_output=True,text=True,check=True).stdout.strip())
    return c.read_text()
def exe(name): 
    p=next((OUTD/name).glob("*-release"),None)
    return p and next(p.glob("*.exe"),None)
def build(name):
    p=source(name)
    r=subprocess.run([str(TREE/"_build/default/compiler/ocaml/src/cli/main.exe"),"build",str(p),"--dynamic","--runtime",str(TREE/"runtime"),"--cc","clang","--release",*([] if os.environ.get("DBG") else ["--no-debug"]),"-o",str(OUTD/name)],capture_output=True,text=True,cwd=TREE)
    if r.returncode==0:
        d=exe(name).parent
        if (p.parent/"data").exists() and not (d/"data").exists(): (d/"data").symlink_to((p.parent/"data").resolve())
    return name,r.returncode,r.stdout+r.stderr
def run(name,engine,secs):
    f=T[name][0]
    p=D/"src"/f/(pre(f)+".py")
    if engine=='pypy' and name=='decimal_factorial': return 3e8,''   # over 300 s
    c=[str(exe(f))] if engine=="sh" else [{"pypy":"pypy3","cpython":sys.executable}.get(engine,engine),"-B",str(p)]
    try: r=subprocess.run(c+[str(secs),name],capture_output=True,text=True,timeout=280)
    except subprocess.TimeoutExpired: return None,"timeout"
    m=re.search(r"^@ ([\d.]+)$",r.stdout,re.M)
    return (float(m[1]),"") if m and r.returncode==0 else (None,(r.stderr.strip().splitlines() or [f"rc {r.returncode}"])[-1][:200])
def files(args): return [f for f in FILES if not args or f in args or any(n in pick(args) for n in FILES[f])]
def pick(args): return [n for n in T if not args or any(n==a or (a.endswith("*") and n.startswith(a[:-1])) for a in args)]


def one(n):
    try: return one_(n)
    except Exception as x: return n,{},repr(x)[:200]
def one_(n):
    g={};err=""
    for _ in range(a.r):
        for e in a.e.split(","):
            v,m=run(n,e,a.s*(4 if e=='pypy' else 1))
            if v is None: err+=f" [{e}: {m}]"
            else: g[e]=min(g.get(e,1e99),v)
    return n,g,err


def build_all(names):
    with cf.ThreadPoolExecutor(int(os.environ.get("J","4"))) as p:
        for f in cf.as_completed([p.submit(build,n) for n in files(names)]):
            n,rc,o=f.result()
            print("ok" if rc==0 else "FAIL "+([l for l in o.splitlines() if "error" in l] or [o[-200:]])[0][:260],n,flush=True)


def main():
    global a
    p=argparse.ArgumentParser(); p.add_argument("command",choices=["build","measure"]); p.add_argument("-e",default="sh,pypy"); p.add_argument("-s",type=float,default=2); p.add_argument("-j",type=int,default=1)
    p.add_argument("-r",type=int,default=1); p.add_argument("names",nargs="*"); a=p.parse_args()
    if a.command=="build":
        return build_all(a.names)
    RES=D/os.environ.get("RES","res.json")
    out={}
    with cf.ThreadPoolExecutor(a.j) as p:
        for f in cf.as_completed([p.submit(one,n) for n in pick(a.names)]):
            n,g,err=f.result(); out[n]=g
            r=g["sh"]/g["pypy"] if "sh" in g and "pypy" in g else 0
            print(f"{'SLOW' if r>1 else 'ok  ' if r else '????'} {n:28s} {r:6.2f} "+" ".join(f"{e}={v:.5g}us" for e,v in g.items())+err,flush=True)
    if 1:
        old=json.loads(RES.read_text()) if RES.exists() else {}
        [old.setdefault(k,{}).update({e:v for e,v in g.items()}) for k,g in out.items()]; RES.write_text(json.dumps(old,indent=1))


if __name__ == "__main__":
    main()
