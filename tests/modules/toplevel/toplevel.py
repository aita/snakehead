"""A module top with statements: loops, tuple, chained and augmented assignments, if, try,
with, a main guard with more than a call of main. Runs as CPython runs it
(tests/modules/toplevel)."""
import counts
import guarded
import stage.lights
from counts import COUNTS

print("top starts")
TOTAL = 0
for i in range(4):
    TOTAL += i
NAMES: list[str] = []
for w in ["a", "bb", "ccc"]:
    NAMES.append(w)
A, B = 1, "two"
C = D = [0]
WORDS = "x"
WORDS += "yz"
k = 0
while k < 3:
    k += 1
if TOTAL > 3:
    MODE = "big"
else:
    MODE = "small"
try:
    VAL = int("12")
finally:
    print("finally")
COUNTS.append(TOTAL)
C.append(1)
assert TOTAL == 6


def main() -> None:
    print(TOTAL, NAMES, A, B, C, D, WORDS, k, MODE, VAL, i, w)
    print(counts.COUNTS, COUNTS)
    print(guarded.LAST, guarded.TAG)
    print(stage.OPENED_AT, stage.lights.BRIGHT)


if __name__ == "__main__":
    print("guard")
    main()
