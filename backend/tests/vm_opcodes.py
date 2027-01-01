# SPDX-License-Identifier: MIT
"""The names in runtime/vm/opcodes.def, by number."""

from __future__ import annotations

import re
from pathlib import Path

DEF = Path(__file__).resolve().parent.parent.parent / "runtime" / "vm" / "opcodes.def"
NAMES = re.findall(r"\bOP\((\w+)\)", re.sub(r"/\*.*?\*/", "", DEF.read_text(), flags=re.S))
