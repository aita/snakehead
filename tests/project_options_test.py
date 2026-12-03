"""snakehead.build's include_dirs=, defines= and libraries= (the C++ options of a project), with
the engine's C++ core as the library.

    python tests/project_options_test.py [--cc clang|msvc|gcc] [--snakehead PATH]

Builds engine_core (the core with ENGINE_CORE_GC, and the collector) with CMake
(the engine's CMakeLists.txt, ENGINE_CORE_ONLY=ON: no SDL3, so no network), then builds
tests/hosts/core with a snakehead.build generated here (the library's file name differs by
platform) and checks:

- the program, whose driver includes the core's headers through include_dirs=, defines=
  ENGINE_CORE_GC and links engine_core through libraries=, runs and checks a Node2D's world transform;
- a build again compiles and links nothing, a changed define compiles the program's files again
  a changed library links again;
- the profiles: dev by default, build(release=True) builds and runs the release profile (link-time
  optimisation against the CMake library), --dev and --release override it, each profile keeping
  its own cache; release= takes True or False;
- build(runner=...) (tests/hosts/attrs): the generated main hands the script's main to the host's
  runner, with the program's source file only with source_path=True; runner= with main=, and
  source_path= without runner=, are rejected;
- without libraries= the link fails (the options are what supplies the core), and a define that
  is not NAME or NAME=VALUE is rejected by the project file's reader.

GCC (--cc gcc) builds only the header form, which this program's driver supports (it imports
no module). With MSVC the library is the one CMake builds with it too; on Linux CMake takes
clang++ or g++ as the toolchain does. Two jobs at most build the library.
"""
from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPO = ROOT.parent
HOST = ROOT / "tests" / "hosts" / "core"
BASE = ROOT / "build" / "project_options"
WORK = BASE   # a directory of this toolchain's (set in main): its CMake build, project file and copies


def run(cmd: list[str], **kw: object) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, capture_output=True, text=True, **kw)  # type: ignore[call-overload, no-any-return]


def build_library(cc: str) -> Path:
    """Build engine_core with CMake into WORK/cmake; returns the library's file."""
    cmake_dir = WORK / "cmake"
    env = dict(os.environ)
    if sys.platform != "win32":
        env["CXX"] = "g++" if cc.split("=")[0] == "gcc" else "clang++"
    cfg = ["cmake", "-S", str(REPO / "engine"), "-B", str(cmake_dir), "-DENGINE_CORE_ONLY=ON",
           "-DCMAKE_BUILD_TYPE=Release",
           # Snakehead's toolchains link the static runtime on Windows (clang and cl's default)
           "-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded"]
    r = run(cfg, env=env)
    if r.returncode != 0:
        sys.exit(f"cmake configure failed:\n{r.stdout}{r.stderr}")
    r = run(["cmake", "--build", str(cmake_dir), "--config", "Release", "--target", "engine_core", "-j", "2"], env=env)
    if r.returncode != 0:
        sys.exit(f"cmake build failed:\n{r.stdout}{r.stderr}")
    found = [p for name in ("engine_core.lib", "libengine_core.a") for p in cmake_dir.rglob(name)]
    if not found:
        sys.exit("engine_core's library was not built")
    return found[0]


def check_source_lists() -> None:
    """the engine's sources.cmake's list of the core's files is setup.py's (and tests/core/build.py's):
    every .cpp of the engine's core, none missing and none that is not there."""
    text = (REPO / "engine" / "sources.cmake").read_text(encoding="utf-8")
    m = re.search(r"set\(ENGINE_CORE_SOURCES\s+([^)]*)\)", text)
    listed = sorted(m.group(1).split()) if m else []
    on_disk = sorted(f"core/{p.name}" for p in (REPO / "engine" / "core").glob("*.cpp"))
    if listed != on_disk:
        sys.exit(f"sources.cmake's ENGINE_CORE_SOURCES {listed} is not the engine's core/*.cpp {on_disk}")
    print("ok   sources.cmake lists the core's .cpp files")


def project_text(include_dirs: list[str], defines: list[str], libraries: list[str], extra: str = "") -> str:
    def lst(xs: list[str]) -> str:
        return "[" + ", ".join(f'"{x}"' for x in xs) + "]"
    return (f'build(main="{(HOST / "core_run.cpp").as_posix()}",\n'
            f'      include_dirs={lst(include_dirs)},\n'
            f'      defines={lst(defines)},\n'
            f'      libraries={lst(libraries)}{extra})\n')


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--cc", default="clang")
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "bin" / "main.exe")
    args = ap.parse_args()
    global WORK
    headers = args.cc.split("=")[0] == "gcc"
    form = ["--no-modules"] if headers else []
    tag = "".join(c if c.isalnum() or c in "-." else "_" for c in args.cc)
    WORK = BASE / tag
    WORK.mkdir(parents=True, exist_ok=True)
    check_source_lists()
    lib = build_library(args.cc)
    out = WORK / "out"
    if out.exists():
        shutil.rmtree(out)
    # the header the driver finds under an include directory's subdirectory (core_run.cpp)
    marker = WORK / "inc" / "project_options_marker" / "marker.hpp"
    marker.parent.mkdir(parents=True, exist_ok=True)
    marker.write_text("#define PROJECT_OPTIONS_MARKER 1\n", encoding="utf-8")
    # relative paths are relative to the project file: the include directory and the library
    # are written that way, as a project in the repository would
    project = WORK / "snakehead.build"

    def rel(p: Path) -> str:
        return Path(os.path.relpath(p, WORK)).as_posix()

    include = rel(REPO)
    marker_inc = rel(WORK / "inc")
    library = rel(lib)
    program = HOST / "core.py"
    failed = 0

    def check(ok: bool, what: str, detail: str = "") -> None:
        nonlocal failed
        print(("ok   " if ok else "FAIL ") + what)
        if not ok:
            failed += 1
            if detail:
                print(detail)

    def build(defines: list[str], libraries: list[str], include_dirs: list[str] | None = None, extra: str = "",
              more: tuple[str, ...] = ()) -> subprocess.CompletedProcess[str]:
        project.write_text(project_text([include, marker_inc] if include_dirs is None else include_dirs, defines, libraries,
                                        extra), encoding="utf-8")
        return run([str(args.snakehead), "build", str(program), "--project", str(project), "--cc", args.cc,
                    "-o", str(out), "--explain", *form, *more])

    r = build(["ENGINE_CORE_GC"], [library])
    check(r.returncode == 0, "builds with include_dirs, defines and libraries", r.stdout + r.stderr)
    if r.returncode != 0:
        return 1
    exe = r.stdout.strip().splitlines()[-1]
    ran = run([exe])
    check(ran.returncode == 0 and ran.stdout.strip() == "core ok", "the Node2D world transform is as expected",
          ran.stdout + ran.stderr)

    r = build(["ENGINE_CORE_GC"], [library])
    compiled = [ln for ln in r.stdout.splitlines() if ln.startswith(("compile ", "link "))]
    check(r.returncode == 0 and not compiled, "nothing is built again", "\n".join(compiled) + r.stderr)

    r = build(["ENGINE_CORE_GC", "CORE_TEST_EXTRA=1"], [library])
    compiled = [ln for ln in r.stdout.splitlines() if ln.startswith("compile ")]
    check(r.returncode == 0 and "compile core_run.cpp" in compiled and len(compiled) >= 2,
          "a changed define compiles the program's files again", "\n".join(compiled) + r.stderr)

    r = build(["ENGINE_CORE_GC", "CORE_TEST_EXTRA=1"], [library])
    check(r.returncode == 0 and not [ln for ln in r.stdout.splitlines() if ln.startswith(("compile ", "link "))],
          "and then nothing again", r.stdout + r.stderr)

    # a header under a subdirectory of an include directory (a directory listing does not show it)
    marker.write_text("#define PROJECT_OPTIONS_MARKER 2\n", encoding="utf-8")
    r = build(["ENGINE_CORE_GC", "CORE_TEST_EXTRA=1"], [library])
    compiled = [ln for ln in r.stdout.splitlines() if ln.startswith("compile ")]
    check(r.returncode == 0 and compiled == ["compile core_run.cpp"],
          "an edited header under an include directory compiles the unit that includes it, and no other",
          "\n".join(compiled) + r.stderr)
    r = build(["ENGINE_CORE_GC", "CORE_TEST_EXTRA=1"], [library])
    check(r.returncode == 0 and not [ln for ln in r.stdout.splitlines() if ln.startswith(("compile ", "link "))],
          "and then nothing again", r.stdout + r.stderr)

    # a library at another path is linked again (no compile)
    (WORK / "copy").mkdir(exist_ok=True)
    copy = WORK / "copy" / lib.name
    shutil.copyfile(lib, copy)
    r = build(["ENGINE_CORE_GC", "CORE_TEST_EXTRA=1"], [rel(copy)])
    lines = r.stdout.splitlines()
    check(r.returncode == 0 and any(ln.startswith("link ") for ln in lines),
          "another library is linked", r.stdout + r.stderr)
    r = build(["ENGINE_CORE_GC", "CORE_TEST_EXTRA=1"], [rel(copy)])
    check(r.returncode == 0 and not [ln for ln in r.stdout.splitlines() if ln.startswith(("compile ", "link "))],
          "and then nothing again", r.stdout + r.stderr)
    # other contents at the same path: linked again (here a library without the core, which fails)
    gc_lib = next(lib.parent.glob("*engine_gc.*"), None)
    if gc_lib is not None:
        shutil.copyfile(gc_lib, copy)
        r = build(["ENGINE_CORE_GC", "CORE_TEST_EXTRA=1"], [rel(copy)])
        check(r.returncode != 0 and any(ln.startswith("link ") for ln in r.stdout.splitlines()),
              "a library changed at its path is linked again", r.stdout + r.stderr)
        shutil.copyfile(lib, copy)
        r = build(["ENGINE_CORE_GC", "CORE_TEST_EXTRA=1"], [rel(copy)])
        check(r.returncode == 0 and any(ln.startswith("link ") for ln in r.stdout.splitlines()),
              "and again when it is put back", r.stdout + r.stderr)

    r = build(["ENGINE_CORE_GC"], ["no_such_dir/no_such_library"])
    check(r.returncode != 0 and "no_such_library" in r.stdout + r.stderr, "a library that is not there fails the link",
          r.stdout + r.stderr)

    r = build(["ENGINE_CORE_GC"], [])
    check(r.returncode != 0, "without libraries= the link fails")

    r = build([], [library])
    check(r.returncode != 0, "without defines= ENGINE_CORE_GC the build fails (a core Object is opaque then)")

    r = build(["1BAD"], [library])
    check(r.returncode != 0 and "defines= takes NAME or NAME=VALUE" in r.stderr, "a define that is not a name is rejected",
          r.stderr)

    # the profiles: dev by default, build(release=True) the release profile (optimised, with
    # link-time optimisation, against the library CMake built), --dev and --release over it; each
    # profile builds in its own directory
    def profile_of(r: subprocess.CompletedProcess[str]) -> str:
        return Path(r.stdout.strip().splitlines()[-1]).parent.name.rsplit("-", 1)[-1] if r.returncode == 0 else "failed"

    r = build(["ENGINE_CORE_GC"], [library])
    check(profile_of(r) == "dev", "the default profile is dev", r.stdout + r.stderr)
    r = build(["ENGINE_CORE_GC"], [library], extra=",\n      release=True")
    ran = run([r.stdout.strip().splitlines()[-1]]) if r.returncode == 0 else None
    check(profile_of(r) == "release" and ran is not None and ran.stdout.strip() == "core ok",
          "build(release=True) builds and runs the release profile", r.stdout + r.stderr)
    r = build(["ENGINE_CORE_GC"], [library], extra=",\n      release=True", more=("--dev",))
    check(profile_of(r) == "dev" and not [ln for ln in r.stdout.splitlines() if ln.startswith(("compile ", "link "))],
          "--dev overrides it, with dev's cache kept", r.stdout + r.stderr)
    r = build(["ENGINE_CORE_GC"], [library], more=("--release",))
    check(profile_of(r) == "release" and not [ln for ln in r.stdout.splitlines() if ln.startswith(("compile ", "link "))],
          "--release builds the release profile, with its cache kept", r.stdout + r.stderr)
    r = build(["ENGINE_CORE_GC"], [library], extra=',\n      release="yes"')
    check(r.returncode != 0 and "release must be True or False" in r.stderr, "release= takes True or False", r.stderr)

    # build(runner=...): the generated main hands the script's main to the host
    # (tests/hosts/attrs), with the program's source file only with source_path=True
    attrs = ROOT / "tests" / "hosts" / "attrs"
    runner_project = WORK / "runner" / "snakehead.build"
    runner_project.parent.mkdir(parents=True, exist_ok=True)

    def runner_build(extra: str, *more: str) -> subprocess.CompletedProcess[str]:
        runner_project.write_text(
            f'build(runner="shapes::run_program"{extra})\n'
            f'sources("{(attrs / "shapes.cppm").as_posix()}")\n'
            f'stubgen_files("{(attrs / "shapes.snkstub").as_posix()}")\n', encoding="utf-8")
        return run([str(args.snakehead), "build", str(attrs / "attrs.py"), "--project", str(runner_project), "--cc", args.cc,
                    "-o", str(WORK / "runner" / "out"), *more])

    def main_text() -> str:
        found = list((WORK / "runner" / "out").rglob("attrs_main.cpp"))
        return found[0].read_text(encoding="utf-8") if found else ""

    if not headers:   # the host is a C++ module
        r = runner_build("")
        ran = run([r.stdout.strip().splitlines()[-1]]) if r.returncode == 0 else None
        check(r.returncode == 0 and "shapes::run_program(attrs::main, argc, argv, nullptr)" in main_text()
              and ran is not None and ran.returncode == 0 and "program: (none)" in ran.stderr,
              "runner=: the generated main calls the host's runner, with no source path by default",
              r.stdout + r.stderr + main_text())
        r = runner_build(", source_path=True")
        ran = run([r.stdout.strip().splitlines()[-1]]) if r.returncode == 0 else None
        source = (attrs / "attrs.py").resolve().as_posix()
        check(r.returncode == 0 and source in main_text() and ran is not None and source in ran.stderr,
              "source_path=True: the runner gets the program's source file", r.stdout + r.stderr + main_text())
    r = runner_build(', main="x.cpp"')
    check(r.returncode != 0 and "takes runner= or main=, not both" in r.stderr, "runner= with main= is rejected", r.stderr)
    runner_project.write_text("build(source_path=True)\n", encoding="utf-8")
    r = run([str(args.snakehead), "build", str(attrs / "attrs.py"), "--project", str(runner_project), "--cc", args.cc,
             "-o", str(WORK / "runner" / "out")])
    check(r.returncode != 0 and "source_path= only with runner=" in r.stderr, "source_path= without runner= is rejected",
          r.stderr)

    print(f"{'all' if not failed else 'not all'} project option checks passed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
