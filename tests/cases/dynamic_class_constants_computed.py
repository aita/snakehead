# SPDX-License-Identifier: MIT
# snakehead: mode=python
# The same where a name made as the program runs, or an object's __dict__, gives the object a value of its own.


class Knobs(object):
    gain = 2

    def out(self, x):
        return x * self.gain


k = Knobs()
print(k.out(5))
for n, v in [("ga" + "in", 3), ("other", 4)]:
    setattr(k, n, v)
print(k.out(5), Knobs().out(5))


class Panel(object):
    depth = 8

    def out(self):
        return self.depth + 0.5


p = Panel()
p.__dict__["depth"] = 1
print(p.out(), Panel().out())
