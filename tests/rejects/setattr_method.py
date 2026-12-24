# error: 6:5: __setattr__ is not supported
class Handle:
    def __init__(self) -> None:
        self.open = True

    def __setattr__(self, name: str, value: object) -> None:
        print(name, value)
