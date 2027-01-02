# SPDX-License-Identifier: MIT
# snakehead: mode=python
# pedantic_test: --config=lints.unchecked-any="warn"
# pedantic_test: --config=lints.unchecked-any="off"
# pedantic_test: --config=lints.untyped="off" --config=lints.unchecked-any="warn"
# A program may declare an Any, and may do nothing with it before it has said which type it is
import json
from typing import Any

from snakehead.types import narrow


def port(config: Any) -> int:
    return config["port"] + 1


def checked_port(config: Any) -> int:
    if not isinstance(config, dict):
        raise TypeError("a table is expected")
    return narrow(int, config["port"]) + 1


def expected(config: Any) -> int:
    n: int = config
    return n


def let_through(config: Any) -> int:
    return len(config)  # snakehead: ignore[unchecked-any]


class Held:
    def __init__(self, value: Any) -> None:
        self.value: Any = value

    def size(self) -> int:
        if isinstance(self.value, (list, tuple)):
            return len(self.value)
        return len(self.value)


def items(x: Any) -> None:
    # what a tested dict or list holds is an Any again; the test is of the value the name had
    if isinstance(x, dict):
        for k, v in x.items():
            print(narrow(str, k), v)
        print(len(x), sorted(x.keys()))
        x = x["a"]
        print(len(x))
    while not isinstance(x, tuple):
        x = (x,)
    print(len(x))


def left_untested(x: Any) -> int:
    # the break leaves the outer loop with a value that is no tuple
    while not isinstance(x, tuple):
        for _ in range(1):
            pass
        else:
            break
        x = (x,)
    return len(x)


def untyped(x):
    # the cause is `untyped`'s: what is done with the name is not reported beside it
    return x[0]


def main() -> None:
    table = json.loads('{"port": 1}')
    print(port(table), checked_port(table), expected(3), let_through([1]), Held([1]).size())
    items({"a": [1]})
    print(left_untested([1]))
    print(untyped([1]), untyped("a"), untyped({0: None}))


if __name__ == "__main__":
    main()
