# error: 12:5: __exit__ returning a Answer is not supported yet: write -> bool
class Answer:
    def __bool__(self) -> bool:
        print("asked")
        return True


class Asks:
    def __enter__(self) -> None:
        pass

    def __exit__(self, t: object, v: object, tb: object) -> Answer:
        return Answer()


with Asks():
    raise ValueError("x")
