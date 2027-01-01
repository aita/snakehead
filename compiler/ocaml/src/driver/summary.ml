(* SPDX-License-Identifier: MIT *)
(* Interface summaries (specification 7.2, 7.6): what the modules importing a module depend
   on, written beside its .cppm as <module>.snki. Not part of the build cache keys: an object is
   keyed by the interface units (or headers) it reads, Build.deps_of.

   A summary has two parts:
   - the module's facts as the checker and the whole-program analyses left them: signatures,
     effects (may raise, by class; whether it may allocate, @noalloc), escape summaries of parameters, class layouts
     (base, fields, value or heap, which methods are virtual and what overrides them);
   - the C++ interface: what an importer's compilation reads from the module's BMI, the module
     interface unit (Cppgen.Split.split_module: declarations, templates and inline functions,
     no bodies of other functions or of member functions), or in the header form the module's
     header, with its comments blanked: they carry Python lines, not code.

   The effects are whole-program facts: a subclass in an importing module that overrides a
   method makes it virtual and may make it error, which changes the summary (and the C++) of
   the module defining it, so that module and every module depending on it are redone. *)

open Hir

(* -- the module's facts ----------------------------------------------------------- *)

let noalloc unsafe = match unsafe with None -> "noalloc" | Some _ -> "may allocate"

let effects raises _fails unsafe =
  String.concat "; "
    ((if raises = [] then [] else [ "may raise " ^ String.concat ", " (List.map exc_type_name raises) ])
     @ [ noalloc unsafe ])

let params ps = String.concat ", " (List.map (fun p -> p.pname ^ ": " ^ ty_name p.pty) ps)

(* The parameters a function or method lets escape (stores, returns or passes on), by name. *)
let escapes key names =
  match Hashtbl.find_opt Semantic.Escape.summaries key with
  | None -> ""
  | Some a ->
    let out = List.filteri (fun i _ -> i < Array.length a && a.(i)) names in
    if out = [] then "" else "; escapes " ^ String.concat ", " out

let func_line (f : func) =
  Printf.sprintf "def %s%s(%s) -> %s: %s%s%s" f.name
    (match f.fast.type_params with [] -> "" | tps -> "[" ^ String.concat ", " (List.map (fun (t : Syntax.Ast.type_param) -> t.tname) tps) ^ "]")
    (params f.fsig.params) (ty_name f.fsig.ret)
    (if f.generator <> None then "generator; " else "")
    (effects (Semantic.Effects.written f.raises) f.fails f.unsafe)
    (escapes (func_key f) (List.map (fun p -> p.pname) f.fsig.params))

(* A default value as importers' calls pass it (a dataclass's __init__ is called with every
   argument). *)
let rec default_text (x : expr) =
  match x.e with
  | Int n -> Int64.to_string n
  | Float (f, _) -> Printf.sprintf "%h" f
  | Bool b -> string_of_bool b
  | Str s -> Printf.sprintf "%S" s
  | None_ -> "None"
  | EnumMember (en, i) -> en.ename ^ "." ^ fst (List.nth en.members i)
  | Const k -> k.kname
  | Neg a -> "-" ^ default_text a
  | Widen a | ToFloat a -> default_text a
  | Arith (_, a, b) -> "(" ^ default_text a ^ " op " ^ default_text b ^ ")"
  | Call (_, xs, _) -> "call(" ^ String.concat ", " (List.map default_text xs) ^ ")"
  | _ -> "<" ^ ty_name x.ty ^ ">"

(* The __init__ a dataclass generates, as importers call it: its parameters with their defaults
   and default factories (made at the call), and the methods it generates. *)
let dataclass_line (c : cls) =
  (* (every @line:column-line:column) *)
  let strip_locs s =
    let n = String.length s and b = Buffer.create (String.length s) in
    let rec digits i = if i < n && s.[i] >= '0' && s.[i] <= '9' then digits (i + 1) else i in
    let number i = let j = digits i in if j > i then j else -1 in
    let after c i = if i >= 0 && i < n && s.[i] = c then number (i + 1) else -1 in
    let rec go i =
      if i < n then
        let e = after ':' (after '-' (after ':' (after '@' i))) in
        if e >= 0 then go e else (Buffer.add_char b s.[i]; go (i + 1)) in
    go 0;
    Buffer.contents b in
  let param (f : field) =
    Printf.sprintf "%s%s: %s%s" (if f.fopts.fkw_only then "*" else "") f.fname (ty_name f.fty)
      (match (f.fopts.ffactory, f.fdefault) with
       | Some fx, _ -> " = factory " ^ strip_locs (Syntax.Dump.expr (H1.Tree.to_syntax fx))
       | None, Some d -> " = " ^ default_text d
       | None, None -> "") in
  let flags = List.filter_map (fun (b, n) -> if b then Some n else None)
      [ (c.deq, "eq"); (c.dorder, "order"); (c.dhash, "hash"); (c.drepr, "repr") ] in
  Printf.sprintf "  dataclass %s; init(%s)" (String.concat " " flags)
    (String.concat ", " (List.map param (Semantic.Decl.dc_init_fields c)))

let class_lines (c : cls) =
  let kind = String.concat " " (List.filter (fun s -> s <> "")
      [ (if c.value then "value" else "heap"); (if c.dataclass then "dataclass" else ""); (if c.frozen then "frozen" else "") ]) in
  let base = match c.base with Some b -> Printf.sprintf "(%s)" (if b.cmod = "" || b.cmod = c.cmod then b.cname else b.cmod ^ "." ^ b.cname) | None -> "" in
  (Printf.sprintf "class %s%s: %s" c.cname base kind)
  :: List.map (fun f -> Printf.sprintf "  field %s: %s" f.fname (ty_name f.fty)) c.fields
  @ (if c.dataclass then [ dataclass_line c ] else [])
  @ List.map (fun (k : const) -> Printf.sprintf "  classvar %s: %s = %s" k.kname (ty_name k.kty) (default_text k.kvalue)) c.classvars
  @ List.map (fun (m : meth) ->
      Printf.sprintf "  def %s(%s) -> %s: %s%s%s%s" m.mname (params m.msig.params) (ty_name m.msig.ret)
        (if m.mvirtual then "virtual; " else "")
        (effects (Semantic.Effects.written m.mraises) m.mfails m.munsafe)
        (escapes (meth_key m) ("self" :: List.map (fun p -> p.pname) m.msig.params))
        (match m.moverrides with
         | [] -> ""
         | os -> "; overridden in " ^ String.concat ", " (List.map (fun (o : meth) -> o.mcls.cmod ^ "." ^ o.mcls.cname) os)))
      c.methods

let enum_line (en : enum_) =
  Printf.sprintf "enum %s(%s): %s" en.ename
    (match en.ekind with EPlain -> "Enum" | EIntEnum -> "IntEnum" | EStrEnum -> "StrEnum" | EFlag -> "Flag" | EIntFlag -> "IntFlag")
    (String.concat ", " (List.map (fun (n, v) -> n ^ " = " ^ match v with EInt i -> Int64.to_string i | EStr s -> Printf.sprintf "%S" s) en.members))

let const_line (k : const) =
  Printf.sprintf "const %s: %s%s" k.kname (ty_name k.kty) (match k.kint with Some i -> " = " ^ Int64.to_string i | None -> "")

let facts (m : module_) =
  List.concat_map (function
      | IFunc f -> [ func_line f ]
      | IClass c -> class_lines c
      | IEnum en -> enum_line en :: List.map (fun (_, f) -> "  method " ^ func_line f) en.emethods
      | IConst k -> [ const_line k ]) m.items

(* -- the C++ interface ------------------------------------------------------------ *)

let blank_comments text =
  String.concat "\n" (List.map (fun l -> if String.starts_with ~prefix:"//" (String.trim l) then "//" else l) (String.split_on_char '\n' text))

(* -- the summary ------------------------------------------------------------------ *)

let digest s = Digest.to_hex (Digest.string s)

(* The C++ interface: the module interface unit (or in the header form the header) with its
   comments blanked. It holds every line an importer compiles (templates, inline functions, the
   classes with their members declared) and no body that only the implementation unit (or the
   source) compiles, so the caveat that MSVC compiles copies of a class's member functions into
   importers is covered by construction. A comment becomes "//", so the lines stay where they
   are. *)
let interface_digest (interface : string) = digest (blank_comments interface)

(* The summary of module [m], whose interface unit (or header) is [interface]. *)
let make ~interface (m : module_) =
  String.concat "\n"
    ([ "snakehead-interface 1"; Printf.sprintf "module %s (%s)" m.mod_name m.file;
       "imports " ^ String.concat " " m.imports ]
     @ facts m
     @ [ "cpp-interface " ^ interface_digest interface; "" ])
