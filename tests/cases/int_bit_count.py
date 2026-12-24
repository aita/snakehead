"""int.bit_count() of small and big ints and of a bool."""
def main() -> None:
    n: int = -255
    print(n.bit_count(), (0).bit_count(), True.bit_count(), (2**100 - 1).bit_count(), (-(2**200) - 5).bit_count())
    print((-(2**63)).bit_count(), (2**63).bit_count(), (2**63 - 1).bit_count(), (2**62).bit_count())
    for i in range(-3, 4):
        print((i * 12345678901234567890123).bit_count(), end=" ")
    print()
main()
