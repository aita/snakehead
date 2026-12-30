"""A default that is a variable of another module: its value when the def ran, whatever that module gives the variable since."""
import setting
from setting import SIZE as first


def whole(n: int = setting.SIZE) -> int:
    return n


def part(n: int = first + 1) -> int:
    return n


class Box:
    def twice(self, n: int = setting.SIZE * 2) -> int:
        return n


print(whole(), setting.here(), part(), Box().twice())
setting.grow(9)
print(whole(), setting.here(), part(), Box().twice(), setting.SIZE)
