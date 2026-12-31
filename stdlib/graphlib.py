# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: dynamic
"""graphlib: CPython 3.14's topological sort, as dynamic code (SPEC.md 3.2).

A node is any hashable value: the methods take and give Anys, so a typed caller narrows what
get_ready() and static_order() give it. The class is not generic (typeshed's is): a typed program
writes TopologicalSorter, not TopologicalSorter[str].

Adapted from CPython 3.14's Lib/graphlib.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (snakehead/stdlib/LICENSE-CPYTHON in
this repository). Changes: typeshed's types on the public signatures; no __class_getitem__ and no
__slots__; the nodes' records hold each
other's, and _find_cycle()'s walk.
"""

from typing import Any
from collections.abc import Iterator

__all__ = ["TopologicalSorter", "CycleError"]

_NODE_OUT: int = -1
_NODE_DONE: int = -2

# Where _find_cycle has a node that is not in its stack: not met yet, or met and left
_UNSEEN: int = -1
_LEFT: int = -2


class _NodeInfo:
    def __init__(self, node: Any) -> None:
        # The node this class is augmenting.
        self.node = node

        # Number of predecessors, generally >= 0. When this value falls to 0,
        # and is returned by get_ready(), this is set to _NODE_OUT and when the
        # node is marked done by a call to done(), set to _NODE_DONE.
        self.npredecessors: int = 0

        # List of successor nodes. The list can contain duplicated elements as
        # long as they're all reflected in the successor's npredecessors attribute.
        self.successors: list[Any] = []

        # The record of each of them.
        self.infos: list[_NodeInfo] = []

        # _find_cycle's: the node's place in the stack, and how many of its successors were taken.
        self.place: int = _UNSEEN
        self.taken: int = 0


class CycleError(ValueError):
    """Subclass of ValueError raised by TopologicalSorter.prepare if cycles
    exist in the working graph.

    If multiple cycles exist, only one undefined choice among them will be reported
    and included in the exception. The detected cycle can be accessed via the second
    element in the *args* attribute of the exception instance and consists in a list
    of nodes, such that each node is, in the graph, an immediate predecessor of the
    next node in the list. In the reported list, the first and the last node will be
    the same, to make it clear that it is cyclic.
    """

    pass


class TopologicalSorter:
    """Provides functionality to topologically sort a graph of hashable nodes"""

    def __init__(self, graph: Any = None) -> None:
        self._node2info = {}
        self._infos: list[_NodeInfo] = []   # its values
        self._ready_nodes: list[Any] | None = None
        self._npassedout: int = 0
        self._nfinished: int = 0

        if graph is not None:
            own = type(self) is not TopologicalSorter   # (a subclass may have an add() of its own)
            for node, predecessors in graph.items():
                if own:
                    self.add(node, *predecessors)
                else:
                    self._add(node, tuple(predecessors))

    def _get_nodeinfo(self, node: Any) -> _NodeInfo:
        if (result := self._node2info.get(node)) is None:
            self._node2info[node] = result = _NodeInfo(node)
            self._infos.append(result)
        return result

    def add(self, node: Any, *predecessors: Any) -> None:
        """Add a new node and its predecessors to the graph.

        Both the *node* and all elements in *predecessors* must be hashable.

        If called multiple times with the same node argument, the set of dependencies
        will be the union of all dependencies passed in.

        It is possible to add a node with no dependencies (*predecessors* is not provided)
        as well as provide a dependency twice. If a node that has not been provided before
        is included among *predecessors* it will be automatically added to the graph with
        no predecessors of its own.

        Raises ValueError if called after "prepare".
        """
        if self._ready_nodes is not None:
            raise ValueError("Nodes cannot be added after a call to prepare()")
        self._add(node, predecessors)

    def _add(self, node: Any, predecessors: tuple[Any, ...]) -> None:
        # Create the node -> predecessor edges
        nodeinfo: _NodeInfo = self._get_nodeinfo(node)
        nodeinfo.npredecessors += len(predecessors)

        # Create the predecessor -> node edges
        for pred in predecessors:
            pred_info: _NodeInfo = self._get_nodeinfo(pred)
            pred_info.successors.append(node)
            pred_info.infos.append(nodeinfo)

    def prepare(self) -> None:
        """Mark the graph as finished and check for cycles in the graph.

        If any cycle is detected, "CycleError" will be raised, but "get_ready" can
        still be used to obtain as many nodes as possible until cycles block more
        progress. After a call to this function, the graph cannot be modified and
        therefore no more nodes can be added using "add".

        Raise ValueError if nodes have already been passed out of the sorter.

        """
        if self._npassedout > 0:
            raise ValueError("cannot prepare() after starting sort")

        if self._ready_nodes is None:
            self._ready_nodes = [
                i.node for i in self._infos if i.npredecessors == 0
            ]
        # ready_nodes is set before we look for cycles on purpose:
        # if the user wants to catch the CycleError, that's fine,
        # they can continue using the instance to grab as many
        # nodes as possible before cycles block more progress
        cycle = self._find_cycle()
        if cycle:
            raise CycleError("nodes are in a cycle", cycle)

    def get_ready(self) -> tuple[Any, ...]:
        """Return a tuple of all the nodes that are ready.

        Initially it returns all nodes with no predecessors; once those are marked
        as processed by calling "done", further calls will return all new nodes that
        have all their predecessors already processed. Once no more progress can be made,
        empty tuples are returned.

        Raises ValueError if called without calling "prepare" previously.
        """
        if self._ready_nodes is None:
            raise ValueError("prepare() must be called first")

        # Get the nodes that are ready and mark them
        result = tuple(self._ready_nodes)
        n2i = self._node2info
        for node in result:
            n2i[node].npredecessors = _NODE_OUT

        # Clean the list of nodes that are ready and update
        # the counter of nodes that we have returned.
        self._ready_nodes.clear()
        self._npassedout += len(result)

        return result

    def is_active(self) -> bool:
        """Return ``True`` if more progress can be made and ``False`` otherwise.

        Progress can be made if cycles do not block the resolution and either there
        are still nodes ready that haven't yet been returned by "get_ready" or the
        number of nodes marked "done" is less than the number that have been returned
        by "get_ready".

        Raises ValueError if called without calling "prepare" previously.
        """
        if self._ready_nodes is None:
            raise ValueError("prepare() must be called first")
        return self._nfinished < self._npassedout or bool(self._ready_nodes)

    def __bool__(self) -> bool:
        return self.is_active()

    def done(self, *nodes: Any) -> None:
        """Marks a set of nodes returned by "get_ready" as processed.

        This method unblocks any successor of each node in *nodes* for being returned
        in the future by a call to "get_ready".

        Raises ValueError if any node in *nodes* has already been marked as
        processed by a previous call to this method, if a node was not added to the
        graph by using "add" or if called without calling "prepare" previously or if
        node has not yet been returned by "get_ready".
        """

        if self._ready_nodes is None:
            raise ValueError("prepare() must be called first")

        n2i = self._node2info
        successor_info: _NodeInfo
        i: int

        for node in nodes:

            # Check if we know about this node (it was added previously using add()
            if (nodeinfo := n2i.get(node)) is None:
                raise ValueError(f"node {node!r} was not added using add()")

            # If the node has not being returned (marked as ready) previously, inform the user.
            stat = nodeinfo.npredecessors
            if stat != _NODE_OUT:
                if stat >= 0:
                    raise ValueError(
                        f"node {node!r} was not passed out (still not ready)"
                    )
                elif stat == _NODE_DONE:
                    raise ValueError(f"node {node!r} was already marked done")
                else:
                    assert False, f"node {node!r}: unknown status {stat}"

            # Mark the node as processed
            nodeinfo.npredecessors = _NODE_DONE
            successors: list[Any] = nodeinfo.successors
            infos: list[_NodeInfo] = nodeinfo.infos

            # Go to all the successors and reduce the number of predecessors, collecting all the ones
            # that are ready to be returned in the next get_ready() call.
            i = 0
            for successor_info in infos:
                successor_info.npredecessors -= 1
                if successor_info.npredecessors == 0:
                    self._ready_nodes.append(successors[i])
                i += 1
            self._nfinished += 1

    def _find_cycle(self) -> list[Any] | None:
        # CPython's walk, which keeps the nodes it has seen in a set, their places in the stack in a dict, and an iterator
        # of each one's successors: here a node's own record has all three.
        stack: list[_NodeInfo] = []   # the records of the nodes it is at, and the nodes as they were reached
        reached: list[Any] = []

        info: _NodeInfo
        first: _NodeInfo
        for info in self._infos:
            info.place = _UNSEEN
        for first in self._infos:
            if first.place != _UNSEEN:
                continue

            info = first
            node = first.node
            while True:
                if info.place == _UNSEEN:
                    info.place = len(stack)
                    info.taken = 0
                    stack.append(info)
                    reached.append(node)
                elif info.place != _LEFT:
                    # It is in the current stack: a cycle.
                    return reached[info.place :] + [node]

                # Backtrack to the topmost stack entry with
                # at least another successor.
                while stack:
                    info = stack[-1]
                    if info.taken < len(info.successors):
                        node = info.successors[info.taken]
                        info.taken += 1
                        info = info.infos[info.taken - 1]
                        break
                    info.place = _LEFT
                    stack.pop()
                    reached.pop()
                else:
                    break
        return None

    def static_order(self) -> Iterator[Any]:
        """Returns an iterable of nodes in a topological order.

        The particular order that is returned may depend on the specific
        order in which the items were inserted in the graph.

        Using this method does not require to call "prepare" or "done". If any
        cycle is detected, :exc:`CycleError` will be raised.
        """
        self.prepare()
        while self.is_active():
            node_group = self.get_ready()
            yield from node_group
            self.done(*node_group)
