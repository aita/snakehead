(* C++ spellings of Python names: keywords get a trailing underscore. *)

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
    (* macros of the C and C++ standard headers *)
    "NULL"; "EOF"; "errno"; "assert"; "stdin"; "stdout"; "stderr"; "offsetof"; "setjmp"; "longjmp";
    "va_start"; "va_arg"; "va_end"; "va_copy"; "BUFSIZ"; "FILENAME_MAX"; "CHAR_BIT"; "RAND_MAX";
    "EXIT_SUCCESS"; "EXIT_FAILURE"; "CLOCKS_PER_SEC"; "SIZE_MAX"; "PTRDIFF_MAX"; "WCHAR_MAX";
    "INT8_MIN"; "INT8_MAX"; "INT16_MIN"; "INT16_MAX"; "INT32_MIN"; "INT32_MAX"; "INT64_MIN"; "INT64_MAX";
    "UINT8_MAX"; "UINT16_MAX"; "UINT32_MAX"; "UINT64_MAX"; "INT_MIN"; "INT_MAX"; "UINT_MAX";
    "LONG_MIN"; "LONG_MAX"; "LLONG_MIN"; "LLONG_MAX"; "HUGE_VAL"; "INFINITY"; "NAN"; "EDOM"; "ERANGE" ]

(* C++ reserves names beginning with an underscore and a capital letter, or
   with two underscores: Python's private names of that form move their leading
   underscores to the end (_OFFSET -> OFFSET_). *)
let reserved name =
  let n = String.length name in
  n >= 2 && name.[0] = '_' && (name.[1] = '_' || (name.[1] >= 'A' && name.[1] <= 'Z'))

(* The locals the compiler makes itself (Context.Hidden) are named with a leading '$', which
   no Python name holds, so the checker's scopes never mix them with a program's names. In C++
   they begin with "__snakehead_", which no Python name becomes: a name with two leading
   underscores moves them to the end (below), and only a name of underscores alone keeps them
   in front. *)
let hidden s = "$" ^ s

let is_hidden name = name <> "" && name.[0] = '$'

let cpp name =
  if is_hidden name then "__snakehead_" ^ String.sub name 1 (String.length name - 1)
  else if List.mem name cpp_keywords then name ^ "_"
  else if reserved name then begin
    let k = ref 0 in
    while !k < String.length name && name.[!k] = '_' do incr k done;
    String.sub name !k (String.length name - !k) ^ String.make !k '_'
  end else name
