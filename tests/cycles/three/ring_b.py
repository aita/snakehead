"""Imports ring_c (which imports ring_a back), then derives Gear from ring_c's Wheel."""
import ring_c

print("ring_b: start")


class Gear(ring_c.Wheel):
    def weight(self) -> int:
        return self.n * ring_c.TEETH


def count() -> int:
    return ring_c.spokes() + 1


print("ring_b: end")
