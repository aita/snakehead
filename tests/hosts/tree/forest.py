"""Script objects kept alive by a host's links alone (SPEC.md 5.2 B3), and callbacks, lists and
strings across the boundary (SPEC.md 9.5 S5).

The driver (tree_run.cpp; run.py under CPython) holds only the root, in a Handle. Every other
Item, with its name, tags and payload, is reachable only through the host's TreeNode links,
whose trace function snakehead stubgen generated. Each step re-links nodes, drops subtrees and makes
garbage while the collector marks in its test mode (one object per step, each mark checked
against a stop-the-world one), so a store through the host's links that missed the write barrier
would stop the program. A link handler, a closure the host keeps in a Handle, counts the links
the host queued and runs later inside a host entry (the driver's, or flush() from script code).
"""
from tree import (TreeNode, adopt_all, c_length, child, child_count, children_of, count_in,
                  flush, has_parent, is_within, kind_name, link, measure, on_link, parent, take_last,
                  times_linked, unlink)


class Payload:
    def __init__(self, seed: int) -> None:
        self.values = [seed * k % 97 for k in range(8)]
        self.label = f"p{seed}"


class Item(TreeNode):
    def __init__(self, name: str, seed: int) -> None:
        super().__init__()
        self.name = name
        self.tags = [f"t{seed % 5}", f"u{seed % 3}"]
        self.payload = Payload(seed)

    def weight(self) -> float:
        return float(sum(self.payload.values))

    def show(self) -> None:
        print(f"  {self.name}/{self.payload.label} tags {','.join(self.tags)} children {child_count(self)}")


class Marker(TreeNode):
    """A node of another script class, told apart from the Items by its descriptor."""

    def __init__(self) -> None:
        super().__init__()

    def weight(self) -> float:
        return 0.0

    def show(self) -> None:
        print("  marker")


class Log:
    def __init__(self) -> None:
        self.count = 0
        self.weight = 0.0


def check_link(p: TreeNode, c: TreeNode) -> None:
    if times_linked(c) == 0 or child_count(p) == 0:
        print("bad link event")


def install() -> None:
    """Handlers the host keeps: a module function, and a closure whose Log is reachable only
    through it."""
    on_link(check_link)
    log = Log()

    def on_linked(p: TreeNode, c: TreeNode) -> None:
        log.count += 1
        log.weight += c.weight()
        if log.count % 60 == 0:
            print("links", log.count, "weight", log.weight)
            p.show()
            c.show()

    on_link(on_linked)


def nodes(root: TreeNode) -> list[TreeNode]:
    """Every node under root, depth first, through the host's links."""
    out: list[TreeNode] = []
    stack = [root]
    while len(stack) > 0:
        n = stack.pop()
        out.append(n)
        kids = children_of(n)
        for k in range(len(kids) - 1, -1, -1):
            stack.append(kids[k])
    return out


def build(count: int) -> TreeNode:
    root = Item("root", 0)
    made: list[TreeNode] = [root]
    for i in range(1, count):
        it = Item(f"n{i}", i)
        link(made[(i * 7) % len(made)], it)
        made.append(it)
    return root


def pick(root: TreeNode, seed: int) -> TreeNode:
    """A node found by walking down from root through the host's links: the script holds it
    only in locals, which the collector never scans (it runs between script calls)."""
    n = root
    s = seed
    while child_count(n) > 0 and s % 5 != 0:
        n = child(n, s % child_count(n))
        s = s // 2
    return n


def step(root: TreeNode, i: int) -> None:
    # move a few nodes under others (never under themselves): a store into the host's links
    # while a mark may be under way
    for k in range(3):
        a = pick(root, i * 131 + k * 37 + 11)
        b = pick(root, i * 71 + k * 53 + 5)
        if has_parent(a) and not is_within(b, a):
            link(b, a)
    # drop a subtree now and then: garbage once nothing else refers to it
    if i % 4 == 3:
        victim = pick(root, i * 17 + 3)
        if has_parent(victim) and child_count(victim) < 6:
            unlink(victim)
    # new items, adopted as a list
    fresh: list[TreeNode] = []
    for k in range(2 + i % 3):
        fresh.append(Item(f"s{i}.{k}", i * 3 + k))
    adopt_all(pick(root, i * 3 + 1), fresh)
    # garbage that is never linked
    junk: list[str] = []
    for k in range(120):
        junk.append(f"g{i}-{k}")
    if i % 7 == 6:
        flush()


def report(root: TreeNode) -> None:
    total = 0.0
    depth_sum = 0
    linked = 0
    shown = 0
    all_nodes = nodes(root)
    print(f"{len(all_nodes)} nodes")
    for n in all_nodes:
        d = 0
        m = n
        while has_parent(m):
            m = parent(m)
            d += 1
        depth_sum += d
        linked += times_linked(n)
        total += n.weight()
        if child_count(n) > 0 and shown < 6:
            shown += 1
            n.show()
            child(n, 0).show()
    print(f"weight {total}, depth {depth_sum}, links {linked}")


def downcasts(root: TreeNode) -> None:
    """Host-class values narrowed to the script's subclasses (isinstance(), `type(x) is C`,
    hasattr()), through their descriptors, as the host's snakehead::as<T> narrows them."""
    m = Marker()
    link(root, m)
    items = 0
    names = 0
    for n in nodes(root):
        if isinstance(n, Item):
            items += 1
            names += len(n.name)
        elif type(n) is Marker:
            print("marker under", type(parent(n)).__name__, "weight", n.weight())
    print("items", items, "name length", names, type(root).__name__, hasattr(root, "payload"), isinstance(m, Item))
    unlink(m)


def boundary() -> None:
    """Lists and strings both ways."""
    kinds = [kind_name(k) for k in range(-1, 4)]
    print("kinds", kinds)
    print("count", count_in("abcabcab", "ab"), count_in("héllo wörld ö", "ö"), count_in("aaaa", "aa"))
    print("c length", c_length("plain"), c_length("nul\0inside"), c_length(""))
    sizes = [1]
    # the host appends to the list being iterated: the loop sees the new elements, as CPython's
    for s in sizes:
        if len(sizes) < 6:
            measure([kind_name(s % 3), "é" * s], sizes)
    print("sizes", sizes)
    xs = [5, 6, 7]
    print("took", take_last(xs), take_last(xs), xs)


def shrinking() -> int:
    """The host shortens the list inside a loop over range(len(xs)): the index past the new
    end faults (SPEC.md 5.2 B9: a container may change in a host call)."""
    xs = [10, 20, 30, 40, 50, 60]
    total = 0
    for i in range(len(xs)):
        total += xs[i]
        take_last(xs)
    return total
