# SPDX-License-Identifier: MIT
# host.py imports engine.py for its types alone: no import cycle, and hasattr() of host is answered
# there when compiling.
import host
import engine

print(host.run(engine.Engine()))
