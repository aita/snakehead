# error: 11:20: InterpreterPoolExecutor.map() is not supported yet: submit each call and take the results in order
from concurrent.futures import InterpreterPoolExecutor


def double(n: int) -> int:
    return n * 2


def main() -> None:
    with InterpreterPoolExecutor() as ex:
        print(list(ex.map(double, [1, 2, 3])))
