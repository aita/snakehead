# error: 5:14: array.array('u'), of Unicode characters, is not supported

from array import array

text = array("u", "abc")
print(text)
