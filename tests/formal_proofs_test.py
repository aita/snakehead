# SPDX-License-Identifier: MIT
"""The proofs themselves (formal/): built with Rocq, with nothing left unproved.

- `dune build --root formal` accepts every file;
- no theory holds an Admitted or an axiom of its own, and the main theorems rest on nothing but
  Rocq's primitive floats and integers (Print Assumptions);
- compiler/ocaml/src/formal/extracted/formal_hir.ml(i), which snakehead-formal is built with, is what the
  proofs extract to (but for white space: another Rocq 9 may wrap the lines elsewhere). --update
  writes it.

Needs Rocq 9 and dune 3.21 or later (formal/README.md, "Building"). tests/formal_test.py, which
runs the extracted checks on the test programs, needs neither.

    python tests/formal_proofs_test.py [--update]
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FORMAL = ROOT / "formal"
BUILT = FORMAL / "_build" / "default"

THEOREMS = {
    "Soundness": ["soundness", "call_never_stuck", "exec_keeps"],
    "Checker": ["check_program_sound"],
    "Raises": ["raises_sound", "no_unbound_read"],
    "Escape": ["escape_sound", "frame_objects_unreferenced"],
    "Reuse": ["reuse_sound", "eval_expr_reads"],
    "Effects": ["effects_sound", "pure_sound", "ordered_sound", "noalloc_sound"],
    "Unset": ["unset_sound"],
    "Owner": ["owner_sound"],
    "LowBits": ["low_ok_sound", "llow_ok", "mask_sound", "mod_sound", "wrap_sound", "low_bits_sound", "shift_masked_sound"],
    "Bounds": ["binop_sound", "unop_sound", "op_range_sound", "un_range_sound"],
    "Ranges": ["walk_sound", "drift", "ranges_sound"],
    "Linear": ["derive_sound", "refute_sound", "proof_ok_sound", "edge_sound", "bits_sound"],
    "Relations": ["walk_sound", "runs_step", "program_sound"],
    "Frames": ["run_sound", "frames_sound", "quiet_sound"],
    "Generic": ["instance_typed", "generics_sound"],
    "Inference": ["infer_sound", "infer_program_sound", "infer_classes_sound", "infer_classes_refines", "infer_check_func_sound"],
}
# an axiom's line in Print Assumptions: its name first, at the line's start
PRIMITIVE = re.compile(r"(PrimFloat|PrimInt63|Uint63\w*|Uint63Axioms|FloatAxioms|FloatOps)\.")


HEADER = """(* SPDX-License-Identifier: {} *)
(* Generated from the proofs of formal/ by `python tests/formal_proofs_test.py --update`: do not edit. *)
"""


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--update", action="store_true", help="write the extracted OCaml")
    args = ap.parse_args()
    failed = 0
    r = subprocess.run(["dune", "build", "--root", str(FORMAL)], capture_output=True, text=True)
    if r.returncode != 0:
        print(f"FAIL the proofs do not build\n{r.stdout}{r.stderr}")
        return 1
    print("ok   the proofs build")

    for f in sorted((FORMAL / "theories").glob("*.v")):
        text = re.sub(r"\(\*.*?\*\)", "", f.read_text(encoding="utf-8"), flags=re.S)
        for word in re.findall(r"\b(?:Admitted|admit|Axiom|Axioms|Parameter|Parameters|Conjecture|Abort)\b", text):
            print(f"FAIL {f.name}: {word}")
            failed += 1

    with tempfile.TemporaryDirectory() as tmp:
        v = Path(tmp) / "assumptions.v"
        v.write_text("".join(f"From Snakehead.Formal Require {m}.\n" for m in THEOREMS)
                     + "".join(f"Print Assumptions Snakehead.Formal.{m}.{t}.\n" for m, ts in THEOREMS.items() for t in ts), encoding="utf-8")
        r = subprocess.run(["rocq", "c", "-Q", str(BUILT / "theories"), "Snakehead.Formal", str(v)], capture_output=True, text=True)
    names = [m.group(1) for m in re.finditer(r"^([\w.]+)\s*(?::|$)", r.stdout, re.M) if m.group(1) != "Axioms"]
    others = sorted({n for n in names if not PRIMITIVE.match(n)})
    count = sum(map(len, THEOREMS.values()))
    if r.returncode != 0 or others or r.stdout.count("Closed under") + r.stdout.count("Axioms:") != count:
        print(f"FAIL the theorems' assumptions: {', '.join(others)}\n{r.stderr}")
        failed += 1
    else:
        print(f"ok   {count} theorems rest on the primitive floats and integers alone")

    for name, licence in ("formal_hir.ml", "MIT AND PSF-2.0"), ("formal_hir.mli", "MIT"):
        path = ROOT / "compiler" / "ocaml" / "src" / "formal" / "extracted" / name
        extracted = HEADER.format(licence) + (BUILT / "extraction" / name).read_text(encoding="utf-8")
        if args.update:
            path.write_text(extracted, encoding="utf-8", newline="\n")
        elif "".join(path.read_text(encoding="utf-8").split()) != "".join(extracted.split()):
            print(f"FAIL {path.relative_to(ROOT)} is not what the proofs extract to: python tests/formal_proofs_test.py --update")
            failed += 1
            continue
        print(f"ok   {name} is what the proofs extract to")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
