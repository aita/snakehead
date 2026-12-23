"""Host functions that take several values (controls.hpp): *args, `T | list[T]` parameters, one value
or a list of them, and keyword-only ones."""
from snakehead import i32, noalloc

from controls import Button, Controls, clamp, count, find, held, sum, total, weigh


def name(i: int) -> str:
    return "key" + str(i)


def logged(text: str, log: list[str]) -> str:
    log.append(text)
    return text


def either(flag: bool) -> str | list[str]:
    if flag:
        return "one"
    return ["two", "three"]


class Combo(Button):
    def __init__(self, keys: list[str]) -> None:
        super().__init__("combo", keys, hold=2.0)
        self.size = len(keys)


class Plain(Button):
    """One that takes the host class's constructor over."""

    def twice(self) -> str:
        return self.text() * 2


@noalloc
def level(xs: list[float]) -> float:
    """Written-out values and a list of floats are seen in place: nothing is made."""
    t = total(xs) + total(0.5, 2.0) + total([1.0, 2.0])
    if held("space", "w", pad="a") and not held("x", pad=[]):
        t += 1.0
    return t


def buttons() -> None:
    controls = Controls()
    print(controls.button("space", "w", pad="a").text())
    print(controls.button("x", pad=["b", "r2"], mouse="left").text())
    print(controls.button().text(), controls.button(mouse=["left"]).text(), controls.button("q", pad=[]).text())
    names = ["up", "down"]
    print(controls.button(*names, pad=names).text())
    print(controls.button("first", *names, "last", *[name(i) for i in range(20)]).text())
    print(controls.button(name(1), name(2), pad=name(3), mouse=[name(4), "m" + name(5)]).text())
    print(controls.button(pad=either(True), mouse=either(False)).text(), controls.made())
    pair = ("left", "right")
    print(controls.button(*pair, "up").text())
    log: list[str] = []
    b = controls.button(logged("a", log), logged("b", log), mouse=logged("c", log), pad=[logged("d", log), logged("e", log)])
    print(b.text(), log)   # evaluated in the order written
    big = [name(i) for i in range(40)]
    print(len(controls.button(*big).text()), len(controls.button(pad=big).text()))
    one = controls.button("x")
    best = controls.longest(one, controls.button("a long name"), controls.button("y"))
    print(best.text() if best is not None else "none", controls.longest() is None)
    print([controls.button(k, pad=k + "!").text() for k in names])


def constructors() -> None:
    print(Button().text(), Button("jump", "space").text(), Button("run", ["shift", "r"], hold=0.5).text())
    b = Button("fire", keys=["f"], hold=1.5)
    print(b.text(), b.hold())
    combo = Combo(["down", "punch"])
    print(combo.text(), combo.hold(), combo.size)
    keys = [name(k) for k in range(2)]
    print(Plain("p", keys).twice(), Plain(name(3), name(4), hold=1.0).text(), Plain().text())


def numbers() -> None:
    print(total([1.0, 2.5]), total(4.0), total([1.0], scale=3.0), total([]))
    print(sum(1), sum(1, 2, 3), sum(0, *[10 * k for k in range(30)]), sum(5, *[1, 2], 3))
    print(weigh(i32(1), i32(2), i32(3)), weigh(*[i32(7), i32(8)]))
    print(count(True, False, True), count(*[k % 3 == 0 for k in range(10)]))
    print(clamp(5), clamp(500), clamp(-5, low=-3), clamp(50, high=10, low=1))
    print(level([1.0, 2.0, 3.0]))


def errors() -> None:
    try:
        print(find("a", "", "b"))
    except ValueError as e:
        print("ValueError:", e)
    try:
        print(sum(1, 2, 2**70))
    except OverflowError as e:
        print("OverflowError:", e)
    try:
        print(sum(1, *[2**70, 1]))
    except OverflowError as e:
        print("OverflowError:", e)
    print(sum(1, 2**62))


def main() -> None:
    buttons()
    constructors()
    numbers()
    errors()


if __name__ == "__main__":
    main()
