(* SPDX-License-Identifier: MIT *)
(* snakehead stubgen: a host API's Python stub from its C++ (a header or a module
   interface unit), read through clang's JSON AST dump, as a NAME.stubgen.py file
   directs. The stub tells Snakehead (and mypy) the API's Python types, the C++ name
   of each function and which host calls can re-enter script code. *)

module Unix = Host_unix

module P = Semantic.Project
module Json = Syntax.Json

(* -- C++ types to Python types ---------------------------------------------------- *)

let contains s sub =
  let k = String.length sub in
  let rec go i = i + k <= String.length s && (String.sub s i k = sub || go (i + 1)) in
  go 0


let strip s =
  let s = String.trim s in
  let s = if String.length s > 6 && String.sub s 0 6 = "const " then String.sub s 6 (String.length s - 6) else s in
  let s = String.trim s in
  if String.length s > 0 && s.[String.length s - 1] = '&' then String.trim (String.sub s 0 (String.length s - 1)) else s

let fixed_width = [
  ("int", "snakehead.types.i32"); ("std::int32_t", "snakehead.types.i32"); ("int32_t", "snakehead.types.i32");
  ("std::int16_t", "snakehead.types.i16"); ("int16_t", "snakehead.types.i16"); ("short", "snakehead.types.i16");
  ("std::int8_t", "snakehead.types.i8"); ("int8_t", "snakehead.types.i8");
  ("std::uint8_t", "snakehead.types.u8"); ("uint8_t", "snakehead.types.u8"); ("unsigned char", "snakehead.types.u8");
  ("std::uint16_t", "snakehead.types.u16"); ("uint16_t", "snakehead.types.u16");
  ("std::uint32_t", "snakehead.types.u32"); ("uint32_t", "snakehead.types.u32"); ("unsigned int", "snakehead.types.u32");
  ("std::uint64_t", "snakehead.types.u64"); ("uint64_t", "snakehead.types.u64");
  ("float", "snakehead.types.f32") ]

let is_int64 t = List.mem (strip t) [ "std::int64_t"; "int64_t"; "long long" ]

let last_name q = match String.rindex_opt q ':' with Some k -> String.sub q (k + 1) (String.length q - k - 1) | None -> q

(* A base class that is a built-in exception of the runtime's (snakehead::Exception, ...): its
   Python name. A host's own exception class derives from one. *)
let runtime_exception bq =
  let s = strip bq in
  let pre = "snakehead::" in
  let k = String.length pre in
  if String.length s > k && String.sub s 0 k = pre && List.mem_assoc (String.sub s k (String.length s - k)) Semantic.Exceptions.classes
  then Some (String.sub s k (String.length s - k)) else None

(* A built-in exception's ancestors and itself, root first, as the runtime's C++ classes. *)
let runtime_exception_chain name =
  let rec up (c : Hir.cls) = (match c.base with Some b -> up b | None -> []) @ [ "snakehead::" ^ c.cname ] in
  up (List.assoc name Semantic.Exceptions.classes)

(* A class of this API by its qualified or unqualified spelling (clang prints a type as it
   was written): its Python name. *)
let api_class ~(classes : (string * string) list) (base : string) =
  match List.find_opt (fun (cpp, _) -> cpp = base) classes with
  | Some (_, py) -> Some py
  | None -> Option.map snd (List.find_opt (fun (cpp, _) -> last_name cpp = last_name base) classes)

(* `name<args>`: the text between the brackets. *)
let template_arg name t =
  let p = name ^ "<" in
  let n = String.length t and k = String.length p in
  if n > k + 1 && String.sub t 0 k = p && t.[n - 1] = '>' then Some (String.trim (String.sub t k (n - k - 1))) else None

(* The parts of an argument list at its top-level commas. *)
let split_top s =
  let parts = ref [] and depth = ref 0 and start = ref 0 in
  String.iteri (fun i c ->
      match c with
      | '<' | '(' | '[' -> incr depth
      | '>' | ')' | ']' -> decr depth
      | ',' when !depth = 0 -> parts := String.sub s !start (i - !start) :: !parts; start := i + 1
      | _ -> ()) s;
  let last = String.trim (String.sub s !start (String.length s - !start)) in
  List.rev (if last = "" && !parts = [] then [] else last :: List.map String.trim !parts)

(* snakehead::fn<R (A, B)>: R and the A, B. *)
let fn_signature t =
  match template_arg "snakehead::fn" t with
  | None -> None
  | Some sg -> (
    match String.index_opt sg '(' with
    | Some k when sg.[String.length sg - 1] = ')' ->
      Some (String.trim (String.sub sg 0 k), split_top (String.sub sg (k + 1) (String.length sg - k - 2)))
    | _ -> None)

let class_pointer ~classes t =
  let n = String.length t in
  if n > 2 && t.[n - 1] = '*' then begin
    let base = String.trim (String.sub t 0 (n - 1)) in
    match api_class ~classes base with
    | Some py -> Ok py
    | None -> Error (Printf.sprintf "%s is not a type of this API" base)
  end else Error (Printf.sprintf "the type %s has no Python counterpart yet" t)

(* The compiled spelling of a type inside a list or a function type, which must be exactly the
   C++ type generated code uses for it (snakehead::Int, double, snakehead::str...): no conversion
   happens there, unlike at a host function's own parameters. *)
let rec value_type ~classes (t : string) : (string, string) result =
  let t = strip t in
  match t with
  | "snakehead::Int" -> Ok "int"
  | "double" -> Ok "float"
  | "bool" -> Ok "bool"
  | "snakehead::str" -> Ok "str"
  | "float" -> Ok "snakehead.types.f32"
  | "std::int8_t" -> Ok "snakehead.types.i8"
  | "std::int16_t" -> Ok "snakehead.types.i16"
  | "std::int32_t" -> Ok "snakehead.types.i32"
  | "std::uint8_t" -> Ok "snakehead.types.u8"
  | "std::uint16_t" -> Ok "snakehead.types.u16"
  | "std::uint32_t" -> Ok "snakehead.types.u32"
  | _ -> container_type ~classes t ~inner:true

(* A dict's key or a set's element (SPEC.md 5.2 B14): a value the language hashes (an int, a
   float, a str, a bool, a fixed-width number, a tuple of them); a host class has no __hash__. *)
and key_type ~classes (t : string) : (string, string) result =
  match value_type ~classes t with
  | Ok p ->
    let rec hashable p =
      List.mem p [ "int"; "float"; "str"; "bool" ]
      || String.starts_with ~prefix:"snakehead." p
      || (let n = String.length p in
          n > 7 && String.sub p 0 6 = "tuple[" && p.[n - 1] = ']'
          && List.for_all hashable (split_top (String.sub p 6 (n - 7)))) in
    if hashable p then Ok p
    else if api_class ~classes (strip (String.concat "" (String.split_on_char '*' (strip t)))) <> None then
      Error (Printf.sprintf "%s: a host class has no __hash__, so its objects are not keys (key them by a number or a str)" p)
    else Error (Printf.sprintf "%s is not hashable" p)
  | Error e -> Error e

(* snakehead::list<T>, snakehead::dict<K, V>, snakehead::set<T> (handles to the script's own containers,
   which cross without a copy), std::pair and std::tuple (a tuple), snakehead::fn<R(A...)>, or a
   pointer to a class of this API. *)
and container_type ~classes t ~inner =
  let inside what r = match r with Ok p -> Ok p | Error e -> Error (what ^ ": " ^ e) in
  let all what parts =
    let rs = List.map (value_type ~classes) parts in
    match List.find_opt Result.is_error rs with
    | Some (Error e) -> Error (what ^ ": " ^ e)
    | _ -> Ok (List.map Result.get_ok rs) in
  let std_container = List.find_opt (fun (c, _) -> template_arg c t <> None)
      [ ("std::map", "snakehead::dict<K, V>"); ("std::unordered_map", "snakehead::dict<K, V>");
        ("std::set", "snakehead::set<T>"); ("std::unordered_set", "snakehead::set<T>");
        ("std::vector", "snakehead::list<T>") ] in
  match std_container with
  | Some (c, ours) ->
    Error (Printf.sprintf "a %s is not a script container: take or return %s, which crosses without a copy" c ours)
  | None when template_arg "snakehead::frozenset" t <> None -> Error "a frozenset does not cross the boundary yet"
  | None ->
  match template_arg "snakehead::dict" t, template_arg "snakehead::set" t with
  | Some kv, _ -> (
    match split_top kv with
    | [ k; v ] -> (
      match inside "a dict's key" (key_type ~classes k), inside "a dict's value" (value_type ~classes v) with
      | Ok k, Ok v -> Ok ("dict[" ^ k ^ ", " ^ v ^ "]")
      | (Error e, _) | (_, Error e) -> Error e)
    | _ -> Error (t ^ ": a dict takes two type arguments"))
  | None, Some e -> Result.map (fun p -> "set[" ^ p ^ "]") (inside "a set's element" (key_type ~classes e))
  | None, None ->
  match template_arg "std::pair" t, template_arg "std::tuple" t with
  | None, Some parts when List.length (split_top parts) = 2 ->
    Error (t ^ ": generated code holds a tuple of two as a std::pair")
  | Some parts, _ | None, Some parts -> Result.map (fun ps -> "tuple[" ^ String.concat ", " ps ^ "]") (all "a tuple's item" (split_top parts))
  | None, None ->
  match template_arg "snakehead::list" t, fn_signature t with
  | Some e, _ -> Result.map (fun p -> "list[" ^ p ^ "]") (inside "a list's element" (value_type ~classes e))
  | None, Some (r, ps) -> (
    let ps = List.map (value_type ~classes) ps in
    let r = if strip r = "void" then Ok "None" else value_type ~classes r in
    match List.find_opt Result.is_error ps, r with
    | Some (Error e), _ -> inside "a function's parameter" (Error e)
    | _, Error e -> inside "a function's result" (Error e)
    | _, Ok r -> Ok ("Callable[[" ^ String.concat ", " (List.map Result.get_ok ps) ^ "], " ^ r ^ "]"))
  | None, None ->
    if inner && (List.mem_assoc t fixed_width
                 || List.mem t [ "std::int64_t"; "int64_t"; "long long"; "std::string_view"; "string_view" ]) then
      Error (Printf.sprintf "%s inside a container or a function type: write the type generated code uses (snakehead::Int, snakehead::str, std::int32_t...)" t)
    else class_pointer ~classes t

(* The Python type of a C++ type, or the reason it has none. *)
let rec py_type ~(classes : (string * string) list) (t : string) : (string, string) result =
  let t = strip t in
  match t with
  | _ when template_arg "std::span" t <> None ->
    Error (t ^ ": a std::span is for a parameter (`T | list[T]`, or *args); a snakehead::list<T> is a result, or a part of a type")
  | _ when template_arg "std::optional" t <> None -> (
    (* `X | None` of a value type X: an object's is a pointer that may be null (COMPILER.md "Unions") *)
    let x = Option.get (template_arg "std::optional" t) in
    match py_type ~classes x with
    | Ok ("int" | "float" | "bool" | "str" as p) -> Ok (p ^ " | None")
    | Ok p when List.exists (fun (_, f) -> f = p) fixed_width -> Ok (p ^ " | None")
    | Ok _ -> Error (t ^ ": std::optional of a value type only (an object's `T | None` is a pointer that may be null)")
    | Error e -> Error e)
  | "void" -> Ok "None"
  | "bool" -> Ok "bool"
  | "double" -> Ok "float"
  | "std::int64_t" | "int64_t" | "long long" | "snakehead::Int" -> Ok "int"
  | "std::string_view" | "string_view" | "str_view" | "snakehead::str" -> Ok "str"
  | "const char *" | "char *" -> Error "a bare char pointer: pass std::string_view or str_view (UTF-8 with a length)"
  | _ -> (
    match List.assoc_opt t fixed_width with
    | Some p -> Ok p
    | None -> (
      (* a coroutine (an async def's call) the host runs as a task (SPEC.md 9.4 C6) *)
      let n = String.length t in
      let pointee = if n > 2 && t.[n - 1] = '*' then Some (strip (String.sub t 0 (n - 1))) else None in
      match Option.bind pointee (template_arg "snakehead::Coroutine") with
      | Some r ->
        let r = strip r in
        if r = "snakehead::NoneType" then Ok "Coroutine[None, None, None]"
        else Result.map (fun p -> "Coroutine[None, None, " ^ p ^ "]") (value_type ~classes r)
      | None -> container_type ~classes t ~inner:false))

(* The Python type of the items of a parameter `std::span<const T>` (None for another type): values
   that cross as themselves, which the host sees for the call only. *)
let span_item ~classes (t : string) : (string, string) result option =
  Option.map (fun inner ->
      let n = String.length inner in
      let ends s = String.ends_with ~suffix:s inner in
      let read_only = String.starts_with ~prefix:"const " inner || ends "*const" || ends "* const" in
      if List.length (split_top inner) > 1 then Error (t ^ ": a std::span of any length: leave its extent out")
      else if not read_only then
        Error (t ^ ": a host does not write what it is given: std::span<const T> (std::span<T* const> of objects)")
      else if ends "const" then class_pointer ~classes (String.trim (String.sub inner 0 (n - 5)))
      else match strip inner with
        | "std::string_view" | "string_view" -> Ok "str"
        | "double" -> Ok "float"
        | "bool" -> Ok "bool"
        | i when is_int64 i -> Ok "int"
        | i -> (match List.assoc_opt i fixed_width with
            | Some p -> Ok p
            | None -> Error (t ^ ": the items are std::string_view, std::int64_t, double, bool, a fixed-width number or T* const of a class of this API")))
    (template_arg "std::span" (strip t))

(* -- script-heap fields of host classes (SPEC.md 5.2 B3) --------------------------------- *)

(* A field the generated trace function traces: a snakehead::member<T> or snakehead::member_vec<T> of a
   class of this API. Another field into the script heap (a container, a str, a function
   value, a raw pointer to a heap class) leaves its class out of the stub. *)
type field_kind = Plain | Traced | Untraced of string

let field_kind ~classes (t : string) =
  let t = strip t in
  let reference what arg =
    match api_class ~classes (strip arg) with
    | Some _ -> Traced
    | None -> Untraced (Printf.sprintf "a %s of %s, which is not a class of this API" what arg) in
  match template_arg "snakehead::member" t, template_arg "snakehead::member_vec" t with
  | Some a, _ -> reference "snakehead::member" a
  | _, Some a -> reference "snakehead::member_vec" a
  | None, None ->
    let heap = [ "snakehead::list"; "snakehead::dict"; "snakehead::set"; "snakehead::str"; "snakehead::fn"; "snakehead::Handle"; "snakehead::member" ] in
    if List.exists (contains t) heap then Untraced "only snakehead::member<T> and snakehead::member_vec<T> fields are traced"
    else if String.contains t '*' then begin
      let base = strip (String.concat "" (String.split_on_char '*' t)) in
      if api_class ~classes base <> None || base = "snakehead::Object" then
        Untraced "a raw pointer is not traced: declare it snakehead::member<T>"
      else Plain
    end else Plain

(* -- reading the AST ---------------------------------------------------------------- *)

type cmethod = { m_name : string; m_ret : string; m_params : (string * string) list; m_virtual : bool;
                 m_noexcept : bool; m_static : bool; m_allocates_attr : bool; m_reenters_attr : bool;
                 m_noraise_attr : bool; m_defaults : string option list }

type decl =
  | Fn of { qname : string; name : string; ret : string; params : (string * string) list; reenters_attr : bool;
           allocates_attr : bool; noexcept : bool; defaults : string option list }
  | Class of cls
  | Var of { qname : string; name : string; vty : string }  (** a variable of the API's namespace *)

and cls = { qname : string; name : string; bases : string list; methods : cmethod list; complete : bool;
            fields : (string * string) list;  (** name, C++ type *)
            public_fields : string list;  (** the names of its public fields *)
            ctors : ((string * string) list * string option list * bool * bool) list;
                (** its public constructors (not copying or moving): parameters, their default values
                    (Python literals), whether it is noexcept, and whether it is annotated @noraise *)
            statics : string list;  (** its static data members' names (gc_type, descriptor) *)
            marker_off : bool;  (** its snakehead_operators is not `= true` *)
            trace_decl : [ `None | `Declared | `Defined ]  (** its trace_fields, which stubgen generates *) }

let str_field j k = match Json.member k j with Json.String s -> s | _ -> ""
let bool_field j k = match Json.member k j with Json.Bool b -> b | _ -> false
let inner j = match Json.member "inner" j with Json.List l -> l | _ -> []
let qual_type j = match Json.member "type" j with Json.Assoc _ as t -> str_field t "qualType" | _ -> ""

let return_type fn_type =
  match String.index_opt fn_type '(' with Some k -> String.trim (String.sub fn_type 0 k) | None -> fn_type

let params j =
  List.filter_map (fun p -> if str_field p "kind" = "ParmVarDecl" then Some (str_field p "name", qual_type p) else None) (inner j)

(* A parameter's default value as a Python literal (a number, a bool, nullptr as None), or none
   (no default, or one stubgen cannot write). *)
let rec literal j =
  match (str_field j "kind", inner j) with
  | ("ImplicitCastExpr" | "ConstantExpr" | "ParenExpr" | "CXXFunctionalCastExpr" | "ExprWithCleanups"
    | "MaterializeTemporaryExpr" | "CStyleCastExpr" | "CXXConstructExpr" | "CXXBindTemporaryExpr"), [ x ] ->
    (* (a snakehead::Int made from an integer literal: its converting constructor) *)
    literal x
  | "IntegerLiteral", _ -> Some (str_field j "value")
  | "FloatingLiteral", _ ->
    let v = str_field j "value" in
    if String.exists (fun c -> c = '.' || c = 'e' || c = 'E' || c = 'n' || c = 'i') v then Some v else Some (v ^ ".0")
  | "CXXBoolLiteralExpr", _ -> Some (if bool_field j "value" then "True" else "False")
  | "CXXNullPtrLiteralExpr", _ -> Some "None"
  (* std::nullopt, a std::optional parameter's default *)
  | "DeclRefExpr", _ when (match Json.member "referencedDecl" j with Json.Assoc _ as d -> str_field d "name" = "nullopt" | _ -> false) ->
    Some "None"
  | "StringLiteral", _ ->
    (* a std::string_view parameter's default: a plain string literal (clang writes it as C++
       spells it, which for printable ASCII without escapes is Python's spelling too) *)
    let v = str_field j "value" in
    if String.length v >= 2 && v.[0] = '"' && String.for_all (fun c -> c >= ' ' && c <= '~' && c <> '\\') v then Some v
    else None
  (* a std::span parameter's `{}` *)
  | "CXXConstructExpr", [] when contains (Json.to_string (Json.member "type" j)) "std::span<" -> Some "[]"
  | "UnaryOperator", [ x ] when str_field j "opcode" = "-" -> Option.map (fun v -> "-" ^ v) (literal x)
  | _ -> None

let defaults j =
  List.filter_map (fun p ->
      if str_field p "kind" <> "ParmVarDecl" then None
      else Some (match (Json.member "init" p, inner p) with Json.String _, [ x ] -> literal x | _ -> None)) (inner j)

let has_annotation name j =
  List.exists (fun a -> str_field a "kind" = "AnnotateAttr" && contains (Json.to_string a) name) (inner j)

let has_reenters_attr = has_annotation "snakehead::reenters"

(* Declarations: those inside an `export` (module interface), or inside the
   namespace given (header). *)
(* A type with each alias of [aliases] (name, what it stands for) replaced, inside template
   arguments too, until none is left. *)
let resolve_aliases (aliases : (string * string) list) (t : string) =
  let is_id c = match c with 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_' | ':' -> true | _ -> false in
  let rec go depth t =
    let b = Buffer.create (String.length t) and changed = ref false and i = ref 0 in
    let n = String.length t in
    while !i < n do
      if is_id t.[!i] then begin
        let j = ref !i in
        while !j < n && is_id t.[!j] do incr j done;
        let tok = String.sub t !i (!j - !i) in
        (match List.assoc_opt tok aliases with
         | Some r -> Buffer.add_string b r; changed := true
         | None -> Buffer.add_string b tok);
        i := !j
      end else begin
        Buffer.add_char b t.[!i];
        incr i
      end
    done;
    if !changed && depth < 8 then go (depth + 1) (Buffer.contents b) else Buffer.contents b in
  if aliases = [] then t else go 0 t

(* What `export` is read as where a module interface is read as plain C++ ([plain_cpp]): a linkage specification of
   a linkage specification, which changes no declaration, and which nobody writes. *)
let export_macro = "#define export extern \"C++\" extern \"C++\""

let is_export_mark j =
  let cxx x = str_field x "kind" = "LinkageSpecDecl" && str_field x "language" = "C++" in
  cxx j && not (bool_field j "hasBraces") && (match inner j with [ x ] -> cxx x | _ -> false)

let collect (root : Json.t) ~(module_mode : bool) ~(namespace : string option) : decl list =
  let out = ref [] in
  let aliases = ref [] in
  let rec walk path exported j =
    let kind = str_field j "kind" in
    if bool_field j "isImplicit" then ()
    else
      match kind with
      | "NamespaceDecl" -> List.iter (walk (path @ [ str_field j "name" ]) exported) (inner j)
      | "ExportDecl" -> List.iter (walk path true) (inner j)
      | "LinkageSpecDecl" -> List.iter (walk path (exported || is_export_mark j)) (inner j)
      | "TypeAliasDecl" | "TypedefDecl" when path <> [] ->
        aliases := (path, str_field j "name", qual_type j) :: !aliases
      | "FunctionDecl" | "CXXRecordDecl" | "VarDecl" ->
        let wanted =
          if module_mode then exported
          else match namespace with
            | Some ns -> (match path with first :: _ -> first = ns | [] -> false)
            | None -> false
        in
        if wanted then begin
          let name = str_field j "name" in
          let qname = String.concat "::" (path @ [ name ]) in
          if kind = "VarDecl" then begin
            if path <> [] && not (List.exists (function Var v -> v.qname = qname | _ -> false) !out) then
              out := Var { qname; name; vty = qual_type j } :: !out
          end
          else if kind = "FunctionDecl" then
            out := Fn { qname; name; ret = return_type (qual_type j); params = params j; reenters_attr = has_reenters_attr j;
                        allocates_attr = has_annotation "snakehead::allocates" j;
                        noexcept = contains (qual_type j) "noexcept"; defaults = defaults j } :: !out
          else if name <> "" then begin
            let bases = match Json.member "bases" j with
              | Json.List bs -> List.map (fun b -> match Json.member "type" b with Json.Assoc _ as t -> str_field t "qualType" | _ -> "") bs
              | _ -> [] in
            let public = ref (str_field j "tagUsed" <> "class") in
            let methods = List.filter_map (fun m ->
                match str_field m "kind" with
                | "AccessSpecDecl" -> public := (str_field m "access" = "public"); None
                | "CXXMethodDecl" when !public && not (bool_field m "isImplicit") ->
                  let n = str_field m "name" in
                  if (String.length n >= 8 && String.sub n 0 8 = "operator") || n = "trace_fields" then None
                  else Some { m_name = n; m_ret = return_type (qual_type m); m_params = params m; m_virtual = bool_field m "virtual";
                              m_noexcept = contains (qual_type m) "noexcept"; m_static = str_field m "storageClass" = "static";
                              m_allocates_attr = has_annotation "snakehead::allocates" m; m_reenters_attr = has_reenters_attr m;
                              m_noraise_attr = has_annotation "snakehead::noraise" m; m_defaults = defaults m }
                | _ -> None) (inner j) in
            let fields = List.filter_map (fun f ->
                if str_field f "kind" = "FieldDecl" then Some (str_field f "name", qual_type f) else None) (inner j) in
            (* the public fields and constructors, in a second walk over the access specifiers *)
            let public = ref (str_field j "tagUsed" <> "class") in
            let public_fields = ref [] and ctors = ref [] in
            List.iter (fun m ->
                match str_field m "kind" with
                | "AccessSpecDecl" -> public := (str_field m "access" = "public")
                | "FieldDecl" when !public -> public_fields := str_field m "name" :: !public_fields
                | "CXXConstructorDecl" when !public && not (bool_field m "isImplicit") ->
                  let ps = params m in
                  let copying = match ps with
                    | [ (_, t) ] -> contains t (name ^ " &") || contains t (name ^ "&")
                    | _ -> false in
                  if not copying then ctors := (ps, defaults m, contains (qual_type m) "noexcept", has_annotation "snakehead::noraise" m) :: !ctors
                | _ -> ()) (inner j);
            let public_fields = List.rev !public_fields and ctors = List.rev !ctors in
            let statics = List.filter_map (fun f ->
                if str_field f "kind" = "VarDecl" then Some (str_field f "name") else None) (inner j) in
            let marker_off = List.exists (fun f ->
                str_field f "kind" = "VarDecl" && str_field f "name" = "snakehead_operators"
                && (match List.filter (fun x -> not (String.ends_with ~suffix:"Attr" (str_field x "kind"))) (inner f) with
                    | [ x ] -> literal x <> Some "True"
                    | _ -> true)) (inner j) in
            let trace_decl = List.fold_left (fun acc m ->
                if str_field m "kind" = "CXXMethodDecl" && str_field m "name" = "trace_fields" then
                  if List.exists (fun b -> str_field b "kind" = "CompoundStmt") (inner m) then `Defined else `Declared
                else acc) `None (inner j) in
            (* a forward declaration followed by the definition: keep the definition *)
            let complete = bool_field j "completeDefinition" in
            out := List.filter (function Class c -> not (c.qname = qname && not c.complete) | _ -> true) !out;
            if complete || not (List.exists (function Class c -> c.qname = qname | _ -> false) !out) then
              out := Class { qname; name; bases; methods; complete; fields; public_fields; ctors; statics; marker_off; trace_decl } :: !out
          end
        end
      | _ -> ()
  in
  List.iter (walk [] false) (inner root);
  (* the aliases of the API's own namespaces (`using Counts = snakehead::dict<...>`), by their
     qualified and unqualified names: clang prints a type as it was written *)
  let spaces = List.sort_uniq compare (List.filter_map (fun d ->
      let q = match d with Fn f -> f.qname | Class c -> c.qname | Var v -> v.qname in
      match String.index_opt q ':' with Some k -> Some (String.sub q 0 k) | None -> None) !out) in
  let table = List.concat_map (fun (path, name, target) ->
      if List.mem (List.hd path) spaces then [ (String.concat "::" (path @ [ name ]), target); (name, target) ] else [])
      !aliases in
  let ty t = resolve_aliases table t in
  let decls = List.map (function
      | Fn f -> Fn { f with ret = ty f.ret; params = List.map (fun (n, t) -> (n, ty t)) f.params }
      | Class c ->
        Class { c with methods = List.map (fun m -> { m with m_ret = ty m.m_ret; m_params = List.map (fun (n, t) -> (n, ty t)) m.m_params }) c.methods;
                       fields = List.map (fun (n, t) -> (n, ty t)) c.fields;
                       ctors = List.map (fun (ps, ds, ne, nr) -> (List.map (fun (n, t) -> (n, ty t)) ps, ds, ne, nr)) c.ctors }
      | Var v -> Var { v with vty = ty v.vty }) !out in
  List.rev decls

(* -- containers and operators (docs/hosts.md) --------------------------------------------- *)

(* In a class that declares `static constexpr bool snakehead_operators = true;`, or derives from one,
   the methods of these names are the special methods, and nothing else: their C++ shape. *)
let operator_marker = "snakehead_operators"
let operators = [
  ("len", ("__len__", "std::int64_t len() noexcept"));
  ("at", ("__getitem__", "T at(std::int64_t i) noexcept"));
  ("eq", ("__eq__", "bool eq(C* other) noexcept (C: the class itself)"));
  ("hash", ("__hash__", "std::int64_t hash() noexcept"));
  ("add", ("__add__", "R add(T other) noexcept")); ("radd", ("__radd__", "R radd(T other) noexcept"));
  ("sub", ("__sub__", "R sub(T other) noexcept")); ("rsub", ("__rsub__", "R rsub(T other) noexcept"));
  ("mul", ("__mul__", "R mul(T other) noexcept")); ("rmul", ("__rmul__", "R rmul(T other) noexcept"));
  ("neg", ("__neg__", "R neg() noexcept")) ]
let arithmetic = [ "add"; "radd"; "sub"; "rsub"; "mul"; "rmul"; "neg" ]

(* Whether [m] has the shape its name asks for; [of_]: the names of the class an eq() compares, its own,
   or the base's whose virtual eq() it overrides. (eq() and hash() may be virtual among the host's
   classes; a script class overrides neither.) *)
let operator_fits ~(of_ : string list) (m : cmethod) =
  m.m_noexcept && not ((m.m_virtual && not (List.mem m.m_name [ "eq"; "hash" ])) || m.m_static || m.m_reenters_attr)
  && (match (m.m_name, m.m_params) with
      | "len", [] -> is_int64 m.m_ret
      | "at", [ (_, t) ] -> is_int64 t && strip m.m_ret <> "void"
      | "eq", [ (_, t) ] ->
        let t = strip t in
        let n = String.length t in
        strip m.m_ret = "bool" && n > 1 && t.[n - 1] = '*' && List.mem (strip (String.sub t 0 (n - 1))) of_
      | "hash", [] -> is_int64 m.m_ret
      | "neg", [] | ("add" | "radd" | "sub" | "rsub" | "mul" | "rmul"), [ _ ] -> strip m.m_ret <> "void"
      | _ -> false)

(* -- writing the stub --------------------------------------------------------------- *)

let glob_match pat s =
  (* `*` matches any run of characters *)
  let pn = String.length pat and sn = String.length s in
  let rec go i j =
    if i = pn then j = sn
    else if pat.[i] = '*' then go (i + 1) j || (j < sn && go i (j + 1))
    else j < sn && pat.[i] = s.[j] && go (i + 1) (j + 1)
  in
  go 0 0

(* The stub's text, and the trace functions' C++ when the NAME.stubgen.py names trace_output. *)
let render (spec : P.stubspec) (decls : decl list) : string * string option =
  let excluded q = List.exists (fun p -> glob_match p q) spec.exclude in
  let decls = List.filter (function
      | Fn f -> not (excluded f.qname)
      | Class c -> not (excluded c.qname)
      | Var v -> spec.attributes && not (excluded v.qname)) decls in
  let classes = List.filter_map (function Class c -> Some (c.qname, c.name) | Fn _ | Var _ -> None) decls in
  (* whether a base class of [c] among the API's (directly or not) claims its method [name]
     @noraise: a C++ override of it keeps the claim (SPEC.md 5.2 B5) *)
  let class_decls = List.filter_map (function Class c -> Some c | Fn _ | Var _ -> None) decls in
  let rec base_claims_noraise (c : cls) name =
    List.exists (fun bq ->
        let s = strip bq in
        match List.find_opt (fun (b : cls) -> b.qname = s || b.name = s) class_decls with
        | None -> false
        | Some b -> (
          match List.find_opt (fun m -> m.m_name = name) b.methods with
          | Some m when m.m_noraise_attr
                        || (match List.assoc_opt (b.qname ^ "::" ^ name) spec.functions with Some f -> f.noraise | None -> false) ->
            true
          | _ -> base_claims_noraise b name)) c.bases in
  let b = Buffer.create 4096 in
  let add fmt = Printf.bprintf b fmt in
  let source = match (spec.header, spec.module_interface) with
    | Some h, _ -> Filename.basename h
    | _, Some m -> Filename.basename m
    | _ -> "" in
  add "\"\"\"The host API %s, generated by `snakehead stubgen` from %s (%s); do not edit.\"\"\"\n"
    spec.module_name source (Filename.basename spec.spfile);
  let body = Buffer.create 4096 in
  let uses = Hashtbl.create 8 in
  let ty t = match py_type ~classes t with
    | Ok p ->
      if contains p "snakehead." then Hashtbl.replace uses "snakehead" ();
      if contains p "Callable[" then Hashtbl.replace uses "Callable" ();
      if contains p "Coroutine[" then Hashtbl.replace uses "Coroutine" ();
      Ok p
    | Error e -> Error e in
  let signature ?(defaults = []) ?(optional = false) ?(virtual_ = false) ?(who = "") ?spec_fn ~self params ret =
    (* which parameter is *args, and the first one passed only by keyword *)
    let wrong fmt = Printf.ksprintf (fun why -> failwith (Printf.sprintf "%s: %s: %s" spec.spfile who why)) fmt in
    let place what n = match List.find_index (fun (p, _) -> p = n) params with
      | Some i -> i | None -> wrong "%s=%S: it has no parameter of that name" what n in
    let args_at = Option.map (place "args") (Option.bind spec_fn (fun (s : P.fnspec) -> s.args)) in
    let kw_at = Option.map (place "keyword_only") (Option.bind spec_fn (fun (s : P.fnspec) -> s.keyword_only)) in
    let keyword_from = match (args_at, kw_at) with
      | Some _, Some _ -> wrong "keyword_only=: every parameter after *args is keyword-only already"
      | Some i, None -> Some (i + 1)
      | None, k -> k in
    (match (args_at, keyword_from) with
     | (Some _ | None), Some _ when virtual_ -> wrong "args= and keyword_only= are not for a virtual method"
     | Some i, _ when span_item ~classes (snd (List.nth params i)) = None -> wrong "args=: %s is not a std::span<const T>" (fst (List.nth params i))
     | _ -> ());
    Option.iter (fun k -> List.iteri (fun i (n, _) -> if i >= k && n = "" then wrong "a keyword-only parameter needs a name in the C++") params) keyword_from;

    (* a virtual method's std::int64_t is i64 (generated code's spelling of it, which a script
       override's C++ signature then has; docs/design/integers.md section 6) *)
    let ty t = if virtual_ && is_int64 t then (Hashtbl.replace uses "snakehead" (); Ok "snakehead.types.i64") else ty t in
    (* with attributes=True, a parameter's default value (None for a null class pointer, whose
       type then admits None) *)
    let default_of i = if spec.attributes then Option.join (List.nth_opt defaults i) else None in
    let ps = List.mapi (fun i (n, t) ->
        let ty t = match span_item ~classes t with
          | None -> ty t
          | Some (Ok p) when contains p "snakehead." && args_at <> Some i ->
            Error (Printf.sprintf "%s | list[%s]: a fixed-width number in a union is not supported yet: take std::int64_t or double, or make it *args (args=)" p p)
          | Some (Ok p) ->
            if contains p "snakehead." then Hashtbl.replace uses "snakehead" ();
            Ok (if args_at = Some i then p else Printf.sprintf "%s | list[%s]" p p)
          | Some (Error e) -> Error e in
        let n = if args_at = Some i then "*" ^ n else n in
        match ty t with
        | Ok p -> (
          match default_of i with
          | Some "None" when String.ends_with ~suffix:" | None" p -> Ok (n ^ ": " ^ p ^ " = None")
          | Some "None" -> Ok (n ^ ": " ^ p ^ " | None = None")
          | Some _ when args_at = Some i -> Ok (n ^ ": " ^ p)
          | Some d -> Ok (n ^ ": " ^ p ^ " = " ^ d)
          | None -> Ok (n ^ ": " ^ p))
        | Error e -> Error (n ^ ": " ^ e)) params in
    match (List.find_opt Result.is_error ps, ty ret) with
    | Some (Error e), _ -> Error e
    | _, Error e -> Error ("return: " ^ e)
    | _, Ok _ when optional && not (String.contains (strip ret) '*') ->
      Error "optional=True: the result is not a pointer to a class of this API"
    | _, Ok r ->
      let ps = List.map (function Ok s -> s | Error _ -> "") ps in
      let ps = match kw_at with
        | Some k -> List.filteri (fun i _ -> i < k) ps @ [ "*" ] @ List.filteri (fun i _ -> i >= k) ps
        | None -> ps in
      (* optional=True: a class pointer that may be null *)
      let r = if optional then r ^ " | None" else r in
      Ok ("(" ^ String.concat ", " ((if self then [ "self" ] else []) @ ps) ^ ") -> " ^ r)
  in
  List.iter (fun (c : cls) ->
      if c.marker_off then
        failwith (Printf.sprintf "%s: %s::%s: write `static constexpr bool %s = true;`, or leave it out" spec.spfile c.qname operator_marker operator_marker))
    class_decls;
  let rec marked (c : cls) =
    List.mem operator_marker c.statics
    || List.exists (fun bq -> let s = strip bq in
                     List.exists (fun (b : cls) -> (b.qname = s || b.name = s) && marked b) class_decls) c.bases in
  let skipped = ref [] in
  (* script-heap fields (SPEC.md 5.2 B3): member<T> and member_vec<T> of this API's classes are
     traced by the trace_fields stubgen generates; any other leaves the class out *)
  let kinds (c : cls) = List.map (fun (f, t) -> (f, t, field_kind ~classes t)) c.fields in
  let traced c = List.filter_map (fun (f, _, k) -> if k = Traced then Some f else None) (kinds c) in
  let left_out c =
    match List.find_opt (fun (_, _, k) -> match k with Untraced _ -> true | _ -> false) (kinds c) with
    | Some (f, t, Untraced why) -> Some (Printf.sprintf "its field %s (%s) points into the script heap: %s" f t why)
    | _ when spec.descriptors && not (List.mem "gc_type" c.statics && List.mem "descriptor" c.statics) ->
      Some "descriptors=True: declare `static const snakehead::GcType gc_type;` and `static const snakehead::Descriptor descriptor;`, which snakehead stubgen defines"
    | _ -> (
      match c.trace_decl with
      | `Defined -> Some "it defines trace_fields, which snakehead stubgen generates: declare it only"
      | `None when traced c <> [] ->
        Some (Printf.sprintf "its field %s refers into the script heap: declare `void trace_fields(snakehead::Tracer& t) const;`, which snakehead stubgen generates"
                (List.hd (traced c)))
      | `Declared when spec.trace_output = None ->
        Some "it declares trace_fields: name the generated file with trace_output= in the NAME.stubgen.py"
      | _ -> None) in
  let api_base c = List.find_map (fun bq ->
      let s = strip bq in
      List.find_map (fun (q, _) -> if q = s || last_name q = last_name s then Some q else None) classes) c.bases in
  (* trace_fields of each class that declares it: its base's part, then its own fields *)
  let traces = Buffer.create 1024 in
  List.iter (function
      | Class c when c.trace_decl = `Declared && left_out c = None ->
        let calls = (match api_base c with Some b -> [ Printf.sprintf "    snakehead::trace_base<%s>(this, t);" b ] | None -> [])
                    @ List.map (fun f -> Printf.sprintf "    snakehead::trace(t, this->%s);" f) (traced c) in
        Printf.bprintf traces "\nvoid %s::trace_fields(snakehead::Tracer&%s) const\n{\n%s}\n" c.qname (if calls = [] then "" else " t")
          (String.concat "" (List.map (fun l -> l ^ "\n") calls))
      | _ -> ()) decls;
  (* with descriptors=True, each class's collector type and descriptor (step 1a): its
     finalizer when it has a static finalize, its Python name and the stub's module, and its
     ancestors among this API's classes, root first (snakehead::describe gives the kind, the host
     flag and the Object part's offset). Its members wait for the C7 description (1b, 1c). *)
  let descriptors = Buffer.create 1024 in
  if spec.descriptors then begin
    let rec ancestors c =
      match api_base c with
      | Some b -> (
        match List.find_map (function Class k when k.qname = b -> Some k | _ -> None) decls with
        | Some k -> ancestors k @ [ k.qname ]
        | None -> [ b ])
      | None -> (
        match List.find_map runtime_exception c.bases with
        | Some n -> runtime_exception_chain n
        | None -> []) in
    List.iter (function
        | Class c when left_out c = None ->
          let finalize = List.exists (fun m -> m.m_name = "finalize" && List.length m.m_params = 1) c.methods in
          Printf.bprintf descriptors "\nconst snakehead::GcType %s::gc_type = snakehead::heap_type<%s%s>();\n" c.qname c.qname
            (if finalize then ", &" ^ c.qname ^ "::finalize" else "");
          Printf.bprintf descriptors "const snakehead::Descriptor %s::descriptor = snakehead::describe<%s>(%S, %S);\n" c.qname
            (String.concat ", " (c.qname :: ancestors c)) c.name spec.module_name
        | _ -> ()) decls
  end;
  List.iter (function
      | Class c when left_out c <> None ->
        skipped := Printf.sprintf "%s (%s)" c.qname (Option.get (left_out c)) :: !skipped
      | Class c ->
        (* its base: a class of this API, or a built-in exception of the runtime's (an exception
           class of the host's own, deriving from snakehead::Exception or another) *)
        let base = match List.find_map (fun bq ->
            let s = strip bq in
            List.find_map (fun (q, n) -> if q = s || n = s then Some n else None) classes) c.bases with
          | Some n -> "(" ^ n ^ ")"
          | None -> (match List.find_map runtime_exception c.bases with Some n -> "(" ^ n ^ ")" | None -> "") in
        Printf.bprintf body "\n\n@cpp(%S)\nclass %s%s:\n" c.qname c.name base;
        (* an awaitable (deriving from snakehead::Awaitable, SPEC.md 9.4 C6): `await x` gives what
           its result() returns; ready() and result() are what generated code calls *)
        let awaitable = List.exists (fun bq -> strip bq = "snakehead::Awaitable") c.bases in
        let await_method =
          if not awaitable then []
          else match List.find_opt (fun m -> m.m_name = "result" && m.m_params = []) c.methods with
            | None -> skipped := Printf.sprintf "%s::__await__ (an awaitable needs result())" c.qname :: !skipped; []
            | Some m -> (
              match ty m.m_ret with
              | Ok r -> Hashtbl.replace uses "Generator" (); [ Printf.sprintf "    def __await__(self) -> Generator[None, None, %s]: ...\n" r ]
              | Error e -> skipped := Printf.sprintf "%s::__await__ (%s)" c.qname e :: !skipped; []) in
        let own = List.filter (fun m -> not (awaitable && List.mem m.m_name [ "ready"; "result" ])) c.methods in
        (* the setters of its properties (function(property=True, setter="set_x")): written with
           their properties, not as methods of their own *)
        let setters = List.filter_map (fun (q, (s : P.fnspec)) ->
            if String.starts_with ~prefix:(c.qname ^ "::") q && not (String.contains_from q (String.length c.qname + 2) ':')
            then s.setter else None) spec.functions in
        let own = List.filter (fun m -> not (List.mem m.m_name setters)) own in
        (* the methods that are special methods, in a marked class: checked, and those of them that
           stand on another; one of a base's is not defined again, since the C++ is not virtual *)
        let special (m : cmethod) = if marked c then List.assoc_opt m.m_name operators else None in
        let rec has (k : cls) n =
          List.exists (fun (m : cmethod) -> m.m_name = n) k.methods
          || List.exists (fun bq -> let s = strip bq in
                           List.exists (fun (b : cls) -> (b.qname = s || b.name = s) && has b n) class_decls) k.bases in
        List.iter (fun (m : cmethod) ->
            match special m with
            | None ->
              if marked c && List.mem m.m_name [ "iadd"; "isub"; "imul" ] then
                failwith (Printf.sprintf "%s: %s::%s: in a class with %s `a += b` is `a = a + b`, by %s(): an object that other names hold is not changed in place"
                            spec.spfile c.qname m.m_name operator_marker (String.sub m.m_name 1 3))
            | Some (py, shape) ->
              let bad fmt = Printf.ksprintf (fun why -> failwith (Printf.sprintf "%s: %s::%s: %s" spec.spfile c.qname m.m_name why)) fmt in
              if List.length (List.filter (fun (o : cmethod) -> o.m_name = m.m_name) c.methods) > 1 then
                bad "%s is overloaded, and %s is one method" m.m_name py;
              (* the host class above it with a method of the name, and the nearest one of all *)
              let rec above (k : cls) =
                List.concat_map (fun bq -> let s = strip bq in
                                  List.concat_map (fun (b : cls) -> if b.qname = s || b.name = s then b :: above b else []) class_decls) k.bases in
              let bases = above c in
              let over = List.find_map (fun (b : cls) -> Option.map (fun o -> (b, o)) (List.find_opt (fun (o : cmethod) -> o.m_name = m.m_name) b.methods))
                  (List.rev bases) in
              let of_ = match over with Some (b, { m_virtual = true; _ }) when m.m_name = "eq" -> [ b.name; b.qname ] | _ -> [ c.name; c.qname ] in
              (match bases with
               | b :: _ when List.mem m.m_name [ "eq"; "hash" ] && over = None ->
                 bad "%s, its base, has none: a list of %s would compare by identity what a list of %s compares by this one. Declare a virtual %s in %s, in a class with %s"
                   b.name b.name c.name shape b.name operator_marker
               | _ -> ());
              if not (operator_fits ~of_ m) then
                bad "in a class with %s this is %s, `%s`, not virtual and not static: give a method that is something else another name"
                  operator_marker py shape;
              if m.m_name = "at" && not (has c "len") then bad "%s needs a len(), which its index is tested against" py;
              if m.m_name = "hash" && not (has c "eq") then bad "%s needs an eq(): equal objects have equal hashes" py;
              List.iter (fun bq -> let s = strip bq in
                          List.iter (fun (b : cls) ->
                              if (b.qname = s || b.name = s) && marked b && has b m.m_name
                                 && not (match over with Some (_, o) -> o.m_virtual | None -> false) then
                                bad "%s has %s already, which is not virtual: a call through %s would not come here" b.name m.m_name b.name)
                            class_decls) c.bases;
              (match List.assoc_opt (c.qname ^ "::" ^ m.m_name) spec.functions with
               | Some s when s.property || s.setter <> None || s.no_override <> None || s.reenters || s.rename <> None ->
                 bad "property=, setter=, no_override=, reenters= and name= do not go with %s" py
               | _ -> ())) c.methods;
        (* (an override of a base's virtual eq() or hash() is the base's to call: not written again) *)
        let own = List.filter (fun (m : cmethod) ->
            not (marked c && List.mem m.m_name [ "eq"; "hash" ]
                 && List.exists (fun bq -> let s = strip bq in
                                  List.exists (fun (b : cls) -> (b.qname = s || b.name = s) && has b m.m_name) class_decls) c.bases)) own in
        (* methods are called through snakehead::host_call (SPEC.md 5.2 B17-B19): noexcept,
           @allocates as host functions are; a virtual one is spelled as a script override's
           C++ is, since its arguments pass unconverted *)
        let methods = await_method @ List.filter_map (fun m ->
            let mq = c.qname ^ "::" ^ m.m_name in
            let spec_fn = List.assoc_opt mq spec.functions in
            (* (an operator that gives an object makes it) *)
            let makes = special m <> None && List.mem m.m_name arithmetic && String.contains m.m_ret '*' in
            let allocates = makes || m.m_allocates_attr || (match spec_fn with Some s -> s.allocates | None -> false) in
            let reenters = m.m_reenters_attr || (match spec_fn with Some s -> s.reenters | None -> false) in
            let optional = match spec_fn with Some s -> s.optional | None -> false in
            let property = match spec_fn with Some s -> s.property | None -> false in
            let setter = match spec_fn with Some s -> s.setter | None -> None in
            let no_override = match spec_fn with Some s -> s.no_override | None -> None in
            (* @noraise (SPEC.md 5.2 B5): the host cannot take an exception from it, so neither its
               implementation nor a script override lets one out (the compiler checks overrides) *)
            let noraise = m.m_noraise_attr || (match spec_fn with Some s -> s.noraise | None -> false)
                          || (m.m_virtual && base_claims_noraise c m.m_name)
                          || (special m <> None && List.mem m.m_name [ "eq"; "hash" ]) in
            let skip why = skipped := Printf.sprintf "%s (%s)" mq why :: !skipped; None in
            (* what the NAME.stubgen.py asks of a method that cannot have it: an error, not a skip *)
            let misconfigured why = failwith (Printf.sprintf "%s: %s: %s" spec.spfile mq why) in
            let override_spelling () =
              List.find_opt (fun t -> strip t <> "void" && (not (is_int64 t)) && Result.is_error (value_type ~classes t))
                (m.m_ret :: List.map snd m.m_params) in
            if property && (m.m_params <> [] || m.m_virtual || m.m_static || strip m.m_ret = "void") then
              misconfigured "property=True: a property takes no arguments, returns a value, is not virtual and not static"
            else if optional && not (String.contains (strip m.m_ret) '*') then
              misconfigured "optional=True: the result is not a pointer to a class of this API"
            else if no_override <> None && m.m_virtual then
              misconfigured "no_override=: the method is virtual, so script classes may override it"
            else if setter <> None && not property then
              misconfigured "setter=: for a property (property=True)"
            else if m.m_static then skip "a static method: make it a function"
            else if reenters then
              skip "a host method cannot re-enter script code: make it a host function marked @reenters (SPEC.md 5.2 B19)"
            else
              (* the property's setter: `void set_x(T) noexcept` of the same class, T the
                 property's type (with optional=True it takes None too, a null pointer) *)
              let setter_lines =
                match setter with
                | None -> ""
                | Some sn -> (
                  let sq = c.qname ^ "::" ^ sn in
                  match List.find_opt (fun s -> s.m_name = sn) c.methods with
                  | None -> misconfigured (Printf.sprintf "setter=: the class has no public method %s" sn)
                  | Some s when s.m_virtual || s.m_static || (not s.m_noexcept) || strip s.m_ret <> "void"
                                || List.length s.m_params <> 1 || s.m_reenters_attr ->
                    misconfigured (Printf.sprintf "setter=: %s takes one value, returns nothing, is noexcept, not virtual and not static" sn)
                  | Some s -> (
                    match (ty (snd (List.hd s.m_params)), ty m.m_ret) with
                    | Ok p, Ok r when p = r ->
                      let p = if optional then p ^ " | None" else p in
                      let allocates = s.m_allocates_attr
                                      || (match List.assoc_opt sq spec.functions with Some f -> f.allocates | None -> false) in
                      Printf.sprintf "\n    @%s.setter\n    @cpp(%S)\n%s    def %s(self, value: %s) -> None: ...\n" m.m_name sq
                        (if allocates then "    @allocates\n" else "") m.m_name p
                    | Ok p, Ok r ->
                      misconfigured (Printf.sprintf "setter=: %s takes a %s, and the property is a %s" sn p r)
                    | Error e, _ | _, Error e -> misconfigured (Printf.sprintf "setter=: %s: %s" sn e))) in
              match signature ~defaults:m.m_defaults ~optional ~virtual_:(m.m_virtual && special m = None) ~who:mq ?spec_fn ~self:true m.m_params m.m_ret with
              | Ok _ when m.m_virtual && special m = None && override_spelling () <> None ->
                skip (Printf.sprintf "a virtual method takes and returns what a script override's C++ does, and %s is not generated code's spelling (snakehead::Int, std::int64_t as i64, double, snakehead::str...)"
                        (strip (Option.get (override_spelling ()))))
              | Ok _ when (not m.m_virtual) && not m.m_noexcept ->
                skip "not noexcept: an exception would pass through generated code, which has none"
              | Ok s ->
                let name, s, more = match special m with
                  | None -> (m.m_name, s, "")
                  | Some ("__getitem__", _) ->
                    (* (its parameter's name is ours; __iter__ is what mypy iterates a class by) *)
                    let ret = (match ty m.m_ret with Ok r -> r | Error _ -> assert false) ^ (if optional then " | None" else "") in
                    Hashtbl.replace uses "Iterator" ();
                    ("__getitem__", "(self, index: int) -> " ^ ret, Printf.sprintf "\n    def __iter__(self) -> Iterator[%s]: ...\n" ret)
                  | Some ("__eq__", _) ->
                    (* (`other: object`, as mypy asks of every __eq__) *)
                    ("__eq__", "(self, other: object) -> bool", "")
                  | Some (py, _) when m.m_params <> [] ->
                    (match (ty (snd (List.hd m.m_params)), ty m.m_ret) with
                     | Ok p, Ok r -> (py, Printf.sprintf "(self, other: %s) -> %s" p (if optional then r ^ " | None" else r), "")
                     | _ -> misconfigured (py ^ " takes one value"))
                  | Some (py, _) -> (py, s, "") in
                Some ((if special m <> None then Printf.sprintf "    @cpp(%S)\n" mq else "")
                      ^ (if property then "    @property\n" else "") ^ (if allocates then "    @allocates\n" else "")
                      ^ (if m.m_virtual && special m = None then "    @virtual\n" else "")
                      ^ (if noraise then (Hashtbl.replace uses "noraise" (); "    @noraise\n") else "")
                      ^ (match no_override with
                         | Some why -> Hashtbl.replace uses "not_overridable" (); Printf.sprintf "    @not_overridable(%S)\n" why
                         | None -> "")
                      ^ Printf.sprintf "    def %s%s: ...\n" name s ^ more ^ setter_lines)
              | Error e -> skip e) own in
        (* attributes=True: its public fields of values (spelled as generated code spells them,
           since a script reads and writes the member itself) and its constructor as __init__
           (make<T>(args...); a script subclass's super().__init__(args...) calls init(args...)) *)
        let fields = if not spec.attributes then [] else List.filter_map (fun (f, t) ->
            if not (List.mem f c.public_fields) then None
            else match value_type ~classes t with
              | Ok p when not (String.contains (strip t) '*') && not (contains p "list[") && not (contains p "dict[")
                          && not (contains p "set[") && not (contains p "Callable[") && p <> "str" ->
                if contains p "snakehead." then Hashtbl.replace uses "snakehead" ();
                Some (Printf.sprintf "    %s: %s\n" f p)
              | Ok _ -> skipped := Printf.sprintf "%s::%s (a field of a reference type: give it a method)" c.qname f :: !skipped; None
              | Error e -> skipped := Printf.sprintf "%s::%s (%s)" c.qname f e :: !skipped; None) c.fields in
        let init = if not spec.attributes then [] else
            match List.sort (fun (a, _, _, _) (b, _, _, _) -> compare (List.length b) (List.length a)) c.ctors with
            | [] -> []
            | (ps, ds, noexcept, claimed) :: _ when ps <> [] -> (
              let has_init = List.exists (fun m -> m.m_name = "init" && List.length m.m_params = List.length ps) c.methods in
              let init = c.qname ^ "::init" in   (* (what the NAME.stubgen.py says of init() is the constructor's) *)
              let ctor = c.qname ^ "::" ^ c.name in
              (match List.assoc_opt ctor spec.functions with
               | Some f when f.reenters || f.allocates || f.rename <> None || f.args <> None || f.keyword_only <> None || f.optional || f.property
                             || f.setter <> None || f.no_override <> None ->
                 failwith (Printf.sprintf "%s: %s: of a constructor only noraise=True is said: say the rest of %s" spec.spfile ctor init)
               | _ -> ());
              match signature ~defaults:ds ~who:init ?spec_fn:(List.assoc_opt init spec.functions) ~self:true ps "void" with
              | Ok _ when not noexcept ->
                skipped := Printf.sprintf "%s's constructor (not noexcept)" c.qname :: !skipped; []
              | Ok _ when not has_init ->
                skipped := Printf.sprintf "%s's constructor (a script subclass's super().__init__ calls init() with its parameters: declare it)" c.qname :: !skipped; []
              | Ok s ->
                (* (of a constructor or an init() that makes script objects: a script subclass's
                   super().__init__() is a call of init(), checked as any other) *)
                let allocates = List.exists (fun m -> m.m_name = "init" && m.m_allocates_attr) c.methods
                                || (match List.assoc_opt init spec.functions with Some f -> f.allocates | None -> false) in
                (* the claim is of both, the constructor and init(): they are the stub's one __init__ *)
                let noraise = claimed || List.exists (fun m -> m.m_name = "init" && m.m_noraise_attr) c.methods
                              || List.exists (fun q -> match List.assoc_opt q spec.functions with Some f -> f.noraise | None -> false) [ init; ctor ] in
                if noraise then Hashtbl.replace uses "noraise" ();
                [ Printf.sprintf "%s%s    def __init__%s: ...\n" (if allocates then "    @allocates\n" else "")
                    (if noraise then "    @noraise\n" else "") s ]
              | Error e -> skipped := Printf.sprintf "%s's constructor (%s)" c.qname e :: !skipped; [])
            | _ -> [] in
        if init = [] && List.mem_assoc (c.qname ^ "::" ^ c.name) spec.functions then
          failwith (Printf.sprintf "%s: %s::%s: the stub has no __init__ to say this of (attributes=True, and a public noexcept constructor with parameters and its init())"
                      spec.spfile c.qname c.name);
        let methods = List.filter (fun s -> not (spec.attributes && contains s "    def init(")) methods in
        let lines = (if fields = [] then [] else [ String.concat "" fields ]) @ init @ methods in
        if lines = [] then Buffer.add_string body "    ...\n"
        else Buffer.add_string body (String.concat "\n" lines)
      | Var v -> (
        (* attributes=True: a variable holding an object of the API's classes, as a module variable *)
        match class_pointer ~classes (strip v.vty) with
        | Ok p ->
          Hashtbl.replace uses "Annotated" ();
          Printf.bprintf body "\n\n%s: Annotated[%s, cpp(%S)]\n" v.name p v.qname
        | Error _ -> ())
      | Fn f ->
        let spec_fn = List.assoc_opt f.qname spec.functions in
        let reenters = f.reenters_attr || (match spec_fn with Some s -> s.reenters | None -> false) in
        let allocates = f.allocates_attr || (match spec_fn with Some s -> s.allocates | None -> false) in
        let name = match spec_fn with Some { rename = Some n; _ } -> n | _ -> f.name in
        let optional = match spec_fn with Some s -> s.optional | None -> false in
        (match spec_fn with
         | Some s when s.property || s.no_override <> None || s.setter <> None || s.noraise ->
           failwith (Printf.sprintf "%s: %s: property=, setter=, no_override= and noraise= are for methods" spec.spfile f.qname)
         | _ -> ());
        if optional && not (String.contains (strip f.ret) '*') then
          failwith (Printf.sprintf "%s: %s: optional=True: the result is not a pointer to a class of this API" spec.spfile f.qname);
        if reenters && List.exists (fun (_, t) -> span_item ~classes t <> None) f.params then
          skipped := Printf.sprintf "%s (a re-entering host call takes no std::span: the script code it runs may change what it sees)" f.qname :: !skipped
        else if reenters && strip f.ret <> "bool" then
          skipped := Printf.sprintf "%s (a re-entering host call must return bool: true when the script code it called failed)" f.qname :: !skipped
        else
          match signature ~defaults:f.defaults ~optional ~who:f.qname ?spec_fn ~self:false f.params (if reenters then "void" else f.ret) with
          | Ok _ when not f.noexcept ->
            skipped := Printf.sprintf "%s (not noexcept: an exception would pass through generated code, which has none)" f.qname :: !skipped
          | Ok s ->
            Printf.bprintf body "\n\n@cpp(%S)\n%s%sdef %s%s: ...\n" f.qname (if allocates then "@allocates\n" else "")
              (if reenters then "@reenters\n" else "") name s
          | Error e -> skipped := Printf.sprintf "%s (%s)" f.qname e :: !skipped) decls;
  (match List.filter (Hashtbl.mem uses) [ "Callable"; "Coroutine"; "Generator"; "Iterator" ] with
   | [] -> ()
   | names -> add "from collections.abc import %s\n" (String.concat ", " names));
  add "from typing import %sFinal\n\n" (if Hashtbl.mem uses "Annotated" then "Annotated, " else "");
  add "%sfrom snakehead.pragma import allocates, cpp, %s%sreenters, virtual\n" (if Hashtbl.mem uses "snakehead" then "import snakehead.types\n" else "")
    (if Hashtbl.mem uses "noraise" then "noraise, " else "")
    (if Hashtbl.mem uses "not_overridable" then "not_overridable, " else "");
  (match (spec.header, spec.module_interface) with
   | Some h, _ -> add "\n__cpp_header__: Final = %S\n" (Filename.basename h)
   | _, Some _ -> add "\n__cpp_module__: Final = %S\n" spec.module_name
   | _ -> ());
  Buffer.add_buffer b body;
  if !skipped <> [] then begin
    add "\n\n# Not in this stub (no Python form yet):\n";
    List.iter (fun s -> add "#   %s\n" s) (List.rev !skipped)
  end;
  let trace = Option.map (fun _ ->
      let t = Buffer.create 1024 in
      Printf.bprintf t "// The trace functions of %s's host classes, generated by `snakehead stubgen` (%s) from\n" source
        (Filename.basename spec.spfile);
      Buffer.add_string t "// their snakehead::member and snakehead::member_vec fields (SPEC.md 5.2 B3); do not edit.\n";
      if spec.descriptors then
        Buffer.add_string t "// Also their collector types and descriptors (descriptors=True).\n";
      (match (spec.header, spec.module_interface) with
       | Some h, _ -> Printf.bprintf t "#include \"%s\"\n" (Filename.basename h)
       | _ -> Printf.bprintf t "module %s;\n\nimport snakehead;\n" spec.module_name);
      Buffer.add_buffer t traces;
      Buffer.add_buffer t descriptors;
      Buffer.contents t) spec.trace_output in
  (Buffer.contents b, trace)

(* -- the text of annotations --------------------------------------------------------- *)

(* The JSON dump of clang 17 to 20 has an AnnotateAttr without its text ("snakehead::allocates");
   the plain dump of every version has it, whatever macro wrote the attribute. Both dumps walk the
   tree alike, so the nth annotation of one is the nth of the other. *)

(* The texts of the annotations in clang's plain dump, in its order: the rest of the line after
   the attribute's address and place. *)
let annotation_texts file =
  let mark = "-AnnotateAttr 0x" in
  List.filter_map (fun l ->
      if contains l mark then Some (match String.index_opt l '"' with Some i -> String.sub l i (String.length l - i) | None -> "") else None)
    (String.split_on_char '\n' (Syntax.Parse.read_file file))

(* [json] with the text of each annotation that has none, from [texts] (asked only then). *)
let with_annotations (json : Json.t) ~texts ~src : Json.t =
  (* no text: no string but the ones every node has *)
  let bare = List.for_all (function (("id" | "kind"), _) -> true | (_, Json.String _) -> false | _ -> true) in
  let is_annotation kvs = List.assoc_opt "kind" kvs = Some (Json.String "AnnotateAttr") in
  let count = ref 0 and missing = ref false in
  let rec look (j : Json.t) : unit = match j with
    | Json.Assoc kvs ->
      if is_annotation kvs then (incr count; if bare kvs then missing := true);
      List.iter (fun (_, v) -> look v) kvs
    | Json.List l -> List.iter look l
    | _ -> () in
  look json;
  if not !missing then json
  else begin
    let found = texts () in
    if List.length found <> !count || List.mem "" found then
      failwith (Printf.sprintf "%s: stubgen cannot read the text of its annotations ([[clang::annotate(...)]]) from this clang's dumps (%d in one, %d in the other): name what they say in the NAME.stubgen.py, functions={\"ns::f\": function(allocates=True)}"
                  src !count (List.length found));
    let left = ref found in
    let rec fill (j : Json.t) : Json.t = match j with
      | Json.Assoc kvs when is_annotation kvs ->
        let text = List.hd !left in
        left := List.tl !left;
        Json.Assoc (("annotation", Json.String text) :: List.map (fun (k, v) -> (k, fill v)) kvs)
      | Json.Assoc kvs -> Json.Assoc (List.map (fun (k, v) -> (k, fill v)) kvs)
      | Json.List l -> Json.List (List.map fill l)
      | j -> j in
    fill json
  end

(* -- a module interface as plain C++ -------------------------------------------------- *)

(* [text] without C++20 modules, for a clang that reads none (Xcode's) or cannot build the runtime's (clang 20 with
   MSVC's headers): its module declarations left out, `import snakehead;` as the runtime's header, and a header unit as its
   header; and whether it imports the runtime. None where it imports another module, which only the module itself can
   tell. Lines keep their numbers. Such a directive is the first thing on its line (C++20 [cpp.pre]), so the rest is
   copied, past comments and literals. *)
let plain_cpp (text : string) : (string * bool) option =
  let n = String.length text in
  let b = Buffer.create (n + 256) in
  let other = ref false and runtime = ref false in
  let at i = if i < n then text.[i] else '\000' in
  let is_word c = match c with 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_' -> true | _ -> false in
  let is_space c = c = ' ' || c = '\t' || c = '\r' || c = '\n' in
  let is_digit c = c >= '0' && c <= '9' in
  let rec word_end i = if i < n && is_word text.[i] then word_end (i + 1) else i in
  let word i = String.sub text i (word_end i - i) in
  (* the end of a line, past the lines that a backslash goes on to *)
  let rec line_end i =
    if i >= n then n
    else if text.[i] = '\n' && not (at (i - 1) = '\\' || (at (i - 1) = '\r' && i > 1 && at (i - 2) = '\\')) then i
    else line_end (i + 1) in
  let rec find_from sub i =
    if i + String.length sub > n then n
    else if String.sub text i (String.length sub) = sub then i + String.length sub
    else find_from sub (i + 1) in
  let rec skip i =
    if i < n && is_space text.[i] then skip (i + 1)
    else if at i = '/' && at (i + 1) = '/' then skip (line_end i)
    else if at i = '/' && at (i + 1) = '*' then skip (find_from "*/" (i + 2))
    else i in
  let rec literal_end quote i =
    if i >= n || text.[i] = '\n' then i
    else if text.[i] = '\\' then literal_end quote (i + 2)
    else if text.[i] = quote then i + 1
    else literal_end quote (i + 1) in
  let rec number_end i =
    if i < n && (is_word text.[i] || text.[i] = '.') then number_end (i + 1)
    else if at i = '\'' && is_word (at (i + 1)) then number_end (i + 1)
    else i in
  (* the directive at [i]: what stands for it, and its end, after the `;` *)
  let directive i =
    let i = if word i = "export" then skip (word_end i) else i in
    let keyword = word i in
    let j = skip (word_end i) in
    let close k said = let k = skip k in
      if at k = '[' || at k = ';' then Some (said, min n (find_from ";" k)) else None in
    let rec name_end k = if is_word (at k) || at k = '.' || at k = ':' then name_end (k + 1) else k in
    let named = is_word (at j) || (at j = ':' && at (j + 1) <> ':') in
    if keyword = "module" && at j = ';' then Some ("", j + 1)
    else if keyword = "module" && named then begin
      let k = skip (name_end j) in
      close (if at k = ':' then name_end (skip (k + 1)) else k) ""
    end
    else if keyword = "import" && (at j = '<' || at j = '"') then begin
      let k = find_from (if at j = '<' then ">" else "\"") (j + 1) in
      close k ("#include " ^ String.sub text j (k - j))
    end
    else if keyword = "import" && named then begin
      let k = name_end j in
      match close k "#include \"snakehead/snakehead.hpp\"" with
      | Some _ as d -> if String.sub text j (k - j) = "snakehead" then runtime := true else other := true; d
      | None -> None
    end
    else None in
  let copy i j = Buffer.add_string b (String.sub text i (min n j - i)) in
  (* [first]: nothing but blanks and comments yet on the line *)
  let rec go first i =
    if i < n then begin
      let c = text.[i] in
      let on first j = copy i j; go first (min n j) in
      if c = '\n' then on true (i + 1)
      else if is_space c then on first (i + 1)
      else if c = '/' && at (i + 1) = '/' then on first (line_end i)
      else if c = '/' && at (i + 1) = '*' then on first (find_from "*/" (i + 2))
      else if c = '#' && first then begin
        (* (a path, or the words of an #error, hold no literals) *)
        let rec blanks k = if at k = ' ' || at k = '\t' then blanks (k + 1) else k in
        let k = blanks (i + 1) in
        match word k with
        | "include" | "include_next" ->
          let p = blanks (word_end k) in
          on false (if at p = '<' then literal_end '>' (p + 1) else p)
        | "error" | "warning" -> on false (line_end i)
        | _ -> on false (i + 1)
      end
      else if c = '"' || c = '\'' then on false (literal_end c (i + 1))
      else if is_digit c then on false (number_end i)
      else if is_word c then begin
        let w = word i in
        let e = word_end i in
        if at e = '"' && List.mem w [ "R"; "LR"; "uR"; "UR"; "u8R" ] then begin
          let paren = find_from "(" e in
          on false (find_from (")" ^ String.sub text (e + 1) (max 0 (paren - e - 2)) ^ "\"") paren)
        end
        else match if first && List.mem w [ "module"; "import"; "export" ] then directive i else None with
          | Some (said, j) ->
            Buffer.add_string b said;
            String.iter (fun c -> if c = '\n' then Buffer.add_char b c) (String.sub text i (j - i));
            go (said = "") j
          | None -> on false e
      end
      else on false (i + 1)
    end in
  go true 0;
  if !other then None else Some (Buffer.contents b, !runtime)

(* -- running clang ------------------------------------------------------------------ *)

(* The options of a source read as plain C++. SNAKEHEAD_NO_MODULES: one that includes the runtime's header or imports it, by
   this macro, is to include it. _ALLOW_KEYWORD_MACROS: MSVC's library refuses a macro named as a keyword ([export_macro]). *)
let plain_options = [ "-DSNAKEHEAD_NO_MODULES"; "-D_ALLOW_KEYWORD_MACROS"; "-Wno-pragma-once-outside-header" ]

let run_clang ~clang ?(out = Unix.stdout) args ~what =
  let pid = Unix.create_process clang (Array.of_list (clang :: args)) Unix.stdin out Unix.stderr in
  match Unix.waitpid [] pid with
  | _, Unix.WEXITED 0 -> ()
  | _ -> failwith ("clang could not read " ^ what)

let with_temp suffix f =
  let tmp = Filename.temp_file "snakehead-stubgen" suffix in
  Fun.protect ~finally:(fun () -> Sys.remove tmp) (fun () -> f tmp)

(* [f] with the runtime's header precompiled for a stub file's clang_args, made when first asked for: clang's dumps leave
   out what comes from it, as they do what a module holds (written out, the runtime is 800 MB of JSON). *)
let with_runtime_pch ~clang ~extra_args (f : (string list -> string) -> 'a) : 'a =
  let made = ref [] in
  let pch clang_args = match List.assoc_opt clang_args !made with
    | Some (_, pch) -> pch
    | None ->
      let src = Filename.temp_file "snakehead-stubgen" ".hpp" in
      let pch = src ^ ".pch" in
      made := (clang_args, (src, pch)) :: !made;
      Toolchain.write_file src "#include \"snakehead/snakehead.hpp\"\n";
      run_clang ~clang (Toolchain.clang_flags @ plain_options @ extra_args @ clang_args @ [ "-x"; "c++-header"; src; "-o"; pch ]) ~what:"the runtime's header";
      pch in
  Fun.protect ~finally:(fun () -> List.iter (fun (_, (src, pch)) -> List.iter (fun f -> if Sys.file_exists f then Sys.remove f) [ src; pch ]) !made)
    (fun () -> f pch)

(* [pch]: [with_runtime_pch]'s. [with_modules]: runs what it is given with the options by which clang finds the runtime's module, which it
   has made first; asked only for a source that imports a module other than `snakehead`. *)
let generate (spec : P.stubspec) ~clang ~extra_args ~(pch : string list -> string) ~(with_modules : (string list -> Json.t) -> Json.t) : string * string option =
  let src = match (spec.header, spec.module_interface) with Some h, _ -> h | _, Some m -> m | _ -> assert false in
  (* clang's dump of [file] ([kind]: the option), read by [f] from its file *)
  let dump file options kind f =
    let args = Toolchain.clang_flags @ [ "-fsyntax-only"; "-fno-color-diagnostics"; "-Xclang"; kind ] @ options @ extra_args @ spec.clang_args @ [ file ] in
    with_temp ".txt" (fun tmp ->
        let fd = Unix.openfile tmp [ Unix.O_WRONLY; Unix.O_TRUNC ] 0o644 in
        Fun.protect ~finally:(fun () -> Unix.close fd) (fun () -> run_clang ~clang ~out:fd args ~what:src);
        f tmp) in
  let read file options =
    let json = dump file options "-ast-dump=json" (fun f -> Json.of_string (Syntax.Parse.read_file f)) in
    with_annotations json ~texts:(fun () -> dump file options "-ast-dump" annotation_texts) ~src in
  let text = Syntax.Parse.read_file src in
  let cxx = [ "-x"; "c++" ] in
  let json = match plain_cpp text with
    | None -> with_modules (fun options -> read src ((if spec.header <> None then "-Wno-pragma-once-outside-header" :: cxx else []) @ options))
    | Some (plain, _) when spec.header <> None && plain = text -> read src (plain_options @ cxx)
    | Some (plain, runtime) ->
      with_temp ".cpp" (fun tmp ->
          (* (errors name the source, and its own directory is where its includes are) *)
          let name = String.concat "\\\\" (String.split_on_char '\\' src) in
          Toolchain.write_file tmp (Printf.sprintf "%s\n#line 1 \"%s\"\n%s" export_macro name plain);
          read tmp (plain_options @ [ "-Wno-keyword-macro"; "-Wno-duplicate-decl-specifier"; "-iquote"; Filename.dirname src ]
                    @ (if runtime then [ "-include-pch"; pch spec.clang_args ] else []) @ cxx)) in
  let decls = collect json ~module_mode:(spec.module_interface <> None) ~namespace:spec.namespace in
  if spec.header <> None && spec.namespace = None then failwith (spec.spfile ^ ": a header needs namespace=");
  render spec decls
