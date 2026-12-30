def total(prices):
    result = 0
    for price in prices:
        result += price
    return result


def label(value):
    if value > 100:
        return "large"
    return "small"


amount = total([30, 50, 40])
print(amount, label(amount))
