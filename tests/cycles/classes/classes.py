"""Classes across an import cycle: crates' Crate derives from boxes' Box, whose fields
come from its __init__, and boxes makes a Crate; constants read across the cycle in the
modules' order of initialisation."""
import boxes


def main() -> None:
    print(boxes.LIMIT, boxes.make().size())


if __name__ == "__main__":
    main()
