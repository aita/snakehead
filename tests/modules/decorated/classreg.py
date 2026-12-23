"""a registry and its decorator"""

names: list[str] = []


def register[T](cls: type[T]) -> type[T]:
    names.append(cls.__name__)
    return cls
