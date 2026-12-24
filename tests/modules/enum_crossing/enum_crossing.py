# SPDX-License-Identifier: MIT
from typing import Any

import dyn2
from sub import dyn1
from sub.base import Mode, Size
from sub.mid import Item, make


def main() -> None:
    dyn1.show(dyn1.same(Mode.ON), dyn1.same(Mode.OFF))
    m = dyn1.give()
    dyn1.show(m, isinstance(m, Mode))
    if isinstance(m, Mode):
        print(m == Mode.OFF, m.flip(), {Mode.OFF: "o"}[m])
    print(dyn1.hinted(Mode.ON), dyn1.hinted(Mode.ON) == Mode.OFF)
    dyn1.show(dyn2.look())
    it = make()
    dyn1.show(dyn2.put(it, Mode.OFF), it.mode, it.mode == Mode.OFF, it.size == Size.M)
    d: dict[str, Any] = {}
    dyn1.held(d)
    v = d["m"]
    dyn1.show(v, isinstance(v, Mode) and v == Mode.ON, dyn1.same(v))
    x: Any = Mode.ON
    dyn1.show(x, isinstance(x, Mode) and x == Mode.ON, dyn1.same(x))


main()
