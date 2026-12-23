# SPDX-License-Identifier: MIT
"""html: text escaped and unescaped, and the entity tables (CPython's own tests of it are run by
tests/cpython_lib_test.py)."""
import html
from html.entities import codepoint2name, entitydefs, html5, name2codepoint


def main() -> None:
    print(html.escape("<a href='x'>\"Tom & Jerry\"</a>"))
    print(html.escape("<a href='x'>", quote=False))
    for s in [
        "&lt;p&gt; &amp;amp; &#38; &#x26;",
        "&notit; &notin; &eacute &Eacuteric",
        "&; &#; &#x; &#xg; & &K; &",
        "&#0;&#128;&#x1;&#xD800;&#99999999999999999999999;",
        "&" + "a" * 40 + ";",
        "no reference",
    ]:
        print(repr(html.unescape(s)))
    print(len(html5), len(name2codepoint), codepoint2name[233], entitydefs["eacute"])


if __name__ == "__main__":
    main()
