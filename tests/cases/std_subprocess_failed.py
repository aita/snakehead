"""check_output() with an input of None, the repr of the exceptions with a command, and what a start that fails
halfway leaves open: nothing."""

import io
import os
import subprocess
from subprocess import PIPE, CalledProcessError, TimeoutExpired


def empty() -> None:
    print(subprocess.check_output(["cat"], input=None), repr(subprocess.check_output(["cat"], input=None, text=True)))
    for data in [None, b"y"]:
        print(subprocess.check_output(["cat"], input=data))
    for text in [None, "z"]:
        print(repr(subprocess.check_output(["cat"], input=text, encoding="utf-8")))
    print(subprocess.check_output(["cat"], stdin=subprocess.DEVNULL), subprocess.check_output(["cat"], input=b"x"))
    try:
        subprocess.check_output(["cat"], input=None, stdin=subprocess.DEVNULL)
    except ValueError as e:
        print(e)


def shown() -> None:
    for e in [CalledProcessError(1, ["false"]), CalledProcessError(-9, "a b"), CalledProcessError(2, ["a"], output=b"out", stderr=b"err")]:
        print(repr(e), e, len(e.args), e.output, e.stderr)
    for t in [TimeoutExpired(["sleep", "9"], 0.5), TimeoutExpired("sleep 9", 2)]:
        print(repr(t), t, len(t.args), t.output)
    try:
        subprocess.run(["false"], check=True)
    except CalledProcessError as e:
        print(repr(e))
    try:
        subprocess.run(["sleep", "9"], timeout=0.01, capture_output=True)
    except TimeoutExpired as e:
        print(repr(e))


def start(case: int) -> None:
    if case == 0:
        subprocess.Popen(["cat"], stdin=PIPE, stdout=io.BytesIO())
    elif case == 1:
        subprocess.Popen(["cat"], stdin=PIPE, stdout=PIPE, stderr=io.BytesIO())
    elif case == 2:
        subprocess.Popen(["no-such-program"], stdin=PIPE, stdout=PIPE, stderr=PIPE)
    elif case == 3:
        subprocess.Popen(["cat"], stdin=PIPE, stdout=io.BytesIO(), text=True)
    elif case == 4:
        subprocess.Popen(["cat"], stdin=PIPE, stdout=PIPE, stderr=io.BytesIO(), text=True)
    elif case == 5:
        subprocess.Popen(["no-such-program"], stdin=PIPE, stdout=PIPE, stderr=PIPE, text=True)
    else:
        subprocess.run(["cat"], input=b"a", stdout=io.BytesIO())


def leaks() -> None:
    fds = "/proc/self/fd" if os.path.exists("/proc/self/fd") else "/dev/fd"
    for case in range(7):
        before = len(os.listdir(fds))
        told = ""
        for _ in range(20):
            try:
                start(case)
            except (OSError, ValueError) as e:
                told = f"{type(e).__name__}: {e}"
        print(case, told, "descriptors left:", len(os.listdir(fds)) - before)


empty()
shown()
leaks()
