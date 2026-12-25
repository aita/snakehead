from dataclasses import dataclass


@dataclass
class Item:
    name: str
    price: int
    tags: list[str]


class Cart:
    def __init__(self) -> None:
        self.items: list[Item] = []
        self.count: dict[str, int] = {}

    def add(self, item: Item, n: int = 1) -> None:
        if n <= 0:
            raise ValueError(f"bad count: {n}")
        self.items.append(item)
        self.count[item.name] = self.count.get(item.name, 0) + n

    def total(self) -> int:
        return sum(i.price * self.count[i.name] for i in self.items)

    def tagged(self, tag: str) -> list[str]:
        return [i.name for i in self.items if tag in i.tags]


def main() -> None:
    cart = Cart()
    cart.add(Item("pen", 120, ["blue", "paper"]), 3)
    cart.add(Item("book", 900, ["paper"]))
    try:
        cart.add(Item("x", 1, []), 0)
    except ValueError as e:
        print("error:", e)
    for name, n in cart.count.items():
        print(name, n)
    print(cart.total(), cart.tagged("paper"))


main()
