# error: 7:11: printing a list[u32] is not supported yet
from snakehead import u32


def main() -> None:
    xs = [u32(1)]
    print(xs)
