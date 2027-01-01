"""Classes between the bases of plain.py and those of dynnone.py."""

# snakehead: mode=python
from plain import Shape


class Middle(Shape):
    def quiet(self):
        print("quiet")


class Again(Middle):
    def given(self):
        pass
