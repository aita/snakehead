# error: 7:5: main is claimed @noalloc (line 5), but this writes a log record
from snakehead import log, noalloc


@noalloc
def main() -> None:
    log.info("m")
