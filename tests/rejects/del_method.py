# error: 6:5: __del__ is not supported
class Handle:
    def __init__(self) -> None:
        self.open = True

    def __del__(self) -> None:
        print("closed")
