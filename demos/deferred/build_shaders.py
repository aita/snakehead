# SPDX-License-Identifier: MIT
"""Compiles shaders/*.vert, *.frag and *.comp (GLSL) for the three systems (CPython only).

    python build_shaders.py [--spirv-only] [--check]

glslangValidator (glslang) makes the SPIR-V that Vulkan reads. shadercross (SDL_shadercross, with
DXC) makes the MSL of Metal and the DXIL of Direct3D 12 from it. The results are committed, so a
user of the demo needs neither. --check compares them with what is committed instead. The tools
are found on the PATH, or through GLSLANG and SHADERCROSS.
"""

import argparse
import os
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent / "shaders"
GLSLANG = os.environ.get("GLSLANG", "glslangValidator")
SHADERCROSS = os.environ.get("SHADERCROSS", "shadercross")
STAGES = {".vert": "vertex", ".frag": "fragment", ".comp": "compute"}


def run(*command: str) -> None:
    done = subprocess.run(command, capture_output=True, text=True)
    if done.returncode != 0:
        sys.exit(f"{' '.join(command)}\n{done.stdout}{done.stderr}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--spirv-only", action="store_true")
    parser.add_argument("--check", action="store_true")
    options = parser.parse_args()
    kinds = ["spv"] if options.spirv_only else ["spv", "msl", "dxil"]
    changed = []
    with tempfile.TemporaryDirectory() as scratch:
        for source in sorted(p for p in HERE.iterdir() if p.suffix in STAGES):
            spirv = Path(scratch) / f"{source.name}.spv"
            run(
                GLSLANG,
                "-V",
                "--target-env",
                "vulkan1.0",
                f"-I{HERE}",
                str(source),
                "-o",
                str(spirv),
            )
            for kind in kinds:
                made = Path(scratch) / f"{source.name}.{kind}"
                if kind != "spv":
                    run(
                        SHADERCROSS, str(spirv), "-s", "SPIRV", "-d", kind.upper(),
                        "-t", STAGES[source.suffix], "-e", "main", "-o", str(made),
                    )  # fmt: skip
                target = HERE / kind / made.name
                if not target.exists() or target.read_bytes() != made.read_bytes():
                    changed.append(target.relative_to(HERE.parent).as_posix())
                    if not options.check:
                        target.parent.mkdir(exist_ok=True)
                        target.write_bytes(made.read_bytes())
    print("\n".join(changed) or "up to date")
    if options.check and changed:
        sys.exit("these differ from their source: run build_shaders.py")


if __name__ == "__main__":
    main()
