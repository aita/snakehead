"""Optional from None: a variable that starts as None, a field that does, a default of None,
a function that returns None on some paths; and generators without hints."""


class Node:
    def __init__(self, value):
        self.value = value
        self.next = None


def chain(values):
    head = None
    for v in reversed(values):
        node = Node(v)
        node.next = head
        head = node
    return head


def find(xs, target):
    for i in range(len(xs)):
        if xs[i] == target:
            return i
    return None


def longest(words):
    best = None
    for w in words:
        if best is None or len(w) > len(best):
            best = w
    return best


def label(n, suffix=None):
    if suffix is None:
        return str(n)
    return str(n) + suffix


def countdown(n):
    while n > 0:
        yield n
        n -= 1


def evens(xs):
    for x in xs:
        if x % 2 == 0:
            yield x


def main():
    n = chain([1, 2, 3])
    total = 0
    while n is not None:
        total += n.value
        n = n.next
    print(total)
    print(find([4, 5, 6], 5), find([4, 5, 6], 9))
    print(longest(["a", "abc", "ab"]), longest([]))
    print(label(3), label(4, "th"))
    print(list(countdown(3)))
    print(sum(evens([1, 2, 3, 4, 6])))


if __name__ == "__main__":
    main()
