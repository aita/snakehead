# SPDX-License-Identifier: MIT
"""snakehead.log: the main module logs under its package's name, the others under their own; an exception's class
of another module is named alone; levels by the prefix the modules share. `python -m shop`."""
from snakehead import log as logs

from shop import stock
from shop.stock import StockError, take


class Out:
    def write(self, s: str, /) -> int:
        print(s, end="")
        return len(s)


def bad(r: logs.Record) -> None:
    raise StockError(r.msg)


def main() -> None:
    logs.configure(sink=logs.tee((0, logs.Text(Out(), time=False)), (0, lambda r: print(stock.short(r)))))
    logs.info("open")
    take(1)
    logs.configure(levels={"shop.stock": logs.DEBUG, "shop": logs.ERROR})
    logs.info("off")
    take(2)
    try:
        take(4)
    except StockError as e:
        logs.error("refused", error=e)
    logs.configure(sink=bad)
    logs.error("lost")


if __name__ == "__main__":
    main()
