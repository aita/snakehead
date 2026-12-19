# SPDX-License-Identifier: MIT
"""Build and run the TLS prototype (docs/design/vm-modules.md 8.1) with MSVC and clang.

    python tools/dll_tls/run.py [BUILD_DIR]

Each toolchain builds host.exe and module.dll with the options of a Snakehead release build
(-O2, the static C runtime, no exceptions); every host runs with every DLL, the pairs of two
toolchains included. Windows x64 only.
"""
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))


def vcvars_env():
    pf = os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)")
    vswhere = os.path.join(pf, "Microsoft Visual Studio", "Installer", "vswhere.exe")
    root = subprocess.check_output([vswhere, "-latest", "-property", "installationPath"], text=True).strip()
    bat = os.path.join(root, "VC", "Auxiliary", "Build", "vcvars64.bat")
    out = subprocess.check_output(f'cmd /c ""{bat}" >nul 2>nul && set"', text=True)
    env = dict(os.environ)
    for line in out.splitlines():
        k, _, v = line.partition("=")
        if k:
            env[k] = v
    return env


def path_of(env):
    return next(v for k, v in env.items() if k.upper() == "PATH")


def build(out, env):
    src = lambda f: os.path.join(HERE, f)
    cl = shutil.which("cl", path=path_of(env))
    common_cl = ["/nologo", "/O2", "/std:c++20", "/MT", "/EHs-c-", "/D_HAS_EXCEPTIONS=0", "/GR-", "/W3"]
    subprocess.check_call([cl, *common_cl, src("host.cpp"), "/Fe:" + os.path.join(out, "host_msvc.exe"),
                           "/Fo:" + os.path.join(out, "host_msvc.obj")], env=env, cwd=out)
    subprocess.check_call([cl, *common_cl, "/LD", src("module.cpp"), "/Fe:" + os.path.join(out, "module_msvc.dll"),
                           "/Fo:" + os.path.join(out, "module_msvc.obj")], env=env, cwd=out)
    clang = shutil.which("clang++", path=path_of(env))
    if clang is None:
        print("clang++ not found: MSVC only")
        return ["msvc"]
    common_clang = ["-O2", "-std=c++20", "-fno-exceptions", "-fno-rtti", "-fms-runtime-lib=static", "-Wall"]
    subprocess.check_call([clang, *common_clang, src("host.cpp"), "-o", os.path.join(out, "host_clang.exe")], env=env)
    subprocess.check_call([clang, *common_clang, "-shared", src("module.cpp"), "-o", os.path.join(out, "module_clang.dll")],
                          env=env)
    return ["msvc", "clang"]


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else tempfile.mkdtemp(prefix="dll_tls_")
    os.makedirs(out, exist_ok=True)
    env = vcvars_env()
    kinds = build(out, env)
    failed = 0
    for h in kinds:
        for m in kinds:
            print(f"== host {h}, module {m}", flush=True)
            r = subprocess.run([os.path.join(out, f"host_{h}.exe"), f"module_{m}.dll"])
            failed += r.returncode != 0
    print("all ok" if failed == 0 else f"{failed} runs failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
