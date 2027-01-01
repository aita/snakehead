"""A function whose last statement is `while 1:` does not reach its end: it gives no None there,
and the names of the loop keep their types."""


def largest_first(n):
    best = 0
    places = list(range(n))
    while 1:
        first = places[0]
        if first > best:
            best = first
        while n != 0:
            n -= 1
            places.append(places.pop(0))
        else:
            return best


print(largest_first(4))
