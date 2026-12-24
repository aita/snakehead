"""snakehead.third_party_notices(): the notices a program carries, for a credits screen.

Compiled, the text of the THIRD-PARTY-NOTICES.txt that snakehead build writes beside the
program; under CPython, the copy beside the snakehead package. A program without hosts has
the same text both ways.
"""

from snakehead.runtime import third_party_notices


def main() -> None:
    text = third_party_notices()
    lines = text.split("\n")
    print(lines[0])
    print("Copyright (c) 2001 Python Software Foundation; All Rights Reserved." in text)
    print("UNICODE LICENSE V3" in text)
    print(len(text) > 1000)


if __name__ == "__main__":
    main()
