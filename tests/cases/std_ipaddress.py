# ipaddress: the addresses, against CPython (the networks are not there yet).
import ipaddress
from ipaddress import IPv4Address, IPv6Address, ip_address

FOURS = ["127.0.0.1", "10.1.2.3", "8.8.8.8", "192.0.0.9", "169.254.1.1", "224.0.0.5", "0.0.0.0", "100.64.0.1",
         "240.1.2.3", "255.255.255.255"]
SIXES = ["::", "::1", "fe80::1%eth0", "2001:db8::8:800:200c:417a", "::ffff:192.168.1.1", "ff02::2", "fc00::5",
         "2002:c000:204::", "2001:0:4136:e378:8000:63bf:3fff:fdd2", "1:0:0:2:0:0:0:3", "1:2:3:4:5:6:7:8", "fec0::"]


def flags(a: IPv4Address | IPv6Address) -> None:
    print(a.is_private, a.is_global, a.is_multicast, a.is_reserved, a.is_loopback, a.is_link_local, a.is_unspecified)


for text in FOURS:
    four = IPv4Address(text)
    print(four, repr(four), four.version, four.max_prefixlen, four.packed, four.reverse_pointer, four.ipv6_mapped)
    flags(four)
    print(four == IPv4Address(four.packed), four < IPv4Address("128.0.0.0"), four >= IPv4Address("8.8.8.8"))
for text in SIXES:
    six = IPv6Address(text)
    print(six, repr(six), six.version, six.packed, six.compressed, six.scope_id)
    flags(six)
    print(six.ipv4_mapped, six.sixtofour, six.teredo, six.is_site_local)
    if six.scope_id is None:
        print(six.exploded, six.reverse_pointer)
print(IPv4Address(1), IPv4Address("10.0.0.255") + 1, IPv4Address("10.0.0.0") - 1, IPv6Address(2**127), IPv6Address("::") + 5)
seen = {IPv4Address("1.2.3.4"), IPv4Address("1.2.3.4"), IPv4Address("4.3.2.1")}
print(len(seen), IPv4Address("1.2.3.4") in seen, {IPv6Address("::1"): "a"}[IPv6Address("::1")])
bad: list[str] = ["", "1.2.3", "1.2.3.256", "01.2.3.4", "a.b.c.d", "1.2.3.4/8", ":::", "1::2::3", "12345::", "1:2", "g::",
                  "::1%", "1.2.3.4 "]
for text in bad:
    for which in [4, 6]:
        try:
            print(str(IPv4Address(text)) if which == 4 else str(IPv6Address(text)))
        except ipaddress.AddressValueError as e:
            print(e)
    try:
        print(ip_address(text))
    except ValueError as e:
        print(e)
for n in [-1, 2**32, 2**128]:
    try:
        print(IPv4Address(n))
    except ipaddress.AddressValueError as e:
        print(e)
