def price(prices: dict[str, int], name: str) -> int:
    return prices[name]


def main() -> None:
    prices = {"tea": 300}
    print(price(prices, "tea"))
    print(price(prices, "coffee"))


main()
