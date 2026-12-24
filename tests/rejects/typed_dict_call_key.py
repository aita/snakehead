# error: 4:21: a TypedDict's keys: 'content-type' is no name, which is not supported yet
from typing import TypedDict

D = TypedDict("D", {"content-type": str})
print(D)
