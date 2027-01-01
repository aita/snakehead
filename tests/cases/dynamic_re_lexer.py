# snakehead: mode=python
"""A pattern, a match and a deque in the fields of an object, whose other uses are of other types."""
import re
import sys
from collections import deque
class Lexer:
    def __init__(self, text, pat=None):
        self.text = text
        self.pat = pat
        self.rx = re.compile(r"(\d+)|(\w+)")
        self.m = None
        self.q = deque()
    def run(self):
        out = []
        for m in self.rx.finditer(self.text):
            self.m = m
            self.q.append(m.group())
            out.append((m.group(1), m.group(2), m.start()))
        while self.q:
            print(self.q.popleft(), len(self.q))
        return out
l = Lexer("ab 12 c")
print(l.run(), l.m.group(0), l.m.span())
