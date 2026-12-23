"""== of unions whose members are containers (each compared as its own type), and of two unions
that share only some of their members."""

from dataclasses import dataclass


@dataclass
class A:
    x: int


@dataclass
class B:
    x: int


def dicts(n: dict[str, int] | None, m: dict[str, int] | None) -> bool:
    return n == m


def several(
    n: list[int] | dict[str, int] | None, m: list[int] | dict[str, int] | None
) -> bool:
    return n == m


def of_class(n: dict[str, A] | A, m: dict[str, A] | A) -> bool:
    return n == m


def tuples(n: tuple[int, str] | int, m: tuple[int, str] | int) -> bool:
    return n == m


def nested(
    n: list[tuple[int, dict[int, str]]] | None,
    m: list[tuple[int, dict[int, str]]] | None,
) -> bool:
    return n == m


def partial(a: A | B, b: A | None) -> bool:
    return a == b


def differ(a: A | None, b: A | B) -> bool:
    return a != b


def one_shared(a: int | A, b: str | A | None) -> bool:
    return a == b


def main() -> None:
    d: dict[str, int] | None = {"a": 1}
    print(
        dicts({"a": 1}, {"a": 1}),
        dicts({"a": 1}, {"a": 2}),
        dicts({"a": 1}, None),
        dicts(None, None),
    )
    print(dicts({"a": 1, "b": 2}, {"b": 2, "a": 1}), d == {"a": 1}, d != {"b": 1})
    print(
        several([1], [1]),
        several({"a": 1}, {"a": 1}),
        several([1], {"a": 1}),
        several({"a": 1}, {"b": 1}),
    )
    print(
        of_class({"a": A(1)}, {"a": A(1)}),
        of_class(A(1), A(1)),
        of_class({"a": A(1)}, {"a": A(2)}),
    )
    xs: list[dict[str, int] | A] = [{"a": 1}, A(1)]
    ys: list[dict[str, int] | A] = [{"a": 1}, A(1)]
    print(xs == ys, {"a": 1} in xs, A(2) in xs)
    print(tuples((1, "a"), (1, "a")), tuples((1, "a"), 1))
    print(
        nested([(1, {2: "x"})], [(1, {2: "x"})]),
        nested([(1, {2: "x"})], [(1, {2: "y"})]),
    )
    zs: list[tuple[int, int] | dict[int, str]] = [(1, 2), {3: "c"}]
    nn: tuple[dict[str, bool] | None, int] | str = ({"k": True}, 1)
    print(d, xs, zs, nn)
    print(partial(A(1), A(1)), partial(B(1), A(1)), partial(A(1), None))
    print(
        differ(None, B(1)),
        differ(A(2), A(2)),
        one_shared(1, "a"),
        one_shared(A(1), A(1)),
    )


if __name__ == "__main__":
    main()
