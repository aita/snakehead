#!/usr/bin/env python3
#comment without a space
# a leading comment of the import
import os  # trailing comment of the import
#: a special comment
x = 1 # one space before
y = 2      # many spaces before



# a comment after blank lines
def f(a,  # the first parameter
      b,
      # before the third
      c):  # after the colon
    # first in the body
    return a  # trailing the return
    # trailing in the body


    # after blank lines in the body


# leading the class
class C:  # header comment
    x = 1
    # between members
    y = 2

    # before the method, after a blank line
    def m(self) -> None:
        pass
    # after the method, at the method's indentation
# at the module's indentation, right after the class
z = [
    1,  # one
    # before two
    2,
    3,
    # after the last item
]
call(a,  # after a
     b)
empty_list = [  # dangling
]
if x:  # if header
    pass
# before else
else:  # else header
    pass
try:
    pass
# before except
except ValueError:  # except header
    pass
finally:
    pass  # in finally
for i in range(3):
    pass
    # trailing in the for body
while False:
    pass
# trailing after the while

w = 3
# the last comment of the file
