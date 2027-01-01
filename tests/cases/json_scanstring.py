# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""json.decoder.scanstring and raw_decode from every place, those past the text's ends too."""
from json import JSONDecoder, JSONDecodeError
from json.decoder import scanstring


def at(s, n):
    try:
        r = scanstring(s, n)
        print(n, r)
    except (ValueError, OverflowError) as e:
        print(n, type(e).__name__, e)


def main():
    for n in list(range(-9, 9)) + [10 ** 20]:
        at('ab"cd"', n)
        at('é"日本"', n)
        at("", n)
    for n in range(-3, 9):
        try:
            print(n, JSONDecoder().raw_decode(' 1 "é"', n))
        except (JSONDecodeError, ValueError) as e:
            print(n, type(e).__name__, e)


if __name__ == "__main__":
    main()
