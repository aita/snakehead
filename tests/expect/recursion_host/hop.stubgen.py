"""The recursion test's host API (hop.hpp) as the stub hop.pyi."""
from snakehead.stubs import function, stubgen

stubgen(
    header="hop.hpp",
    namespace="hop",
    output="hop.pyi",
    module="hop",
    functions={"hop::call": function(reenters=True)},
)
