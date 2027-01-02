# snakehead: mode=python
"""A lexer and a precedence parser without hints: re, a deque, a table of lambdas."""
import sys, re, collections, itertools, functools
class Token:
    def __init__(self, kind, val, pos): self.kind, self.val, self.pos = kind, val, pos
    def __repr__(self): return f"Token({self.kind!r}, {self.val!r})"
class Lexer:
    SPEC = [("NUM", r"\d+(\.\d+)?"), ("ID", r"[A-Za-z_]\w*"), ("OP", r"[-+*/()=]"), ("WS", r"\s+")]
    RX = re.compile("|".join(f"(?P<{n}>{p})" for n, p in SPEC))
    def __init__(self, s): self.s = s
    def __iter__(self):
        for m in self.RX.finditer(self.s):
            if m.lastgroup != "WS": yield Token(m.lastgroup, m.group(), m.start())
class Parser:
    PREC = {"+": 1, "-": 1, "*": 2, "/": 2}
    OPS = {"+": lambda a, b: a + b, "-": lambda a, b: a - b, "*": lambda a, b: a * b, "/": lambda a, b: a / b}
    def __init__(self, s): self.toks = collections.deque(Lexer(s)); self.env = {}
    def peek(self): return self.toks[0] if self.toks else None
    def expr(self, p=0):
        t = self.toks.popleft()
        if t.val == "(": left = self.expr(); self.toks.popleft()
        elif t.val == "-": left = -self.expr(3)
        elif t.kind == "NUM": left = float(t.val) if "." in t.val else int(t.val)
        else: left = self.env.get(t.val, 0)
        while (n := self.peek()) and n.kind == "OP" and self.PREC.get(n.val, -1) > p:
            self.toks.popleft(); left = self.OPS[n.val](left, self.expr(self.PREC[n.val]))
        return left
for s in ["1 + 2 * 3", "(1 + 2) * 3 - 4 / 2", "-2 * (3 + 1.5)", "10 - 3 - 2"]: print(s, "=", Parser(s).expr())
print(list(Lexer("a = 1")))
