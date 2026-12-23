from settings import Box, area, big, label


class Below(Box):
    def twice(self, k: int = 2) -> int:
        return self.n * k


print(area(2), area(2, 3), label(), label(1.5), Box().n, Below().twice(), big())
