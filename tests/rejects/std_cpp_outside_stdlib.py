# error: 2:30: from snakehead.pragma import cpp: cpp is for a standard module's own code only (a program's host functions come from snakehead.build)
from snakehead.pragma import cpp


@cpp("std::sqrt")
def root(x: float) -> float: ...
