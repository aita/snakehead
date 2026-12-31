"""A cycle that only the C++ has: a method without hints, copied for a class of a module that imports its own. The copy
makes an Any of the object, which was a bool where C++ had the class declared and not yet defined."""
import strengths  # noqa: F401

