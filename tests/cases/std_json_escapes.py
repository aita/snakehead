# SPDX-License-Identifier: MIT
"""json.dumps's strings: every character that has an escape and those beside them, in ASCII and not, long and short, as keys
and as values; and json.loads of what was written."""
import json


def shown(s: str) -> None:
    for ascii in (True, False):
        text = json.dumps(s, ensure_ascii=ascii)
        whole = json.dumps({s: [s, 1, -2.5, None, True, s]}, ensure_ascii=ascii, indent=1 if ascii else None)
        assert json.dumps(json.loads(whole), ensure_ascii=ascii, indent=1 if ascii else None) == whole
        print(ascii, text.encode("utf-8", "surrogatepass"), len(whole))


def main() -> None:
    for s in ["", "a", "plain", '"', "\\", "\x00", "\x1f", " ", "~", "\x7f", "\x80", "\u00e9", "\u07ff", "\u0800", "\uffff",
              "\U00010000", "\U0001f600x", "\ud800", "a\nb\rc\td\fe\bf", "x" * 125, "x" * 126, "x" * 127, "x" * 300,
              "y" * 200 + '"', "\u00e9" * 100, 'mixed "quotes" \\ and \u4e2d\u6587 \U0001f600 \x7f\x01 end']:
        shown(s)
    print("".join(json.dumps(chr(c)) for c in range(256)))
    print("".join(json.dumps(chr(c), ensure_ascii=False) for c in range(128)))


main()
