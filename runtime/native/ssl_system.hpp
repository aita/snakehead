// SPDX-License-Identifier: MIT
// What runtime/native/ssl.cpp includes of the system's, OpenSSL's and C++'s: the same in the header form and in a module's global fragment.
#pragma once

#include "socket_system.hpp"

#include <cstdio>
#include <utility>

#if defined(_WIN32)
#include <wincrypt.h>
#undef X509_NAME   // (OpenSSL has these as names of its own)
#undef X509_EXTENSIONS
#undef PKCS7_SIGNER_INFO
#undef OCSP_REQUEST
#undef OCSP_RESPONSE
#endif

// (what OpenSSL 3.4 to 4.1 have marked deprecated is the only name of it in 3.0, which is enough here)
#if !defined(OPENSSL_SUPPRESS_DEPRECATED)
#define OPENSSL_SUPPRESS_DEPRECATED
#endif
#include <openssl/asn1.h>
#include <openssl/bio.h>
#include <openssl/comp.h>
#include <openssl/crypto.h>
#include <openssl/err.h>
#include <openssl/objects.h>
#include <openssl/pem.h>
#include <openssl/rand.h>
#include <openssl/ssl.h>
#include <openssl/x509.h>
#include <openssl/x509v3.h>
