# SPDX-License-Identifier: MIT
"""The first seed of a random test: `--seed N`, or `--seed nightly` for the CI: the date's on the
schedule (other programs each night), 1 on a push, whose result must not depend on the day."""
from __future__ import annotations

import datetime
import os


def first_seed(text: str) -> int:
    if text != "nightly":
        return int(text)
    if os.environ.get("GITHUB_EVENT_NAME") != "schedule":
        return 1
    return datetime.date.today().toordinal() * 10000
