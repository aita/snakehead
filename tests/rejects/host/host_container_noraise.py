# error: 9:12: first is claimed @noraise (line 7), but this calls the host method Names.__getitem__, which may raise
from snakehead.pragma import noraise

from pads import Names


@noraise
def first(names: Names) -> str:
    return names[0]   # at() is claimed, the index is not
