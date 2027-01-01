"""Large strs and bytes that a call alone uses are given back at once (docs/design/integers.md section 7, "Large texts"): what
is made after them has its own contents, and what an error or a name holds stays."""

import gc


def text(k: int, n: int) -> str:
    return ("abcdefghij" * n)[k:] + chr(97 + k)


def lengths(rounds: int) -> int:
    total = 0
    for i in range(rounds):
        s = text(i % 7, 200 + i % 900)
        total += (
            len(s.encode())
            + len(s.encode().decode())
            + len(s.encode("latin-1").decode("ascii"))
        )
    return total


def kept(rounds: int) -> list[str]:
    made: list[str] = []
    for i in range(rounds):
        s = text(i % 5, 1000)
        made.append(s.encode().decode())
        made.append(s.encode().decode().encode("ascii").decode("latin-1"))
        if i % 50 == 0:
            gc.collect()
    return made


def errors() -> None:
    bad = "é" * 5000
    held: list[bytes] = []
    for i in range(20):
        try:
            print(len((bad + "x" * i).encode().decode("ascii")))
        except UnicodeDecodeError as e:
            held.append(e.object)
        try:
            print(len((bad + str(i)).encode().decode().encode("ascii")))
        except UnicodeEncodeError as e:
            held.append(e.object.encode())
    print(
        len(held),
        sum(len(b) for b in held),
        held[0] == bad.encode(),
        held[39][-2:],
        held[38][-3:],
    )


print(lengths(3000))
for name in kept(120)[::37]:
    print(len(name), name[:3], name[-3:], name in {name[:]: 1})
errors()
print(
    len("".encode().decode()),
    len("é".encode().decode()),
    len(("é" * 3000).encode()),
    len(("\U0001f600" * 3000).encode().decode()),
)
