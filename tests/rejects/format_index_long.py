# error: 3:7: Too many decimal digits in format string
# (an index past any int of the compiler)
print("{99999999999999999999}".format(1))
