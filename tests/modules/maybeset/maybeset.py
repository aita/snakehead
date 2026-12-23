"""Module variables the top may leave unassigned, read by a function of the module (NameError) and by
another module (AttributeError), until something assigns them."""
import lib
from lib import bump, get

try:
    print(get())
except NameError as e:
    print("NameError", e)
try:
    print(lib.late)
except AttributeError as e:
    print("AttributeError", e)
bump()
print(get(), lib.late)
try:
    print(lib.word + "x")
except AttributeError as e:
    print("AttributeError", e)
