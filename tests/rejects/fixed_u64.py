# error: 2:19: u64 is not supported yet: its values above 2**63 - 1 do not fit in an int
from snakehead import u64


def main() -> None:
    print(u64(1))
