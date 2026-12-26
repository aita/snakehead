# SPDX-License-Identifier: MIT
"""The tests' programs with their hints taken out are the same programs (SPEC.md 3.2): each runs as
dynamic code (--dynamic) and prints what CPython prints.

    python tests/hints_out_test.py [--native N --seed S] [--cc clang] [--build DIR] [--print-gaps] [NAME ...]

Every program of tests/corpus, tests/cases, tests/vm/cases and tests/infer, but those CPython itself
does not run to its end without hints. All run on the register VM; --native also compiles N of them,
drawn by the seed. A dataclass, a NamedTuple, a TypedDict and a Protocol keep the types of their
fields, which CPython reads.

What differs is in GAPS, ONLY_VM and COMPILED, and what the compiler refuses in REFUSED, each with its
reason. The lists may only get shorter: a program on none that differs or is refused fails the test, and
so does one that is on a list and runs as CPython does. No reason may be a value that is wrong with
nothing said, but the documented ones (docs/differences.md).
"""
from __future__ import annotations

import argparse
import ast
import os
import random
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from oracle import require_oracle

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"
FOLDERS = ("corpus", "cases", "vm/cases", "infer")
GENERATOR = "send(), throw() or close() of a generator by dynamic code is a TypeError yet"
NARROWED = "a None where the class that inference found is expected is a TypeError at once, another than the later AttributeError"
# (in both back ends)
GAPS = {
    **dict.fromkeys(("cases/generator_errors", "cases/generator_kinds", "cases/generator_stop_iteration", "cases/generator_throw_context",
                     "cases/recursion_caught", "vm/cases/generator_edges", "vm/cases/generators", "vm/cases/yield_into_globals"), GENERATOR),
    **dict.fromkeys(("cases/narrowed_none_attribute", "cases/nonlocal_narrowed"), NARROWED),
    "cases/exception_chaining": "__cause__ of an Any is an AttributeError or a TypeError yet",
    "cases/exit_star_args": "the traceback that dynamic code's __exit__ takes is None (docs/differences.md)",
    "cases/functools_cache": "cache_info()[0] is a TypeError yet",
    "cases/generator_scope_exit": "a generator that nothing holds is closed later (a warning, docs/differences.md)",
    "cases/hunt_accepts": "a default that is no constant, of a function called as a value, is a TypeError yet",
    "cases/identity_containers": "typed code that would change a copy of a list is a TypeError (docs/differences.md)",
    "cases/int_big_containers": "range() past 64 bits is an OverflowError yet",
    "cases/recursion_limit_deep": "a recursion as deep as this is a RecursionError on the VM; compiled, a field that is a union is a TypeError yet",
    "cases/std_copy": "a change of a list that typed code copied is a TypeError (docs/differences.md)",
    "cases/std_ordered_dict": "the text of the RuntimeError of an OrderedDict changed in a loop (docs/differences.md)",
    "cases/typing_names": "int | str as a value is a TypeError yet",
}
# (on the VM alone)
ONLY_VM = {
    "cases/generator_expressions": GENERATOR,
    "cases/many_locals": "a function of more than 256 registers",
}
UNION_FIELD = "a field that is a union, read by dynamic code, is a TypeError when compiled yet"
# (compiled alone)
COMPILED = {
    **dict.fromkeys(("cases/match_or_nested", "cases/threads_dataclass", "cases/union_classes", "cases/union_many", "cases/union_nested_fields"), UNION_FIELD),
    "cases/threads_files": "open() of an Any that is a descriptor is a TypeError yet",
    "cases/threads_given_optional": "an Any used as a Callable[[], None] is refused yet",
    "cases/threads_pop_none": "a dict whose values are all None does not compile yet",
    "cases/threads_top_targets": "range() past 64 bits is an OverflowError yet",
    "cases/threads_vars": "an Any used as a Callable[[], None] is refused yet",
    "cases/threads_sets": "two reads of a set that other threads change between them (docs/differences.md)",
    "cases/threads_whole_reads": "a set or a dict that takes the elements of another one while other threads read it (docs/differences.md)",
}
# (what an older or a newer CPython 3.14 says)
NEWER = {
    "cases/std_binascii": "base64's excess data and padding",
    "cases/std_bz2": "a decompressor that raised",
    "cases/std_compression_big_ints": "the text of a size past 32 bits",
    "cases/std_struct_layouts": "an infinity packed as a float",
}
GENERIC = "a generic function or class with hand-written type parameters, given Anys: their types are not inferred"
DECORATED = "a decorator on a method, which needs its hints"
GENERATOR_HINT = "a generator, a @contextmanager function or an __iter__ whose result must be written"
NO_ANY = "a value no Any holds yet"
NEVER = "assert_never(), which needs the types that were taken out"
INIT_VAR = "a dataclass's InitVar, whose type __post_init__ must repeat"
TYPING_VALUE = "a type written as a value: typing's names, a class in a class"
CLASS_ATTRIBUTE = "a class attribute whose use needs its declaration"
REFUSED: dict[str, str] = {
    **dict.fromkeys((
        "cases/assignment_expr_constrained", "cases/assignment_expr_uses", "cases/bytes_unions",
        "cases/callable_objects_kinds", "cases/class_attributes", "cases/class_slots",
        "cases/closure_default_captures", "cases/for_place_bound_again", "cases/generator_generic",
        "cases/generator_method_later", "cases/generic_base", "cases/generic_base_match",
        "cases/generic_base_members", "cases/generic_base_operators", "cases/generic_class_bounds",
        "cases/generic_class_constrained", "cases/generic_class_more", "cases/generic_constrained_branches",
        "cases/generic_constrained_closure", "cases/generic_constrained_collected",
        "cases/generic_constrained_shapes", "cases/generic_hashed", "cases/generic_optional_param",
        "cases/generic_param_unions", "cases/generic_protocol_bound", "cases/generic_recursion",
        "cases/hashable_listed", "cases/init_dispatch_more", "cases/isinstance_generic",
        "cases/isinstance_generic_below", "cases/overload_methods", "cases/special_methods_aug",
        "cases/special_methods_generic", "cases/special_methods_truth", "cases/std_collections",
        "cases/std_collections_more", "cases/std_deque", "cases/std_queue", "cases/std_re", "cases/std_re_threads",
        "cases/std_re_types", "cases/thread_pool", "cases/thread_pool_calls", "cases/threads_alone",
        "cases/threads_unshared", "cases/threads_unshared_fixed", "cases/threads_unshared_function",
        "cases/threads_unshared_more", "infer/generic_constrained"), GENERIC),
    **dict.fromkeys((
        "cases/decorators_exit", "cases/decorators_methods", "cases/decorators_methods_overrides",
        "cases/decorators_paramspec_state", "cases/functools_cache_methods", "cases/identity_keys",
        "cases/threads_cache", "vm/cases/decorated_abstract"), DECORATED),
    **dict.fromkeys((
        "cases/generator_values", "cases/genexp_stop_consumer", "cases/hidden_names", "cases/iterator_classes",
        "cases/threads_globals", "cases/with_narrowing_kept", "cases/with_reraising_manager"), GENERATOR_HINT),
    **dict.fromkeys((
        "cases/any_structural", "cases/features_structural", "cases/hunted", "cases/jobs_generic", "cases/os_files",
        "cases/overload_keyword_only", "cases/overload_shadowed", "cases/overloads", "cases/protocol_two_ways",
        "cases/std_array", "cases/std_csv", "cases/std_csv_sniffer", "cases/std_defaultdict", "cases/std_itertools",
        "cases/std_shutil", "cases/std_traceback_generators", "cases/std_zstd", "cases/threads_array",
        "cases/threads_futures", "cases/threads_opt", "cases/threads_struct_array", "cases/traceback_field",
        "corpus/mandel_jobs"), NO_ANY),
    **dict.fromkeys((
        "cases/attr_narrowing", "cases/exhausted_bools", "cases/exhausted_cases", "cases/type_statement"), NEVER),
    **dict.fromkeys((
        "cases/dataclass_fields", "cases/dataclass_inheritance", "cases/features_classes_rtti"), INIT_VAR),
    **dict.fromkeys((
        "cases/features_generics_unions", "cases/literals", "cases/nested_classes", "cases/type_aliases",
        "cases/type_values", "cases/typevar_generics"), TYPING_VALUE),
    **dict.fromkeys((
        "cases/class_attribute_defaults", "cases/class_constants", "cases/class_constants_values",
        "cases/class_level_final", "cases/declared_types_kept", "cases/property_setters"), CLASS_ATTRIBUTE),
    "corpus/dunder_raises": "functools.total_ordering",
    "cases/exit_super": "a raise of an Any",
    "cases/functools_reduce_initial": "reduce(initial=...)",
    "cases/next_genexp_order": "next() of a generator expression",
    "cases/slice_annotation": "xs[*k]",
    "cases/slice_objects": "isinstance() of a slice",
    "cases/std_counted_args": "reduce(initial=...)",
    "cases/std_traceback": "a raise of an Any",
    "cases/typing_self_more": "add_note() of an Any",
    "cases/union_operations": "an augmented assignment to a narrowed field",
    "cases/threads_given_optional": "line 18: dynamic code's Any used as a Callable[[], None] does not compile to C++ yet (snakehead vm runs it)",
    "cases/threads_pop_none": "cannot form a reference to 'void'",
    "cases/threads_vars": "line 174: dynamic code's Any used as a Callable[[], None] does not compile to C++ yet (snakehead vm runs it)",
    "vm/cases/yield_into_globals": "no viable conversion from 'const snakehead::Any' to 'snakehead::Cell<snakehead::Any> *'",
}
# (read by CPython when the program runs)
FIELDS = {"NamedTuple", "TypedDict", "Protocol"}


class Strip(ast.NodeTransformer):
    """Takes the hints out of a module."""

    def function(self, node: ast.FunctionDef | ast.AsyncFunctionDef) -> ast.AST:
        self.generic_visit(node)
        node.returns = None
        node.type_params = []
        a = node.args
        for x in [*a.posonlyargs, *a.args, *a.kwonlyargs, a.vararg, a.kwarg]:
            if x is not None:
                x.annotation = None
        node.body = node.body or [ast.Pass()]
        return node

    visit_FunctionDef = function
    visit_AsyncFunctionDef = function

    def visit_ClassDef(self, node: ast.ClassDef) -> ast.AST:
        names = {n.id if isinstance(n, ast.Name) else n.attr for part in [*node.bases, *node.decorator_list]
                 for n in ast.walk(part) if isinstance(n, ast.Name | ast.Attribute)}
        kept = [s for s in node.body if isinstance(s, ast.AnnAssign)] if names & FIELDS or "dataclass" in names else []
        node.body = [s if s in kept else t for s in node.body for t in [self.visit(s)] if s in kept or t is not None] or [ast.Pass()]
        node.bases = [self.visit(b) for b in node.bases]
        return node

    def visit_AnnAssign(self, node: ast.AnnAssign) -> ast.AST | None:
        if node.value is None:
            return None
        return ast.copy_location(ast.Assign([node.target], self.visit(node.value)), node)

    def generic_visit(self, node: ast.AST) -> ast.AST:
        super().generic_visit(node)
        if not isinstance(node, ast.Module) and getattr(node, "body", None) == []:
            node.body = [ast.Pass()]   # type: ignore[attr-defined]
        return node


def stripped(path: Path) -> str | None:
    """The program without its hints; None where it has none to take out."""
    source = path.read_text(encoding="utf-8")
    if "# snakehead: dynamic" in source[:400] or "def " not in source:
        return None
    try:
        text = ast.unparse(ast.fix_missing_locations(Strip().visit(ast.parse(source))))
        text.encode()
    except (SyntaxError, UnicodeEncodeError, RecursionError):
        return None
    return text + "\n"


def run(argv: list[str | Path], cwd: Path, timeout: float = 60, **extra: str) -> tuple[int, bytes, str]:
    env = {**os.environ, "PYTHONIOENCODING": "utf-8", "PYTHONUTF8": "1", **extra}
    try:
        r = subprocess.run(argv, cwd=cwd, env=env, stdin=subprocess.DEVNULL, capture_output=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return -1, b"", "timeout"
    return r.returncode, r.stdout.replace(b"\r\n", b"\n"), r.stderr.decode(errors="replace")


def expected(program: Path) -> bytes | None:
    """What CPython prints; None where it does not run to its end, or prints addresses, a traceback
    or the order of hashes (another output with another seed)."""
    seen = []
    for seed in ("1", "2"):
        code, out, err = run([sys.executable, "-X", "utf8", program.name], program.parent, PYTHONHASHSEED=seed)
        if code or "Traceback" in err or b" 0x" in out:
            return None
        seen.append(out)
    return seen[0] if seen[0] == seen[1] else None


def outcome(program: Path, want: bytes, cc: str | None) -> tuple[str, str]:
    """'same', 'differs' or 'refused', and why; compiled with [cc], or on the VM."""
    if cc is None:
        command = [SNAKEHEAD, "vm", program.name, "--run", "--dynamic", "-o", program.stem + ".shbc"]
    else:
        command = [SNAKEHEAD, "run", program.name, "--dynamic", "--cc", cc, "--no-debug", "-o", program.stem + "_" + cc]
    _, out, err = run([*command], program.parent, timeout=600)
    if out == want:
        return "same", ""
    lines = [line for line in err.splitlines() if line.strip() and ": warning:" not in line and not line.startswith("  hint:")]
    refusal = next((line for line in lines if re.search(r"\berror: ", line)), None)
    if refusal is not None and not out:
        return "refused", refusal.split("error: ", 1)[1]
    got, wanted = out.splitlines(), want.splitlines()
    at = next((i for i, (a, b) in enumerate(zip(got, wanted)) if a != b), min(len(got), len(wanted)))
    show = lambda part: repr(part[at].decode(errors="replace")[:160]) if at < len(part) else "nothing"
    return "differs", f"line {at + 1} is {show(got)}, CPython's {show(wanted)}" + (f" ({lines[-1].strip()[:160]})" if lines else "")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("names", nargs="*", metavar="NAME")
    ap.add_argument("--native", type=int, default=0, metavar="N", help="compile N of the programs too")
    ap.add_argument("--seed", type=int, default=int(os.environ.get("GITHUB_RUN_NUMBER", "0")), help="which ones --native takes (default: the CI run's number)")
    ap.add_argument("--cc", default="clang")
    ap.add_argument("--build", type=Path, default=ROOT / "build" / "hints_out")
    ap.add_argument("--print-gaps", action="store_true", help="print what differs and is refused as entries of the lists")
    args = ap.parse_args()
    require_oracle("tests/hints_out_test.py")
    programs: dict[str, Path] = {}
    for folder in FOLDERS:
        build = args.build.resolve() / folder
        build.mkdir(parents=True, exist_ok=True)
        for path in sorted((HERE / folder).glob("*.py")):
            text = stripped(path) if not args.names or path.stem in args.names or path.name in args.names else None
            if text is not None:
                (build / path.name).write_text(text, encoding="utf-8")
                programs[f"{folder}/{path.stem}"] = build / path.name
    with ThreadPoolExecutor(os.cpu_count()) as pool:
        wanted = dict(zip(programs, pool.map(expected, programs.values()), strict=True))
        run_all = [name for name in programs if wanted[name] is not None]
        results = {(name, "vm"): r for name, r in zip(run_all, pool.map(lambda n: outcome(programs[n], wanted[n] or b"", None), run_all), strict=True)}
        # (what only the VM refuses: threads)
        results = {key: r for key, r in results.items() if not (r[0] == "refused" and "the register VM runs one thread" in r[1])}
        some = [n for n in run_all if n not in REFUSED]
        native = sorted(random.Random(args.seed).sample(some, min(args.native, len(some))))
        results |= {(name, args.cc): r for name, r in zip(native, pool.map(lambda n: outcome(programs[n], wanted[n] or b"", args.cc), native), strict=True)}
    failed = 0
    for (name, how), (state, why) in results.items():
        known = name in REFUSED or name in GAPS or name in (ONLY_VM if how == "vm" else COMPILED)
        if args.print_gaps:
            if state != "same":
                print(f"    {name!r}: {why!r},   # {state} ({how})")
        elif state != "same" and not (known or name in NEWER):
            failed += 1
            print(f"FAIL {name} ({how}): {state}: {why}")
        elif state == "same" and known and not name.startswith("cases/threads_"):
            failed += 1
            print(f"FAIL {name} ({how}): the same as CPython's now: take it off its list")
    if not args.names:
        for name in sorted({*GAPS, *ONLY_VM, *COMPILED, *REFUSED, *NEWER} - set(run_all)):
            failed += 1
            print(f"FAIL {name}: on a list, but no program that CPython runs without its hints")
    if args.native:
        print(f"compiled: {len(native)} programs (--native {args.native} --seed {args.seed})")
    same = sum(state == "same" for state, _ in results.values())
    print(f"{same} of {len(results)} runs as CPython's ({len(run_all)} programs without their hints; {len(REFUSED)} refused ones and {len({*GAPS, *ONLY_VM, *COMPILED})} different ones known)")
    return 1 if failed or not same else 0


if __name__ == "__main__":
    sys.exit(main())
