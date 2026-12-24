# error: 13:16: Strict.get overrides Base.get, which is claimed @noraise (line 6), but this may raise IndexError
from snakehead.pragma import noraise


class Base:
    @noraise
    def get(self, xs: list[int]) -> int:
        return 0


class Strict(Base):
    def get(self, xs: list[int]) -> int:
        return xs[0]
