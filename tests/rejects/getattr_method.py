# error: 6:5: __getattr__ is not supported
class Handle:
    def __init__(self) -> None:
        self.open = True

    def __getattr__(self, name: str) -> int:
        return 5
