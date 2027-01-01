// SPDX-License-Identifier: MIT
// Snakehead runtime, exceptions: the exception object (E1, COMPILER.md "Exceptions",
// question 2), its traceback entries and CPython's built-in hierarchy as classes.
// Included by core.hpp after the objects and their descriptors (make, describe), before
// generators.hpp, which raises GeneratorExit and StopIteration; not on its own.
//
// The fields that would need types defined after core.hpp (a tuple of Any, a list of str) are
// kept as their heap objects: `args()` is a ListObject<Any> (the tuple; null for ()), `notes_` a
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

// The place of code that the compiler put in the place of its call: the functions that are no frame of their own, the
// innermost first, each with the line in it; the last has no name, and its line is the frame's.
struct TakenIn {
    Function function;
    std::int32_t line;
};

// One entry of a traceback (CPython's tb_next and tb_lineno; no tb_frame, 4.2): added in front
// of the exception's chain as it passes a frame's test (tb_here).
struct Traceback : Object {
    static const GcType gc_type;
    static constexpr bool stays_in_place = true;   // (a local that refers to one has no slot: its exception keeps it)
    static const Descriptor descriptor;
    Traceback* next = nullptr;
    const Function* function = nullptr;
    std::int32_t line = 0;

    inline void trace_fields(Tracer& t) const { t.edge(next); }
};

struct BaseException;
namespace detail {
// (errors.cpp) what a read of e.args or of e.__traceback__ makes, the first time
SNAKEHEAD_COLD Object* make_lone_args(const BaseException* e);
SNAKEHEAD_COLD void make_traceback(BaseException* e);
// The entry of a frame whose line, and whether it stands for several, takes a search (the register VM's): made by
// entries(e, f, place), which calls add_trace for each, once something looks at the traceback.
using LateEntries = void (*)(BaseException* e, const Function* f, std::int32_t place);
SNAKEHEAD_COLD void tb_later(const Function* f, std::int32_t place, LateEntries entries);
SNAKEHEAD_COLD void add_trace(BaseException* e, const Function* f, std::int32_t line);
}  // namespace detail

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
    // Most exceptions are caught by their class and dropped, so what only a look at one needs is made then: the
    // tuple of a single argument, a str or a small int (args()), and the first entries of the traceback (trace()).
    enum class Lone : std::uint8_t { none, text /* a constant's address */, string /* a StrObject */, number };
    Object* made_args_ = nullptr;           // a ListObject<Any>: the tuple of args; null for (), and until args() makes it of lone_
    Object* lone_string_ = nullptr;
    std::int64_t lone_number_ = 0;          // (or the constant's address)
    BaseException* cause = nullptr;         // __cause__
    BaseException* context = nullptr;       // __context__
    Traceback* made_traceback_ = nullptr;   // __traceback__ (trace()): the outermost entry, or null
    Object* notes_ = nullptr;               // a ListObject<str>: __notes__, null until add_note()
    // the entries added since, not made yet: those of a raise caught here or by the caller
#if !defined(SNAKEHEAD_THREADS)   // (there another thread may look at the exception too)
    static constexpr int near_frames = 2;
    const Function* near_function_[near_frames] = {};
    std::int32_t near_line_[near_frames] = {};   // (< 0: tb_later's)
    std::uint8_t near_ = 0;
#endif
    Lone lone_ = Lone::none;
    bool suppress_context = false;          // __suppress_context__, set by `raise ... from`
    bool is_group = false;                  // an exception group (stdlib/snakehead_groups.py): os_error_ is its message and its exceptions
    bool was_raised = false;                // raise() had it: a host hands it on as it is (raise_from_host)
    // The text a KeyError's key had when it was raised (a StrObject; raise_key_with_text): its repr, for
    // a key that args cannot hold as it was. Null for every other exception.
    Object* key_text_ = nullptr;
    // An OSError's errno, strerror, filename, filename2 and winerror, in this order: a
    // ListObject<Any>, null for one not made from an errno and a text (os_error_of_args). It is
    // here, not in OSError, so that a script's class (the VM's have one layout) holds it too.
    // A sixth value, where dynamic code set one of them (set_own_value): the bits of those that are
    // there, None or not. A StopIteration's: its value, a SystemExit's: its code, set so.
    Object* os_error_ = nullptr;

    // e.args as its heap object, or null for ()
    inline Object* args() const
    {
        Object* const made = load(made_args_);
        return made != nullptr || lone_ == Lone::none ? made : detail::make_lone_args(this);
    }
    inline void set_args(Object* args)
    {
        store(made_args_, stored(this, args));
        lone_ = Lone::none;
    }
    // the same of one argument
    inline void set_lone(Object* a_str)
    {
        set_args(nullptr);
        store(lone_string_, stored(this, a_str));
        lone_ = Lone::string;
    }
    inline void set_lone(std::int64_t small_int)
    {
        set_args(nullptr);
        lone_number_ = small_int;
        lone_ = Lone::number;
    }
    inline void set_lone_constant(const char* text)   // (of static storage, not empty; in an exception just made)
    {
        lone_number_ = static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(text));
        lone_ = Lone::text;
    }
    // e.__traceback__
    inline Traceback* trace() const
    {
#if !defined(SNAKEHEAD_THREADS)
        if (near_ != 0)
            detail::make_traceback(const_cast<BaseException*>(this));
#endif
        return load(made_traceback_);
    }
    inline void set_trace(Traceback* tb)
    {
#if !defined(SNAKEHEAD_THREADS)
        near_ = 0;
#endif
        store(made_traceback_, stored(this, tb));
    }

    // the fields above, for trace_object (each subclass's trace_fields traces its own)
    inline void trace_exception(Tracer& t) const
    {
        t.edge(key_text_);
        t.edge(made_args_);
        t.edge(lone_string_);
        t.edge(cause);
        t.edge(context);
        t.edge(made_traceback_);
        t.edge(notes_);
        t.edge(os_error_);
    }
    inline void trace_fields(Tracer&) const {}
};

// CPython's built-in exceptions (3.14's hierarchy, without the groups, which are classes of
// stdlib/snakehead_groups.py): each a class with its descriptor, so that `except LookupError` is is_instance.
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

// The class of a kind.
const Descriptor* fault_class(FaultKind kind);

// -- making and raising them ----------------------------------------------------------------
//
// The returning raise family (question 1): each makes the exception, leaves it pending and
// returns; the caller tests (snakehead::raised(), or its own result). They do not jump. A
// runtime function that can raise says so with SNAKEHEAD_RAISES (rule 3 of "a test left out").

// e.args = (text,), or () for an empty text: what a built-in exception made from a message has.
void set_text_args(BaseException* e, const char* text, std::size_t size);
// e.args = (text,), the very str
void set_str_args(BaseException* e, const class str& text);

namespace detail {
// What a codec's UnicodeDecodeError or UnicodeEncodeError holds, staged with its message (the
// bytes decoded or the str encoded, as UTF-8, and the positions in bytes or code points) and put
// into the exception object when it is made (fill_unicode_error; bytes.cpp).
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
// on the cold path only.
template <class Build>
SNAKEHEAD_RAISES SNAKEHEAD_INLINE void raise_built(FaultKind kind, Build build)
{
    const auto text = build();
    if (!raised())   // (a repr in it may have raised: that one stays)
        raise_kind(kind, text.data(), text.size());
}
// KeyError(key): args = (key,), the key itself (any.hpp boxes it: raise_key_error(box(k)))
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_key_error(const Any& key);

// The traceback entry of a frame the pending exception passes (question 3): a new Traceback in
// front of its chain, as CPython's PyTraceBack_Here. f is the frame's constant (a library frame
// has none and adds no entry).
SNAKEHEAD_COLD void tb_here(const Function* f, std::int32_t line);

// The frames of e's traceback as the report shows them, outermost first: f(data, name, file, line)
// for each.
void each_traceback_frame(const BaseException* e, void (*f)(void* data, const char* name, const char* file, std::int32_t line),
                          void* data);

// The exception that left the last host entry on this thread (null if it ended normally or was
// stopped): the entry's Outcome, for hosts still on guarded_call. Rooted until
// the next host entry starts or restart().
BaseException* fault_exception();

}  // namespace snakehead
