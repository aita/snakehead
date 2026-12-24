"""Popen[str] and Popen[bytes] by name: in annotations, in fields, written out in a call; a status that
something else has taken; children that end after the program let go of them; no descriptor left behind."""

import os
import subprocess
from subprocess import PIPE, CompletedProcess, Popen
from typing import IO


class Tool:
    def __init__(self, name: str) -> None:
        self.child: Popen[str] = Popen([name], stdin=PIPE, stdout=PIPE, text=True)
        self.raw: Popen[bytes] | None = None

    def ask(self, text: str) -> str:
        return first(self.child, text)

    def end(self) -> int:
        self.child.communicate()
        self.raw = subprocess.Popen(["true"])
        return self.child.wait() + self.raw.wait()


def first(p: Popen[str], text: str) -> str:
    into: IO[str] | None = p.stdin
    assert into is not None and p.stdout is not None
    into.write(text + "\n")
    into.flush()
    return p.stdout.readline().rstrip("\n")


def sizes(done: list[CompletedProcess[bytes]]) -> list[int]:
    return [len(d.stdout) for d in done]


def open_files() -> int:
    n = 0
    for fd in range(200):
        try:
            os.fstat(fd)
            n += 1
        except OSError:
            pass
    return n


def let_go() -> None:
    for _ in range(5):
        Popen(["sleep", "0.01"])


def main() -> None:
    tool = Tool("cat")
    print(tool.ask("one"), tool.ask("two"), tool.end())
    print(sizes([subprocess.run(["echo", "x" * n], stdout=PIPE) for n in range(3)]))
    p = Popen[bytes](["echo", "written out"], stdout=PIPE)
    print(p.communicate()[0], p.returncode, isinstance(p.returncode, int))
    before = open_files()
    failed = 0
    late = 0
    for i in range(60):
        if i % 3 == 0:
            subprocess.run(["true"], capture_output=True, input=b"x")
        elif i % 3 == 1:
            try:
                subprocess.run(["no-such-program"], capture_output=True)
            except FileNotFoundError:
                failed += 1
        else:
            try:
                subprocess.run(["sleep", "5"], capture_output=True, timeout=0.01)
            except subprocess.TimeoutExpired:
                late += 1
    print(failed, late, open_files() == before)
    let_go()
    print(subprocess.call(["true"]))


main()
