# Two modules each have a type of one name, an object and an Enum: a generic class of the one is not that of the other.
import one
import two
from box import Some


def main() -> None:
    print(
        one.f(Some(one.Kind(1)), Some(one.Kind(1))),
        one.f(Some(one.Kind(1)), Some(one.Kind(2))),
    )
    print(
        two.f(Some(two.Kind.A), Some(two.Kind.C)),
        two.f(Some(two.Kind.C), Some(two.Kind.C)),
    )
    print(Some(two.Kind.C), Some(one.Kind(3)))


main()
