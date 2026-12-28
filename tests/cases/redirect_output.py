# contextlib.redirect_stdout and redirect_stderr in typed code.
import io
import sys
from contextlib import redirect_stderr, redirect_stdout


def report(n: int) -> int:
    print("report", n)
    print("odd" if n % 2 else "even", file=sys.stderr)
    return n * 2


def captured(n: int) -> tuple[int, str, str]:
    out = io.StringIO()
    err = io.StringIO()
    with redirect_stdout(out), redirect_stderr(err):
        r = report(n)
    return r, out.getvalue(), err.getvalue()


print(captured(3))
both = io.StringIO()
with redirect_stdout(both) as same:
    print("one", end="")
    print("", both.getvalue())
    both.write("own\n")
    print("two")
    with redirect_stderr(both):
        print("three", file=sys.stderr)
print(same is both, repr(both.getvalue()))
try:
    with redirect_stdout(both):
        print("four")
        raise ValueError("out")
except ValueError as e:
    print(e, both.getvalue().split())
with redirect_stdout(sys.stderr):
    print("to the errors")
