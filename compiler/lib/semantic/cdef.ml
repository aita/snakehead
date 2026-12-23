(* SPDX-License-Identifier: MIT *)
(* The C declarations of a cffi build file's `ffibuilder.cdef("""...""")` (
   tier 1; docs/hosts.md, "snakehead.ffi"): cffi's cdef grammar, read without a C compiler
   and without a preprocessor. It reads functions and typedefs of scalar types, char, pointers
   and arrays; everything else of cffi's grammar is an error that says what brings it. The C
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
  | Rec of record  (** a struct *)
  | Fn of ctype * ctype list  (** a function's result and parameters: behind a pointer *)

(* A struct: its name in C (`struct point`, or the typedef's of an anonymous or an opaque one). *)
and record = { rname : string }

let plain d = { d; const = false; alias = None }
let scalar c cpp kind = plain (Scalar (c, cpp, kind))
let char_ = scalar "char" "char" KChar
let void = plain Void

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
  ("va_list", "va_list and variadic functions are not supported (open point 7)");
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

type decls = { fns : fn list; tdefs : tdef list }

(* What the cdef() calls of one build file declare, which each of them and the C types the
   program names (ffi.new("point_t *")) see. *)
type env = {
  typedefs : (string, ctype) Hashtbl.t;
  records : (string, record) Hashtbl.t;  (** by name: `struct point` *)
  declared : (string, unit) Hashtbl.t;  (** functions and typedefs, each declared once *)
}

let new_env () =
  let typedefs = Hashtbl.create 8 in
  (* cffi knows FILE: an opaque struct *)
  Hashtbl.replace typedefs "FILE" { (plain (Rec { rname = "FILE" })) with alias = Some "FILE" };
  { typedefs; records = Hashtbl.create 8; declared = Hashtbl.create 16 }

let show_tok = function
  | Id s | Num s -> s
  | Str s -> Printf.sprintf "\"%s\"" s
  | Punct p -> p
  | Hash -> "#"

let later = "come later in step 2"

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

let record_of env rname =
  match Hashtbl.find_opt env.records rname with
  | Some r -> r
  | None -> let r = { rname } in Hashtbl.replace env.records rname r; r

(* A type's words: qualifiers and the words of a scalar type, a struct by its tag, or a
   typedef's name. *)
let base_type st =
  let start = loc st in
  let words = ref [] and named = ref None and const = ref false in
  let rec go () =
    if quals st then const := true;
    match peek st with
    | Some (Id ("signed" | "unsigned" | "short" | "long" | "int" | "float" | "double" | "void" | "_Bool" | "bool" | "char" as w)) ->
      ignore (next st); words := w :: !words; go ()
    | Some (Id "struct") when !words = [] && !named = None ->
      ignore (next st);
      (match next st with
       | Id tag, l ->
         if peek st = Some (Punct "{") then error l "%s: a struct's fields %s" st.what later;
         named := Some (`Type (plain (Rec (record_of st.env ("struct " ^ tag)))), l)
       | Punct "{", l -> error l "%s: a struct's fields %s" st.what later
       | t, l -> error l "%s: expected a struct's tag, not %s" st.what (show_tok t));
      go ()
    | Some (Id ("union" | "enum" as w)) -> error (loc st) "%s: %s types %s" st.what w later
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
  if !const then { t with const = true } else t

(* An array's length: a literal *)
let array_length st =
  match next st with
  | Num n, l -> (
    match int_of_string_opt (if String.length n > 1 && n.[0] = '0' && n.[1] >= '0' && n.[1] <= '7' then "0o" ^ n else n) with
    | Some k when k >= 0 -> k
    | _ -> error l "%s: %s is not an array's length" st.what n)
  | t, l -> error l "%s: an array's length is an int literal here, not %s" st.what (show_tok t)

(* The declarator after a type's words: the pointers, the name if there is one, the arrays and
   the parameters. Gives the name and the type it declares, made from the words' type. *)
let rec declarator st : (string * A.loc) option * (ctype -> ctype) =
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
      if peek st = Some (Punct "...") then error (loc st) "%s: variadic functions are not supported (open point 7)" st.what;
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
  let fns = ref [] and tdefs = ref [] in
  let declare n l =
    if Hashtbl.mem env.declared n then error l "cdef: %s is declared twice" n;
    Hashtbl.replace env.declared n () in
  let rec decls () =
    match st.toks with
    | [] -> ()
    | (Punct ";", _) :: rest -> st.toks <- rest; decls ()
    | (Hash, l) :: rest ->
      (match rest with
       | (Id "define", _) :: _ -> error l "cdef: #define constants %s (lib.NAME, the ... form filled from the header)" later
       | _ -> error l "cdef: no preprocessor directive is read in a cdef (cffi reads #define NAME value only)")
    (* typedef ... name: an opaque struct, which only pointers are made of *)
    | (Id "typedef", _) :: (Punct "...", _) :: (Id n, nl) :: rest ->
      st.toks <- rest;
      expect st ";" "; after the typedef";
      declare n nl;
      Hashtbl.replace env.typedefs n { (plain (Rec { rname = n })) with alias = Some n };
      decls ()
    | (Id "typedef", l) :: rest ->
      st.toks <- rest;
      let base = base_type st in
      let rec names () =
        let name, f = declarator st in
        let t = f base in
        let n, nl = match name with Some x -> x | None -> error (loc st) "cdef: expected the typedef's name" in
        (match t.d with
         | Void -> error l "cdef: a typedef of void is not supported"
         | Fn _ -> error l "cdef: a typedef of a function type is not supported (a pointer to one is: typedef int ( *%s)(int))" n
         | _ -> ());
        declare n nl;
        if List.mem_assoc n standard_names || n = "FILE" then error nl "cdef: %s is a standard type cffi knows: it is not declared again" n;
        Hashtbl.replace env.typedefs n { t with alias = Some n };
        tdefs := { tname = n; base = t; tloc = nl } :: !tdefs;
        if accept st "," then names () in
      names ();
      expect st ";" "; after the typedef";
      decls ()
    | (Id "extern", l) :: (Str "Python", _) :: _ -> error l "cdef: extern \"Python\" callbacks %s" later
    | (Id ("static" | "extern" | "inline"), l) :: _ -> error l "cdef: storage classes are not read in a cdef (declare the function as the header does, without them)"
    | (Punct "...", l) :: _ -> error l "cdef: ... %s" later
    | _ ->
      let dl = loc st in
      let base = base_type st in
      (* `struct point;` *)
      if not (peek st = Some (Punct ";") && (match base.d with Rec _ -> true | _ -> false)) then begin
        let rec names () =
          let name, f = declarator st in
          let t = f base in
          let n, nl = match name with
            | Some x -> x
            | None -> (match st.toks with [] -> ignore (next st); assert false | (t, l) :: _ -> error l "cdef: expected a name, not %s" (show_tok t)) in
          (match t.d with
           | Fn (ret, args) -> declare n nl; fns := { name = n; ret = { ret with const = false }; args; floc = dl } :: !fns
           | _ -> (match st.toks with
               | (Punct (";" | "=" | ","), _) :: _ | [] -> error nl "cdef: global variables are not supported yet"
               | (t, l) :: _ -> error l "cdef: expected ( after %s, not %s" n (show_tok t)));
          if accept st "," then names () in
        names ()
      end;
      (match next st with
       | Punct ";", _ -> ()
       | t, l -> error l "cdef: expected ; after a declaration, not %s" (show_tok t));
      decls () in
  decls ();
  { fns = List.rev !fns; tdefs = List.rev !tdefs }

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
