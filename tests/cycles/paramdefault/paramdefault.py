"""A parameter default reads another member's variable while that member is still initialising:
the default runs when pd_b's def statement runs, before pd_a binds x, so CPython raises
AttributeError there; compiled code checks the read where it runs."""
import pd_a  # noqa: F401
