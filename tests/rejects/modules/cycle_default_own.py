# error: 7:16: module variable y read where the def or class statement runs
import lib.df_a


def main() -> None:
    print(lib.df_a.f())
