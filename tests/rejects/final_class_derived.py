# error: 10:1: Cannot inherit from final class "Node"
from typing import final


@final
class Node:
    pass


class Leaf(Node):
    pass
