"""The C headers that cgen.py's output wants, for a target without a C library (backend/bench/measure.py has the same)."""

STUBS: dict[str, str] = {
    "stdlib.h": "#include <stddef.h>\nstatic inline _Noreturn void abort(void) { __builtin_trap(); }\n",
    "string.h": "#include <stddef.h>\n#define memcpy __builtin_memcpy\n#define memset __builtin_memset\n"
    "#define memmove __builtin_memmove\n",
    "math.h": "#define NAN __builtin_nanf(\"\")\n#define INFINITY __builtin_inff()\n"
    "#define fabs __builtin_fabs\n#define fabsf __builtin_fabsf\n#define sqrt __builtin_sqrt\n"
    "#define sqrtf __builtin_sqrtf\n#define floor __builtin_floor\n#define floorf __builtin_floorf\n"
    "#define ceil __builtin_ceil\n#define ceilf __builtin_ceilf\n#define trunc __builtin_trunc\n"
    "#define truncf __builtin_truncf\n#define nearbyint __builtin_nearbyint\n"
    "#define nearbyintf __builtin_nearbyintf\n"
    "static inline double ldexp(double x, int n) { while (n-- > 0) x *= 2; return x; }\n",
}
