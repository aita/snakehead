# SPDX-License-Identifier: MIT
"""shlex from typed code: a command line split, joined and quoted, and the lexer itself
(CPython's own tests of it are run by tests/cpython_lib_test.py)."""
import shlex


def tokens(lexer: shlex.shlex) -> list[str]:
    out: list[str] = []
    token = lexer.get_token()
    while token is not None and token != "":
        out.append(token)
        token = lexer.get_token()
    return out


def main() -> None:
    line = "cp -r 'my file' \"it's here\" a\\ b --to=x # why"
    words: list[str] = shlex.split(line)
    print(words)
    print(shlex.split(line, comments=True))
    print(shlex.split("a 'b' \"c\"", posix=False))
    joined: str = shlex.join(["echo", "two words", "", "it's", "x=1", "é"])
    print(joined, shlex.split(joined))
    print(shlex.quote("safe-name_1.0"), shlex.quote("a;b"))
    for bad in ["open 'quote", "end \\"]:
        try:
            print(shlex.split(bad))
        except ValueError as e:
            print(e)
    lexer = shlex.shlex("a && b; c | d > e", punctuation_chars=True)
    lexer.whitespace_split = True
    print(tokens(lexer))
    lexer = shlex.shlex("one two\nthree", posix=True)
    first = lexer.get_token()
    print(first, lexer.lineno)
    lexer.push_token("back")
    print(tokens(lexer), lexer.lineno)


if __name__ == "__main__":
    main()
