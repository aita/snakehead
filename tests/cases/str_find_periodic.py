# SPDX-License-Identifier: MIT
# find() and the rest in a text that nearly matches at every place, in linear time (the plain search
# takes the product of the lengths: minutes for these)
s = "abcab" * 200000 + "da"
n = "abcab" * 100000 + "da"
r = "ad" + "bacba" * 100000
print(s.find(n), s[:-1].find(n), s.rfind(n), s.count(n), n in s, n in s[:-1])
print(len(s.split(n)), len(s.replace(n, "x")), s.partition(n)[2], s.find(n, 10, 900000), s.rfind(n, 5))
print((r + "bacba" * 100000).rfind(r), s.rfind("b" + n), s.index(n), s.count("abcab" * 40), s.find("ab" * 40))
