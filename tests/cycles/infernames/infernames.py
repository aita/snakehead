"""main() has hints and no gap of its own, and it alone calls and fills what the other modules
leave without hints: by the module's name, by a name the import gives, through a name imported
twice."""
import na
import nb
from na import double as d


def inside() -> None:
    from nb import twice as t
    print(t(d, 5))


def main() -> None:
    print(d(2), d(6), na.quad(3))
    na.items.append(1.5)
    print(na.items, nb.count())
    inside()


if __name__ == "__main__":
    main()
