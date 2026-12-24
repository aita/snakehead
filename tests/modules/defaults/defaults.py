# SPDX-License-Identifier: MIT
"""Another module's calls share its functions' defaults (settings.py)."""

import settings
from settings import K, early, f, late


def main() -> None:
    print(f(), settings.f(3), K.size)
    K().xs.append(2)
    print(K().xs, K([1]).xs)
    print(early(), early(), late())


if __name__ == "__main__":
    main()
