"""PEP 695 type parameters on functions and classes."""


def first[T](items:list[T])->T:
    return items[0]


def bounded[T:int,U:(str,bytes)](a:T,b:U)->tuple[T,U]:
    return a,b


class Box[T]:
    def __init__(self,value:T)->None:
        self.value=value


class Pair[K,V](Base[K],metaclass=Meta):
    pass


def many_parameters[FirstTypeParameter, SecondTypeParameter, ThirdTypeParameter, Fourth](a: FirstTypeParameter) -> None:
    pass
