# SPDX-License-Identifier: MIT
"""What decimal asks of a fractions.Fraction without loading fractions, as CPython's asks numbers.Rational."""

__all__ = ["Rational"]


class Rational:
    """A number that is a quotient of two ints."""

    def _snakehead_ratio(self) -> tuple[int, int]:
        """Its numerator and denominator"""
        raise NotImplementedError
