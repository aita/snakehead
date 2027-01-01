# SPDX-License-Identifier: MIT
"""Prints the C++ of programs from their trees (`snakehead emit cpp -X dump-cpp-tree`), as the OCaml
compiler prints it: docs/design/self-hosting.md.

    print_cpp.py [--trees | --no-digests] [--repeat N] LIST

LIST is a file of lines `TREE DIR`: the program whose trees are in the JSON file TREE is written to
the directory DIR, which exists. With --trees, what is written is each module's tree printed whole
and split in each way, as compiler/ocaml/tests/cpp_tree/replay.ml writes them. The function digests are
compared with those in the tree, but with --no-digests. The last line is the seconds spent; with --repeat N each step but
reading is done N times and the fastest is taken."""

from __future__ import annotations

import sys
from time import perf_counter

from base.hostio import read_text, write_text
from cpp.emit import FuncRecord, LambdaRecord, Printed, StmtRecord, function_digests, print_file
from cpp.generate import Generator, OutFile
from cpp.spelling import give, names_of
from cpp.split import split, split_module
from cpp.tree_json import Module, Program, read_program


def with_records(p: Printed) -> str:
    """A printed file, its records after it."""
    out = [p.text]
    for rec in p.records:
        match rec:
            case FuncRecord(line, last, def_line, name, machine):
                out.append(f"{'c' if machine else 'f'} {line} {last} {def_line} {name}\n")
            case LambdaRecord(line, last):
                out.append(f"l {line} {last}\n")
            case StmtRecord(line, id):
                out.append(f"{line} {id}\n")
    return "".join(out)


def tree_files(m: Module) -> list[OutFile]:
    out = [OutFile(m.name + ".whole", with_records(print_file(m.tree)))]
    for members in (True, False):
        start = m.name + (".1." if members else ".0.")
        two = split(m.tree, members, m.name + ".hpp", [i + ".hpp" for i in m.imports], m.closure)
        two = give([], names_of(m.namespace, m.tree), two)
        out.append(OutFile(start + "h", with_records(print_file(two.header))))
        out.append(OutFile(start + "s", with_records(print_file(two.source))))
        two = give([], names_of(m.namespace, m.tree), split_module(m.tree, members))
        out.append(OutFile(start + "i", with_records(print_file(two.header))))
        out.append(OutFile(start + "m", with_records(print_file(two.source, True))))
    return out


def wrong_digests(p: Program) -> int:
    """The number of functions whose digest is not the OCaml printer's."""
    wrong = 0
    for m in p.mods:
        got = function_digests(m.tree)
        if len(got) != len(m.digests):
            print(f"{m.name}: {len(got)} functions, not {len(m.digests)}")
            wrong += 1
            continue
        for a, b in zip(got, m.digests):
            if a.name != b.name or a.digest != b.digest:
                print(f"{m.name}: {b.name}: digest {b.digest}, got {a.name} {a.digest}")
                wrong += 1
    return wrong


def main() -> None:
    # (the passes walk trees: as deep as the native stack holds)
    sys.setrecursionlimit(100_000)
    args = sys.argv[1:]
    trees = len(args) > 0 and args[0] == "--trees"
    digests = not (len(args) > 0 and args[0] == "--no-digests")
    if trees or not digests:
        args = args[1:]
    repeat = 1
    if len(args) == 3 and args[0] == "--repeat":
        repeat = int(args[1])
        args = args[2:]
    if len(args) != 1:
        print("usage: print_cpp.py [--trees | --no-digests] [--repeat N] LIST")
        sys.exit(2)
    # reading, decoding, printing, the digests
    total = [0.0, 0.0, 0.0, 0.0]
    programs = 0
    wrong = 0
    for job in read_text(args[0]).splitlines():
        tree, _space, directory = job.partition(" ")
        t = perf_counter()
        text = read_text(tree)
        total[0] += perf_counter() - t
        best = [1e9, 1e9, 1e9]
        files: list[OutFile] = []
        for _ in range(repeat):
            t = perf_counter()
            p = read_program(text)
            best[0] = min(best[0], perf_counter() - t)
            t = perf_counter()
            if trees:
                files = []
                for m in p.mods:
                    files.extend(tree_files(m))
            else:
                files = Generator(p).files()
            best[1] = min(best[1], perf_counter() - t)
            t = perf_counter()
            if digests:
                wrong += wrong_digests(p)
            best[2] = min(best[2], perf_counter() - t)
        for i in range(3):
            total[i + 1] += best[i]
        for f in files:
            write_text(directory + "/" + f.name, f.text)
        programs += 1
    print(f"{programs} programs: read {total[0]:.4f} s, decode {total[1]:.4f} s, print {total[2]:.4f} s, digests {total[3]:.4f} s")
    if wrong > 0:
        print(f"{wrong} function digests differ")
        sys.exit(1)


if __name__ == "__main__":
    main()
