# error: 9:20: LEVEL, a variable that its module sets again, as a field's default: not supported yet
from dataclasses import dataclass

from lib import gauge


@dataclass
class Meter:
    level: float = gauge.LEVEL


gauge.fill(2.0)
print(Meter())
