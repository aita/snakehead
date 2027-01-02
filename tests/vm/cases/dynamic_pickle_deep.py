# SPDX-License-Identifier: MIT
# snakehead: mode=python
# pickle of values nested deeper than the recursion limit of 1000, and the errors of dumps() and loads()
import pickle


def nested(n):
    x = []
    for i in range(n):
        x = [x]
    return x


def depth(x):
    n = 0
    while x:
        x = x[0]
        n += 1
    return n


def failing(what, f):
    try:
        print(what, f())
    except Exception as e:
        print(what, type(e).__name__, e, getattr(e, "__notes__", None))


def main():
    for n in (10, 1500):
        b = pickle.dumps(nested(n))
        print(n, len(b), depth(pickle.loads(b)))
    print(depth(pickle.loads(b"\x80\x04)" + b"\x85" * 2000 + b".")))
    b = pickle.dumps([1, "abc", {"k": (1.5, None)}])
    for n in range(len(b)):
        failing(n, lambda: pickle.loads(b[:n]))
    failing("protocol", lambda: pickle.dumps(1, 6))
    failing("highest", lambda: pickle.dumps(1, -1))
    failing("key", lambda: pickle.loads(b"}]Ns."))
    failing("opcode", lambda: pickle.loads(b"\x80\x05\xff."))
    failing("memo", lambda: pickle.loads(b"h\x07."))
    failing("mark", lambda: pickle.loads(b"t."))
    failing("name", lambda: pickle.loads(b"cbuiltins\nnothing\n."))
    failing("persistent", lambda: pickle.loads(b"Pabc\n."))
    failing("extension", lambda: pickle.loads(b"\x82\x07."))
    failing("generator", lambda: pickle.dumps([1, {"a": (x for x in [1])}]))
    # a length greater than the rest of the stream, of each opcode that has one: nothing is allocated for it
    for op in (b"\x8c\xff", b"X\xff\xff\xff\x7f", b"\x8d" + b"\xff" * 5 + b"\0\0\0", b"\x8b\xff\xff\xff\x7f", b"\x8a\xff", b"T\xff\xff\xff\x7f",
               b"\x95" + b"\xff" * 5 + b"\0\0\0", b"\x95" + b"\xff" * 8, b"\x8d" + b"\xff" * 8, b"\x8b\xff\xff\xff\xff"):
        failing(op, lambda: pickle.loads(b"\x80\x05" + op + b"abc."))
    # an empty stack, or a mark in the way, for each opcode that takes something from it
    for op in b"asbRQ0201\x85\x86\x87\x81\x92\x93\x94\x90q\x00eu.":
        failing(op, lambda: pickle.loads(bytes([op]) + b"\0\0\0\0."))
        failing(op, lambda: pickle.loads(b"(" + bytes([op]) + b"\0\0\0\0."))
    # what Python 2 wrote
    print(pickle.loads(b"(dp0\nS'a\\x41\\n'\np1\nL12L\nsS'r'\nc__builtin__\nxrange\n(I0\nI3\nI1\ntRs."))
    print(pickle.loads(b"U\x02\xe9a.", encoding="latin-1"), pickle.loads(b"U\x02\xe9a.", encoding="bytes"))
    failing("ascii", lambda: pickle.loads(b"U\x02\xe9a."))


main()
