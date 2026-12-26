# SPDX-License-Identifier: MIT
"""What each test of an outside suite gives, written down so that it can only get better.

A status file (tests/SUITE.status, or tests/SUITE_ENGINE.status where a suite has engines) is text:

    # comment lines
    [test_list]
    ListTest.test_append same
    ListTest.test_sort differs

A section is a file of the suite, a line one test of it and what it gives, both in the order of their
names. From best to worst:

  same      everything of it runs as under CPython
  part      some of it is refused, and the rest runs as under CPython
  rejected  nothing of it runs
  differs   something runs and gives another result (worse than a refusal: nothing says so)

A test that is worse than the file says fails the run; so does one that is better, or new, or gone:
--update writes what the run gave into the file. A run of some of the tests (--only, --shard) looks at
those alone, and --update changes their lines alone; only a run of every test finds lines that are gone.
What CPython itself does not pass is not listed.
"""
from __future__ import annotations

from pathlib import Path

ORDER = ["differs", "rejected", "part", "same"]  # worst first
Key = tuple[str, str]  # section (the suite's file), test


def read(path: Path) -> dict[Key, str]:
    out: dict[Key, str] = {}
    section = ""
    if path.exists():
        for line in path.read_text(encoding="utf-8").splitlines():
            if line.startswith("[") and line.endswith("]"):
                section = line[1:-1]
            elif line and not line.startswith("#"):
                name, status = line.rsplit(" ", 1)
                if status not in ORDER:
                    raise SystemExit(f"{path}: {line!r}: a status is one of {', '.join(ORDER)}")
                out[section, name] = status
    return out


def write(path: Path, header: str, statuses: dict[Key, str]) -> None:
    lines = [f"# {line}".rstrip() for line in header.splitlines()]
    section = None
    for (s, name), status in sorted(statuses.items()):
        if s != section:
            lines.append(f"[{s}]")
            section = s
        lines.append(f"{name} {status}")
    path.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")


def check(path: Path, header: str, got: dict[Key, str | None], complete: bool, update: bool) -> int:
    """Holds [got] (None: the test is not counted, CPython does not pass it) against the file; prints a
    line for each test that is otherwise, and returns how many there are (with [update], 0: the file is
    written instead). [complete]: [got] holds every test of the suite."""
    known = read(path)
    found = {k: v for k, v in got.items() if v is not None}
    if update:
        keep = {} if complete else {k: v for k, v in known.items() if k not in got}
        write(path, header, {**keep, **found})
        return 0
    faults = []
    for key, status in sorted(found.items()):
        was = known.get(key)
        where = f"{key[0]}: {key[1]}"
        if was is None:
            faults.append(f"FAIL {where}: {status}, and not in {path.name} (--update)")
        elif ORDER.index(status) < ORDER.index(was):
            faults.append(f"FAIL {where}: {status}, was {was}")
        elif status != was:
            faults.append(f"FAIL {where}: {status}, better than {was}: enter it (--update)")
    gone = sorted(k for k in known if k not in found and (complete or k in got))
    faults += [f"FAIL {s}: {name}: in {path.name} and not counted now (--update)" for s, name in gone]
    for line in faults:
        print(line)
    print(f"{len(found)} tests against {path.name}: {len(faults)} otherwise than it says")
    return len(faults)
