"""Binds count, imports counter_b, then assigns count again."""
count: int = 0

import counter_b  # noqa: E402

count = 5
seen: int = counter_b.first
