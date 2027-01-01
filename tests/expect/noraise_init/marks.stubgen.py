"""The host of noraise_init.py (marks.hpp), whose constructor the C++ claims @noraise."""
from snakehead.stubs import stubgen

stubgen(
    header="marks.hpp",
    namespace="marks",
    output="marks.pyi",
    trace_output="marks_trace.cpp",
    descriptors=True,
    attributes=True,
    module="marks",
)
