# Comprehensions, generator expressions and conditional expressions inside each other: the
# compiler's walks meet each once (they took 2**n steps).
def size(xs: list[int]) -> int:
    return len(xs)


def main() -> None:
    print(
        [len([len([len([len([len([len([len([len([len([len([len([len([len([len([len([len([len([len([1]) for a0 in range(1)]) for a1 in range(1)]) for a2 in range(1)]) for a3 in range(1)]) for a4 in range(1)]) for a5 in range(1)]) for a6 in range(1)]) for a7 in range(1)]) for a8 in range(1)]) for a9 in range(1)]) for a10 in range(1)]) for a11 in range(1)]) for a12 in range(1)]) for a13 in range(1)]) for a14 in range(1)]) for a15 in range(1)]) for a16 in range(1)]) for a17 in range(1)]
    )
    print(
        sum(g17 + sum(g16 + sum(g15 + sum(g14 + sum(g13 + sum(g12 + sum(g11 + sum(g10 + sum(g9 + sum(g8 + sum(g7 + sum(g6 + sum(g5 + sum(g4 + sum(g3 + sum(g2 + sum(g1 + sum(g0 + 1 for g0 in range(1)) for g1 in range(1)) for g2 in range(1)) for g3 in range(1)) for g4 in range(1)) for g5 in range(1)) for g6 in range(1)) for g7 in range(1)) for g8 in range(1)) for g9 in range(1)) for g10 in range(1)) for g11 in range(1)) for g12 in range(1)) for g13 in range(1)) for g14 in range(1)) for g15 in range(1)) for g16 in range(1)) for g17 in range(1))
    )
    print(
        size([1] if size([c11 for c11 in range(size([1] if size([c10 for c10 in range(size([1] if size([c9 for c9 in range(size([1] if size([c8 for c8 in range(size([1] if size([c7 for c7 in range(size([1] if size([c6 for c6 in range(size([1] if size([c5 for c5 in range(size([1] if size([c4 for c4 in range(size([1] if size([c3 for c3 in range(size([1] if size([c2 for c2 in range(size([1] if size([c1 for c1 in range(size([1] if size([c0 for c0 in range(1)]) > 1 else [2, 3]))]) > 1 else [2, 3]))]) > 1 else [2, 3]))]) > 1 else [2, 3]))]) > 1 else [2, 3]))]) > 1 else [2, 3]))]) > 1 else [2, 3]))]) > 1 else [2, 3]))]) > 1 else [2, 3]))]) > 1 else [2, 3]))]) > 1 else [2, 3]))]) > 1 else [2, 3])
    )


main()
