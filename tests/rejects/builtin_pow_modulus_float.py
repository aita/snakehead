# error: 3:15: pow() with a modulus takes ints (CPython: TypeError), not a float
def main() -> None:
    print(pow(2.0, 3, 5))
