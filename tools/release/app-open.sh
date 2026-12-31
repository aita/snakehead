#!/bin/sh
# SPDX-License-Identifier: MIT
# Snakehead.app, opened: a Terminal with snakehead on the PATH (Contents/MacOS/Snakehead)
contents=$(cd "$(dirname "$0")/.." && pwd)
exec /usr/bin/open -a Terminal "$contents/Resources/Snakehead.command"
