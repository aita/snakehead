# SPDX-License-Identifier: MIT
"""snakehead.ffi (tier 1, cffi's API mode), compiled by Snakehead,
against CPython's cffi.

    python tests/ffi_test.py [--cc clang] [--cc msvc] [--cc gcc] [--cc wasm] [--no-modules]
                             [--snakehead PATH] [--update-expected]

Builds tests/ffi/tiny.c as a shared library (build/ffi/, where tests/ffi/snakehead.toml's
ffi_library("tiny", ...) finds it) with clang, or cc on Linux, and, for --target=wasm, as a static
library with emcc. When cffi is installed, CPython builds the modules of the build files both
sides run (CPYTHON_BUILD_FILES) with it (build/ffi-cpython/; on Windows with MSVC's environment). Then, for each
toolchain (default: clang++ on PATH, MSVC if found), it builds the programs of tests/ffi with
`snakehead build` and checks:

- crt.py (the C runtime's abs, labs, llabs, sqrt, pow, floor, sqrtf, linked) and tiny.py (every
  scalar type of the step, looked up in the library on desktop, linked on the web): the same
  stdout and exit status as CPython; tiny.py also after its executable and the library the build
  copied next to it are moved to another directory (desktop);
- helper.py, a looked-up module's functions outside its library (a static function of
  set_source's code, the C runtime's abs): the same as CPython, on every system;
- pointers.py (char, char *, pointers, ffi.new, ffi.string, ffi.buffer, ffi.cast) and
  pointer_errors.py (what cffi raises for an index, a null pointer, an initializer): the same
  as CPython, the error that ends the second at the same line too; again with a whole
  collection at every safe point and freed memory poisoned (clang, desktop);
- constants.py, #define constants and enums, their values the cdef's or the header's: the same
  as CPython;
- hints.py, a cdata's hint, Annotated[ffi.CData, "int *"], in every place: the same as CPython, and
  with collections as above;
- untyped/untyped.py, functions without hints that take and return cdata: the same as CPython, and
  inference writes the hints of untyped/annotated.py;
- edges.py, two generated modules (one calls the other's callback), a literal C writes to, p[i] op=
  v whose v assigns p or i, casts, constants and slices past 64 bits: the same as CPython, and with
  collections as above;
- lend.py, ffi.from_buffer (a bytearray's bytes in place, not resizable meanwhile) and ffi.new of a
  list of a fixed width: the same as CPython, and with collections as above;
- words.py, intptr_t, uintptr_t, intmax_t and uintmax_t alone: the same as CPython;
- macros.py, functions the header defines as macros, and set_source's code that calls the library: the
  same as CPython (a WebAssembly build, and on desktop Linux);
- handles.py and handles_threads.py, ffi.new_handle and ffi.from_handle: the same as CPython, and with
  collections as above (handles.py and slices.py with the mini collector too, and those without threads with gc = "generational");
- stale.py, an address that is no live handle's: a RuntimeError, and with collections as above, by either
  collector, the handles that nothing keeps are collected;
- destructors.py, destructor_calls.py and destructors_threads.py, ffi.gc: a destructor called by ffi.release,
  a `with`, once the collector finds the cdata, one that calls the program, in several threads: the same as
  CPython, and with collections as above (the first two with the mini collector too);
- destructors_end.py, the destructors of what is left at the program's end, the last made first;
- waits_threads.py, threads that are in C while the others work and collect: the same as CPython, and with
  collections as above;
- shared_lists.py, C arrays made of a list that another thread changes: the same as CPython;
- dlopen.py, the library opened by the program itself, at the path in TINY_LIBRARY (ffi.dlopen; a build
  file without C source): its functions, a missing one, a closed library, one that is not there: the same as
  CPython, and with collections as above, the mini collector too; dlopen_threads.py, in several threads;
  dlopen_race.py, looked up in some while another closes the library's only opening; dlopen_optional.py, which goes
  on without the library, as the web does (there, and with the runtime compiled as for such a system);
- apart/apart.py, which calls C through another module's functions without hints: the same as
  CPython;
- args.py WHAT N, an int argument that does not fit its C type: the same stdout, exit status
  and error line (cffi's OverflowError) at the same line as CPython;
- missing.py, a function the library does not have: an AttributeError at the line of the call
  (a weak symbol; on the web a link error, as cffi's);
- overflow.py, an unsigned 64-bit result above 2**63 - 1: the int, as CPython gives it;
- archive/archive.py, a looked-up function that set_source's library lacks and a static archive
  of the project (libraries in [host]) defines: linked from the archive, as cffi links it
  (desktop);
- structs.py, structs and unions: their members, arrays of them, by value: the same as
  CPython, and with a collection at every safe point too;
- callbacks.py, functions of the program that C calls (extern "Python"), and what their
  exceptions print: the same as CPython, and with a collection at every safe point too;
- drift.py, a cdef that the header declares otherwise (a typedef, a function's result, a
  constant's value, a struct's members): the
  build fails, naming each line of the build file.

Without cffi, the CPython side is tests/ffi/expected.json, which --update-expected writes from a
CPython that has it (and which a run with cffi checks is current). With --cxx-modules=off every
program is built in the header form.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

from oracle import compiled_by, require_oracle

ROOT = Path(__file__).resolve().parent.parent
FFI = ROOT / "tests" / "ffi"
BUILD = ROOT / "build" / "ffi"
# CPython's modules: built where tests/ffi's build files are copied, as deep as tests/ffi, so that
# their relative directories (include_dirs, library_dirs) name the same places
CPYTHON = ROOT / "build" / "ffi-cpython"
EXPECTED = FFI / "expected.json"

# What a pointer of 4 bytes changes in the output of a CPython of 64 bits (WebAssembly): the sizes
# of what holds pointers, and the values of the types as wide as one. (text there, text here, how often)
POINTERS_OF_32_BITS: dict[str, list[tuple[str, str, int]]] = {
    "pointers": [("<cdata 'char *[4]' owning 32 bytes>", "<cdata 'char *[4]' owning 16 bytes>", 1), ("\n4 8 40 8\n", "\n4 4 40 4\n", 1)],
    "structs": [("owning 80 bytes", "owning 72 bytes", 3), ("owning 240 bytes", "owning 216 bytes", 1)],
    "hints": [("<cdata 'struct tiny_point *' owning 80 bytes>", "<cdata 'struct tiny_point *' owning 72 bytes>", 1)],
    "edges": [("<cdata 'uintptr_t' 18446744073709551615>", "<cdata 'uintptr_t' 4294967295>", 1),
              ("<cdata 'size_t' 18446744073709551615>", "<cdata 'size_t' 4294967295>", 1)],
}


def with_32_bits(program: str, want: dict[str, object]) -> dict[str, object]:
    text = str(want["stdout"])
    for there, here, times in POINTERS_OF_32_BITS.get(program, []):
        if text.count(there) != times:
            raise SystemExit(f"tests/ffi_test.py: {program}: {there!r} is {text.count(there)} times in CPython's output, not {times}")
        text = text.replace(there, here)
    return {**want, "stdout": text}

# the build files CPython builds with cffi, and the programs whose whole outcome is compared
CPYTHON_BUILD_FILES = ("crt_build.py", "tiny_build.py", "helper_build.py", "pointers_build.py", "constants_build.py", "structs_build.py",
                       "callbacks_build.py", "edges_build.py", "words_build.py", "macros_build.py", "destructors_build.py", "destructor_calls_build.py",
                       "waits_build.py", "dlopen_build.py")
COMPARED = ("crt", "tiny", "helper", "pointers", "pointer_errors", "constants", "structs", "hints", "callbacks", "edges", "words", "macros", "handles", "handles_threads", "lend", "still", "slices", "lend_threads", "untyped", "apart", "shared_lists",
            "destructors", "destructor_calls", "destructors_threads", "waits_threads", "dlopen", "dlopen_threads", "dlopen_race", "dlopen_optional")
# those of them that end with an error, on purpose
FAILING = ("pointer_errors", "dlopen")
# those run again with a collection at every safe point: what the collector frees under C
STRESSED = ("pointers", "constants", "structs", "hints", "callbacks", "edges", "handles", "handles_threads", "lend", "still", "slices", "lend_threads",
            "destructors", "destructor_calls", "destructors_threads", "waits_threads", "dlopen", "dlopen_threads", "dlopen_race", "dlopen_optional")
# (and, on every system, with the enums of MSVC's target: ENUMS)
GENERATIONAL = "-DSNAKEHEAD_GC_POISON=1 -DSNAKEHEAD_FFI_SIGNED_ENUMS=1"
OFTEN = {"SNAKEHEAD_GC_NURSERY": "0.002", "SNAKEHEAD_GC_OLD_FROM": "0", "SNAKEHEAD_GC_VERIFY": "1"}
STRESS = "-DSNAKEHEAD_GC_STRESS -ftrivial-auto-var-init=pattern -DSNAKEHEAD_GC_POISON=1 -DSNAKEHEAD_FFI_SIGNED_ENUMS=1"

# What differs where an enum without a negative value is an int (MSVC's target) and not an
# unsigned int: the line's index in stdout, the lines there with an unsigned int (which
# expected.json has), and with an int
ENUMS = {"constants": (7, ["can't convert negative number to unsigned"], ["77"]),
         "structs": (35, ["can't convert negative number to unsigned"], []),
         "edges": (59, ["<cdata 'enum edge_color' -3: EDGE_COLD> <cdata 'edge_dir' 4294967293>"],
                   ["<cdata 'enum edge_color' -3: EDGE_COLD> <cdata 'edge_dir' -3>"])}

# args.py's cases: (what, n)
ARGS = [("i8", 127), ("i8", 128), ("i8", -129), ("u8", 256), ("u8", -1), ("i16", -40000),
        ("u32", 2**32), ("i32", 2**40), ("i64", -(2**63)), ("i64", 2**63), ("size_t", -1)]


def run(cmd: list[str], env: dict[str, str] | None = None, cwd: Path | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace", env=env, cwd=cwd)


def build_tiny() -> str | None:
    """build/ffi/tiny.dll and tiny.lib (libtiny.so, libtiny.dylib); None, or why it was not built."""
    BUILD.mkdir(parents=True, exist_ok=True)
    if sys.platform == "win32":
        out, cc, flags = BUILD / "tiny.dll", shutil.which("clang"), ["-shared"]
    elif sys.platform == "darwin":
        out, cc, flags = BUILD / "libtiny.dylib", shutil.which("cc"), ["-dynamiclib"]
    else:
        out, cc, flags = BUILD / "libtiny.so", shutil.which("cc") or shutil.which("clang"), ["-shared", "-fPIC"]
    if cc is None:
        return "no C compiler (clang, or cc) on PATH to build tests/ffi/tiny.c"
    r = run([cc, *flags, "-O1", "-o", str(out), str(FFI / "tiny.c")])
    if r.returncode != 0:
        return f"tests/ffi/tiny.c did not build:\n{r.stdout}{r.stderr}"
    # tests/ffi/archive's static archive, libq.a (the name on every system: the linkers read an
    # archive by its contents)
    d = BUILD / "archive"
    d.mkdir(parents=True, exist_ok=True)
    ar = shutil.which("llvm-ar") or shutil.which("ar")
    if ar is None:
        return "no ar (llvm-ar, or ar) on PATH to build tests/ffi/archive/libq.a"
    pic = [] if sys.platform == "win32" else ["-fPIC"]
    r = run([cc, *pic, "-O1", "-c", "-o", str(d / "q.o"), str(FFI / "archive" / "q.c")])
    if r.returncode == 0:
        (d / "libq.a").unlink(missing_ok=True)
        r = run([ar, "rcs", str(d / "libq.a"), str(d / "q.o")])
    if r.returncode != 0:
        return f"tests/ffi/archive/libq.a did not build:\n{r.stdout}{r.stderr}"
    return None


def emsdk_tool(name: str) -> str | None:
    found = shutil.which(name)
    if found:
        return found
    emsdk = os.environ.get("EMSDK")
    if emsdk:
        for ext in ("", ".exe", ".bat"):
            p = Path(emsdk, "upstream", "emscripten", name + ext)
            if p.exists():
                return str(p)
    return None


def build_tiny_wasm() -> str | None:
    """build/ffi/wasm/libtiny.a, for a WebAssembly build to link; None, or why it was not built."""
    emcc, emar = emsdk_tool("emcc"), emsdk_tool("emar")
    if emcc is None or emar is None:
        return "emcc and emar not found (source emsdk_env.sh, or set EMSDK)"
    d = BUILD / "wasm"
    d.mkdir(parents=True, exist_ok=True)
    r = run([emcc, "-O1", "-c", str(FFI / "tiny.c"), "-o", str(d / "tiny.o")])
    if r.returncode == 0:
        (d / "libtiny.a").unlink(missing_ok=True)
        r = run([emar, "rcs", str(d / "libtiny.a"), str(d / "tiny.o")])
    return None if r.returncode == 0 else f"tests/ffi/tiny.c did not build for WebAssembly:\n{r.stdout}{r.stderr}"


def msvc_env() -> dict[str, str] | None:
    """MSVC's environment (vcvars64.bat), which setuptools needs to build a cffi module here."""
    vswhere = Path(os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)"), "Microsoft Visual Studio", "Installer", "vswhere.exe")
    if not vswhere.exists():
        return None
    r = run([str(vswhere), "-latest", "-products", "*", "-property", "installationPath"])
    vcvars = Path(r.stdout.strip(), "VC", "Auxiliary", "Build", "vcvars64.bat")
    if not vcvars.exists():
        return None
    # a batch file of its own: cmd's quoting of a command line with quotes inside is not Python's
    BUILD.mkdir(parents=True, exist_ok=True)
    bat = BUILD / "vcvars_env.bat"
    bat.write_text(f'@call "{vcvars}" >nul\r\n@set\r\n', encoding="mbcs")
    r = subprocess.run(["cmd", "/c", str(bat)], capture_output=True, text=True, encoding="mbcs", errors="replace")
    env = dict(line.split("=", 1) for line in r.stdout.splitlines() if "=" in line and not line.startswith("="))
    if not any(k.upper() == "INCLUDE" for k in env):
        return None
    env["DISTUTILS_USE_SDK"] = "1"
    env["MSSdk"] = "1"
    return env


def have_cffi() -> bool:
    if run([sys.executable, "-c", "import cffi"]).returncode != 0:
        return False
    require_oracle("tests/ffi_test.py")   # CPython's cffi is the oracle: 3.14's
    return True


def build_cpython_modules() -> str | None:
    """CPython's modules, built with cffi in build/ffi-cpython/: the build files and the
    header copied there, each build file run from there with cffi's default tmpdir (the
    directory it is run from, which its relative directories are read against, as running
    `python tiny_build.py` in tests/ffi would); None, or why they were not built."""
    CPYTHON.mkdir(parents=True, exist_ok=True)
    for f in list(FFI.glob("*_build.py")) + list(FFI.glob("*.h")):
        shutil.copy2(f, CPYTHON / f.name)
    env = dict(os.environ)
    if sys.platform == "win32":
        menv = msvc_env()
        if menv is None:
            return "MSVC not found: CPython's cffi needs it to build the modules"
        env = menv
    for build_file in CPYTHON_BUILD_FILES:
        code = "import runpy, sys; runpy.run_path(sys.argv[1])['ffibuilder'].compile(verbose=False)"
        r = run([sys.executable, "-c", code, build_file], env=env, cwd=CPYTHON)
        if r.returncode != 0:
            return f"cffi did not build {build_file}:\n{r.stdout}{r.stderr}"
    # the library beside the extension module (Windows looks there), or on LD_LIBRARY_PATH
    for name in ("tiny.dll", "libtiny.so", "libtiny.dylib"):
        if (BUILD / name).exists():
            shutil.copy2(BUILD / name, CPYTHON / name)
    return None


def cpython_env() -> dict[str, str]:
    # (the compatibility package, for a program that uses the fixed-width types)
    env = {**os.environ, "PYTHONPATH": os.pathsep.join([str(CPYTHON), str(ROOT / "cpython-compat")])}
    if sys.platform != "win32":
        env["LD_LIBRARY_PATH"] = str(CPYTHON) + os.pathsep + env.get("LD_LIBRARY_PATH", "")
        env["DYLD_LIBRARY_PATH"] = str(CPYTHON)
    return env


def outcome(r: subprocess.CompletedProcess[str], program: str) -> dict[str, object]:
    """What is compared of a run: stdout, the exit status, the error line and its line number."""
    lines = [l for l in r.stderr.splitlines() if l.strip()]
    error = lines[-1].strip() if r.returncode != 0 and lines else ""
    if program == "dlopen":   # (where the library is, and what the system says of one that is not there)
        error = error.replace(os.environ["TINY_LIBRARY"], "TINY").partition("': ")[0]
    at = re.findall(rf'File "[^"]*{re.escape(program)}\.py", line (\d+)', r.stderr)
    out: dict[str, object] = {"stdout": r.stdout, "status": r.returncode, "error": error, "line": int(at[-1]) if at and r.returncode != 0 else 0}
    if program == "callbacks":
        # what a callback's exceptions print: each heading (without the function's address, which
        # compiled code leaves out) and the exception
        kept = re.findall(r'^(?:Exception ignored .*|extern "Python": .*|\w+: .*)$', re.sub(r" at 0x[0-9a-fA-F]+", "", r.stderr), re.M)
        out["printed"] = kept
    return out


def with_enums(program: str, want: dict[str, object], *, signed: bool) -> dict[str, object]:
    """want, a program's outcome with either kind of enums, with this one's lines (ENUMS)."""
    if program not in ENUMS:
        return want
    at, unsigned_lines, int_lines = ENUMS[program]
    old, new = (unsigned_lines, int_lines) if signed else (int_lines, unsigned_lines)
    lines = str(want["stdout"]).split("\n")
    if lines[at:at + len(old)] != old or new and lines[at:at + len(new)] == new:
        return want
    return {**want, "stdout": "\n".join(lines[:at] + new + lines[at + len(old):])}


def source_of(program: str) -> Path:
    """archive, untyped and apart are programs of a directory (and a project file) of their own."""
    return FFI / program / f"{program}.py" if program in ("archive", "untyped", "apart") else FFI / f"{program}.py"


def cpython_outcomes() -> dict[str, dict[str, object]]:
    env = cpython_env()
    out = {}
    for program in COMPARED:
        out[program] = outcome(run([sys.executable, str(source_of(program))], env=env), program)
    for what, n in ARGS:
        out[f"args {what} {n}"] = outcome(run([sys.executable, str(FFI / "args.py"), what, str(n)], env=env), "args")
    return out


def default_toolchains() -> list[str]:
    out = []
    if shutil.which("clang++"):
        out.append("clang")
    vswhere = Path(os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)"),
                   "Microsoft Visual Studio", "Installer", "vswhere.exe")
    if vswhere.exists():
        out.append("msvc")
    return out


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--cc", action="append", default=[])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--modules", action="store_true", help="build with C++20 modules (snakehead build --cxx-modules; the header form is the default)")
    ap.add_argument("--no-modules", action="store_true", help="the header form explicitly (the default)")
    ap.add_argument("--update-expected", action="store_true", help="write tests/ffi/expected.json from CPython's cffi")
    args = ap.parse_args()
    toolchains = args.cc or default_toolchains()
    # where dlopen.py finds the library, which it says to neither side by itself
    os.environ["TINY_LIBRARY"] = str(BUILD / {"win32": "tiny.dll", "darwin": "libtiny.dylib"}.get(sys.platform, "libtiny.so"))
    form = ["--config=build.cxx-modules=true"] if args.modules else []
    why = build_tiny()
    if why is None and "wasm" in toolchains:
        why = build_tiny_wasm()
    if why is not None:
        print(f"FAIL {why}")
        return 1
    expected = json.loads(EXPECTED.read_text(encoding="utf-8")) if EXPECTED.exists() else {}
    ok = True
    rows = ["| program | toolchain | result |", "|---|---|---|"]

    def row(program: str, cc: str, good: bool, text: str, detail: str = "") -> None:
        nonlocal ok
        ok = ok and good
        rows.append(f"| {program} | {cc} | {text} |")
        if not good and detail:
            sys.stderr.write(detail)

    if have_cffi():
        why = build_cpython_modules()
        if why is not None:
            print(f"FAIL {why}")
            return 1
        # (expected.json has the outcome with unsigned enums, on every system)
        reference = {p: with_enums(p, o, signed=False) for p, o in cpython_outcomes().items()}
        source = "CPython"
        if args.update_expected:
            EXPECTED.write_text(json.dumps(reference, indent=1, sort_keys=True) + "\n", encoding="utf-8", newline="\n")
            print(f"wrote {EXPECTED.relative_to(ROOT)}")
            expected = reference
        current = reference == expected
        row("expected.json", "CPython", current, "current" if current else "OUT OF DATE (--update-expected)",
            f"--- CPython\n{json.dumps(reference, indent=1)}\n--- expected.json\n{json.dumps(expected, indent=1)}\n")
    elif expected:
        reference = expected
        source = "expected.json (cffi is not installed)"
    else:
        print("FAIL cffi is not installed and tests/ffi/expected.json is missing")
        return 1
    rows.insert(0, f"The CPython side: {source}.\n")

    r = run([str(args.snakehead), "check", "-X", "emit-annotated", str(source_of("untyped"))])
    good = r.returncode == 0 and r.stdout == (FFI / "untyped" / "annotated.py").read_text(encoding="utf-8")
    row("untyped (inference)", "-", good, "the hints of annotated.py" if good else "OTHER HINTS", f"--- inferred\n{r.stdout}{r.stderr}\n")

    for cc in toolchains:
        out = BUILD / (cc.replace("=", "-").replace("/", "-").replace("\\", "-").replace(":", "") + ("" if args.modules else "-headers"))
        wasm = cc == "wasm"

        def run_exe(exe: str, src: Path, *pargs: str) -> subprocess.CompletedProcess[str]:
            if not exe.endswith(".js"):
                return run([exe, *pargs])
            # WebAssembly: node runs it; a fault's wasm offset is turned into the Python line by
            # `snakehead run` (as tests/corpus_test.py does)
            r = run([os.environ.get("EMSDK_NODE") or "node", exe, *pargs])
            if "wasm offset" in r.stderr:
                r = run([str(args.snakehead), "run", str(src), *compiled_by(cc), "--build-dir", str(out), *form, "--", *pargs])
            return r

        def without_libraries(exe: str, src: Path, cc: str, out: Path, wasm: bool) -> None:
            """A system whose programs load no library: ffi.dlopen raises OSError (elsewhere than on the web, the
            runtime compiled as for such a system)."""
            if not wasm:
                if not sys.platform.startswith("linux"):
                    return
                env = {**os.environ, "SNAKEHEAD_CLANG_FLAGS": "-DSNAKEHEAD_FFI_NO_LIBRARIES=1"}
                b = run([str(args.snakehead), "build", str(src), *compiled_by(cc), "--build-dir", str(out) + "-none", *form], env=env)
                if b.returncode != 0:
                    row("dlopen_optional (no libraries)", cc, False, "BUILD FAILED", b.stdout + b.stderr)
                    return
                exe = b.stdout.strip().splitlines()[-1]
            r = run_exe(exe, src)
            good = r.returncode == 0 and r.stdout == "without OSError\n42\nwithout OSError\nTrue\nend\n"
            row("dlopen_optional (no libraries)", cc, good, "OSError when it runs" if good else "OTHER", r.stdout + r.stderr)

        for program in (*COMPARED, "args", "missing", "overflow", "released", "stale", "destructors_end", "drift", "archive"):
            if program in ("shared_lists", "lend_threads", "handles_threads", "destructors_threads", "waits_threads", "dlopen_threads", "dlopen_race") and wasm:   # no threads there (SPEC.md 5.3)
                continue
            if program == "macros" and not wasm and not sys.platform.startswith("linux"):   # (looked up: on ELF alone)
                continue
            if program == "archive" and wasm:
                continue
            src = source_of(program)
            b = run([str(args.snakehead), "build", str(src), *compiled_by(cc), "--build-dir", str(out), *form])
            if program == "missing" and wasm:
                # linked statically: a function the library does not have does not link (as cffi's)
                good = b.returncode != 0 and "tiny_absent" in b.stdout + b.stderr
                row(program, cc, good, "a link error (as cffi's)" if good else "LINKED", b.stdout + b.stderr)
                continue
            if program == "dlopen" and wasm:
                # (dlopen_optional.py is the program that goes on without the library)
                continue
            if program == "dlopen_optional" and b.returncode == 0:
                without_libraries(b.stdout.strip().splitlines()[-1], src, cc, out, wasm)
                if wasm:
                    continue
            if program == "drift":
                # the C of the module checks the cdef against the header: each line that differs
                text = b.stdout + b.stderr
                good = (b.returncode != 0
                        and "drift_build.py:10: the cdef says TINY_LIMIT is 5" in text
                        and "drift_build.py:11: struct tiny_stat has other members in the header" in text
                        and "drift_build.py:12: the cdef declares signed char r in tiny_rgb" in text
                        and "drift_build.py:7: the cdef declares typedef uint64_t tiny_flags" in text
                        and "drift_build.py:9: the cdef declares long (*tiny_load)(void)" in text)
                row(program, cc, good, "does not build: the lines of the typedef, the function, the constant and the structs" if good else "BUILT", text)
                continue
            if b.returncode != 0:
                row(program, cc, False, "BUILD FAILED", b.stdout + b.stderr)
                continue
            exe = b.stdout.strip().splitlines()[-1]
            if program in COMPARED:
                got = outcome(run_exe(exe, src), program)
                msvc_target = sys.platform == "win32" and not wasm and not cc.startswith("gcc")
                want = with_enums(program, reference[program], signed=msvc_target)
                if wasm:
                    want = with_32_bits(program, want)
                same = got == want and got["status"] == (1 if program in FAILING else 0)
                row(program, cc, same, "same as CPython" if same else "DIFFERENT", f"--- CPython\n{want}\n--- compiled\n{got}\n")
                if program == "tiny" and same and not wasm:
                    # the library is next to the executable, which opens it there: both moved
                    # elsewhere still run (no path of the build machine in the program)
                    moved = out / "moved"
                    shutil.rmtree(moved, ignore_errors=True)
                    moved.mkdir(parents=True)
                    lib = next(p for p in Path(exe).parent.iterdir() if p.name in ("tiny.dll", "libtiny.so", "libtiny.dylib"))
                    shutil.copy2(exe, moved)
                    shutil.copy2(lib, moved)
                    m = outcome(run([str(moved / Path(exe).name)]), program)
                    good = m == want
                    row("tiny (moved)", cc, good, "same, from another directory" if good else "DIFFERENT", f"--- moved: {m}\n")
                if program in STRESSED and same and cc == "clang":
                    env = {**os.environ, "SNAKEHEAD_CLANG_FLAGS": (os.environ.get("SNAKEHEAD_CLANG_FLAGS", "") + " " + STRESS).strip()}
                    b = run([str(args.snakehead), "build", str(src), *compiled_by(cc), "--build-dir", str(out) + "-stress", *form], env=env)
                    s = outcome(run([b.stdout.strip().splitlines()[-1]]), program) if b.returncode == 0 else {}
                    want = with_enums(program, want, signed=True)
                    row(f"{program} (stress)", cc, s == want, "same, collecting at every safe point" if s == want else "DIFFERENT",
                        f"--- stress: {s}\n{b.stderr}")
                    if program in ("handles", "slices", "destructors", "destructor_calls", "dlopen"):
                        b = run([str(args.snakehead), "build", str(src), *compiled_by(cc), "--build-dir", str(out) + "-stress-mini", '--config=build.gc="mini"', *form], env=env)
                        s = outcome(run([b.stdout.strip().splitlines()[-1]]), program) if b.returncode == 0 else {}
                        row(f"{program} (stress, mini)", cc, s == want, "same, with the mini collector" if s == want else "DIFFERENT",
                            f"--- stress, mini: {s}\n{b.stderr}")
                    if "_threads" not in program and program != "dlopen_race":   # (nothing moves in a program with threads)
                        b = run([str(args.snakehead), "build", str(src), *compiled_by(cc), "--build-dir", str(out) + "-generational", '--config=build.gc="generational"', *form],
                                env={**env, "SNAKEHEAD_CLANG_FLAGS": GENERATIONAL})
                        s = outcome(run([b.stdout.strip().splitlines()[-1]], env={**os.environ, **OFTEN}), program) if b.returncode == 0 else {}
                        row(f"{program} (generational)", cc, s == want, "same, moving the young every 2 KiB" if s == want else "DIFFERENT", f"--- generational: {s}\n{b.stderr}")
            elif program == "args":
                bad = []
                for what, n in ARGS:
                    got = outcome(run_exe(exe, src, what, str(n)), "args")
                    want = reference[f"args {what} {n}"]
                    if got != want:
                        bad.append(f"--- args {what} {n}\nCPython:  {want}\ncompiled: {got}\n")
                row(f"args ({len(ARGS)} cases)", cc, not bad, "same error line, at the same line" if not bad else "DIFFERENT", "".join(bad))
            elif program == "archive":
                got = outcome(run_exe(exe, src), program)
                good = got["status"] == 0 and got["stdout"] == "0\n42\n"
                row(program, cc, good, "linked from the static archive" if good else "DIFFERENT", f"--- compiled\n{got}\n")
            elif program == "released":
                got = outcome(run_exe(exe, src), program)
                gone = "cdata used after ffi.release() of the buffer it is in"
                good = got["status"] == 0 and str(got["stdout"]).splitlines()[-8:] == [
                    gone, gone, *(f"{what} RuntimeError {gone}" for what in ("kept", "kept =", "p", "p[1]")),
                    "ps IndexError index too large for cdata 'tiny_rgb[]' (expected 0 < 0)", "bytearray(b'')"]
                # what a slice and a buffer made before the release are asked: every line but the first and the last two
                asked = [l for l in str(got["stdout"]).splitlines()[1:18]]
                good = good and len(asked) == 17 and all(l.endswith(f" RuntimeError {gone}") for l in asked)
                # and its cdata given to a C function
                given = [l for l in str(got["stdout"]).splitlines() if " to C " in l]
                good = good and given == [f"{what} to C RuntimeError {gone}" for what in ("p", "p + 1", "c[1]")]
                row(program, cc, good, "refused, what was made from the buffer too" if good else "DIFFERENT", f"--- compiled\n{got}\n")
            elif program == "stale":
                got = outcome(run_exe(exe, src), program)
                none = "ffi.from_handle(): the address is no handle's: the cdata that ffi.new_handle() gave has to be kept while C has it"
                good = got["status"] == 0 and str(got["stdout"]).splitlines()[:3] == ["alive", none, none]
                row(program, cc, good, "refused, an address that is no handle's" if good else "DIFFERENT", f"--- compiled\n{got}\n")
                if cc == "clang":
                    # a handle that nothing keeps is collected, by either collector
                    for name, gc in (("stress", []), ("stress, mini", ['--config=build.gc="mini"'])):
                        env = {**os.environ, "SNAKEHEAD_CLANG_FLAGS": (os.environ.get("SNAKEHEAD_CLANG_FLAGS", "") + " " + STRESS).strip()}
                        b = run([str(args.snakehead), "build", str(src), *compiled_by(cc), "--build-dir", str(out) + "-stress" + ("-mini" if gc else ""), *gc, *form], env=env)
                        s = outcome(run([b.stdout.strip().splitlines()[-1]]), program) if b.returncode == 0 else {}
                        good = str(s.get("stdout")).splitlines() == ["alive", none, none, "collected alive"]
                        row(f"stale ({name})", cc, good, "the dead handles collected" if good else "DIFFERENT", f"--- {s}\n{b.stderr}")
            elif program == "destructors_end":
                got = outcome(run_exe(exe, src), program)
                good = got["status"] == 0 and str(got["stdout"]).splitlines() == [
                    "closing 2 1", "end 7", "closing 7 1", "closing 4 1", "closing 5 1", "closing 3 1", "closing 1 1"]
                row(program, cc, good, "each called at the end, the last made first" if good else "DIFFERENT", f"--- compiled\n{got}\n")
            elif program == "missing":
                got = outcome(run_exe(exe, src), program)
                good = (got["status"] == 1 and got["stdout"] == "0\n" and got["line"] == 9
                        and got["error"] == "AttributeError: cffi library '_tiny_missing' has no function 'tiny_absent': its libraries do not define it")
                row(program, cc, good, "AttributeError at the call (a weak symbol)" if good else "DIFFERENT", f"--- compiled\n{got}\n")
            else:
                got = outcome(run_exe(exe, src), program)
                good = got["status"] == 0 and got["stdout"] == "9223372032559808512\n18446744073709551615\n"
                row(program, cc, good, "the int, as CPython's" if good else "DIFFERENT", f"--- compiled\n{got}\n")
    if args.no_modules:
        rows.insert(0, "Built without C++ modules (--cxx-modules=off).\n")
    print("\n".join(rows))
    print("\nAll as expected." if ok else "\n**Differences found.**")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
