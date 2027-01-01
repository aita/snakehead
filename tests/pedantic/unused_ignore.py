# SPDX-License-Identifier: MIT
# pedantic_test: --config=lints.unused-ignore="warn"
# pedantic_test: --config=lints.cpython-diff="off"
# pedantic_test: --config=lints.unused-ignore="off"
# An ignore comment that silences nothing. One in a str is none, and one in a function that nothing calls is not
# judged, as nothing there is checked. Nor is one of a tag that is off


def main() -> None:
    a: float = 2  # snakehead: ignore[cpython-diff]
    b: float = 2.0  # snakehead: ignore[cpython-diff]
    c: float = 2  # snakehead: ignore[cpython-diff, always-raises]
    # it is on another line than the warning: snakehead: ignore[cpython-diff]
    d: float = 2
    e = 1  # noqa: E501  # snakehead: ignore[cpython-may-diff]
    f = 1  # snakehead: ignore[always-raises, unused-ignore]
    g = 1  # snakehead: ignore[unused-ignore]
    print(Shape().area())
    print(a, b, c, d, e, f, g, "# snakehead: ignore[cpython-dif]")


class Shape:
    side = 1  # snakehead: ignore[cpython-diff]

    def area(self) -> float:
        return self.side * 1.0  # snakehead: ignore[cpython-diff]


def uncalled(x):
    return x  # snakehead: ignore[cpython-diff]


if __name__ == "__main__":
    main()
