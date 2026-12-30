# SPDX-License-Identifier: MIT
"""The signatures of the VM's natives: `natives.sig` beside this file, read."""

from __future__ import annotations

from dataclasses import dataclass


@dataclass
class Signature:
    params: str  # a letter for each, as in natives.sig
    result: str
    effects: list[str] | None  # `reads(items)`, `raises`...; none: `pure`; None: anything


def passed(params: str, i: int) -> str:
    """The letter of argument i."""
    if params == "..":
        return "."
    out = params.replace("?", "")
    if out.endswith("*") and i >= len(out) - 2:
        return out[-2]
    return out[i] if i < len(out) else "."


def read_signatures(text: str) -> dict[str, Signature]:
    out: dict[str, Signature] = {}
    for line in text.splitlines():
        words = line.split()
        if not words or words[0].startswith("#"):
            continue
        params, arrow, result = words[1].partition(">")
        if not arrow or len(result) != 1 or words[0] in out:
            raise ValueError(f"natives.sig: {line}")
        effects: list[str] | None = None
        if len(words) > 2:
            effects = [w for w in words[2:] if w != "pure"]
        out[words[0]] = Signature(params, result, effects)
    return out
