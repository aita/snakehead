"""Long texts: nested groups and repeats take memory, not the stack."""
import re


def main() -> None:
    text = "ab12 " * 200000 + "END"
    m = re.match(r"((((\w)(\w))((\d)+)) )*END", text)
    assert m is not None
    print(len(m.group()), m.span(1), m.group(1, 2, 3, 4, 5, 6, 7))
    print(re.match(r"(?:(a)|(b)|(\d)|( ))*$", text) is None)
    m = re.match(r"(?:((?:x(?=x)|x)+?))*?y", "x" * 100000 + "y")
    assert m is not None
    print(m.span(), m.span(1))
    print(len(re.sub(r"(a)(b)", r"\2\1", text)), len(re.findall(r"((\w)+) ", text)))


if __name__ == "__main__":
    main()
