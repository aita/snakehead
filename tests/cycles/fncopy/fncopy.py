"""`from m import x` inside a function copies the value (D6, decided for imports inside
functions too): fc_b's generator imports fc_a.x while fc_a is still initialising, and keeps
the value it had then after fc_a assigns x again."""
import fc_a


def main() -> None:
    print("main", fc_a.x)


if __name__ == "__main__":
    main()
