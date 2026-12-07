"""A bare raise in a finally inside a named except clause (review): it raises the exception in
flight, if there is one (with the clause's exception as its context), else the clause's."""


def in_flight() -> None:
    try:
        raise KeyError("a")
    except KeyError as e:
        print("handling", repr(e))
        try:
            raise ValueError("b")
        finally:
            raise


def nothing_in_flight() -> None:
    try:
        raise KeyError("a")
    except KeyError as e:
        print("handling", repr(e))
        try:
            print("body")
        finally:
            raise


def main() -> None:
    try:
        in_flight()
    except ValueError as v:
        print("caught", repr(v), repr(v.__context__))
    try:
        nothing_in_flight()
    except KeyError as k:
        print("caught", repr(k), repr(k.__context__))


main()
