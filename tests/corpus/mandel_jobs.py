"""A Mandelbrot set in ASCII, its rows computed by jobs (the engine's docs/design/jobs-0.2.md).

    python mandel_jobs.py [WIDTH HEIGHT BANDS]

The picture is cut into BANDS bands of rows; each band is a job (snakehead.jobs.submit), which
Snakehead runs on a thread and a heap of its own. A job takes sendable values (ints and floats
here), reaches nothing of the caller's, and gives back the rows it drew: result() hands them to
the main thread as they are, without a copy. Under CPython the jobs are threads.
"""
import sys
from typing import Final

from snakehead import jobs

# a constant: a job may read it (a module variable it may not)
CHARS: Final = " .:-=+*#%@"


def escape(cr: float, ci: float, limit: int) -> int:
    zr = 0.0
    zi = 0.0
    for i in range(limit):
        zr2 = zr * zr
        zi2 = zi * zi
        if zr2 + zi2 > 4.0:
            return i
        zi = 2.0 * zr * zi + ci
        zr = zr2 - zi2 + cr
    return limit


def band(first: int, last: int, width: int, height: int, limit: int) -> list[str]:
    rows: list[str] = []
    for y in range(first, last):
        ci = -1.2 + 2.4 * y / height
        row: list[str] = []
        for x in range(width):
            n = escape(-2.1 + 3.0 * x / width, ci, limit)
            row.append(CHARS[n * (len(CHARS) - 1) // limit])
        rows.append("".join(row))
    return rows


def main() -> None:
    width = int(sys.argv[1]) if len(sys.argv) > 1 else 72
    height = int(sys.argv[2]) if len(sys.argv) > 2 else 28
    bands = int(sys.argv[3]) if len(sys.argv) > 3 else 4
    step = (height + bands - 1) // bands
    started = [jobs.submit(band, b * step, min((b + 1) * step, height), width, height, 200)
               for b in range(bands) if b * step < height]
    total = 0
    for job in started:
        for row in job.result():
            print(row)
            total += sum(CHARS.index(c) for c in row)
    print("bands", len(started), "checksum", total)


if __name__ == "__main__":
    main()
