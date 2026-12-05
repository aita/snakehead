# error: 2:23: from snakehead import cpp is not supported (a host API needs its stub in snakehead.build)
from snakehead import cpp


@cpp("std::sqrt")
def root(x: float) -> float: ...
