# snakehead: mode=python
# ssl over the loopback: contexts, the handshake, what is refused, ALPN, certificates asked of a client, files and sessions, against CPython. The
# certificates are the test's own (made for it with openssl, good for 100 years).
import os
import shutil
import socket
import ssl
import tempfile
import threading

CA = """-----BEGIN CERTIFICATE-----
MIIBpDCCAUugAwIBAgIBATAKBggqhkjOPQQDAjA5MQswCQYDVQQGEwJYWDEYMBYG
A1UECgwPU25ha2VoZWFkIHRlc3RzMRAwDgYDVQQDDAdUZXN0IENBMCAXDTI2MTIz
MTE2MDQzNloYDzIxMjYxMjA3MTYwNDM2WjA5MQswCQYDVQQGEwJYWDEYMBYGA1UE
CgwPU25ha2VoZWFkIHRlc3RzMRAwDgYDVQQDDAdUZXN0IENBMFkwEwYHKoZIzj0C
AQYIKoZIzj0DAQcDQgAEH6/vSp7qRQXi190gCmBP3UT5zvOfi3vCsUzNw4c4mc9l
WAppd1Pt5ri7i/Y95HUIJesrjgNL2LkEwDdVXCHmOKNCMEAwDwYDVR0TAQH/BAUw
AwEB/zAOBgNVHQ8BAf8EBAMCAQYwHQYDVR0OBBYEFL8YRy9jdCPthd3EPUcUo+rP
w2TYMAoGCCqGSM49BAMCA0cAMEQCIEdT5bx4m8wX9wcWMJC2V3Qyd6FME6vy/qYO
22+gyJCIAiBYXFOWkc0d2JR+Nm7B+3jlLhJQSW4nxvzhE7GGwDIqZg==
-----END CERTIFICATE-----
"""
SERVER = """-----BEGIN CERTIFICATE-----
MIIC2DCCAn2gAwIBAgICEJIwCgYIKoZIzj0EAwIwOTELMAkGA1UEBhMCWFgxGDAW
BgNVBAoMD1NuYWtlaGVhZCB0ZXN0czEQMA4GA1UEAwwHVGVzdCBDQTAgFw0yNjEy
MzExNjA0MzZaGA8yMTI2MTIwNzE2MDQzNlowOzELMAkGA1UEBhMCWFgxGDAWBgNV
BAoMD1NuYWtlaGVhZCB0ZXN0czESMBAGA1UEAwwJbG9jYWxob3N0MFkwEwYHKoZI
zj0CAQYIKoZIzj0DAQcDQgAEIcnguB8NWMpJyT7SpiQ/38fgOmvFwlNH5FBkwd29
L55G4sn0GpcRqvwSfylbVBCo428QRwfoj7ssrEe59WleGKOCAW8wggFrMAwGA1Ud
EwEB/wQCMAAwDgYDVR0PAQH/BAQDAgeAMBMGA1UdJQQMMAoGCCsGAQUFBwMBMB0G
A1UdDgQWBBSuWkfuxS+qhVTMoANleXh1oLE+PDAfBgNVHSMEGDAWgBS/GEcvY3Qj
7YXdxD1HFKPqz8Nk2DBkBgNVHREEXTBbgglsb2NhbGhvc3SCDiouZXhhbXBsZS50
ZXN0hwR/AAABhxAAAAAAAAAAAAAAAAAAAAABgQ5hQGV4YW1wbGUudGVzdIYWaHR0
cHM6Ly9leGFtcGxlLnRlc3QveDBgBggrBgEFBQcBAQRUMFIwJQYIKwYBBQUHMAGG
GWh0dHA6Ly9vY3NwLmV4YW1wbGUudGVzdC8wKQYIKwYBBQUHMAKGHWh0dHA6Ly9j
YS5leGFtcGxlLnRlc3QvY2EuY2VyMC4GA1UdHwQnMCUwI6AhoB+GHWh0dHA6Ly9j
YS5leGFtcGxlLnRlc3QvY2EuY3JsMAoGCCqGSM49BAMCA0kAMEYCIQDJa2qtUhhG
8NxUwybMgrVhz61ECuhin7+odprzM1EiEAIhAOgGiqNAX/iU5thca74bKxK800Zy
ysYF4gFZpZQ0Ciao
-----END CERTIFICATE-----
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgQB05gYBoTlp1ejm7
EjgENuK8z2BcBN2F7e/covjX8U6hRANCAAQhyeC4Hw1YyknJPtKmJD/fx+A6a8XC
U0fkUGTB3b0vnkbiyfQalxGq/BJ/KVtUEKjjbxBHB+iPuyysR7n1aV4Y
-----END PRIVATE KEY-----
"""
LOCKED = """-----BEGIN CERTIFICATE-----
MIIC2DCCAn2gAwIBAgICEJIwCgYIKoZIzj0EAwIwOTELMAkGA1UEBhMCWFgxGDAW
BgNVBAoMD1NuYWtlaGVhZCB0ZXN0czEQMA4GA1UEAwwHVGVzdCBDQTAgFw0yNjEy
MzExNjA0MzZaGA8yMTI2MTIwNzE2MDQzNlowOzELMAkGA1UEBhMCWFgxGDAWBgNV
BAoMD1NuYWtlaGVhZCB0ZXN0czESMBAGA1UEAwwJbG9jYWxob3N0MFkwEwYHKoZI
zj0CAQYIKoZIzj0DAQcDQgAEIcnguB8NWMpJyT7SpiQ/38fgOmvFwlNH5FBkwd29
L55G4sn0GpcRqvwSfylbVBCo428QRwfoj7ssrEe59WleGKOCAW8wggFrMAwGA1Ud
EwEB/wQCMAAwDgYDVR0PAQH/BAQDAgeAMBMGA1UdJQQMMAoGCCsGAQUFBwMBMB0G
A1UdDgQWBBSuWkfuxS+qhVTMoANleXh1oLE+PDAfBgNVHSMEGDAWgBS/GEcvY3Qj
7YXdxD1HFKPqz8Nk2DBkBgNVHREEXTBbgglsb2NhbGhvc3SCDiouZXhhbXBsZS50
ZXN0hwR/AAABhxAAAAAAAAAAAAAAAAAAAAABgQ5hQGV4YW1wbGUudGVzdIYWaHR0
cHM6Ly9leGFtcGxlLnRlc3QveDBgBggrBgEFBQcBAQRUMFIwJQYIKwYBBQUHMAGG
GWh0dHA6Ly9vY3NwLmV4YW1wbGUudGVzdC8wKQYIKwYBBQUHMAKGHWh0dHA6Ly9j
YS5leGFtcGxlLnRlc3QvY2EuY2VyMC4GA1UdHwQnMCUwI6AhoB+GHWh0dHA6Ly9j
YS5leGFtcGxlLnRlc3QvY2EuY3JsMAoGCCqGSM49BAMCA0kAMEYCIQDJa2qtUhhG
8NxUwybMgrVhz61ECuhin7+odprzM1EiEAIhAOgGiqNAX/iU5thca74bKxK800Zy
ysYF4gFZpZQ0Ciao
-----END CERTIFICATE-----
-----BEGIN ENCRYPTED PRIVATE KEY-----
MIHsMFcGCSqGSIb3DQEFDTBKMCkGCSqGSIb3DQEFDDAcBAhguxJ1xYfvfgICCAAw
DAYIKoZIhvcNAgkFADAdBglghkgBZQMEASoEEAtjfe9c+lkNz+4YFXXQC5EEgZBh
1Une7NjTEc7yt9buscny+sgBe+issgcrAbStfSmiQvZCNeoYYw3rVA4HWMSZaGlc
wPkaFHx66kDk0PsrJqCsxq4DIdfn2bRPlLorwSlm/0OlHb7+ktbV6bMG7/v0gY1J
hC0qbvwax/u4HNihEDQdvUo1wKO7Jcmqq9xN8YD9PYktkP+3NTKtdp5kWM9gTQg=
-----END ENCRYPTED PRIVATE KEY-----
"""
CLIENT = """-----BEGIN CERTIFICATE-----
MIIB2jCCAX+gAwIBAgIBTTAKBggqhkjOPQQDAjA5MQswCQYDVQQGEwJYWDEYMBYG
A1UECgwPU25ha2VoZWFkIHRlc3RzMRAwDgYDVQQDDAdUZXN0IENBMCAXDTI2MTIz
MTE2MDQzNloYDzIxMjYxMjA3MTYwNDM2WjA6MQswCQYDVQQGEwJYWDEYMBYGA1UE
CgwPU25ha2VoZWFkIHRlc3RzMREwDwYDVQQDDAhBIGNsaWVudDBZMBMGByqGSM49
AgEGCCqGSM49AwEHA0IABDA4CjGjbcn8bTGFfZDLghoZHam8+DDkbannqy9fOmr8
o6782CSFdw2kaNH4CCCb3EjUTvBkQHvQnyI6ILfFT7ujdTBzMAwGA1UdEwEB/wQC
MAAwDgYDVR0PAQH/BAQDAgeAMBMGA1UdJQQMMAoGCCsGAQUFBwMCMB0GA1UdDgQW
BBSBre8dgmAZYVvjzefBmhIJo46WDTAfBgNVHSMEGDAWgBS/GEcvY3Qj7YXdxD1H
FKPqz8Nk2DAKBggqhkjOPQQDAgNJADBGAiEA+JxvQRBSe3GqkGJDBoTdR02tSSW8
h9yZw5ElseR4cIsCIQD/el4NGQpkbyZ+x0nDPQxUgPz1PB6BsQdFArcJWLUaPg==
-----END CERTIFICATE-----
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgHn/p4DVdhR+97LDC
HOLW4wUsIZbGuaLhrzY/Mv9ZYcehRANCAAQwOAoxo23J/G0xhX2Qy4IaGR2pvPgw
5G2p56svXzpq/KOu/NgkhXcNpGjR+Aggm9xI1E7wZEB70J8iOiC3xU+7
-----END PRIVATE KEY-----
"""


folder = tempfile.mkdtemp()


def file(name, text):
    path = os.path.join(folder, name)
    with open(path, "w") as f:
        f.write(text)
    return path


ca, server, locked, client = file("ca.pem", CA), file("server.pem", SERVER), file("locked.pem", LOCKED), file("client.pem", CLIENT)


def text(e):
    """An error's text without the place in _ssl.c, which only CPython has."""
    s = str(e)
    s = s[: s.index(" (_ssl.c")] if " (_ssl.c" in s else s
    # (OpenSSL 3.2 changed the alerts' words, and 4 those and their names)
    return s.replace("] sslv3 alert", "] tls alert").replace("] ssl/tls alert", "] tls alert").replace(": SSLV3_ALERT", ": TLS_ALERT")


def show(f, *args, **kwargs):
    try:
        print("ok", f(*args, **kwargs))
    except ssl.SSLError as e:
        print(type(e).__name__, e.args[0], text(e), getattr(e, "library", None), getattr(e, "reason", None))
    except OSError as e:
        print(type(e).__name__, e.errno, e.strerror)
    except (TypeError, ValueError, NotImplementedError) as e:
        print(type(e).__name__, e)


def contexts():
    c = ssl.create_default_context()
    print(repr(c.verify_mode), c.check_hostname, repr(c.protocol), repr(c.minimum_version), repr(c.maximum_version))
    print(c.verify_flags == ssl.VERIFY_X509_STRICT | ssl.VERIFY_X509_PARTIAL_CHAIN | ssl.VERIFY_X509_TRUSTED_FIRST, c.options & ssl.OP_NO_SSLv3 != 0, hex(c.options & ~0x10))   # (0x10, a padding: of SSL_OP_ALL until OpenSSL 4.1)
    show(setattr, c, "verify_mode", ssl.CERT_NONE)
    c.check_hostname = False
    c.verify_mode = ssl.CERT_NONE
    print(repr(c.verify_mode))
    c.check_hostname = True
    print(repr(c.verify_mode), c.post_handshake_auth, c.num_tickets, c.security_level, c.hostname_checks_common_name)
    c.maximum_version = ssl.TLSVersion.TLSv1_2
    c.minimum_version = ssl.TLSVersion.TLSv1_2
    c.options |= ssl.OP_NO_TICKET
    print(c.maximum_version, c.options & ssl.OP_NO_TICKET == ssl.OP_NO_TICKET)
    s = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
    print(repr(s.verify_mode), s.check_hostname, s.protocol, s.cert_store_stats())
    s.load_verify_locations(ca)
    print(s.cert_store_stats(), s.get_ca_certs())
    s.load_verify_locations(cadata=CA)
    s.load_verify_locations(cadata=ssl.PEM_cert_to_DER_cert(CA))
    print(s.cert_store_stats(), s.get_ca_certs(True) == [ssl.PEM_cert_to_DER_cert(CA)], ssl.DER_cert_to_PEM_cert(ssl.PEM_cert_to_DER_cert(CA)) == CA)
    s.set_ciphers("ECDHE-ECDSA-AES128-GCM-SHA256")
    print([x["name"] for x in s.get_ciphers()][-1], s.get_ciphers()[-1])
    show(s.set_ciphers, "nonesuch")
    show(s.load_cert_chain, os.path.join(folder, "none"))
    show(s.load_cert_chain, ca)
    show(s.load_cert_chain, server, client)
    show(s.load_cert_chain, locked, password="wrong")
    show(s.load_cert_chain, locked, password="secret")
    show(s.load_cert_chain, locked, password=lambda: b"secret")
    show(s.load_cert_chain, server, password=5)
    show(s.load_verify_locations)
    show(s.load_verify_locations, cadata="not one")
    show(s.load_verify_locations, os.path.join(folder, "none"))
    show(s.set_alpn_protocols, ["x" * 300])
    show(s.set_ecdh_curve, "prime256v1")
    show(ssl.SSLContext, 99)
    print(ssl.cert_time_to_seconds("Jan  5 09:34:43 2018 GMT"), len(ssl.RAND_bytes(16)), ssl.RAND_status(), ssl.HAS_TLSv1_3, ssl.Purpose.SERVER_AUTH.oid)
    show(ssl.cert_time_to_seconds, "Jan 32 09:34:43 2018 GMT")


def contexts_of(**kw):
    s = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
    s.load_cert_chain(server)
    c = ssl.create_default_context(cafile=ca)
    return s, c


def talk(s, c, name="localhost", inside=None, outside=None):
    """One connection: what the server does with it, and what the client does."""
    out = []
    listener = socket.create_server(("127.0.0.1", 0))

    def serve():
        conn, _ = listener.accept()
        conn.settimeout(10)
        try:
            with s.wrap_socket(conn, server_side=True) as t:
                if inside is not None:
                    inside(t, out)
        except OSError as e:
            # (on Windows a client that refuses closes with what it has not read, and the reset may come before its alert is read: in CPython too)
            if os.name == "nt" and isinstance(e, (ssl.SSLError, ConnectionResetError, ConnectionAbortedError)):
                out.append("refused")
            else:
                out.append((type(e).__name__, text(e)) if isinstance(e, ssl.SSLError) else type(e).__name__)

    t = threading.Thread(target=serve)
    t.start()
    try:
        with socket.create_connection(listener.getsockname(), 10) as raw:
            with c.wrap_socket(raw, server_hostname=name) as tls:
                if outside is not None:
                    outside(tls)
    except ssl.SSLCertVerificationError as e:
        print("client:", type(e).__name__, text(e), e.verify_code, e.verify_message, e.reason)
    except (ssl.SSLError, ConnectionResetError, ConnectionAbortedError) as e:
        # (on Windows the same of a server that refuses)
        if os.name == "nt":
            print("client: refused")
        else:
            print("client:", type(e).__name__, text(e) if isinstance(e, ssl.SSLError) else "")
    t.join()
    listener.close()
    print("server:", out)


def echo(t, out):
    out.append((t.version(), t.selected_alpn_protocol(), t.getpeercert()))
    while True:
        data = t.recv(1000)
        if not data:
            break
        t.sendall(data.upper())


def speak(t):
    print(t.version(), t.cipher()[1:], t.selected_alpn_protocol(), t.session_reused, t.server_hostname, t.server_side)
    cert = t.getpeercert()
    for k in cert:
        if k not in ("notBefore", "notAfter"):
            print("  ", k, cert[k])
    print(t.getpeercert(True) == ssl.PEM_cert_to_DER_cert(SERVER[: SERVER.index("-----BEGIN PRIVATE")]), len(t.get_verified_chain()), len(t.get_unverified_chain()))
    t.sendall(b"hello")
    print(t.recv(5), t.pending(), t.gettimeout())
    f = t.makefile("rwb")
    f.write(b"line one\n" + b"x" * 100000 + b"\n")
    f.flush()
    print(f.readline(), len(f.readline()))
    f.close()
    buf = bytearray(8)
    t.send(b"into")
    print(t.recv_into(buf), bytes(buf))
    show(t.recv, 5, socket.MSG_PEEK)
    show(t.sendmsg, [b"x"])
    print(t.compression(), t.get_channel_binding() is not None)


def main():
    contexts()
    s, c = contexts_of()
    s.set_alpn_protocols(["h2", "http/1.1"])
    c.set_alpn_protocols(["http/1.1", "h2"])
    talk(s, c, inside=echo, outside=speak)
    c.maximum_version = ssl.TLSVersion.TLSv1_2
    talk(s, c, "a.example.test", echo, lambda t: print(t.version(), t.cipher()[1], len(t.get_channel_binding())))
    talk(s, c, "127.0.0.1", None, lambda t: print("by address", t.version()))

    # refused
    s, c = contexts_of()
    talk(s, c, "other.test")
    talk(s, c, "10.0.0.1")
    talk(s, ssl.create_default_context(cadata=CLIENT[: CLIENT.index("-----BEGIN PRIVATE")]))
    s.minimum_version = ssl.TLSVersion.TLSv1_3
    c.maximum_version = ssl.TLSVersion.TLSv1_2
    talk(s, c)
    show(c.wrap_socket, socket.socket())
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as d:
        show(c.wrap_socket, d, server_hostname="x")

    # unverified
    s, c = contexts_of()
    c = ssl._create_unverified_context()
    
    def unknown(t):
        t.sendall(b"x")
        print(t.recv(1), t.getpeercert(), len(t.getpeercert(True)) > 100)

    talk(s, c, None, echo, unknown)

    # a client's certificate
    s, c = contexts_of()
    s.verify_mode = ssl.CERT_REQUIRED
    s.load_verify_locations(ca)
    c.load_cert_chain(client)

    def who(t, out):
        out.append(t.getpeercert()["subject"][2][0][1])
        t.sendall(b"!")

    talk(s, c, inside=who, outside=lambda t: print(t.recv(1)))
    s, c = contexts_of()
    s.verify_mode = ssl.CERT_REQUIRED
    s.load_verify_locations(ca)
    c.maximum_version = ssl.TLSVersion.TLSv1_2
    talk(s, c)

    # an end of TLS, and plain bytes after it
    def plain(t, out):
        r = t.unwrap()
        out.append(r.recv(10))
        r.sendall(b"plain too")

    def ends(t):
        r = t.unwrap()
        r.sendall(b"plain")
        print(r.recv(20))

    s, c = contexts_of()
    talk(s, c, inside=plain, outside=ends)

    # one thread reads while another writes (and waits as long as it takes: of a socket with a timeout, CPython's reading thread now and then
    # takes the errno of the writing one for its own, a BlockingIOError)
    def both(t):
        t.settimeout(None)
        got = []

        def reads():
            n = 0
            while n < 400000:
                n += len(t.recv(65536))
            got.append(n)

        r = threading.Thread(target=reads)
        r.start()
        for _ in range(40):
            t.sendall(b"y" * 10000)
        r.join()
        print(got)

    talk(s, c, inside=echo, outside=both)

    # a timeout, and no wait at all
    gate = threading.Event()

    def waits(t, out):
        gate.wait()

    def late(t):
        t.settimeout(0.05)
        try:
            t.recv(1)
        except TimeoutError as e:
            print(type(e).__name__, e)
        t.setblocking(False)
        try:
            t.recv(1)
        except ssl.SSLWantReadError as e:
            print(type(e).__name__, e.errno, text(e))
        gate.set()

    talk(s, c, inside=waits, outside=late)

    # a session used again
    def once(t):
        t.recv(1)
        kept.append(t.session)

    kept = []
    s, c = contexts_of()
    talk(s, c, inside=lambda t, out: t.sendall(b"1"), outside=once)
    print(kept[0].has_ticket, len(kept[0].id), kept[0].timeout)

    # a server that speaks no TLS
    listener = socket.create_server(("127.0.0.1", 0))

    def rude():
        conn, _ = listener.accept()
        conn.recv(5)
        conn.sendall(b"HTTP/1.1 400 Bad Request\r\n\r\n")
        try:
            conn.shutdown(socket.SHUT_WR)
            while conn.recv(1000):
                pass
        except OSError:  # (the client may have gone before)
            pass
        conn.close()

    t = threading.Thread(target=rude)
    t.start()
    with socket.create_connection(listener.getsockname()) as raw:
        show(c.wrap_socket, raw, server_hostname="localhost")
    t.join()
    listener.close()


try:
    main()
finally:
    shutil.rmtree(folder)
