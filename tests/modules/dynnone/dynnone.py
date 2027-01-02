"""Methods of another module that give None alone, overridden with ones that give values: what calls them
takes the object's, for its value, in a test, passed on, two modules away."""

# snakehead: mode=python
from middle import Again, Middle
from plain import Rule, Shape
from special import Base, Node, Task


class One(Shape):
    def make(self):
        return "x"


class Two(Middle):
    def make(self):
        return 2.5

    def of(self, x, scale=1):
        return x * scale

    @property
    def label(self):
        return "two"

    @staticmethod
    def unit():
        return 1

    @classmethod
    def build(cls, n):
        return cls.__name__ * n


class Three(Again):
    def given(self):
        return [3]

    def make(self):
        if self.count:
            return True


class Four(Two):
    def make(self):
        pass


class Way(Rule):
    def __init__(self):
        self.out = []

    def choose(self, mark):
        self.out = [mark * 2]

    def output(self):
        return self.out

    def name(self):
        return "way"

    def title(self):
        return self.name().title()


class A(Base):
    def __enter__(self):
        return self.name()

    def name(self):
        return "A"

    def __exit__(self, *a):
        return True

    def __getitem__(self, k):
        return k + 1

    def __call__(self, x):
        return [x]

    def __add__(self, o):
        return o * 2


class Leaf(Node):
    def __init__(self, v):
        super().__init__()
        self.v = v

    def walk(self, f):
        f(self.v)
        return self.v

    def step(self):
        x = super().step()
        return (x, self.v)


class Deep(Leaf):
    def step(self):
        return super().step()

    def walk(self, f):
        super().walk(f)


class Items(Task):
    def items(self):
        yield 1
        yield "two"


class U(Task):
    def items(self):
        return (n * n for n in range(3))


class V(Items):
    def items(self):
        yield 0
        yield from super().items()


class W(Task):
    def items(self):
        return {"a": 1}


for s in [Shape(), One(), Middle(), Two(), Again(), Three(), Four()]:
    print(type(s).__name__, s.loop(), s.test(), s.passed(), s.facts())
print(One().loop(), Shape().loop(), Way().run(4), Way().names())

Base().use()
A().use()
tree = Node([Leaf(1), Deep("d"), Node([Leaf(None)])])
print(tree.total(), tree.steps(), Leaf(4).total(), Deep(5).total(), Leaf(6).steps())

for t in (Items(), U(), V(), W(), Task()):
    print(t.all(), t.fallback(), t.fallback(1))
    t.each()
