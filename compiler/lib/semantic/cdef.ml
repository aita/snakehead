(* SPDX-License-Identifier: MIT *)
(* The C declarations of a cffi build file's `ffibuilder.cdef("""...""")` (
   tier 1 step 1; COMPILER.md, "snakehead.ffi"): cffi's cdef grammar, read without a C compiler
   and without a preprocessor. Step 1 reads functions of scalar types and typedefs of scalar
   types; everything else of cffi's grammar is an error that says which step brings it.

   The declarations are the program's view of the library: the C translation unit the build
   compiles for the module (Ffi.c_unit) checks each of them against the real header, so a cdef
   that does not match the library does not build. *)

module A = Syntax.Ast

let error = Syntax.Diag.error

(* -- the types ------------------------------------------------------------------- *)

type kind = KInt | KFloat | KBool

(* A scalar type: how the C translation unit spells it (a typedef by its own name, which the
   header defines), its C++ spelling (the typedef resolved), what Python value it is, and the
   name cffi's OverflowError gives an integer type ("32-bit int"; Ffi.overflow_name). *)
type ctype = { c : string; cpp : string; kind : kind }

let scalar c cpp kind = { c; cpp; kind }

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
  ("char", "char is a bytes of length 1 in cffi; char and char * come with step 2");
  ("wchar_t", "wchar_t, char16_t and char32_t are str of length 1 in cffi, which is not implemented yet");
  ("char16_t", "wchar_t, char16_t and char32_t are str of length 1 in cffi, which is not implemented yet");
  ("char32_t", "wchar_t, char16_t and char32_t are str of length 1 in cffi, which is not implemented yet");
  ("ssize_t", "ssize_t is not a standard C type (Windows has none): use ptrdiff_t");
  ("FILE", "FILE is a struct: structs come step 2");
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
  ret : ctype option;  (** None: void *)
  args : ctype list;
  floc : A.loc;  (** the declaration, in the build file *)
}

(* A typedef of the cdef: its name, the type it names (spelled as the cdef spells it: a base
   type, or an earlier typedef by its name) and where it is. The C translation unit checks
   each against the header (Ffi.c_unit), as it checks each function. *)
type tdef = { tname : string; base : ctype; tloc : A.loc }

type decls = { fns : fn list; tdefs : tdef list }

let show = function
  | Id s | Num s -> s
  | Str s -> Printf.sprintf "\"%s\"" s
  | Punct p -> p
  | Hash -> "#"

let step2 = "come step 2"

(* The declarations of [src]. *)
let parse (src : source) : decls =
  let toks = ref (tokens src) in
  let typedefs : (string, ctype) Hashtbl.t = Hashtbl.create 8 in
  let fns = ref [] and tdefs = ref [] in
  let peek () = match !toks with (t, _) :: _ -> Some t | [] -> None in
  let loc () = match !toks with (_, l) :: _ -> l | [] -> src.at in
  let next () = match !toks with x :: rest -> toks := rest; x | [] -> error src.at "cdef: a declaration is not finished (a ; is missing)" in
  let expect p what =
    match next () with
    | Punct q, _ when q = p -> ()
    | t, l -> error l "cdef: expected %s, not %s" what (show t) in
  (* a type: qualifiers and the words of a scalar type, or a typedef's name; [what] says where *)
  let type_ () =
    let start = loc () in
    let words = ref [] in
    let named = ref None in
    let rec go () =
      match peek () with
      | Some (Id ("const" | "volatile" | "restrict" | "__restrict")) -> ignore (next ()); go ()
      | Some (Id ("signed" | "unsigned" | "short" | "long" | "int" | "float" | "double" | "void" | "_Bool" | "bool" | "char" as w)) ->
        ignore (next ()); words := w :: !words; go ()
      | Some (Id ("struct" | "union" | "enum" as w)) -> error (loc ()) "cdef: %s types %s" w step2
      | Some (Id n) when !words = [] && !named = None ->
        let l = loc () in
        ignore (next ());
        named := Some (n, l);
        go ()
      | _ -> () in
    go ();
    (* a pointer or a function pointer after the type *)
    (match peek () with
     | Some (Punct "*") -> error (loc ()) "cdef: pointers %s (as cdata, with ffi.new and ffi.NULL)" step2
     | Some (Punct "(") when !words <> [] || !named <> None ->
       (* `int ( *cb)(int)`: a function pointer *)
       (match !toks with
        | _ :: (Punct "*", l) :: _ -> error l "cdef: function pointers and callbacks %s" step2
        | _ -> ())
     | _ -> ());
    let words = List.sort compare !words in
    let count w = List.length (List.filter (( = ) w) words) in
    let signed = count "signed" > 0 and unsigned = count "unsigned" > 0 in
    if signed && unsigned then error start "cdef: a type is both signed and unsigned";
    match (!named, words) with
    | Some (n, l), [] -> (
      match Hashtbl.find_opt typedefs n with
      | Some t -> Some { t with c = n }
      | None -> (
        match List.assoc_opt n standard_names with
        | Some cpp -> Some (scalar n cpp KInt)
        | None -> (
          match List.assoc_opt n later_names with
          | Some why -> error l "cdef: %s: %s" n why
          | None -> error l "cdef: unknown type %s (a typedef of a scalar type is declared in the cdef first; structs %s)" n step2)))
    | Some (n, l), _ -> error l "cdef: %s after %s: one type name, or the words of a C type" n (String.concat " " words)
    | None, [] -> error start "cdef: expected a type"
    | None, _ ->
      let rest = List.filter (fun w -> w <> "signed" && w <> "unsigned") words in
      let u = if unsigned then "unsigned " else "" in
      let int_ name = Some (scalar (u ^ name) (u ^ name) KInt) in
      match rest with
      | [ "void" ] when not (signed || unsigned) -> None
      | [ "char" ] when signed -> Some (scalar "signed char" "signed char" KInt)
      | [ "char" ] when unsigned -> Some (scalar "unsigned char" "unsigned char" KInt)
      | [ "char" ] -> error start "cdef: %s" (List.assoc "char" later_names)
      | [ "short" ] | [ "int"; "short" ] -> int_ "short"
      | [] | [ "int" ] -> int_ "int"
      | [ "long" ] | [ "int"; "long" ] -> int_ "long"
      | [ "long"; "long" ] | [ "int"; "long"; "long" ] -> int_ "long long"
      | [ ("float" | "double") as f ] when not (signed || unsigned) -> Some (scalar f f KFloat)
      | [ "double"; "long" ] -> error start "cdef: long double is not supported"
      | [ ("_Bool" | "bool") as b ] when not (signed || unsigned) -> Some (scalar b "bool" KBool)
      | _ -> error start "cdef: %s is not a C type" (String.concat " " words) in
  let name () =
    match next () with
    | Id n, l -> (n, l)
    | t, l -> error l "cdef: expected a name, not %s" (show t) in
  (* the parameters of a function, after its ( *)
  let params fname =
    match !toks with
    | (Id "void", _) :: (Punct ")", _) :: rest -> toks := rest; []
    | (Punct ")", l) :: _ ->
      error l "cdef: %s(): write %s(void) for a function without parameters (cffi reads () as (void) too, C as unknown parameters)" fname fname
    | _ ->
      let rec go acc =
        (match peek () with
         | Some (Punct "...") -> error (loc ()) "cdef: variadic functions are not supported (open point 7)"
         | _ -> ());
        let l = loc () in
        let t = match type_ () with
          | Some t -> t
          | None -> error l "cdef: void is not a parameter type (a function without parameters is f(void))" in
        (match peek () with Some (Id _) -> ignore (next ()) | _ -> ());
        (match peek () with
         | Some (Punct "[") -> error (loc ()) "cdef: array parameters are pointers: they %s" step2
         | _ -> ());
        match next () with
        | Punct ",", _ -> go (t :: acc)
        | Punct ")", _ -> List.rev (t :: acc)
        | t, l -> error l "cdef: expected , or ) in %s's parameters, not %s" fname (show t) in
      go [] in
  let declared = Hashtbl.create 16 in
  let declare n l = if Hashtbl.mem declared n then error l "cdef: %s is declared twice" n; Hashtbl.replace declared n () in
  let rec decls () =
    match !toks with
    | [] -> ()
    | (Punct ";", _) :: rest -> toks := rest; decls ()
    | (Hash, l) :: rest ->
      (match rest with
       | (Id "define", _) :: _ -> error l "cdef: #define constants %s (lib.NAME, the ... form filled from the header)" step2
       | _ -> error l "cdef: no preprocessor directive is read in a cdef (cffi reads #define NAME value only)")
    | (Id "typedef", l) :: rest ->
      toks := rest;
      let t = match type_ () with Some t -> t | None -> error l "cdef: a typedef of void is not supported" in
      let n, nl = name () in
      (match peek () with
       | Some (Punct "[") -> error (loc ()) "cdef: arrays %s" step2
       | _ -> ());
      expect ";" "; after the typedef";
      declare n nl;
      if List.mem_assoc n standard_names then error nl "cdef: %s is a standard type cffi knows: it is not declared again" n;
      Hashtbl.replace typedefs n { t with c = n };
      tdefs := { tname = n; base = t; tloc = nl } :: !tdefs;
      decls ()
    | (Id "extern", l) :: (Str "Python", _) :: _ -> error l "cdef: extern \"Python\" callbacks %s" step2
    | (Id ("static" | "extern" | "inline"), l) :: _ -> error l "cdef: storage classes are not read in a cdef (declare the function as the header does, without them)"
    | (Punct "...", l) :: _ -> error l "cdef: ... %s" step2
    | _ ->
      let dl = loc () in
      let ret = type_ () in
      let n, nl = name () in
      (match next () with
       | Punct "(", _ ->
         let args = params n in
         (match next () with
          | Punct ";", _ -> ()
          | t, l -> error l "cdef: expected ; after %s(...), not %s" n (show t));
         declare n nl;
         fns := { name = n; ret; args; floc = dl } :: !fns
       | Punct (";" | "="), l -> error l "cdef: global variables %s" step2
       | Punct "[", l -> error l "cdef: arrays %s" step2
       | t, l -> error l "cdef: expected ( after %s, not %s" n (show t));
      decls () in
  decls ();
  { fns = List.rev !fns; tdefs = List.rev !tdefs }
