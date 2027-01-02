# snakehead: mode=python
"""Names made when the program runs: every function may be reached by one, and what each stores counts."""


class Board:
    def __init__(self):
        self.cells = [1, 2]
        self.name = "board"

    def do_clear(self, arg):
        self.cells = arg

    def do_name(self, arg):
        self.name = arg
        return arg


def run(board, command, arg):
    f = getattr(board, "do_" + command, None)
    if f is None:
        return "no " + command
    return f(arg)


b = Board()
print(run(b, "clear", "none"), b.cells, run(b, "name", 5), b.name, run(b, "move", 1))
setattr(b, "na" + "me", None)
print(b.name)
