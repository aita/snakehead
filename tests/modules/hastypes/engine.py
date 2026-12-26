# SPDX-License-Identifier: MIT
import host


class Engine:
    def go(self) -> int:
        # (Engine is a name of host's annotations only)
        print(hasattr(host, "ticks"), hasattr(host, "keys"), hasattr(host, "sqrt"), hasattr(host, "Engine"))
        return host.ticks() if hasattr(host, "ticks") else 0
