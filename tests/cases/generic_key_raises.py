"""A generic function's dict and set of its type parameter: the key's class may have a __hash__ or
an __eq__ that raises, in the lookup of a key too."""


class Key:
    def __init__(self, n: int) -> None:
        self.n = n

    def __hash__(self) -> int:
        if self.n == 4:
            raise KeyError("four")
        return 1

    def __eq__(self, o: object) -> bool:
        if self.n == 3:
            raise OverflowError("three")
        return isinstance(o, Key) and self.n == o.n


def holds[T](d: dict[T, int], k: T) -> bool:
    found = k in d
    print("looked")
    return found


def member[T](s: set[T], k: T) -> bool:
    found = k in s
    print("searched")
    return found


def quiet(k: Key) -> bool:
    """Catches what a float key's lookup may raise, not what Key's methods do."""
    r = False
    try:
        r = holds({Key(3): 1}, k)
    except ValueError:
        print("value")
    print("done")
    return r


def main() -> None:
    for n in (1, 4):
        try:
            print(quiet(Key(n)))
        except (OverflowError, KeyError) as e:
            print("passed on", e)
    d = {Key(3): 1}
    s = {Key(1), Key(2)}
    for n in (1, 3, 4):
        try:
            print(holds(d, Key(n)))
        except OverflowError as e:
            print("overflow", e)
        except KeyError as e:
            print("key", e)
        try:
            print(member(s, Key(n)))
        except KeyError as e:
            print("key", e)
        except OverflowError as e:
            print("overflow", e)
    print(holds({"a": 1}, "a"))


if __name__ == "__main__":
    main()
