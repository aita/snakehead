# error: 5:11: m may be used before it is assigned
def main(c: bool) -> None:
    if c and (m := 3) > 2:
        print(m)
    print(m)
