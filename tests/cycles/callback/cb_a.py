"""Fires the hooks while cb_b is still initialising."""
import cb_b  # noqa: F401
import cb_c

cb_c.fire()
