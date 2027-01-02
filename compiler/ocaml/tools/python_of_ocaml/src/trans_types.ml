(* SPDX-License-Identifier: MIT *)
(* Typed trees to Python (Trans): what the module asks of others, the types, and the names of variables. *)

open Typedtree
open Names
open Out
module SS = Set.Make (String)

let out_mod : modinfo ref = ref (Obj.magic 0)
let todos : (Location.t * string) list ref = ref []

(* -- what the module needs from others ------------------------------------------------------- *)

let rt_used = ref SS.empty
 let mods_used : (string, modinfo) Hashtbl.t = Hashtbl.create 8
 let std_used = ref SS.empty
let rt s = rt_used := SS.add s !rt_used; s
let std s = std_used := SS.add s !std_used; s
let rt_generic : (string, unit) Hashtbl.t = Hashtbl.create 200    (* ... with type parameters *)

(* A module's name in Python, unless a value of this module is one: then the import gives it another *)
let module_aliases : (string, string) Hashtbl.t = Hashtbl.create 8
let module_name m = Option.value (Hashtbl.find_opt module_aliases (py_module m)) ~default:(py_module m)

let qualify m n = if m.mname = !out_mod.mname then n else (Hashtbl.replace mods_used m.mname m; module_name m ^ "." ^ n)
(* A function of the module that is given for Host_unix, or where there is none ocaml_rt's *)
let of_host name = if Hashtbl.mem units "Host_unix" && Hashtbl.mem given "Host_unix" then qualify (load "Host_unix") name else rt name

(* The classes of polymorphic variants, of all modules together (poly.py): the tag, and whether it holds a value *)
let poly : (string, bool) Hashtbl.t = Hashtbl.create 32
let poly_used = ref false
(* (a tag with a value and the tag alone are two classes: no type has both) *)
let poly_class tag holds =
  let c = class_name tag ^ (if holds then "_of" else "") in
  Hashtbl.replace poly c holds; poly_used := true; "poly." ^ c

(* -- types ----------------------------------------------------------------------------------- *)

let union_names : (string, unit) Hashtbl.t = Hashtbl.create 16      (* the names of types that are unions *)
let tv : (int, string) Hashtbl.t = Hashtbl.create 16

let within m f = let c = !current in current := Some m; Fun.protect ~finally:(fun () -> current := c) f

(* type t of a functor's argument, whose manifest its expressions name by that ident *)
let local_manifest (p : Path.t) = match p with
  | Path.Pident id ->
    (match !current with
     | Some m -> Option.bind (Hashtbl.find_opt m.locals (Ident.unique_name id)) (fun (d : T.type_declaration) -> d.type_manifest)
     | None -> None)
  | _ -> None

(* a type of the module it is written in, whose paths go through that module's own names (A.expr, A being H1.Tree there), with
   the paths that any module may read. A part that is as it was stays the same node: variables are told by it *)
let rec absolute (d : T.type_desc) : T.type_desc =
  let part t = let d = T.get_desc t in let d' = absolute d in if d' == d then t else Btype.newgenty d' in
  let parts l = let l' = List.map part l in if List.for_all2 (==) l l' then l else l' in
  match d with
  | T.Tconstr (p, args, a) ->
    let args' = parts args in
    let local = match p with
      | Path.Pident id -> not (Ident.is_predef id)
      | _ -> not (Ident.global (Path.head p)) in
    (match if local && local_manifest p = None then declared_type p else Other "" with
     | User (m, n, _) when Hashtbl.mem units m.mname ->
       let start = Path.Pident (Ident.create_persistent m.mname) in
       T.Tconstr (List.fold_left (fun p s -> Path.Pdot (p, s)) start (String.split_on_char '.' n), args', a)
     | _ -> if args' == args then d else T.Tconstr (p, args', a))
  | T.Tarrow (l, a, b, c) -> let a' = part a and b' = part b in if a' == a && b' == b then d else T.Tarrow (l, a', b', c)
  | T.Ttuple l -> let l' = parts l in if l' == l then d else T.Ttuple l'
  | d -> d

let () = everywhere := (fun m t -> within m (fun () -> let d = T.get_desc t in let d' = absolute d in if d' == d then t else Btype.newgenty d'))

(* the type with the program's abbreviations of its head undone *)
let rec desc t = match T.get_desc t with
  | T.Tconstr (p, _, _) as d ->
    (match local_manifest p with
     | Some a -> desc a
     | None -> (match type_of_path p with User (m, _, { kind = Alias a; params = []; _ }) -> within m (fun () -> absolute (desc a)) | _ -> d))
  | Tpoly (t, _) -> desc t
  | d -> d

let head t = match desc t with T.Tconstr (p, args, _) -> (match type_of_path p with Other n -> (n, args) | User (m, n, _) -> (m.mname ^ "." ^ n, args) | Fun _ -> ("", [])) | _ -> ("", [])
let is_unit t = fst (head t) = "unit"
let is_format t = List.mem (fst (head t)) [ "CamlinternalFormatBasics.format6"; "Stdlib.format4"; "Stdlib.format6"; "Stdlib.format"; "format6"; "format4" ]
let is_arrow t = match desc t with T.Tarrow _ -> true | _ -> false

type param = { lbl : Asttypes.arg_label; pty : T.type_expr; fmt : bool; unit : bool }

(* the parameters of a function's type, to the last arrow, and its result; a format ends them: its values
   are put in where it is called *)
let rec signature t = match desc t with
  | T.Tarrow (lbl, a, r, _) ->
    if is_format a then ([ { lbl; pty = a; fmt = true; unit = false } ], List.nth (snd (head a)) (List.length (snd (head a)) - 1))
    else let ps, res = signature r in ({ lbl; pty = a; fmt = false; unit = is_unit a } :: ps, res)
  | _ -> ([], t)

let rec tvars t acc = match T.get_desc t with
  | T.Tvar _ | Tunivar _ -> if List.exists (fun u -> T.get_id u = T.get_id t) acc then acc else acc @ [ t ]
  | Tarrow (_, a, b, _) -> tvars b (tvars a acc)
  | Ttuple l -> List.fold_left (fun acc t -> tvars t acc) acc l
  | Tconstr (_, l, _) -> List.fold_left (fun acc t -> tvars t acc) acc l
  | Tpoly (t, _) -> tvars t acc
  | Tvariant row -> List.fold_left (fun acc (_, f) -> match T.row_field_repr f with
      | T.Rpresent (Some t) -> tvars t acc | Reither (_, l, _) -> List.fold_left (fun acc t -> tvars t acc) acc l | _ -> acc) acc (T.row_fields row)
  | _ -> acc

let occurs v t = List.exists (fun u -> T.get_id u = T.get_id v) (tvars t [])

(* whether [sub] is in [s] *)
let has_sub s sub =
  let n = String.length s and m = String.length sub in
  let rec go i = i + m <= n && (String.sub s i m = sub || go (i + 1)) in
  m = 0 || go 0

(* a type whose Python values are generic classes: Snakehead takes none where a value of any type is *)
let generic_class txt =
  String.contains txt '|' || List.exists (has_sub txt) [ "Cons["; "Ref["; "Lazy["; "Ht["; "Hashtbl["; "Queue["; "Stack[" ]

(* The typed tree's own copies of a function's variables, for the body of an explicitly polymorphic one
   (`'a.`): a call through a parameter `check : unit -> 'a` returns the caller's value, not nothing. Of one definition
   of a module: another module's have the same numbers. *)
let body_tvars : (int, unit) Hashtbl.t = Hashtbl.create 16

let given_modules = given

(* a function whose result is a variable of no parameter never returns *)
let never t = match signature t with
  | [], _ -> false
  | ps, res -> (match T.get_desc res with
      | T.Tvar _ | Tunivar _ -> not (Hashtbl.mem tv (T.get_id res)) && not (Hashtbl.mem body_tvars (T.get_id res))
                    && not (List.exists (fun p -> not p.fmt && occurs res p.pty) ps)
      | _ -> false)

let split_union s =
  let depth = ref 0 and parts = ref [] and start = ref 0 in
  String.iteri (fun i c -> match c with
      | '[' | '(' -> incr depth | ']' | ')' -> decr depth
      | '|' when !depth = 0 -> parts := String.trim (String.sub s !start (i - !start)) :: !parts; start := i + 1
      | _ -> ()) s;
  List.rev (String.trim (String.sub s !start (String.length s - !start)) :: !parts)

let union_parts l = List.concat_map (fun s -> split_union s) l |> List.fold_left (fun acc s -> if List.mem s acc then acc else acc @ [ s ]) []

let has_union s =
  String.contains s '|' || List.exists (fun part -> Hashtbl.mem union_names part)
    (String.split_on_char ' ' (String.map (function '[' | ']' | ',' -> ' ' | c -> c) s))

let generic n = function [] -> n | l -> n ^ "[" ^ String.concat ", " l ^ "]"

let rec ty t : string = match T.get_desc t with
  | T.Tvar _ | Tunivar _ -> (match Hashtbl.find_opt tv (T.get_id t) with Some n -> n | None -> "object")
  | Tpoly (t, _) -> ty t
  | Ttuple l -> generic "tuple" (List.map ty l)
  | Tarrow _ ->
    let ps, res = signature t in
    generic (std "Callable") [ "[" ^ String.concat ", " (List.filter_map (fun p -> if p.unit then None else if p.fmt then Some "bytes" else Some (ty p.pty)) ps) ^ "]"; ty_res t res ]
  | Tvariant row ->
    let one (tag, f) = match T.row_field_repr f with
      | T.Rpresent (Some t) | Reither (false, t :: _, _) -> Some (generic (poly_class tag true) [ ty t ])
      | Rpresent None | Reither (true, _, _) -> Some (poly_class tag false)
      | _ -> None in
    String.concat " | " (List.filter_map one (List.rev (T.row_fields row)))
  | Tconstr (p, _, _) when local_manifest p <> None -> ty (Option.get (local_manifest p))
  | Tconstr (p, args, _) ->
    (match type_of_path p with
     | User (_, _, { kind = Record (c, _); _ }) when false -> c
     | User (m, _, { kind = Record (c, _); _ }) -> generic (qualify m c) (List.map ty args)
     | User (m, _, { kind = Enum (c, _); _ }) -> qualify m c
     | User (m, _, { name = Some n; _ }) -> let s = qualify m n in Hashtbl.replace union_names s (); s
     | User (m, _, ({ kind = Union cs; _ } as i)) -> union_text m i cs args
     | User (m, _, { kind = Alias a; params; _ }) ->
       let texts = List.map ty args in
       let saved = Hashtbl.copy tv in
       Hashtbl.reset tv;
       List.iter2 (fun p s -> Hashtbl.replace tv (T.get_id p) s) params texts;
       let s = within m (fun () -> ty a) in
       Hashtbl.reset tv;
       Hashtbl.iter (Hashtbl.replace tv) saved;
       s
     | Fun (m, f, k) ->
       let elt () = match functor_elt m f with
         | Some (t, home) -> within home (fun () -> ty_arg t)
         | None -> todos := (Location.none, "the type of a functor's argument") :: !todos; "object" in
       (match k, f.fkind with
        | ("elt" | "key"), _ -> elt ()
        | _, FSet -> generic "list" [ elt () ]
        | _, FMap -> (match args with [ v ] -> generic "list" [ generic "tuple" [ elt (); ty_arg v ] ] | _ -> "list")
        | _, FHt -> (match List.rev args with v :: _ -> generic (rt "Ht") [ elt (); ty_arg v ] | [] -> generic (rt "Ht") [ elt (); "object" ]))
     | User (_, n, _) -> n
     | Other n -> builtin n args)
  | _ -> "object"

(* each class of a union takes the parameters that it uses *)
and union_text m i cs args =
  let texts = List.map ty args in
  let decls = match i.decl.type_kind with T.Type_variant (l, _) -> l | _ -> [] in
  String.concat " | " (List.map2 (fun (_, c) (d : T.constructor_declaration) ->
      let used = List.filteri (fun k _ -> let p = List.nth i.params k in List.exists (occurs p) (tuple_args d.cd_args)) texts in
      generic (qualify m c.cls) used) cs decls)

and ty_res t res = if never t then std "NoReturn" else ty res

(* (Python's None is no argument of a type: a bool, True, where OCaml has unit) *)
and ty_arg t = if is_unit t then "bool" else ty t

and builtin n args = match n, args with
  | ("Unix.file_descr" | "Unix.file_perm"), _ -> "int"   (* (what Host_unix takes and gives) *)
  | ("int" | "char" | "int64" | "Stdlib.Int64.t" | "Stdlib.Uchar.t" | "int32" | "Stdlib.Int32.t"), _ -> "int"
  | ("string" | "String.t" | "Stdlib.String.t"), _ -> "bytes"
  | ("bytes" | "Stdlib.Buffer.t" | "Stdlib.Bytes.t"), _ -> "bytearray"
  | "bool", _ -> "bool" | "unit", _ -> "None" | "float", _ -> "float"
  | "exn", _ -> "Exception"
  | "list", [ a ] -> let a = ty_arg a in strf "%s[%s] | None" (rt "Cons") a
  | "option", [ a ] -> strf "%s[%s] | None" (rt "Some") (ty_arg a)
  | ("result" | "Stdlib.result"), [ a; b ] -> strf "%s[%s] | %s[%s]" (rt "Ok") (ty_arg a) (rt "Error") (ty_arg b)
  | ("either" | "Stdlib.Either.t"), [ a; b ] -> strf "%s[%s] | %s[%s]" (rt "Left") (ty_arg a) (rt "Right") (ty_arg b)
  | "array", [ a ] -> strf "list[%s]" (ty_arg a)
  | ("ref" | "Stdlib.ref"), [ a ] -> generic (rt "Ref") [ ty_arg a ]
  | "Stdlib.Hashtbl.t", l -> generic (rt "Hashtbl") (List.map ty_arg l)
  | "Stdlib.Uchar.utf_decode", _ -> rt "UtfDecode"
  | ("Stdlib.Lazy.t" | "lazy_t" | "CamlinternalLazy.t"), l -> generic (rt "Lazy") (List.map ty_arg l)
  | "Stdlib.Queue.t", [ a ] -> generic (rt "Queue") [ ty_arg a ]
  | "Stdlib.Stack.t", [ a ] -> generic (rt "Stack") [ ty_arg a ]
  | "Stdlib.Digest.t", _ -> "bytes"
  | "Stdlib.in_channel", _ -> rt "In_channel"
  | "Stdlib.out_channel", _ -> rt "Out_channel"
  | ("Stdlib.Lexing.position" | "Lexing.position"), _ -> rt "Position"
  | ("Stdlib.Lexing.lexbuf" | "Lexing.lexbuf"), _ -> rt "Lexbuf"
  | ("Stdlib.Format.formatter" | "Format.formatter"), _ -> rt "Formatter"
  (* a sequence is the list of its items, all worked out *)
  | ("Stdlib.Seq.t" | "Stdlib.Seq.node"), [ a ] -> strf "%s[%s] | None" (rt "Cons") (ty_arg a)
  (* what a module that is given holds as a value of any type: its class Value *)
  | ("Obj.t" | "Stdlib.Obj.t"), _ when Hashtbl.mem given "Pygram" -> qualify (load "Pygram") "Value"
  (* a type the translator knows no class of: any value is one, in a hint *)
  | _, _ -> "object"

(* the arguments of the class that the constructor [c] of the type [t] is *)
let ctor_types t (c : T.constructor_description) = match desc t with
  | T.Tconstr (p, args, _) ->
    (match type_of_path p with
     | User (_, _, ({ kind = Union _; params = _ :: _; _ } as i)) ->
       let decls = match i.decl.type_kind with T.Type_variant (l, _) -> l | _ -> [] in
       (match List.find_opt (fun (d : T.constructor_declaration) -> Ident.name d.cd_id = c.cstr_name) decls with
        | Some d -> List.map ty_arg (List.filteri (fun k _ -> let p = List.nth i.params k in List.exists (occurs p) (tuple_args d.cd_args)) args)
        | None -> [])
     | _ -> [])
  | _ -> []

(* Can it be a dict's key as it is? Else key_N makes the bytes that say it. *)
let plain_key t = match desc t with
  | T.Tvar _ | Tunivar _ -> true
  | T.Tconstr (p, _, _) ->
    List.mem (fst (head t)) [ "int"; "char"; "int64"; "Stdlib.Int64.t"; "string"; "bool"; "String.t"; "Stdlib.String.t" ]
    || (match type_of_path p with User (_, _, { kind = Enum _; _ }) -> true | _ -> false)
  | _ -> false

type class_ = Number | Bytes | Bool | Pointer | Unknown
let rec class_of t = match desc t with
  | T.Tconstr (p, _, _) ->
    (match type_of_path p with
     | Fun (m, f, _) -> (match functor_elt m f with Some (t, home) -> within home (fun () -> class_of t) | None -> Unknown)
     | _ ->
       (match fst (head t) with
        | "int" | "char" | "int64" | "Stdlib.Int64.t" | "float" | "Stdlib.Uchar.t" -> Number
        | "string" | "String.t" | "Stdlib.String.t" | "Stdlib.Digest.t" -> Bytes | "bool" -> Bool
        | _ -> Pointer))
  | Tvar _ -> Unknown
  | _ -> Pointer

(* -- names ----------------------------------------------------------------------------------- *)

type fscope = { fid : int; parent : fscope option; used : (string, string) Hashtbl.t; captured : (string, unit) Hashtbl.t; annotated : (string, unit) Hashtbl.t; mutable nonlocals : SS.t }

type vkind = Plain | RefVar | Message | Unit
type var = { py : string; owner : fscope; kind : vkind }

type tail = { self : string; names : string list; used_ : bool ref }
type env = { f : fscope; scope : SS.t; tail : tail option }

let vars : (string, var) Hashtbl.t = Hashtbl.create 256
let lengths : (string, Ident.t) Hashtbl.t = Hashtbl.create 16    (* n, of [let n = String.length s] *)
let count = ref 0
let new_scope parent = incr count; { fid = !count; parent; used = Hashtbl.create 16; captured = Hashtbl.create 4; annotated = Hashtbl.create 4; nonlocals = SS.empty }

(* the module's own frame: a helper written above the module's code (a functor's compare) takes its name
   from it, so that no function's helper is given the name of one of the module's *)
let module_frame : fscope option ref = ref None

(* a name that is in no scope here, that the runtime has not, and that this function has given to nothing of another type *)
let fresh env base ty =
  let base = python_name base in
  let rec go i =
    let n = if i = 1 then base else strf "%s_%d" base i in
    if SS.mem n env.scope || Hashtbl.mem rt_defs n || Hashtbl.mem env.f.captured n || (match Hashtbl.find_opt env.f.used n with Some t -> t <> ty | None -> false) then go (i + 1) else n in
  let n = go 1 in
  Hashtbl.replace env.f.used n ty;
  n

(* The name of a helper written above the module's code (a type's compare, key or hash): two underscores, which no name
   that [fresh] makes has, for a function's own name would hide it *)
let helper_name base i = strf "%s__%d" base i
let naming_helper = ref false

(* a name that this function has given to nothing *)
let fresh_temp env base ty =
  let rec go i =
    let n = if !naming_helper && (match !module_frame with Some f -> f == env.f | None -> false) then helper_name base i
      else if i = 1 then base else strf "%s_%d" base i in
    if SS.mem n env.scope || Hashtbl.mem rt_defs n || Hashtbl.mem env.f.captured n || Hashtbl.mem env.f.used n then go (i + 1) else n in
  let n = go 1 in
  Hashtbl.replace env.f.used n ty;
  n

let enter env n = { env with scope = SS.add n env.scope }

let bind ?(kind = Plain) env id t =
  let n = fresh env (Ident.name id) t in
  Hashtbl.replace vars (Ident.unique_name id) { py = n; owner = env.f; kind };
  (enter env n, n)

let find_var env id =
  match Hashtbl.find_opt vars (Ident.unique_name id) with
  | None -> None
  | Some v -> if v.owner != env.f then Hashtbl.replace v.owner.captured v.py (); Some v

(* [x], or [(x : t)] *)
let var_of (p : pattern) = match p.pat_desc with
  | Tpat_var (id, _, _) | Tpat_alias ({ pat_desc = Tpat_any; _ }, id, _, _) -> Some id
  | _ -> None
