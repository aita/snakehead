# error: 9:9: made is assigned on the class Counter elsewhere: giving an object one of its own too is not supported yet
"""An attribute set on objects and assigned on the class: the class's later value is not seen yet."""


class Counter:
    made = 0

    def start(self) -> None:
        self.made = 1


Counter.made = 5
print(Counter().made)
