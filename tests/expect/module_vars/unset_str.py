# expect: NameError: name 'S' is not defined
# expect-line: 15
# expect-cpython: NameError
"""A str variable assigned in an if at the top, read by a function the top then calls: the read
tests the variable's flag (it printed as empty before review)."""
import sys

if len(sys.argv) > 5:
    S = "set"
print("top done")


def show() -> None:
    print("before")
    print(S)


show()
