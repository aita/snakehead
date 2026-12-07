# error: 7:5: pad is claimed @noraise (line 5), but this may raise MemoryError
from snakehead import noraise


@noraise
def pad(b: bytearray, n: int) -> None:
    b *= n
