"""== of a Fraction and a Decimal, either way round."""
from decimal import Decimal
from fractions import Fraction

print(Fraction(1, 2) == Decimal("0.5"), Decimal("0.5") == Fraction(1, 2), Fraction(1, 2) != Decimal("0.5"), Decimal("0.5") != Fraction(1, 2))
print(Fraction(1, 3) == Decimal("0.3333"), Decimal("0.3333") == Fraction(1, 3), Decimal("NaN") == Fraction(1, 2), Decimal("Infinity") == Fraction(1, 2))
