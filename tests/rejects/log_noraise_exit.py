# error: 14:5: main is claimed @noraise (line 12), but this may raise SystemExit
import sys

from snakehead import log, noraise


class Leaves:
    def __repr__(self) -> str:
        sys.exit(3)


@noraise
def main(x: Leaves) -> None:
    log.info("m", x=x)


main(Leaves())
