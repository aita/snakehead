"""A class whose __init__ imports a's x, made while a is still initialising."""
import a


class K:
    def __init__(self) -> None:
        from a import x
        self.n = x
