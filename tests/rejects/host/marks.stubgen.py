"""The host of tests/expect/noraise_init, read from its own stub: a constructor claimed @noraise."""
from snakehead.stubs import stubgen

stubgen(
    header="../../expect/noraise_init/marks.hpp",
    namespace="marks",
    output="../../expect/noraise_init/marks.pyi",
    trace_output="../../expect/noraise_init/marks_trace.cpp",
    descriptors=True,
    attributes=True,
    module="marks",
)
