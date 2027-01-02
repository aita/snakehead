# snakehead: mode=python
class A:
    def run(self) -> str:
        return "A.run"


def other():
    return "other"


def patch(o, name):
    setattr(o, name + "n", other)
