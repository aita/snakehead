// SPDX-License-Identifier: MIT
// Snakehead runtime, exceptions: the exception object (E1, COMPILER.md "Exceptions (
// planned)", question 2), its traceback entries and CPython's built-in hierarchy as classes.
// Included by core.hpp after the objects and their descriptors (make, describe), before
// generators.hpp, which raises GeneratorExit and StopIteration; not on its own.
//
// The fields that would need types defined after core.hpp (a tuple of Any, a list of str) are
// kept as their heap objects: `args_` is a ListObject<Any> (the tuple; null for ()), `notes_` a
// ListObject<str> (null until add_note()). StopIteration.value and SystemExit.code are read from
// args; an OSError's own attributes are `os_error_`, since its file names are not in its args.
#pragma once

SNAKEHEAD_EXPORT namespace snakehead {

// -- the traceback --------------------------------------------------------------------------

// A constant the compiler writes, one per user function (question 3): what a traceback entry
// names. A library frame has none.
struct Function {
    const char* name;      // "area", "<module>", "<lambda>", "<genexpr>"
    const char* file;      // the Python file, as the program was built
    std::int32_t line;     // of the def
};

// One entry of a traceback (CPython's tb_next and tb_lineno; no tb_frame, 4.2): added in front
// of the exception's chain as it passes a frame's test (tb_here).
//
// A native entry (function null, `native` set) holds the return addresses that an operation's
// error which jumps records for the frames the jump leaves, one entry per jump (E3: until
// those errors return, the frames between the error and the guard that catches it pass no test).
// traceback_frames turns them into the program's frames with the debug information and the source
// map (report.cpp).
struct Traceback : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Traceback* next = nullptr;
    const Function* function = nullptr;
    std::int32_t line = 0;
    // a native entry (function null): the return addresses of the frames one jump left,
    // innermost first, stored after the object (report.cpp, native_leg); `line` 1: the first of
    // the program is of a call that its entry refused
    std::uint32_t native = 0;
    inline void* const* pcs() const { return reinterpret_cast<void* const*>(this + 1); }
    inline void** pcs() { return reinterpret_cast<void**>(this + 1); }

    inline void trace_fields(Tracer& t) const { t.edge(next); }
};

// -- the exception object -------------------------------------------------------------------

// Every exception, the runtime's and the script's. Its fields are CPython's attributes:
// __cause__, __context__, __traceback__, __notes__ and __suppress_context__; `args` is the tuple
// of the constructor's arguments. str(e) and repr(e) are computed from args when asked for: no
// text is kept. The collector traces these fields for every subclass, whatever the subclass's own
// trace_fields does (trace_object: a script class's trace_fields does not call its built-in
// base's).
struct BaseException : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Object* args_ = nullptr;                // a ListObject<Any>: the tuple of args; null for ()
    BaseException* cause = nullptr;         // __cause__
    BaseException* context = nullptr;       // __context__
    Traceback* traceback = nullptr;         // __traceback__: the outermost entry, or null
    Object* notes_ = nullptr;               // a ListObject<str>: __notes__, null until add_note()
    bool suppress_context = false;          // __suppress_context__, set by `raise ... from`
    // where it was first raised, for today's report if it is never caught: the return address
    // of raise() (on WebAssembly, the generated function and wasm offset instead). Goes with E3.
    void* raised_at = nullptr;
#if defined(__EMSCRIPTEN__)
    char raised_in[96] = {};
    char raised_offset[24] = {};
#endif
    // A fault's object (fault() and its family made it, or raised it): the fault's kind and its
    // message (a StrObject) as the report prints them, for the report when it reaches a host entry
    // uncaught or is the context of a later fault (step 2; E3 reports from the object).
    // fault_text_ is null for an exception that was not a fault.
    Object* fault_text_ = nullptr;
    // An OSError's errno, strerror, filename, filename2 and winerror, in this order: a
    // ListObject<Any>, null for one not made from an errno and a text (os_error_of_args). It is
    // here, not in OSError, so that a script's class (the VM's have one layout) holds it too.
    Object* os_error_ = nullptr;
    FaultKind fault_kind_ = FaultKind::Uncaught;

    // the fields above, for trace_object (each subclass's trace_fields traces its own)
    inline void trace_exception(Tracer& t) const
    {
        t.edge(fault_text_);
        t.edge(args_);
        t.edge(cause);
        t.edge(context);
        t.edge(traceback);
        t.edge(notes_);
        t.edge(os_error_);
    }
    inline void trace_fields(Tracer&) const {}
};

// CPython's built-in exceptions (3.14's hierarchy, without the groups, which 4.2 leaves for
// later): each a class with its descriptor, so that `except LookupError` is is_instance.
#define SNAKEHEAD_EXCEPTION_CLASS(Name, Base)                                                       \
    struct Name : Base {                                                                           \
        static const GcType gc_type;                                                               \
        static const Descriptor descriptor;                                                        \
    };

SNAKEHEAD_EXCEPTION_CLASS(Exception, BaseException)
SNAKEHEAD_EXCEPTION_CLASS(GeneratorExit, BaseException)
SNAKEHEAD_EXCEPTION_CLASS(KeyboardInterrupt, BaseException)
SNAKEHEAD_EXCEPTION_CLASS(SystemExit, BaseException)
SNAKEHEAD_EXCEPTION_CLASS(ArithmeticError, Exception)
SNAKEHEAD_EXCEPTION_CLASS(FloatingPointError, ArithmeticError)
SNAKEHEAD_EXCEPTION_CLASS(OverflowError, ArithmeticError)
SNAKEHEAD_EXCEPTION_CLASS(ZeroDivisionError, ArithmeticError)
SNAKEHEAD_EXCEPTION_CLASS(AssertionError, Exception)
SNAKEHEAD_EXCEPTION_CLASS(AttributeError, Exception)
SNAKEHEAD_EXCEPTION_CLASS(BufferError, Exception)
SNAKEHEAD_EXCEPTION_CLASS(EOFError, Exception)
SNAKEHEAD_EXCEPTION_CLASS(ImportError, Exception)
SNAKEHEAD_EXCEPTION_CLASS(ModuleNotFoundError, ImportError)
SNAKEHEAD_EXCEPTION_CLASS(LookupError, Exception)
SNAKEHEAD_EXCEPTION_CLASS(IndexError, LookupError)
SNAKEHEAD_EXCEPTION_CLASS(KeyError, LookupError)
SNAKEHEAD_EXCEPTION_CLASS(MemoryError, Exception)
SNAKEHEAD_EXCEPTION_CLASS(NameError, Exception)
SNAKEHEAD_EXCEPTION_CLASS(UnboundLocalError, NameError)
SNAKEHEAD_EXCEPTION_CLASS(OSError, Exception)
SNAKEHEAD_EXCEPTION_CLASS(BlockingIOError, OSError)
SNAKEHEAD_EXCEPTION_CLASS(ChildProcessError, OSError)
SNAKEHEAD_EXCEPTION_CLASS(ConnectionError, OSError)
SNAKEHEAD_EXCEPTION_CLASS(BrokenPipeError, ConnectionError)
SNAKEHEAD_EXCEPTION_CLASS(ConnectionAbortedError, ConnectionError)
SNAKEHEAD_EXCEPTION_CLASS(ConnectionRefusedError, ConnectionError)
SNAKEHEAD_EXCEPTION_CLASS(ConnectionResetError, ConnectionError)
SNAKEHEAD_EXCEPTION_CLASS(FileExistsError, OSError)
SNAKEHEAD_EXCEPTION_CLASS(FileNotFoundError, OSError)
SNAKEHEAD_EXCEPTION_CLASS(InterruptedError, OSError)
SNAKEHEAD_EXCEPTION_CLASS(IsADirectoryError, OSError)
SNAKEHEAD_EXCEPTION_CLASS(NotADirectoryError, OSError)
SNAKEHEAD_EXCEPTION_CLASS(PermissionError, OSError)
SNAKEHEAD_EXCEPTION_CLASS(ProcessLookupError, OSError)
SNAKEHEAD_EXCEPTION_CLASS(TimeoutError, OSError)
SNAKEHEAD_EXCEPTION_CLASS(ReferenceError, Exception)
SNAKEHEAD_EXCEPTION_CLASS(RuntimeError, Exception)
SNAKEHEAD_EXCEPTION_CLASS(NotImplementedError, RuntimeError)
SNAKEHEAD_EXCEPTION_CLASS(PythonFinalizationError, RuntimeError)
SNAKEHEAD_EXCEPTION_CLASS(RecursionError, RuntimeError)
SNAKEHEAD_EXCEPTION_CLASS(StopAsyncIteration, Exception)
SNAKEHEAD_EXCEPTION_CLASS(StopIteration, Exception)
SNAKEHEAD_EXCEPTION_CLASS(SyntaxError, Exception)
SNAKEHEAD_EXCEPTION_CLASS(IndentationError, SyntaxError)
SNAKEHEAD_EXCEPTION_CLASS(TabError, IndentationError)
SNAKEHEAD_EXCEPTION_CLASS(SystemError, Exception)
SNAKEHEAD_EXCEPTION_CLASS(TypeError, Exception)
SNAKEHEAD_EXCEPTION_CLASS(ValueError, Exception)
// UnicodeError holds what UnicodeDecodeError and UnicodeEncodeError give (CPython's encoding,
// object, start, end and reason), set when a codec raises one (detail::fill_unicode_error, from
// what it staged); the objects are a StrObject (null: the empty str) and, for object, a
// BytesObject (decoding) or a StrObject (encoding). bytes.hpp reads them
// (snakehead::unicode_error_start and the others).
struct UnicodeError : ValueError {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Object* encoding_ = nullptr;
    Object* object_ = nullptr;
    Object* reason_ = nullptr;
    std::int64_t start_ = 0;
    std::int64_t end_ = 0;
    bool filled_ = false;   // a codec set them (not so for one a script made)

    // traced for every subclass, a script's too (trace_object calls the most derived one's)
    inline void trace_exception(Tracer& t) const
    {
        BaseException::trace_exception(t);
        t.edge(encoding_);
        t.edge(object_);
        t.edge(reason_);
    }
};
SNAKEHEAD_EXCEPTION_CLASS(UnicodeDecodeError, UnicodeError)
SNAKEHEAD_EXCEPTION_CLASS(UnicodeEncodeError, UnicodeError)
SNAKEHEAD_EXCEPTION_CLASS(UnicodeTranslateError, UnicodeError)
SNAKEHEAD_EXCEPTION_CLASS(Warning, Exception)
SNAKEHEAD_EXCEPTION_CLASS(BytesWarning, Warning)
SNAKEHEAD_EXCEPTION_CLASS(DeprecationWarning, Warning)
SNAKEHEAD_EXCEPTION_CLASS(EncodingWarning, Warning)
SNAKEHEAD_EXCEPTION_CLASS(FutureWarning, Warning)
SNAKEHEAD_EXCEPTION_CLASS(ImportWarning, Warning)
SNAKEHEAD_EXCEPTION_CLASS(PendingDeprecationWarning, Warning)
SNAKEHEAD_EXCEPTION_CLASS(ResourceWarning, Warning)
SNAKEHEAD_EXCEPTION_CLASS(RuntimeWarning, Warning)
SNAKEHEAD_EXCEPTION_CLASS(SyntaxWarning, Warning)
SNAKEHEAD_EXCEPTION_CLASS(UnicodeWarning, Warning)
SNAKEHEAD_EXCEPTION_CLASS(UserWarning, Warning)

// A host's own exception classes (a scheduler's cancellation, say) are the host's: it derives
// them from one of these, defines their gc_type and descriptor (describe<C, BaseException,
// Exception, ...>(name, its stub's module)), declares them in its stub, and raises them
// through Awaitable::error or raise().

#undef SNAKEHEAD_EXCEPTION_CLASS

// The class of a fault's kind (FaultKind::Uncaught has none: it is a script's own exception).
const Descriptor* fault_class(FaultKind kind);

// -- making and raising them ----------------------------------------------------------------
//
// The returning raise family (question 1): each makes the exception, leaves it pending and
// returns; the caller tests (snakehead::raised(), or its own result). They do not jump. A
// runtime function that can raise says so with SNAKEHEAD_RAISES (rule 3 of "a test left out").

// e.args = (text,), or () for an empty text: what a built-in exception made from a message has.
void set_text_args(BaseException* e, const char* text, std::size_t size);

namespace detail {
// What a codec's UnicodeDecodeError or UnicodeEncodeError holds, staged with its message (the
// bytes decoded or the str encoded, as UTF-8, and the positions in bytes or code points) and put
// into the exception object when the fault makes it (fill_unicode_error; bytes.cpp).
void stage_unicode_error(const char* encoding, std::string_view object, std::size_t start, std::size_t end,
                         const char* reason);
void fill_unicode_error(UnicodeError* e);
}  // namespace detail
// e.add_note(text)
void add_note(BaseException* e, const char* text, std::size_t size);

#if defined(SNAKEHEAD_MCU)
void link_key_text();   // (any.hpp, link_argument_texts)
#endif
// A new exception of a built-in class made from a message (args as set_text_args).
template <class E>
E* exception_of(const char* text, std::size_t size)
{
#if defined(SNAKEHEAD_MCU)
    if constexpr (std::is_base_of_v<KeyError, E>)
        link_key_text();
#endif
    E* e = make<E>();
    set_text_args(e, text, size);
    return e;
}

// raise E(text)
template <class E>
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_text(const char* text, std::size_t size)
{
    raise(exception_of<E>(text, size));
}
template <class E>
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_text(const char* text)
{
    raise_text<E>(text, std::strlen(text));
}

// The runtime's own raises in the returning form (errors.cpp), CPython's messages.
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_index_error();          // list index out of range
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_zero_division();        // division by zero
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_recursion();            // maximum recursion depth exceeded
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_kind(FaultKind kind, const char* text);   // fault_class(kind)(text)
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_kind(FaultKind kind, const char* text, std::size_t size);
// The same with a text built as a std::string (or anything with data() and size()) by build(),
// on the cold path only: fault_built's returning form.
template <class Build>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE void raise_built(FaultKind kind, Build build)
{
    const auto text = build();
    raise_kind(kind, text.data(), text.size());
}
// KeyError(key): args = (key,), the key itself (any.hpp boxes it: raise_key_error(box(k)))
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_key_error(const Any& key);

// The traceback entry of a frame the pending exception passes (question 3): a new Traceback in
// front of its chain, as CPython's PyTraceBack_Here. f is the frame's constant (a library frame
// has none and adds no entry).
SNAKEHEAD_COLD void tb_here(const Function* f, std::int32_t line);

// The frames of e's traceback as the report shows them, outermost first (native entries turned
// into the program's frames, a library frame left out): f(data, name, file, line) for each.
void each_traceback_frame(const BaseException* e, void (*f)(void* data, const char* name, const char* file, std::int32_t line),
                          void* data);

// The object of the last fault or fatal stop a host entry caught on this thread (null if the
// last entry ended normally): the entry's Outcome, for hosts still on guarded_call. Rooted until
// the next host entry starts or restart().
BaseException* fault_exception();

}  // namespace snakehead
