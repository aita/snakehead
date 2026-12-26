# snakehead: dynamic
# A field that dynamic code sets by its name takes any value (Semantic.Field_ranges); the others are proven as in typed code.
import copy


class Box:
    def __init__(self):
        self.plain = 1
        self.named = 1
        self.given = 1

    def turn(self):
        self.plain = (self.plain * 31 + 7) & 65535
        self.named = (self.named * 31 + 7) & 65535
        self.given = (self.given * 31 + 7) & 65535
        return self.plain + self.named + self.given


class Other:
    def __init__(self):
        self.given = "text"


def give(o, v):
    o.given = v


boxes = [Box(), Other(), Box()]
for o in boxes:
    give(o, 2**70)
setattr(boxes[0], "named", 2**80)
for o in boxes:
    if isinstance(o, Box):
        print(o.plain, o.named, o.given, getattr(o, "plain"), o.turn(), o.turn())
    else:
        print(o.given)
c = copy.copy(boxes[0])
c.plain = 12
print(c.plain, boxes[0].plain, copy.deepcopy(boxes[0]).plain, c.turn())
