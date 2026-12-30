from abc import ABC, abstractmethod
from dataclasses import dataclass


class Account(ABC):
    def __init__(self, owner: str) -> None:
        self.owner = owner
        self.cents = 0

    @abstractmethod
    def fee(self) -> int: ...

    def pay(self, cents: int) -> None:
        self.cents += cents - self.fee()

    @property
    def balance(self) -> float:
        return self.cents / 100

    def __str__(self) -> str:
        return f"{self.owner}: {self.balance:.2f}"


class Basic(Account):
    def fee(self) -> int:
        return 5


@dataclass(order=True)
class Version:
    major: int
    minor: int

    @classmethod
    def parse(cls, text: str) -> "Version":
        major, minor = text.split(".")
        return cls(int(major), int(minor))


def main() -> None:
    account = Basic("Ada")
    account.pay(1005)
    print(account)
    print(max(Version.parse("1.9"), Version.parse("1.10")))


if __name__ == "__main__":
    main()
