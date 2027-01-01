# snakehead: mode=python
# env: no_proxy=*
# urllib.request over the loopback: requests, redirects, errors, passwords, a proxy, data: and file: URLs, and https, against CPython.
import http.client
import http.server
import json
import os
import socketserver
import ssl
import tempfile
import threading
import urllib.error
import urllib.parse
import urllib.request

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


class Handler(http.server.BaseHTTPRequestHandler):
    def reply(self, code, body, **headers):
        self.send_response(code)
        for k, v in headers.items():
            self.send_header(k.replace("_", "-"), v)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def do_GET(self):
        if self.path == "/again":
            self.reply(302, b"", Location="/again")
        elif self.path == "/moved":
            self.reply(301, b"", Location="/end?q=%C3%A9 x")
        elif self.path == "/away":
            self.reply(302, b"", Location="gopher://x/")
        elif self.path == "/none":
            self.reply(404, b"not here")
        elif self.path == "/json":
            self.reply(200, b'{"a": [1, 2]}', Content_Type="application/json; charset=utf-8")
        elif self.path == "/secret":
            if self.headers["Authorization"] == "Basic bWU6cHc=":
                self.reply(200, b"let in")
            else:
                self.reply(401, b"who?", WWW_Authenticate='Basic realm="here"')
        else:
            shown = []
            for k in ("Host", "User-Agent", "Connection", "Accept-Encoding", "X-One", "Content-Type"):
                v = self.headers[k]
                shown.append((k, v if v is None or k != "Host" else v.split(":")[0]))
            self.reply(200, repr((self.command, self.path, shown)).encode())

    def do_HEAD(self):
        self.do_GET()

    def do_POST(self):
        n = int(self.headers["Content-Length"])
        data = self.rfile.read(n)
        if self.path == "/moved":
            self.reply(303, b"", Location="/after")
        else:
            self.reply(200, self.headers["Content-Type"].encode() + b" " + data)

    def do_PUT(self):
        self.do_POST()

    def log_message(self, format, *args):
        pass


class Threaded(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = False


def folder_text(text, folder):
    return text.replace(folder, "FOLDER").replace(urllib.request.pathname2url(folder), "FOLDER")   # (a URL has / on Windows too)


def show(url, data=None, **kwargs):
    try:
        with urllib.request.urlopen(url, data, 10, **kwargs) as r:
            print(r.status, r.reason if hasattr(r, "reason") else "", r.geturl().split("/", 3)[3:], r.headers.get_content_type(), r.read())
    except urllib.error.HTTPError as e:
        print("HTTPError", e, e.code, e.reason, e.headers["Content-Length"], e.read())
        e.close()
    except urllib.error.URLError as e:
        print("URLError", type(e.reason).__name__, e if isinstance(e.reason, str) else "")
    except ValueError as e:
        print("ValueError", e)


class Teapot(urllib.request.BaseHandler):
    def teapot_open(self, req):
        return "tea for " + req.host

    def http_error_404(self, req, fp, code, msg, hdrs):
        return fp


def plain(base):
    show(base + "/a?b=1#frag")
    show(urllib.request.Request(base + "/b", headers={"X-one": "1"}))
    show(urllib.request.Request(base + "/c", method="HEAD"))
    show(base + "/form", ("a=1&b=" + urllib.parse.quote_plus("x y")).encode())
    show(urllib.request.Request(base + "/put", b"data", {"Content-Type": "text/x"}, method="PUT"))
    show(base + "/moved")
    show(base + "/moved", b"x=1")
    show(base + "/away")
    show(base + "/none")
    try:
        urllib.request.urlopen(base + "/again")
    except urllib.error.HTTPError as e:
        print(e.code, str(e).splitlines())
        e.close()
    with urllib.request.urlopen(base + "/json") as r:
        print(json.loads(r.read().decode()), r.headers.get_content_charset())
    show("nonsense")
    show("foo://bar/")
    show("data:text/plain;charset=utf-8,a%20b")
    show("data:;base64,aGVsbG8=")
    opener = urllib.request.build_opener(Teapot)
    print(opener.open("teapot://pot/"), opener.open(base + "/none").read())
    m = urllib.request.HTTPPasswordMgrWithDefaultRealm()
    m.add_password(None, base, "me", "pw")
    opener = urllib.request.build_opener(urllib.request.HTTPBasicAuthHandler(m))
    opener.addheaders = [("User-agent", "mine")]
    print(opener.open(base + "/secret").read(), opener.open(base + "/x").read())
    show(base + "/secret")


def files(base):
    folder = tempfile.mkdtemp()
    path = os.path.join(folder, "a b.txt")
    with open(path, "w") as f:
        f.write("a file")
    url = urllib.request.pathname2url(path, add_scheme=True)
    print(folder_text(url, folder), folder_text(urllib.request.url2pathname(url, require_scheme=True), folder))
    with urllib.request.urlopen(url) as r:
        print(r.read(), r.headers["Content-Length"], r.headers["Content-Type"])
    show("file://" + folder + "/none")
    seen = []
    to = os.path.join(folder, "got")
    name, headers = urllib.request.urlretrieve(base + "/json", to, lambda n, size, total: seen.append((n, size, total)))
    print(name == to, headers["Content-Length"], seen)
    with open(to) as f:
        print(f.read())
    os.unlink(to)
    os.unlink(path)
    os.rmdir(folder)


def proxied(base):
    # (the server takes the whole URL as its path)
    handler = urllib.request.ProxyHandler({"http": base})
    saved = {name: os.environ.pop(name) for name in ("no_proxy", "NO_PROXY") if name in os.environ}
    opener = urllib.request.build_opener(handler)
    print(opener.open("http://elsewhere.test/page").read())
    for n, v in saved.items():
        os.environ[n] = v
    print(urllib.request.proxy_bypass_environment("a.test:80", {"no": "b.test, .test"}), urllib.request.proxy_bypass_environment("a.test", {"no": "b.test"}))


def secure():
    fd, server_file = tempfile.mkstemp()
    os.write(fd, SERVER.encode())
    os.close(fd)
    context = ssl.create_default_context(cadata=CA)
    with http.server.ThreadingHTTPSServer(("127.0.0.1", 0), Handler, certfile=server_file) as server:
        t = threading.Thread(target=server.serve_forever)
        t.start()
        port = server.server_address[1]
        show(f"https://localhost:{port}/tls", context=context)
        show(f"https://localhost:{port}/moved", context=context)
        show(f"https://localhost:{port}/tls")
        c = http.client.HTTPSConnection("localhost", port, context=context)
        c.request("GET", "/direct")
        r = c.getresponse()
        print(r.status, r.read())
        c.close()
        server.shutdown()
        t.join()
    os.unlink(server_file)


with Threaded(("127.0.0.1", 0), Handler) as server:
    t = threading.Thread(target=server.serve_forever)
    t.start()
    base = "http://127.0.0.1:%d" % server.server_address[1]
    plain(base)
    files(base)
    proxied(base)
    server.shutdown()
    t.join()
secure()
show(base + "/closed")
