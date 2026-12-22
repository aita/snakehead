# SPDX-License-Identifier: MIT
"""Strings and dicts: make text, split it into words, count them, build a report."""
import sys
import time

SYLLABLES = ["ka", "to", "ri", "mu", "sen", "ho", "da", "ne", "yu", "po"]


def word(seed: int) -> str:
    parts: list[str] = []
    n = 1 + seed % 3
    for i in range(n):
        parts.append(SYLLABLES[(seed // (i + 1) + i * 7) % len(SYLLABLES)])
    return "".join(parts)


def make_text(lines: int, per_line: int) -> list[str]:
    out: list[str] = []
    seed = 12345
    for _ in range(lines):
        ws: list[str] = []
        for _ in range(per_line):
            seed = (seed * 1103515245 + 12345) % 2147483648
            ws.append(word(seed >> 8))
        out.append(" ".join(ws))
    return out


def count(text: list[str]) -> dict[str, int]:
    counts: dict[str, int] = {}
    for line in text:
        for w in line.split(" "):
            counts[w] = counts.get(w, 0) + 1
    return counts


def report(counts: dict[str, int]) -> str:
    items: list[tuple[int, str]] = []
    for w, c in counts.items():
        items.append((-c, w))
    items.sort()
    lines: list[str] = []
    for neg, w in items[:10]:
        lines.append(f"{w.upper():>8} {-neg}")
    return "\n".join(lines)


def main() -> None:
    rounds = int(sys.argv[1]) if len(sys.argv) > 1 else 3
    start = time.perf_counter()
    total = 0
    last = ""
    for r in range(rounds):
        text = make_text(2000, 20)
        counts = count(text)
        last = report(counts)
        total += len(counts)
    print(last)
    print(total)
    print(f"time: {time.perf_counter() - start:.4f} s", file=sys.stderr)


if __name__ == "__main__":
    main()
