"""What the program gives its plug-ins beside the standard library: values of the modules that it imports itself."""
import datetime
import re
from decimal import Decimal


class Refused(ValueError):
    def __str__(self) -> str:
        return f"refused: {len(self.args)}"


def born() -> datetime.date:
    return datetime.date(1999, 12, 31)


def age(day: datetime.date) -> int:
    return day.year - born().year


def price() -> Decimal:
    return Decimal("9.99")


def refuses(what: str) -> None:
    raise Refused(what)


def words(text: str) -> list[str]:
    return re.findall(r"\w+", text)
