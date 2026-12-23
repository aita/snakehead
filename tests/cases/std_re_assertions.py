# re: assertions about one character or a text, which the engine tests in place, first in a pattern
# and inside it, at the text's ends, with pos and endpos; and matches of none to four groups.
import re

SUBS = ["a", "é", "ab", "éa", "[ab]", "[^a]", r"\w", r"[é-ü]", ".", "(?i:A)", "a|b", "(?:ab)", r"\b", ""]
SHAPES = ["(?<={})", "(?<!{})", "(?={})", "(?!{})"]
TEXTS = ["", "a", "é", "abab", "xéaüb é\nab", "ba é.a"]


def spans(p: re.Pattern[str], text: str) -> list[tuple[int, int]]:
    return [m.span() for m in p.finditer(text)]


def main() -> None:
    for sub in SUBS:
        for shape in SHAPES:
            a = shape.replace("{}", sub)
            for whole in [a + r"\w", a, r"\w" + a, "(?:" + a + r"(\w))+", a + a + "."]:
                p = re.compile(whole)
                for text in TEXTS:
                    n = len(text)
                    print(whole, spans(p, text), p.match(text, 1) is not None, p.fullmatch(text) is not None,
                          p.search(text, 1, n - 1) is not None)
    b = re.compile(rb"(?<=\xe9)[\x80-\xff]|(?<!a)b")
    print([m.span() for m in b.finditer(b"\xe9\xe9bab")])

    for groups in range(5):
        for last in ["", "(z)?"]:
            p = re.compile(r"(\w)?-" * groups + "=" + last)
            for text in ["a-é-c-d-=z", "-b---=", "="]:
                m = p.search(text)
                if m is not None:
                    print(groups, m.span(), m.groups(), m.lastindex, [m.span(i) for i in range(p.groups + 1)])


main()
