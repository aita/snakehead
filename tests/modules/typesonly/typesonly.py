# SPDX-License-Identifier: MIT
# snakehead: mode=python
import moves
import ships


class Local:
    def __init__(self):
        self.x = 9
        self.parts = [moves.Part()]


s = ships.new(3)
print(moves.move(s, 4), moves.heaviest(s).w, moves.both([s, s]))
print(moves.turn(s, 2).x, moves.move(Local(), 1))
print(moves.name(ships.side(1), 2), moves.name(ships.side(0), 2))
