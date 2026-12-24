# SPDX-License-Identifier: MIT
"""log.File from several threads: every line whole, none lost, while the file starts anew again and again."""
import os
import sys
import tempfile
import threading

from snakehead import log

THREADS = 4
EACH = 150


def work(k: int) -> None:
    for i in range(EACH):
        log.info("m", k=k, i=i, pad="x" * (i % 40))


def main() -> None:
    # (Windows removes and renames no open file, and a log's stay open: docs/design/log.md)
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=sys.platform == "win32") as d:
        path = os.path.join(d, "t.log")
        log.configure(sink=log.File(path, max_bytes=4000, keep=100))
        threads = [threading.Thread(target=work, args=(k,)) for k in range(THREADS)]
        for t in threads:
            t.start()
        for t in threads:
            t.join()
        log.configure(sink=log.stderr())
        seen: set[tuple[int, int]] = set()
        lines = 0
        large = 0
        for name in os.listdir(d):
            large += os.path.getsize(os.path.join(d, name)) > 4000
            with open(os.path.join(d, name), encoding="utf-8") as f:
                for line in f:
                    lines += 1
                    values = line[line.index('"k":') + 4:line.index(',"pad"')]
                    k, i = values.split(',"i":')
                    if line.startswith('{"time":') and line.endswith('"func":"work"}\n'):
                        seen.add((int(k), int(i)))
        print(lines, len(seen), large, len(os.listdir(d)) > 10)


if __name__ == "__main__":
    main()
