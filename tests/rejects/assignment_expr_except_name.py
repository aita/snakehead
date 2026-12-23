# error: 7:12: Assignment to variable "e" outside except: block (the except clause deleted it at its end, as CPython does; use another name in the clause)
def main() -> None:
    try:
        print(1)
    except ValueError as e:
        print(e)
    print((e := 3))
