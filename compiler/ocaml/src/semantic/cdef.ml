(* SPDX-License-Identifier: MIT *)
(* The C declarations of a cffi build file's `ffibuilder.cdef("""...""")` (
   tier 1; docs/hosts.md, "snakehead.ffi"): cffi's cdef grammar, read without a C compiler
   and without a preprocessor. It reads functions and typedefs of scalar types, char, pointers
   and arrays, structs, unions, enums and integer constants; everything else of cffi's grammar is an error that says what brings it. The C
   types a program names in a string (ffi.new("int *")) are read by the same parser
   ([parse_type]).

   The declarations are the program's view of the library: the C translation unit the build
   compiles for the module (Ffi.c_unit) checks each of them against the real header, so a cdef
   that does not match the library does not build. *)

module A = Syntax.Ast

let error = Syntax.Diag.error

(* -- the types ------------------------------------------------------------------- *)

type kind = KInt | KFloat | KBool | KChar  (** char: a bytes of length 1 *)

(* A C type: what it is, whether it is const (which the C translation unit spells and cffi's
   names leave out), and the typedef it was written as, which the C translation unit spells
   (the header defines it). *)
type ctype = { d : desc; const : bool; alias : string option }

and desc =
  | Void
  | Scalar of string * string * kind  (** its name in cffi (and in C), its C++ spelling, what Python value it is *)
  | Ptr of ctype
  | Arr of ctype * int option  (** T[n]; T[] *)
  | Rec of record  (** a struct or a union *)
  | Fn of ctype * ctype list  (** a function's result and parameters: behind a pointer *)

(* A struct or a union: its name in C (`struct point`, or the typedef's of an anonymous or an
   opaque one), the generated module it is of (Ffi.read_build_file sets it), and its members, None
   where the cdef does not give them (an opaque struct). [partial]: the cdef leaves some out
   (`...;`). A record may hold a pointer to itself: compare types by their names ([show]). *)
and record = { mutable rname : string; mutable rmod : string; union : bool; mutable members : member list option; mutable partial : bool;
               mutable rloc : A.loc }

and member = { mname : string; mty : ctype; mloc : A.loc }

let new_record ?(union = false) rname = { rname; rmod = ""; union; members = None; partial = false; rloc = A.no_loc }

let plain d = { d; const = false; alias = None }
let scalar c cpp kind = plain (Scalar (c, cpp, kind))
let char_ = scalar "char" "char" KChar

(* An enum is the integer type C compilers give it, under its own name (`enum color`, or the
   typedef's of an anonymous one): an int with a negative value; without one, what the target's
   compilers take, which the C++ compiler knows (ffi.hpp: enum_int). *)
let enum_int = "snakehead::ffi::enum_int"
let enum name ~signed = scalar name (if signed then "int" else enum_int) KInt
(* one with a value past 32 bits, which C compilers make a long or refuse: its constants are read, and it is no type here *)
let wide_enum = "a wide enum"
let is_enum t = match t.d with Scalar (n, c, KInt) -> c = wide_enum || c = enum_int || ((c = "int" || c = "unsigned int") && n <> c) | _ -> false
let void = plain Void

(* [t] without the cdef's typedefs, for C that does not have them; an enum as its integer type *)
let rec bare t =
  let d = match t.d with
    | Scalar _ when is_enum t -> (match t.d with Scalar (_, c, k) -> Scalar (c, c, k) | d -> d)
    | (Void | Scalar _ | Rec _) as d -> d
    | Ptr b -> Ptr (bare b)
    | Arr (b, n) -> Arr (bare b, n)
    | Fn (r, xs) -> Fn (bare r, List.map bare xs) in
  { t with d; alias = None }

(* cffi's name of a type (`int *`, `char[]`, `int( * )(int, void * )`), in two parts around where
   a declared name would stand. *)
let rec name_parts t =
  match t.d with
  | Void -> ("void", "")
  | Scalar (n, _, _) -> (n, "")
  | Rec r -> (r.rname, "")
  | Ptr b ->
    let p, s = name_parts b in
    (match b.d with Arr _ | Fn _ -> (p ^ "(*", ")" ^ s) | _ -> (p ^ " *", s))
  | Arr (b, n) -> let p, s = name_parts b in (p, "[" ^ (match n with Some n -> string_of_int n | None -> "") ^ "]" ^ s)
  | Fn (r, args) -> let p, s = name_parts r in (p, "(" ^ String.concat ", " (List.map show args) ^ ")" ^ s)

and show t = let p, s = name_parts t in p ^ s

(* A declaration of [inner] (a name, or "") as a [t]: in C, as the cdef wrote it (typedefs by
   their names, const kept); in C++, for generated code, which knows no struct (a void) and no
   typedef of the header's. *)
let rec declare_as ~cpp t inner =
  let q = if t.const then "const " else "" in
  let word w = q ^ w ^ (if inner = "" then "" else " " ^ inner) in
  match (t.alias, t.d) with
  | Some n, _ when not cpp -> word n
  | _, Void -> word "void"
  | _, Scalar (c, c', _) -> word (if cpp then c' else c)
  | _, Rec r -> word (if cpp then "void" else r.rname)
  | _, Ptr b ->
    let i = "*" ^ (if t.const then "const " else "") ^ inner in
    (match (b.alias, b.d) with
     | Some _, _ when not cpp -> declare_as ~cpp b i
     | _, (Arr _ | Fn _) -> declare_as ~cpp b ("(" ^ i ^ ")")
     | _ -> declare_as ~cpp b i)
  | _, Arr (b, n) -> declare_as ~cpp b (inner ^ "[" ^ (match n with Some n -> string_of_int n | None -> "") ^ "]")
  | _, Fn (r, args) ->
    declare_as ~cpp r (inner ^ "(" ^ (match args with [] -> "void" | ts -> String.concat ", " (List.map (fun a -> declare_as ~cpp a "") ts)) ^ ")")

let c_name t = declare_as ~cpp:false t ""
let cpp_name t = declare_as ~cpp:true t ""

(* The integer, floating and boolean types of cffi's grammar, by their canonical C spelling;
   the standard typedefs cffi knows (<stdint.h>, <stddef.h>), by their names. *)
let standard_names = [
  ("int8_t", "std::int8_t"); ("int16_t", "std::int16_t"); ("int32_t", "std::int32_t"); ("int64_t", "std::int64_t");
  ("uint8_t", "std::uint8_t"); ("uint16_t", "std::uint16_t"); ("uint32_t", "std::uint32_t"); ("uint64_t", "std::uint64_t");
  ("intptr_t", "std::intptr_t"); ("uintptr_t", "std::uintptr_t"); ("size_t", "std::size_t"); ("ptrdiff_t", "std::ptrdiff_t");
  ("intmax_t", "std::intmax_t"); ("uintmax_t", "std::uintmax_t");
]

(* The names cffi knows that this step does not take, with why. *)
let later_names = [
  ("wchar_t", "wchar_t, char16_t and char32_t are str of length 1 in cffi, which is not implemented yet");
  ("char16_t", "wchar_t, char16_t and char32_t are str of length 1 in cffi, which is not implemented yet");
  ("char32_t", "wchar_t, char16_t and char32_t are str of length 1 in cffi, which is not implemented yet");
  ("ssize_t", "ssize_t is not a standard C type (Windows has none): use ptrdiff_t");
  ("va_list", "va_list and variadic functions are not supported");
]

(* -- the tokens ------------------------------------------------------------------ *)

type tok =
  | Id of string
  | Num of string
  | Str of string
  | Punct of string  (** ( ) [ ] { } , ; * = ... and any other character *)
  | Hash  (** a # starting a line: a directive *)

(* The declarations' text and where it is in the build file: the literal's location and how
   many columns its prefix and opening quotes take (its first line is after them). *)
type source = { text : string; at : A.loc; skip : int }

(* The text's tokens, each with its location in the build file. Comments are dropped; a
   directive is Hash followed by the rest of its line's tokens. *)
let tokens (src : source) : (tok * A.loc) list =
  let s = src.text in
  let n = String.length s in
  let out = ref [] in
  let line = ref 0 and line_start = ref 0 in
  let loc_at i =
    let col = i - !line_start in
    let l = src.at.line + !line in
    let col = if !line = 0 then src.at.col + src.skip + col else col in
    { A.line = l; col; end_line = l; end_col = col + 1 } in
  let push t i = out := (t, loc_at i) :: !out in
  let newline i = incr line; line_start := i + 1 in
  let is_id c = c = '_' || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') in
  let at_line_start = ref true in
  let i = ref 0 in
  while !i < n do
    let c = s.[!i] in
    if c = '\n' then (newline !i; at_line_start := true; incr i)
    else if c = ' ' || c = '\t' || c = '\r' then incr i
    else if c = '/' && !i + 1 < n && s.[!i + 1] = '/' then begin
      while !i < n && s.[!i] <> '\n' do incr i done
    end
    else if c = '/' && !i + 1 < n && s.[!i + 1] = '*' then begin
      let start = !i in
      i := !i + 2;
      while !i + 1 < n && not (s.[!i] = '*' && s.[!i + 1] = '/') do
        if s.[!i] = '\n' then newline !i;
        incr i
      done;
      if !i + 1 >= n then error (loc_at start) "cdef: a comment is not closed";
      i := !i + 2
    end
    else begin
      let start = !i in
      let first = !at_line_start in
      at_line_start := false;
      if c = '#' && first then (push Hash start; incr i)
      else if c = '"' then begin
        incr i;
        while !i < n && s.[!i] <> '"' && s.[!i] <> '\n' do incr i done;
        if !i >= n || s.[!i] <> '"' then error (loc_at start) "cdef: a string is not closed";
        push (Str (String.sub s (start + 1) (!i - start - 1))) start;
        incr i
      end
      else if c >= '0' && c <= '9' then begin
        while !i < n && (is_id s.[!i] || s.[!i] = '.') do incr i done;
        push (Num (String.sub s start (!i - start))) start
      end
      else if is_id c then begin
        while !i < n && is_id s.[!i] do incr i done;
        push (Id (String.sub s start (!i - start))) start
      end
      else if c = '.' && !i + 2 < n && s.[!i + 1] = '.' && s.[!i + 2] = '.' then (push (Punct "...") start; i := !i + 3)
      else (push (Punct (String.make 1 c)) start; incr i)
    end
  done;
  List.rev !out

(* -- the declarations ------------------------------------------------------------- *)

type fn = {
  name : string;
  ret : ctype;
  args : ctype list;
  floc : A.loc;  (** the declaration, in the build file *)
}

(* A typedef of the cdef: its name, the type it names (as the cdef spells it) and where it is.
   The C translation unit checks each against the header (Ffi.c_unit), as it checks each
   function. *)
type tdef = { tname : string; base : ctype; tloc : A.loc }

(* An integer constant, which lib.NAME reads: a #define's, an enumerator, a `static const int`.
   [value]: what the cdef says, which the C translation unit checks; None: what the header says
   (`...`), read when the program runs. [ctype]: of one that is no integer (`static const double PI;`,
   `static char *const NAME;`), which the header gives. *)
type const = { cname : string; value : int64 option; ctype : ctype option; cloc : A.loc }

(* An enum of the cdef: its name in C, whether one of its values is negative (as far as the cdef
   says, which the C translation unit checks) *)
type enum_ = { ename : string; signed : bool; enumerators : string list; eloc : A.loc }

(* A function `extern "Python"` declares: C code calls it, the program defines it with
   @ffi.def_extern(). [exported]: "Python+C", which other C units may call (not static). *)
type callback = { cfn : fn; exported : bool }

type decls = { fns : fn list; callbacks : callback list; tdefs : tdef list; consts : const list; enums : enum_ list }

(* Whether the C compiler, and so a program, cannot make a value of [t]: its size is not known. *)
let unsized t = match t.d with Void | Fn _ -> true | Rec r -> r.members = None | Scalar _ | Ptr _ | Arr _ -> false

(* What the cdef() calls of one build file declare, which each of them and the C types the
   program names (ffi.new("point_t *")) see. *)
type env = {
  no_source : bool;  (** the build file's module has no C source (Ffi.cmod): an enum's type is cffi's own, not the C compiler's *)
  typedefs : (string, ctype) Hashtbl.t;
  records : (string, record) Hashtbl.t;  (** by name: `struct point` *)
  declared : (string, unit) Hashtbl.t;  (** functions, typedefs and constants, each declared once *)
  values : (string, int64 option) Hashtbl.t;  (** the constants, which array lengths and enumerators may name *)
  enumerations : (string, ctype) Hashtbl.t;  (** the enums, by their names in C *)
  mutable found_consts : const list;  (** what base_type met inside declarations, last first *)
  mutable found_enums : enum_ list;
  mutable last_enumerators : string list;  (** of the last enum without a tag, which its typedef names *)
  mutable defined : record list;  (** the records with members, last first: a member's before its holder's *)
}

let declare env n l =
  if Hashtbl.mem env.declared n then error l "cdef: %s is declared twice" n;
  Hashtbl.replace env.declared n ()

let add_const env cname value cloc =
  declare env cname cloc;
  Hashtbl.replace env.values cname value;
  env.found_consts <- { cname; value; ctype = None; cloc } :: env.found_consts

(* a constant that is no integer *)
let add_value env cname t cloc =
  declare env cname cloc;
  env.found_consts <- { cname; value = None; ctype = Some { t with const = false }; cloc } :: env.found_consts

let new_env ?(no_source = false) () =
  let typedefs = Hashtbl.create 8 in
  (* cffi knows FILE: an opaque struct *)
  Hashtbl.replace typedefs "FILE" { (plain (Rec (new_record "FILE"))) with alias = Some "FILE" };
  { no_source; typedefs; records = Hashtbl.create 8; declared = Hashtbl.create 16; values = Hashtbl.create 16;
    enumerations = Hashtbl.create 4; found_consts = []; found_enums = []; last_enumerators = []; defined = [] }

let show_tok = function
  | Id s | Num s -> s
  | Str s -> Printf.sprintf "\"%s\"" s
  | Punct p -> p
  | Hash -> "#"

(* The parser's state: the tokens left. *)
type st = { mutable toks : (tok * A.loc) list; at : A.loc; env : env; what : string  (** "cdef", or "C type" *) }

let peek st = match st.toks with (t, _) :: _ -> Some t | [] -> None
let loc st = match st.toks with (_, l) :: _ -> l | [] -> st.at
let next st = match st.toks with
  | x :: rest -> st.toks <- rest; x
  | [] -> error st.at (if st.what = "cdef" then "cdef: a declaration is not finished (a ; is missing)" else "a C type is not finished")
let expect st p what =
  match next st with
  | Punct q, _ when q = p -> ()
  | t, l -> error l "%s: expected %s, not %s" st.what what (show_tok t)
let accept st p = match st.toks with (Punct q, _) :: rest when q = p -> st.toks <- rest; true | _ -> false

(* const (true if there is one), and the qualifiers that say nothing here *)
let rec quals st =
  match peek st with
  | Some (Id "const") -> ignore (next st); ignore (quals st); true
  | Some (Id ("volatile" | "restrict" | "__restrict")) -> ignore (next st); quals st
  | _ -> false

let record_of ?(union = false) env rname =
  match Hashtbl.find_opt env.records rname with
  | Some r -> r
  | None -> let r = new_record ~union rname in Hashtbl.replace env.records rname r; r

(* The names an anonymous enum, struct or union has until its typedef names it *)
let anonymous = "enum $anonymous"
let anonymous_record = "$anonymous"

(* An integer literal: None past 63 bits (0xFFFFFFFFFFFFFFFF is no -1), whose value the header
   then gives *)
let int_literal n =
  let n = String.lowercase_ascii n in
  let rec digits n = match String.length n with
    | 0 -> n
    | k -> (match n.[k - 1] with 'u' | 'l' when not (String.starts_with ~prefix:"0x" n && n.[k - 1] = 'x') -> digits (String.sub n 0 (k - 1)) | _ -> n) in
  let n = digits n in
  Option.bind (Int64.of_string_opt (if String.length n > 1 && n.[0] = '0' && n.[1] >= '0' && n.[1] <= '7' then "0o" ^ n else n))
    (fun v -> if Int64.compare v 0L < 0 then None else Some v)

(* A constant expression: None where it names a constant only the header knows, or a literal
   past 64 bits. *)
let rec const_expr st : int64 option = binary st 0

and levels = [| [ "|" ]; [ "^" ]; [ "&" ]; [ "<<"; ">>" ]; [ "+"; "-" ]; [ "*"; "/"; "%" ] |]

and binary st level =
  if level = Array.length levels then unary st
  else begin
    let operator () =
      match st.toks with
      | (Punct "<", _) :: (Punct "<", _) :: rest when List.mem "<<" levels.(level) -> st.toks <- rest; Some "<<"
      | (Punct ">", _) :: (Punct ">", _) :: rest when List.mem ">>" levels.(level) -> st.toks <- rest; Some ">>"
      | (Punct p, _) :: rest when List.mem p levels.(level) -> st.toks <- rest; Some p
      | _ -> None in
    let rec go left =
      let l = loc st in
      match operator () with
      | None -> left
      | Some op ->
        let right = binary st (level + 1) in
        go (match (left, right) with
            | Some a, Some b ->
              if b = 0L && (op = "/" || op = "%") then error l "%s: a division by zero" st.what;
              let shift f = f a (Int64.to_int b) in
              Some (match op with
                  | "|" -> Int64.logor a b | "^" -> Int64.logxor a b | "&" -> Int64.logand a b
                  | "<<" -> shift Int64.shift_left | ">>" -> shift Int64.shift_right
                  | "+" -> Int64.add a b | "-" -> Int64.sub a b | "*" -> Int64.mul a b
                  | "/" -> Int64.div a b | _ -> Int64.rem a b)
            | _ -> None) in
    go (binary st (level + 1))
  end

and unary st =
  match next st with
  | Punct "-", _ -> Option.map Int64.neg (unary st)
  | Punct "+", _ -> unary st
  | Punct "~", _ -> Option.map Int64.lognot (unary st)
  | Punct "(", _ -> let v = const_expr st in expect st ")" ")"; v
  | Num n, l ->
    if String.contains n '.' then error l "%s: %s is not an integer (only integer constants are read)" st.what n;
    int_literal n
  | Punct "'", l -> (
    match st.toks with
    | (Id c, _) :: (Punct "'", _) :: rest | (Num c, _) :: (Punct "'", _) :: rest when String.length c = 1 ->
      st.toks <- rest; Some (Int64.of_int (Char.code c.[0]))
    | _ -> error l "%s: this character constant is not read: write its number" st.what)
  | Id n, l -> (
    match Hashtbl.find_opt st.env.values n with
    | Some v -> v
    | None -> error l "%s: %s is not a constant the cdef declares before it" st.what n)
  | t, l -> error l "%s: expected an integer constant, not %s" st.what (show_tok t)

(* An enum's body after its {: each enumerator a constant. Gives whether one is negative, and
   their names; and whether an int, or an unsigned int without a negative one, holds them. *)
let enumerators st =
  let negative = ref false and names = ref [] and most = ref 0L and least = ref 0L and past = ref false in
  let rec go next_value =
    match next st with
    | Punct "}", _ -> ()
    | Punct "...", _ -> ignore (accept st ","); expect st "}" "} after an enum's ..."
    | Id n, l ->
      let value =
        if not (accept st "=") then next_value
        else if accept st "..." then None
        else begin
          let literal = match st.toks with (Num n, _) :: _ -> int_literal n = None | _ -> false in
          let v = const_expr st in
          if v = None && (literal || st.env.no_source) then past := true;
          v
        end in
      Option.iter (fun v -> most := max !most v; least := min !least v) value;
      (match value with Some v when Int64.compare v 0L < 0 -> negative := true | _ -> ());
      add_const st.env n value l;
      names := n :: !names;
      (match st.toks with
       | (Punct ",", _) :: rest -> st.toks <- rest
       | (Punct "}", _) :: _ -> ()
       | (t, l) :: _ -> error l "%s: expected , or } in an enum, not %s" st.what (show_tok t)
       | [] -> ignore (next st));
      go (Option.map Int64.succ value)
    | t, l -> error l "%s: expected an enumerator, not %s" st.what (show_tok t) in
  go (Some 0L);
  let fits = not !past && (if !negative then !least >= -0x80000000L && !most <= 0x7fffffffL else !most <= 0xffffffffL) in
  (!negative, fits, List.rev !names)

(* The type of an enum of that name: without a C source, what cffi takes on every system *)
let enum_of env name ~signed = if env.no_source && not signed then scalar name "unsigned int" KInt else enum name ~signed

(* `enum tag`, `enum tag { ... }`, `enum { ... }`, after the word enum *)
let enum_type st =
  let tag = match st.toks with (Id n, l) :: rest -> st.toks <- rest; Some (n, l) | _ -> None in
  let start = loc st in
  let name = match tag with Some (n, _) -> "enum " ^ n | None -> anonymous in
  if accept st "{" then begin
    if st.what <> "cdef" then error start "%s: an enum is declared in the cdef" st.what;
    if Hashtbl.mem st.env.enumerations name then error start "cdef: %s is declared twice" name;
    let signed, fits, names = enumerators st in
    let t = if fits then enum_of st.env name ~signed else scalar name wide_enum KInt in
    if tag <> None then begin
      Hashtbl.replace st.env.enumerations name t;
      st.env.found_enums <- { ename = name; signed; enumerators = names; eloc = start } :: st.env.found_enums
    end
    else st.env.last_enumerators <- names;
    t
  end
  else match Hashtbl.find_opt st.env.enumerations name with
    | Some t -> t
    | None -> error start "%s: %s is not declared: enum tag { A, B = 2, ... }" st.what (if tag = None then "this enum" else name)

(* A type's words: qualifiers and the words of a scalar type, a struct, a union or an enum by its
   tag or with its body, or a typedef's name. *)
let rec base_type st =
  let start = loc st in
  let words = ref [] and named = ref None and const = ref false in
  let rec go () =
    if quals st then const := true;
    match peek st with
    | Some (Id ("signed" | "unsigned" | "short" | "long" | "int" | "float" | "double" | "void" | "_Bool" | "bool" | "char" as w)) ->
      ignore (next st); words := w :: !words; go ()
    | Some (Id ("struct" | "union" as w)) when !words = [] && !named = None ->
      let _, l = next st in
      let union = w = "union" in
      let r = match st.toks with
        | (Id tag, _) :: rest -> st.toks <- rest; record_of ~union st.env (w ^ " " ^ tag)
        | (Punct "{", _) :: _ -> new_record ~union anonymous_record
        | (t, l) :: _ -> error l "%s: expected a %s's tag, not %s" st.what w (show_tok t)
        | [] -> ignore (next st); assert false in
      if peek st = Some (Punct "{") then begin
        ignore (next st);
        if st.what <> "cdef" then error l "%s: a %s is declared in the cdef" st.what w;
        if r.members <> None then error l "cdef: %s is declared twice" r.rname;
        r.rloc <- l;
        let ms = members st r in
        r.members <- Some ms;
        st.env.defined <- r :: st.env.defined
      end;
      named := Some (`Type (plain (Rec r)), l);
      go ()
    | Some (Id "enum") when !words = [] && !named = None ->
      let _, l = next st in
      named := Some (`Type (enum_type st), l);
      go ()
    | Some (Id n) when !words = [] && !named = None ->
      let _, l = next st in
      named := Some (`Name n, l);
      go ()
    | _ -> () in
  go ();
  let words = List.sort compare !words in
  let has w = List.mem w words in
  let signed = has "signed" and unsigned = has "unsigned" in
  if signed && unsigned then error start "%s: a type is both signed and unsigned" st.what;
  let t = match (!named, words) with
    | Some (`Type t, _), [] -> t
    | Some (`Name n, l), [] -> (
      match Hashtbl.find_opt st.env.typedefs n with
      | Some t -> t
      | None -> (
        match List.assoc_opt n standard_names with
        | Some cpp -> scalar n cpp KInt
        | None -> (
          match List.assoc_opt n later_names with
          | Some why -> error l "%s: %s: %s" st.what n why
          | None -> error l "%s: unknown type %s (the cdef declares a typedef first: typedef struct n n, or typedef ... n for an opaque one)" st.what n)))
    | Some (_, l), _ -> error l "%s: one type name, or the words of a C type (after %s)" st.what (String.concat " " words)
    | None, [] -> error start "%s: expected a type" st.what
    | None, _ ->
      let rest = List.filter (fun w -> w <> "signed" && w <> "unsigned") words in
      let u = if unsigned then "unsigned " else "" in
      let int_ name = scalar (u ^ name) (u ^ name) KInt in
      match rest with
      | [ "void" ] when not (signed || unsigned) -> void
      | [ "char" ] when signed -> scalar "signed char" "signed char" KInt
      | [ "char" ] when unsigned -> scalar "unsigned char" "unsigned char" KInt
      | [ "char" ] -> char_
      | [ "short" ] | [ "int"; "short" ] -> int_ "short"
      | [] | [ "int" ] -> int_ "int"
      | [ "long" ] | [ "int"; "long" ] -> int_ "long"
      | [ "long"; "long" ] | [ "int"; "long"; "long" ] -> int_ "long long"
      | [ ("float" | "double") as f ] when not (signed || unsigned) -> scalar f f KFloat
      | [ "double"; "long" ] -> error start "%s: long double is not supported" st.what
      | [ ("_Bool" | "bool") ] when not (signed || unsigned) -> scalar "_Bool" "bool" KBool
      | _ -> error start "%s: %s is not a C type" st.what (String.concat " " words) in
  (match t.d with
   | Scalar (name, c, KInt) when c = wide_enum && peek st <> Some (Punct ";") ->
     error start "%s: %s has a value past 32 bits: as a type it is not supported (its size is the C compiler's own); write the integer type, int64_t or uint64_t"
       st.what (if name = anonymous then "this enum" else name)
   | _ -> ());
  if !const then { t with const = true } else t

(* A struct's or a union's members, after its {. *)
and members st (r : record) : member list =
  let what = if r.union then "a union" else "a struct" in
  let add ms name mty mloc =
    if List.exists (fun m -> m.mname = name) ms then error mloc "cdef: %s has two members %s" r.rname name;
    (match mty.d with
     | Void | Fn _ -> error mloc "cdef: %s's member %s cannot be %s" what name (show mty)
     | Arr (_, None) -> error mloc "cdef: a flexible array member (%s[]) is not supported yet" name
     | Rec { members = None; rname; _ } -> error mloc "cdef: %s's member %s is of %s, whose members the cdef does not declare before it" what name rname
     | _ -> ());
    { mname = name; mty; mloc } :: ms in
  let rec go ms =
    match st.toks with
    | (Punct "}", l) :: rest ->
      st.toks <- rest;
      if ms = [] && not r.partial then error l "cdef: %s without members: write %s; for an opaque one, or ...; for the header's" what r.rname;
      List.rev ms
    | (Punct "...", _) :: rest ->
      st.toks <- rest;
      r.partial <- true;
      expect st ";" "; after ...";
      if peek st <> Some (Punct "}") then error (loc st) "cdef: ...; is the last line of %s" what;
      go ms
    | _ ->
      let base = base_type st in
      (match base.d with
       | Rec b when b.rname = anonymous_record -> error (loc st) "cdef: an anonymous struct or union inside %s is not supported yet: declare it with a tag first" what
       | Scalar (n, _, _) when n = anonymous -> error (loc st) "cdef: an anonymous enum inside %s is not supported yet: declare it with a tag first" what
       | _ -> ());
      let rec names ms =
        let name, f = declarator st in
        let n, l = match name with Some x -> x | None -> error (loc st) "cdef: expected a member's name" in
        if peek st = Some (Punct ":") then error (loc st) "cdef: bit fields are not supported yet (%s)" n;
        let ms = add ms n (f base) l in
        if accept st "," then names ms else ms in
      let ms = names ms in
      expect st ";" "; after a member";
      go ms in
  go []

(* An array's length: a constant the cdef gives the value of *)
and array_length st =
  let l = loc st in
  match const_expr st with
  | Some k when Int64.compare k 0L >= 0 && Int64.compare k 0x7fffffffL <= 0 -> Int64.to_int k
  | Some k -> error l "%s: %Ld is not an array's length" st.what k
  | None -> error l "%s: an array's length must be known when compiling: the cdef leaves this constant's value to the header (...)" st.what

(* The declarator after a type's words: the pointers, the name if there is one, the arrays and
   the parameters. Gives the name and the type it declares, made from the words' type. *)
and declarator st : (string * A.loc) option * (ctype -> ctype) =
  if accept st "*" then begin
    let const = quals st in
    let name, f = declarator st in
    (name, fun t -> f { (plain (Ptr t)) with const })
  end
  else begin
    let name, inner = match st.toks with
      | (Id n, l) :: rest -> st.toks <- rest; (Some (n, l), Fun.id)
      | (Punct "(", _) :: ((Punct ("*" | "("), _) :: _ as rest) ->
        st.toks <- rest;
        let d = declarator st in
        expect st ")" ")";
        d
      | _ -> (None, Fun.id) in
    let rec suffixes () =
      match st.toks with
      | (Punct "[", l) :: rest ->
        st.toks <- rest;
        let n = if peek st = Some (Punct "]") then None else Some (array_length st) in
        expect st "]" "]";
        let more = suffixes () in
        fun t ->
          let t = more t in
          (match t.d with
           | Void | Fn _ -> error l "%s: an array of %s is not a C type" st.what (show t)
           | Arr (_, None) -> error l "%s: only an array's first length may be left out" st.what
           | _ -> ());
          plain (Arr (t, n))
      | (Punct "(", l) :: rest ->
        st.toks <- rest;
        let args = params st l (Option.map fst name) in
        let more = suffixes () in
        fun t ->
          let t = more t in
          (match t.d with Arr _ | Fn _ -> error l "%s: a function does not return %s" st.what (show t) | _ -> ());
          plain (Fn (t, args))
      | _ -> Fun.id in
    let suffix = suffixes () in
    (name, fun t -> inner (suffix t))
  end

(* a function's parameters, after its ( *)
and params st at fname =
  match st.toks with
  | (Id "void", _) :: (Punct ")", _) :: rest -> st.toks <- rest; []
  | (Punct ")", _) :: _ ->
    let f = Option.value fname ~default:"f" in
    error at "%s: %s(): write %s(void) for a function without parameters (cffi reads () as (void) too, C as unknown parameters)" st.what f f
  | _ ->
    let rec go acc =
      if peek st = Some (Punct "...") then error (loc st) "%s: variadic functions are not supported" st.what;
      let l = loc st in
      let base = base_type st in
      let _, f = declarator st in
      let t = f base in
      let t = match t.d with
        | Void -> error l "%s: void is not a parameter type (a function without parameters is f(void))" st.what
        (* an array parameter is a pointer, a function one a pointer to it, as C has them *)
        | Arr (t, _) -> plain (Ptr t)
        | Fn _ -> plain (Ptr t)
        | _ -> { t with const = false } in
      match next st with
      | Punct ",", _ -> go (t :: acc)
      | Punct ")", _ -> List.rev (t :: acc)
      | t, l -> error l "%s: expected , or ) in %s parameters, not %s" st.what
                  (match fname with Some n -> n ^ "'s" | None -> "a function's") (show_tok t) in
    go []

(* The declarations of [src], into [env]. *)
let parse ?env (src : source) : decls =
  let env = match env with Some e -> e | None -> new_env () in
  let st = { toks = tokens src; at = src.at; env; what = "cdef" } in
  let fns = ref [] and tdefs = ref [] and callbacks = ref [] in
  let declare = declare env in
  env.found_consts <- [];
  env.found_enums <- [];
  (* [python]: inside extern "Python" { ... }, whether its functions are exported *)
  let rec decls ?python () =
    let decls () = decls ?python () in
    match st.toks with
    | [] -> if python <> None then ignore (next st)
    | (Punct "}", _) :: rest when python <> None -> st.toks <- rest
    | (Punct ";", _) :: rest -> st.toks <- rest; decls ()
    | (Hash, l) :: rest ->
      (match rest with
       (* #define NAME value, #define NAME ...: the rest of the line *)
       | (Id "define", _) :: (Id n, nl) :: rest ->
         let rec split acc = function
           | ((_, (tl : A.loc)) as t) :: rest when tl.line = l.line -> split (t :: acc) rest
           | rest -> (List.rev acc, rest) in
         let line, rest = split [] rest in
         let value = match line with
           | [ (Punct "...", _) ] -> None
           | [] -> error nl "cdef: #define %s has no value: write #define %s ..., which takes the header's" n n
           | [ (Num k, _) ] when not (String.contains k '.') -> int_literal k
           | [ (Punct "-", _); (Num k, _) ] when not (String.contains k '.') -> Option.map Int64.neg (int_literal k)
           | (_, l) :: _ -> error l "cdef: #define %s takes an integer, or ... for the header's value (cffi reads no expression here)" n in
         add_const env n value nl;
         st.toks <- rest;
         decls ()
       | _ -> error l "cdef: no preprocessor directive is read in a cdef (cffi reads #define NAME value only)")
    (* typedef ... name: an opaque struct, which only pointers are made of *)
    | (Id "typedef", _) :: (Punct "...", _) :: (Id n, nl) :: rest ->
      st.toks <- rest;
      expect st ";" "; after the typedef";
      declare n nl;
      Hashtbl.replace env.typedefs n { (plain (Rec (record_of env n))) with alias = Some n };
      decls ()
    | (Id "typedef", l) :: rest ->
      st.toks <- rest;
      let base = ref (base_type st) in
      let rec names () =
        let name, f = declarator st in
        let n, nl = match name with Some x -> x | None -> error (loc st) "cdef: expected the typedef's name" in
        (* the first name of an anonymous struct is its name, and an anonymous enum's *)
        let unnamed_record = match !base.d with Rec r -> r.rname = anonymous_record | _ -> false in
        (match !base.d with
         | Rec r when unnamed_record ->
           (match (f !base).d with Rec _ -> () | _ -> error nl "cdef: name the struct first: struct %s { ... };" n);
           r.rname <- n;
           Hashtbl.replace env.records n r;
           base := { !base with alias = Some n }
         | _ -> ());
        let unnamed = match !base.d with Scalar (a, _, _) -> a = anonymous | _ -> false in
        if unnamed then begin
          let signed = match !base.d with Scalar (_, cpp, _) -> cpp = "int" | _ -> false in
          if (f !base).d <> !base.d then error nl "cdef: name the enum first: enum %s { ... };" n;
          base := { (enum_of env n ~signed) with alias = Some n };
          env.found_enums <- { ename = n; signed; enumerators = env.last_enumerators; eloc = nl } :: env.found_enums
        end;
        let t = f !base in
        (match t.d with
         | Void -> error l "cdef: a typedef of void is not supported"
         | Fn _ -> error l "cdef: a typedef of a function type is not supported (a pointer to one is: typedef int ( *%s)(int))" n
         | _ -> ());
        declare n nl;
        if List.mem_assoc n standard_names || n = "FILE" then error nl "cdef: %s is a standard type cffi knows: it is not declared again" n;
        Hashtbl.replace env.typedefs n { t with alias = Some n };
        if not (unnamed || unnamed_record) then tdefs := { tname = n; base = t; tloc = nl } :: !tdefs;
        if accept st "," then names () in
      names ();
      expect st ";" "; after the typedef";
      decls ()
    | (Id "extern", l) :: (Str which, _) :: rest ->
      let exported = match String.concat "" (String.split_on_char ' ' which) with
        | "Python" -> false
        | "Python+C" | "C+Python" -> true
        | _ -> error l "cdef: extern \"%s\" is not read: extern \"Python\" or extern \"Python+C\"" which in
      if python <> None then error l "cdef: extern \"Python\" inside another";
      st.toks <- rest;
      if accept st "{" then decls_in exported else one ~python:exported ();
      decls ()
    (* static const int NAME; *)
    | (Id "static", _) :: ((Id "const", _) :: _ as rest) -> st.toks <- rest; decls ()
    (* static char *const NAME; *)
    | (Id "static", _) :: rest when (match List.find_opt (fun (t, _) -> t = Punct "(" || t = Punct ";") rest with Some (Punct ";", _) -> true | _ -> false) ->
      st.toks <- rest; decls ()
    | (Id ("static" | "extern" | "inline"), l) :: _ -> error l "cdef: storage classes are not read in a cdef (declare the function as the header does, without them)"
    | (Punct "...", l) :: _ -> error l "cdef: ... is not read here"
    | _ -> one ?python (); decls ()
  and decls_in exported = decls ~python:exported ()
  (* one declaration: functions, constants, a struct, an enum *)
  and one ?python () =
      let dl = loc st in
      let base = base_type st in
      (match base.d with
       | Rec { rname; rloc; _ } when rname = anonymous_record -> error rloc "cdef: a struct without a name declares nothing: struct tag { ... }; or typedef struct { ... } name;"
       | _ -> ());
      (* `struct point;`, `enum color { ... };` *)
      if not (peek st = Some (Punct ";") && (match base.d with Rec _ -> true | _ -> is_enum base)) then begin
        let rec names () =
          let name, f = declarator st in
          let t = f base in
          let n, nl = match name with
            | Some x -> x
            | None -> (match st.toks with [] -> ignore (next st); assert false | (t, l) :: _ -> error l "cdef: expected a name, not %s" (show_tok t)) in
          (match t.d with
           | Fn (ret, args) ->
             declare n nl;
             let f = { name = n; ret = { ret with const = false }; args; floc = dl } in
             (match python with
              | Some exported -> callbacks := { cfn = f; exported } :: !callbacks
              | None -> fns := f :: !fns)
           | _ when python <> None -> error nl "cdef: extern \"Python\" declares functions, not %s" (show t)
           | Scalar (_, _, (KInt | KBool)) when t.const && (match st.toks with (Punct (";" | ","), _) :: _ -> true | _ -> false) -> add_const env n None nl
           | (Scalar _ | Ptr _) when t.const && (match st.toks with (Punct (";" | ","), _) :: _ -> true | _ -> false) -> add_value env n t nl
           | _ -> (match st.toks with
               | (Punct (";" | "=" | ","), _) :: _ | [] -> error nl "cdef: global variables are not supported yet"
               | (t, l) :: _ -> error l "cdef: expected ( after %s, not %s" n (show_tok t)));
          if accept st "," then names () in
        names ()
      end;
      (match next st with
       | Punct ";", _ -> ()
       | t, l -> error l "cdef: expected ; after a declaration, not %s" (show_tok t)) in
  decls ();
  { fns = List.rev !fns; callbacks = List.rev !callbacks; tdefs = List.rev !tdefs; consts = List.rev env.found_consts; enums = List.rev env.found_enums }

(* A C type the program names in a string (ffi.new("int[4]")), at [at]: cffi's grammar for one,
   with the cdef's names. *)
let parse_type env ~at text : ctype =
  let toks = List.map (fun (t, _) -> (t, at)) (tokens { text; at; skip = 0 }) in
  let st = { toks; at; env; what = "C type" } in
  let base = base_type st in
  let name, f = declarator st in
  (match (name, st.toks) with
   | Some (n, _), _ -> error at "C type %S: %s is not part of a type" text n
   | None, (t, _) :: _ -> error at "C type %S: unexpected %s" text (show_tok t)
   | None, [] -> ());
  f base
