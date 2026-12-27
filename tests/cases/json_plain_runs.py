# SPDX-License-Identifier: MIT
"""json's strings: what ends a run of plain characters, at every place of a word of eight bytes."""
import json


def read(text: str, strict: bool = True) -> str:
    try:
        return json.dumps(json.loads(text, strict=strict), ensure_ascii=False)
    except json.JSONDecodeError as e:
        return f"{e.msg} {e.pos} {e.lineno} {e.colno}"


def main() -> None:
    for before in range(18):
        run = "abcdefgh !~#[]\x7fxyz"[:before]
        for end in ['"', '\\n"', '\x1f"', '\x00"', '\t"', "", "\\", 'é"', '\x20"', '😀\\u0041"', '!"', '#"', ']"', '[\\\\"']:
            for after in ["", "tail tail tail"]:
                text = '"' + run + end + after
                strict, loose = read(text), read(text, False)
                print(before, repr(end), len(after), strict, "" if loose == strict else loose)
    # bytes above 0x7f, and those one below and one above each that ends a run
    print(read('"' + "\xa0\xa2\xdc\u0122\u015c" * 5 + '"'))
    print(read('["' + "!#[]" * 9 + '", "' + " " * 40 + '", ""]'))
    long = read('"' + "v" * 1000 + '"')
    print(len(long), long.count("v"))


main()
