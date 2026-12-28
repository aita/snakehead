# SPDX-License-Identifier: MIT
"""What measure.py runs of pyperformance: for each benchmark's directory, the calls it times.

A program is the benchmark's run_benchmark.py up to `if __name__ == "__main__":`, then the lines here.
Each case is one of the suite's figures. A function of the suite that times itself takes a number of
loops and gives the seconds of all of them; any other is timed around the call. `check` is what is
compared with CPython: the call's own result, or something small that the same code computes, where the
call gives nothing (most of those raise an error themselves when their result is wrong).
"""
from __future__ import annotations

from dataclasses import dataclass, field


@dataclass
class Case:
    call: str
    check: str = "result"
    prepare: str = ""   # before the first call, in the function that holds the loop
    loops: int = 0      # the function times itself: `loops` is how many of the suite's loops one call makes


@dataclass
class Program:
    cases: dict[str, Case]
    more: str = ""      # definitions of ours that the cases use
    edits: list[tuple[str, str]] = field(default_factory=list)   # in the suite's text, each in one place


def _base64(name: str, encode: str, decode: str) -> Case:
    return Case(f"bench_{name}(1)", f"({encode}(bytes(range(200))), {decode}({encode}(bytes(range(200)))) == bytes(range(200)))", loops=1)


def _pickle(name: str) -> Case:
    return Case(f"bench_{name}(100, pickle, options)", "pickle.loads(pickle.dumps(DICT, options.protocol)) == DICT", "options = Options(pickle.HIGHEST_PROTOCOL)", 100)


def _logging(name: str) -> Case:
    return Case(f"bench_{name}(1000, logger, stream)", "stream.getvalue()[:60]", """stream = io.StringIO()
logger = logging.getLogger("benchlogger")
logger.propagate = False
logger.addHandler(logging.StreamHandler(stream=stream))
logger.setLevel(logging.WARNING)""", 1000)


def _etree(name: str) -> Case:
    return Case(f"bench_etree(1, et, bench_{name})", "et.tostring(build_xml_tree(et))[:200]", "import xml.etree.ElementTree as et", 1)


PROGRAMS = {
    "argparse": Program({
        "many_optionals": Case("bm_many_optionals()"),
        "subparsers": Case("bm_subparsers()"),
    }),
    "barnes_hut": Program({"barnes_hut": Case("bench_quadtree_nbody(1, DEFAULT_PARTICLES, DEFAULT_ITERATIONS, DEFAULT_THETA)", "energy_of_few()", loops=1)}, """
def energy_of_few():
    particles = create_deterministic_galaxy(50, 500, 400)
    for _ in range(3):
        advance_system(particles, DEFAULT_THETA, TIME_STEP, 1000, 800)
    return calculate_system_energy(particles)
"""),
    "base64": Program({
        "base64_small": _base64("b64_small", "base64.b64encode", "base64.b64decode"),
        "base64_large": _base64("b64_large", "base64.b64encode", "base64.b64decode"),
        "urlsafe_base64_small": _base64("urlsafe_b64_small", "base64.urlsafe_b64encode", "base64.urlsafe_b64decode"),
        "base32_small": _base64("b32_small", "base64.b32encode", "base64.b32decode"),
        "base32_large": _base64("b32_large", "base64.b32encode", "base64.b32decode"),
        "base16_small": _base64("b16_small", "base64.b16encode", "base64.b16decode"),
        "base16_large": _base64("b16_large", "base64.b16encode", "base64.b16decode"),
        "ascii85_small": _base64("a85_small", "base64.a85encode", "base64.a85decode"),
        "ascii85_large": _base64("a85_large", "base64.a85encode", "base64.a85decode"),
        "base85_small": _base64("b85_small", "base64.b85encode", "base64.b85decode"),
        "base85_large": _base64("b85_large", "base64.b85encode", "base64.b85decode"),
    }),
    "bpe_tokeniser": Program({"bpe_tokeniser": Case(
        "bench_bpe_tokeniser(1)", 'SimpleBytePairEncoding.train("hello hello world world", vocab_size=260, pat_str=r"\\S+|\\s+").encode("hello world")', loops=1)}),
    "chaos": Program({"chaos": Case("chaos_call(chaos)", prepare="chaos = chaos_game()")}, """
def chaos_game():
    splines = [
@SPLINES@
    ]
    return Chaosgame(splines, DEFAULT_THICKNESS)


def chaos_call(chaos):
    chaos.create_image_chaos(DEFAULT_WIDTH, DEFAULT_HEIGHT, DEFAULT_ITERATIONS, None, DEFAULT_RNG_SEED)
    return random.random()
"""),
    "comprehensions": Program({"comprehensions": Case(
        "bench_comprehensions(200)", "[w.widget_id for w in WidgetTray(1, make_some_widgets()).sorted_widgets]", loops=200)}),
    "coroutines": Program({"coroutines": Case("bench_coroutines(1)", "value_of(fibonacci(12))", loops=1)}, """
def value_of(coro):
    try:
        while True:
            coro.send(None)
    except StopIteration as end:
        return end.value
"""),
    "decimal_factorial": Program({"decimal_factorial": Case("bench_decimal_factorial()", "str(factorial(decimal.Decimal(60), 0))")}),
    "decimal_pi": Program({"decimal_pi": Case("bench_decimal_pi()", "str(pi_decimal())")}),
    "deepcopy": Program({
        "deepcopy": Case("benchmark(10)", "copied()", loops=10),
        "deepcopy_reduce": Case("benchmark_reduce(300)", "copied()", loops=300),
        "deepcopy_memo": Case("benchmark_memo(30)", "copied()", loops=30),
    }, """
def copied():
    a = {"list": [1, 2, 3, 43], "t": (1, 2, 3), "subdict": {"a": True}}
    b = copy.deepcopy(a)
    b["list"].append(5)
    return a, b
"""),
    "deltablue": Program({"deltablue": Case("delta_blue(100)")}),
    "fannkuch": Program({"fannkuch": Case("fannkuch(DEFAULT_ARG)")}),
    "float": Program({"float": Case("benchmark(POINTS)")}),
    "gc_collect": Program({"create_gc_cycles": Case("benchamark_collection(1, CYCLES, LINKS)", "True", loops=1)}),
    "gc_traversal": Program({"gc_traversal": Case("benchamark_collection(1, N_LEVELS)", "True", loops=1)}),
    "generators": Program({"generators": Case("bench_generators(1)", "sum(tree(range(1000)))", loops=1)}),
    "go": Program({"go": Case("versus_cpu()")}),
    "hexiom": Program({"hexiom": Case("solve_level(1, DEFAULT_LEVEL)", "True", loops=1)}, edits=[("def main(loops, level):", "def solve_level(loops, level):")]),
    "json_dumps": Program({"json_dumps": Case(
        "bench_json_dumps(data)", "json.dumps(NESTED_DATA)", "data = [(case[0], range(case[1])) for case in (EMPTY, SIMPLE, NESTED, HUGE)]")}),
    "json_loads": Program({"json_loads": Case(
        "bench_json_loads(objs)", "json.loads(objs[0]) == DICT", "objs = (json.dumps(DICT), json.dumps(TUPLE), json.dumps(DICT_GROUP))")}),
    "logging": Program({"logging_silent": _logging("silent"), "logging_simple": _logging("simple_output"), "logging_format": _logging("formatted_output")}),
    "mdp": Program({"mdp": Case("bench_mdp(1)", "True", loops=1)}),
    "meteor_contest": Program({"meteor_contest": Case(
        "bench_meteor_contest(1, board, pieces, SOLVE_ARG, fps, se_nh)", "len(SOLUTIONS)",
        "board, cti, pieces = get_puzzle(WIDTH, HEIGHT)\nfps = get_footprints(board, cti, pieces)\nse_nh = get_senh(board, cti)", 1)}),
    "nbody": Program({"nbody": Case("bench_nbody(1, DEFAULT_REFERENCE, DEFAULT_ITERATIONS)", "round(report_energy(), 9)", loops=1)}),
    "nqueens": Program({"nqueens": Case("len(list(n_queens(8)))")}),
    "pathlib": Program({"pathlib": Case("bench_pathlib(1, files)", "counted_and_removed(files)", "files = setup(NUM_FILES)", 1)}, """
def counted_and_removed(files):
    count = len(os.listdir(files))
    shutil.rmtree(files)
    return count
"""),
    "pickle": Program({n: _pickle(n) for n in ("pickle", "pickle_dict", "pickle_list", "unpickle", "unpickle_list")}, """
import pickle   # (a name of the module, as in the suite's main block)


class Options:
    def __init__(self, protocol):
        self.protocol = protocol
""", [("IS_PYPY = (pyperf.python_implementation() == 'pypy')\n", "")]),
    "pidigits": Program({"pidigits": Case("calc_ndigits(DEFAULT_DIGITS)", "result[-20:]")}),
    "pprint": Program({
        "pprint_safe_repr": Case("p._safe_repr(printable, {}, None, 0)", "result[0][:120]"),
        "pprint_pformat": Case("p.pformat(printable)", "(len(result), result[:120])"),
    }),
    "pyflate": Program({"pyflate": Case('bench_pyflake(1, os.path.join(os.path.dirname(__file__), "data", "interpreter.tar.bz2"))', "True", loops=1)}),
    "raytrace": Program({"raytrace": Case("bench_raytrace(1, DEFAULT_WIDTH, DEFAULT_HEIGHT, None)", "small_picture()", loops=1)}, """
def small_picture():
    canvas = Canvas(20, 20)
    s = Scene()
    s.addLight(Point(30, 30, 10))
    s.lookAt(Point(0, 3, 0))
    s.addObject(Sphere(Point(1, 3, -10), 2), SimpleSurface(baseColour=(1, 1, 0)))
    s.addObject(Halfspace(Point(0, 0, 0), Vector.UP), CheckerboardSurface())
    s.render(canvas)
    return sum(i * b for i, b in enumerate(canvas.bytes))
"""),
    "regex_compile": Program({"regex_compile": Case("bench_regex_compile(1, regexes)", "len(regexes)", "regexes = capture_regexes()", 1)}),
    "regex_dna": Program({"regex_dna": Case("bench_regex_dna(1, seq, None)", "run_benchmarks(seq)", "seq = init_benchmarks(DEFAULT_INIT_LEN, DEFAULT_RNG_SEED)", 1)}),
    "regex_effbot": Program({"regex_effbot": Case("bench_regex_effbot(1)", "[re.search(r, s) is not None for r, s in init_benchmarks()]", loops=1)}),
    "regex_v8": Program({"regex_v8": Case("bench_regex_v8(1)", "True", loops=1)}),
    "richards": Program({"richards": Case("richard.run(1)", prepare="richard = Richards()")}),
    "richards_super": Program({"richards_super": Case("richard.run(1)", prepare="richard = Richards()")}),
    "scimark": Program({
        "scimark_fft": Case("bench_FFT(1, 1024, 50)", "transformed()", loops=1),
        "scimark_lu": Case("bench_LU(1, 100)", "decomposed()", loops=1),
        "scimark_monte_carlo": Case("bench_MonteCarlo(1, 100 * 1000)", "MonteCarlo(1000)", loops=1),
        "scimark_sor": Case("bench_SOR(1, 100, 10, Array2D)", "True", loops=1),
        "scimark_sparse_mat_mult": Case("bench_SparseMatMult(10, 1000, 50 * 1000)", "True", loops=10),
    }, """
def transformed():
    x = Random(7).RandomVector(32)
    FFT_transform(32, x)
    return x[0], x[7]


def decomposed():
    a = Random(7).RandomMatrix(ArrayList(8, 8))
    lu = ArrayList(8, 8)
    LU(lu, a, array("i", [0]) * 8)
    return lu[7][7], lu[3][5]
"""),
    "spectral_norm": Program({"spectral_norm": Case("bench_spectral_norm(1)", "eval_AtA_times_u([1] * 5)", loops=1)}),
    "telco": Program({"telco": Case(
        'bench_telco(1, rel_path("data", "telco-bench.b"))', 'str(Context(rounding=ROUND_HALF_EVEN).quantize(Decimal("0.0013") * 12345, Decimal("0.01")))', loops=1)}),
    "typing_runtime_protocols": Program({"typing_runtime_protocols": Case(
        "bench_protocols(20)", "[isinstance(x, HasX) for x in (Empty(), PropertyX(), HasIntMethod(), InstanceVarX())]", loops=20)}),
    "unpack_sequence": Program({"unpack_sequence": Case("bench_all(1000)", "True", loops=1000)}),
    "xml_etree": Program({f"xml_etree_{n}": _etree(n) for n in ("parse", "iterparse", "generate", "process")}),
}
