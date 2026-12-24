"""Where the patterns given match the texts given (tests/re_test.py).

The arguments are cases of six: KIND, FLAGS, PATTERN, TEXT, POS, ENDPOS, with the pattern and the text
as tests/re/code.py takes its pattern. One line for each case: what match, fullmatch and search
find from POS to ENDPOS, then every match that finditer would give, each as the spans of the match and of its groups
and lastindex.
"""
import sys

from re._compiler import make_code
from re._engine import Program, State, bytes_start, index_of_offset, offset_of_index, str_size, str_start, text_of_bytes, text_of_str
from re._parser import parse
from snakehead.types import i64


def text_of(numbers: str) -> str:
    if not numbers:
        return ""
    return "".join([chr(int(n, 16)) for n in numbers.split(".")])


class Case:
    def __init__(self, kind: str, flags: int, pattern: str, text: str, pos: int, endpos: int) -> None:
        self.istext = kind == "s"
        self.text = text
        p = parse(pattern, self.istext, flags)
        self.program = Program(make_code(p, flags), p.state.groups() - 1, self.istext)
        self.raw = b"" if self.istext else text.encode("latin-1")
        n = len(text)
        # (as CPython: a pos past endpos stays)
        endpos = max(0, min(endpos, n))
        pos = max(0, min(pos, n))
        self.base = str_start() if self.istext else bytes_start()
        self.start = self.base + (offset_of_index(text, i64(pos)) if self.istext else i64(pos))
        self.end = self.base + (offset_of_index(text, i64(endpos)) if self.istext else i64(endpos))

    def state(self) -> State:
        if self.istext:
            return State(self.program, text_of_str(self.text), self.base, self.start, self.end)
        return State(self.program, text_of_bytes(self.raw), self.base, self.start, self.end)

    def index(self, at: i64) -> int:
        if self.istext:
            return int(index_of_offset(self.text, at - self.base))
        return int(at - self.base)

    def found(self, st: State) -> str:
        out = [f"{self.index(st.start)}-{self.index(st.ptr)}"]
        for g in range(self.program.groups):
            if 2 * g + 1 <= st.lastmark and st.marks[2 * g] >= 0 and st.marks[2 * g + 1] >= 0:
                out.append(f"{self.index(st.marks[2 * g])}-{self.index(st.marks[2 * g + 1])}")
            else:
                out.append("x")
        out.append(str(int(st.lastindex)))
        return ",".join(out)

    def answer(self) -> str:
        st = self.state()
        out = "m:" + (self.found(st) if st.match() else "None")
        st = self.state()
        st.match_all = True
        out += " f:" + (self.found(st) if st.match() else "None")
        st = self.state()
        out += " i:"
        n = 0
        while st.search():
            out += self.found(st) + " "
            st.must_advance = st.ptr == st.start
            st.start = st.ptr
            st.reset()
            n += 1
            if n == 50:
                break
        return out


def main() -> None:
    args = sys.argv
    for i in range(1, len(args), 6):
        print(Case(args[i], int(args[i + 1]), text_of(args[i + 2]), text_of(args[i + 3]), int(args[i + 4]),
                   int(args[i + 5])).answer())


main()
