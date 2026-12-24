# error: 2:29: from snakehead.types import i32 as j32 is not supported yet: import i32 by its own name
from snakehead.types import i32 as j32

x: j32 = j32(3)
print(x)
