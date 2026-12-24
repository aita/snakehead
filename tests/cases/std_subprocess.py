"""subprocess: run() and what stands on it, Popen's files, communicate(), timeouts, signals and errors."""

import os
import subprocess
import sys
import tempfile
from subprocess import PIPE, STDOUT, CalledProcessError, Popen, TimeoutExpired

SH = "/bin/sh"


def runs() -> None:
    r = subprocess.run([SH, "-c", "echo out; echo err >&2; exit 3"], capture_output=True, text=True)
    print(r, r.stdout.splitlines(), r.stderr, r.returncode)
    b = subprocess.run([SH, "-c", "cat"], input=b"\x00\xff\r\n", stdout=PIPE)
    print(b, b.stdout, b.args)
    print(subprocess.run("echo $0 $1; true", shell=True, stdout=PIPE, encoding="utf-8").stdout)
    print(subprocess.run([SH, "-c", "printf 'a\\r\\nb\\rc\\n'"], stdout=PIPE, universal_newlines=True).stdout.encode())
    print(subprocess.run([SH, "-c", "printf '\\377x'"], stdout=PIPE, errors="replace").stdout.encode())
    print(subprocess.run([SH, "-c", "printf '\\351'"], stdout=PIPE, encoding="latin-1").stdout)
    print(subprocess.call([SH, "-c", "exit 7"]), subprocess.check_call(["true"]))
    print(subprocess.check_output([SH, "-c", "echo x"]), subprocess.check_output(["cat"], input="é\n", text=True))
    print(subprocess.getstatusoutput("echo a; echo b >&2; exit 2"), subprocess.getoutput("echo c"))
    print(subprocess.check_output([SH, "-c", "echo to; echo both >&2"], stderr=STDOUT))
    print(subprocess.run([SH, "-c", "echo gone >&2; exit 1"], stderr=subprocess.DEVNULL).returncode)
    try:
        subprocess.run([SH, "-c", "echo part; exit 9"], stdout=PIPE, check=True)
    except CalledProcessError as e:
        print(e, e.returncode, e.cmd, e.output, e.stderr, e.stdout)
    try:
        r.check_returncode()
    except CalledProcessError as e:
        print(e, repr(e.output))


def environment() -> None:
    env = {"PATH": "/usr/bin:/bin", "NAME": "väl ue"}
    print(subprocess.check_output([SH, "-c", 'echo "$NAME" "$HOME"'], env=env, text=True), end="")
    place = os.path.realpath(tempfile.mkdtemp())
    print(subprocess.check_output(["pwd"], cwd=place, text=True).strip() == place)
    path = os.path.join(place, "a program")
    with open(path, "w") as f:
        f.write('#!/bin/sh\necho "[$1] [$2]"\n')
    os.chmod(path, 0o755)
    print(subprocess.check_output([path, "a b", ""], text=True), end="")
    print(subprocess.check_output(["a program", "x"], text=True, env={"PATH": place}), end="")
    print(subprocess.check_output(["shown", "-c", "echo $0"], executable=SH, text=True), end="")
    out = os.path.join(place, "out")
    with open(out, "wb") as w:
        w.write(b"first\n")
        w.flush()
        print(subprocess.call(["echo", "second"], stdout=w))
    with open(out, "rb") as f2:
        print(subprocess.check_output(["cat"], stdin=f2))
    r, w2 = os.pipe()
    print(subprocess.check_output([SH, "-c", f"echo kept >&{w2}"], pass_fds=[w2]), os.read(r, 10))
    print(subprocess.call([SH, "-c", f"echo closed >&{w2}"], stderr=subprocess.DEVNULL) != 0)
    os.close(r)
    os.close(w2)
    print(subprocess.check_output([SH, "-c", "umask"], umask=0o27, text=True), end="")
    os.remove(path)
    os.remove(out)
    os.rmdir(place)


def files() -> None:
    with Popen(["cat"], stdin=PIPE, stdout=PIPE, text=True, bufsize=1) as p:
        assert p.stdin is not None and p.stdout is not None
        for line in ["one\n", "two\n"]:
            p.stdin.write(line)
            print(p.stdout.readline(), end="")
        p.stdin.close()
        print(repr(p.stdout.read()), p.wait(), p.poll(), p.pid > 0)
    with Popen([SH, "-c", "read x; echo got $x; echo e >&2"], stdin=PIPE, stdout=PIPE, stderr=PIPE) as q:
        out, err = q.communicate(b"it\n")
        print(out, err, q.returncode, q)
    # more than the pipes hold, both ways at once
    big = b"0123456789abcdef" * 40_000
    with Popen([SH, "-c", "cat; cat /dev/null >&2"], stdin=PIPE, stdout=PIPE, stderr=PIPE) as q:
        out, err = q.communicate(big)
        print(len(out), out == big, err)
    # one that reads nothing
    with Popen(["true"], stdin=PIPE, stdout=PIPE, stderr=PIPE) as q:
        print(q.communicate(big))
    with Popen(["echo", "raw"], stdout=PIPE, bufsize=0) as q:
        assert q.stdout is not None
        print(q.stdout.read(2), q.stdout.read())


def ends() -> None:
    for sig in [15, 9, 10]:
        p = Popen(["sleep", "20"])
        print(p.poll(), end=" ")
        p.send_signal(sig)
        print(p.wait(), p.returncode)
        p.kill()
    try:
        subprocess.run([SH, "-c", "kill -9 $$"], check=True)
    except CalledProcessError as e:
        print(e)
    with Popen(["sleep", "20"]) as p:
        try:
            p.wait(0.05)
        except TimeoutExpired as e:
            print(e, e.cmd, e.timeout)
        p.terminate()
    try:
        subprocess.run([SH, "-c", "echo before; exec sleep 20"], stdout=PIPE, timeout=0.5)
    except TimeoutExpired as e:
        print(e, e.output, e.stderr)
    with Popen([SH, "-c", "echo a; sleep 0.5; echo b"], stdout=PIPE, text=True) as t:
        try:
            t.communicate(timeout=0.2)
        except TimeoutExpired as e:
            print(e.output)
        print(t.communicate()[0].split())


def errors() -> None:
    for args in [["no-such-program"], ["/no/such"], ["/etc/passwd"], ["/"]]:
        try:
            subprocess.run(args)
        except OSError as e:
            print(type(e).__name__, e)
    try:
        subprocess.run(["true"], cwd="/no/where")
    except OSError as e:
        print(type(e).__name__, e)
    try:
        subprocess.run(["true"], process_group=999_999)
    except OSError as e:
        print(type(e).__name__, e)
    try:
        subprocess.run(["a\0b"])
    except ValueError as e:
        print(e)
    try:
        subprocess.run(["true"], env={"A=B": "c"})
    except ValueError as e:
        print(e)
    try:
        subprocess.run(["true"], input=b"", stdin=PIPE)
    except ValueError as e:
        print(e)
    try:
        subprocess.run(["true"], capture_output=True, stdout=PIPE)
    except ValueError as e:
        print(e)
    # a status that something else has taken
    p = Popen(["true"])
    print(subprocess.list2cmdline(["a b", 'c"d', "e\\", "f g\\", "", "h\ti"]))
    p.wait()


def main() -> None:
    sys.stdout.flush()
    runs()
    environment()
    files()
    ends()
    errors()


main()
