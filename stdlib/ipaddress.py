# SPDX-License-Identifier: MIT AND PSF-2.0
"""A fast, lightweight IPv4/IPv6 manipulation library in Python: the addresses.

Snakehead: IPv4Address, IPv6Address and ip_address(); the networks and interfaces are not there
yet. int() of an address is not taken (no way to its number but packed). No __format__.

Adapted from CPython 3.14's Lib/ipaddress.py.
Copyright 2007 Google Inc. Licensed to PSF under a Contributor Agreement.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; the constant networks written as numbers.
"""

# (_BaseAddress too: a program reads the members the addresses inherit from it)
__all__ = ["AddressValueError", "_BaseAddress", "IPv4Address", "IPv6Address", "NetmaskValueError", "ip_address"]


class AddressValueError(ValueError):
    """A Value Error related to the address."""


class NetmaskValueError(ValueError):
    """A Value Error related to the netmask."""


_V4_PRIVATE: list[tuple[int, int]] = [
    (0x0, 8),  # 0.0.0.0/8
    (0xa000000, 8),  # 10.0.0.0/8
    (0x7f000000, 8),  # 127.0.0.0/8
    (0xa9fe0000, 16),  # 169.254.0.0/16
    (0xac100000, 12),  # 172.16.0.0/12
    (0xc0000000, 24),  # 192.0.0.0/24
    (0xc00000aa, 31),  # 192.0.0.170/31
    (0xc0000200, 24),  # 192.0.2.0/24
    (0xc0a80000, 16),  # 192.168.0.0/16
    (0xc6120000, 15),  # 198.18.0.0/15
    (0xc6336400, 24),  # 198.51.100.0/24
    (0xcb007100, 24),  # 203.0.113.0/24
    (0xf0000000, 4),  # 240.0.0.0/4
    (0xffffffff, 32),  # 255.255.255.255/32
]
_V4_EXCEPTIONS: list[tuple[int, int]] = [
    (0xc0000009, 32),  # 192.0.0.9/32
    (0xc000000a, 32),  # 192.0.0.10/32
]
_V6_PRIVATE: list[tuple[int, int]] = [
    (0x1, 128),  # ::1/128
    (0x0, 128),  # ::/128
    (0xffff00000000, 96),  # ::ffff:0.0.0.0/96
    (0x64ff9b000100000000000000000000, 48),  # 64:ff9b:1::/48
    (0x1000000000000000000000000000000, 64),  # 100::/64
    (0x20010000000000000000000000000000, 23),  # 2001::/23
    (0x20010db8000000000000000000000000, 32),  # 2001:db8::/32
    (0x20020000000000000000000000000000, 16),  # 2002::/16
    (0x3fff0000000000000000000000000000, 20),  # 3fff::/20
    (0xfc000000000000000000000000000000, 7),  # fc00::/7
    (0xfe800000000000000000000000000000, 10),  # fe80::/10
]
_V6_EXCEPTIONS: list[tuple[int, int]] = [
    (0x20010001000000000000000000000001, 128),  # 2001:1::1/128
    (0x20010001000000000000000000000002, 128),  # 2001:1::2/128
    (0x20010003000000000000000000000000, 32),  # 2001:3::/32
    (0x20010004011200000000000000000000, 48),  # 2001:4:112::/48
    (0x20010020000000000000000000000000, 28),  # 2001:20::/28
    (0x20010030000000000000000000000000, 28),  # 2001:30::/28
]
_V6_RESERVED: list[tuple[int, int]] = [
    (0x0, 8),  # ::/8
    (0x1000000000000000000000000000000, 8),  # 100::/8
    (0x2000000000000000000000000000000, 7),  # 200::/7
    (0x4000000000000000000000000000000, 6),  # 400::/6
    (0x8000000000000000000000000000000, 5),  # 800::/5
    (0x10000000000000000000000000000000, 4),  # 1000::/4
    (0x40000000000000000000000000000000, 3),  # 4000::/3
    (0x60000000000000000000000000000000, 3),  # 6000::/3
    (0x80000000000000000000000000000000, 3),  # 8000::/3
    (0xa0000000000000000000000000000000, 3),  # a000::/3
    (0xc0000000000000000000000000000000, 3),  # c000::/3
    (0xe0000000000000000000000000000000, 4),  # e000::/4
    (0xf0000000000000000000000000000000, 5),  # f000::/5
    (0xf8000000000000000000000000000000, 6),  # f800::/6
    (0xfe000000000000000000000000000000, 9),  # fe00::/9
]


def _from_bytes(data: bytes) -> int:
    value = 0
    for b in data:
        value = value << 8 | b
    return value


def _inside(ip: int, networks: list[tuple[int, int]], bits: int) -> bool:
    for base, prefix in networks:
        if ip >> (bits - prefix) == base >> (bits - prefix):
            return True
    return False


class _BaseAddress:
    """An address: an int of max_prefixlen bits."""

    def __init__(self) -> None:
        self._ip = 0

    @property
    def version(self) -> int:
        raise NotImplementedError

    @property
    def max_prefixlen(self) -> int:
        raise NotImplementedError

    def _zone(self) -> str | None:
        return None

    def _make(self, n: int) -> "_BaseAddress":
        raise NotImplementedError

    def _check_int_address(self, address: int) -> None:
        if address < 0:
            raise AddressValueError(f"{address} (< 0) is not permitted as an IPv{self.version} address")
        if address >> self.max_prefixlen:
            raise AddressValueError(
                f"{address} (>= 2**{self.max_prefixlen}) is not permitted as an IPv{self.version} address")

    def _check_packed_address(self, address: bytes, expected_len: int) -> None:
        if len(address) != expected_len:
            raise AddressValueError(f"{address!r} (len {len(address)} != {expected_len}) is not permitted as an "
                                    f"IPv{self.version} address")

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, _BaseAddress):
            return NotImplemented
        return self._ip == other._ip and self.version == other.version and self._zone() == other._zone()

    def _order(self, other: "_BaseAddress") -> None:
        if self.version != other.version:
            raise TypeError(f"{self} and {other} are not of the same version")

    def __lt__(self, other: "_BaseAddress") -> bool:
        self._order(other)
        return self._ip < other._ip

    def __le__(self, other: "_BaseAddress") -> bool:
        self._order(other)
        return self._ip < other._ip or self == other

    def __gt__(self, other: "_BaseAddress") -> bool:
        self._order(other)
        return self._ip > other._ip

    def __ge__(self, other: "_BaseAddress") -> bool:
        self._order(other)
        return self._ip > other._ip or self == other

    def __add__(self, other: int) -> "_BaseAddress":
        return self._make(self._ip + other)

    def __sub__(self, other: int) -> "_BaseAddress":
        return self._make(self._ip - other)

    def __hash__(self) -> int:
        return hash(self._ip)

    def __str__(self) -> str:
        raise NotImplementedError

    @property
    def compressed(self) -> str:
        return str(self)

    @property
    def exploded(self) -> str:
        return str(self)

    @property
    def packed(self) -> bytes:
        return self._ip.to_bytes(self.max_prefixlen // 8, "big")


def _parse_octet(octet: str) -> int:
    if not octet:
        raise ValueError("Empty octet not permitted")
    if not (octet.isascii() and octet.isdigit()):
        raise ValueError(f"Only decimal digits permitted in {octet!r}")
    if len(octet) > 3:
        raise ValueError(f"At most 3 characters permitted in {octet!r}")
    if octet != "0" and octet[0] == "0":
        raise ValueError(f"Leading zeros are not permitted in {octet!r}")
    value = int(octet)
    if value > 255:
        raise ValueError(f"Octet {value} (> 255) not permitted")
    return value


def _v4_from_string(text: str) -> int:
    if not text:
        raise AddressValueError("Address cannot be empty")
    octets = text.split(".")
    if len(octets) != 4:
        raise AddressValueError(f"Expected 4 octets in {text!r}")
    value = 0
    for octet in octets:
        try:
            value = value << 8 | _parse_octet(octet)
        except ValueError as e:
            raise AddressValueError(f"{e} in {text!r}") from None
    return value


def _v4_to_string(ip: int) -> str:
    return f"{ip >> 24 & 255}.{ip >> 16 & 255}.{ip >> 8 & 255}.{ip & 255}"


class IPv4Address(_BaseAddress):
    """Represent and manipulate single IPv4 Addresses."""

    def __init__(self, address: str | int | bytes) -> None:
        super().__init__()
        if isinstance(address, int):
            self._check_int_address(address)
            self._ip = address
        elif isinstance(address, bytes):
            self._check_packed_address(address, 4)
            self._ip = _from_bytes(address)
        else:
            if "/" in address:
                raise AddressValueError(f"Unexpected '/' in {address!r}")
            self._ip = _v4_from_string(address)

    @property
    def version(self) -> int:
        return 4

    @property
    def max_prefixlen(self) -> int:
        return 32

    def _make(self, n: int) -> _BaseAddress:
        return IPv4Address(n)

    def __str__(self) -> str:
        return _v4_to_string(self._ip)

    def __repr__(self) -> str:
        return f"IPv4Address('{self}')"

    @property
    def reverse_pointer(self) -> str:
        return ".".join(str(self).split(".")[::-1]) + ".in-addr.arpa"

    @property
    def is_reserved(self) -> bool:
        """240.0.0.0/4"""
        return self._ip >> 28 == 15

    @property
    def is_private(self) -> bool:
        """Whether the address is defined as not globally reachable by
        iana-ipv4-special-registry."""
        return _inside(self._ip, _V4_PRIVATE, 32) and not _inside(self._ip, _V4_EXCEPTIONS, 32)

    @property
    def is_global(self) -> bool:
        """Whether the address is globally reachable (and not 100.64.0.0/10)."""
        return self._ip >> 22 != 0x64400000 >> 22 and not self.is_private

    @property
    def is_multicast(self) -> bool:
        return self._ip >> 28 == 14

    @property
    def is_unspecified(self) -> bool:
        return self._ip == 0

    @property
    def is_loopback(self) -> bool:
        return self._ip >> 24 == 127

    @property
    def is_link_local(self) -> bool:
        return self._ip >> 16 == 0xA9FE

    @property
    def ipv6_mapped(self) -> "IPv6Address":
        return IPv6Address(f"::ffff:{self}")


_HEX_DIGITS = "0123456789ABCDEFabcdef"


def _parse_hextet(hextet: str) -> int:
    for c in hextet:
        if c not in _HEX_DIGITS:
            raise ValueError(f"Only hex digits permitted in {hextet!r}")
    if len(hextet) > 4:
        raise ValueError(f"At most 4 characters permitted in {hextet!r}")
    return int(hextet, 16)


def _v6_from_string(text: str) -> int:
    if not text:
        raise AddressValueError("Address cannot be empty")
    if len(text) > 45:
        shorten = text
        if len(shorten) > 100:
            shorten = f"{text[:45]}({len(text) - 90} chars elided){text[-45:]}"
        raise AddressValueError(f"At most 45 characters expected in {shorten!r}")
    max_parts = 9
    parts = text.split(":", max_parts)
    if len(parts) < 3:
        raise AddressValueError(f"At least 3 parts expected in {text!r}")
    if "." in parts[-1]:
        try:
            v4 = IPv4Address(parts.pop())._ip
        except AddressValueError as e:
            raise AddressValueError(f"{e} in {text!r}") from None
        parts.append(f"{v4 >> 16 & 0xFFFF:x}")
        parts.append(f"{v4 & 0xFFFF:x}")
    if len(parts) > max_parts:
        raise AddressValueError(f"At most {max_parts - 1} colons permitted in {text!r}")
    skip = -1
    for i in range(1, len(parts) - 1):
        if not parts[i]:
            if skip >= 0:
                raise AddressValueError(f"At most one '::' permitted in {text!r}")
            skip = i
    hi = 0
    lo = 0
    skipped = 0
    if skip >= 0:
        hi = skip
        lo = len(parts) - skip - 1
        if not parts[0]:
            hi -= 1
            if hi:
                raise AddressValueError(f"Leading ':' only permitted as part of '::' in {text!r}")
        if not parts[-1]:
            lo -= 1
            if lo:
                raise AddressValueError(f"Trailing ':' only permitted as part of '::' in {text!r}")
        skipped = 8 - (hi + lo)
        if skipped < 1:
            raise AddressValueError(f"Expected at most 7 other parts with '::' in {text!r}")
    else:
        if len(parts) != 8:
            raise AddressValueError(f"Exactly 8 parts expected without '::' in {text!r}")
        if not parts[0]:
            raise AddressValueError(f"Leading ':' only permitted as part of '::' in {text!r}")
        if not parts[-1]:
            raise AddressValueError(f"Trailing ':' only permitted as part of '::' in {text!r}")
        hi = len(parts)
    try:
        value = 0
        for i in range(hi):
            value = value << 16 | _parse_hextet(parts[i])
        value <<= 16 * skipped
        for i in range(len(parts) - lo, len(parts)):
            value = value << 16 | _parse_hextet(parts[i])
        return value
    except ValueError as e:
        raise AddressValueError(f"{e} in {text!r}") from None


def _v6_to_string(ip: int, count: int = 8) -> str:
    hextets = [f"{ip >> (16 * (count - 1 - i)) & 0xFFFF:x}" for i in range(count)]
    best_start = -1
    best_len = 0
    start = -1
    length = 0
    for index in range(len(hextets)):
        if hextets[index] == "0":
            length += 1
            if start == -1:
                start = index
            if length > best_len:
                best_len = length
                best_start = start
        else:
            length = 0
            start = -1
    if best_len > 1:
        end = best_start + best_len
        head = hextets[:best_start]
        tail = hextets[end:]
        if not tail:
            tail = [""]
        if not head:
            head = [""]
        hextets = head + [""] + tail
    return ":".join(hextets)


class IPv6Address(_BaseAddress):
    """Represent and manipulate single IPv6 Addresses."""

    def __init__(self, address: str | int | bytes) -> None:
        super().__init__()
        self.scope_id: str | None = None
        if isinstance(address, int):
            self._check_int_address(address)
            self._ip = address
        elif isinstance(address, bytes):
            self._check_packed_address(address, 16)
            self._ip = _from_bytes(address)
        else:
            if "/" in address:
                raise AddressValueError(f"Unexpected '/' in {address!r}")
            text, percent, scope = address.partition("%")
            if percent:
                if not scope or "%" in scope:
                    raise AddressValueError(f'Invalid IPv6 address: "{address!r}"')
                self.scope_id = scope
            self._ip = _v6_from_string(text)

    @property
    def version(self) -> int:
        return 6

    @property
    def max_prefixlen(self) -> int:
        return 128

    def _zone(self) -> str | None:
        return self.scope_id

    def _make(self, n: int) -> _BaseAddress:
        return IPv6Address(n)

    def __str__(self) -> str:
        if self._ip >> 32 != 0xFFFF:
            text = _v6_to_string(self._ip)
        else:
            # (not through ipv4_mapped: printing a union takes a __str__ that raises nothing)
            text = f"{_v6_to_string(self._ip >> 32)}:{_v4_to_string(self._ip & 0xFFFFFFFF)}"
        zone = self.scope_id
        return text if zone is None else text + "%" + zone

    def __repr__(self) -> str:
        return f"IPv6Address('{self}')"

    def __hash__(self) -> int:
        return hash((self._ip, "" if self.scope_id is None else self.scope_id))

    def _full(self) -> str:
        if self.scope_id is not None:
            _v6_from_string(str(self))  # CPython reads str(self) again, where a zone is an error
        hex_str = f"{self._ip:032x}"
        return ":".join([hex_str[x * 4:x * 4 + 4] for x in range(8)])

    @property
    def exploded(self) -> str:
        mapped = self.ipv4_mapped
        if mapped is None:
            return self._full()
        return f"{self._full()[:30]}{mapped}"

    @property
    def reverse_pointer(self) -> str:
        mapped = self.ipv4_mapped
        if mapped is None:
            text = self.exploded
        else:
            text = f"{self._full()[:30]}{mapped._ip:008x}"
        return ".".join([c for c in text[::-1] if c != ":"]) + ".ip6.arpa"

    @property
    def is_multicast(self) -> bool:
        mapped = self.ipv4_mapped
        if mapped is not None:
            return mapped.is_multicast
        return self._ip >> 120 == 0xFF

    @property
    def is_reserved(self) -> bool:
        mapped = self.ipv4_mapped
        if mapped is not None:
            return mapped.is_reserved
        return _inside(self._ip, _V6_RESERVED, 128)

    @property
    def is_link_local(self) -> bool:
        mapped = self.ipv4_mapped
        if mapped is not None:
            return mapped.is_link_local
        return self._ip >> 118 == 0xFE80 >> 6

    @property
    def is_site_local(self) -> bool:
        return self._ip >> 118 == 0xFEC0 >> 6

    @property
    def is_private(self) -> bool:
        """Whether the address is defined as not globally reachable by
        iana-ipv6-special-registry."""
        mapped = self.ipv4_mapped
        if mapped is not None:
            return mapped.is_private
        return _inside(self._ip, _V6_PRIVATE, 128) and not _inside(self._ip, _V6_EXCEPTIONS, 128)

    @property
    def is_global(self) -> bool:
        mapped = self.ipv4_mapped
        if mapped is not None:
            return mapped.is_global
        return not self.is_private

    @property
    def is_unspecified(self) -> bool:
        mapped = self.ipv4_mapped
        if mapped is not None:
            return mapped.is_unspecified
        return self._ip == 0

    @property
    def is_loopback(self) -> bool:
        mapped = self.ipv4_mapped
        if mapped is not None:
            return mapped.is_loopback
        return self._ip == 1

    @property
    def ipv4_mapped(self) -> IPv4Address | None:
        if self._ip >> 32 != 0xFFFF:
            return None
        return IPv4Address(self._ip & 0xFFFFFFFF)

    @property
    def teredo(self) -> tuple[IPv4Address, IPv4Address] | None:
        if self._ip >> 96 != 0x20010000:
            return None
        return IPv4Address(self._ip >> 64 & 0xFFFFFFFF), IPv4Address(~self._ip & 0xFFFFFFFF)

    @property
    def sixtofour(self) -> IPv4Address | None:
        if self._ip >> 112 != 0x2002:
            return None
        return IPv4Address(self._ip >> 80 & 0xFFFFFFFF)


def ip_address(address: str | int | bytes) -> IPv4Address | IPv6Address:
    """Take an IP string/int and return an object of the correct type.

    Args:
        address: A string or integer, the IP address.  Either IPv4 or
          IPv6 addresses may be supplied; integers less than 2**32 will
          be considered to be IPv4 by default.

    Returns:
        An IPv4Address or IPv6Address object.

    Raises:
        ValueError: if the *address* passed isn't either a v4 or a v6
          address

    """
    try:
        return IPv4Address(address)
    except (AddressValueError, NetmaskValueError):
        pass
    try:
        return IPv6Address(address)
    except (AddressValueError, NetmaskValueError):
        pass
    if isinstance(address, str):
        raise ValueError(f"{address!r} does not appear to be an IPv4 or IPv6 address")
    if isinstance(address, int):
        raise ValueError(f"{address!r} does not appear to be an IPv4 or IPv6 address")
    raise ValueError(f"{address!r} does not appear to be an IPv4 or IPv6 address")
