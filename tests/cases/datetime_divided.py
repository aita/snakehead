# timedelta / float, with an int of any size and of 64 bits.
from datetime import timedelta

for td in (timedelta(hours=1), timedelta(microseconds=7), timedelta(-3, 5, 9), timedelta(40000)):
    print([str(td / x) for x in (0.7, 0.5, 2.0, 1e-3, -3.25, 1e9, 1e25, 14.0, 0.1)])
