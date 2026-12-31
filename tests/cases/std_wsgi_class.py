from collections.abc import Callable
from typing import Any
from wsgiref.simple_server import WSGIRequestHandler, make_server
from wsgiref.validate import validator
from http.client import HTTPConnection
import threading

class App:
    def __init__(self, name: str) -> None:
        self.name = name

    def __call__(self, environ: dict[str, Any], start_response: Callable[[str, list[tuple[str, str]]], Any]) -> list[bytes]:
        start_response("201 Created", [("Content-Type", "text/plain")])
        return [self.name.encode(), b"!"]

class Quiet(WSGIRequestHandler):
    def log_message(self, format: str, *args: Any) -> None:
        pass

def ask(port: int) -> None:
    c = HTTPConnection("127.0.0.1", port, timeout=10)
    c.request("GET", "/")
    r = c.getresponse()
    print(r.status, r.getheader("Content-Type"), r.getheader("Content-Length"), r.read())
    c.close()

def main() -> None:
    for i in range(2):
        a: Any = App("me") if i == 0 else validator(App("checked"))
        with make_server("127.0.0.1", 0, a, handler_class=Quiet) as s:
            t = threading.Thread(target=lambda: s.handle_request())
            t.start()
            ask(s.server_port)
            t.join()


main()
