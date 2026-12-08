"""Range proofs (R1, R2, R4): which list indexes compile unchecked (xs.unchecked(i)).

Proven, and unchecked:
- a range() counter bounded by a length: range(len(xs)), range(len(xs) - c), range(a, n)
  with a length alias n = len(xs) earlier in the same block, a counter of an outer loop;
- the counter plus or minus a constant, where it stays in range (xs[i + 1] under
  range(len(xs) - 1), xs[i - 1] from 1);
- step -1 from len(xs) - 1, and reversed(range(...));
- a list field p.f (p self or a local not reassigned), where the loop's body changes no length
  and stores no such field (R2);
- the counter arithmetic i + c of a proven counter and a small literal, in plain std::int64_t
  (no overflow check), since a list's length is far below 2**63 (R4).

Kept, though in range here: a negative start (xs[-1] wraps), a counter bounded by another
list, an append in the loop, an alias assigned twice, a step of 2, constant indexes. A field
path keeps its check where the loop stores the field (on any receiver of the class or a
subclass), assigns its local receiver, or calls a function or method (R3 covers calls).
Arithmetic that is not a proven counter plus a literal (i * 2, a step of 2) keeps its overflow
check. The kept checks that raise IndexError, where CPython does, are in
tests/expect/range_proofs (the index may reach len(xs); a pop, clear, del, slice store or call
between the alias and the loop or in the loop's body; the list or the alias assigned again; a
field stored in the loop).
"""


def pairs(xs: list[float]) -> float:
    # n-body's loop: a length alias, an inner range from i + 1
    total = 0.0
    n = len(xs)
    for i in range(n):
        a = xs[i]
        for j in range(i + 1, n):
            total += a * xs[j]
    return total


def steps(xs: list[int]) -> int:
    # (an append to another list in the body would keep every check: it may be xs)
    total = 0
    for i in range(len(xs) - 1):
        total = total * 10 + (xs[i + 1] - xs[i])
    return total


def from_one(xs: list[int]) -> int:
    total = 0
    for i in range(1, len(xs)):
        total += xs[i - 1] * xs[i]
    return total


def backwards(xs: list[int]) -> int:
    total = 0
    for i in range(len(xs) - 1, -1, -1):
        total = total * 10 + xs[i]
    return total


def reversed_ranges(xs: list[int]) -> int:
    total = 0
    n = len(xs)
    for i in reversed(range(n)):
        total = total * 10 + xs[i]
    for k in reversed(range(1, n)):
        total = total * 10 + xs[k - 1]
    for m in reversed(range(len(xs) - 1)):
        total = total * 10 + xs[m + 1]
    return total


def doubled_then_summed(xs: list[int]) -> int:
    # a comprehension appends only to the new list it builds: the alias still holds
    n = len(xs)
    ys = [x * 2 for x in xs]
    total = 0
    for i in range(n):
        total += xs[i] + ys[0]
    return total


def prefix_pairs(xs: list[int]) -> int:
    count = 0
    for i in range(len(xs)):
        for j in range(i):
            if xs[j] < xs[i]:
                count += 1
    return count


def smooth(xs: list[int]) -> None:
    # stores: xs[i] = ..., xs[i + 1] += ...
    for i in range(len(xs) - 1):
        xs[i] = xs[i] * 2
        xs[i + 1] += 1


def rounds(xs: list[int]) -> int:
    # an alias that holds in a while loop that keeps the length
    total = 0
    k = 0
    n = len(xs)
    while k < 2:
        for i in range(n):
            total += xs[i]
        k += 1
    return total


# -- proven: list fields (R2) -----------------------------------------------------------


class Bag:
    def __init__(self, items: list[int]) -> None:
        self.items = items

    def total(self) -> int:
        # a list field of self: items.unchecked(i), not items[i]
        total = 0
        for i in range(len(self.items)):
            total += self.items[i]
        return total

    def neighbours(self) -> int:
        # the field path with counter arithmetic: items.unchecked(i + 1)
        total = 0
        for i in range(len(self.items) - 1):
            total += self.items[i + 1] - self.items[i]
        return total

    def aliased(self) -> int:
        # n = len(self.items): a length alias of a field path
        n = len(self.items)
        total = 0
        for i in range(n):
            total += self.items[i]
        return total

    def backwards(self) -> int:
        total = 0
        for i in range(len(self.items) - 1, -1, -1):
            total = total * 10 + self.items[i]
        return total


def field_of_local(bag: Bag) -> int:
    # p.f where p is a local, not reassigned in the loop
    total = 0
    for i in range(len(bag.items)):
        total += bag.items[i]
    return total


# -- proven: counter arithmetic without its overflow check (R4) --------------------------


def offsets(xs: list[int]) -> int:
    # i + 1 is a proven counter plus a small literal: plain std::int64_t arithmetic
    total = 0
    for i in range(len(xs) - 1):
        total += xs[i + 1] + i + 1
    return total


def may_reach_end(xs: list[int]) -> int:
    # i + 1 cannot overflow under range(len(xs)), though it may reach len(xs): the arithmetic
    # is plain, the index keeps its check where it is one
    total = 0
    for i in range(len(xs)):
        total += i + 1
    return total


def scaled(xs: list[int]) -> int:
    # i * 2 is not a counter plus a literal: the multiplication keeps its overflow check
    total = 0
    for i in range(len(xs)):
        total += i * 2 + xs[i]
    return total


def wide_counter(xs: list[int]) -> int:
    # a step of 2 gives no proven counter: i + 1 keeps its overflow check
    total = 0
    for i in range(0, len(xs), 2):
        total += i + 1
        total += xs[i]
    return total


# -- kept: in range here, but not proven ------------------------------------------------
# (tests/expect/range_proofs: the kept checks that raise IndexError, as CPython does)


def negative_start(xs: list[int]) -> int:
    # xs[-1] is the last item: the check (and its wrap) stays
    total = 0
    for i in range(-1, len(xs)):
        total = total * 10 + xs[i]
    return total


def other_list(xs: list[int], ys: list[int]) -> int:
    total = 0
    for i in range(len(xs)):
        total += ys[i]
    return total


def append_in_loop(xs: list[int]) -> int:
    total = 0
    n = len(xs)
    for i in range(n):
        xs.append(i)
        total += xs[i]
    return total


def alias_reassigned(xs: list[int], shrink: bool) -> int:
    n = len(xs)
    if shrink:
        n = n - 1
    total = 0
    for i in range(n):
        total += xs[i]
    return total


def wide_step(xs: list[int]) -> int:
    total = 0
    for i in range(0, len(xs), 2):
        total += xs[i]
    return total


def first(xs: list[int]) -> int:
    return xs[0] + xs[len(xs) - 1]


def main() -> None:
    print(pairs([1.0, 2.0, 3.0, 4.0]), pairs([]), pairs([5.0]))
    print(steps([1, 4, 9, 16]), steps([]), steps([7]))
    print(from_one([1, 2, 3]), from_one([]), backwards([1, 2, 3]), backwards([]))
    print(reversed_ranges([1, 2, 3]), reversed_ranges([]), prefix_pairs([3, 1, 2, 5]))
    ys = [1, 2, 3]
    smooth(ys)
    print(ys, rounds([1, 2, 3]), rounds([]))
    print(negative_start([1, 2, 3]), other_list([1, 2], [5, 6, 7]), append_in_loop([1, 2]))
    print(alias_reassigned([1, 2, 3], False), alias_reassigned([1, 2, 3], True), wide_step([1, 2, 3, 4, 5]))
    print(first([4, 5, 6]), doubled_then_summed([1, 2, 3]))
    bag = Bag([3, 1, 4, 1, 5])
    print(bag.total(), bag.neighbours(), bag.aliased(), bag.backwards(), Bag([]).total())
    print(field_of_local(Bag([2, 7, 1])))
    print(offsets([1, 4, 9, 16]), may_reach_end([5, 6, 8]), scaled([2, 3, 5]))
    print(wide_counter([1, 2, 3, 4, 5]))


if __name__ == "__main__":
    main()
