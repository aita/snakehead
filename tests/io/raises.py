# SPDX-License-Identifier: MIT
"""An uncaught exception, whose report tests/io_test.py sends to a full disk."""

print("before")
raise ValueError("lost")
