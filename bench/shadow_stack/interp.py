# SPDX-License-Identifier: MIT
"""A tiny interpreter: parse arithmetic expressions into a tree of objects, evaluate them often.
Deep calls through methods; parsing allocates, evaluation does not."""
import sys
import time


class Node:
    def eval(self, env: list[int]) -> int:
        return 0


class Num(Node):
    def __init__(self, v: int) -> None:
        self.v = v

    def eval(self, env: list[int]) -> int:
        return self.v


class Var(Node):
    def __init__(self, i: int) -> None:
        self.i = i

    def eval(self, env: list[int]) -> int:
        return env[self.i]


class Bin(Node):
    def __init__(self, op: str, a: Node, b: Node) -> None:
        self.op = op
        self.a = a
        self.b = b

    def eval(self, env: list[int]) -> int:
        x = self.a.eval(env)
        y = self.b.eval(env)
        if self.op == "+":
            return (x + y) % 1000003
        if self.op == "*":
            return (x * y) % 1000003
        return (x - y) % 1000003


class Parser:
    def __init__(self, src: str) -> None:
        self.toks = src.split(" ")
        self.pos = 0

    def peek(self) -> str:
        return self.toks[self.pos] if self.pos < len(self.toks) else ""

    def take(self) -> str:
        t = self.toks[self.pos]
        self.pos += 1
        return t

    def atom(self) -> Node:
        t = self.take()
        if t == "(":
            n = self.expr()
            self.take()
            return n
        if t.startswith("x"):
            return Var(int(t[1:]))
        return Num(int(t))

    def term(self) -> Node:
        n = self.atom()
        while self.peek() == "*":
            self.take()
            n = Bin("*", n, self.atom())
        return n

    def expr(self) -> Node:
        n = self.term()
        while self.peek() == "+" or self.peek() == "-":
            op = self.take()
            n = Bin(op, n, self.term())
        return n


def gen(depth: int, seed: int) -> str:
    if depth == 0:
        return f"x{seed % 4}" if seed % 3 == 0 else str(seed % 97)
    ops = ["+", "*", "-"]
    a = gen(depth - 1, seed * 31 + 7)
    b = gen(depth - 1, seed * 17 + 3)
    return f"( {a} {ops[seed % 3]} {b} )"


def main() -> None:
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 200
    start = time.perf_counter()
    total = 0
    for k in range(n):
        tree = Parser(gen(8, k)).expr()
        env = [k, k + 1, k + 2, k + 3]
        for j in range(20):
            env[0] = j
            total = (total + tree.eval(env)) % 1000003
    print(total)
    print(f"time: {time.perf_counter() - start:.4f} s", file=sys.stderr)


if __name__ == "__main__":
    main()
