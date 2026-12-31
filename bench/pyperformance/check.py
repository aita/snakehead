# SPDX-License-Identifier: MIT
"""What the programs that print no result compute: measure.py runs this under every engine, untimed, and compares."""
import random
import sys

import chaos
import nbody
import nqueens


def main():
    print(list(nqueens.n_queens(8)))
    nbody.bench_nbody(1, "sun", 2000)
    print(nbody.SYSTEM)
    lines = [[chaos.GVector(1.6, 3.3, 0.0), chaos.GVector(1.6, 3.3, 0.0), chaos.GVector(2.8, 1.8, 0.0), chaos.GVector(2.1, 4.9, 0.0)],
             [chaos.GVector(0.4, 1.8, 0.0), chaos.GVector(1.0, 2.7, 0.0), chaos.GVector(3.3, 2.6, 0.0), chaos.GVector(2.8, 0.7, 0.0)]]
    game = chaos.Chaosgame([chaos.Spline(line, 3, [0, 0, 0, 1, 1, 1]) for line in lines], 0.25)
    game.create_image_chaos(64, 64, 2000, sys.argv[1], 1234)
    print(random.random())


main()
