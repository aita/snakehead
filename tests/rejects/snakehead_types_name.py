# error: 2:29: from snakehead.types import wrap_i32: the module has no wrap_i32 (it has the fixed-width types i8 ... u64, f32, f64, Ordered, Numeric, Closable, Seekable and narrow)
from snakehead.types import wrap_i32

print(wrap_i32(1))
