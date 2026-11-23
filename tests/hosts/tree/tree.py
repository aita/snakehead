"""The tree test's host API under CPython: what tree.pyi describes (tree.cppm is the compiled
host)."""
from collections.abc import Callable


class TreeNode:
    """A node of the host's tree, with parent and child links."""

    def __init__(self) -> None:
        self._parent: TreeNode | None = None
        self._children: list[TreeNode] = []
        self._links = 0

    def weight(self) -> float:
        return 0.0

    def show(self) -> None:
        pass


_events: list[tuple[TreeNode, TreeNode]] = []
_handlers: list[Callable[[TreeNode, TreeNode], None]] = []


def _detach(node: TreeNode) -> None:
    p = node._parent
    if p is not None:
        p._children.remove(node)
        node._parent = None


def link(parent: TreeNode, child: TreeNode) -> None:
    a: TreeNode | None = parent
    while a is not None:
        if a is child:
            raise ValueError("a node cannot be linked under itself")
        a = a._parent
    _detach(child)
    parent._children.append(child)
    child._parent = parent
    child._links += 1
    _events.append((parent, child))


def unlink(node: TreeNode) -> None:
    _detach(node)


def child_count(node: TreeNode) -> int:
    return len(node._children)


def child(node: TreeNode, i: int) -> TreeNode:
    if i < 0 or i >= len(node._children):
        raise IndexError("child index out of range")
    return node._children[i]


def has_parent(node: TreeNode) -> bool:
    return node._parent is not None


def parent(node: TreeNode) -> TreeNode:
    if node._parent is None:
        raise ValueError("the node has no parent")
    return node._parent


def is_within(node: TreeNode, ancestor: TreeNode) -> bool:
    a: TreeNode | None = node
    while a is not None:
        if a is ancestor:
            return True
        a = a._parent
    return False


def times_linked(node: TreeNode) -> int:
    return node._links


def on_link(handler: Callable[[TreeNode, TreeNode], None]) -> None:
    _handlers.append(handler)


def flush() -> None:
    """Calls the handlers for the queued link events (the compiled driver calls tree::dispatch(),
    which does the same)."""
    now = list(_events)
    _events.clear()
    for p, c in now:
        for h in _handlers:
            h(p, c)


def children_of(node: TreeNode) -> list[TreeNode]:
    return list(node._children)


def adopt_all(parent: TreeNode, kids: list[TreeNode]) -> None:
    for k in kids:
        link(parent, k)


def take_last(xs: list[int]) -> int:
    if not xs:
        return 0
    return xs.pop()


def measure(names: list[str], sizes: list[int]) -> None:
    for s in names:
        sizes.append(len(s))


def kind_name(kind: int) -> str:
    if kind < 0 or kind > 2:
        return "other"
    return ["leaf", "branch", "root"][kind]


def count_in(text: str, part: str) -> int:
    if not part:
        raise ValueError("empty part")
    data = text.encode()
    piece = part.encode()
    n = 0
    at = data.find(piece)
    while at >= 0:
        n += 1
        at = data.find(piece, at + len(piece))
    return n


def c_length(text: str) -> int:
    data = text.encode()
    k = data.find(b"\0")
    return len(data) if k < 0 else k
