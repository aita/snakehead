(* Interface summaries (specification 7.2, 7.6): what the modules importing a module depend
   on, written beside its .cppm as <module>.snki and part of their build cache keys.

   A summary has two parts:
   - the module's facts as the checker and the whole-program analyses left them: signatures,
     effects (may raise, may fault, realtime), escape summaries of parameters, class layouts
     (base, fields, value or heap, which methods are virtual and what overrides them);
   - the C++ interface: what an importer's compilation reads from the module's BMI. That is
     the module's C++ without the bodies of its namespace-scope functions that are not inline,
     constexpr or templates (no importer compiles those: clang and MSVC call them), with each
     part that is kept marked by its line, since an importer that compiles a copy of it (a
     template, an inline function, and for MSVC the member functions of a class) names its
     lines in its debug information, from which faults are reported. Comments are blanked:
     they carry Python lines, not code.

   In the header form (Split) the C++ interface is the module's header.

   The effects are whole-program facts: a subclass in an importing module that overrides a
   method makes it virtual and may make it fault, which changes the summary (and the C++) of
   the module defining it, so that module and every module depending on it are redone. *)

open Hir
module C = Cppgen.Cpp
module E = Cppgen.Emit

(* -- the module's facts ----------------------------------------------------------- *)

let realtime unsafe = match unsafe with None -> "realtime" | Some _ -> "not realtime"

let effects raises faults unsafe =
  String.concat "; "
    ((if raises = [] then [] else [ "may raise " ^ String.concat ", " (List.map exc_type_name raises) ])
     @ (if faults then [ "may fault" ] else [])
     @ [ realtime unsafe ])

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
    (effects f.raises f.faults f.unsafe)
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
  let strip_locs s = Str.global_replace (Str.regexp "@[0-9]+:[0-9]+-[0-9]+:[0-9]+") "" s in
  let param (f : field) =
    Printf.sprintf "%s%s: %s%s" (if f.fopts.fkw_only then "*" else "") f.fname (ty_name f.fty)
      (match (f.fopts.ffactory, f.fdefault) with
       | Some fx, _ -> " = factory " ^ strip_locs (Syntax.Dump.expr fx)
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
        (effects m.mraises m.mfaults m.munsafe)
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

(* A namespace-scope function an importer compiles a copy of. *)
let copied = Cppgen.Split.copied

let blank_comments text =
  String.concat "\n" (List.map (fun l -> if String.starts_with ~prefix:"//" (String.trim l) then "//" else l) (String.split_on_char '\n' text))

(* The text one declaration emits, as the file emits it at indentation 0. *)
let decl_text d =
  let o = { E.buf = Buffer.create 256; line = 1; records = [] } in
  E.decl o 0 d;
  Buffer.contents o.buf

let cpp_interface (f : C.file) (text : string) =
  let b = Buffer.create 4096 in
  let add s = Buffer.add_string b s; Buffer.add_char b '\n' in
  add ("module " ^ Option.value f.module_name ~default:"");
  List.iter (fun i -> add ("#include <" ^ i ^ ">")) f.includes;
  List.iter (fun i -> add ("#include \"" ^ i ^ "\"")) f.local_includes;
  List.iter (fun i -> add ("import " ^ i)) f.imports;
  (* each kept declaration at its line in the file: found in order, from where the last one was *)
  let pos = ref 0 in
  let line_at k = let n = ref 1 in String.iteri (fun i c -> if i < k && c = '\n' then incr n) text; !n in
  let find s =
    let ls = String.length s and lt = String.length text in
    let matches i = let rec k j = j = ls || (text.[i + j] = s.[j] && k (j + 1)) in k 0 in
    let rec go i = if i + ls > lt then None else if matches i then Some i else go (i + 1) in
    if ls = 0 then None else go !pos in
  let rec decl = function
    | C.DComment _ | C.DBlank -> ()
    | C.DNamespace (n, exported, ds) -> add ((if exported then "export " else "") ^ "namespace " ^ n); List.iter decl ds; add "end"
    | C.DFunc fn when not (copied fn) ->
      (* its body is compiled only here *)
      let t = decl_text (C.DFunc fn) in
      (match find t with Some i -> pos := i + String.length t | None -> ());
      add (fn.prefix ^ E.signature fn ^ ";")
    | d ->
      let t = decl_text d in
      let at = match find t with Some i -> pos := i + String.length t; Printf.sprintf "@%d" (line_at i) | None -> "@?" in
      add at;
      add (blank_comments t)
  in
  List.iter decl f.decls;
  Buffer.contents b

(* -- the summary ------------------------------------------------------------------ *)

let digest s = Digest.to_hex (Digest.string s)

(* In the header form the C++ interface is the header itself (comments blanked): it holds
   every line a file including it compiles, member functions included, and no body that only
   the module's source compiles. *)
let header_interface (header : string) = "header
" ^ blank_comments header

(* The summary of module [m], whose C++ is [cppm] (emitted as [text]); [header]: the header's
   text, in the header form. *)
let make ?header (m : module_) (cppm : C.file) (text : string) =
  let iface = match header with Some h -> header_interface h | None -> cpp_interface cppm text in
  String.concat "\n"
    ([ "snakehead-interface 1"; Printf.sprintf "module %s (%s)" m.mod_name m.file;
       "imports " ^ String.concat " " m.imports ]
     @ facts m
     @ [ "cpp-interface " ^ digest iface; "" ])
