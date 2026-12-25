"""Methods that give None by a hint, or that typed code calls, overridden with ones that give values."""

from family import A, B, Base, C
from look import look
from users import run

look(Base())
look(A())
look(B())
look(C())
run()
