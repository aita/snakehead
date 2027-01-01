# SPDX-License-Identifier: MIT
# snakehead: mode=python
# ascii(), and !a in f-strings and formats
print(f"{chr(233)!a:>10}", ascii("a\U0001f600"), ascii([1, chr(300)]), list(map(ascii, ["x", chr(233)])))
print("%a" % chr(233))
print("{!a}".format(chr(233)))
print("%a" % chr(233))
x = "{!a}"
print(x.format(chr(233)))
