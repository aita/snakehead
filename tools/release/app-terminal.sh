#!/bin/sh
# SPDX-License-Identifier: MIT
# What Snakehead.app runs in the Terminal (Contents/Resources/Snakehead.command)
bin=$(cd "$(dirname "$0")/snakehead/bin" && pwd)
"$bin/snakehead" --version
case $bin in
    */AppTranslocation/*)   # (macOS runs what was just downloaded from a place that is gone afterwards)
        echo "Move Snakehead.app into Applications, and open it again: macOS runs it from a temporary place now." ;;
    *)
        echo "snakehead is on the PATH here. To have it in every Terminal, run this once:"
        echo "    echo 'export PATH=\"$bin:\$PATH\"' >> ~/.zprofile" ;;
esac
echo "A first program: snakehead repl"
cd "$HOME" || exit 1
export PATH="$bin:$PATH"
exec "${SHELL:-/bin/zsh}" -l
