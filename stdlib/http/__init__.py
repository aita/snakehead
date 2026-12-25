# SPDX-License-Identifier: MIT AND PSF-2.0
"""http: the status codes and the methods of HTTP.

CPython 3.14's HTTPStatus and HTTPMethod, with their phrases and descriptions. Snakehead: the two
enums only (no http.client, http.server or http.cookies: a program has no network), and an enum
class is not a value (no `in`), but the iterable of a loop or a built-in (`for s in HTTPStatus`,
`list(HTTPStatus)`).

The members, their texts and the properties are CPython 3.14's Lib/http/__init__.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: plain enum classes, the phrases and descriptions in tables read by properties.
"""

from enum import IntEnum, StrEnum

__all__ = ["HTTPMethod", "HTTPStatus"]


_PHRASES: dict[int, str] = {
    100: "Continue",
    101: "Switching Protocols",
    102: "Processing",
    103: "Early Hints",
    200: "OK",
    201: "Created",
    202: "Accepted",
    203: "Non-Authoritative Information",
    204: "No Content",
    205: "Reset Content",
    206: "Partial Content",
    207: "Multi-Status",
    208: "Already Reported",
    226: "IM Used",
    300: "Multiple Choices",
    301: "Moved Permanently",
    302: "Found",
    303: "See Other",
    304: "Not Modified",
    305: "Use Proxy",
    307: "Temporary Redirect",
    308: "Permanent Redirect",
    400: "Bad Request",
    401: "Unauthorized",
    402: "Payment Required",
    403: "Forbidden",
    404: "Not Found",
    405: "Method Not Allowed",
    406: "Not Acceptable",
    407: "Proxy Authentication Required",
    408: "Request Timeout",
    409: "Conflict",
    410: "Gone",
    411: "Length Required",
    412: "Precondition Failed",
    413: "Content Too Large",
    414: "URI Too Long",
    415: "Unsupported Media Type",
    416: "Range Not Satisfiable",
    417: "Expectation Failed",
    418: "I'm a Teapot",
    421: "Misdirected Request",
    422: "Unprocessable Content",
    423: "Locked",
    424: "Failed Dependency",
    425: "Too Early",
    426: "Upgrade Required",
    428: "Precondition Required",
    429: "Too Many Requests",
    431: "Request Header Fields Too Large",
    451: "Unavailable For Legal Reasons",
    500: "Internal Server Error",
    501: "Not Implemented",
    502: "Bad Gateway",
    503: "Service Unavailable",
    504: "Gateway Timeout",
    505: "HTTP Version Not Supported",
    506: "Variant Also Negotiates",
    507: "Insufficient Storage",
    508: "Loop Detected",
    510: "Not Extended",
    511: "Network Authentication Required",
}

_DESCRIPTIONS: dict[int, str] = {
    100: "Request received, please continue",
    101: "Switching to new protocol; obey Upgrade header",
    102: "Server is processing the request",
    103: "Headers sent to prepare for the response",
    200: "Request fulfilled, document follows",
    201: "Document created, URL follows",
    202: "Request accepted, processing continues off-line",
    203: "Request fulfilled from cache",
    204: "Request fulfilled, nothing follows",
    205: "Clear input form for further input",
    206: "Partial content follows",
    207: "Response contains multiple statuses in the body",
    208: "Operation has already been reported",
    226: "Request completed using instance manipulations",
    300: "Object has several resources -- see URI list",
    301: "Object moved permanently -- see URI list",
    302: "Object moved temporarily -- see URI list",
    303: "Object moved -- see Method and URL list",
    304: "Document has not changed since given time",
    305: "You must use proxy specified in Location to access this resource",
    307: "Object moved temporarily -- see URI list",
    308: "Object moved permanently -- see URI list",
    400: "Bad request syntax or unsupported method",
    401: "No permission -- see authorization schemes",
    402: "No payment -- see charging schemes",
    403: "Request forbidden -- authorization will not help",
    404: "Nothing matches the given URI",
    405: "Specified method is invalid for this resource",
    406: "URI not available in preferred format",
    407: "You must authenticate with this proxy before proceeding",
    408: "Request timed out; try again later",
    409: "Request conflict",
    410: "URI no longer exists and has been permanently removed",
    411: "Client must specify Content-Length",
    412: "Precondition in headers is false",
    413: "Content is too large",
    414: "URI is too long",
    415: "Entity body in unsupported format",
    416: "Cannot satisfy request range",
    417: "Expect condition could not be satisfied",
    418: "Server refuses to brew coffee because it is a teapot",
    421: "Server is not able to produce a response",
    422: "Server is not able to process the contained instructions",
    423: "Resource of a method is locked",
    424: "Dependent action of the request failed",
    425: "Server refuses to process a request that might be replayed",
    426: "Server refuses to perform the request using the current protocol",
    428: "The origin server requires the request to be conditional",
    429: "The user has sent too many requests in a given amount of time (\"rate limiting\")",
    431: "The server is unwilling to process the request because its header fields are too large",
    451: "The server is denying access to the resource as a consequence of a legal demand",
    500: "Server got itself in trouble",
    501: "Server does not support this operation",
    502: "Invalid responses from another server/proxy",
    503: "The server cannot process the request due to a high load",
    504: "The gateway server did not receive a timely response",
    505: "Cannot fulfill request",
    506: "Server has an internal configuration error",
    507: "Server is not able to store the representation",
    508: "Server encountered an infinite loop while processing a request",
    510: "Request does not meet the resource access policy",
    511: "The client needs to authenticate to gain network access",
}

_METHODS: dict[str, str] = {
    "CONNECT": "Establish a connection to the server.",
    "DELETE": "Remove the target.",
    "GET": "Retrieve the target.",
    "HEAD": "Same as GET, but only retrieve the status line and header section.",
    "OPTIONS": "Describe the communication options for the target.",
    "PATCH": "Apply partial modifications to a target.",
    "POST": "Perform target-specific processing with the request payload.",
    "PUT": "Replace the target with the request payload.",
    "TRACE": "Perform a message loop-back test along the path to the target.",
}


class HTTPStatus(IntEnum):
    """HTTP status codes and reason phrases"""

    CONTINUE = 100
    SWITCHING_PROTOCOLS = 101
    PROCESSING = 102
    EARLY_HINTS = 103
    OK = 200
    CREATED = 201
    ACCEPTED = 202
    NON_AUTHORITATIVE_INFORMATION = 203
    NO_CONTENT = 204
    RESET_CONTENT = 205
    PARTIAL_CONTENT = 206
    MULTI_STATUS = 207
    ALREADY_REPORTED = 208
    IM_USED = 226
    MULTIPLE_CHOICES = 300
    MOVED_PERMANENTLY = 301
    FOUND = 302
    SEE_OTHER = 303
    NOT_MODIFIED = 304
    USE_PROXY = 305
    TEMPORARY_REDIRECT = 307
    PERMANENT_REDIRECT = 308
    BAD_REQUEST = 400
    UNAUTHORIZED = 401
    PAYMENT_REQUIRED = 402
    FORBIDDEN = 403
    NOT_FOUND = 404
    METHOD_NOT_ALLOWED = 405
    NOT_ACCEPTABLE = 406
    PROXY_AUTHENTICATION_REQUIRED = 407
    REQUEST_TIMEOUT = 408
    CONFLICT = 409
    GONE = 410
    LENGTH_REQUIRED = 411
    PRECONDITION_FAILED = 412
    CONTENT_TOO_LARGE = 413
    URI_TOO_LONG = 414
    UNSUPPORTED_MEDIA_TYPE = 415
    RANGE_NOT_SATISFIABLE = 416
    EXPECTATION_FAILED = 417
    IM_A_TEAPOT = 418
    MISDIRECTED_REQUEST = 421
    UNPROCESSABLE_CONTENT = 422
    LOCKED = 423
    FAILED_DEPENDENCY = 424
    TOO_EARLY = 425
    UPGRADE_REQUIRED = 426
    PRECONDITION_REQUIRED = 428
    TOO_MANY_REQUESTS = 429
    REQUEST_HEADER_FIELDS_TOO_LARGE = 431
    UNAVAILABLE_FOR_LEGAL_REASONS = 451
    INTERNAL_SERVER_ERROR = 500
    NOT_IMPLEMENTED = 501
    BAD_GATEWAY = 502
    SERVICE_UNAVAILABLE = 503
    GATEWAY_TIMEOUT = 504
    HTTP_VERSION_NOT_SUPPORTED = 505
    VARIANT_ALSO_NEGOTIATES = 506
    INSUFFICIENT_STORAGE = 507
    LOOP_DETECTED = 508
    NOT_EXTENDED = 510
    NETWORK_AUTHENTICATION_REQUIRED = 511
    REQUEST_ENTITY_TOO_LARGE = 413
    REQUEST_URI_TOO_LONG = 414
    REQUESTED_RANGE_NOT_SATISFIABLE = 416
    UNPROCESSABLE_ENTITY = 422

    @property
    def phrase(self) -> str:
        return _PHRASES[self.value]

    @property
    def description(self) -> str:
        return _DESCRIPTIONS[self.value]

    @property
    def is_informational(self) -> bool:
        return 100 <= self.value <= 199

    @property
    def is_success(self) -> bool:
        return 200 <= self.value <= 299

    @property
    def is_redirection(self) -> bool:
        return 300 <= self.value <= 399

    @property
    def is_client_error(self) -> bool:
        return 400 <= self.value <= 499

    @property
    def is_server_error(self) -> bool:
        return 500 <= self.value <= 599


class HTTPMethod(StrEnum):
    """HTTP methods and descriptions"""

    CONNECT = "CONNECT"
    DELETE = "DELETE"
    GET = "GET"
    HEAD = "HEAD"
    OPTIONS = "OPTIONS"
    PATCH = "PATCH"
    POST = "POST"
    PUT = "PUT"
    TRACE = "TRACE"

    def __repr__(self) -> str:
        return "<HTTPMethod." + self.name + ">"

    @property
    def description(self) -> str:
        return _METHODS[self.value]
