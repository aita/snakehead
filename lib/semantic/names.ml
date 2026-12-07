(* C++ spellings of Python names, one to one (cpp below): keywords get a trailing underscore,
   reserved names move their leading underscores to the end, and the names those forms could
   meet are escaped; the compiler's own locals (hidden) have a prefix of their own. *)

let cpp_keywords =
  [ "alignas"; "alignof"; "and"; "and_eq"; "asm"; "auto"; "bitand"; "bitor"; "bool"; "break";
    "case"; "catch"; "char"; "char8_t"; "char16_t"; "char32_t"; "class"; "compl"; "concept";
    "const"; "consteval"; "constexpr"; "constinit"; "const_cast"; "continue"; "co_await";
    "co_return"; "co_yield"; "decltype"; "default"; "delete"; "do"; "double"; "dynamic_cast";
    "else"; "enum"; "explicit"; "export"; "extern"; "false"; "float"; "for"; "friend"; "goto";
    "if"; "import"; "inline"; "int"; "long"; "module"; "mutable"; "namespace"; "new";
    "noexcept"; "not"; "not_eq"; "nullptr"; "operator"; "or"; "or_eq"; "private"; "protected";
    "public"; "register"; "reinterpret_cast"; "requires"; "return"; "short"; "signed"; "sizeof";
    "static"; "static_assert"; "static_cast"; "struct"; "switch"; "template"; "this";
    "thread_local"; "throw"; "true"; "try"; "typedef"; "typeid"; "typename"; "union";
    "unsigned"; "using"; "virtual"; "void"; "volatile"; "wchar_t"; "while"; "xor"; "xor_eq";
    (* names the generated code itself uses *)
    "snakehead"; "std"; "state"; "out"; "descriptor"; "type";
    (* the test macros (snakehead/check.hpp) *)
    "SNK_FRAME"; "SNK_LIB_FRAME"; "SNK_ENTER"; "SNK_ENTER_POLL"; "SNK_SAFEPOINT"; "SNK_POLL"; "SNK_CHECK"; "SNK_REQUIRE"; "SNK_PASS"; "SNK_RAISE";
    (* members every class struct has *)
    "gc_type"; "trace_fields";
    (* macros of the C and C++ standard headers *)
    "NULL"; "EOF"; "errno"; "assert"; "stdin"; "stdout"; "stderr"; "offsetof"; "setjmp"; "longjmp";
    "va_start"; "va_arg"; "va_end"; "va_copy"; "BUFSIZ"; "FILENAME_MAX"; "CHAR_BIT"; "RAND_MAX";
    "EXIT_SUCCESS"; "EXIT_FAILURE"; "CLOCKS_PER_SEC"; "SIZE_MAX"; "PTRDIFF_MAX"; "WCHAR_MAX";
    "INT8_MIN"; "INT8_MAX"; "INT16_MIN"; "INT16_MAX"; "INT32_MIN"; "INT32_MAX"; "INT64_MIN"; "INT64_MAX";
    "UINT8_MAX"; "UINT16_MAX"; "UINT32_MAX"; "UINT64_MAX"; "INT_MIN"; "INT_MAX"; "UINT_MAX";
    "LONG_MIN"; "LONG_MAX"; "LLONG_MIN"; "LLONG_MAX"; "HUGE_VAL"; "INFINITY"; "NAN"; "EDOM"; "ERANGE" ]

(* C++ reserves names beginning with an underscore and a capital letter, and names holding
   two underscores anywhere: Python's private names beginning so move their leading
   underscores to the end (_OFFSET -> OFFSET_). A name holding "__" elsewhere (x__, the
   escape below) is reserved too; the compilers accept it, as they accept "__snk_". *)
let reserved name =
  let n = String.length name in
  n >= 2 && name.[0] = '_' && (name.[1] = '_' || (name.[1] >= 'A' && name.[1] <= 'Z'))

(* The locals the compiler makes itself (Context.Hidden) are named with a leading '$', which
   no Python name holds, so the checker's scopes never mix them with a program's names. In C++
   they begin with "__snk_", which no Python name becomes but through the escape below
   ("__snk_u_"; no hidden name begins with "u_"): a name with two leading underscores moves
   them to the end (below), and only a name of underscores alone keeps them in front. *)
let hidden s = "$" ^ s

let is_hidden name = name <> "" && name.[0] = '$'

let is_upper c = c >= 'A' && c <= 'Z'

(* The C++ keywords no Python name spells (Python's own keywords): their underscored forms
   (and_, class_) meet nothing. *)
let python_keywords = [ "and"; "assert"; "break"; "class"; "continue"; "else"; "for"; "if"; "import"; "not"; "or"; "return"; "try"; "while" ]

let keyword_name stem = List.mem stem cpp_keywords && not (List.mem stem python_keywords)

(* The stems of the members a struct the compiler writes gets: a class's for its dunder methods
   and the methods @dataclass generates (Lexpr.method_cpp_name: __repr__ -> repr_, __init__ ->
   init_; the comparisons lt_ ... ge_), "keys" for a TypedDict's field keys_, and "self" for a
   closure's field self_ holding the captured self. A program's own name spelled so
   (repr_, self_) is escaped, so it meets none of them. Keep in sync with
   Lexpr.method_cpp_name. *)
let member_stems =
  [ "init"; "repr"; "str"; "format"; "eq"; "hash"; "lt"; "le"; "gt"; "ge"; "enter"; "exit";
    "post_init"; "keys"; "self";
    (* the locals a frame of the test macros declares: fn_, snk_ret_, snk_fn_, depth_, and
       snk_onward_ (a method the runtime calls) *)
    "fn"; "snk_ret"; "snk_fn"; "depth"; "snk_onward";
    (* a generator's members of the runtime's base (generators.hpp): exc_, caller_exc_ *)
    "exc"; "caller_exc" ]

(* The C++ name of a Python name, one to one. Most names keep their spelling; a keyword
   takes a trailing underscore (type -> type_); a reserved name moves its leading underscores
   to the end (_OFFSET -> OFFSET_, __pin -> pin__). The names those forms could meet, or that
   would not be identifiers, are escaped instead: a name ending in two underscores (x__,
   against __x); a name ending in one whose stem is a keyword a Python name can spell or
   begins with a capital (type_, OFFSET_); a reserved name ending in an underscore (__init__,
   __x_ against ___x), whose stem is a keyword (_NULL) or begins with a digit (__1, not 1__);
   a member's name a struct the compiler writes gets (repr_, member_stems). They become
   "__snk_u_" and the name, which no other name becomes. *)
let cpp name =
  let len = String.length name in
  let a = ref 0 in
  while !a < len && name.[!a] = '_' do incr a done;
  let b = ref 0 in
  while !b < len - !a && name.[len - 1 - !b] = '_' do incr b done;
  let a = !a and b = !b in
  let stem = if a = len then "" else String.sub name a (len - a - b) in
  let escaped () = "__snk_u_" ^ name in
  if is_hidden name then "__snk_" ^ String.sub name 1 (len - 1)
  else if a = len then name
  else if reserved name then
    if b > 0 || keyword_name stem || (stem.[0] >= '0' && stem.[0] <= '9') then escaped ()
    else stem ^ String.make a '_'
  else if a > 0 then name
  else if b = 0 then (if List.mem name cpp_keywords then name ^ "_" else name)
  else if b >= 2 || is_upper stem.[0] || keyword_name stem || (b = 1 && List.mem stem member_stems) then escaped ()
  else name
