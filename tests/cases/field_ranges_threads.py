# With threads another one sees a field between a store and the clamp after it, and stores into it there: what is brought
# back has no range of its own, and what is masked in one store has (Semantic.Field_ranges).
from threading import Lock, Thread


class Shared:
    def __init__(self) -> None:
        self.lock = Lock()
        self.clamped = 0
        self.masked = 1
        self.fixed = 2**62 - 1
        self.turns = 0

    def run(self, n: int) -> None:
        for _ in range(n):
            with self.lock:
                self.turns += 1
                self.clamped += 7
                if self.clamped > 100:
                    self.clamped = 0
                self.masked = (self.masked * 1309 + 13849) & 65535


s = Shared()
ts = [Thread(target=s.run, args=(200,)) for _ in range(3)]
for t in ts:
    t.start()
for t in ts:
    t.join()
print(s.clamped, s.masked, s.fixed, s.fixed + 1, s.turns)
