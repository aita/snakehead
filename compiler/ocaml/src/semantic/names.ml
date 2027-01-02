(* SPDX-License-Identifier: MIT *)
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
    (* functions it calls unqualified (argument-dependent lookup), which a member would hide *)
    "repr_text"; "to_text";
    (* members every class struct has *)
    "gc_type"; "trace_fields";
    (* the runtime's base of every class: within a class its name is that base, not a class of the module *)
    "Object";
    (* a function of the C library the macros below do not cover *)
    "longjmp";
    (* MSVC's own keywords, which it reads with one underscore too (`_leave` is its `__leave`) *)
    "_alignof"; "_asm"; "_assume"; "_based"; "_builtin_alignof"; "_cdecl"; "_clrcall"; "_declspec"; "_event"; "_except";
    "_fastcall"; "_finally"; "_forceinline"; "_hook"; "_identifier"; "_if_exists"; "_if_not_exists"; "_inline"; "_int8";
    "_int16"; "_int32"; "_int64"; "_interface"; "_leave"; "_multiple_inheritance"; "_noop"; "_pragma"; "_ptr32"; "_ptr64";
    "_raise"; "_single_inheritance"; "_sptr"; "_stdcall"; "_super"; "_thiscall"; "_try"; "_unaligned"; "_unhook"; "_uptr";
    "_uuidof"; "_vectorcall"; "_virtual_inheritance"; "_w64" ]

(* The preprocessor macros of the headers the generated code and the runtime include: a
   name of one is escaped as a keyword is, since a macro replaces the identifier wherever it is
   written (`M_PI`, `DBL_MAX`, `EINVAL`, `SEEK_SET`, `stdin`). The list is generated
   (tools/gen_c_macros.sh). *)
let macros : (string, unit) Hashtbl.t =
  let t = Hashtbl.create 4096 in
  List.iter (fun n -> Hashtbl.replace t n ()) C_macros.names;
  t

let keywords : (string, unit) Hashtbl.t =
  let t = Hashtbl.create 256 in
  List.iter (fun n -> Hashtbl.replace t n ()) cpp_keywords;
  t

(* (SNK_...: the macros of generated code, snakehead/check.hpp) *)
let is_cpp_keyword name = Hashtbl.mem keywords name || Hashtbl.mem macros name || String.starts_with ~prefix:"SNK_" name

(* C++ reserves ([lex.name]) every identifier holding "__" anywhere and every one beginning
   with an underscore and a capital letter (and, at global scope, one beginning with an
   underscore). The generated C++ uses none of them: a Python name of such a form is
   escaped (cpp below), the compiler's own names have the prefix "snk_h_", and a Python name that
   begins with "snk_" is escaped too, so that it meets none of the compiler's names. *)
let reserved name =
  let n = String.length name in
  n >= 2 && name.[0] = '_' && (name.[1] = '_' || (name.[1] >= 'A' && name.[1] <= 'Z'))

(* The prefixes of the names the compiler makes (hidden_prefix) and of the escaped Python names
   (escape_prefix), the only C++ names that begin with "snk_" but the runtime's own (snk_ret_,
   snk_fn_ and snk_named_ of snakehead/check.hpp's macros, none beginning with these two). *)
(* What a read of a name that a module does not have calls, in dynamic code (Semantic.Front.absent) *)
let module_attribute = "module attribute"
(* ... and to note what isinstance() looks for in a Protocol of dynamic code (Syntax.Dyn_protocols.noted) *)
let protocol = "protocol of dynamic code"
let protocol_instance = "isinstance of a protocol"

(* ... and what a call of an abstract class as a value raises (Check.check_module) *)
let abstract = "abstract class of dynamic code"

(* ... and that a class is a copy of another, one of several bases of a class (Syntax.Several_bases) *)
let copied = "copy of a class of dynamic code"

let hidden_prefix = "snk_h_"
let escape_prefix = "snk_u_"

(* A spelling of [s] without "__" and without a leading underscore, one to one: an underscore that
   follows a letter or digit stays, any other (a leading one, the second and later of a run) is
   "Zu", a '$' (in the name of a variable the compiler makes beside a function: Dynamic.default_var) is
   "Zd", a '.' (of a class defined inside another, `A.B`: Syntax.Nested) is "Zp", the "<" and ">" of one
   defined inside a function (`f.<locals>.C`: Syntax.Local_classes) are "Zf" and "Zg", what an instance of a generic Protocol has in its
   name (`Source[int]`: Types.protocol_instance) is another letter after a 'Z' and a 'Z' is "ZZ" (`__init__` -> `ZuZuinit_Zu`, `x__y` -> `x_Zuy`). Decoding reads "ZZ" as
   Z, "Zu" as an underscore, "Zd" as a '$' and anything else as itself. *)
let spell s =
  let b = Buffer.create (String.length s + 4) in
  String.iteri (fun i c ->
      match c with
      | 'Z' -> Buffer.add_string b "ZZ"
      | '_' when i > 0 && s.[i - 1] <> '_' -> Buffer.add_char b '_'
      | '_' -> Buffer.add_string b "Zu"
      | '$' -> Buffer.add_string b "Zd"
      | '.' -> Buffer.add_string b "Zp"
      | '<' -> Buffer.add_string b "Zf"
      | '>' -> Buffer.add_string b "Zg"
      | '[' -> Buffer.add_string b "Zl"
      | ']' -> Buffer.add_string b "Zr"
      | ',' -> Buffer.add_string b "Zc"
      | '|' -> Buffer.add_string b "Zo"
      | '(' -> Buffer.add_string b "Zi"
      | ')' -> Buffer.add_string b "Zj"
      | '*' -> Buffer.add_string b "Zm"
      | '\'' | '"' -> Buffer.add_string b "Zq"
      | ' ' -> ()
      | c -> Buffer.add_char b c) s;
  Buffer.contents b

(* A Python name's escaped C++ form: "snk_u_" and the name spelled without "__" (spell), which no
   name but an escaped one becomes. *)
let escape name = escape_prefix ^ spell name

(* The locals the compiler makes itself (Context.Hidden) are named with a leading '$', which
   no Python name holds, so the checker's scopes never mix them with a program's names. In C++
   they are "snk_h_" and the rest spelled without "__" (spell: a hidden name may hold a Python
   name's C++ form, `$v___12_8` for a comprehension's `_`), which no Python name becomes: a name
   beginning with "snk_" is escaped (cpp below). *)
let hidden s = "$" ^ s

(* The function a standard module's [f] is called through where dynamic code holds it as a value
   (Check.called_as_value), and the name CPython shows for it: f's *)
let value_of ~fmod f = hidden ("called_" ^ f ^ "_of_" ^ fmod)
let shown name =
  let prefix = hidden "called_" in
  let n = String.length prefix in
  if not (String.starts_with ~prefix name) then Syntax.Redefined.written_name name
  else
    let rec cut i = if i <= n then String.length name else if String.length name - i >= 4 && String.sub name i 4 = "_of_" then i else cut (i - 1) in
    String.sub name n (cut (String.length name) - n)

let is_hidden name = name <> "" && name.[0] = '$'

(* A temporary an assignment expression made (Hold, Narrow, Check.check_walrus): of an operand read
   before it, or of the value it binds *)
let holds_operand name =
  List.exists (fun what -> String.starts_with ~prefix:(hidden what) name) [ "held"; "bound_value"; "walrus" ]

(* Whether a function of this name is the compiler's own: not the def of a generic overload, the
   program's code under a hidden name (Syntax.Overloads.variants) *)
let is_made name = (is_hidden name && not (String.starts_with ~prefix:"$ov" name)) || String.starts_with ~prefix:Syntax.Made.in_loop name

(* A C++ name the compiler composes: [a], an underscore and [b], where a run of underscores at
   the joint (a keyword's int_ and _set_, a class Node_ from _Node and _hooks_) keeps its first
   and spells the others "Zu", so it holds no "__": int_Zuset_, Node_Zuhooks_. *)
let join a b =
  let s = a ^ "_" ^ b in
  let out = Buffer.create (String.length s + 2) in
  String.iteri (fun i c -> if c = '_' && i > 0 && s.[i - 1] = '_' then Buffer.add_string out "Zu" else Buffer.add_char out c) s;
  Buffer.contents out

let is_upper c = c >= 'A' && c <= 'Z'

(* The C++ keywords no Python name spells (Python's own keywords): their underscored forms
   (and_, class_) meet nothing. *)
let python_keywords = [ "and"; "assert"; "break"; "class"; "continue"; "else"; "for"; "if"; "import"; "not"; "or"; "return"; "try"; "while" ]

let keyword_name stem = is_cpp_keyword stem && not (List.mem stem python_keywords)

(* The stems of the members a struct the compiler writes gets: a class's for its dunder methods
   and the methods @dataclass generates (Lexpr.method_cpp_name: __repr__ -> repr_, __init__ ->
   init_; the comparisons lt_ ... ge_), "keys" for a TypedDict's field keys_, and "self" for a
   closure's field self_ holding the captured self. A program's own name spelled so
   (repr_, self_) is escaped, so it meets none of them. Keep in sync with
   Lexpr.method_cpp_name. *)
let member_stems =
  [ "init"; "repr"; "str"; "format"; "eq"; "ne"; "hash"; "lt"; "le"; "gt"; "ge"; "enter"; "exit";
    "post_init"; "keys"; "self";
    (* the locals a frame of the test macros declares: fn_, snk_ret_, snk_fn_, depth_ *)
    "fn"; "snk_ret"; "snk_fn"; "depth";
    (* a generator's members of the runtime's base (generators.hpp): exc_, caller_exc_ *)
    "exc"; "caller_exc";
    (* the locals a generated dunder declares (Decls.generated_guard, repr_running):
       recursion_depth_, repr_running_ *)
    "recursion_depth"; "repr_running";
    (* the functions beside an Enum, a union or a NamedTuple, called unqualified (Enum_cpp, Decls) *)
    "enum_name"; "enum_value"; "enum_index"; "enum_members"; "enum_missing"; "enum_name_index"; "enum_name_or_none";
    "enum_value_members"; "enum_flag_name"; "enum_invert"; "enum_contains"; "enum_bit_count"; "union_text"; "union_repr"; "as_tuple" ]

(* The C++ name of a Python name, one to one. Most names keep their spelling; a
   keyword takes a trailing underscore (type -> type_); a name with one leading underscore and a
   capital moves it to the end (_OFFSET -> OFFSET_). The names those forms could meet, and those
   C++ reserves, are escaped instead (escape: "snk_u_" and the name spelled without "__"): a name
   with two leading underscores (__pin, __init__), with "__" inside (a__b) or at the end (x__,
   _x__), of two or more underscores alone (__); a name ending in one underscore whose stem is a
   keyword a Python name can spell or begins with a capital (type_, OFFSET_); one with a leading
   underscore and a capital whose stem is a keyword (_NULL) or that ends in an underscore (_X_);
   a member's name a struct the compiler writes gets (repr_, member_stems); and a name beginning
   with "snk_", the compiler's own prefix (snk_h_, snk_u_). The result holds no "__" and never
   begins with an underscore and a capital. *)
(* An instance of a generic Protocol, `Source[int]` (Types.protocol_instance): Source_int_, where its parts have no underscore and it
   begins with a capital, so that no name of a program has that form (one that ends in an underscore is escaped, below) *)
let instance name =
  if not (String.contains name '[') then None
  else if is_upper name.[0] && String.for_all (fun c -> (c >= 'a' && c <= 'z') || is_upper c || (c >= '0' && c <= '9') || List.mem c [ '['; ']'; ','; ' '; '|' ]) name then begin
    let b = Buffer.create (String.length name) in
    String.iter (fun c ->
        if List.mem c [ '['; ']'; ','; ' '; '|' ] then (if Buffer.nth b (Buffer.length b - 1) <> '_' then Buffer.add_char b '_') else Buffer.add_char b c) name;
    Some (Buffer.contents b)
  end
  else Some (escape name)

let cpp name =
  (* (a program's own name that would meet the C++ of one with the mark) *)
  if Syntax.Own_member.meets name then escape name else
  match instance name with Some made -> made | None ->
  let name = Syntax.Own_member.written ~with_:(if is_hidden name then "$own" else "_") name in
  let len = String.length name in
  let a = ref 0 in
  while !a < len && name.[!a] = '_' do incr a done;
  let b = ref 0 in
  while !b < len - !a && name.[len - 1 - !b] = '_' do incr b done;
  let a = !a and b = !b in
  let stem = if a = len then "" else String.sub name a (len - a - b) in
  let has_double s =
    let r = ref false in
    String.iteri (fun i c -> if c = '_' && i > 0 && s.[i - 1] = '_' then r := true) s;
    !r in
  if is_hidden name then hidden_prefix ^ spell (String.sub name 1 (len - 1))
  else if a = len then (if len = 1 then name else escape name)
  else if a >= 2 || b >= 2 || has_double stem || String.contains name '$' || String.contains name '.' || String.starts_with ~prefix:"snk_" name then escape name
  else if reserved name then
    if b > 0 || keyword_name stem then escape name
    else stem ^ "_"
  else if a > 0 then (if a = 1 && b = 0 && is_cpp_keyword name then escape name else name)   (* _environ, _doserrno *)
  else if b = 0 then (if is_cpp_keyword name then name ^ "_" else name)
  else if is_upper stem.[0] || keyword_name stem || List.mem stem member_stems then escape name
  else name

(* The C++ names of the program's classes, enums and constants that something inside a struct or a function
   of the program's is named too (a field, a method, a parameter, a local, a type parameter): C++
   would take the name for that one where the type or the constant is meant (Cnames.note_hidden_types fills it
   before the lowering), each with its module. *)
let hidden_types : (string * string, unit) Hashtbl.t = Hashtbl.create 4

(* The C++ name of a class or an enum of the module [md]: a name of the compiler's own where its usual one is hidden *)
let type_cpp ~md name =
  let n = cpp name in
  if Hashtbl.mem hidden_types (md, n) then hidden_prefix ^ "type_" ^ spell name else n

(* The flag of a local that may be read before it is set (Unset_locals) *)
let set_flag name = hidden ("is_set_" ^ name)
let is_set_flag name = String.starts_with ~prefix:(hidden "is_set_") name
