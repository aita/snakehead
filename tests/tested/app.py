# SPDX-License-Identifier: MIT
import sys

import inv
import shop


def main(argv):
    b = inv.Box(3).grow()
    print(b.n, inv.total([1, 2]), inv.boom(1), len(argv), b.grow(2).n)
    inv.set_limit(4)
    print(shop.Slot(2).at, shop.first([1]))


if __name__ == "__main__":
    print("starting")
    main(sys.argv)
