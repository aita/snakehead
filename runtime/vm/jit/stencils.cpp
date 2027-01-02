// SPDX-License-Identifier: MIT
// The baseline JIT's stencils (docs/design/jit.md): one function per VM instruction (and per
// place its operands are in), compiled by clang when the VM is built and cut out of the assembly
// by build_stencils.py into bytes and holes. jit.inc copies them one after another at run time.
//
// A stencil does an instruction's fast path only. Whatever it does not handle (a big integer, an
// index out of range, an overflow, a type it does not know) it leaves before it has changed
// anything: `EXIT` answers the instruction's own pc, and the interpreter runs that instruction
// whole, its slow path and its errors included. So a stencil and the interpreter cannot disagree.
//
// Holes are the addresses of symbols nobody defines (J_A, ...): the assembler leaves a relocation
// for each, which jit.inc fills in.
//
// Registers across stencils (the arguments every stencil has and passes on):
//   R   the frame's registers             fr  the frame's record
//   t   the word of the VM register the compiler says (jit.inc: Cached), f the same for a float
// The VM's registers in memory are always written as well, so that leaving needs nothing.
#include "abi.hpp"

using namespace snakehead::vm::jit;
using i64 = std::int64_t;
using u64 = std::uint64_t;
using u32 = std::uint32_t;

extern "C" {
// operands: the byte offsets of registers A, B, C; a constant's word; the pc
extern char J_A[], J_B[], J_C[], J_KI[], J_PC[], J_N[], J_N2[], J_M[];
extern char J_OFS[];          // a field's place, in bytes
extern char J_FIELD_OFFSET[]; // VClass::field_offset's place in a VClass
extern char J_IM2[];          // a tuple's word after its class (TUPLE_1 and its like)
extern char J_CLS[];          // a class (NEW)
extern char J_SET_SLOT[];     // ... and VClass::set_slot's
extern char J_VTABLE[], J_SLOT[], J_FN_NREGS[], J_FN_NPARAMS[], J_FN_JIT[], J_FN_BOXES[];
u64 J_CONT(W*, F*, i64, double);     // the next instruction's code
u64 J_TARGET(W*, F*, i64, double);   // a jump's
u64 J_SLOW(W*, F*, i64, double);     // this instruction's next stencil (ATTR_MORE and its like, then HELPER, FILL), put with the cold code
// the VM's variables and functions, within 2 GiB of the code cache
extern int J_nframes;
extern u32 J_interrupt;
extern u32 J_return_count;
extern W* J_regs_used;
extern const void* J_native_image;
extern void* const* J_raised_here;   // (the pending exception of the thread that runs: compiled code is of no one thread)
void J_native(W* a, u32 n, W* r);
extern char J_regs_end[], J_list_word_type[], J_str_type[], J_bytes_type[], J_bytearray_type[], J_tuple_type[], J_dyniter_type[], J_taken_ints[], J_taken_floats[], J_taken_refs[];
extern F* J_frames_last;
u64 J_helper(W* R, u32 ins, const void* im, const u32* ip, Cell* cell);
u64 J_RETRY(W*, F*, i64, double);    // from the second stencil back to the instruction's first
u64 J_BOXED(W*, F*, i64, double);    // this instruction's third, BOXED
u64 J_fill(W* R, u32 ins, const u32* ip, CallCell* cell, void* cont, void* boxed);
u64 J_OPERS_AT(W*, F*, i64, double);   // OPERS' code
extern char J_frames[];
u64 J_boxed(const void* callee, W* at);
u64 J_convert(W* base, const Target* to);
u64 J_new(void* cls);
u64 J_arith(W* R, F* fr);
u64 J_holds(W* R, u32 ins);
u64 J_resume(W* R, u32 ins, const u32* ip, void* on);
u64 J_suspend(W* R, F* fr);
const void* J_optimise(W* R, F* fr, Loop* loop);
extern std::int32_t J_COUNT;  // a count of the record's (runtime/vm/record.inc)
void J_sampled(std::int32_t* count);
extern u64 J_left;            // J_suspend's answer 1: what the stencil answers
#if SNAKEHEAD_VM_GC_INCREMENTAL
extern bool J_marking;        // the collector marks: what is stored into the heap is told to it (J_SLOW, STORE)
extern i64 J_to_step;         // not negative: a step of the collector is due
extern std::uint16_t J_phases;   // State::marking and State::sweeping, side by side
u64 J_store(W* R, u32 ins);
#endif
}

#define STENCIL(name) extern "C" u64 name(W* R, F* fr, i64 t, double f)
#define AI [[gnu::always_inline]] static inline

// How a hole is written on each processor:
//   H(x)      a number below 2**32                  HS(x)  one below 2**16
//   H64(sym)  a whole word                          HP(sym)  one below 2**48: an address, an instruction
//   NEAR(sym) the address of a symbol near the code cache
//   REG(x)    the VM's register whose offset the hole x is
#if defined(__aarch64__)
// A number is made by one movz and a movk for each further 16 bits. Without _nc the relocation asks that the number has no more bits:
// jit.inc then does not compile the function. (LLVM's own way to a symbol, adrp and add, counts from the code: for NEAR alone.)
#define H(x) ({ u64 v_; __asm__("movz %0, #:abs_g0_nc:J_" #x "\n\tmovk %0, #:abs_g1:J_" #x : "=r"(v_)); v_; })
#define HS(x) ({ u64 v_; __asm__("movz %0, #:abs_g0:J_" #x : "=r"(v_)); v_; })
#define HP(sym) ({ u64 v_; __asm__("movz %0, #:abs_g0_nc:" #sym "\n\tmovk %0, #:abs_g1_nc:" #sym "\n\tmovk %0, #:abs_g2:" #sym : "=r"(v_)); v_; })
#define H64(sym) ({ u64 v_; __asm__("movz %0, #:abs_g0_nc:" #sym "\n\tmovk %0, #:abs_g1_nc:" #sym "\n\tmovk %0, #:abs_g2_nc:" #sym "\n\tmovk %0, #:abs_g3:" #sym : "=r"(v_)); v_; })
#define NEAR(sym) ({ u64 v_; __asm__("adrp %0, " #sym "\n\tadd %0, %0, :lo12:" #sym : "=r"(v_)); v_; })
// A register's offset is in the ldr or the str itself, which only assembly can say: REG(B).i reads by a function and `REG(A).i = t` writes
// by one (the memory operand tells the compiler that it is the frame's registers that are read or written)
using Regs = W[256];
#define REG_OF(x) \
    struct Reg##x { \
        W* R; \
        AI u64 get(W* R) { u64 v; __asm__("ldr %0, [%1, :lo12:J_" #x "]" : "=r"(v) : "r"(R), "m"(*reinterpret_cast<const Regs*>(R))); return v; } \
        AI double get_f(W* R) { double v; __asm__("ldr %d0, [%1, :lo12:J_" #x "]" : "=w"(v) : "r"(R), "m"(*reinterpret_cast<const Regs*>(R))); return v; } \
        AI void put(W* R, u64 v) { __asm__("str %x1, [%2, :lo12:J_" #x "]" : "+m"(*reinterpret_cast<Regs*>(R)) : "rZ"(v), "r"(R)); } \
        AI void put_f(W* R, double v) { __asm__("str %d1, [%2, :lo12:J_" #x "]" : "+m"(*reinterpret_cast<Regs*>(R)) : "w"(v), "r"(R)); } \
        [[gnu::always_inline]] i64 read_i() const { return static_cast<i64>(get(R)); } \
        [[gnu::always_inline]] u64 read_u() const { return get(R); } \
        [[gnu::always_inline]] void* read_p() const { return reinterpret_cast<void*>(get(R)); } \
        [[gnu::always_inline]] double read_f() const { return get_f(R); } \
        [[gnu::always_inline]] void write_i(i64 v) const { put(R, static_cast<u64>(v)); } \
        [[gnu::always_inline]] void write_u(u64 v) const { put(R, v); } \
        [[gnu::always_inline]] void write_f(double v) const { put_f(R, v); } \
        __declspec(property(get = read_i, put = write_i)) i64 i; \
        __declspec(property(get = read_u, put = write_u)) u64 u; \
        __declspec(property(get = read_f, put = write_f)) double f; \
        __declspec(property(get = read_p)) void* p; \
        [[gnu::always_inline]] W* operator&() const { W* v; __asm__("add %0, %1, :lo12:J_" #x : "=r"(v) : "r"(R)); return v; } \
    };
REG_OF(A) REG_OF(B) REG_OF(C)
#define REG(x) (Reg##x{R})
// (t and f hold nothing any more: whatever is in their registers)
#define FORGET() __asm__("" : "=r"(t), "=w"(f))
#define FORGET_F() __asm__("" : "=w"(f))
// (a branch stays one: else both ways are gone and the result of one is chosen, a division for nothing)
#define APART() __asm__ volatile("")
#else
#define H(x) reinterpret_cast<u64>(&J_##x)
#define HS(x) H(x)
#define H64(sym) ({ u64 v_; __asm__("movabsq $" #sym ", %0" : "=r"(v_)); v_; })
#define HP(sym) H64(sym)
#define NEAR(sym) ({ u64 v_; __asm__("leaq " #sym "(%%rip), %0" : "=r"(v_)); v_; })
#define REG(x) (*reinterpret_cast<W*>(reinterpret_cast<char*>(R) + H(x)))
#define FORGET() __asm__("" : "=d"(t), "=x"(f))
#define FORGET_F() __asm__("" : "=x"(f))
#define APART() (void)0
#endif
#define NEXT [[clang::musttail]] return J_CONT(R, fr, t, f)
#define JUMP [[clang::musttail]] return J_TARGET(R, fr, t, f)
#define EXIT return H(PC)
#define SLOW [[clang::musttail]] return J_SLOW(R, fr, t, f)
// a store of what may be a reference, and what a loop's back edge waits for, on the incremental collector
#if SNAKEHEAD_VM_GC_INCREMENTAL
#define BARRIER if (unlikely(J_marking)) SLOW
#define STOP (J_interrupt != 0 || J_to_step >= 0)
#else
#define BARRIER
#define STOP (J_interrupt != 0)
#endif
#define likely(x) __builtin_expect(!!(x), 1)
#define unlikely(x) __builtin_expect(!!(x), 0)

// where an int operand is: M in its register's memory, T in t, K a constant (its word)
#define I_M(x) REG(x).i
#define I_T(x) t
#define I_K(x) static_cast<i64>(H(KI))
// a float's: M, or F in f
#define F_M(x) REG(x).f
#define F_F(x) f

#define VARIANTS_BC(X, ...) X(M, M, __VA_ARGS__) X(M, T, __VA_ARGS__) X(M, K, __VA_ARGS__) X(T, M, __VA_ARGS__) X(T, T, __VA_ARGS__) X(T, K, __VA_ARGS__)
#define VARIANTS_F(X, ...) X(M, M, __VA_ARGS__) X(M, F, __VA_ARGS__) X(F, M, __VA_ARGS__) X(F, F, __VA_ARGS__)

// (whether an operand is a big int: a constant never is, jit.inc sees to it)
#define G_M(w) (w)
#define G_T(w) (w)
#define G_K(w) i64{0}
#define BOTH_SMALL(b, c) likely((((b) | (c)) & 1) == 0)

// (through a zeroed register: cvtsi2sd keeps the upper half, a false dependency on what was there)
AI double to_double(i64 v)
{
#if defined(__aarch64__)
    return static_cast<double>(v);
#else
    double z = 0;
    __asm__("cvtsi2sdq %1, %0" : "+x"(z) : "r"(v));
    return z;
#endif
}
AI double square_root(double x)
{
    double r;
#if defined(__aarch64__)
    __asm__("fsqrt %d0, %d1" : "=w"(r) : "w"(x));
#else
    __asm__("sqrtsd %1, %0" : "=x"(r) : "x"(x));
#endif
    return r;
}

// -- moves, constants, globals ------------------------------------------------------------------

STENCIL(NOP) { NEXT; }
STENCIL(EXIT_HERE) { EXIT; }
STENCIL(MOV_M) { t = REG(B).i; REG(A).i = t; NEXT; }
STENCIL(MOV_T) { REG(A).i = t; NEXT; }
STENCIL(MOV_F) { REG(A).f = f; NEXT; }
STENCIL(MOV_MF) { f = REG(B).f; REG(A).f = f; NEXT; }
STENCIL(LOADK) { t = *reinterpret_cast<i64*>(HP(J_P)); REG(A).i = t; NEXT; }
STENCIL(LOADKF) { f = *reinterpret_cast<double*>(HP(J_P)); REG(A).f = f; NEXT; }
#if defined(__aarch64__)   // (a word that may be negative, and what t holds stays)
STENCIL(LOADI) { u32 k; __asm__("movz %w0, #:abs_g0_nc:J_KI\n\tmovk %w0, #:abs_g1_nc:J_KI" : "=r"(k)); REG(A).i = static_cast<int>(k); NEXT; }
#else
STENCIL(LOADI) { __asm__ volatile("movq $J_KI, J_A(%0)" : : "r"(R) : "memory"); NEXT; }
#endif
STENCIL(SETG_M) { *reinterpret_cast<i64*>(HP(J_P)) = REG(A).i; NEXT; }
STENCIL(SETG_T) { *reinterpret_cast<i64*>(HP(J_P)) = t; NEXT; }

// -- fixed widths, and strs compared --------------------------------------------------------------

// Two ints' sum and its like, whose low bits CUT keeps: no overflow is asked for, as those bits are right after one
#define FIXED(NAME, B_, EXPR) STENCIL(NAME) { const u64 b = static_cast<u64>(I_##B_(B)), c = REG(C).u; if (unlikely(((b | c) & 1) != 0)) SLOW; t = static_cast<i64>(EXPR); NEXT; }
#define FIXED_2(NAME, EXPR) FIXED(NAME##_M, M, EXPR) FIXED(NAME##_T, T, EXPR)
FIXED_2(FIX_ADD, b + c) FIXED_2(FIX_SUB, b - c) FIXED_2(FIX_MUL, (b >> 1) * c) FIXED_2(FIX_AND, b & c) FIXED_2(FIX_OR, b | c) FIXED_2(FIX_XOR, b ^ c)
STENCIL(FIX_IS_M) { t = REG(B).i; if (unlikely((t & 1) != 0)) SLOW; NEXT; }
STENCIL(FIX_IS_T) { if (unlikely((t & 1) != 0)) SLOW; NEXT; }
STENCIL(CUT_I8) { t = i64{static_cast<signed char>(t >> 1)} * 2; REG(A).i = t; NEXT; }
STENCIL(CUT_I16) { t = i64{static_cast<short>(t >> 1)} * 2; REG(A).i = t; NEXT; }
STENCIL(CUT_I32) { t = i64{static_cast<int>(t >> 1)} * 2; REG(A).i = t; NEXT; }
STENCIL(CUT_U8) { t &= 0x1fe; REG(A).i = t; NEXT; }
STENCIL(CUT_U16) { t &= 0x1fffe; REG(A).i = t; NEXT; }
STENCIL(CUT_U32) { t &= 0x1fffffffe; REG(A).i = t; NEXT; }
// f32(x); past its range the helper's
#define TO_F32(NAME, X) \
    STENCIL(NAME) \
    { \
        const double x = X; \
        const float r = static_cast<float>(x); \
        if (unlikely(__builtin_fabsf(r) == __builtin_inff())) \
            SLOW; \
        f = static_cast<double>(r); \
        REG(A).f = f; \
        NEXT; \
    }
TO_F32(F32_M, REG(B).f)
TO_F32(F32_F, f)
// Two strs, by what their heads say: one object, another length, or another hash where both are known; else their text, up to 32 bytes
struct S { const void* type; u64 size; u64 hash; };   // (jit.inc checks the layout)
AI int same_text(const S* x, const S* y)   // 1, 0, or -1 for the helper
{
    if (x == y)
        return 1;
    if (((x->size ^ y->size) << 2) != 0)
        return 0;
    if (x->hash != y->hash && x->hash != 0 && y->hash != 0)
        return 0;
    const u64 n = x->size << 2 >> 2;
    const char* const p = reinterpret_cast<const char*>(x + 1);
    const char* const q = reinterpret_cast<const char*>(y + 1);
    if (n > 32)
        return -1;
    if (n >= 8) {
        u64 other = *reinterpret_cast<const u64*>(p + n - 8) ^ *reinterpret_cast<const u64*>(q + n - 8);
        for (u64 i = 0; i + 8 < n; i += 8)
            other |= *reinterpret_cast<const u64*>(p + i) ^ *reinterpret_cast<const u64*>(q + i);
        return other == 0;
    }
    if (n >= 4)
        return ((*reinterpret_cast<const u32*>(p) ^ *reinterpret_cast<const u32*>(q)) | (*reinterpret_cast<const u32*>(p + n - 4) ^ *reinterpret_cast<const u32*>(q + n - 4))) == 0;
    return n == 0 || (p[0] == q[0] && p[n >> 1] == q[n >> 1] && p[n - 1] == q[n - 1]);
}
#define SAME_TEXT(NAME, IS) STENCIL(NAME) { const int same = same_text(static_cast<const S*>(REG(B).p), static_cast<const S*>(REG(C).p)); if (unlikely(same < 0)) SLOW; t = i64{same IS 0} * 2; REG(A).i = t; NEXT; }
SAME_TEXT(EQS_MM, !=)
SAME_TEXT(NES_MM, ==)

// -- integers: small words (twice the value) ----------------------------------------------------

// (what the fast path does not take, a big int's part above all, is ARITH's: a loop of big ints stays in
// compiled code)
#define BINARY(B_, C_, NAME, ...) \
    STENCIL(NAME##_##B_##C_) { const i64 b = I_##B_(B), c = I_##C_(C); i64 r; if (!BOTH_SMALL(G_##B_(b), G_##C_(c))) SLOW; __VA_ARGS__; t = r; REG(A).i = r; NEXT; }
VARIANTS_BC(BINARY, ADDI, if (unlikely(__builtin_add_overflow(b, c, &r))) SLOW)
VARIANTS_BC(BINARY, SUBI, if (unlikely(__builtin_sub_overflow(b, c, &r))) SLOW)
VARIANTS_BC(BINARY, MULI, if (unlikely(__builtin_mul_overflow(b >> 1, c, &r))) SLOW)
VARIANTS_BC(BINARY, BAND, r = b & c)
VARIANTS_BC(BINARY, BOR, r = b | c)
VARIANTS_BC(BINARY, BXOR, r = b ^ c)

// % and // of two ints of the same sign bit clear; the 32-bit division where both fit
AI bool div_small(i64 b, i64 c, u64* q, u64* m)
{
    if (unlikely(c <= 0 || b < 0))
        return false;
    const u64 x = static_cast<u64>(b) >> 1, y = static_cast<u64>(c) >> 1;
    if (likely(((x | y) >> 32) == 0)) {
        APART();
        *q = static_cast<u32>(x) / static_cast<u32>(y);
        *m = static_cast<u32>(x) % static_cast<u32>(y);
    } else {
        *q = x / y;
        *m = x % y;
    }
    return true;
}
VARIANTS_BC(BINARY, MODI, u64 q; u64 m; if (unlikely(!div_small(b, c, &q, &m))) SLOW; r = static_cast<i64>(m << 1))
VARIANTS_BC(BINARY, FDIVI, u64 q; u64 m; if (unlikely(!div_small(b, c, &q, &m))) SLOW; r = static_cast<i64>(q << 1))
// by a power of two: a mask or a shift, floored as Python's for a negative one too
#define BY_POWER(B_) \
    STENCIL(MODI_P32_##B_) { const i64 b = I_##B_(B); if (unlikely(b & 1)) EXIT; t = b & static_cast<i64>(H(M)); REG(A).i = t; NEXT; } \
    STENCIL(MODI_P64_##B_) { const i64 b = I_##B_(B); if (unlikely(b & 1)) EXIT; t = b & static_cast<i64>(H64(J_P)); REG(A).i = t; NEXT; }
BY_POWER(M) BY_POWER(T)
// by any other constant, its word K (J_KI, below 2**31): below 2**32 a multiplication with 2**64 / K, rounded up (J_P), whose
// upper half is the quotient exactly: what the rounding adds, at most K in 2**64 for each unit, stays below 1 / K. A word is twice its
// value, so the remainder of the words is the remainder's word
AI u64 over_const(u64 x, u64 k)
{
    if (likely((x >> 32) == 0))
        return static_cast<u64>((static_cast<unsigned __int128>(x) * H64(J_P)) >> 64);
    APART();
    return x / k;
}
#define BY_CONST(B_) \
    STENCIL(MODI_C_##B_) { const i64 b = I_##B_(B); if (unlikely((b & 1) != 0 || b < 0)) SLOW; const u64 x = static_cast<u64>(b); t = static_cast<i64>(x - over_const(x, H(KI)) * H(KI)); REG(A).i = t; NEXT; } \
    STENCIL(FDIVI_C_##B_) { const i64 b = I_##B_(B); if (unlikely((b & 1) != 0 || b < 0)) SLOW; t = static_cast<i64>(over_const(static_cast<u64>(b), H(KI)) << 1); REG(A).i = t; NEXT; }
BY_CONST(M) BY_CONST(T)
VARIANTS_BC(BINARY, SHR, if (unlikely(static_cast<u64>(c) > 126)) SLOW; r = (b >> (c >> 1)) & ~i64{1})
VARIANTS_BC(BINARY, SHL, if (unlikely(static_cast<u64>(c) > 122)) SLOW; r = static_cast<i64>(static_cast<u64>(b) << (c >> 1)); if (unlikely((r >> (c >> 1)) != b)) SLOW)

#define UNARY(B_) \
    STENCIL(NEGI_##B_) { const i64 b = I_##B_(B); i64 r; if (unlikely(b & 1)) EXIT; if (unlikely(__builtin_sub_overflow(i64{0}, b, &r))) EXIT; t = r; REG(A).i = r; NEXT; } \
    STENCIL(INVI_##B_) { const i64 b = I_##B_(B); if (unlikely(b & 1)) EXIT; t = ~b ^ 1; REG(A).i = t; NEXT; } \
    STENCIL(ABSI_##B_) { const i64 b = I_##B_(B); i64 r = b; if (unlikely(b & 1)) EXIT; if (b < 0 && unlikely(__builtin_sub_overflow(i64{0}, b, &r))) EXIT; t = r; REG(A).i = r; NEXT; } \
    STENCIL(NOT_##B_) { t = i64{I_##B_(B) == 0} << 1; REG(A).i = t; NEXT; } \
    STENCIL(ISNONE_##B_) { t = i64{I_##B_(B) == 0} << 1; REG(A).i = t; NEXT; } \
    STENCIL(I2F_##B_) { const i64 b = I_##B_(B); if (unlikely(b & 1)) EXIT; f = to_double(b >> 1); REG(A).f = f; NEXT; }
UNARY(M) UNARY(T)

#define COMPARE(B_, C_, NAME, OP) \
    STENCIL(NAME##_##B_##C_) { const i64 b = I_##B_(B), c = I_##C_(C); if (!BOTH_SMALL(G_##B_(b), G_##C_(c))) SLOW; t = i64{b OP c} << 1; REG(A).i = t; NEXT; }
VARIANTS_BC(COMPARE, EQI, ==) VARIANTS_BC(COMPARE, NEI, !=) VARIANTS_BC(COMPARE, LTI, <)
VARIANTS_BC(COMPARE, LEI, <=) VARIANTS_BC(COMPARE, GTI, >) VARIANTS_BC(COMPARE, GEI, >=)

// -- floats -------------------------------------------------------------------------------------

#define FBINARY(B_, C_, NAME, ...) \
    STENCIL(NAME##_##B_##C_) { const double b = F_##B_(B), c = F_##C_(C); __VA_ARGS__; REG(A).f = f; NEXT; }
VARIANTS_F(FBINARY, ADDF, f = b + c)
VARIANTS_F(FBINARY, SUBF, f = b - c)
VARIANTS_F(FBINARY, MULF, f = b * c)
VARIANTS_F(FBINARY, DIVF, if (unlikely(c == 0.0)) EXIT; f = b / c)
#define FUNARY(B_) \
    STENCIL(NEGF_##B_) { f = -F_##B_(B); REG(A).f = f; NEXT; } \
    STENCIL(ABSF_##B_) { f = __builtin_fabs(F_##B_(B)); REG(A).f = f; NEXT; } \
    STENCIL(F2I_##B_) { const double b = F_##B_(B); if (!likely(b > -2305843009213693952.0 && b < 2305843009213693952.0)) EXIT; t = static_cast<i64>(b) * 2; REG(A).i = t; NEXT; }
FUNARY(M) FUNARY(F)
#define FCOMPARE(B_, C_, NAME, OP) \
    STENCIL(NAME##_##B_##C_) { t = i64{F_##B_(B) OP F_##C_(C)} << 1; REG(A).i = t; NEXT; }
VARIANTS_F(FCOMPARE, EQF, ==) VARIANTS_F(FCOMPARE, NEF, !=) VARIANTS_F(FCOMPARE, LTF, <)
VARIANTS_F(FCOMPARE, LEF, <=) VARIANTS_F(FCOMPARE, GTF, >) VARIANTS_F(FCOMPARE, GEF, >=)
// an int (B) against a float (C), as doubles where the int is one exactly: up to 2**53; past it KEEP's helper compares
// them exactly. A nan is unequal to all, and neither less nor greater
#define MIXED(B_, C_, NAME, OP) \
    STENCIL(NAME##_##B_##C_) \
    { \
        const i64 b = I_##B_(B); \
        if (unlikely((b & 1) != 0 || static_cast<u64>(b) + (u64{1} << 54) > (u64{1} << 55))) \
            SLOW; \
        t = i64{to_double(b >> 1) OP F_##C_(C)} << 1; \
        REG(A).i = t; \
        NEXT; \
    }
#define MIXEDS(NAME, OP) MIXED(M, M, NAME, OP) MIXED(M, F, NAME, OP) MIXED(T, M, NAME, OP) MIXED(T, F, NAME, OP)
MIXEDS(IEQF, ==) MIXEDS(INEF, !=) MIXEDS(ILTF, <) MIXEDS(ILEF, <=) MIXEDS(IGTF, >) MIXEDS(IGEF, >=)
// math.sqrt(R[A]) into R[A]
#define SQRT(B_) \
    STENCIL(SQRT_##B_) \
    { \
        const double x = F_##B_(A); \
        if (unlikely(!(x >= 0.0))) \
            EXIT; \
        f = square_root(x); \
        REG(A).f = f; \
        NEXT; \
    }
SQRT(M) SQRT(F)
// an int / an int: exact doubles (below 2**53) divided once
STENCIL(DIVI)
{
    const i64 b = REG(B).i, c = REG(C).i;
    constexpr i64 most = i64{1} << 54;
    if (!BOTH_SMALL(b, c) || unlikely(c == 0 || b > most || b < -most || c > most || c < -most))
        EXIT;
    f = to_double(b >> 1) / to_double(c >> 1);
    REG(A).f = f;
    NEXT;
}

// -- jumps --------------------------------------------------------------------------------------

STENCIL(JMP) { JUMP; }
// While the VM records (record.inc): a function's entry, or a loop's round, counted down; at the end the interpreter goes on here, in a window
STENCIL(COUNT) { if (unlikely(--J_COUNT < 0)) SLOW; NEXT; }
STENCIL(COUNTED) { J_sampled(reinterpret_cast<std::int32_t*>(NEAR(J_COUNT))); EXIT; }
// a test that ends in an error where R[A] is 0: the interpreter's then
STENCIL(NOTZERO) { if (unlikely(REG(A).i == 0)) EXIT; NEXT; }
STENCIL(LOOP) { if (unlikely(STOP)) EXIT; JUMP; }
STENCIL(JT_M) { if (REG(A).i != 0) JUMP; NEXT; }
STENCIL(JT_T) { if (t != 0) JUMP; NEXT; }
STENCIL(JF_M) { if (REG(A).i == 0) JUMP; NEXT; }
STENCIL(JF_T) { if (t == 0) JUMP; NEXT; }
// (registers A and B: the holes J_B and J_C, as the binary operations')
#define JCOMPARE(B_, C_, NAME, OP) \
    STENCIL(NAME##_##B_##C_) { const i64 b = I_##B_(B), c = I_##C_(C); if (!BOTH_SMALL(G_##B_(b), G_##C_(c))) SLOW; if (likely(b OP c)) NEXT; JUMP; }
VARIANTS_BC(JCOMPARE, JFEQI, ==) VARIANTS_BC(JCOMPARE, JFNEI, !=) VARIANTS_BC(JCOMPARE, JFLTI, <)
VARIANTS_BC(JCOMPARE, JFLEI, <=) VARIANTS_BC(JCOMPARE, JFGTI, >) VARIANTS_BC(JCOMPARE, JFGEI, >=)
#define JFCOMPARE(B_, C_, NAME, OP) \
    STENCIL(NAME##_##B_##C_) { if (likely(F_##B_(B) OP F_##C_(C))) NEXT; JUMP; }
VARIANTS_F(JFCOMPARE, JFEQF, ==) VARIANTS_F(JFCOMPARE, JFNEF, !=) VARIANTS_F(JFCOMPARE, JFLTF, <)
VARIANTS_F(JFCOMPARE, JFLEF, <=) VARIANTS_F(JFCOMPARE, JFGTF, >) VARIANTS_F(JFCOMPARE, JFGEF, >=)
// R[A] += R[C]; if R[A] < R[B] go on in the loop (t: R[A]). An interrupt pending: the
// interpreter does the whole instruction, its safe point included.
#define FORSTEP(NAME, OP) \
    STENCIL(NAME) \
    { \
        const i64 a = REG(A).i, b = REG(B).i, c = REG(C).i; \
        i64 r; \
        if (unlikely(((a | b | c) & 1) != 0 || STOP || __builtin_add_overflow(a, c, &r))) \
            EXIT; \
        t = r; \
        REG(A).i = r; \
        if (likely(r OP b)) \
            JUMP; \
        NEXT; \
    }
FORSTEP(FORLT, <)
FORSTEP(FORGT, >)

// a loop's head, where the trial of MIR's JIT is on (mir.inc): the count, and the way into the loop's own code
STENCIL(HEAD)
{
    Loop* const l = reinterpret_cast<Loop*>(H64(J_CELL));
    if (unlikely(--l->left < 0))
        SLOW;
    NEXT;
}
// behind an instruction that gives an Any: what it gave, for the first unit that is made of it (mir.inc, mir_gather)
STENCIL(NOTE)
{
    *reinterpret_cast<i64*>(H64(J_CELL)) = REG(A).i;
    NEXT;
}
STENCIL(HEAD_HOT)
{
    Loop* const l = reinterpret_cast<Loop*>(H64(J_CELL));
    if (unlikely(J_interrupt != 0))   // (a step of the collector it takes itself)
        NEXT;
    const void* code = l->code;
    if (unlikely(code == nullptr || l->fails < 0)) {
        code = J_optimise(R, fr, l);
        if (code == nullptr)
            NEXT;
    }
    FORGET();
    [[clang::musttail]] return reinterpret_cast<Code>(const_cast<void*>(code))(R, fr, t, f);
}
// a function's entry, the same: its code does all of it, and what is left is the return (RET's stencil). Each 64th return is the
// interpreter's, and so is one into the interpreter: these run the function as ever
STENCIL(WHOLE)
{
    Loop* const l = reinterpret_cast<Loop*>(H64(J_CELL));
    if (unlikely(--l->left < 0))
        SLOW;
    NEXT;
}
STENCIL(WHOLE_HOT)
{
    Loop* const l = reinterpret_cast<Loop*>(H64(J_CELL));
    if (unlikely(J_interrupt != 0))   // (a step of the collector it takes itself)
        NEXT;
    const void* code = l->code;
    if (unlikely(code == nullptr || l->fails < 0)) {
        code = J_optimise(R, fr, l);
        if (code == nullptr)
            NEXT;
    }
    // (asked for all the same: a unit that leaves before a call of this one has the interpreter call it)
    if (unlikely(fr->jret == nullptr || ((J_return_count + 1) & 63) == 0))
        NEXT;
    const u64 r = reinterpret_cast<Code>(const_cast<void*>(code))(R, fr, 0, 0.0);
    if (unlikely(r != unit_done))
        return r;
    J_return_count++;
    J_nframes--;
    t = R[0].i;
#if defined(__aarch64__)
    __asm__("" : "=w"(f));
#else
    __asm__("" : "=x"(f));
#endif
    const auto back = reinterpret_cast<Code>(fr->jret);
    const u64 ret = fr->ret;
    fr--;
    R = fr->base;
    R[ret].i = t;
    [[clang::musttail]] return back(R, fr, t, f);
}

// -- calls --------------------------------------------------------------------------------------

AI void clear(W* from, W* to)
{
    for (W* w = from; w < to; w++) {
        w->u = 0;
        __asm__("" : : : "memory");   // (a plain loop: no call of memset)
    }
}
AI void copy(W* to, const W* from, u32 n)
{
    for (u32 i = 0; i < n; i++) {
        to[i].u = from[i].u;
        __asm__("" : : : "memory");
    }
}
// `callee`'s frame pushed as push_frame does (its arguments at `base`, its registers up to `end`),
// and on to its code; the interpreter does it where there is no code or no room
#define PUSH(RET, CLEAR) PUSH_FOR(RET, CLEAR, NEAR(J_CONT))
#define NO_ROOM(code) (code == nullptr || fr >= J_frames_last || reinterpret_cast<u64>(end) > NEAR(J_regs_end))
#define PUSH_FOR(RET, CLEAR, BACK) \
    const Code code = *reinterpret_cast<const Code*>(callee + HS(FN_JIT)); \
    if (unlikely(NO_ROOM(code))) \
        EXIT; \
    if (end > J_regs_used) \
        J_regs_used = end; \
    fr->ip = reinterpret_cast<const u32*>(HP(J_IPN)); \
    J_nframes++; \
    fr++; \
    fr->fn = callee; \
    fr->base = base; \
    *reinterpret_cast<u32*>(&fr->ret) = RET; /* (and mode: M_NEXT, or a Target's) */ \
    fr->gen = nullptr; \
    fr->jret = reinterpret_cast<void*>(BACK); \
    CLEAR; \
    R = base; \
    FORGET(); \
    [[clang::musttail]] return code(R, fr, t, f)

// a call of a function known when this code is made (its record J_P, its registers J_N)
#define CALL_KNOWN(NAME, CLEAR) \
    STENCIL(NAME) \
    { \
        W* const base = &REG(B); \
        const char* const callee = reinterpret_cast<const char*>(HP(J_P)); \
        W* const end = reinterpret_cast<W*>(reinterpret_cast<char*>(base) + HS(N)); \
        PUSH(static_cast<u32>(H(SLOT)), CLEAR); \
    }
#define CLEARED(i) reinterpret_cast<W*>(reinterpret_cast<char*>(base) + HS(N2))[i].u = 0
CALL_KNOWN(CALL_0, (void)0)
CALL_KNOWN(CALL_1, CLEARED(0))
CALL_KNOWN(CALL_2, CLEARED(0); CLEARED(1))
CALL_KNOWN(CALL_3, CLEARED(0); CLEARED(1); CLEARED(2))
CALL_KNOWN(CALL_4, CLEARED(0); CLEARED(1); CLEARED(2); CLEARED(3))
CALL_KNOWN(CALL_5, CLEARED(0); CLEARED(1); CLEARED(2); CLEARED(3); CLEARED(4))
CALL_KNOWN(CALL_6, CLEARED(0); CLEARED(1); CLEARED(2); CLEARED(3); CLEARED(4); CLEARED(5))
CALL_KNOWN(CALL_7, CLEARED(0); CLEARED(1); CLEARED(2); CLEARED(3); CLEARED(4); CLEARED(5); CLEARED(6))
CALL_KNOWN(CALL_8, CLEARED(0); CLEARED(1); CLEARED(2); CLEARED(3); CLEARED(4); CLEARED(5); CLEARED(6); CLEARED(7))
CALL_KNOWN(CALL_N, clear(reinterpret_cast<W*>(reinterpret_cast<char*>(base) + HS(N2)), end))
// a method by its slot in the object's class
STENCIL(CALLV)
{
    W* const base = &REG(B);
    const char* const cls = *static_cast<const char* const*>(base->p);
    const char* const callee = (*reinterpret_cast<const char* const* const*>(cls + HS(VTABLE)))[HS(SLOT)];
    W* const end = base + *reinterpret_cast<const std::uint16_t*>(callee + HS(FN_NREGS));
    PUSH(static_cast<u32>(H(N)), clear(base + *reinterpret_cast<const std::uint16_t*>(callee + HS(FN_NPARAMS)), end));
}
// a function value, its arguments after it; a bound method, and one with no code yet, by h_callf
STENCIL(CALLF)
{
    W* const base = &REG(B) + 1;
    const Fn* const o = static_cast<const Fn*>(base[-1].p);
    const char* const callee = static_cast<const char*>(o->fn);
    if (unlikely(o->self != nullptr || *reinterpret_cast<const Code*>(callee + HS(FN_JIT)) == nullptr))
        SLOW;
    W* const end = base + *reinterpret_cast<const std::uint16_t*>(callee + HS(FN_NREGS));
    W* const own = base + *reinterpret_cast<const std::uint16_t*>(callee + HS(FN_NPARAMS));
    const W* const caught = reinterpret_cast<const W*>(o + 1);
    const u32 n = o->captures;
    PUSH(static_cast<u32>(H(N)), clear(own, end); copy(own, caught, n));
}

// a return to compiled code (a frame CALL pushed: M_NEXT, no generator); every 64th to the
// interpreter, which takes its collection step there
#define RETURN(NAME, VALUE) \
    STENCIL(NAME) \
    { \
        if (unlikely(fr->jret == nullptr)) \
            EXIT; \
        const u32 count = J_return_count + 1; \
        if (unlikely((count & 63) == 0)) \
            EXIT; \
        J_return_count = count; \
        J_nframes--; \
        t = VALUE; \
        const auto code = reinterpret_cast<Code>(fr->jret); \
        const u64 ret = fr->ret; \
        fr--; \
        R = fr->base; \
        R[ret].i = t; \
        [[clang::musttail]] return code(R, fr, t, f); \
    }
RETURN(RET_M, REG(A).i)
RETURN(RET_T, t)
RETURN(RET_0, 0)

// -- an instruction done by a function of the VM's ------------------------------------------------

// J_helper does the whole instruction with the interpreter's own functions: 0; 1 with an exception
// pending; 2 having done nothing, for the interpreter to do it. A fatal error jumps to the VM's host entry over this code's frame.
STENCIL(HELPER)
{
    const u32* const ip = reinterpret_cast<const u32*>(HP(J_IP));
    fr->ip = ip;
    const u64 r = J_helper(R, static_cast<u32>(HP(J_INS)), reinterpret_cast<const void*>(HP(J_IM)), ip, reinterpret_cast<Cell*>(HP(J_CELL)));
    if (unlikely(r != 0))
        return r == 1 ? HP(J_RAISED) : H(PC);
    FORGET_F();
    t = REG(A).i;
    NEXT;
}
// a native (CALLN) called with no helper between, as h_calln does it: its arguments from A on, J_N of them
STENCIL(NATIVE)
{
    fr->ip = reinterpret_cast<const u32*>(HP(J_IP));
    const void* const outer = J_native_image;
    J_native_image = reinterpret_cast<const void*>(HP(J_IM));
    W out;
    out.u = 0;
    J_native(&REG(A), static_cast<u32>(H(N)), &out);
    J_native_image = outer;
    if (unlikely(*J_raised_here != nullptr))
        return HP(J_RAISED);
    FORGET_F();
    t = out.i;
    REG(A).i = t;
    NEXT;
}
// ... in the cold code of an instruction whose fast path did not take it: what f holds stays
STENCIL(KEEP)
{
    const u32* const ip = reinterpret_cast<const u32*>(HP(J_IP));
    fr->ip = ip;
    if (unlikely(J_helper(R, static_cast<u32>(HP(J_INS)), reinterpret_cast<const void*>(HP(J_IM)), ip, reinterpret_cast<Cell*>(HP(J_CELL))) != 0))
        return HP(J_RAISED);
    t = REG(A).i;
    NEXT;
}
// ... whose result is a float: it is in f, and what t holds stays
STENCIL(KEEPF)
{
    const u32* const ip = reinterpret_cast<const u32*>(HP(J_IP));
    fr->ip = ip;
    if (unlikely(J_helper(R, static_cast<u32>(HP(J_INS)), reinterpret_cast<const void*>(HP(J_IM)), ip, nullptr) != 0))
        return HP(J_RAISED);
    f = REG(A).f;
    NEXT;
}
// ... of an instruction that writes no register: what t holds stays too
STENCIL(KEEPS)
{
    const u32* const ip = reinterpret_cast<const u32*>(HP(J_IP));
    fr->ip = ip;
    if (unlikely(J_helper(R, static_cast<u32>(HP(J_INS)), reinterpret_cast<const void*>(HP(J_IM)), ip, nullptr) != 0))
        return HP(J_RAISED);
    NEXT;
}
// an int operation whose fast path did not take it, by the runtime's own; what f holds stays
STENCIL(ARITH)
{
    fr->ip = reinterpret_cast<const u32*>(HP(J_IP));
    if (unlikely(J_arith(R, fr) != 0))
        return HP(J_RAISED);
    t = REG(A).i;
    NEXT;
}
#if SNAKEHEAD_VM_GC_INCREMENTAL
// a store while the collector marks, whole, by the VM; what t and f hold stays
STENCIL(STORE)
{
    if (unlikely(J_store(R, static_cast<u32>(HP(J_INS))) != 0))
        EXIT;
    NEXT;
}
#endif
// JFEQI and its like where one is a big int
STENCIL(COMPARE_JUMP)
{
    if (J_holds(R, static_cast<u32>(HP(J_INS))) != 0)
        NEXT;
    JUMP;
}
// a call whose frame J_helper pushes (a function value, a Protocol's method): it answers the
// callee's code; 0 having done nothing (the interpreter makes the call), 1 when the callee is not
// compiled (the interpreter runs the new frame, from its pc 0), 2 with an exception pending
STENCIL(PUSHED)
{
    const u32* const ip = reinterpret_cast<const u32*>(HP(J_IP));
    fr->ip = ip;
    const u64 r = J_helper(R, static_cast<u32>(HP(J_INS)), reinterpret_cast<const void*>(HP(J_IM)), ip, reinterpret_cast<Cell*>(NEAR(J_CONT)));
    if (unlikely(r <= 2)) {
        if (r == 0)
            EXIT;
        return r == 1 ? 0 : HP(J_RAISED);
    }
    fr++;
    R = fr->base;
    FORGET();
    [[clang::musttail]] return reinterpret_cast<Code>(r)(R, fr, t, f);
}
// a step of an iterator. J_resume does it whole (a list, a range, enumerate()) and answers `on`, the
// next instruction's code, or pushes a generator's frame and answers its code there; 0 having done
// nothing (the interpreter does it), 2 with an exception pending
STENCIL(RESUME)
{
    const u32* const ip = reinterpret_cast<const u32*>(HP(J_IP));
    fr->ip = ip;
    const int n = J_nframes;
    const u64 r = J_resume(R, static_cast<u32>(HP(J_INS)), ip, reinterpret_cast<void*>(NEAR(J_CONT)));
    if (unlikely(r <= 2)) {
        if (r == 0)
            EXIT;
        return HP(J_RAISED);
    }
    t = REG(A).i;
    fr += J_nframes - n;
    R = fr->base;
    FORGET_F();
    [[clang::musttail]] return reinterpret_cast<Code>(r)(R, fr, t, f);
}
// a yield, a generator's end, or a generator function's first instruction, in a frame that compiled code pushed: J_suspend
// pops it and answers where its resumer or its caller goes on; 0 having done nothing, 1 with an exception
// pending there
STENCIL(SUSPEND)
{
    fr->ip = reinterpret_cast<const u32*>(HP(J_IP));
    const u64 r = J_suspend(R, fr);
    if (unlikely(r <= 1)) {
        if (r == 0)
            EXIT;
        return J_left;
    }
    const u64 ret = fr->ret;
    fr--;
    R = fr->base;
    t = R[ret].i;
    FORGET_F();
    [[clang::musttail]] return reinterpret_cast<Code>(r)(R, fr, t, f);
}
STENCIL(NEW)
{
    fr->ip = reinterpret_cast<const u32*>(HP(J_IP));
    t = static_cast<i64>(J_new(reinterpret_cast<void*>(HP(J_CLS))));
    REG(A).i = t;
    FORGET_F();
    NEXT;
}
#if SNAKEHEAD_VM_GC_INCREMENTAL
// An object of a class whose size is known (new_object, and gc::detail::take_cell in it): the next cell of the run that its size
// class (J_P) allocates from, J_N the cell's bytes. While the collector marks or sweeps, where a step is due, and where the
// run is at its end: NEW, in the cold code, which finds the next run of the same class: the class is of the object's own size. WORDS: after the first two
struct SizeClass {
    char* cursor;
    char* limit;
    char* free;
};
// (p: the cell, still to be cleared)
#define TAKE_CELL \
    SizeClass* const c = reinterpret_cast<SizeClass*>(NEAR(J_P)); \
    if (unlikely(J_phases != 0)) \
        SLOW; \
    if (unlikely(J_to_step >= 0)) \
        SLOW; \
    char* const p = c->cursor; \
    if (unlikely(p == c->limit)) \
        SLOW; \
    c->cursor = p + HS(N); \
    const u64 at = reinterpret_cast<u64>(p); \
    reinterpret_cast<u64*>(p)[0] = HP(J_CLS)
#if defined(__aarch64__)
#define ZERO(at) *(at) = Pair{}
#else
#define ZERO(at) __asm__("movups %1, %0" : "=m"(*(at)) : "x"(Pair{}))
#endif
#define NEW_CELL(NAME, WORDS) \
    STENCIL(NAME) \
    { \
        TAKE_CELL; \
        reinterpret_cast<u64*>(p)[1] = HS(OFS); \
        for (int i = 1; i <= WORDS / 2; i++) \
            ZERO(reinterpret_cast<Pair*>(p + 16 * i)); \
        if (WORDS % 2 != 0) \
            reinterpret_cast<u64*>(p)[1 + WORDS] = 0; \
        t = static_cast<i64>(at); \
        REG(A).i = t; \
        NEXT; \
    }
// a tuple of the N registers from B on; J_IM2 its count and its type (VTuple)
#define NEW_TUPLE(NAME, N) \
    STENCIL(NAME) \
    { \
        TAKE_CELL; \
        reinterpret_cast<u64*>(p)[1] = H64(J_IM2); \
        for (int i = 0; i < N; i++) { \
            reinterpret_cast<u64*>(p)[2 + i] = (&REG(B))[i].u; \
            __asm__("" : : : "memory"); \
        } \
        t = static_cast<i64>(at); \
        REG(A).i = t; \
        NEXT; \
    }
using Pair = u64 __attribute__((vector_size(16)));
NEW_CELL(NEW_0, 0) NEW_CELL(NEW_1, 1) NEW_CELL(NEW_2, 2) NEW_CELL(NEW_3, 3) NEW_CELL(NEW_4, 4) NEW_CELL(NEW_5, 5) NEW_CELL(NEW_6, 6) NEW_CELL(NEW_7, 7)
NEW_CELL(NEW_8, 8)
NEW_TUPLE(TUPLE_1, 1) NEW_TUPLE(TUPLE_2, 2) NEW_TUPLE(TUPLE_3, 3) NEW_TUPLE(TUPLE_4, 4)
#endif

// -- objects and lists ----------------------------------------------------------------------------

AI W* fields(void* o)
{
    const char* const cls = *static_cast<const char* const*>(o);
    return reinterpret_cast<W*>(static_cast<char*>(o) + *reinterpret_cast<const u32*>(cls + HS(FIELD_OFFSET)) + HS(OFS));
}
#define P_M(x) REG(x).p
#define P_T(x) reinterpret_cast<void*>(t)
#define FIELD(B_) \
    STENCIL(GETF_##B_) { t = fields(P_##B_(B))->i; REG(A).i = t; NEXT; } \
    STENCIL(GETFF_##B_) { f = fields(P_##B_(B))->f; REG(A).f = f; NEXT; }
FIELD(M) FIELD(T)
// (the same, the fields' place in the object known when the code is made: J_OFS from the object)
#define FIELD_AT(B_) \
    STENCIL(GETFK_##B_) { t = *reinterpret_cast<i64*>(static_cast<char*>(P_##B_(B)) + HS(OFS)); REG(A).i = t; NEXT; } \
    STENCIL(GETFFK_##B_) { f = *reinterpret_cast<double*>(static_cast<char*>(P_##B_(B)) + HS(OFS)); REG(A).f = f; NEXT; }
FIELD_AT(M) FIELD_AT(T)
STENCIL(SETFK_M) { BARRIER; const i64 v = REG(C).i; *reinterpret_cast<i64*>(static_cast<char*>(REG(A).p) + HS(OFS)) = v; NEXT; }
STENCIL(SETFK_T) { BARRIER; *reinterpret_cast<i64*>(static_cast<char*>(REG(A).p) + HS(OFS)) = t; NEXT; }
STENCIL(SETFK_F) { *reinterpret_cast<double*>(static_cast<char*>(REG(A).p) + HS(OFS)) = f; NEXT; }
STENCIL(SETF_M) { BARRIER; const i64 v = REG(C).i; fields(REG(A).p)->i = v; NEXT; }
STENCIL(SETF_T) { BARRIER; fields(REG(A).p)->i = t; NEXT; }
STENCIL(SETF_F) { fields(REG(A).p)->f = f; NEXT; }
// a field that its class records the writes of (GETFC, SETFS): the cell holds the class and the word of the object
// with the field's bit J_P, which says that it is set. The rest (the class's default, an error, the first
// write) is KEEP's helper's, which fills the cell
AI bool is_set(const void* o)
{
    const u64 place = reinterpret_cast<const Cell*>(HP(J_CELL))->place[0];
    const u64* const w = static_cast<const u64*>(o);
    return ((*w ^ place) << 16) == 0 && (w[place >> 48] & H64(J_P)) != 0;
}
// what the cell holds of the object's class; 0: nothing
AI u64 any_place(const u64* o)
{
    const Cell* const cell = reinterpret_cast<const Cell*>(HP(J_CELL));
    const u64 k = *o;
    for (int i = 0; i < ways; i++) {
        const u64 place = cell->place[i];
        if (place == 0)
            break;
        if ((((k ^ place) & ~other_way) << 16) == 0)
            return place;
    }
    return 0;
}
#define FIELD_SET(B_) \
    STENCIL(GETFC_##B_) { void* const o = P_##B_(B); if (unlikely(!is_set(o))) SLOW; t = fields(o)->i; REG(A).i = t; NEXT; }
FIELD_SET(M) FIELD_SET(T)
STENCIL(SETFS)
{
    void* const o = REG(A).p;
    BARRIER;
    if (unlikely(!is_set(o)))
        SLOW;
    fields(o)->i = REG(C).i;
    t = REG(A).i;
    NEXT;
}
// ... of another class that the cell holds (what f holds stays: KEEP's)
STENCIL(GETFC_MORE)
{
    const u64* const o = static_cast<const u64*>(REG(B).p);
    const u64 place = any_place(o);
    if (unlikely(place == 0 || (o[place >> 48] & H64(J_P)) == 0))
        SLOW;
    t = fields(REG(B).p)->i;
    REG(A).i = t;
    NEXT;
}
STENCIL(SETFS_MORE)
{
    const u64* const o = static_cast<const u64*>(REG(A).p);
    BARRIER;
    const u64 place = any_place(o);
    if (unlikely(place == 0 || (o[place >> 48] & H64(J_P)) == 0))
        SLOW;
    fields(REG(A).p)->i = REG(C).i;
    t = REG(A).i;
    NEXT;
}

// an Any's word (vm.cpp, anyw)
constexpr u64 int_tag = 0xFFFFull << 48, float_offset = 1ull << 49;
AI bool both_int48(u64 b, u64 c) { return (b & c) >= int_tag; }
AI bool is_int48(u64 b) { return b >= int_tag; }
AI bool is_float(u64 b) { return b >= float_offset && b < int_tag; }
AI bool is_ref(u64 b) { return b > 7 && b < (1ull << 48); }
AI i64 high(u64 b) { return static_cast<i64>(b << 16); }        // the payload, 65536 times it
AI i64 payload(u64 b) { return static_cast<i64>(b << 16) >> 16; }
AI u64 int_word(i64 h) { return (static_cast<u64>(h) >> 16) | int_tag; }   // from high()'s form
AI double as_double(u64 b) { W w; w.u = b - float_offset; return w.f; }
AI u64 float_word(double d)
{
    if (unlikely(d != d))
        return 0x7ff8000000000000ull + float_offset;
    W w;
    w.f = d;
    return w.u + float_offset;
}
// Whether two of them are values of one kind, as a list notes those that go out of it (kinds.hpp); of two tuples, which are of one by their
// items, and of a large int and a small one no is no lie
AI bool same_kind(u64 a, u64 b)
{
    if (is_int48(a))
        return is_int48(b);
    if (a >= float_offset)
        return is_float(b);
    if (!is_ref(a) || !is_ref(b))
        return a == b || (a != 0 && b != 0 && a <= 7 && b <= 7);
    const u64 type = *reinterpret_cast<const u64*>(a);
    return type == *reinterpret_cast<const u64*>(b) && type != NEAR(J_tuple_type);
}

// an index's word into the elements' offset (its word is twice the index); false: leave
AI bool place(const L* l, i64 w, i64* at)
{
    if (unlikely(w & 1))
        return false;
    const i64 n = static_cast<i64>(l->size) * 2;
    if (unlikely(static_cast<u64>(w) >= static_cast<u64>(n))) {
        w += n;
        if (unlikely(static_cast<u64>(w) >= static_cast<u64>(n)))
            return false;
    }
    *at = w;
    return true;
}
// (a list from memory or t, an index from memory, t or a constant)
#define LISTGET(B_, C_, NAME, LOAD) LISTGET_IF(B_, C_, NAME, false, LOAD)
#define LISTGET_IF(B_, C_, NAME, REFUSED, LOAD) \
    STENCIL(NAME##_##B_##C_) \
    { \
        const L* const l = static_cast<const L*>(P_##B_(B)); \
        i64 at; \
        if (REFUSED || unlikely(!place(l, I_##C_(C), &at))) \
            EXIT; \
        const char* const d = static_cast<const char*>(l->data); \
        LOAD; \
        NEXT; \
    }
VARIANTS_BC(LISTGET, LGET, t = *reinterpret_cast<const i64*>(d + at * 4); REG(A).i = t)
VARIANTS_BC(LISTGET, LGETF, f = *reinterpret_cast<const double*>(d + at * 4); REG(A).f = f)
VARIANTS_BC(LISTGET, LGETB, t = i64{*reinterpret_cast<const std::uint8_t*>(d + (at >> 1))} * 2; REG(A).i = t)
// R[A][R[B]] = R[C] (the holes: list J_A, index J_B, value J_C)
// (LSETW, LAPPENDW: a list of Anys, which the interpreter refuses to change while typed code holds a copy of it)
#define ANY_CHANGE unlikely(reinterpret_cast<u64>(l->type) != NEAR(J_list_word_type))
// (one that typed code took has other words for its items, and in a program that holds the VM it may be the runtime's: the interpreter asks)
VARIANTS_BC(LISTGET_IF, LGETW, ANY_CHANGE, t = *reinterpret_cast<const i64*>(d + at * 4); REG(A).i = t)
#define LISTSET(NAME, INDEX, STORE) LISTSET_IF(NAME, false, INDEX, STORE)
// (... and which notes what kinds of values go out of it, kinds.hpp: here one of the same kind comes in its place)
#define LISTSET_WORD(NAME, INDEX, V, STORE) \
    LISTSET_IF(NAME, ANY_CHANGE, INDEX, if (unlikely(!same_kind(static_cast<u64>(*reinterpret_cast<i64*>(d + at * 4)), V))) EXIT; STORE)
#define LISTSET_IF(NAME, REFUSED, INDEX, STORE) \
    STENCIL(NAME) \
    { \
        const L* const l = static_cast<const L*>(REG(A).p); \
        i64 at; \
        if (REFUSED || unlikely(!place(l, INDEX, &at))) \
            EXIT; \
        char* const d = static_cast<char*>(l->data); \
        STORE; \
        NEXT; \
    }
LISTSET(LSET_MM, REG(B).i, BARRIER; *reinterpret_cast<i64*>(d + at * 4) = REG(C).i)
LISTSET(LSET_MT, REG(B).i, BARRIER; *reinterpret_cast<i64*>(d + at * 4) = t)
LISTSET(LSET_MF, REG(B).i, *reinterpret_cast<double*>(d + at * 4) = f)
LISTSET(LSET_TM, t, BARRIER; *reinterpret_cast<i64*>(d + at * 4) = REG(C).i)
LISTSET(LSET_TF, t, *reinterpret_cast<double*>(d + at * 4) = f)
LISTSET(LSETB_MM, REG(B).i, *reinterpret_cast<std::uint8_t*>(d + (at >> 1)) = REG(C).i != 0)
LISTSET(LSETB_TM, t, *reinterpret_cast<std::uint8_t*>(d + (at >> 1)) = REG(C).i != 0)
LISTSET(LSETB_MT, REG(B).i, *reinterpret_cast<std::uint8_t*>(d + (at >> 1)) = t != 0)
LISTSET_WORD(LSETW_MM, REG(B).i, REG(C).u, BARRIER; *reinterpret_cast<i64*>(d + at * 4) = REG(C).i)
LISTSET_WORD(LSETW_MT, REG(B).i, static_cast<u64>(t), BARRIER; *reinterpret_cast<i64*>(d + at * 4) = t)
LISTSET_WORD(LSETW_MF, REG(B).i, float_offset, *reinterpret_cast<double*>(d + at * 4) = f)
LISTSET_WORD(LSETW_TM, t, REG(C).u, BARRIER; *reinterpret_cast<i64*>(d + at * 4) = REG(C).i)
LISTSET_WORD(LSETW_TF, t, float_offset, *reinterpret_cast<double*>(d + at * 4) = f)
#define LISTAPPEND(NAME, STORE) LISTAPPEND_IF(NAME, false, STORE)
#define LISTAPPEND_IF(NAME, REFUSED, STORE) \
    STENCIL(NAME) \
    { \
        L* const l = static_cast<L*>(REG(A).p); \
        const std::size_t n = l->size; \
        if (REFUSED || unlikely(n == l->capacity)) \
            SLOW; \
        char* const d = static_cast<char*>(l->data); \
        STORE; \
        l->size = n + 1; \
        NEXT; \
    }
LISTAPPEND(LAPPEND_M, BARRIER; reinterpret_cast<i64*>(d)[n] = REG(B).i)
LISTAPPEND(LAPPEND_T, BARRIER; reinterpret_cast<i64*>(d)[n] = t)
LISTAPPEND(LAPPEND_F, reinterpret_cast<double*>(d)[n] = f)
LISTAPPEND(LAPPENDB_M, d[n] = REG(B).i != 0)
LISTAPPEND_IF(LAPPENDW_M, ANY_CHANGE, BARRIER; reinterpret_cast<i64*>(d)[n] = REG(B).i)
LISTAPPEND_IF(LAPPENDW_T, ANY_CHANGE, BARRIER; reinterpret_cast<i64*>(d)[n] = t)
LISTAPPEND_IF(LAPPENDW_F, ANY_CHANGE, reinterpret_cast<double*>(d)[n] = f)
// A list of fixed-width items, whose kind the instruction names: the object's type is asked as well. What the stencil does not
// take (another kind, an index out of range, a list that grows) is the helper's
#define OTHER_KIND unlikely(reinterpret_cast<u64>(l->type) != HP(J_P))
#define NARROW_GET(NAME, T, AT, ...) \
    STENCIL(NAME) \
    { \
        const L* const l = static_cast<const L*>(REG(B).p); \
        i64 at; \
        if (OTHER_KIND || unlikely(!place(l, REG(C).i, &at))) \
            SLOW; \
        const T v = *reinterpret_cast<const T*>(static_cast<const char*>(l->data) + (AT)); \
        __VA_ARGS__; \
        NEXT; \
    }
#define NARROW_INT t = static_cast<i64>(v) * 2; REG(A).i = t
NARROW_GET(LGET_I8, signed char, at >> 1, NARROW_INT) NARROW_GET(LGET_U8, unsigned char, at >> 1, NARROW_INT)
NARROW_GET(LGET_I16, short, at, NARROW_INT) NARROW_GET(LGET_U16, unsigned short, at, NARROW_INT)
NARROW_GET(LGET_I32, int, at * 2, NARROW_INT) NARROW_GET(LGET_U32, unsigned, at * 2, NARROW_INT)
NARROW_GET(LGET_F32, float, at * 2, f = static_cast<double>(v); REG(A).f = f)
#define NARROW_SET(NAME, T, AT, V) \
    STENCIL(NAME) \
    { \
        const L* const l = static_cast<const L*>(REG(A).p); \
        i64 at; \
        if (OTHER_KIND || unlikely(!place(l, REG(B).i, &at))) \
            SLOW; \
        *reinterpret_cast<T*>(static_cast<char*>(l->data) + (AT)) = static_cast<T>(V); \
        NEXT; \
    }
NARROW_SET(LSET_8, unsigned char, at >> 1, REG(C).i >> 1) NARROW_SET(LSET_16, unsigned short, at, REG(C).i >> 1)
NARROW_SET(LSET_32, unsigned, at * 2, REG(C).i >> 1) NARROW_SET(LSET_F32, float, at * 2, REG(C).f)
LISTAPPEND_IF(LAPPEND_8, OTHER_KIND, reinterpret_cast<unsigned char*>(d)[n] = static_cast<unsigned char>(REG(B).i >> 1))
LISTAPPEND_IF(LAPPEND_16, OTHER_KIND, reinterpret_cast<unsigned short*>(d)[n] = static_cast<unsigned short>(REG(B).i >> 1))
LISTAPPEND_IF(LAPPEND_32, OTHER_KIND, reinterpret_cast<unsigned*>(d)[n] = static_cast<unsigned>(REG(B).i >> 1))
LISTAPPEND_IF(LAPPEND_F32, OTHER_KIND, reinterpret_cast<float*>(d)[n] = static_cast<float>(REG(B).f))
// (none here: perhaps a list of Anys whose items typed code has, which the interpreter knows)
STENCIL(LLEN_M) { const i64 n = static_cast<i64>(static_cast<const L*>(REG(B).p)->size); if (unlikely(n == 0)) EXIT; t = n * 2; REG(A).i = t; NEXT; }
STENCIL(LLEN_T) { const i64 n = static_cast<i64>(reinterpret_cast<const L*>(t)->size); if (unlikely(n == 0)) EXIT; t = n * 2; REG(A).i = t; NEXT; }

// -- dynamic code: Anys (vm.cpp, anyw) --------------------------------------------------------------

// a float, or an int as a double (exact); false for anything else
AI bool number(u64 b, double* out)
{
    if (likely(is_float(b))) {
        *out = as_double(b);
        return true;
    }
    if (is_int48(b)) {
        *out = to_double(payload(b));
        return true;
    }
    return false;
}
#define U_M(x) REG(x).u
#define U_T(x) static_cast<u64>(t)
// (C a constant: K an int's word, F a float's value; else in a register)
#define DYN2_ANY(B_, C_, NAME, INT, FLOAT) \
    STENCIL(NAME##_##B_##C_) \
    { \
        const u64 b = U_##B_(B), c = U_##C_(C); \
        u64 r; \
        if (likely(both_int48(b, c))) { \
            const i64 x = high(b), y = high(c); \
            INT; \
        } else { \
            double x, y; \
            if (unlikely(!number(b, &x) || !number(c, &y))) \
                SLOW; \
            FLOAT; \
        } \
        t = static_cast<i64>(r); \
        REG(A).u = r; \
        NEXT; \
    }
#define DYN2_K(B_, NAME, INT, FLOAT) \
    STENCIL(NAME##_##B_##K) \
    { \
        const u64 b = U_##B_(B); \
        u64 r; \
        const i64 y = static_cast<i64>(H64(J_P)); \
        if (likely(is_int48(b))) { \
            const i64 x = high(b); \
            INT; \
        } else { \
            const i64 k = y; \
            double x; \
            if (unlikely(!is_float(b))) \
                SLOW; \
            x = as_double(b); \
            { const double y = to_double(k >> 16); FLOAT; } \
        } \
        t = static_cast<i64>(r); \
        REG(A).u = r; \
        NEXT; \
    }
#define DYN2_F(B_, NAME, FLOAT) \
    STENCIL(NAME##_##B_##F) \
    { \
        const u64 b = U_##B_(B); \
        u64 r; \
        double x; \
        W k; \
        k.u = H64(J_P); \
        const double y = k.f; \
        if (unlikely(!number(b, &x))) \
            SLOW; \
        FLOAT; \
        t = static_cast<i64>(r); \
        REG(A).u = r; \
        NEXT; \
    }
#define DYN2(NAME, INT, FLOAT) \
    DYN2_ANY(M, M, NAME, INT, FLOAT) DYN2_ANY(M, T, NAME, INT, FLOAT) DYN2_ANY(T, M, NAME, INT, FLOAT) DYN2_ANY(T, T, NAME, INT, FLOAT) \
    DYN2_K(M, NAME, INT, FLOAT) DYN2_K(T, NAME, INT, FLOAT) DYN2_F(M, NAME, FLOAT) DYN2_F(T, NAME, FLOAT)
DYN2(DADD, i64 s; if (unlikely(__builtin_add_overflow(x, y, &s))) SLOW; r = int_word(s), r = float_word(x + y))
DYN2(DSUB, i64 s; if (unlikely(__builtin_sub_overflow(x, y, &s))) SLOW; r = int_word(s), r = float_word(x - y))
DYN2(DMUL, i64 s; if (unlikely(__builtin_mul_overflow(x >> 16, y, &s))) SLOW; r = int_word(s), r = float_word(x * y))
DYN2(DTRUEDIV, if (unlikely(y == 0)) SLOW; r = float_word(to_double(x >> 16) / to_double(y >> 16)),
     if (unlikely(y == 0.0)) SLOW; r = float_word(x / y))
#define DDIVIDE(WHAT) \
    if (unlikely(x < 0 || y <= 0)) SLOW; \
    const u64 p = static_cast<u64>(x) >> 16; const u64 q = static_cast<u64>(y) >> 16; \
    if (likely(((p | q) >> 32) == 0)) r = int_tag | (static_cast<u32>(p) WHAT static_cast<u32>(q)); \
    else r = int_tag | (p WHAT q)
DYN2(DMOD, DDIVIDE(%), (void)x; (void)y; SLOW)
DYN2(DFLOORDIV, DDIVIDE(/), (void)x; (void)y; SLOW)
// an Any's int by a constant from 2 on (J_KI, and J_P as over_const's)
#define DBY_CONST(B_) \
    STENCIL(DMOD_C_##B_) { const u64 b = U_##B_(B), x = b & 0xffffffffffff; if (unlikely(!is_int48(b) || (x >> 47) != 0)) SLOW; t = static_cast<i64>(int_tag | (x - over_const(x, H(KI)) * H(KI))); REG(A).i = t; NEXT; } \
    STENCIL(DFLOORDIV_C_##B_) { const u64 b = U_##B_(B), x = b & 0xffffffffffff; if (unlikely(!is_int48(b) || (x >> 47) != 0)) SLOW; t = static_cast<i64>(int_tag | over_const(x, H(KI))); REG(A).i = t; NEXT; }
DBY_CONST(M) DBY_CONST(T)
// == and != of what is no number: 1 or 0 for None and the bools, None beside a number, objects of the class the cell holds
// (one whose == is `is`: h_dyn) and None, and strs, but for long ones that begin alike; -1: h_dyn's
AI int same_value(u64 b, u64 c)
{
    if (b <= 7 && b == c)
        return 1;
    if ((b == 0 && c > 5 && !is_ref(c)) || (c == 0 && b > 5 && !is_ref(b)))
        return 0;
    if ((b != 0 && !is_ref(b)) || (c != 0 && !is_ref(c)))
        return -1;
    const u64 place = reinterpret_cast<const Cell*>(HP(J_CELL))->place[0];
    const u64 k = b == 0 ? place : *reinterpret_cast<const u64*>(b), l = c == 0 ? place : *reinterpret_cast<const u64*>(c);
    if (k == place && l == place)
        return b == c;
    if (b == 0 || c == 0 || k != l || k != NEAR(J_str_type))
        return -1;
    if (b == c)
        return 1;
    // (a str's word of its size has two flags above it, and its text is the fourth word on, with room for a whole word: StrObject)
    const u64 size = reinterpret_cast<const u64*>(b)[1] << 2;
    if (size != reinterpret_cast<const u64*>(c)[1] << 2)
        return 0;
    const u64 differ = reinterpret_cast<const u64*>(b)[3] ^ reinterpret_cast<const u64*>(c)[3];
    if (size > 8 * 4)
        return differ != 0 ? 0 : -1;
    return size == 0 || differ << (64 - size * 2) == 0;
}
// objects of classes that the cell holds, all of whose == is `is`, and None
#define SAME(NAME, IS) \
    STENCIL(NAME) \
    { \
        const u64 b = REG(B).u, c = REG(C).u; \
        if (unlikely((b != 0 && (!is_ref(b) || any_place(reinterpret_cast<const u64*>(b)) == 0)) \
                     || (c != 0 && (!is_ref(c) || any_place(reinterpret_cast<const u64*>(c)) == 0)))) \
            SLOW; \
        t = i64{(b == c) == IS} << 1; \
        REG(A).i = t; \
        NEXT; \
    }
SAME(EQ_MORE, true) SAME(NE_MORE, false)
// == and != of typed objects: of the cell's first class, or None; else EQ_MORE's
#define SAME_FIRST(NAME, IS) \
    STENCIL(NAME) \
    { \
        const u64 b = REG(B).u, c = REG(C).u; \
        const u64 place = reinterpret_cast<const Cell*>(HP(J_CELL))->place[0]; \
        if (unlikely((b != 0 && *reinterpret_cast<const u64*>(b) != place) || (c != 0 && *reinterpret_cast<const u64*>(c) != place))) \
            SLOW; \
        t = i64{(b == c) == IS} << 1; \
        REG(A).i = t; \
        NEXT; \
    }
SAME_FIRST(EQT_SAME, true) SAME_FIRST(NET_SAME, false)
#define EQUAL_ANY(B_, C_, NAME, IS) \
    STENCIL(NAME##_##B_##C_) \
    { \
        const u64 b = U_##B_(B), c = U_##C_(C); \
        u64 r; \
        double x, y; \
        if (likely(both_int48(b, c))) { \
            r = u64{(high(b) == high(c)) == IS} << 1; \
        } else if (likely(number(b, &x) && number(c, &y))) { \
            r = u64{(x == y) == IS} << 1; \
        } else { \
            const int e = same_value(b, c); \
            if (e < 0) \
                SLOW; \
            r = u64{(e != 0) == IS} << 1; \
        } \
        t = static_cast<i64>(r); \
        REG(A).u = r; \
        NEXT; \
    }
#define EQUAL(NAME, IS, INT, FLOAT) \
    EQUAL_ANY(M, M, NAME, IS) EQUAL_ANY(M, T, NAME, IS) EQUAL_ANY(T, M, NAME, IS) EQUAL_ANY(T, T, NAME, IS) \
    DYN2_K(M, NAME, INT, FLOAT) DYN2_K(T, NAME, INT, FLOAT) DYN2_F(M, NAME, FLOAT) DYN2_F(T, NAME, FLOAT)
EQUAL(DEQ, true, r = u64{x == y} << 1, r = u64{x == y} << 1)
EQUAL(DNE, false, r = u64{x != y} << 1, r = u64{x != y} << 1)
DYN2(DLT, r = u64{x < y} << 1, r = u64{x < y} << 1)
DYN2(DLE, r = u64{x <= y} << 1, r = u64{x <= y} << 1)
DYN2(DGT, r = u64{x > y} << 1, r = u64{x > y} << 1)
DYN2(DGE, r = u64{x >= y} << 1, r = u64{x >= y} << 1)
// (of two ints alone; high()'s form has 16 zero bits below)
DYN2(DAND, r = int_word(x & y), (void)x; (void)y; SLOW)
DYN2(DOR, r = int_word(x | y), (void)x; (void)y; SLOW)
DYN2(DXOR, r = int_word(x ^ y), (void)x; (void)y; SLOW)
DYN2(DSHR, const u64 n = static_cast<u64>(y) >> 16; if (unlikely(n > 47)) SLOW; r = static_cast<u64>((x >> 16) >> n) | int_tag, (void)x; (void)y; SLOW)
DYN2(DSHL, const u64 n = static_cast<u64>(y) >> 16; if (unlikely(n > 47)) SLOW; const i64 s = static_cast<i64>(static_cast<u64>(x) << n);
     if (unlikely((s >> n) != x)) SLOW; r = int_word(s), (void)x; (void)y; SLOW)
STENCIL(DTRUTH)
{
    const u64 b = REG(B).u;
    if (is_int48(b))
        t = i64{(b << 16) != 0} << 1;
    else if (likely(b <= 7))
        t = i64{b == 7} << 1;
    else
        SLOW;
    REG(A).i = t;
    NEXT;
}

STENCIL(DNEG)
{
    const u64 b = REG(B).u;
    u64 r;
    if (is_int48(b)) {
        i64 s;
        if (unlikely(__builtin_sub_overflow(i64{0}, high(b), &s)))
            SLOW;
        r = int_word(s);
    } else if (likely(is_float(b))) {
        r = float_word(-as_double(b));
    } else {
        SLOW;
    }
    t = static_cast<i64>(r);
    REG(A).u = r;
    NEXT;
}
// int(x) of an int, a bool and a float below 2 ** 46: a typed int
STENCIL(DINT)
{
    const u64 b = REG(B).u;
    if (likely(is_int48(b))) {
        t = payload(b) * 2;
    } else if (is_float(b)) {
        const double x = as_double(b);
        if (unlikely(!(x < 0x1p46 && x > -0x1p46)))
            SLOW;
        t = static_cast<i64>(x) * 2;
    } else if (likely(b == 6 || b == 7)) {
        t = i64{b == 7} * 2;
    } else {
        SLOW;
    }
    REG(A).i = t;
    NEXT;
}
// len(x) of a list of Anys or of a TakenAs
#define DLEN(B_) \
    STENCIL(DLEN_##B_) \
    { \
        const u64 b = U_##B_(B); \
        if (unlikely(!is_ref(b))) \
            SLOW; \
        const L* const l = reinterpret_cast<const L*>(b); \
        if (likely(reinterpret_cast<u64>(l->type) == NEAR(J_list_word_type))) { \
            t = static_cast<i64>(l->size) * 2; \
        } else { \
            if (reinterpret_cast<u64>(l->type) != NEAR(J_taken_ints) && reinterpret_cast<u64>(l->type) != NEAR(J_taken_floats) && reinterpret_cast<u64>(l->type) != NEAR(J_taken_refs)) \
                SLOW; \
            t = static_cast<i64>(l->size) * 2; \
            if (unlikely(t == 0))   /* (the list that it refers to has them, perhaps) */ \
                SLOW; \
        } \
        REG(A).i = t; \
        NEXT; \
    }
DLEN(M) DLEN(T)

// a is b: the same object, None and the bools; two objects and numbers are KEEP's (a big int, a str of one character and () are
// the same by value), but for objects of classes that the cell holds (EQ_MORE)
#define DIS(NAME, SAME) \
    STENCIL(NAME) \
    { \
        const u64 b = REG(B).u, c = REG(C).u; \
        const bool same = b == c && b < (1ull << 48); \
        if (unlikely(!same && b > 7 && c > 7)) \
            SLOW; \
        t = i64{same == SAME} << 1; \
        REG(A).i = t; \
        NEXT; \
    }
DIS(DIS, true) DIS(DISNOT, false)
// an index of a range() that is one already; else by KEEP's helper
STENCIL(DINDEX)
{
    const i64 b = REG(B).i;
    if (unlikely(!is_int48(static_cast<u64>(b))))
        SLOW;
    t = b;
    REG(A).i = t;
    NEXT;
}
// a read of a local that may have no value yet (UNBOUND, dynamic.inc): KEEP's helper raises
STENCIL(BOUND)
{
    const i64 b = REG(B).i;
    if (unlikely(b == 4))
        SLOW;
    t = b;
    REG(A).i = t;
    NEXT;
}

// x[i] and x[i] = v of a list of Anys, i an int within its bounds
AI L* any_list(u64 b, u64 i, i64* at)
{
    if (unlikely(!is_ref(b) || !is_int48(i)))
        return nullptr;
    L* const l = reinterpret_cast<L*>(b);
    if (unlikely(reinterpret_cast<u64>(l->type) != NEAR(J_list_word_type)))
        return nullptr;
    i64 k = payload(i);
    const i64 n = static_cast<i64>(l->size);
    if (unlikely(k < 0))
        k += n;
    if (unlikely(static_cast<u64>(k) >= static_cast<u64>(n)))
        return nullptr;
    *at = k;
    return l;
}
// ... of a bytes or a bytearray: where the item is, or null
AI unsigned char* any_byte(u64 b, u64 i, bool changes)
{
    if (!is_ref(b) || !is_int48(i))
        return nullptr;
    const u64 type = *reinterpret_cast<const u64*>(b);
    unsigned char* data;
    i64 n;
    if (type == NEAR(J_bytearray_type)) {
        L* const l = reinterpret_cast<L*>(b);
        data = static_cast<unsigned char*>(l->data);
        n = static_cast<i64>(l->size);
    } else if (!changes && type == NEAR(J_bytes_type)) {
        n = reinterpret_cast<const i64*>(b)[1];
        data = reinterpret_cast<unsigned char*>(b) + bytes_head;
    } else {
        return nullptr;
    }
    i64 k = payload(i);
    if (unlikely(k < 0))
        k += n;
    return static_cast<u64>(k) < static_cast<u64>(n) ? data + k : nullptr;
}
// ... of a tuple (its fields J_OFS from the object)
AI const W* tuple_item(u64 b, u64 i)
{
    if (!is_ref(b) || !is_int48(i) || *reinterpret_cast<const u64*>(b) != NEAR(J_tuple_type))
        return nullptr;
    const i64 n = static_cast<i64>(reinterpret_cast<const TupleHead*>(b)->n);
    i64 k = payload(i);
    if (unlikely(k < 0))
        k += n;
    return static_cast<u64>(k) < static_cast<u64>(n) ? reinterpret_cast<const W*>(b + HS(OFS)) + k : nullptr;
}
#define DGETITEM(B_, C_) \
    STENCIL(DGETITEM_##B_##C_) \
    { \
        i64 at; \
        const u64 b = U_##B_(B), i = U_##C_(C); \
        const L* const l = any_list(b, i, &at); \
        if (likely(l != nullptr)) { \
            t = static_cast<const i64*>(l->data)[at]; \
        } else { \
            if (const W* const w = tuple_item(b, i); w != nullptr) { \
                t = w->i; \
            } else { \
                const unsigned char* const c = any_byte(b, i, false); \
                if (c == nullptr) \
                    SLOW; \
                t = static_cast<i64>(int_tag | *c); \
            } \
        } \
        REG(A).i = t; \
        NEXT; \
    }
DGETITEM(M, M) DGETITEM(M, T) DGETITEM(T, M)
// (a window: the list R[B], the index R[B+1], the value R[B+2])
STENCIL(DSETITEM)
{
    const W* const x = &REG(B);
    i64 at;
    const L* const l = any_list(x[0].u, x[1].u, &at);
    if (unlikely(l == nullptr)) {
        unsigned char* const c = x[2].u - int_tag <= 255 ? any_byte(x[0].u, x[1].u, true) : nullptr;
        if (c == nullptr)
            SLOW;
        *c = static_cast<unsigned char>(x[2].u);
        t = 0;
        REG(A).i = 0;
        NEXT;
    }
    if (unlikely(!same_kind(static_cast<u64*>(l->data)[at], x[2].u)))
        SLOW;
    BARRIER;
    static_cast<u64*>(l->data)[at] = x[2].u;
    t = 0;
    REG(A).i = 0;
    NEXT;
}
// A TakenAs (vm.cpp) has its items itself, ints, floats or strs, as a typed list has them. Where it has none, or too few for the index, the
// runtime looks whether the list that it refers to has them
constexpr u32 taken_none = 0, taken_int = 1, taken_float = 2, taken_ref = 3;
AI u32 taken_kind(const L* l)
{
    const u64 type = reinterpret_cast<u64>(l->type);
    return type == NEAR(J_taken_ints) ? taken_int : type == NEAR(J_taken_floats) ? taken_float : type == NEAR(J_taken_refs) ? taken_ref : taken_none;
}
// (an item as an Any's word; 0: the next stencil's)
AI u64 taken_item(const L* l, i64 at, u32 kind)
{
    const W x = static_cast<const W*>(l->data)[at];
    if (kind == taken_int) {
        i64 h;
        return likely((x.i & 1) == 0 && !__builtin_mul_overflow(x.i, i64{1} << 15, &h)) ? int_word(h) : 0;
    }
    return kind == taken_float ? float_word(x.f) : x.u;
}
AI bool place_in(const L* l, i64 k, i64* at)
{
    if (unlikely(k < 0))
        k += static_cast<i64>(l->size);
    *at = k;
    return likely(static_cast<u64>(k) < static_cast<u64>(l->size));
}
// DGETITEM's and DSETITEM's second stencils, in the cold code
STENCIL(TAKEN_GET)
{
    const u64 b = REG(B).u, i = REG(C).u;
    if (!is_ref(b) || !is_int48(i))
        SLOW;
    const L* const l = reinterpret_cast<const L*>(b);
    const u32 kind = taken_kind(l);
    i64 at;
    if (kind == taken_none || !place_in(l, payload(i), &at))
        SLOW;
    const u64 v = taken_item(l, at, kind);
    if (unlikely(v == 0))
        SLOW;
    t = static_cast<i64>(v);
    REG(A).i = t;
    NEXT;
}
STENCIL(TAKEN_SET)
{
    const W* const x = &REG(B);
    if (!is_ref(x[0].u) || !is_int48(x[1].u))
        SLOW;
    const L* const l = reinterpret_cast<const L*>(x[0].u);
    const u32 kind = taken_kind(l);
    i64 at;
    if (kind == taken_none || !place_in(l, payload(x[1].u), &at))
        SLOW;
    W* const to = static_cast<W*>(l->data) + at;
    if (kind == taken_int && likely(is_int48(x[2].u)))
        to->i = payload(x[2].u) * 2;
    else if (kind == taken_float && likely(is_float(x[2].u)))
        to->f = as_double(x[2].u);
    else
        SLOW;
    t = 0;
    REG(A).i = 0;
    NEXT;
}
// RESUME of a for loop, by an iterator that dynamic code made of a value it does not know: over a list of Anys or a TakenAs the step is here
// (its length and its items as they are now, as CPython's); the last step and every other iterator are RESUME's
STENCIL(RESUME_FOR)
{
    const u64 o = REG(B).u;
    Walk* const w = reinterpret_cast<Walk*>(o);
    if (likely(w->type == reinterpret_cast<const void*>(NEAR(J_dyniter_type)) && w->kind == walks_sequence && !w->back)) {
        const L* const l = static_cast<const L*>(w->src.p);
        const i64 at = w->index;
        if (likely(l->type == reinterpret_cast<const void*>(NEAR(J_list_word_type)))) {
            if (unlikely(static_cast<u64>(at) >= static_cast<u64>(l->size)))
                SLOW;
            t = static_cast<const i64*>(l->data)[at];
        } else {
            const u32 kind = taken_kind(l);
            if (kind == taken_none || unlikely(static_cast<u64>(at) >= static_cast<u64>(l->size)))
                SLOW;
            const u64 v = taken_item(l, at, kind);
            if (unlikely(v == 0))
                SLOW;
            t = static_cast<i64>(v);
        }
        w->index = at + 1;
        REG(A).i = t;
        reinterpret_cast<W*>(reinterpret_cast<char*>(R) + H(A) + 8)->i = 0;
        NEXT;
    }
    SLOW;
}
// x[i] of an Any x, i an int that typed code has and the item one that it takes as an int or a float (LGETV), where x is a TakenAs of those or a
// list of Anys and the item is one; all else is the helper's
#define ITEM_OF(THE, TAKEN, IS, RAW, GIVE) \
    { \
        const u64 b = THE; \
        const i64 i = REG(C).i; \
        if (unlikely(!is_ref(b) || (i & 1) != 0)) \
            SLOW; \
        const L* const l = reinterpret_cast<const L*>(b); \
        const u64 type = reinterpret_cast<u64>(l->type); \
        i64 at; \
        W x; \
        if (type == NEAR(TAKEN)) { \
            if (unlikely(!place_in(l, i >> 1, &at))) \
                SLOW; \
            x = static_cast<const W*>(l->data)[at]; \
        } else { \
            if (type != NEAR(J_list_word_type) || !place_in(l, i >> 1, &at)) \
                SLOW; \
            const u64 v = static_cast<const u64*>(l->data)[at]; \
            if (unlikely(!IS(v))) \
                SLOW; \
            RAW; \
        } \
        GIVE; \
        NEXT; \
    }
#define ITEM(B_) \
    STENCIL(ITEM_INT_##B_) ITEM_OF(U_##B_(B), J_taken_ints, is_int48, x.i = payload(v) * 2, t = x.i; REG(A).i = t) \
    STENCIL(ITEM_FLOAT_##B_) ITEM_OF(U_##B_(B), J_taken_floats, is_float, x.f = as_double(v), f = x.f; REG(A).f = f)
ITEM(M) ITEM(T)
// ... as an `int | None`: an Any's word, of a list of ints made here
#define ITEM_NUM(B_) \
    STENCIL(ITEM_NUM_##B_) \
    { \
        const u64 b = U_##B_(B); \
        const i64 i = REG(C).i; \
        if (unlikely(!is_ref(b) || (i & 1) != 0)) \
            SLOW; \
        const L* const l = reinterpret_cast<const L*>(b); \
        const u64 type = reinterpret_cast<u64>(l->type); \
        i64 at; \
        u64 v; \
        if (type == NEAR(J_taken_ints)) { \
            if (unlikely(!place_in(l, i >> 1, &at))) \
                SLOW; \
            const i64 x = static_cast<const W*>(l->data)[at].i; \
            i64 h; \
            if (unlikely((x & 1) != 0 || __builtin_mul_overflow(x, i64{1} << 15, &h))) \
                SLOW; \
            v = int_word(h); \
        } else { \
            if (type != NEAR(J_list_word_type) || !place_in(l, i >> 1, &at)) \
                SLOW; \
            v = static_cast<const u64*>(l->data)[at]; \
            if (unlikely(!is_int48(v) && v != 0)) \
                SLOW; \
        } \
        t = static_cast<i64>(v); \
        REG(A).i = t; \
        NEXT; \
    }
ITEM_NUM(M) ITEM_NUM(T)
// ... and x[i] = v (LSETV: the list R[A], the index R[B], the value R[C], an int or a float)
#define ITEM_SET_OF(THE, TAKEN, RAW, WORD) \
    { \
        const u64 b = THE; \
        const i64 i = REG(B).i; \
        if (unlikely(!is_ref(b) || (i & 1) != 0)) \
            SLOW; \
        const L* const l = reinterpret_cast<const L*>(b); \
        const u64 type = reinterpret_cast<u64>(l->type); \
        i64 at; \
        if (unlikely(!place_in(l, i >> 1, &at))) \
            SLOW; \
        W* const to = static_cast<W*>(l->data) + at; \
        if (type == NEAR(TAKEN)) { \
            RAW; \
        } else { \
            if (type != NEAR(J_list_word_type)) \
                SLOW; \
            const u64 was = to->u; \
            W now; \
            WORD; \
            if (unlikely(!same_kind(was, now.u))) \
                SLOW; \
            *to = now; \
        } \
        NEXT; \
    }
#define ITEM_SET(B_) \
    STENCIL(ITEM_SET_INT_##B_) ITEM_SET_OF(U_##B_(A), J_taken_ints, const i64 v = REG(C).i; if (unlikely((v & 1) != 0)) SLOW; to->i = v, \
                                           const i64 v = REG(C).i; i64 h; if (unlikely((v & 1) != 0 || __builtin_mul_overflow(v, i64{1} << 15, &h))) SLOW; now.u = int_word(h)) \
    STENCIL(ITEM_SET_FLOAT_##B_) ITEM_SET_OF(U_##B_(A), J_taken_floats, to->f = REG(C).f, now.u = float_word(REG(C).f))
ITEM_SET(M) ITEM_SET(T)
// xs.append(v) of a list of Anys with room (a window: the list, the value)
STENCIL(DAPPEND)
{
    const W* const x = &REG(B);
    if (unlikely(!is_ref(x[0].u)))
        SLOW;
    L* const l = static_cast<L*>(x[0].p);
    const std::size_t n = l->size;
    if (unlikely(reinterpret_cast<u64>(l->type) != NEAR(J_list_word_type))) {
        const u32 kind = taken_kind(l);
        if (kind == taken_none || unlikely(n == l->capacity))
            SLOW;
        W* const to = static_cast<W*>(l->data) + n;
        const u64 v = x[1].u;
        if (kind == taken_int && likely(is_int48(v)))
            to->i = payload(v) * 2;
        else if (kind == taken_float && likely(is_float(v)))
            to->f = as_double(v);
        else
            SLOW;
        l->size = n + 1;
        t = 0;
        REG(A).i = 0;
        NEXT;
    }
    if (unlikely(n == l->capacity))
        SLOW;
    BARRIER;
    static_cast<u64*>(l->data)[n] = x[1].u;
    l->size = n + 1;
    t = 0;
    REG(A).i = 0;
    NEXT;
}
// xs.pop() of a list of Anys or a TakenAs (an item that is None is the general way's)
STENCIL(DPOP)
{
    const u64 b = REG(B).u;
    if (unlikely(!is_ref(b)))
        SLOW;
    L* const l = reinterpret_cast<L*>(b);
    const u32 kind = reinterpret_cast<u64>(l->type) == NEAR(J_list_word_type) ? taken_ref : taken_kind(l);
    const std::size_t n = l->size;
    if (unlikely(kind == taken_none || n < 2))   // (the last one: its kind is noted)
        SLOW;
    BARRIER;
    const u64 v = taken_item(l, static_cast<i64>(n - 1), kind);
    if (unlikely(v == 0 || (kind == taken_ref && !same_kind(v, static_cast<const u64*>(l->data)[n - 2]))))
        SLOW;
    l->size = n - 1;
    t = static_cast<i64>(v);
    REG(A).i = t;
    NEXT;
}
// s.add(v) of a set and d.get(k) of a dict (its type J_P), by the VM's function; a class's own is FILL's
STENCIL(DSETADD)
{
    const u64 b = REG(B).u;
    if (unlikely(!is_ref(b) || *reinterpret_cast<const u64*>(b) != HP(J_P)))
        SLOW;
    const u32* const ip = reinterpret_cast<const u32*>(HP(J_IP));
    fr->ip = ip;
    if (unlikely(J_helper(R, static_cast<u32>(HP(J_INS)), reinterpret_cast<const void*>(HP(J_IM)), ip, nullptr) != 0))
        return HP(J_RAISED);
    FORGET();
    t = REG(A).i;
    NEXT;
}
// b[i] and b[i] = v of typed code, of a bytes or a bytearray (the natives b.get and b.set: the window R[A], the result in
// its place); what is out of range is the native's
AI unsigned char* typed_byte(u64 b, i64 w, bool changes)
{
    const u64 type = *reinterpret_cast<const u64*>(b);
    unsigned char* data;
    u64 n;
    if (type == NEAR(J_bytearray_type)) {
        L* const l = reinterpret_cast<L*>(b);
        data = static_cast<unsigned char*>(l->data);
        n = l->size;
    } else if (!changes && likely(type == NEAR(J_bytes_type))) {
        n = reinterpret_cast<const u64*>(b)[1];
        data = reinterpret_cast<unsigned char*>(b) + bytes_head;
    } else {
        return nullptr;
    }
    if (unlikely((w & 1) != 0))
        return nullptr;
    i64 k = w >> 1;
    if (unlikely(k < 0))
        k += static_cast<i64>(n);
    return likely(static_cast<u64>(k) < n) ? data + k : nullptr;
}
STENCIL(BGET)
{
    const W* const x = &REG(A);
    const unsigned char* const c = typed_byte(x[0].u, x[1].i, false);
    if (unlikely(c == nullptr))
        SLOW;
    t = i64{*c} * 2;
    REG(A).i = t;
    NEXT;
}
STENCIL(BSET)
{
    const W* const x = &REG(A);
    unsigned char* const c = (x[2].u & ~u64{510}) == 0 ? typed_byte(x[0].u, x[1].i, true) : nullptr;
    if (unlikely(c == nullptr))
        SLOW;
    *c = static_cast<unsigned char>(x[2].u >> 1);
    t = 0;
    REG(A).i = 0;
    NEXT;
}
// o.name and o.name = v of an object of the first class the instruction's cell holds, a field of type
// Any; else of another (ATTR_MORE, SETATTR_MORE); else the helper, which fills the cell
AI bool same_class(u64 object, u64 place) { return ((*reinterpret_cast<const u64*>(object) ^ place) << 16) == 0; }
#define DGETATTR(B_) \
    STENCIL(DGETATTR_##B_) \
    { \
        const Cell* const cell = reinterpret_cast<const Cell*>(HP(J_CELL)); \
        const u64 b = U_##B_(B); \
        const u64 place = cell->place[0]; \
        if (unlikely(!is_ref(b) || !same_class(b, place))) { \
            [[clang::musttail]] return J_SLOW(R, fr, t, f); \
        } \
        t = reinterpret_cast<const i64*>(b)[place >> 48]; \
        REG(A).i = t; \
        NEXT; \
    }
DGETATTR(M) DGETATTR(T)
STENCIL(DSETATTR)
{
    Cell* const cell = reinterpret_cast<Cell*>(HP(J_CELL));
    const u64 b = REG(B).u;
    const u64 place = cell->place[0];
    if (unlikely(!is_ref(b) || !same_class(b, place))) {
        [[clang::musttail]] return J_SLOW(R, fr, t, f);
    }
    BARRIER;
    reinterpret_cast<i64*>(b)[place >> 48] = REG(C).i;
    REG(A).i = 0;
    t = 0;
    NEXT;
}
// ... the field of a place with other_way; null where the object's class records its writes and it is not set
AI W* other_field(u64 object, u64 place)
{
    const char* const cls = *reinterpret_cast<const char* const*>(object);
    W* const at = reinterpret_cast<W*>(object + *reinterpret_cast<const u32*>(cls + HS(FIELD_OFFSET)));
    const u32 what = static_cast<u32>(place >> 48);
    if ((what & recorded) != 0 && ((at[*reinterpret_cast<const u32*>(cls + HS(SET_SLOT))].u >> ((what & 63) + 1)) & 1) == 0)
        return nullptr;
    return at + (what & 255);
}
STENCIL(ATTR_MORE)
{
    const u64 b = REG(B).u;
    if (unlikely(!is_ref(b)))
        SLOW;
    const u64 place = any_place(reinterpret_cast<const u64*>(b));
    if (unlikely(place == 0))
        SLOW;
    if ((place & other_way) == 0) {
        t = reinterpret_cast<const i64*>(b)[place >> 48];
        REG(A).i = t;
        NEXT;
    }
    const W* const w = other_field(b, place);
    if (unlikely(w == nullptr))
        SLOW;
    t = w->i;
    const u32 how = static_cast<u32>(place >> (48 + how_shift)) & 3;
    if (how == box_int_ - 1) {
        i64 h;
        if (unlikely((t & 1) != 0 || __builtin_mul_overflow(t, i64{1} << 15, &h)))
            SLOW;
        t = static_cast<i64>(int_word(h));
    } else if (how == box_bool_ - 1) {
        t = 6 + (t != 0);
    } else if (how == box_float_ - 1) {
        t = static_cast<i64>(float_word(w->f));
    }
    REG(A).i = t;
    NEXT;
}
STENCIL(SETATTR_MORE)
{
    const u64 b = REG(B).u;
    if (unlikely(!is_ref(b)))
        SLOW;
    BARRIER;
    const u64 place = any_place(reinterpret_cast<const u64*>(b));
    if (unlikely(place == 0))
        SLOW;
    W* const w = (place & other_way) == 0 ? reinterpret_cast<W*>(b) + (place >> 48) : other_field(b, place);
    if (unlikely(w == nullptr))
        SLOW;
    i64 v = REG(C).i;
    if ((place & other_way) != 0) {
        const u32 how = static_cast<u32>(place >> (48 + how_shift)) & 3;
        if (how == box_int_ - 1) {
            if (unlikely(!is_int48(static_cast<u64>(v))))
                SLOW;
            v = payload(static_cast<u64>(v)) * 2;
        } else if (how == box_float_ - 1) {
            if (unlikely(!is_float(static_cast<u64>(v))))
                SLOW;
            W of;
            of.f = as_double(static_cast<u64>(v));
            v = of.i;
        } else if (how == box_bool_ - 1) {
            if (unlikely((static_cast<u64>(v) & ~u64{1}) != 6))
                SLOW;
            v = (v - 6) * 2;
        }
    }
    w->i = v;
    REG(A).i = 0;
    t = 0;
    NEXT;
}
// A call of dynamic code by J_fill, and DCALL's second: 0 the interpreter makes the call; 1 the cell is filled for
// the object in the window, and DCALL tries again; 2 an exception is pending; 3 the callee's frame is pushed and
// it is not compiled; 4 the call is done, its result in R[A]; else the frame is pushed, and the callee's code.
// The callee returns to J_CONT, or to J_BOXED where its result is made an Any
STENCIL(FILL)
{
    const u32* const ip = reinterpret_cast<const u32*>(HP(J_IP));
    fr->ip = ip;
    const u64 r = J_fill(R, static_cast<u32>(HP(J_INS)), ip, reinterpret_cast<CallCell*>(HP(J_CELL)), reinterpret_cast<void*>(NEAR(J_CONT)),
                         reinterpret_cast<void*>(NEAR(J_BOXED)));
    if (r == 4) {
        FORGET();
        t = REG(A).i;
        NEXT;
    }
    if (r == 1) {
        FORGET();
        [[clang::musttail]] return J_RETRY(R, fr, t, f);
    }
    if (unlikely(r <= 3)) {
        if (r == 0)
            EXIT;
        return r == 3 ? 0 : HP(J_RAISED);
    }
    fr++;
    R = fr->base;
    FORGET();
    [[clang::musttail]] return reinterpret_cast<Code>(r)(R, fr, t, f);
}
// Where a call of dynamic code goes on: the callee's result, in t and R[A], made an Any
STENCIL(BOXED)
{
    const u32 how = static_cast<const std::uint8_t*>(fr[1].fn)[HS(FN_BOXES)];   // (the frame that has just returned)
    i64 h;
    FORGET_F();
    if (how == box_bool_) {
        t = 6 + (t != 0);
    } else if (how == box_int_ && likely((t & 1) == 0 && !__builtin_mul_overflow(t, i64{1} << 15, &h))) {
        t = static_cast<i64>(int_word(h));
    } else if (how == box_float_) {
        W w;
        w.i = t;
        t = static_cast<i64>(float_word(w.f));
    } else if (how != box_same) {
        if (J_boxed(fr[1].fn, &REG(A)) != 0)
            return HP(J_RAISED);
        t = REG(A).i;
        FORGET_F();
        NEXT;
    }
    REG(A).i = t;
    NEXT;
}
// An operation that an operand's class may have a method for, in the cold code of its stencil or alone: OPERS, which is in the
// cache once, does it (t: its ip). J_oper pushes the method's frame, or has done the operation, and says where to go on
struct Going {
    u64 code, t;
};
extern "C" Going J_oper(W* R, const u32* ip);
extern "C" Going J_operated(u64 v);
STENCIL(OPER)
{
    t = static_cast<i64>(HP(J_IP));
    [[clang::musttail]] return J_OPERS_AT(R, fr, t, f);
}
#define GO_ON(going) \
    const Going g = going; \
    fr = reinterpret_cast<F*>(NEAR(J_frames)) + (J_nframes - 1); \
    R = fr->base; \
    t = static_cast<i64>(g.t); \
    FORGET_F(); \
    [[clang::musttail]] return reinterpret_cast<Code>(g.code)(R, fr, t, f)
STENCIL(OPERS) { GO_ON(J_oper(R, reinterpret_cast<const u32*>(t))); }
// ... where the method returns to, its result in t
STENCIL(OPERATED) { GO_ON(J_operated(static_cast<u64>(t))); }
// ... and out of compiled code, with t as the answer
STENCIL(LEAVES) { return static_cast<u64>(t); }
// o.m(args) of an object of the first class the cell holds, or of another (DCALL_MORE), a method that takes its
// arguments as they are (J_fill says so and fills the cell; else it makes the call itself)
#define CALL_TO(to) \
    const char* const callee = static_cast<const char*>(to->callee); \
    W* const end = reinterpret_cast<W*>(reinterpret_cast<char*>(base) + to->end); \
    PUSH_FOR(static_cast<u32>(H(N)) | to->mode, clear(reinterpret_cast<W*>(reinterpret_cast<char*>(base) + to->args), end), \
             to->mode != 0 ? NEAR(J_BOXED) : NEAR(J_CONT))
STENCIL(DCALL)
{
    const CallCell* const cell = reinterpret_cast<const CallCell*>(HP(J_CELL));
    W* const base = &REG(B);
    const u64 b = base->u;
    const Target* const to = cell->target[0];
    if (unlikely(!is_ref(b) || *reinterpret_cast<const void* const*>(b) != to->cls))
        [[clang::musttail]] return J_SLOW(R, fr, t, f);
    CALL_TO(to);
}
// (the class of a target; and its arguments converted where it says so. Not before it is known that the frame will be pushed:
// the interpreter, which makes the call where it is not, converts them itself, and a word converted twice is another value.
// What PUSH_FOR asks after it is the same still: no conversion runs the program's code)
AI const void* class_of(const Target* to) { return reinterpret_cast<const void*>(reinterpret_cast<std::uintptr_t>(to->cls) & ~converts); }
#define CONVERTED(to) \
    if ((reinterpret_cast<std::uintptr_t>(to->cls) & converts) != 0) { \
        const char* const callee = static_cast<const char*>(to->callee); \
        W* const end = reinterpret_cast<W*>(reinterpret_cast<char*>(base) + to->end); \
        if (unlikely(NO_ROOM(*reinterpret_cast<const Code*>(callee + HS(FN_JIT))))) \
            EXIT; \
        fr->ip = reinterpret_cast<const u32*>(HP(J_IP)); \
        if (unlikely(J_convert(base, to) != 0)) \
            return HP(J_RAISED); \
    }
STENCIL(DCALL_MORE)
{
    const CallCell* const cell = reinterpret_cast<const CallCell*>(HP(J_CELL));
    W* const base = &REG(B);
    const u64 b = base->u;
    if (unlikely(!is_ref(b)))
        SLOW;
    const void* const cls = *reinterpret_cast<const void* const*>(b);
    const Target* to = cell->target[0];   // (DAPPEND and DSETADD come here too)
    if (to->cls == nullptr)   // (nothing yet, or a method that has no place in a cell: a list's)
        SLOW;
    for (int i = 1; class_of(to) != cls; i++) {
        if (i == ways)
            SLOW;
        to = cell->target[i];
    }
    CONVERTED(to)
    CALL_TO(to);
}
// f(args) of a function value, a function that the cell holds (J_fill, as for a method)
#define CALL_VALUE(to) \
    const char* const callee = static_cast<const char*>(to->callee); \
    W* const end = reinterpret_cast<W*>(reinterpret_cast<char*>(base) + to->end); \
    W* const own = reinterpret_cast<W*>(reinterpret_cast<char*>(base) + to->args); \
    const W* const caught = reinterpret_cast<const W*>(o + 1); \
    const u32 n = o->captures; \
    PUSH_FOR(static_cast<u32>(H(N)) | to->mode, clear(own, end); copy(own, caught, n), \
             to->mode != 0 ? NEAR(J_BOXED) : NEAR(J_CONT))
STENCIL(DCALLF)
{
    const CallCell* const cell = reinterpret_cast<const CallCell*>(HP(J_CELL));
    W* const base = &REG(B) + 1;
    const u64 b = base[-1].u;
    const Target* const to = cell->target[0];
    const Fn* const o = reinterpret_cast<const Fn*>(b);
    if (unlikely(!is_ref(b) || o->type != to->cls || o->fn != to->callee || o->self != nullptr))
        SLOW;
    CALL_VALUE(to);
}
STENCIL(DCALLF_MORE)
{
    const CallCell* const cell = reinterpret_cast<const CallCell*>(HP(J_CELL));
    W* const base = &REG(B) + 1;
    const u64 b = base[-1].u;
    const Fn* const o = reinterpret_cast<const Fn*>(b);
    if (unlikely(!is_ref(b) || o->type != class_of(cell->target[0]) || o->self != nullptr))
        SLOW;
    const Target* to = cell->target[0];
    for (int i = 1; to->callee != o->fn; i++) {
        if (i == ways)
            SLOW;
        to = cell->target[i];
    }
    CONVERTED(to)
    CALL_VALUE(to);
}

// an int, a float or a bool into an Any, and back
#define BOXES(B_) \
    STENCIL(BOX_INT_##B_) \
    { \
        const i64 b = I_##B_(B); \
        i64 h; \
        if (unlikely((b & 1) != 0 || __builtin_mul_overflow(b, i64{1} << 15, &h))) \
            EXIT; \
        t = static_cast<i64>(int_word(h)); \
        REG(A).i = t; \
        NEXT; \
    } \
    STENCIL(BOX_BOOL_##B_) { t = 6 + (I_##B_(B) != 0); REG(A).i = t; NEXT; } \
    STENCIL(TO_INT_##B_) \
    { \
        const u64 b = U_##B_(B); \
        if (unlikely(!is_int48(b))) \
            SLOW; \
        t = payload(b) * 2; \
        REG(A).i = t; \
        NEXT; \
    } \
    STENCIL(TO_NUM_##B_)   /* an `int | None`: the Any's word as it is */ \
    { \
        const u64 b = U_##B_(B); \
        if (unlikely(!is_int48(b) && b != 0)) \
            SLOW; \
        t = static_cast<i64>(b); \
        REG(A).i = t; \
        NEXT; \
    } \
    STENCIL(TO_FLOAT_OR_##B_)   /* ... a `float | None` */ \
    { \
        const u64 b = U_##B_(B); \
        if (unlikely(!is_float(b) && b != 0)) \
            SLOW; \
        t = static_cast<i64>(b); \
        REG(A).i = t; \
        NEXT; \
    } \
    STENCIL(TO_BOOL_OR_##B_)   /* ... a `bool | None` */ \
    { \
        const u64 b = U_##B_(B); \
        if (unlikely((b & ~u64{1}) != 6 && b != 0)) \
            SLOW; \
        t = static_cast<i64>(b); \
        REG(A).i = t; \
        NEXT; \
    } \
    STENCIL(TO_STR_OR_##B_)   /* ... a `str | None` */ \
    { \
        const u64 b = U_##B_(B); \
        if (unlikely(b != 0 && (!is_ref(b) || *reinterpret_cast<const u64*>(b) != NEAR(J_str_type)))) \
            SLOW; \
        t = static_cast<i64>(b); \
        REG(A).i = t; \
        NEXT; \
    } \
    STENCIL(UNBOX_FLOAT_##B_) \
    { \
        const u64 b = U_##B_(B); \
        if (unlikely(!is_float(b))) \
            SLOW; \
        f = as_double(b); \
        REG(A).f = f; \
        NEXT; \
    } \
    STENCIL(UNBOX_BOOL_##B_) \
    { \
        const u64 b = U_##B_(B); \
        if (unlikely((b & ~u64{1}) != 6)) \
            SLOW; \
        t = static_cast<i64>(b - 6) * 2; \
        REG(A).i = t; \
        NEXT; \
    } \
    /* an object whose type is J_P: itself */ \
    STENCIL(UNBOX_TYPE_##B_) \
    { \
        const u64 b = U_##B_(B); \
        if (unlikely(!is_ref(b) || *reinterpret_cast<const u64*>(b) != HP(J_P))) \
            SLOW; \
        t = static_cast<i64>(b); \
        REG(A).i = t; \
        NEXT; \
    } \
    /* ... whose type the cell holds: a list, a dict or a function that is what the type says, or an object of a class */ \
    STENCIL(UNBOX_CELL_##B_) \
    { \
        const u64 b = U_##B_(B); \
        if (unlikely(!is_ref(b) || *reinterpret_cast<const u64*>(b) != reinterpret_cast<const Cell*>(HP(J_CELL))->place[0])) \
            SLOW; \
        t = static_cast<i64>(b); \
        REG(A).i = t; \
        NEXT; \
    } \
    /* ... or None */ \
    STENCIL(UNBOX_OPT_##B_) \
    { \
        const u64 b = U_##B_(B); \
        if (b != 0 && unlikely(!is_ref(b) || *reinterpret_cast<const u64*>(b) != reinterpret_cast<const Cell*>(HP(J_CELL))->place[0])) \
            SLOW; \
        t = static_cast<i64>(b); \
        REG(A).i = t; \
        NEXT; \
    } \
    /* isinstance() of an Any: the answer for the type that the cell holds, above it; no for what is no object */ \
    STENCIL(ANYIS_CELL_##B_) \
    { \
        const u64 b = U_##B_(B); \
        i64 r = 0; \
        if (is_ref(b)) { \
            const u64 place = reinterpret_cast<const Cell*>(HP(J_CELL))->place[0]; \
            if (unlikely(!same_class(b, place))) \
                SLOW; \
            r = static_cast<i64>(place >> 48); \
        } \
        t = r; \
        REG(A).i = r; \
        NEXT; \
    } \
    /* isinstance() of an Any: what is a number of 48 bits, a float, a bool or None is known at once */ \
    STENCIL(ANYIS_INT_##B_) \
    { \
        const u64 b = U_##B_(B); \
        if (unlikely(is_ref(b))) \
            SLOW; \
        t = i64{is_int48(b) || (b & ~u64{1}) == 6} << 1; \
        REG(A).i = t; \
        NEXT; \
    } \
    STENCIL(ANYIS_FLOAT_##B_) { t = i64{is_float(U_##B_(B))} << 1; REG(A).i = t; NEXT; } \
    STENCIL(ANYIS_BOOL_##B_) { t = i64{(U_##B_(B) & ~u64{1}) == 6} << 1; REG(A).i = t; NEXT; } \
    STENCIL(ANYIS_TYPE_##B_) \
    { \
        const u64 b = U_##B_(B); \
        if (is_ref(b) && unlikely(*reinterpret_cast<const u64*>(b) != HP(J_P))) \
            SLOW; \
        t = i64{is_ref(b)} << 1; \
        REG(A).i = t; \
        NEXT; \
    } \
    STENCIL(TO_FLOAT_##B_) \
    { \
        double x; \
        if (unlikely(!number(U_##B_(B), &x))) \
            SLOW; \
        f = x; \
        REG(A).f = f; \
        NEXT; \
    }
BOXES(M) BOXES(T)
// UNBOX_TYPE's, UNBOX_CELL's, ANYIS_TYPE's and ANYIS_CELL's of another type that the cell holds
STENCIL(UNBOX_MORE)
{
    const u64 b = REG(B).u;
    if (unlikely(!is_ref(b) || any_place(reinterpret_cast<const u64*>(b)) == 0))
        SLOW;
    t = static_cast<i64>(b);
    REG(A).i = t;
    NEXT;
}
STENCIL(ANYIS_MORE)
{
    const u64 b = REG(B).u;
    if (unlikely(!is_ref(b)))
        SLOW;
    const u64 place = any_place(reinterpret_cast<const u64*>(b));
    if (unlikely(place == 0))
        SLOW;
    t = static_cast<i64>(place >> 48);
    REG(A).i = t;
    NEXT;
}
STENCIL(BOX_FLOAT_M) { t = static_cast<i64>(float_word(REG(B).f)); REG(A).i = t; NEXT; }
STENCIL(BOX_FLOAT_F) { t = static_cast<i64>(float_word(f)); REG(A).i = t; NEXT; }
