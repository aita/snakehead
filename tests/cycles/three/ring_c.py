"""Closes the cycle: imports ring_a, still initialising, whose Part is bound by then."""
import ring_a

print("ring_c: start")
TEETH = 4


class Wheel(ring_a.Part):
    def spin(self) -> str:
        return "spin " + str(self.n)


def spokes() -> int:
    return ring_a.SCALE * 2


print("ring_c: end")
