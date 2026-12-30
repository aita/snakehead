# SPDX-License-Identifier: MIT
# Instances of generic Protocols that several modules name: of the Protocol's own module, or of the one that names them first
from animals import Animal, Dog
from kennel import Kennel, bark, make
from sources import Pair, Source, int_of, ints


class One:
    def get(self) -> int:
        return 1


class Both:
    def first(self) -> int:
        return 4

    def second(self) -> Dog:
        return Dog("second")


def name(s: Source[Animal]) -> str:
    return s.get().name


def pair(p: Pair[int, Dog]) -> str:
    return p.second().name * p.first()


def main() -> None:
    s: Source[Dog] = make("Rex")
    print(bark(s), bark(Kennel("Fido")), name(Kennel("Ann")), name(s))
    print(int_of(One()), pair(Both()))
    xs: list[Source[int]] = [One(), One()]
    print(ints(xs))
    a: Source[Animal] = s
    print(a.get().name)


main()
