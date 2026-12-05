"""Inference across an import cycle: the functions of ia and ib, which import each
other, have no hints; inference types them from the calls."""
import ia
import ib


def main() -> None:
    print(ia.double(2))
    print(ib.quad(3))


if __name__ == "__main__":
    main()
