"""__name__ in a program of several modules (python -m names): "__main__" in the first module
(a package's __main__.py), the dotted name in the others, read inside functions, through an
imported module (m.__name__, also after `import a.b as c` and a relative import), in an f-string
and as a default argument. A submodule imports its sibling while their package is still
loading."""
import names.kin as kin
import names.parts.inner
import names.parts.inner as inner_alias
from names import package_name
from names.parts import inner, labelled
from . import parts


def label(prefix: str = __name__) -> str:
    return f"{prefix}:{__name__}"


def main() -> None:
    print(__name__)
    print(package_name())
    print(inner.who())
    print(kin.a.siblings())
    print(names.parts.inner.__name__, inner_alias.__name__, inner.__name__, parts.__name__)
    print(label(), label("x"))
    print(labelled())
    print(__name__ == "__main__", inner.__name__ == "__main__")


if __name__ == "__main__":
    main()
