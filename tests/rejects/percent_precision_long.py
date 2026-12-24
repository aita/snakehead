# error: 3:7: precision too big
# (a precision past 64 bits, where a * takes the width from the arguments)
print("%*.99999999999999999999f" % (3, 1.0))
