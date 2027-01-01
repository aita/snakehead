"""Arguments that only the call holds (docs/design/caller-roots.md): what each function is given is dropped, by the function itself or
by what it calls, from wherever the caller read it, while the function still uses it. With SNAKEHEAD_CALLER_ROOTS the function has no
slot for it, so a caller that kept none shows under the stress mode (tests/corpus_test.py --stress)."""

from __future__ import annotations

from collections.abc import Callable, Iterator


class Node:
    def __init__(self, name: str, kids: list[Node]) -> None:
        self.name = name
        self.kids = kids
        self.next: Node | None = None

    def drop_then_read(self, holder: list[Node]) -> str:
        holder.clear()
        churn(3)
        return self.name + str(len(self.kids))

    def through_self(self, holder: list[Node]) -> str:
        return self.drop_then_read(holder) + self.name


class Box:
    node: Node | None = None


shelf: list[Node] = []
box = Box()


def churn(n: int) -> int:
    made = [str(i) + "x" * i for i in range(n)]
    return len("".join(made))


def node(name: str) -> Node:
    return Node(name + "!", [Node(name + str(i), []) for i in range(2)])


# an element of a container that the callee empties; a field that it sets; a module's variable
def element(n: Node, holder: list[Node]) -> str:
    holder.clear()
    churn(4)
    return n.name + n.kids[1].name


def field(n: Node, b: Box) -> str:
    b.node = None
    churn(4)
    return n.name + n.kids[0].name


def from_shelf(n: Node) -> str:
    shelf.clear()
    churn(4)
    return n.name


# a parameter assigned in the callee, and one that is passed on and on
def reassigned(n: Node, last: str) -> str:
    out = n.name
    churn(2)
    n = node(last)
    churn(2)
    return out + n.name + last


def deep(n: Node, text: str, depth: int) -> str:
    if depth == 0:
        churn(3)
        return n.name + text
    return deep(n, text, depth - 1) + str(depth)


# an exception passes through, and the handler calls with what only it holds
def fails(n: Node, text: str) -> str:
    churn(2)
    if len(n.kids) == 2:
        raise ValueError(n.name + text)
    return text


def caught(n: Node) -> str:
    try:
        return fails(node("in"), n.name + "?")
    except ValueError as e:
        return reads_error(e, str(e) + "+") + n.name
    finally:
        churn(2)


def reads_error(e: ValueError, text: str) -> str:
    churn(3)
    return str(e) + text


# a generator's body calls, and its caller gives what it yields
def walk(n: Node) -> Iterator[str]:
    for k in n.kids:
        yield element(node(k.name), [k])
    yield n.name


def joined(a: str, b: str) -> str:
    churn(2)
    return a + "," + b


# functions that are values as well: a key function, a function value, a bound method
def key_of(n: Node) -> str:
    churn(2)
    return n.name[-1] + n.name


def apply(f: Callable[[Node], str], n: Node) -> str:
    churn(2)
    return f(n) + key_of(n)


def chain(n: int) -> Node:
    first = node("c")
    at = first
    for i in range(n):
        after = node("c" + str(i))
        at.next = after
        at = after
    return first


def last_of(n: Node) -> str:
    while n.next is not None:
        churn(1)
        n = n.next
    return n.name


def two(a: str, b: str, c: Node) -> str:
    churn(2)
    return a + b + c.name


def big(n: int, by: int) -> int:
    churn(2)
    return n * by + n


def main() -> None:
    for i in range(3):
        t = str(i)
        held = [node("a" + t)]
        print(element(held[0], held))
        box.node = node("b" + t)
        boxed = box.node
        if boxed is not None:
            print(field(boxed, box))
        shelf.append(node("s" + t))
        print(from_shelf(shelf[0]))
        print(reassigned(node("r"), t + "new"), deep(node("d"), t + "text", 5))
        print(caught(node("e")))
        out = ""
        for w in walk(node("g")):
            out = joined(out, w)
        print(out)
        held = [node("m")]
        print(held[0].through_self(held), node("t").drop_then_read([]))
        print(" ".join(x.name for x in sorted([node("z"), node("y")], key=key_of)))
        print(apply(key_of, node("v")), apply(lambda n: joined(n.name, t), node("w")))
        print(last_of(chain(4)), two(t + "1", t + "2", node("3")))
        print(big(1 << 70, big(1 << 65, 3)) % 1000007)


main()
