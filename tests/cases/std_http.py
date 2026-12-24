# http: the status codes and methods, their phrases and descriptions.
import http
from http import HTTPMethod, HTTPStatus


def show() -> None:
    # by code: `for s in HTTPStatus` does not build in C++ yet (docs/stdlib.md, the compiler's gaps)
    for code in [100, 101, 102, 103, 200, 201, 202, 203, 204, 205, 206, 207, 208, 226, 300, 301, 302, 303, 304,
                 305, 307, 308, 400, 401, 402, 403, 404, 405, 406, 407, 408, 409, 410, 411, 412, 413, 414, 415,
                 416, 417, 418, 421, 422, 423, 424, 425, 426, 428, 429, 431, 451, 500, 501, 502, 503, 504, 505,
                 506, 507, 508, 510, 511]:
        s = HTTPStatus(code)
        print(int(s), s, s.name, s.phrase, s.description, repr(s))
        print(s.is_informational, s.is_success, s.is_redirection, s.is_client_error, s.is_server_error)
    for m in HTTPMethod:
        print(m, m.name, m.value, m.description, repr(m), f"{m}")
    ok = HTTPStatus(200)
    print(ok == 200, ok == HTTPStatus.OK, ok is HTTPStatus.OK, ok < 300, ok + 1, f"{ok}", f"{ok:5d}|")
    print(HTTPStatus["NOT_FOUND"].phrase, http.HTTPStatus.IM_A_TEAPOT.value)
    print(HTTPStatus.CONTENT_TOO_LARGE, HTTPStatus(422).name, HTTPStatus(416).name, HTTPStatus(413).name)
    print(HTTPMethod("GET") == "GET", HTTPMethod["POST"] is HTTPMethod.POST, HTTPMethod.PUT.lower())
    codes: dict[int, str] = {200: "fine"}
    print(codes.get(HTTPStatus.OK), codes.get(HTTPStatus.NOT_FOUND, "none"))
    for bad in [999, 0]:
        try:
            HTTPStatus(bad)
        except ValueError as e:
            print(e)
    try:
        HTTPMethod("get")
    except ValueError as e:
        print(e)


show()
