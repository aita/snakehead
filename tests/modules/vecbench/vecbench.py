"""Another module's methods called in a loop: whether a release build inlines them across
modules (COMPILER.md "Build speed", S2, B4b). `vecbench.py N` makes N iterations (the corpus
runs 1000; the release check 200000000).
"""
import sys

from vec import Vec


def main() -> None:
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 1000
    a = Vec(1.0, 2.0)
    b = Vec(0.5, 0.25)
    total = 0.0
    for i in range(n):
        total += a.dot(b) + b.getx()
        a.x = a.getx() + 1.0
        if i % 1024 == 0:
            a.x = 1.0
    print(total)


if __name__ == "__main__":
    main()
