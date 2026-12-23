import classread_a


def names() -> int:
    return len(classread_a.A.names)


def count() -> int:
    return classread_a.A.count


def size() -> int:
    return classread_a.A.size()


def st() -> int:
    return classread_a.A.st()


def seen(k: int) -> None:
    print("seen", k, names(), count(), size(), st())


for f in [names, count, size, st]:
    try:
        print(f())
    except AttributeError:
        print("AttributeError")
