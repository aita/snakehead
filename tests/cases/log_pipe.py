# SPDX-License-Identifier: MIT
"""snakehead.log.pipe(): functions a record goes through, and that a secret stays one."""
from snakehead import log


class Out:
    def write(self, s: str, /) -> int:
        print(s, end="")
        return len(s)


def unchanged(r: log.Record) -> log.Record | None:
    print("seen", r.msg, sorted(r.values))
    return r


def no_heartbeat(r: log.Record) -> log.Record | None:
    return None if r.msg == "heartbeat" else r


def adds(r: log.Record) -> log.Record | None:
    return r.with_values(password="added", host="h1", items=[1, (2, 3)], a=0)


def no_peer(r: log.Record) -> log.Record | None:
    return r.with_values(peer="-") if "peer" in r.values else r


def breaks(r: log.Record) -> log.Record | None:
    if "card" in r.values:
        raise ValueError("cannot mask it")
    return r


def number(r: log.Record, key: str) -> int:
    v = r.values[key]
    return v if isinstance(v, int) else -1


def main() -> None:
    out = log.Text(Out(), time=False)
    log.configure(sink=log.pipe(out, unchanged, no_heartbeat, adds, unchanged))
    log.info("first", a=1, secret="s")
    log.info("heartbeat")
    log.debug("not wanted")
    log.configure(sink=log.pipe(out, no_peer, breaks))
    log.info("masked", peer="10.0.0.7", b=2)
    log.info("never written unmasked", card="1234")
    log.info("nor this", card="5678")
    log.info("the next one is", b=3)
    log.configure(sink=log.pipe(out), redact=["B", "stra\u00dfe"])
    log.info("another list", b=1, password="p", d={"STRA\u1e9eE": 1, "B": [2]})
    log.configure(redact=[])
    log.info("none", b=1, password="p")
    with log.capture() as cap:
        log.info("kept", a=1, b=2)
    r = cap.records[0].with_values(b=3, c=4)
    print(sorted(r.values), number(r, "a"), number(r, "b"), number(cap.records[0], "b"), r.msg == "kept", r.line == cap.records[0].line)


if __name__ == "__main__":
    main()
