from dup2 import Fd


def show(fd: Fd) -> None:
    print("fd", fd.n)
