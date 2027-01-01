(* SPDX-License-Identifier: MIT *)
(* Typed trees to Python. What each thing of OCaml becomes is in README.md. *)

open Typedtree
open Names
open Out
module SS = Set.Make (String)

let out_mod : modinfo ref = ref (Obj.magic 0)
let todos : (Location.t * string) list ref = ref []

(* -- what the module needs from others ------------------------------------------------------- *)

let rt_used = ref SS.empty and mods_used : (string, modinfo) Hashtbl.t = Hashtbl.create 8 and std_used = ref SS.empty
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

let named : (string, unit) Hashtbl.t = Hashtbl.create 16      (* the names of types that are unions *)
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

let rec union_parts l = List.concat_map (fun s -> split_union s) l |> List.fold_left (fun acc s -> if List.mem s acc then acc else acc @ [ s ]) []
and split_union s =
  let depth = ref 0 and parts = ref [] and start = ref 0 in
  String.iteri (fun i c -> match c with
      | '[' | '(' -> incr depth | ']' | ')' -> decr depth
      | '|' when !depth = 0 -> parts := String.trim (String.sub s !start (i - !start)) :: !parts; start := i + 1
      | _ -> ()) s;
  List.rev (String.trim (String.sub s !start (String.length s - !start)) :: !parts)

let has_union s =
  String.contains s '|' || List.exists (fun part -> Hashtbl.mem named part)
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
     | User (m, _, { name = Some n; _ }) -> let s = qualify m n in Hashtbl.replace named s (); s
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

(* the arguments of the class that the constructor [c] of the type [t] is *)
and ctor_types t (c : T.constructor_description) = match desc t with
  | T.Tconstr (p, args, _) ->
    (match type_of_path p with
     | User (_, _, ({ kind = Union _; params = _ :: _; _ } as i)) ->
       let decls = match i.decl.type_kind with T.Type_variant (l, _) -> l | _ -> [] in
       (match List.find_opt (fun (d : T.constructor_declaration) -> Ident.name d.cd_id = c.cstr_name) decls with
        | Some d -> List.map ty_arg (List.filteri (fun k _ -> let p = List.nth i.params k in List.exists (occurs p) (tuple_args d.cd_args)) args)
        | None -> [])
     | _ -> [])
  | _ -> []

and ty_res t res = if never t then std "NoReturn" else ty res

(* Can it be a dict's key as it is? Else key_N makes the bytes that say it. *)
and plain_key t = match desc t with
  | T.Tvar _ | Tunivar _ -> true
  | T.Tconstr (p, _, _) ->
    List.mem (fst (head t)) [ "int"; "char"; "int64"; "Stdlib.Int64.t"; "string"; "bool"; "String.t"; "Stdlib.String.t" ]
    || (match type_of_path p with User (_, _, { kind = Enum _; _ }) -> true | _ -> false)
  | _ -> false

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

(* -- questions about trees ------------------------------------------------------------------- *)

let stdname p = match vflat p with "Stdlib" :: l -> Some (String.concat "." l) | _ -> None
let std_ident e = match e.exp_desc with Texp_ident (p, _, _) -> stdname p | _ -> None
let full args = List.for_all (fun (_, a) -> a <> None) args
let the = List.filter_map snd

let iter_exprs f e =
  let it = { Tast_iterator.default_iterator with expr = (fun self e -> if f e then Tast_iterator.default_iterator.expr self e) } in
  it.expr it e

(* Is x (of [let x = ref ..]) only read and written, never handed on? Then it is a variable. *)
let only_read_and_written id body =
  let ok = ref true in
  let is e = match e.exp_desc with Texp_ident (Path.Pident i, _, _) -> Ident.same i id | _ -> false in
  let rec look e = match e.exp_desc with
    | Texp_apply (f, args) when full args && List.mem (std_ident f) [ Some "!"; Some ":="; Some "incr"; Some "decr" ] ->
      (match the args with
       | [ a ] when is a -> false
       | [ a; b ] when is a -> iter_exprs look b; false
       | _ -> true)
    | _ -> if is e then ok := false; true in
  iter_exprs look body;
  !ok

(* Integers that OCaml's 63 bits always hold: [bits e] is b where e is less than 2^b either way. What is worked out of
   them within 61 bits is written with Python's own operators, as it wraps nowhere. A length is less than 2^57, and so is
   what starts below that and is counted up or down by steps of less than 2^10, for no program takes as many. *)
let small : (string, int) Hashtbl.t = Hashtbl.create 256    (* by the name of a variable, or of a ref *)
let is_int e = match Types.get_desc e.exp_type with Types.Tconstr (p, [], _) -> Path.same p Predef.path_int | _ -> false
(* The integers that the module's top names once and for all *)
let int_constants : (string, int) Hashtbl.t = Hashtbl.create 16
let rec const_int e = match e.exp_desc with
  | Texp_constant (Const_int n) -> Some n
  | Texp_ident (Path.Pident i, _, _) when is_int e -> Hashtbl.find_opt int_constants (Ident.unique_name i)
  | Texp_apply (f, args) when is_int e && full args ->
    (match std_ident f, List.map const_int (the args) with
     | Some "+", [ Some a; Some b ] -> Some (a + b)
     | Some "-", [ Some a; Some b ] -> Some (a - b)
     | Some "*", [ Some a; Some b ] -> Some (a * b)
     | Some "~-", [ Some a ] -> Some (- a)
     | Some "land", [ Some a; Some b ] -> Some (a land b)
     | Some "lor", [ Some a; Some b ] -> Some (a lor b)
     | Some "lsl", [ Some a; Some b ] when b >= 0 && b < 63 -> Some (a lsl b)
     | _ -> None)
  | _ -> None
let rec bits e =
  let of_const n = let rec go b = if b > 61 then None else if abs n < 1 lsl b then Some b else go (b + 1) in go 0 in
  let within = function Some b when b <= 61 -> Some b | _ -> None in
  let both f a b = match bits a, bits b with Some a, Some b -> within (Some (f a b)) | _ -> None in
  match const_int e with Some n -> of_const n | None ->
  match e.exp_desc with
  | Texp_ident (Path.Pident i, _, _) when is_int e -> Hashtbl.find_opt small (Ident.unique_name i)
  | Texp_ifthenelse (_, a, Some b) -> both max a b
  | Texp_let (_, _, b) | Texp_sequence (_, b) -> bits b
  | Texp_apply (f, args) when full args ->
    (match std_ident f, the args with
     | Some ("String.length" | "Bytes.length" | "Buffer.length" | "List.length" | "Array.length" | "Hashtbl.length"), [ _ ] -> Some 57
     | Some ("String.index" | "String.rindex"), [ _; _ ] | Some ("String.index_from" | "String.rindex_from"), [ _; _; _ ] -> Some 57
     | Some "Char.code", [ _ ] -> Some 8
     | Some "!", [ { exp_desc = Texp_ident (Path.Pident i, _, _); _ } ] -> Hashtbl.find_opt small (Ident.unique_name i)
     | Some ("+" | "-"), [ a; b ] -> both (fun a b -> max a b + 1) a b
     | Some "*", [ a; b ] -> both ( + ) a b
     | Some ("min" | "max"), [ a; b ] when is_int e -> both max a b
     | Some (("land" | "mod" | "lsl" | "lsr" | "asr") as op), [ a; b ] ->
       (match op, const_int a, const_int b with
        | "land", _, Some n when n >= 0 -> of_const n
        | "land", Some n, _ when n >= 0 -> of_const n
        | "mod", _, Some n when n > 0 -> of_const n
        | "lsr", _, Some k when k >= 2 && k < 63 -> Some (63 - k)
        | "asr", _, Some k when k >= 1 && k < 63 -> Some (62 - k)
        | "lsl", _, Some k when k >= 0 && k < 62 -> within (Option.map (fun b -> b + k) (bits a))
        | _ -> None)
     | Some ("/" | "abs" | "~-"), a :: _ -> bits a
     | Some ("succ" | "pred"), [ a ] -> within (Option.map succ (bits a))
     | _ -> None)
  | _ -> None
let wraps_nowhere e = bits e <> None

(* A length, or one counted up or down *)
let rec is_count e =
  (match bits e with Some b -> b <= 57 | None -> false)
  || match e.exp_desc with
  | Texp_ifthenelse (_, a, Some b) -> is_count a && is_count b
  | Texp_let (_, _, b) | Texp_sequence (_, b) -> is_count b
  | Texp_apply (f, args) when full args ->
    (match std_ident f, the args with
     | Some ("+" | "-"), [ a; b ] -> is_count a && (match bits b with Some b -> b <= 10 | None -> false)
     | Some ("succ" | "pred"), [ a ] -> is_count a
     | Some ("min" | "max"), [ a; b ] -> is_int e && is_count a && is_count b
     | _ -> false)
  | _ -> false

let rec all_params e = match e.exp_desc with
  | Texp_function (ps, body) ->
    List.map (fun p -> match p.fp_kind with
        | Tparam_pat { pat_desc = Tpat_var (i, _, _); pat_type; _ } when (match Types.get_desc pat_type with Types.Tconstr (t, [], _) -> Path.same t Predef.path_int | _ -> false) -> Some i
        | _ -> None) ps
    @ (match body with Tfunction_body b -> all_params b | Tfunction_cases _ -> [])
  | _ -> []

let gives_position e = match e.exp_desc with
  | Texp_apply (f, args) when full args ->
    List.mem (std_ident f) [ Some "String.index_opt"; Some "String.rindex_opt"; Some "String.index_from_opt"; Some "String.rindex_from_opt" ]
  | _ -> false
let numbered = List.map Option.some [ "List.iteri"; "List.mapi"; "List.init"; "List.filteri"; "List.find_mapi"; "Array.iteri"; "Array.mapi"; "Array.init"; "String.iteri"; "String.mapi"; "String.init" ]

(* Fills [small] with a module's variables: the parameters of its inner functions and its refs are taken to be counts, and
   those that are given something else are left out, until nothing more is. *)
let find_small (str : structure) =
  let large = Hashtbl.create 64 and again = ref true in
  let name = Ident.unique_name in
  let bound = Hashtbl.create 256 in
  let drop i = if not (Hashtbl.mem large (name i)) then (Hashtbl.replace large (name i) (); again := true) in
  (* (a function written out where it is called twice binds its variables twice) *)
  let set i b =
    if Hashtbl.mem bound (name i) then drop i else Hashtbl.replace bound (name i) ();
    if not (Hashtbl.mem large (name i)) then Hashtbl.replace small (name i) b in
  while !again do
    again := false;
    Hashtbl.reset small; Hashtbl.reset bound; Hashtbl.reset int_constants;
    (* (what the iterator meets first is bound before what reads it) *)
    let funcs = Hashtbl.create 64 and refs = Hashtbl.create 64 and depth = ref 0 in
    let binding self (vb : value_binding) =
      (match vb.vb_pat.pat_desc, vb.vb_expr.exp_desc with
       | Tpat_var (id, _, _), Texp_function _ when !depth > 0 ->
         let ps = all_params vb.vb_expr in
         Hashtbl.replace funcs (name id) ps;
         List.iter (Option.iter (fun i -> set i 57)) ps
       | Tpat_var (id, _, _), Texp_apply (f, [ (_, Some init) ]) when !depth > 0 && std_ident f = Some "ref" && is_int init ->
         Hashtbl.replace refs (name id) id;
         set id 57
       | _ -> ());
      incr depth;
      Tast_iterator.default_iterator.value_binding self vb;
      decr depth;
      match vb.vb_pat.pat_desc with
      | Tpat_var (id, _, _) when !depth = 0 && const_int vb.vb_expr <> None -> Hashtbl.replace int_constants (name id) (Option.get (const_int vb.vb_expr))
      | Tpat_var (id, _, _) when is_int vb.vb_expr ->
        (match bits vb.vb_expr with
         | Some b -> set id b
         | None -> if is_count vb.vb_expr then set id 57 else drop id)
      | _ -> () in
    let expr self e =
      (match e.exp_desc with
       | Texp_for (id, _, a, _, _, _) -> if is_count a then set id 57 else drop id
       (* where a character stands, and the number of an item *)
       | Texp_match (x, cases, _, _) when gives_position x ->
         List.iter (fun c -> match c.c_lhs.pat_desc with
             | Tpat_value p ->
               (match (p :> value general_pattern).pat_desc with
                | Tpat_construct (_, { cstr_name = "Some"; _ }, [ { pat_desc = Tpat_var (i, _, _); _ } ], _) -> set i 57
                | _ -> ())
             | _ -> ()) cases
       | Texp_apply (f, args) when full args && List.mem (std_ident f) numbered ->
         List.iter (fun a -> match a.exp_desc, all_params a with Texp_function _, Some i :: _ -> set i 57 | _ -> ()) (the args)
       | _ -> ());
      Tast_iterator.default_iterator.expr self e in
    let it = { Tast_iterator.default_iterator with value_binding = binding; expr } in
    it.structure it str;
    let ref_of e = match e.exp_desc with Texp_ident (Path.Pident i, _, _) -> Hashtbl.find_opt refs (name i) | _ -> None in
    let func_of e = match e.exp_desc with Texp_ident (Path.Pident i, _, _) -> Hashtbl.find_opt funcs (name i) | _ -> None in
    let expr self e =
      match e.exp_desc with
      | Texp_apply (f, args) when full args && func_of f <> None && List.length args >= List.length (Option.get (func_of f)) ->
        List.iteri (fun k p -> Option.iter (fun i -> if not (is_count (List.nth (the args) k)) then drop i) p) (Option.get (func_of f));
        List.iter (self.Tast_iterator.expr self) (the args)
      | Texp_apply (f, (_, Some r) :: rest) when ref_of r <> None && List.mem (std_ident f) [ Some "!"; Some "incr"; Some "decr"; Some ":=" ] ->
        List.iter (fun v -> if not (is_count v) then drop (Option.get (ref_of r)); self.Tast_iterator.expr self v) (the rest)
      | Texp_ident _ ->
        Option.iter drop (ref_of e);
        Option.iter (List.iter (Option.iter drop)) (func_of e)
      | _ -> Tast_iterator.default_iterator.expr self e in
    let value_binding self (vb : value_binding) =
      (match vb.vb_pat.pat_desc, vb.vb_expr.exp_desc with
       | Tpat_var (id, _, _), Texp_apply (_, [ (_, Some init) ]) when Hashtbl.mem refs (name id) -> if not (is_count init) then drop id
       | _ -> ());
      Tast_iterator.default_iterator.value_binding self vb in
    let it = { Tast_iterator.default_iterator with expr; value_binding } in
    it.structure it str
  done

(* Functions that run what they are given before they return: a function written there keeps nothing *)
let runs_at_once f = match std_ident f with
  | Some n -> List.exists (fun p -> String.starts_with ~prefix:p n) [ "List."; "Option."; "String."; "Array."; "Hashtbl."; "Fun.protect"; "Printf." ]
  | None -> false

(* Does a function made in [e] and kept use something bound in [e]? A loop would change it under it. *)
let keeps_bound ?(at_once = fun e -> match e.exp_desc with Texp_apply (f, _) -> runs_at_once f | _ -> false) ?(named = true) extra e =
  let bound = Hashtbl.create 16 and found = ref false in
  List.iter (fun i -> Hashtbl.replace bound (Ident.unique_name i) ()) extra;
  let kept = ref [] in
  (* a function with a name that is only called is done when the turn is *)
  let only_called id =
    let ok = ref true in
    let rec look e = match e.exp_desc with
      | Texp_apply (f, args) when full args ->
        let head = match f.exp_desc with Texp_ident (Path.Pident i, _, _) -> Ident.same i id | _ -> false in
        if not head then iter_exprs look f;
        List.iter (fun a -> match a.exp_desc with
            | Texp_ident (Path.Pident i, _, _) when Ident.same i id && runs_at_once f -> ()
            | _ -> iter_exprs look a) (the args);
        false
      | Texp_ident (Path.Pident i, _, _) -> if Ident.same i id then ok := false; true
      | _ -> true in
    iter_exprs look e;
    !ok in
  let rec expr self e =
    match e.exp_desc with
    | Texp_let (_, vbs, b) ->
      List.iter (fun vb -> match vb.vb_expr.exp_desc, var_of vb.vb_pat with
          | Texp_function _, Some id when named && only_called id ->
            Hashtbl.replace bound (Ident.unique_name id) ();
            (match vb.vb_expr.exp_desc with
             | Texp_function (_, Tfunction_body b) -> expr self b
             | Texp_function (_, Tfunction_cases c) -> List.iter (fun c -> expr self c.c_rhs) c.cases
             | _ -> ())
          | _ -> self.Tast_iterator.value_binding self vb) vbs;
      expr self b
    | Texp_function _ | Texp_lazy _ -> kept := e :: !kept   (* (a lazy's body is a function that is kept too) *)
    | Texp_apply (_, args) when at_once e ->
      List.iter (fun (_, a) -> Option.iter (fun a -> match a.exp_desc with
          | Texp_function (_, Tfunction_body b) -> expr self b
          | Texp_function (_, Tfunction_cases c) -> List.iter (fun c -> expr self c.c_rhs) c.cases
          | Texp_apply _ when is_arrow a.exp_type -> Tast_iterator.default_iterator.expr self a
          | _ -> expr self a) a) args
    (* (a function of the arguments that are missing, which has the others) *)
    | Texp_apply _ when is_arrow e.exp_type -> kept := e :: !kept; Tast_iterator.default_iterator.expr self e
    | _ -> Tast_iterator.default_iterator.expr self e
  and pat : type k. Tast_iterator.iterator -> k general_pattern -> unit = fun self p ->
    (match p.pat_desc with
     | Tpat_var (i, _, _) -> Hashtbl.replace bound (Ident.unique_name i) ()
     | Tpat_alias (_, i, _, _) -> Hashtbl.replace bound (Ident.unique_name i) ()
     | _ -> ());
    Tast_iterator.default_iterator.pat self p in
  let it = { Tast_iterator.default_iterator with expr; pat } in
  it.expr it e;
  List.iter (iter_exprs (fun e -> (match e.exp_desc with
      | Texp_ident (Path.Pident i, _, _) when Hashtbl.mem bound (Ident.unique_name i) -> found := true
      | _ -> ()); true)) !kept;
  !found

(* Is it a call that is written as a loop ([opens], below)? *)
let is_opened : (expression -> bool) ref = ref (fun _ -> false)

(* Can Python say it in one expression? (nearly: what looks so and is not is written as statements after all) *)
let simple e =
  let ok = ref true in
  iter_exprs (fun e -> match e.exp_desc with
      | Texp_function _ -> false
      | Texp_let _ | Texp_match _ | Texp_try _ | Texp_sequence _ | Texp_while _ | Texp_for _ | Texp_setfield _ | Texp_assert _
      | Texp_ifthenelse (_, _, None) | Texp_letmodule _ | Texp_letexception _ -> ok := false; false
      | Texp_apply _ when !is_opened e -> ok := false; false
      | Texp_apply (f, _) when List.mem (std_ident f) [ Some ":="; Some "incr"; Some "decr"; Some "raise"; Some "failwith"; Some "invalid_arg"; Some "Buffer.add_char"; Some "Buffer.add_string"; Some "Array.set" ] -> ok := false; false
      | _ -> !ok) e;
  !ok

let rec tail_calls id e = match e.exp_desc with
  | Texp_apply ({ exp_desc = Texp_ident (Path.Pident i, _, _); _ }, args) -> Ident.same i id && full args
  | Texp_let (_, _, b) | Texp_sequence (_, b) | Texp_open (_, b) -> tail_calls id b
  | Texp_ifthenelse (_, a, b) -> tail_calls id a || Option.fold ~none:false ~some:(tail_calls id) b
  | Texp_match (_, cs, _, _) -> List.exists (fun c -> tail_calls id c.c_rhs) cs
  | Texp_apply (f, args) when full args && List.mem (std_ident f) [ Some "&&"; Some "||" ] -> tail_calls id (List.nth (the args) 1)
  | _ -> false

(* -- formats --------------------------------------------------------------------------------- *)

let format_text e = match e.exp_desc with
  | Texp_construct (_, { cstr_name = "Format"; _ }, [ _; { exp_desc = Texp_constant (Const_string (s, _, _)); _ } ]) -> Some s
  | _ -> None

(* The bytes a format makes of its values *)
let formatted loc s (vals : pe list) : pe =
  let parts = ref [] and text = Buffer.create 16 and vals = ref vals and i = ref 0 and n = String.length s in
  let flush () = if Buffer.length text > 0 then (parts := atom (bytes_literal (Buffer.contents text)) :: !parts; Buffer.clear text) in
  let next () = match !vals with v :: r -> vals := r; v | [] -> unsupported loc "a format with a value missing" in
  while !i < n do
    if s.[!i] <> '%' then (Buffer.add_char text s.[!i]; incr i)
    else begin
      let start = !i in
      incr i;
      while !i < n && String.contains "-+ #0123456789.*" s.[!i] do incr i done;
      let flags = String.sub s (start + 1) (!i - start - 1) in
      (* the bits that x, X and o show of a negative number: 63 of an int *)
      let mask = match s.[!i] with
        | 'L' -> "0xFFFFFFFFFFFFFFFF" | 'l' -> "0xFFFFFFFF"
        | 'n' when !i + 1 < n && String.contains "diuxXo" s.[!i + 1] -> "0xFFFFFFFFFFFFFFFF" | _ -> "0x7FFFFFFFFFFFFFFF" in
      if mask <> "0x7FFFFFFFFFFFFFFF" then incr i;
      let wide mask = mask = "0xFFFFFFFFFFFFFFFF" in
      let c = s.[!i] in
      incr i;
      if c = '%' || c = '!' then (if c = '%' then Buffer.add_char text '%')
      else begin
        flush ();
        (* (%.*g: the precision is a value of its own, before the number) *)
        let precision = if flags = ".*" then Some (next ()) else None in
        let v = next () in
        let one = match c, flags with
          | ('g' | 'f' | 'e' | 'h'), ".*" -> call ~k:Const (rt ("format_" ^ String.make 1 c)) [ atom (strf "f\".{%s}\"" (Option.get precision).t); v ]
          | _ when String.contains flags '*' -> unsupported loc "%%%s%c in a format" flags c
          | 's', "" -> v
          (* (unsigned: a negative number's bits, 63 of an int) *)
          | 'u', "" when wide mask -> call ~k:Const (rt "format_unsigned64") [ atom "\"\""; atom "\"d\""; v ]
          | ('x' | 'X' | 'o'), _ when wide mask -> call ~k:Const (rt "format_unsigned64") [ atom (strf "%S" flags); atom (strf "\"%c\"" c); v ]
          | 'u', "" -> call ~k:Const (rt "string_of_int") [ binary "&" 8 v (atom mask) ]
          | 'd', "" | 'i', "" -> call ~k:Const (rt "string_of_int") [ v ]
          | 'c', "" -> call ~k:Const (rt "string_of_char") [ v ]
          | 'S', "" -> call ~k:Const (rt "string_quoted") [ v ]
          | 'b', "" | 'B', "" -> call ~k:Const (rt "string_of_bool") [ v ]
          | 'C', "" -> call ~k:Const (rt "char_quoted") [ v ]
          | 'x', _ when mask <> "0x7FFFFFFFFFFFFFFF" -> call ~k:Const (rt "format_x") [ atom (strf "%S" flags); binary "&" 8 v (atom mask) ]
          | ('d' | 'x' | 's' | 'g' | 'f' | 'e' | 'h'), _ -> call ~k:Const (rt ("format_" ^ String.make 1 c)) [ atom (strf "%S" flags); v ]
          | ('X' | 'o'), _ -> { t = strf "format(%s, %S).encode()" (binary "&" 8 v (atom mask)).t (flags ^ String.make 1 c); p = 14; k = v.k }
          | _ -> unsupported loc "%%%s%c in a format" flags c in
        parts := one :: !parts
      end
    end
  done;
  flush ();
  match List.rev !parts with
  | [] -> atom "b\"\""
  | p :: r -> List.fold_left (fun a b -> binary "+" 10 a b) p r

(* -- the order of values: a function for each type that is compared ------------------------------ *)

let comparers : (string, string * block) Hashtbl.t = Hashtbl.create 8
let comparer_list : string list ref = ref []

(* the comparisons a functor's argument module gave, made once, before the module's code *)
let functor_defs : block list ref = ref []
(* ... and those of another module's functors, in the module being written *)
let functor_compares : (functor_app * string) list ref = ref []

let generic_var t = match T.get_desc t with T.Tvar _ -> T.get_level t = Btype.generic_level | _ -> false

(* what each variable of the scheme [s] is in its instance [i] *)
let rec matches ?(univ = false) acc s i =
  let matches = matches ~univ in
  if generic_var s || univ && (match T.get_desc s with T.Tunivar _ -> true | _ -> false) then (if List.exists (fun (v, _) -> T.get_id v = T.get_id s) !acc then () else acc := (s, i) :: !acc)
  else match desc s, desc i with
    | T.Tarrow (_, a, b, _), T.Tarrow (_, c, d, _) -> matches acc a c; matches acc b d
    | Ttuple l, Ttuple m when List.length l = List.length m -> List.iter2 (matches acc) l m
    | Tconstr (_, l, _), Tconstr (_, m, _) when List.length l = List.length m -> List.iter2 (matches acc) l m
    | Tpoly (a, _), _ -> matches acc a i
    | _, Tpoly (b, _) -> matches acc s b
    | _ -> ()

(* The functions written once for each type they are used with (Mono.variants): "Module.name", their scheme, and of each
   its types, as a text and as what the scheme's variables are, and its name *)
let variants : (string, T.type_expr * (string * (T.type_expr * T.type_expr) list * string) list) Hashtbl.t = Hashtbl.create 16

(* the types as a text that is the same in every module *)
let type_key types =
  let o = !out_mod and m = Hashtbl.copy mods_used and r = !rt_used and s = !std_used and p = !poly_used in
  out_mod := { o with mname = "" };
  Fun.protect ~finally:(fun () ->
      out_mod := o; Hashtbl.reset mods_used; Hashtbl.iter (Hashtbl.replace mods_used) m; rt_used := r; std_used := s; poly_used := p) (fun () ->
      String.concat ", " (List.map (fun (_, t) -> ty t) (List.sort (fun (a, _) (b, _) -> compare (T.get_id a) (T.get_id b)) types)))

(* the name of the one for the type [t] *)
let variant (m : modinfo) py t = match Hashtbl.find_opt variants (m.mname ^ "." ^ py) with
  | None -> py
  | Some (scheme, l) ->
    let types = ref [] in
    matches types scheme t;
    let key = type_key !types in
    (match List.find_opt (fun (k, _, _) -> k = key) l with Some (_, _, n) -> n | None -> py)

(* A type of several classes: written out (A | B), or by its name (cpp.Expr) *)
let rec several_classes t = String.contains (ty t) '|' || (match desc t with
    | T.Tconstr (p, _, _) -> (match type_of_path p with User (_, _, { kind = Union (_ :: _ :: _); _ }) -> true | _ -> false)
    | T.Ttuple l -> List.exists several_classes l
    | _ -> false)

(* What a fold starts from, where it is one constructor of a union ([], None): it is named, with the union's type, for
   Snakehead takes the fold's type from it, and would take the constructor's alone *)
let starts : expression list ref = ref []
let note_start f args = match f.exp_desc with
  | _ when not (std_ident f = Some "Array.make" || match f.exp_desc with Texp_ident (p, _, _) -> List.mem (Path.last p) [ "fold_left"; "fold_right"; "fold"; "fold_left2"; "fold_right2"; "singleton" ] | _ -> false) -> ()
  | _ ->
    let start = match f.exp_desc, args with
      | _ when std_ident f = Some "Option.fold" -> List.find_opt (fun (l, _) -> l = Asttypes.Labelled "none") args
      | Texp_ident (p, _, _), _ when Path.last p = "fold_left" || Path.last p = "fold_left2" -> List.nth_opt args 1
      | _ -> List.nth_opt (List.rev args) 0 in
    match start with
    | Some (_, Some ({ exp_desc = Texp_construct _ | Texp_tuple _ | Texp_variant _; _ } as e)) when several_classes e.exp_type && not (List.memq e !starts) -> starts := e :: !starts
    | _ -> ()

(* a let exception's class, by its name: its raise and its patterns name it by the ident the path keeps *)
let local_exns : (string, string) Hashtbl.t = Hashtbl.create 8
let local_exn_count = ref 0

(* a function of a type, made once and written before the module's code. Its name is kept before its body, for
   a type that holds itself; a body that cannot be made leaves no name behind, for a later use to find. *)
let registered key prefix build =
  match Hashtbl.find_opt comparers key with
  | Some (n, _) -> n
  | None ->
    let n = helper_name prefix (Hashtbl.length comparers + 1) in
    Hashtbl.replace comparers key (n, []);
    let b = try build n with e -> Hashtbl.remove comparers key; raise e in
    Hashtbl.replace comparers key (n, b);
    comparer_list := key :: !comparer_list;
    n

let rec comparer loc t : string =
  match class_of t with
  | Number when fst (head t) = "float" -> rt "compare_float"
  | Number -> rt "compare_int" | Bytes -> rt "compare_bytes" | Bool -> rt "compare_bool"
  | Unknown -> unsupported loc "compare of values of any type"
  | Pointer ->
    let text = ty t in
    registered text "compare" (fun n ->
      if tvars t [] <> [] then unsupported loc "compare of values with a type that is not known";
      let def a b body = [ B (strf "def %s(%s: %s, %s: %s) -> int:" n a text b text, body) ] in
      (* the first of these pairs that differ *)
      let rec first = function
        | [] -> [ L "return 0" ]
        | [ (t, a, b) ] -> [ L (strf "return %s(%s, %s)" (comparer loc t) a b) ]
        | (t, a, b) :: rest -> L (strf "r = %s(%s, %s)" (comparer loc t) a b) :: B ("if r != 0:", [ L "return r" ]) :: first rest in
      let inst params args t = if params = [] then t else (try Ctype.apply Env.empty params t args with _ -> unsupported loc "compare of values of this type") in
      match desc t with
        | T.Ttuple l -> def "a" "b" (first (List.mapi (fun i t -> (t, strf "a[%d]" i, strf "b[%d]" i)) l))
        | T.Tvariant row ->
          (* OCaml's order: a tag alone, an int, before one with a value; each by the hash of its name *)
          let tags = List.filter_map (fun (tag, f) -> match T.row_field_repr f with
              | T.Rpresent (Some t) | Reither (false, t :: _, _) -> Some (true, Btype.hash_variant tag, tag, Some t)
              | Rpresent None | Reither (true, _, _) -> Some (false, Btype.hash_variant tag, tag, None)
              | _ -> None) (T.row_fields row) |> List.sort (fun (a, h, _, _) (b, k, _, _) -> compare (a, h) (b, k)) in
          let place = [ B (strf "def rank(x: %s) -> int:" text, [ B ("match x:", List.mapi (fun i (value, _, tag, _) ->
              B (strf "case %s():" (poly_class tag value), [ L (strf "return %d" i) ])) tags) ]) ] in
          let same = List.concat_map (fun (_, _, tag, t) -> match t with
              | None -> []
              | Some t -> let c = poly_class tag true in [ B (strf "if isinstance(a, %s) and isinstance(b, %s):" c c, first [ (t, "a.a0", "b.a0") ]) ]) tags in
          def "a" "b" (place @ same @ [ L (strf "return %s(rank(a), rank(b))" (rt "compare_int")) ])
        | T.Tconstr (p, args, _) ->
          (match type_of_path p with
           | Other "option" ->
             def "a" "b" [ B ("if a is None or b is None:", [ L "return 0 if a is b else -1 if a is None else 1" ]);
                           L (strf "return %s(a.v, b.v)" (comparer loc (List.hd args))) ]
           | Other "list" ->
             def "a" "b" [ B (strf "while isinstance(a, %s) and isinstance(b, %s):" (rt "Cons") (rt "Cons"),
                              [ L (strf "r = %s(a.head, b.head)" (comparer loc (List.hd args))); B ("if r != 0:", [ L "return r" ]); L "a = a.tail"; L "b = b.tail" ]);
                           L (strf "return (1 if isinstance(a, %s) else 0) - (1 if isinstance(b, %s) else 0)" (rt "Cons") (rt "Cons")) ]
           | Other "array" ->
             def "a" "b" [ B ("if len(a) != len(b):", [ L (strf "return %s(len(a), len(b))" (rt "compare_int")) ]);
                           B ("for i in range(len(a)):", [ L (strf "r = %s(a[i], b[i])" (comparer loc (List.hd args))); B ("if r != 0:", [ L "return r" ]) ]);
                           L "return 0" ]
           | User (_, _, ({ kind = Record (_, ls); _ } as i)) ->
             let ds = match i.decl.type_kind with T.Type_record (l, _) -> l | _ -> [] in
             def "a" "b" (first (List.map2 (fun (_, n) (d : T.label_declaration) -> (inst i.params args d.ld_type, "a." ^ n, "b." ^ n)) ls ds))
           | User (_, _, { kind = Enum _; _ }) -> def "a" "b" [ L (strf "return %s(a.value, b.value)" (rt "compare_int")) ]
           | User (m, _, ({ kind = Union cs; _ } as i)) ->
             let ds = match i.decl.type_kind with T.Type_variant (l, _) -> l | _ -> [] in
             let rank = List.filter (fun (_, c) -> c.fields = []) cs @ List.filter (fun (_, c) -> c.fields <> []) cs in
             let place = [ B (strf "def rank(x: %s) -> int:" text, [ B ("match x:", List.concat (List.mapi (fun i (_, c) -> [ B (strf "case %s():" (qualify m c.cls), [ L (strf "return %d" i) ]) ]) rank)) ]) ] in
             let same = List.concat (List.map2 (fun (_, c) (d : T.constructor_declaration) ->
                 if c.fields = [] then [] else
                   [ B (strf "if isinstance(a, %s) and isinstance(b, %s):" (qualify m c.cls) (qualify m c.cls),
                        first (List.map2 (fun f t -> (inst i.params args t, "a." ^ f, "b." ^ f)) c.fields (tuple_args d.cd_args))) ]) cs ds) in
             def "a" "b" (place @ same @ [ L (strf "return %s(rank(a), rank(b))" (rt "compare_int")) ])
           | _ -> unsupported loc "compare of values of this type (%s)" text)
      | _ -> unsupported loc "compare of values of this type (%s)" text)

(* -- a value as bytes, for a dict's key ---------------------------------------------------------- *)

(* the type of a functor's argument, that a functor's own name (Keys.key) stands for *)
let functor_type t = match desc t with
  | T.Tconstr (p, _, _) -> (match type_of_path p with Fun (m, f, _) -> functor_elt m f | _ -> None)
  | _ -> None

let rec key_text loc t v : string =
  match class_of t with
  | Number when fst (head t) = "float" -> unsupported loc "a float in a key"
  | Number -> strf "%s(%s) + b\",\"" (rt "string_of_int") v
  | Bytes -> strf "%s(len(%s)) + b\":\" + %s" (rt "string_of_int") v v
  | Bool -> strf "(b\"1\" if %s else b\"0\")" v
  | Unknown -> unsupported loc "a key of any type"
  | Pointer when is_unit t -> "b\"\""
  | Pointer when functor_type t <> None -> let t, home = Option.get (functor_type t) in within home (fun () -> key_text loc t v)
  | Pointer -> strf "%s(%s)" (keyer loc t) v

and keyer loc t : string =
  let text = ty t in
  registered ("key " ^ text) "key" (fun n ->
    if tvars t [] <> [] then unsupported loc "a key with a type that is not known";
    let def body = [ B (strf "def %s(a: %s) -> bytes:" n text, body) ] in
    let all = function [] -> "b\"\"" | l -> String.concat " + " l in
    let inst params args t = if params = [] then t else (try Ctype.apply Env.empty params t args with _ -> unsupported loc "a key of this type") in
    match desc t with
      | T.Ttuple l -> def [ L ("return " ^ all (List.mapi (fun i t -> key_text loc t (strf "a[%d]" i)) l)) ]
      | T.Tvariant row ->
        (* a name each: they have types of their own *)
        def [ B ("match a:", List.filter_map (fun (tag, f) -> match T.row_field_repr f with
            | T.Rpresent (Some t) -> let x = "of_" ^ tag in Some (B (strf "case %s(%s):" (poly_class tag true) x, [ L (strf "return b\"%s \" + %s" tag (key_text loc t x)) ]))
            | Rpresent None -> Some (B (strf "case %s():" (poly_class tag false), [ L (strf "return b\"%s \"" tag) ]))
            | _ -> None) (T.row_fields row)) ]
      | T.Tconstr (p, args, _) ->
        (match type_of_path p with
         | Other "option" -> def [ L (strf "return b\"-\" if a is None else b\"+\" + %s" (key_text loc (List.hd args) "a.v")) ]
         | Other "list" ->
           def [ L "b = bytearray()"; B (strf "while a is not None:", [ L (strf "b.extend(b\";\" + %s)" (key_text loc (List.hd args) "a.head")); L "a = a.tail" ]);
                 L "return bytes(b) + b\".\"" ]
         | User (_, _, ({ kind = Record (_, ls); _ } as i)) ->
           let ds = match i.decl.type_kind with T.Type_record (l, _) -> l | _ -> [] in
           if List.exists (fun (d : T.label_declaration) -> d.ld_mutable = Mutable) ds then unsupported loc "a key that changes";
           def [ L ("return " ^ all (List.map2 (fun (_, n) (d : T.label_declaration) -> key_text loc (inst i.params args d.ld_type) ("a." ^ n)) ls ds)) ]
         | User (_, _, { kind = Enum _; _ }) -> def [ L (strf "return %s(a.value) + b\",\"" (rt "string_of_int")) ]
         | User (m, _, ({ kind = Union cs; _ } as i)) ->
           let ds = match i.decl.type_kind with T.Type_variant (l, _) -> l | _ -> [] in
           def [ B ("match a:", List.map2 (fun (name, c) (d : T.constructor_declaration) ->
               B (strf "case %s():" (qualify m c.cls),
                  [ L ("return " ^ all (strf "b\"%s \"" name :: List.map2 (fun f t -> key_text loc (inst i.params args t) ("a." ^ f)) c.fields (tuple_args d.cd_args))) ])) cs ds) ]
         | _ -> unsupported loc "a key of this type")
    | _ -> unsupported loc "a key of this type")

(* -- a value as bytes, and back (Driver.Tree_bytes) ---------------------------------------------------------------

   Two functions for each type that is not a number, a string or a bool: one writes a value of it after others, one reads it. A record that
   may be below itself (a statement, an expression) is a node: it is written once, before what holds it, as its type's number and its parts,
   and elsewhere as its number among those of its type. So what several trees share is one object again where it is read, and reading goes
   down no deeper than a list in a record. A table is written by its buckets, whose order is what iteration gives. *)

let codec_loc = ref Location.none
let inst_of params args t = if params = [] then t else (try Ctype.apply Env.empty params t args with _ -> unsupported !codec_loc "a value of this type as bytes")
let no_bytes t = unsupported !codec_loc "a value of the type %s as bytes" (ty t)

(* What a value of the type is made of: the types of its parts *)
let parts_of t : T.type_expr list = match class_of t with
  | Number | Bytes | Bool -> []
  | Unknown -> no_bytes t
  | Pointer when is_unit t -> []
  | Pointer ->
    match desc t with
    | T.Ttuple l -> l
    | T.Tvariant row -> List.filter_map (fun (_, f) -> match T.row_field_repr f with T.Rpresent t -> t | _ -> None) (T.row_fields row)
    | T.Tconstr (p, args, _) ->
      (match type_of_path p with
       | Other ("option" | "list" | "array" | "Hashtbl.t" | "Stdlib.Hashtbl.t") -> args
       | User (_, _, ({ kind = Record _; _ } as i)) -> (match i.decl.type_kind with T.Type_record (l, _) -> List.map (fun (d : T.label_declaration) -> inst_of i.params args d.ld_type) l | _ -> no_bytes t)
       | User (_, _, { kind = Enum _; _ }) -> []
       | User (_, _, ({ kind = Union _; _ } as i)) ->
         (match i.decl.type_kind with T.Type_variant (l, _) -> List.concat_map (fun (d : T.constructor_declaration) -> List.map (inst_of i.params args) (tuple_args d.cd_args)) l | _ -> no_bytes t)
       | _ -> no_bytes t)
    | _ -> no_bytes t

let tags_of row = List.filter_map (fun (tag, f) -> match T.row_field_repr f with T.Rpresent t -> Some (tag, t) | _ -> None) (T.row_fields row)

let is_record t = match desc t with T.Tconstr (p, _, _) -> (match type_of_path p with User (_, _, { kind = Record _; _ }) -> true | _ -> false) | _ -> false

(* Is it a record that may be below itself? *)
let node_types : (string, bool) Hashtbl.t = Hashtbl.create 32
let is_node t = is_record t && (
    let text = ty t in
    match Hashtbl.find_opt node_types text with
    | Some b -> b
    | None ->
      let seen = Hashtbl.create 32 and found = ref false in
      let rec go t = List.iter (fun t ->
          let n = ty t in
          if n = text then found := true
          else if not (!found || Hashtbl.mem seen n) then (Hashtbl.replace seen n (); go t)) (parts_of t) in
      go t;
      Hashtbl.replace node_types text !found;
      !found)

(* The nodes' types of the module, the last first: their numbers (from 2: 0 is a string, 1 the whole) *)
let nodes : (string * T.type_expr) list ref = ref []
let node_number t =
  let text = ty t in
  let rec at = function [] -> None | (n, _) :: rest -> if n = text then Some (List.length rest + 2) else at rest in
  match at !nodes with Some k -> k | None -> nodes := (text, t) :: !nodes; List.length !nodes + 1

(* A statement that writes [v] into [b] *)
let rec put_text t v : string = match class_of t with
  | Number when fst (head t) = "float" -> strf "%s(b, %s)" (rt "tree_float") v
  | Number -> strf "%s(b, %s)" (rt "tree_int") v
  | Bytes -> strf "%s(b, w.string(%s))" (rt "tree_int") v
  | Bool -> strf "b.append(1 if %s else 0)" v
  | Unknown -> no_bytes t
  | Pointer when is_unit t -> "pass"
  | Pointer when is_node t -> strf "%s(b, %s(w, %s))" (rt "tree_int") (node_writer t) v
  | Pointer -> strf "%s(w, b, %s)" (writer t) v

and fields_of t v = match desc t with
  | T.Tconstr (p, _, _) ->
    (match type_of_path p with
     | User (_, _, { kind = Record (_, ls); _ }) -> List.map2 (fun (_, n) t -> put_text t (strf "%s.%s" v n)) ls (parts_of t)
     | _ -> no_bytes t)
  | _ -> no_bytes t

and node_writer t : string =
  let text = ty t in
  let number = node_number t in
  registered ("node writer " ^ text) "put" (fun n ->
      [ B (strf "def %s(w: %s, a: %s) -> int:" n (rt "TreeWriter") text,
           [ L "k = w.nodes.get(id(a), -1)"; B ("if k >= 0:", [ L "return k" ]); L "b = bytearray()" ]
           @ List.map (fun l -> L l) (fields_of t "a") @ [ L (strf "return w.node(id(a), %d, b)" number) ]) ])

and writer t : string =
  let text = ty t in
  registered ("writer " ^ text) "put" (fun n ->
      let def body = [ B (strf "def %s(w: %s, b: bytearray, a: %s) -> None:" n (rt "TreeWriter") text, body) ] in
      match desc t, parts_of t with
      | T.Ttuple _, ts -> def (List.mapi (fun i t -> L (put_text t (strf "a[%d]" i))) ts)
      | T.Tvariant row, _ ->
        def [ B ("match a:", List.mapi (fun i (tag, t) -> match t with
            | Some t -> let x = "of_" ^ tag in B (strf "case %s(%s):" (poly_class tag true) x, [ L (strf "%s(b, %d)" (rt "tree_int") i); L (put_text t x) ])
            | None -> B (strf "case %s():" (poly_class tag false), [ L (strf "%s(b, %d)" (rt "tree_int") i) ])) (tags_of row)) ]
      | T.Tconstr (p, _, _), ts ->
        (match type_of_path p, ts with
         | Other "option", [ t ] -> def [ B ("if a is None:", [ L "b.append(0)" ]); B ("else:", [ L "b.append(1)"; L (put_text t "a.v") ]) ]
         | Other "list", [ t ] -> def [ L (strf "%s(b, %s(a))" (rt "tree_int") (rt "list_length")); B ("while a is not None:", [ L (put_text t "a.head"); L "a = a.tail" ]) ]
         | Other "array", [ t ] -> def [ L (strf "%s(b, len(a))" (rt "tree_int")); B ("for x in a:", [ L (put_text t "x") ]) ]
         | Other _, [ k; v ] ->
           def [ L (strf "%s(b, len(a.buckets))" (rt "tree_int")); L (strf "%s(b, a.initial_size)" (rt "tree_int")); L (strf "%s(b, a.count)" (rt "tree_int"));
                 B ("for first in a.buckets:",
                    [ L "e = first"; L "n = 0"; B ("while e is not None:", [ L "n += 1"; L "e = e.next" ]); L (strf "%s(b, n)" (rt "tree_int")); L "e = first";
                      B ("while e is not None:", [ L (strf "%s(b, e.hash)" (rt "tree_int")); L (strf "%s(b, w.string(e.text))" (rt "tree_int"));
                                                   L (put_text k "e.key"); L (put_text v "e.value"); L "e = e.next" ]) ]) ]
         | User (_, _, { kind = Record _; _ }), _ -> def (List.map (fun l -> L l) (fields_of t "a"))
         | User (_, _, { kind = Enum _; _ }), _ -> def [ L (strf "%s(b, a.value)" (rt "tree_int")) ]
         | User (m, _, { kind = Union cs; decl; params; _ }), _ ->
           let ds = match decl.type_kind with T.Type_variant (l, _) -> l | _ -> [] and args = match desc t with T.Tconstr (_, args, _) -> args | _ -> [] in
           def [ B ("match a:", List.mapi (fun i ((_, (c : ctor)), (d : T.constructor_declaration)) ->
               B (strf "case %s():" (qualify m c.cls),
                  L (strf "%s(b, %d)" (rt "tree_int") i) :: List.map2 (fun f t -> L (put_text (inst_of params args t) ("a." ^ f))) c.fields (tuple_args d.cd_args))) (List.combine cs ds)) ]
         | _ -> no_bytes t)
      | _ -> no_bytes t)

let nodes_name t = strf "_nodes_%d" (node_number t)

(* A choice by the number [v], from [lo] on: halves, so that no case is far *)
let rec by_number v lo (cases : block list) : block = match cases with
  | [] -> []
  | [ c ] -> c
  | _ ->
    let half = List.length cases / 2 in
    [ B (strf "if %s < %d:" v (lo + half), by_number v lo (List.filteri (fun i _ -> i < half) cases)) ] @ by_number v (lo + half) (List.filteri (fun i _ -> i >= half) cases)

(* The value that comes next *)
let rec take_text t : string = match class_of t with
  | Number when fst (head t) = "float" -> "r.real()"
  | Number -> "r.number()"
  | Bytes -> "r.strings[r.number()]"
  | Bool -> "r.number() != 0"
  | Unknown -> no_bytes t
  | Pointer when is_unit t -> "None"
  | Pointer when is_node t -> node_maker t; strf "%s[r.number()]" (nodes_name t)
  | Pointer -> strf "%s(r)" (reader t)

and record_of_parts t = match desc t with
  | T.Tconstr (p, _, _) ->
    (match type_of_path p with
     | User (m, _, { kind = Record (c, _); _ }) -> strf "%s(%s)" (qualify m c) (String.concat ", " (List.map take_text (parts_of t)))
     | _ -> no_bytes t)
  | _ -> no_bytes t

and node_maker t =
  let text = ty t in
  let list = nodes_name t in
  ignore (registered ("node maker " ^ text) "take" (fun n ->
      [ L (strf "%s: list[%s] = []" list text); B (strf "def %s(r: %s) -> %s:" n (rt "TreeReader") text, [ L ("return " ^ record_of_parts t) ]) ]))

and reader t : string =
  let text = ty t in
  registered ("reader " ^ text) "take" (fun n ->
      let def body = [ B (strf "def %s(r: %s) -> %s:" n (rt "TreeReader") text, body) ] in
      match desc t, parts_of t with
      | T.Tvariant row, _ ->
        def (L "k = r.number()" :: by_number "k" 0 (List.map (fun (tag, t) -> match t with
            | Some t -> [ L (strf "return %s(%s)" (poly_class tag true) (take_text t)) ]
            | None -> [ L (strf "return %s_" (poly_class tag false)) ]) (tags_of row)))
      | T.Ttuple _, ts -> def [ L (strf "a: %s = (%s)" text (String.concat ", " (List.map take_text ts))); L "return a" ]
      | T.Tconstr (p, _, _), ts ->
        (match type_of_path p, ts with
         | Other "option", [ t ] -> def [ B ("if r.number() == 0:", [ L "return None" ]); L (strf "return %s(%s)" (rt "Some") (take_text t)) ]
         | Other "list", [ t ] ->
           let cell = strf "%s[%s]" (rt "Cons") (ty_arg t) in
           def [ L "n = r.number()"; B ("if n == 0:", [ L "return None" ]);
                 L (strf "first: %s = %s(%s, None)" cell (rt "Cons") (take_text t)); L "last = first";
                 B ("for _ in range(n - 1):", [ L (strf "c: %s = %s(%s, None)" cell (rt "Cons") (take_text t)); L "last.tail = c"; L "last = c" ]); L "return first" ]
         | Other "array", [ t ] -> def [ L (strf "a: %s = []" text); B ("for _ in range(r.number()):", [ L (strf "a.append(%s)" (take_text t)) ]); L "return a" ]
         | Other _, [ k; v ] ->
           let cell = strf "%s[%s, %s]" (rt "Binding") (ty_arg k) (ty_arg v) in
           def [ L "size = r.number()"; L "initial = r.number()"; L "count = r.number()"; L (strf "buckets: list[%s | None] = [None] * size" cell);
                 B ("for i in range(size):",
                    [ L (strf "last: %s | None = None" cell);
                      B ("for _ in range(r.number()):",
                         [ L "h = r.number()"; L "text = r.strings[r.number()]"; L (strf "k: %s = %s" (ty k) (take_text k)); L (strf "e: %s = %s(k, h, text, %s, None)" cell (rt "Binding") (if is_unit v then "True" else take_text v));
                           B ("if last is None:", [ L "buckets[i] = e" ]); B ("else:", [ L "last.next = e" ]); L "last = e" ]) ]);
                 L (strf "return %s(count, buckets, initial)" (rt "Hashtbl")) ]
         | User (_, _, { kind = Record _; _ }), _ -> def [ L ("return " ^ record_of_parts t) ]
         | User (m, _, { kind = Enum (e, _); _ }), _ -> def [ L (strf "return %s(r.number())" (qualify m e)) ]
         | User (m, _, { kind = Union cs; decl; params; _ }), _ ->
           let ds = match decl.type_kind with T.Type_variant (l, _) -> l | _ -> [] and args = match desc t with T.Tconstr (_, args, _) -> args | _ -> [] in
           let one ((_, (c : ctor)), (d : T.constructor_declaration)) = [ L (match c.singleton with
               | Some s -> "return " ^ qualify m s
               | None -> strf "return %s(%s)" (qualify m c.cls) (String.concat ", " (List.map (fun t -> take_text (inst_of params args t)) (tuple_args d.cd_args)))) ] in
           def (L "k = r.number()" :: by_number "k" 0 (List.map one (List.combine cs ds)))
         | _ -> no_bytes t)
      | _ -> no_bytes t)

let bytes_writer t : string =
  registered ("bytes of " ^ ty t) "to_bytes" (fun n ->
      let put = put_text t "a" in
      [ B (strf "def %s(at: bytes, a: %s) -> bytes:" n (ty t), [ L (strf "w = %s(at)" (rt "TreeWriter")); L "b = bytearray()"; L put; L "return w.done(b)" ]) ])

let bytes_reader t : string =
  registered ("of bytes " ^ ty t) "of_bytes" (fun n ->
      let take = take_text t in
      let all = List.rev !nodes in
      List.iter (fun (_, t) -> node_maker t) all;
      let maker t = fst (Hashtbl.find comparers ("node maker " ^ ty t)) in
      [ B (strf "def %s(at: bytes, data: bytes, start: int) -> %s:" n (ty t),
           [ L (strf "r = %s(at, data, start)" (rt "TreeReader"));
             B ("while True:",
                [ L "k = r.number()";
                  B ("if k == 0:", [ L "r.take_string()"; L "continue" ]);
                  B ("if k == 1:", (L ("a = " ^ take) :: List.map (fun (_, t) -> L (nodes_name t ^ ".clear()")) all) @ [ L "return a" ]) ]
                @ by_number "k" 2 (List.map (fun (_, t) -> [ L (strf "%s.append(%s(r))" (nodes_name t) (maker t)); L "continue" ]) all)) ]) ])

(* The key of a union some of whose constructors hold what no key is made of: those are refused when they come *)
let part_key_text loc t v : string =
  match desc t with
  | T.Tconstr (p, args, _) ->
    (match type_of_path p with
     | User (m, _, ({ kind = Union cs; _ } as i)) ->
       let text = ty t in
       let ds = match i.decl.type_kind with T.Type_variant (l, _) -> l | _ -> [] in
       let inst t = if i.params = [] then t else (try Ctype.apply Env.empty i.params t args with _ -> unsupported loc "a key of this type") in
       let cases = List.map2 (fun (name, c) (d : T.constructor_declaration) ->
           (c, try Some (String.concat " + " (strf "b\"%s \"" name :: List.map2 (fun f t -> key_text loc (inst t) ("a." ^ f)) c.fields (tuple_args d.cd_args)))
             with Unsupported _ -> None)) cs ds in
       if not (List.exists (fun ((c : ctor), k) -> c.fields <> [] && k <> None) cases) then unsupported loc "a key of this type";
       strf "%s(%s)" (registered ("part key " ^ text) "key" (fun n ->
           [ B (strf "def %s(a: %s) -> bytes:" n text, [ B ("match a:", List.map (fun ((c : ctor), k) ->
                 B (strf "case %s():" (qualify m c.cls),
                    [ L (match k with Some k -> "return " ^ k | None -> strf "raise %s(b\"a key that holds a %s\")" (rt "InvalidArgument") c.cls) ])) cases) ]) ])) v
     | _ -> unsupported loc "a key of this type")
  | _ -> unsupported loc "a key of this type"

(* A few of a value's parts as bytes, for the hash of a value that may hold itself: of a record its constants and what
   is so of the records in it, of a list its first item's. Never what can change. *)
let rec brief_text loc depth t v : string option =
  match class_of t with
  | Number when fst (head t) = "float" -> None
  | Number | Bytes | Bool -> Some (key_text loc t v)
  | Unknown -> None
  | Pointer when depth = 0 -> None
  | Pointer ->
    let inst params args t = if params = [] then t else (try Ctype.apply Env.empty params t args with _ -> unsupported loc "a hash of this type") in
    match desc t with
    | T.Tconstr (p, args, _) ->
      (match type_of_path p with
       | Other "list" ->
         Option.map (fun k ->
             let text = ty t in
             strf "%s(%s)" (registered ("brief " ^ text) "brief" (fun n ->
                 [ B (strf "def %s(a: %s) -> bytes:" n text, [ L (strf "return %s if isinstance(a, %s) else b\"\"" k (rt "Cons")) ]) ])) v)
           (brief_text loc (depth - 1) (List.hd args) "a.head")
       | User (_, _, ({ kind = Record (_, ls); _ } as i)) ->
         let ds = match i.decl.type_kind with T.Type_record (l, _) -> l | _ -> [] in
         let parts = List.concat (List.map2 (fun (_, n) (d : T.label_declaration) ->
             if d.ld_mutable = Mutable then [] else Option.to_list (brief_text loc (depth - 1) (inst i.params args d.ld_type) (v ^ "." ^ n))) ls ds) in
         if parts = [] then None else Some (String.concat " + " parts)
       | _ -> None)
    | _ -> None

(* -- a hash of a value, as Hashtbl.hash makes it -------------------------------------------------- *)

(* [caml_hash 10 100 0] walks a value breadth first: a block mixes its header and queues its fields; an
   immediate, a string or a double is mixed when it is taken, and ten of them are. A function is written for
   each type, with a queue of thunks, so that the runtime needs to look into no value itself. *)

let rec hashable visiting t =
  let text = ty t in
  if List.mem text visiting then true
  else match class_of t with
    | Number | Bytes | Bool -> true
    | Unknown -> false
    | Pointer ->
      (match desc t with
       | T.Ttuple l -> List.for_all (hashable (text :: visiting)) l
       | T.Tconstr (p, args, _) ->
         let inst params t = if params = [] then t else (try Ctype.apply Env.empty params t args with _ -> t) in
         (match type_of_path p with
          | Other "list" | Other "option" ->
            (match args with [ e ] -> hashable (text :: visiting) e | _ -> false)
          | Other ("result" | "Stdlib.result" | "either" | "Stdlib.Either.t") ->
            (match args with [ a; b ] -> hashable (text :: visiting) a && hashable (text :: visiting) b | _ -> false)
          | User (_, _, { kind = Enum _; _ }) -> true
          | User (_, _, { kind = Record (_, _); decl; params; _ }) ->
            (match decl.type_kind with
             | T.Type_record (ds, _) -> List.for_all (fun (d : T.label_declaration) -> hashable (text :: visiting) (inst params d.ld_type)) ds
             | _ -> false)
          | User (_, _, { kind = Union cs; decl; params; _ }) ->
            let ds = match decl.type_kind with T.Type_variant (l, _) -> l | _ -> [] in
            List.length cs = List.length ds &&
            List.for_all2 (fun (_, _) (d : T.constructor_declaration) ->
                List.for_all (fun t -> hashable (text :: visiting) (inst params t)) (tuple_args d.cd_args)) cs ds
          | _ -> false)
       | _ -> false)

(* Whether Snakehead holds a value of the type without an object: a class of such fields alone has no identity there *)
let rec held_by_value seen t =
  match fst (head t) with
  | "int" | "char" | "bool" | "float" | "int64" | "Stdlib.Int64.t" -> true
  | _ ->
    match desc t with
    | T.Tconstr (p, _, _) ->
      (match type_of_path p with
       | User (_, _, { kind = Enum _; _ }) -> true
       | User (m, n, { kind = Record _; decl = { type_kind = T.Type_record (ls, _); type_params = []; _ }; _ }) when not (List.mem (m.mname, n) seen) ->
         List.for_all (fun (l : T.label_declaration) -> l.ld_mutable = Asttypes.Immutable && within m (fun () -> held_by_value ((m.mname, n) :: seen) l.ld_type)) ls
       | _ -> false)
    | _ -> false

(* OCaml's ( == ) of a union's values: Python's `is` is between two objects of one class. A constructor held by value is
   compared by it: what the compiler asks == of is whether anything changed *)
let rec same_object t : string option =
  let text = ty t in
  let parts = match desc t with
    | T.Tconstr (p, args, _) when fst (head t) <> "option" ->
      (match type_of_path p with
       | User (m, _, ({ kind = Union (_ :: _ :: _ as cs); _ } as i)) ->
         let ds = match i.decl.type_kind with T.Type_variant (l, _) -> l | _ -> [] in
         List.map2 (fun s ((_, c), (d : T.constructor_declaration)) ->
             (s, if c.fields = [] then "True" else if within m (fun () -> List.for_all (held_by_value []) (tuple_args d.cd_args)) then "a == b" else "a is b"))
           (split_union (union_text m i cs args)) (List.combine cs ds)
       | _ -> [])
    | _ -> [] in
  match desc t with
  (* (a tuple is a value: its items are asked) *)
  | T.Ttuple l when List.for_all (fun t -> class_of t <> Unknown) l ->
    let of_item i t = let a = strf "a[%d]" i and b = strf "b[%d]" i in
      match same_object t with
      | Some f -> strf "%s(%s, %s)" f a b
      | None -> strf "%s %s %s" a (if class_of t = Pointer && not (held_by_value [] t) then "is" else "==") b in
    Some (registered ("same " ^ text) "same" (fun n ->
        [ B (strf "def %s(a: %s, b: %s) -> bool:" n text text, [ L ("return " ^ String.concat " and " (List.mapi of_item l)) ]) ]))
  | _ ->
  if parts = [] then None
  else
    Some (registered ("same " ^ text) "same" (fun n ->
        let cls s = match String.index_opt s '[' with Some i -> String.sub s 0 i | None -> s in
        let vars = List.sort_uniq compare (List.filter (fun v -> v <> "object") (List.map ty (tvars t []))) in
        [ B (strf "def %s(a: %s, b: %s) -> bool:" (generic n vars) text text,
             List.map (fun (s, test) ->
                 B (strf "if isinstance(a, %s) and isinstance(b, %s):" (cls s) (cls s), [ L ("return " ^ test) ])) parts
             @ [ L "return False" ]) ]))

(* the mix function of a type, made once; its name is reserved before its body, for recursive types *)
let rec mix_name loc t : string option =
  let text = ty t in
  let key = "mix " ^ text in
  match Hashtbl.find_opt comparers key with
  | Some (n, _) -> Some n
  | None ->
    if not (hashable [] t) then None
    else begin
      let n = helper_name "mix" (Hashtbl.length comparers + 1) in
      Hashtbl.replace comparers key (n, []);
      comparer_list := key :: !comparer_list;
      (* a mix that cannot be made leaves no name behind, which a later hash would take *)
      let forget () = Hashtbl.remove comparers key; comparer_list := List.filter (fun k -> k <> key) !comparer_list in
      match (try mix_body loc t with e -> forget (); raise e) with
      | Some body ->
        Hashtbl.replace comparers key
          (n, [ B (strf "def %s(v: %s, h: Ref[int], q: list[%s[[], None]], num: Ref[int]) -> None:" n text (std "Callable"), body) ]);
        Some n
      | None -> forget (); None
    end

and mix_body loc t : block option =
  let atomic name v = Some [ L (strf "h.v = %s(h.v, %s)" name v); L "num.v -= 1" ] in
  match desc t with
  | T.Tconstr (p, _, _) when (match type_of_path p with User (_, _, { kind = Enum _; _ }) -> true | _ -> false) ->
    atomic (rt "hash_mix_int") "v.value"
  | _ ->
    match class_of t with
    | Number when fst (head t) = "float" -> atomic (rt "hash_mix_double") "v"
    | Bool -> atomic (rt "hash_mix_int") "(1 if v else 0)"
    | Number -> atomic (rt "hash_mix_int") "v"
    | Bytes -> atomic (rt "hash_mix_string") "v"
    | Unknown -> None
    | Pointer ->
      let header size tag = L (strf "h.v = %s(h.v, %d)" (rt "hash_mix_intnat") ((size lsl 10) + tag)) in
      let queue loc (et : T.type_expr) e =
        match mix_name loc et with
        | Some m -> [ B ("if len(q) < 100:", [ L (strf "q.append(lambda: %s(%s, h, q, num))" m e) ]) ]
        | None -> [] in
      (match desc t with
       | T.Ttuple l ->
         Some ([ header (List.length l) 0 ] @ List.concat (List.mapi (fun i et -> queue loc et (strf "v[%d]" i)) l))
       | T.Tconstr (p, args, _) ->
         let inst params t = if params = [] then t else (try Ctype.apply Env.empty params t args with _ -> t) in
         (match type_of_path p with
          | Other "list" ->
            (match args with
             | [ e ] -> Some [ B (strf "if isinstance(v, %s):" (rt "Cons"), [ header 2 0; L "head = v.head"; L "tail = v.tail" ] @ queue loc e "head" @ queue loc t "tail");
                               B ("else:", [ L (strf "h.v = %s(h.v, 0)" (rt "hash_mix_int")); L "num.v -= 1" ]) ]
             | _ -> None)
          | Other "option" ->
            (match args with
             | [ e ] -> Some [ B ("if v is not None:", [ header 1 0; L "x = v.v" ] @ queue loc e "x");
                               B ("else:", [ L (strf "h.v = %s(h.v, 0)" (rt "hash_mix_int")); L "num.v -= 1" ]) ]
             | _ -> None)
          | Other ("result" | "Stdlib.result") ->
            (match args with
             | [ a; b ] -> Some [ B ("match v:", [
                   B (strf "case %s(x):" (rt "Ok"), [ header 1 0 ] @ queue loc a "x");
                   B (strf "case %s(e):" (rt "Error"), [ header 1 1 ] @ queue loc b "e") ]) ]
             | _ -> None)
          | Other ("either" | "Stdlib.Either.t") ->
            (match args with
             | [ a; b ] -> Some [ B ("match v:", [
                   B (strf "case %s(x):" (rt "Left"), [ header 1 0 ] @ queue loc a "x");
                   B (strf "case %s(e):" (rt "Right"), [ header 1 1 ] @ queue loc b "e") ]) ]
             | _ -> None)
          | User (_, _, { kind = Record (_, ls); decl; params; _ }) ->
            (match decl.type_kind with
             | T.Type_record (ds, _) ->
               Some ([ header (List.length ds) 0 ]
                     @ List.concat (List.map2 (fun (_, n) (d : T.label_declaration) -> queue loc (inst params d.ld_type) ("v." ^ n)) ls ds))
             | _ -> None)
          | User (m, _, { kind = Union cs; decl; params; _ }) ->
            let ds = match decl.type_kind with T.Type_variant (l, _) -> l | _ -> [] in
            if List.length cs <> List.length ds then None
            else begin
              let pairs = List.combine cs ds in
              let consts = List.filter (fun ((_, c), _) -> c.fields = []) pairs in
              let blocks = List.filter (fun ((_, c), _) -> c.fields <> []) pairs in
              let cases =
                List.mapi (fun i ((_, c), _) ->
                    B (strf "case %s():" (qualify m c.cls),
                       [ L (strf "h.v = %s(h.v, %d)" (rt "hash_mix_int") i); L "num.v -= 1" ])) consts
                @ List.mapi (fun i ((_, c), (d : T.constructor_declaration)) ->
                    (* (a name has one type in a function: each constructor has its own) *)
                    let binders = List.mapi (fun k _ -> strf "b%d_%d" i k) c.fields in
                    B (strf "case %s(%s):" (qualify m c.cls) (String.concat ", " binders),
                       [ header (List.length c.fields) i ]
                       @ List.concat (List.map2 (fun f et -> queue loc (inst params et) f)
                                        binders (tuple_args d.cd_args)))) blocks in
              Some [ B ("match v:", cases) ]
            end
          | _ -> None)
       | _ -> None)

(* The mixes of caml_hash of a value whose type says its whole shape, in their order, the queue worked out here: of tuples
   and records of numbers, strings, constants and such again. [parts]: the values the queue starts with. None: some part's
   shape is known only as the program runs. *)
let straight_mixes (parts : (T.type_expr * string) list) : string list option =
  let queue = Queue.create () and out = ref [] and left = ref 10 in
  let mix f v = out := strf "h = %s(h, %s)" (rt f) v :: !out in
  let atom f v = mix f v; decr left in
  List.iter (fun x -> Queue.add x queue) parts;
  let exception Not_known in
  try
    let count = ref (List.length parts) in
    let push x = if !count < 100 then (incr count; Queue.add x queue) in
    while !left > 0 && not (Queue.is_empty queue) do
      let t, v = Queue.pop queue in
      let block l = mix "hash_mix_intnat" (string_of_int (List.length l lsl 10)); List.iter push l in
      match desc t with
      | T.Tconstr (p, _, _) when (match type_of_path p with User (_, _, { kind = Enum _; _ }) -> true | _ -> false) -> atom "hash_mix_int" (v ^ ".value")
      | _ ->
        match class_of t with
        | Number when fst (head t) = "float" -> atom "hash_mix_double" v
        | Bool -> atom "hash_mix_int" (strf "1 if %s else 0" v)
        | Number -> atom "hash_mix_int" v
        | Bytes -> atom "hash_mix_string" v
        | Unknown -> raise Not_known
        | Pointer ->
          match desc t with
          | T.Ttuple l -> block (List.mapi (fun i t -> (t, strf "%s[%d]" v i)) l)
          | T.Tconstr (p, args, _) ->
            (match type_of_path p with
             | User (_, _, { kind = Record (_, ls); decl = { type_kind = T.Type_record (ds, _); _ }; params; _ }) ->
               let inst t = if params = [] then t else (try Ctype.apply Env.empty params t args with _ -> raise Not_known) in
               block (List.map2 (fun (_, n) (d : T.label_declaration) -> (inst d.ld_type, v ^ "." ^ n)) ls ds)
             | _ -> raise Not_known)
          | _ -> raise Not_known
    done;
    Some (List.rev !out)
  with Not_known -> None

(* The body of such a hash; of a union too, each constructor by itself *)
let straight_hash t : block option =
  let whole l = [ L "h = 0" ] @ List.map (fun x -> L x) l @ [ L (strf "return %s(h)" (rt "hash_final")) ] in
  match desc t with
  | T.Tconstr (p, args, _) when (match type_of_path p with User (_, _, { kind = Union _; _ }) -> true | _ -> false) ->
    (match type_of_path p with
     | User (m, _, { kind = Union cs; decl = { type_kind = T.Type_variant (ds, _); _ }; params; _ }) when List.length cs = List.length ds ->
       let inst t = if params = [] then Some t else (try Some (Ctype.apply Env.empty params t args) with _ -> None) in
       let consts = ref (-1) and blocks = ref (-1) in
       let cases = List.map2 (fun (_, c) (d : T.constructor_declaration) ->
           if c.fields = [] then begin
             incr consts;
             Some (B (strf "case %s():" (qualify m c.cls), [ L (strf "return %s(%d)" (rt "hash_int") !consts) ]))
           end else begin
             incr blocks;
             let ts = List.map inst (tuple_args d.cd_args) in
             if List.mem None ts || List.length ts <> List.length c.fields then None
             else
               let head = strf "h = %s(0, %d)" (rt "hash_mix_intnat") ((List.length c.fields lsl 10) + !blocks) in
               Option.map (fun l -> B (strf "case %s():" (qualify m c.cls), L head :: List.map (fun x -> L x) l @ [ L (strf "return %s(h)" (rt "hash_final")) ]))
                 (straight_mixes (List.map2 (fun f t -> (Option.get t, "a." ^ f)) c.fields ts))
           end) cs ds in
       if List.mem None cases then None else Some [ B ("match a:", List.map Option.get cases) ]
     | _ -> None)
  | _ -> Option.map whole (straight_mixes [ (t, "a") ])

(* Whether two keys of a table are the same, of a type that [key_text] makes a text of: a function, or None where the text
   has to say it. (What a key is made of does not change, so it is asked of the key itself, and no text is made.) *)
let rec same_key loc t : string option =
  let text = ty t in
  let exception No in
  (* the test of two values of a type, as an expression *)
  let rec test t a b =
    match desc t with
    | T.Tconstr (p, _, _) when (match type_of_path p with User (_, _, { kind = Enum _; _ }) -> true | _ -> false) -> strf "%s.value == %s.value" a b
    | _ ->
      match class_of t with
      | Number when fst (head t) = "float" -> raise No
      | Number | Bytes | Bool -> strf "%s == %s" a b
      | Unknown -> raise No
      | Pointer -> (match same_key loc t with Some f -> strf "%s(%s, %s)" f a b | None -> raise No) in
  let all = function [] -> "True" | l -> String.concat " and " l in
  let def body = Some (registered ("same key " ^ text) "same" (fun n -> [ B (strf "def %s(a: %s, b: %s) -> bool:" n text text, body ()) ])) in
  if class_of t <> Pointer || tvars t [] <> [] || is_unit t || functor_type t <> None then None
  else
    try
      match desc t with
      | T.Ttuple l -> def (fun () -> [ L ("return " ^ all (List.mapi (fun i t -> test t (strf "a[%d]" i) (strf "b[%d]" i)) l)) ])
      | T.Tconstr (p, args, _) ->
        let inst params t = if params = [] then t else (try Ctype.apply Env.empty params t args with _ -> raise No) in
        (match type_of_path p with
         | User (_, _, { kind = Record (_, ls); decl = { type_kind = T.Type_record (ds, _); _ }; params; _ })
           when List.for_all (fun (d : T.label_declaration) -> d.ld_mutable = Asttypes.Immutable) ds ->
           def (fun () -> [ L ("return " ^ all (List.map2 (fun (_, n) (d : T.label_declaration) -> test (inst params d.ld_type) ("a." ^ n) ("b." ^ n)) ls ds)) ])
         | User (m, _, { kind = Union cs; decl = { type_kind = T.Type_variant (ds, _); _ }; params; _ }) when List.length cs = List.length ds ->
           def (fun () -> [ B ("match a:", List.map2 (fun (_, c) (d : T.constructor_declaration) ->
               let cls = qualify m c.cls in
               B (strf "case %s():" cls, [ L ("return " ^ all (strf "isinstance(b, %s)" cls
                                                               :: List.map2 (fun f t -> test (inst params t) ("a." ^ f) ("b." ^ f)) c.fields (tuple_args d.cd_args))) ])) cs ds) ])
         | _ -> None)
      | _ -> None
    with No | Invalid_argument _ -> None

(* a hash of a value: the queue of caml_hash, run in its order *)
let hasher loc t : string option =
  match desc t with
  | T.Tconstr (p, _, _) when (match type_of_path p with User (_, _, { kind = Enum _; _ }) -> true | _ -> false) ->
    let text = ty t in
    Some (registered ("hash " ^ text) "hash" (fun n ->
        [ B (strf "def %s(a: %s) -> int:" n text, [ L (strf "return %s(a.value)" (rt "hash_int")) ]) ]))
  | _ ->
    match class_of t with
    | Number when fst (head t) = "float" -> Some (rt "hash_float")
    | Number | Bool -> Some (rt "hash_int")
    | Bytes -> Some (rt "hash_bytes")
    | _ ->
      let text = ty t in
      match straight_hash t with
      | Some body -> Some (registered ("hash " ^ text) "hash" (fun n -> [ B (strf "def %s(a: %s) -> int:" n text, body) ]))
      | None ->
      (match mix_name loc t with
       | None -> None
       | Some m ->
         Some (registered ("hash " ^ text) "hash" (fun n ->
             [ B (strf "def %s(a: %s) -> int:" n text,
                  [ L (strf "h: %s[int] = %s(0)" (rt "Ref") (rt "Ref"));
                    L (strf "q: list[%s[[], None]] = []" (std "Callable"));
                    L (strf "num: %s[int] = %s(10)" (rt "Ref") (rt "Ref"));
                    L (strf "%s(a, h, q, num)" m);
                    L "i = 0";
                    B ("while i < len(q) and num.v > 0:", [ L "q[i]()"; L "i += 1" ]);
                    L (strf "return %s(h.v)" (rt "hash_final")) ]) ])))

(* -- expressions ------------------------------------------------------------------------------ *)


let assign_text env n t e ~note =
  let s = t in
  if note && (Hashtbl.mem named s || String.contains s '|' || has_union s || (String.contains s '[' && not (String.starts_with ~prefix:"tuple" s))) then
    (* (at every assignment: Out leaves it at the first of the function's text) *)
    (ignore env; strf "%s: %s = %s" n s e)
  else strf "%s = %s" n e

let none = atom "None"

(* Where a value goes *)
type dest =
  | Ret                                    (* the function's result *)
  | Done                                   (* the end of a function that returns nothing *)
  | Drop
  | Set of string * string * bool ref      (* a variable of this type; is it still to be annotated? *)
  | Leaf of (pe -> block)                  (* what a loop written in a function's place does with what that gives *)

(* The value of a type as one that says no more than the type: a function of it that gives it back *)
let whole_of text = registered ("whole " ^ text) "whole" (fun n -> [ B (strf "def %s(x: %s) -> %s:" n text text, [ L "return x" ]) ])

(* What is stored in a field or a ref, where its type is a union: Snakehead takes the place to hold the one member that it
   was just given, whatever the functions called since have stored there, and mypy does. [t]: the type, or "" *)
let stored t (v : pe) =
  let is_call =
    let stop = match String.index_opt v.t '(' with Some i -> i | None -> 0 in
    let start = match String.rindex_from_opt v.t (max 0 (stop - 1)) '.' with Some i -> i + 1 | None -> 0 in
    v.p = 14 && stop > 0 && start < stop && v.t.[start] >= 'a' && v.t.[start] <= 'z' in
  if t = "" || is_call then v.t else strf "%s(%s)" (whole_of t) v.t
let stored_type (v : expression) = let t = ty v.exp_type in if tvars v.exp_type [] = [] && has_union t then t else ""

let finish env d (v : pe) : block = match d with
  | Set (n, t, _) when String.contains n '.' -> [ L (strf "%s = %s" n (stored t v)) ]
  | Ret -> [ L (if v.t = "None" then "return None" else "return " ^ v.t) ]
  | Done -> (if v.k = Eff then [ L v.t ] else []) @ (if env.tail <> None then [ L "return" ] else [])
  | Drop -> if v.k = Eff then [ L v.t ] else []
  | Set (n, "", _) when v.t = n -> []
  | Set (n, t, note) -> [ L (assign_text env n t v.t ~note:!note) ]
  | Leaf f -> f v

let spill env hint t (v : pe) : env * block * pe =
  let n = fresh_temp env hint (ty t) in
  (enter env n, [ L (assign_text env n (ty t) v.t ~note:true) ], atom n)

(* Values in the order OCaml works them out, each with its place in the Python, which goes from left to right:
   what would come too late is kept in a variable. *)
let arrange env (items : (int * block * pe * T.type_expr) list) : block * pe list =
  let rec go env = function
    | [] -> ([], [])
    | (at, pre, v, t) :: later ->
      let late = List.exists (fun (at', pre', v', _) ->
          (not (nothing pre') && v.k <> Const) || (at' < at && (match v.k, v'.k with Const, _ | _, Const -> false | Read, Read -> false | _ -> true))) later in
      if late then
        let env, keep, v = spill env "t" t v in
        let rest, vs = go env later in
        (pre @ keep @ rest, (at, v) :: vs)
      else let rest, vs = go env later in (pre @ rest, (at, v) :: vs) in
  let pre, vs = go env items in
  (pre, List.map snd (List.sort (fun (a, _) (b, _) -> compare a b) vs))

let is_const_ctor (c : T.constructor_description) = c.cstr_arity = 0

let const_expr loc = function
  | Asttypes.Const_int n -> if n < 0 then { t = string_of_int n; p = 12; k = Const } else atom (string_of_int n)
  | Const_char c -> atom (char_code c)
  | Const_string (s, _, _) -> atom (bytes_literal s)
  | Const_float s -> 
    let s = String.concat "" (String.split_on_char '_' s) in
    if String.contains s 'x' || String.contains s 'X' then
      let f = float_of_string s in
      let s = Printf.sprintf "%.17g" f in
      let s = List.find (fun s -> float_of_string s = f) [ Printf.sprintf "%.15g" f; Printf.sprintf "%.16g" f; s ] in
      atom (if String.contains s '.' || String.contains s 'e' then s else s ^ ".0")
    else atom (if String.ends_with ~suffix:"." s then s ^ "0" else s)
  | Const_int32 n when n >= 0l -> atom (Int32.to_string n)
  | Const_int32 n -> { t = Int32.to_string n; p = 12; k = Const }
  | Const_int64 n when n < 0L -> { t = Int64.to_string n; p = 12; k = Const }
  | Const_int64 n -> atom (Int64.to_string n)
  | _ -> unsupported loc "a constant of this type"

(* Can Python write it as a float literal? nan and infinity are names there, not literals *)
let py_float_literal s =
  let n = String.length s and i = ref 0 and ok = ref true and digits = ref false in
  if n > 0 && s.[0] = '-' then incr i;
  while !i < n && s.[!i] >= '0' && s.[!i] <= '9' do digits := true; incr i done;
  if !i < n && s.[!i] = '.' then begin
    incr i;
    while !i < n && s.[!i] >= '0' && s.[!i] <= '9' do digits := true; incr i done
  end;
  if not !digits then ok := false;
  if !i < n && (s.[!i] = 'e' || s.[!i] = 'E') then begin
    incr i;
    if !i < n && (s.[!i] = '+' || s.[!i] = '-') then incr i;
    let d = ref false in
    while !i < n && s.[!i] >= '0' && s.[!i] <= '9' do d := true; incr i done;
    if not !d then ok := false
  end;
  !ok && !i = n

(* The class of a constructor: its name, qualified, and its singleton's *)
let ctor_ref loc (c : T.constructor_description) =
  match c.cstr_tag with
  | Cstr_extension (p, _) ->
    (match flat p with
     | [ n ] when Hashtbl.mem !out_mod.exns n -> ((fst (Hashtbl.find !out_mod.exns n)).cls, None)
     | m :: (_ :: _ as l) when Hashtbl.mem units m -> let n = List.nth l (List.length l - 1) in (qualify (load m) (fst (Hashtbl.find (load m).exns n)).cls, None)
     | l ->
       (match List.nth l (List.length l - 1) with
        | n when Hashtbl.mem local_exns n -> (Hashtbl.find local_exns n, None)
        | "Not_found" -> (rt "NotFound", None) | "Failure" -> (rt "Failure", None) | "Invalid_argument" -> (rt "InvalidArgument", None)
        | "Exit" -> (rt "Exit", None) | "Division_by_zero" -> ("ZeroDivisionError", None) | "End_of_file" -> ("EOFError", None)
        | "Empty" -> (rt "Empty", None)
        | "Sys_error" -> (rt "SysError", None)
        | n -> unsupported loc "the exception %s" n))
  | _ ->
    match desc c.cstr_res with
    | T.Tconstr (p, _, _) ->
      (match type_of_path p with
       | User (m, _, { kind = Union cs; _ }) -> let k = List.assoc c.cstr_name cs in (qualify m k.cls, Option.map (qualify m) k.singleton)
       | User (m, _, { kind = Enum (e, cs); _ }) -> let n = qualify m e ^ "." ^ List.assoc c.cstr_name cs in (n, Some n)
       | Other ("result" | "Stdlib.result") -> (rt (if c.cstr_name = "Ok" then "Ok" else "Error"), None)
       | Other ("either" | "Stdlib.Either.t") -> (rt (if c.cstr_name = "Left" then "Left" else "Right"), None)
       | _ -> unsupported loc "the constructor %s" c.cstr_name)
    | _ -> unsupported loc "the constructor %s" c.cstr_name

let record_of loc t = match desc t with
  | T.Tconstr (p, _, _) ->
    (match fst (head t) with
     (* a record of the library: its Python class is the runtime's *)
     | "Stdlib.Lexing.position" | "Lexing.position" ->
       (rt "Position", List.map (fun n -> (n, python_name n)) [ "pos_fname"; "pos_lnum"; "pos_bol"; "pos_cnum" ])
     | "ref" | "Stdlib.ref" -> (rt "Ref", [ ("contents", "v") ])
     | _ ->
       (match type_of_path p with User (m, _, { kind = Record (c, ls); _ }) -> (qualify m c, ls) | _ -> unsupported loc "a record of another kind"))
  | _ -> unsupported loc "a record of another kind"

let field_name _loc (l : T.label_description) = if l.lbl_name = "contents" && List.mem (fst (head l.lbl_res)) [ "ref"; "Stdlib.ref" ] then "v" else field l.lbl_name

let is_ref_type t = List.mem (fst (head t)) [ "ref"; "Stdlib.ref" ]

(* Would the type that Python sees of [e] be a part of its type here? *)
let rec narrow e =
  let rec several t = match desc t with
    | T.Tvariant row -> List.length (T.row_fields row) > 1
    | _ when functor_type t <> None -> let t, home = Option.get (functor_type t) in within home (fun () -> several t)
    | T.Tconstr (p, _, _) -> (match type_of_path p with User (_, _, { kind = Union (_ :: _ :: _); _ }) -> true | Other ("option" | "list" | "exn") -> true | _ -> false)
    | _ -> false in
  match e.exp_desc with
  | Texp_construct (_, { cstr_name = "()" | "true" | "false"; _ }, _) -> false
  | Texp_construct _ | Texp_variant _ -> several e.exp_type
  | Texp_tuple l -> List.exists narrow l
  (* (a variable may hold what it was just given, or tested to be: one constructor) *)
  | Texp_ident (Path.Pident _, _, _) | Texp_field ({ exp_desc = Texp_ident _; _ }, _, _) -> several e.exp_type
  | Texp_ifthenelse (_, a, b) -> narrow a || Option.fold ~none:false ~some:narrow b
  | Texp_let (_, _, b) | Texp_sequence (_, b) | Texp_open (_, b) -> narrow b
  | Texp_match (_, cs, _, _) -> List.exists (fun c -> narrow c.c_rhs) cs
  | _ -> false

(* The items of a list written out *)
let rec items e = match e.exp_desc with
  | Texp_construct (_, { cstr_name = "[]"; _ }, []) -> Some []
  | Texp_construct (_, { cstr_name = "::"; _ }, [ a; l ]) -> Option.map (fun l -> a :: l) (items l)
  | _ -> None

(* A function's expression, over the parameters of these types *)
let make_function loc env params res body =
  let ids = List.mapi (fun i (l, t) -> let name = if List.length params = 1 then "x" else String.make 1 (Char.chr (97 + i)) in (l, t, Ident.create_local name)) params in
  let ident (_, t, id) =
    { exp_desc = Texp_ident (Path.Pident id, Location.mknoloc (Longident.Lident (Ident.name id)),
                             { T.val_type = t; val_kind = Types.Val_reg; val_loc = loc; val_attributes = []; val_uid = Uid.internal_not_actually_unique });
      exp_loc = loc; exp_extra = []; exp_type = t; exp_env = env; exp_attributes = [] } in
  let param (l, t, id) =
    { fp_arg_label = l; fp_param = id; fp_partial = Total; fp_newtypes = []; fp_loc = loc;
      fp_kind = Tparam_pat { pat_desc = Tpat_var (id, Location.mknoloc (Ident.name id), Uid.internal_not_actually_unique); pat_loc = loc; pat_extra = []; pat_type = t; pat_env = env; pat_attributes = [] } } in
  let b = { (body (List.map ident ids)) with exp_type = res } in
  { b with exp_desc = Texp_function (List.map param ids, Tfunction_body b);
           exp_type = List.fold_right (fun (l, t) r -> Btype.newgenty (T.Tarrow (l, t, r, T.commu_ok))) params res }

let inlined = [ "List.mem"; "List.memq"; "List.assoc_opt"; "List.assq_opt"; "List.assoc"; "List.assq"; "List.mem_assoc"; "List.mem_assq";
                "List.remove_assoc"; "Array.mem" ]
let std_defined n =
  not (List.mem n inlined) &&
  let n = match n with "@" -> "append" | "**" -> "power" | n -> n in
  let py = String.lowercase_ascii (String.map (fun c -> if c = '.' then '_' else c) n) in
  (* (a generic one says no types as a value: a function with them calls it) *)
  Hashtbl.mem rt_defs py && not (Hashtbl.mem rt_generic py)

(* an operator, or a function of functions (whose arguments come in another order), as a value *)
let eta e = match std_ident e with
  | Some n when is_arrow e.exp_type ->
    let ps, res = signature e.exp_type in
    if std_defined n && not (List.exists (fun p -> is_arrow p.pty) ps) && not (List.exists (fun p -> p.unit) ps) then e
    else make_function e.exp_loc e.exp_env (List.map (fun p -> (p.lbl, p.pty)) ps) res (fun l ->
        { e with exp_desc = Texp_apply (e, List.map2 (fun p a -> (p.lbl, Some a)) ps l) })
  | _ -> e

(* A function of a module a functor made (S.add, M.find), where a value is wanted *)
let eta_functor e =
  let ps, res = signature e.exp_type in
  make_function e.exp_loc e.exp_env (List.map (fun p -> (p.lbl, p.pty)) ps) res (fun l ->
      { e with exp_desc = Texp_apply (e, List.map2 (fun p a -> (p.lbl, Some a)) ps l) })

(* whether [g] is a function of the library's of [n] parameters or more, none a format *)
let of_library g n = std_ident g <> None && not (List.mem (std_ident g) [ Some "@@"; Some "|>" ]) &&
                     (let ps, _ = signature (match g.exp_desc with Texp_ident (_, _, vd) -> vd.val_type | _ -> g.exp_type) in List.length ps >= n && not (List.exists (fun p -> p.fmt) ps))

(* ... or one of the translated modules', all of whose parameters are its own (not [staged], below) *)
let is_staged : (expression -> bool) ref = ref (fun _ -> true)
let of_module g n = match g.exp_desc with
  | Texp_ident (_, _, vd) when std_ident g = None && not (!is_staged g) ->
    let ps, _ = signature vd.val_type in List.length ps >= n && not (List.exists (fun p -> p.fmt) ps)
  | _ -> false

(* [f @@ x] and [x |> f] as plain calls *)
let rec plain_call e = match e.exp_desc with
  (* (the type checker has made x |> List.filter p this) *)
  | Texp_apply (f, more) when full more && (match f.exp_desc with Texp_apply (g, args) -> args <> [] && full args && (let n = List.length args + List.length more in of_library g n || of_module g n) | _ -> false) ->
    (match f.exp_desc with Texp_apply (g, args) -> plain_call { e with exp_desc = Texp_apply (g, args @ more) } | _ -> e)
  | Texp_apply (op, [ (_, Some a); (_, Some b) ]) when List.mem (std_ident op) [ Some "@@"; Some "|>" ] ->
    let f, x = if std_ident op = Some "@@" then (a, b) else (b, a) in
    let f = plain_call f in
    (match f.exp_desc with
     | Texp_apply (g, args) when full args -> { e with exp_desc = Texp_apply (g, args @ [ (Nolabel, Some x) ]) }
     | _ -> { e with exp_desc = Texp_apply (f, [ (Nolabel, Some x) ]) })
  | Texp_ident _ -> eta e
  | Texp_apply (f, args) when full args && std_ident f = Some "Printf.sprintf" && is_arrow e.exp_type ->
    let ps, res = signature e.exp_type in
    make_function e.exp_loc e.exp_env (List.map (fun p -> (p.lbl, p.pty)) ps) res (fun l -> { e with exp_desc = Texp_apply (f, args @ List.map (fun a -> (Asttypes.Nolabel, Some a)) l) })
  | _ -> e

(* the value None, as an argument a call leaves out gives it *)
let is_none e = match (plain_call e).exp_desc with Texp_construct (_, { cstr_name = "None"; _ }, _) -> true | _ -> false

(* A function given where the callee's type has a variable that is unit here (Hashtbl.iter (fun k () -> ..)):
   the callee does not know it for a unit and gives a value, so the parameter stays, as a bool *)
let keep_units callee args =
  let rec held declared t = match desc declared, desc t with
    | T.Tarrow (_, a, r, _), T.Tarrow (l, b, r', c) ->
      let here = is_unit b && (match desc a with T.Tvar _ | Tunivar _ -> true | _ -> false) in
      let more, rest = held r r' in
      (here :: more, if here || List.mem true more then Btype.newgenty (T.Tarrow (l, (if here then Predef.type_bool else b), rest, c)) else t)
    | _ -> ([], t) in
  let params, _ = signature callee in
  List.mapi (fun i (l, a) -> match a, List.nth_opt params i with
      | Some a, Some p when is_arrow p.pty && is_arrow a.exp_type ->
        (match a.exp_desc, signature p.pty with
         | Texp_function (fps, _), (asked, r) when List.length fps > List.length asked && (match desc r with T.Tvar _ -> true | _ -> false) ->
           unsupported a.exp_loc "a function whose result is a function, given where any type may be"
         | Texp_ident _, (asked, r) when List.length (fst (signature a.exp_type)) > List.length asked && (match desc r with T.Tvar _ -> true | _ -> false) ->
           unsupported a.exp_loc "a function whose result is a function, given where any type may be"
         | _ -> ());
        let marks, t = held p.pty a.exp_type in
        if not (List.mem true marks) then (l, Some a)
        else (match a.exp_desc with
            | Texp_function (fps, body) when List.length fps >= List.length marks ->
              let fps = List.mapi (fun k f -> match List.nth_opt marks k, f.fp_kind with
                  | Some true, Tparam_pat q -> { f with fp_kind = Tparam_pat { q with pat_desc = Tpat_any; pat_type = Predef.type_bool } }
                  | _ -> f) fps in
              (l, Some { a with exp_desc = Texp_function (fps, body); exp_type = t })
            | _ ->
              (* not a function literal: a wrapper that takes the unit the callee gives, and drops it *)
              let ps, res = signature a.exp_type in
              if List.length ps <> List.length marks then unsupported a.exp_loc "a function of a unit, given where any type may be"
              else
                let f = make_function a.exp_loc a.exp_env
                    (List.map2 (fun p m -> (p.lbl, if m then Predef.type_bool else p.pty)) ps marks) res
                    (fun l ->
                       (* (every argument is given: a unit one is dropped where the call is written) *)
                       List.map2 (fun p x -> (p.lbl, Some x)) ps l
                       |> fun args -> { a with exp_desc = Texp_apply (a, args) }) in
                (l, Some f))
      | _ -> (l, a)) args

let scheme f = match f.exp_desc with Texp_ident (_, _, vd) -> vd.val_type | _ -> f.exp_type

(* A call of the library beside the program: its Python is a runtime function, which does not keep an
   optional argument's place (a function of the program does) *)
let library_call f = match f.exp_desc with
  | Texp_ident (p, _, _) ->
    let rec first = function
      | Path.Pident i -> Ident.name i
      | Path.Pdot (q, _) | Path.Papply (q, _) | Path.Pextra_ty (q, _) -> first q in
    List.mem (first p) [ "Stdlib"; "Lexing"; "Unix" ]
  | _ -> false

(* The parameters and arguments of a call, less a library function's optional arguments that the call leaves
   out (Lexing.from_string "" is from_string ?with_positions:None ""): the typed tree may leave one out of
   the arguments, or give it as None. The runtime's function has no such parameter. *)
let library_params f args =
  let ps, _ = signature (scheme f) in
  if not (library_call f) then (ps, args)
  else begin
    let ps = let rec go ps args = match ps, args with
        | p :: ps, (l, _) :: args when l = p.lbl -> p :: go ps args
        | { lbl = Asttypes.Optional _; _ } :: ps, _ -> go ps args
        | ps, _ -> ps in
      go ps args in
    let left_out i = full args && (match List.nth_opt ps i, List.nth_opt args i with
        | Some { lbl = Asttypes.Optional _; _ }, Some (_, Some a) -> is_none a
        | _ -> false) in
    (List.filteri (fun i _ -> not (left_out i)) ps, List.filteri (fun i _ -> not (left_out i)) args)
  end

let line_of (l : Location.t) = l.loc_start.pos_lnum

type fpar = { pat : pattern option; id : Ident.t; default : expression option }
type fbody = Expr of expression | Cases of value case list * partial

let rec peel e : fpar list * fbody = match e.exp_desc with
  | Texp_function (ps, body) ->
    let ps = List.map (fun p -> match p.fp_kind with
        | Tparam_pat pat -> { pat = Some pat; id = p.fp_param; default = None }
        | Tparam_optional_default (pat, d) -> { pat = Some pat; id = p.fp_param; default = Some d }) ps in
    (match body with
     | Tfunction_body b -> let more, b' = peel b in (ps @ more, b')
     | Tfunction_cases c -> (ps @ [ { pat = None; id = c.param; default = None } ], Cases (c.cases, c.partial)))
  | _ -> ([], Expr e)

let rec is_never e = match (plain_call e).exp_desc with
  (* (what is done with the text raises) *)
  | Texp_apply (f, (_, Some k) :: (_, Some fmt) :: _) when std_ident f = Some "Printf.ksprintf" && (format_text fmt = None || not (is_arrow e.exp_type)) ->
    (match peel k with [ { pat = Some _; _ } ], Expr body -> is_never body | _ -> List.mem (std_ident k) [ Some "failwith"; Some "invalid_arg" ])
  | Texp_apply (f, args) -> List.mem (std_ident f) [ Some "raise"; Some "raise_notrace"; Some "failwith"; Some "invalid_arg"; Some "exit" ]
                            || (full args && std_ident f = None && never (scheme f))
  | Texp_assert ({ exp_desc = Texp_construct (_, { cstr_name = "false"; _ }, _); _ }, _) -> true
  | _ -> false

(* A function that does something between its parameters and the function it gives (let save () = let was = !x in
   fun () -> x := was) is one of its own parameters alone, whose result is a function: how many they are *)
let staged_function ?(calls = fun _ -> false) e =
  (* (if !on then report x else fun _ -> false. One whose result is of a type that only the result has is no value of a type that
     Python's Callable says: it is taken as one that is given all at once, which all of them are) *)
  let rec does e = match e.exp_desc with
    | Texp_let _ | Texp_sequence _ | Texp_letmodule _ | Texp_letexception _ -> true
    | (Texp_ifthenelse _ | Texp_match _ | Texp_try _) when tvars e.exp_type [] <> [] -> false
    | Texp_ifthenelse (_, a, b) -> does a || Option.fold ~none:false ~some:does b
    | Texp_match (_, cs, _, _) -> List.exists (fun c -> does c.c_rhs) cs
    | Texp_try (b, cs, _) -> does b || List.exists (fun c -> does c.c_rhs) cs
    | Texp_apply (g, _) -> calls g   (* (of another such function, [calls]: let f x = g x) *)
    | Texp_open (_, b) -> does b
    | _ -> false in
  match peel e with
  | (_ :: _ as ps), Expr b when is_arrow b.exp_type && does b -> Some (List.length ps)
  | ps, Cases (c :: _ as cs, _) when is_arrow c.c_rhs.exp_type && tvars c.c_rhs.exp_type [] = [] && List.exists (fun c -> does c.c_rhs) cs -> Some (List.length ps)
  | _ -> None

(* those of a module, by the idents and by the names of its values; 0: a function that is none. It is what a function is as
   the source has it that counts: what was a [let] in it may be written where it is used by the time it is translated *)
let staged_of_module : (string, (string, int) Hashtbl.t) Hashtbl.t = Hashtbl.create 64
let calls_staged t g = match g.exp_desc with
  | Texp_ident (Path.Pident i, _, _) -> (match Hashtbl.find_opt t (Ident.unique_name i) with Some n -> n > 0 | None -> false)
  | Texp_ident _ -> !is_staged g
  | _ -> false
let note_staged t vb = match vb.vb_pat.pat_desc with
  | Tpat_var (id, _, _) when not (Hashtbl.mem t (Ident.unique_name id)) ->
    Hashtbl.replace t (Ident.unique_name id) (Option.value (staged_function ~calls:(calls_staged t) vb.vb_expr) ~default:0)
  | _ -> ()
let staged_in m = match Hashtbl.find_opt staged_of_module m.mname with
  | Some t -> t
  | None ->
    let t = Hashtbl.create 8 in
    let it = { Tast_iterator.default_iterator with value_binding = (fun self vb ->
        note_staged t vb;
        (match vb.vb_pat.pat_desc, staged_function ~calls:(calls_staged t) vb.vb_expr with
         | Tpat_var (id, _, _), Some n -> Option.iter (fun py -> Hashtbl.replace t ("." ^ py) n) (Hashtbl.find_opt m.stamps (Ident.unique_name id))
         | _ -> ());
        Tast_iterator.default_iterator.value_binding self vb) } in
    it.structure it m.str;
    Hashtbl.replace staged_of_module m.mname t;
    t
(* the functions made since, copies of others *)
let staged_too m (str : structure) =
  let t = staged_in m in
  let it = { Tast_iterator.default_iterator with value_binding = (fun self vb -> note_staged t vb; Tast_iterator.default_iterator.value_binding self vb) } in
  it.structure it str
let staged_ident i = match Hashtbl.find_opt (staged_in !out_mod) (Ident.unique_name i) with Some 0 | None -> None | n -> n
let staged_binding vb = match vb.vb_pat.pat_desc with Tpat_var (id, _, _) -> staged_ident id | _ -> None
let staged f = match f.exp_desc with
  | Texp_ident (Path.Pident i, _, _) when Hashtbl.mem (staged_in !out_mod) (Ident.unique_name i) -> staged_ident i
  | Texp_ident (p, _, _) ->
    let of_value = function Some (m, py) -> Hashtbl.find_opt (staged_in m) ("." ^ py) | None -> None in
    (match vflat p with
     | "Stdlib" :: _ | [ _ ] -> None
     | l when value_of !out_mod (String.concat "." l) <> None -> of_value (value_of !out_mod (String.concat "." l))
     | m :: (_ :: _ as l) when Hashtbl.mem units m -> of_value (value_of (load m) (String.concat "." l))
     | _ -> None)
  | _ -> None
let () = is_staged := fun g -> staged g <> None

(* -- calls written as loops -- *)

(* A function of these that gets a function written there, one by name, or some of a function's arguments (List.iter (walk env) l),
   is written out as the loop that it is, with that function's body in it: no function object is made, what the body writes to
   is a variable of the function around it, and every call in it is one that Python and Snakehead see. How many parameters
   the function has, where it stands, and of how many arguments. *)
let as_loops = [ ("List.iter", (1, 0, 2)); ("List.iteri", (2, 0, 2)); ("List.exists", (1, 0, 2)); ("List.for_all", (1, 0, 2)); ("List.map", (1, 0, 2)); ("List.mapi", (2, 0, 2));
                 ("List.filter", (1, 0, 2)); ("List.filteri", (2, 0, 2)); ("List.filter_map", (1, 0, 2)); ("List.concat_map", (1, 0, 2)); ("List.fold_left", (2, 0, 3)); ("List.find_opt", (1, 0, 2));
                 ("List.find_map", (1, 0, 2)); ("List.find_index", (1, 0, 2)); ("List.partition", (1, 0, 2)); ("List.init", (1, 1, 2));
                 ("List.iter2", (2, 0, 3)); ("List.map2", (2, 0, 3)); ("Hashtbl.iter", (2, 0, 2)); ("Hashtbl.fold", (3, 0, 3));
                 ("Option.iter", (1, 0, 2)); ("Option.map", (1, 0, 2)); ("Option.bind", (1, 1, 2)) ]

(* What is the same at each turn, and costs nothing to ask for again *)
let stays a = match a.exp_desc with
  | Texp_ident _ | Texp_constant _ | Texp_construct (_, _, []) -> true
  | _ -> false

(* Some of the arguments of a function by name ([missing]: what it is still to be given) *)
let some_given g = match g.exp_desc with
  | Texp_apply (({ exp_desc = Texp_ident _; _ } as f), args) when is_arrow g.exp_type && staged f = None ->
    let ps, res = signature f.exp_type in
    let more = List.length ps - List.length args in
    if more < 0 || is_arrow res || List.exists (fun p -> p.fmt) ps then None
    else
      let args = args @ List.init more (fun _ -> (Asttypes.Nolabel, None)) in
      let missing = List.filter_map (fun (p, (_, a)) -> if a = None then Some p else None) (List.combine ps args) in
      if missing = [] then None else Some (f, ps, res, args, missing)
  | _ -> None

(* (not in a case's condition, where there is no place for a statement) *)
let opening = ref true

(* The function of such a call: its parameters and its body *)
let rec opened e = match e.exp_desc with
  | Texp_apply (f, args) when full args ->
    (match Option.bind (std_ident f) (fun n -> Option.map (fun x -> (n, x)) (List.assoc_opt n as_loops)) with
     | Some (n, (count, at, all)) when List.length args = all ->
       let g = plain_call (List.nth (the args) at) in
       let ps, res = signature g.exp_type in
       let of_table = String.starts_with ~prefix:"Hashtbl." n in
       (* (a table of units: its values are no parameter) *)
       let plain = List.length ps = count && not (is_arrow res)
                   && List.for_all Fun.id (List.mapi (fun i p -> p.lbl = Asttypes.Nolabel && not p.fmt && (not p.unit || of_table && i = 1 && (match g.exp_desc with Texp_function _ -> true | _ -> false))) ps) in
       let g = match g.exp_desc with
         | Texp_ident _ when plain && staged g = None ->
           make_function g.exp_loc g.exp_env (List.map (fun p -> (p.lbl, p.pty)) ps) res (fun l -> { g with exp_desc = Texp_apply (g, List.map (fun a -> (Asttypes.Nolabel, Some a)) l) })
         | Texp_apply _ when plain ->
           (match some_given g with
            | Some (f, all, res, args, missing) when List.length missing = count && List.for_all (fun p -> p.lbl = Asttypes.Nolabel) missing && List.for_all stays (the args) ->
              make_function g.exp_loc g.exp_env (List.map (fun p -> (p.lbl, p.pty)) missing) res (fun l ->
                  let l = ref l in
                  let args = List.map2 (fun p (_, a) -> (p.lbl, Some (match a with Some a -> a | None -> let x = List.hd !l in l := List.tl !l; x))) all args in
                  { g with exp_desc = Texp_apply (f, args) })
            | _ -> g)
         | _ -> g in
       (match g.exp_desc, peel g with
        | Texp_function _, (fps, body) when plain && List.length fps = count && List.for_all (fun f -> f.default = None) fps && staged_function g = None
                                              && (not of_table || match (List.nth fps 1).pat with Some q -> not (is_unit q.pat_type) || var_of q = None | None -> true) ->
          let bound = List.map (fun f -> f.id) fps @ List.concat_map (fun f -> Option.fold ~none:[] ~some:pat_bound_idents f.pat) fps in
          let keeps = keeps_bound ~at_once:(fun e -> opened (plain_call e) <> None || match e.exp_desc with Texp_apply (f, args) -> full args && runs_at_once f && not (is_arrow e.exp_type) | _ -> false) ~named:false in
          let kept = match body with Expr b -> keeps bound b | Cases (cs, _) -> List.exists (fun c -> keeps (bound @ pat_bound_idents c.c_lhs) c.c_rhs || Option.fold ~none:false ~some:(keeps (bound @ pat_bound_idents c.c_lhs)) c.c_guard) cs in
          if kept then None else Some (n, g, fps, body, List.filteri (fun i _ -> i <> at) (the args))
        | _ -> None)
     | _ -> None)
  | _ -> None
let () = is_opened := fun e -> !opening && opened (plain_call e) <> None

(* What is between the parentheses of a call of [f] that is all of a text, apart at its commas *)
let call_parts f s =
  let p = f ^ "(" in
  let k = String.length p and n = String.length s in
  if not (String.starts_with ~prefix:p s && s.[n - 1] = ')') then None
  else begin
    let parts = ref [] and from = ref k and depth = ref 0 and quote = ref '\000' and i = ref k and ok = ref true in
    while !ok && !i < n - 1 do
      let c = s.[!i] in
      (if !quote <> '\000' then (if c = '\\' then incr i else if c = !quote then quote := '\000')
       else match c with
         | '"' | '\'' -> quote := c
         | '(' | '[' | '{' -> incr depth
         | ')' | ']' | '}' -> decr depth; if !depth < 0 then ok := false
         | ',' when !depth = 0 -> parts := String.sub s !from (!i - !from) :: !parts; from := !i + 1
         | _ -> ());
      incr i
    done;
    if !ok && !depth = 0 && !quote = '\000' then Some (List.rev_map String.trim (String.sub s !from (n - 1 - !from) :: !parts)) else None
  end

(* the type of what a function gives after [n] parameters *)
let rec after n t = if n = 0 then t else match desc t with T.Tarrow (_, _, r, _) -> after (n - 1) r | _ -> t
let first_params n t = List.filteri (fun i _ -> i < n) (fst (signature t))
(* (the function itself is asked for, for a call of its own parameters) *)
let raw_staged = ref false

let rec stmt env d e : block =
  let e = plain_call e in
  At (line_of e.exp_loc) :: stmt_ env d e

and stmt_ env d e : block = match e.exp_desc with
  | Texp_let (r, vbs, body) -> let env, b = bindings env r vbs body in b @ stmt env d body
  | Texp_letexception (c, body) ->
    incr local_exn_count;
    let n = strf "%s_%d" (class_name c.ext_name.txt) !local_exn_count in
    Hashtbl.replace local_exns c.ext_name.txt n;
    let ps = List.mapi (fun i _ -> strf "a%d" i) (tuple_args c.ext_type.ext_args) in
    let decl = if ps = [] then [ L "pass" ] else
        [ B (strf "def __init__(self, %s) -> None:" (String.concat ", " ps),
             L "super().__init__()" :: List.map (fun p -> L (strf "self.%s = %s" p p)) ps) ] in
    B (strf "class %s(Exception):" n, decl) :: stmt env d body
  | Texp_open (_, b) -> stmt env d b
  | Texp_sequence (a, b) -> stmt { env with tail = None } Drop a @ stmt env d b
  | Texp_ifthenelse (c, a, b) ->
    let pre, c = value { env with tail = None } c in
    (match b with
     (* (a function written where it is called with a constant: names = [], of []) *)
     | _ when c.t = "True" -> pre @ stmt env d a
     | Some b when c.t = "False" -> pre @ stmt env d b
     | _ ->
       let a' = stmt env d a in
       let b' = match b with Some b -> stmt env d b | None -> finish env d none in
       (match d, a', b' with
        | Set (n, t, _), _, _ when simple_ternary a' b' -> ignore t;
          let rhs l = let l = strip_line l in match String.index_opt l '=' with Some i -> String.sub l (i + 2) (String.length l - i - 2) | None -> l in
          let is_assign l = String.starts_with ~prefix:(n ^ " = ") (strip_line l) || String.starts_with ~prefix:(n ^ ": ") (strip_line l) in
          if is_assign a' && is_assign b' && String.length (strip_line a') + String.length (strip_line b') < 90 then
            let prefix = let l = strip_line a' in String.sub l 0 (String.index l '=') in
            pre @ [ L (strf "%s= %s if %s else %s" prefix (let a = rhs a' in if has_sub a " if " || has_sub a "lambda" then "(" ^ a ^ ")" else a) (paren 2 c) (rhs b')) ]
          else pre @ if_ c a' b'
        | _ -> pre @ if_ c a' b'))
  | Texp_match (s, cs, [], partial) -> match_ env d e.exp_loc s cs partial
  | Texp_try (b, cs, []) -> try_ env d b cs
  | Texp_while (c, b) ->
    let env' = { env with tail = None } in
    let pre, c' = value env' c in
    let body = loop_body env' [] b in
    (if nothing pre then [ B ("while " ^ c'.t ^ ":", body) ]
     else [ B ("while True:", pre @ if_ c' [] [ L "break" ] @ body) ]) @ finish env d none
  | Texp_for (id, _, a, b, dir, body) ->
    let env' = { env with tail = None } in
    let pre, vs = (let pa, a' = value env' a in let pb, b' = value env' b in (pa @ pb, (a', b'))) in
    let a', b' = vs in
    let plus v d = match int_of_string_opt v.t with
      | Some n -> atom (string_of_int (n + d))
      | None ->
        let suffix = if d > 0 then " - 1" else " + 1" in
        if v.p = 10 && String.ends_with ~suffix v.t then { v with t = String.sub v.t 0 (String.length v.t - 4) } else binary (if d > 0 then "+" else "-") 10 v (atom "1") in
    let env'', n = if String.starts_with ~prefix:"_" (Ident.name id) then (env', "_") else bind env' id "int" in
    let range = match dir with
      | Upto -> if a'.t = "0" then call "range" [ plus b' 1 ] else call "range" [ a'; plus b' 1 ]
      | Downto -> call "range" [ a'; plus b' (-1); atom "-1" ] in
    pre @ [ B (strf "for %s in %s:" n range.t, loop_body env'' [ id ] body) ] @ finish env d none
  | Texp_apply (f, [ (_, Some last); (_, Some body) ]) when std_ident f = Some "Fun.protect" ->
    let env' = { env with tail = None } in
    let run d f = match peel f with
      | [ _ ], Expr b -> stmt env' d b
      | _ -> let pre, f = value env' f in pre @ finish env' d (call (paren 14 f) []) in
    let b = run (if d = Done then Drop else d) body in
    [ B ("try:", b); B ("finally:", run Drop last) ] @ leave env d b
  | Texp_apply (f, args) when is_never e && std_ident f = Some "Printf.ksprintf" -> fst (apply env f args)
  | Texp_apply (f, args) when is_never e -> never_call env f args
  | Texp_assert (c, _) when is_never e -> ignore c; [ L ("raise " ^ rt "Unreachable" ^ "()") ]
  | Texp_apply _ when !opening && env.f.parent <> None && (match d with Drop | Done -> is_unit e.exp_type | Ret -> true | Set (n, t, _) -> t <> "" && not (String.contains n '.') | Leaf _ -> false)
                      && opened e <> None -> loop_of { env with tail = None } d (Option.get (opened e)) e @ (if d = Done then finish env d none else [])
  | Texp_apply (f, args) when full args && (match std_ident f, d with Some ("&&" | "||"), Ret -> true | _ -> false) ->
    (* the right side on lines of its own where it needs them, or is a call to the loop's head *)
    let a, b = (match the args with [ a; b ] -> (a, b) | _ -> assert false) in
    let loops = match env.tail with Some t -> calls_self t b | None -> false in
    if simple b && not loops then default env d e
    else
      let pre, a' = value { env with tail = None } a in
      if std_ident f = Some "&&" then pre @ if_ a' [] [ L "return False" ] @ stmt env d b
      else pre @ if_ a' [ L "return True" ] [] @ stmt env d b
  | Texp_apply ({ exp_desc = Texp_ident (Path.Pident i, _, _); _ }, args) when (match env.tail with Some t -> t.self = Ident.unique_name i && full args && (d = Ret || d = Done) | None -> false) ->
    let t = Option.get env.tail in
    let env' = { env with tail = None } in
    let ps, _ = signature (scheme (match e.exp_desc with Texp_apply (f, _) -> f | _ -> assert false)) in
    let given = List.filteri (fun k _ -> not (List.nth ps k).unit) (the args) in
    let pre, vs = arguments env' (List.map (fun a -> (a, false)) given) in
    t.used_ := true;
    let moved = List.filter (fun (n, v) -> n <> v.t) (List.combine t.names vs) in
    (* (None and [] on lines of their own, after the others: in a tuple they have no type) *)
    let empty, moved = List.partition (fun (_, v) -> v.t = "None") moved in
    pre @ (if moved = [] then [] else [ L (String.concat ", " (List.map fst moved) ^ " = " ^ String.concat ", " (List.map (fun (_, v) -> paren 1 v) moved)) ])
    @ List.map (fun (n, v) -> L (n ^ " = " ^ v.t)) empty @ [ L "continue" ]
  | Texp_apply (f, args) when full args && std_ident f = Some ":=" ->
    let env' = { env with tail = None } in
    (match the args with
     | [ r; v ] ->
       let target_env = env' in
       let pre, r' = value target_env r in
       (match r.exp_desc with
        | Texp_ident (Path.Pident i, _, _) when (match find_var env i with Some { kind = RefVar; _ } -> true | _ -> false) ->
          let x = Option.get (find_var env i) in
          if x.owner != env.f then env.f.nonlocals <- SS.add x.py env.f.nonlocals;
          stmt env' (Set (x.py, "", ref false)) v
        | _ -> pre @ stmt env' (Set (r'.t ^ ".v", stored_type v, ref false)) v)
       @ finish env d none
     | _ -> assert false)
  | Texp_setfield (r, _, l, v) ->
    let env' = { env with tail = None } in
    let pre, r' = value env' r in
    pre @ stmt env' (Set (paren 14 r' ^ "." ^ field_name e.exp_loc l, stored_type v, ref false)) v @ finish env d none
  | Texp_array [] -> finish env d (atom "[]")
  | Texp_function _ when (match d with Set (_, _, _) -> true | _ -> false) ->
    (match d with Set (n, _, note) when not (String.contains n '.') -> note := false; define env n None e e.exp_type | _ -> default env d e)
  | _ -> default env d e

(* The loop that such a call is ([opened]) *)
and loop_of env d (n, g, fps, body, rest) e : block =
  (* (the result grows while the body runs: no variable in there has its name) *)
  let env = match d with Set (r, _, _) -> enter env r | _ -> env in
  List.iter (fun (f : fpar) -> Option.iter (fun (q : pattern) -> List.iter (fun v -> Hashtbl.replace body_tvars (T.get_id v) ()) (tvars q.pat_type [])) f.pat) fps;
  let type_of (f : fpar) = match f.pat, body with
    | Some q, _ -> q.pat_type
    | None, Cases (c :: _, _) -> c.c_lhs.pat_type
    | None, _ -> assert false in
  (* a parameter given a value: what it is taken apart into *)
  let param env (f : fpar) v = match f.pat with
    | Some { pat_desc = Tpat_any; _ } -> (env, [])
    | Some q when is_unit q.pat_type -> (env, [])
    | Some ({ pat_desc = Tpat_tuple _; _ } as q) -> destructure env q v
    | Some q when var_of q <> None -> destructure env q v
    | _ ->
      let env, b, x = spill env "x" (type_of f) v in
      Hashtbl.replace vars (Ident.unique_name f.id) { py = x.t; owner = env.f; kind = Plain };
      (match f.pat with Some q -> let env, b' = destructure env q x in (env, b @ b') | None -> (env, b)) in
  (* the function's body, and where what it gives goes *)
  let does env d = match body with
    | Expr b -> stmt env d b
    | Cases (cs, partial) ->
      let x = (Hashtbl.find vars (Ident.unique_name (List.nth fps (List.length fps - 1)).id)).py in
      cases_ env d g.exp_loc (atom x) (List.map (fun c -> (c.c_lhs, c.c_guard, c.c_rhs)) cs) partial in
  let last = List.nth fps (List.length fps - 1) in
  let item_type = type_of last in
  (* [turn]: what a turn does with its item, which has a name of its own where [whole]. ([at] is on the next one by then.) *)
  let loop ?(whole = false) env l turn =
    let pre, l' = value env l in
    let at = fresh_temp env "at" (ty l.exp_type) in
    let env = enter env at in
    let start = pre @ [ L (assign_text env at (ty l.exp_type) l'.t ~note:true) ] in
    let head = atom (at ^ ".head") and next = [ L (strf "%s = %s.tail" at at) ] in
    (start, env, fun () ->
        let b =
          if whole then
            let env, b, x = spill env "item" item_type head in
            let env, b' = param env last x in b @ next @ b' @ turn env x
          else let env, b = param env last head in b @ next @ turn env none in
        [ B (strf "while %s is not None:" at, b) ]) in
  let result = ty e.exp_type in
  (* (one of a union's classes is said to be the union) *)
  let class_of t = match union_parts [ t ] |> List.filter (fun s -> s <> "None") with [ c ] -> c | _ -> unsupported e.exp_loc "the type of this list" in
  let whole ?(t = result) k = let c = class_of t in if String.contains c '|' then c else rt k in
  let some x = { t = strf "%s(%s)" (whole "Some") x; p = 14; k = Eff } in
  (* a list of the type [t], called [name], that grows at its end *)
  let grows env t name =
    let last = fresh_temp env "last" t in
    let env = enter env last in
    let cell = class_of t in
    let put x =
      let c = fresh env "c" cell in
      [ L (strf "%s: %s = %s(%s, None)" c cell (whole ~t "Cons") x); B (strf "if %s is None:" last, [ L (strf "%s = %s" name c) ]); B ("else:", [ L (strf "%s.tail = %s" last c) ]); L (strf "%s = %s" last c) ] in
    (env, [ L (strf "%s: %s = None" name t); L (strf "%s: %s = None" last t) ], put) in
  (* the result, one *)
  let growing env =
    let env, name = match d with
      | Set (r, _, _) -> (env, r)
      | _ -> let r = fresh_temp env "made" result in (enter env r, r) in
    let env, made, put = grows env result name in
    (env, made, put, (match d with Set _ -> [] | _ -> finish env d (atom name))) in
  let count env = let i = fresh_temp env "index" "int" in (enter env i, i, [ L (strf "%s = 0" i) ], [ L (strf "%s = %s + 1" i i) ]) in
  let again = match d with Set (r, t, _) -> Set (r, t, ref false) | d -> d in
  let found v = finish env again v @ (if d = Ret then [] else [ L "break" ]) in
  let first v = match d with Set _ -> finish env d v | _ -> [] in
  let at_last v = match d with Set _ -> [] | _ -> finish env d v in
  let yes = atom "True" and no = atom "False" in
  match n, rest with
  | "List.iter", [ l ] -> let start, env, loop = loop env l (fun env _ -> does env Drop) in start @ loop ()
  | "List.iteri", [ l ] ->
    let i = fresh_temp env "index" "int" in
    let start, env, loop = loop (enter env i) l (fun env _ ->
        let env, b = param env (List.hd fps) (atom i) in b @ [ L (strf "%s = %s + 1" i i) ] @ does env Drop) in
    start @ [ L (i ^ " = 0") ] @ loop ()
  | ("List.exists" | "List.for_all"), [ l ] ->
    let start, env, loop = loop env l (fun env _ -> does env (Leaf (fun v ->
        if n = "List.exists" then (match v.t with "True" -> found yes | "False" -> [] | _ -> if_ v (found yes) [])
        else match v.t with "False" -> found no | "True" -> [] | _ -> if_ v [] (found no)))) in
    let other = if n = "List.exists" then no else yes in
    start @ first other @ loop () @ at_last other
  | ("List.map" | "List.mapi" | "List.filter" | "List.filteri" | "List.filter_map" | "List.concat_map"), [ l ] ->
    let env, made, put, after = growing env in
    let i = if n = "List.mapi" || n = "List.filteri" then fresh_temp env "index" "int" else "" in
    let env = if i = "" then env else enter env i in
    let start, env, loop = loop ~whole:(n = "List.filter" || n = "List.filteri") env l (fun env x -> match n with
        | "List.map" -> does env (Leaf (fun v -> put v.t))
        | "List.mapi" -> let env, b = param env (List.hd fps) (atom i) in b @ [ L (strf "%s = %s + 1" i i) ] @ does env (Leaf (fun v -> put v.t))
        | "List.filter" | "List.filteri" ->
          let env, b = if i = "" then (env, []) else let env, b = param env (List.hd fps) (atom i) in (env, b @ [ L (strf "%s = %s + 1" i i) ]) in
          b @ does env (Leaf (fun v -> match v.t with "True" -> put x.t | "False" -> [] | _ -> if_ v (put x.t) []))
        | "List.filter_map" ->
          let given = ty (snd (signature g.exp_type)) in
          does env (Leaf (fun v -> if v.t = "None" then [] else match call_parts (rt "Some") v.t with
              | Some [ x ] -> put x
              | _ -> let o = fresh env "o" given in [ L (assign_text env o given v.t ~note:true); B (strf "if %s is not None:" o, put (o ^ ".v")) ]))
        | _ ->
          let rec items s = if s = "None" then Some [] else match call_parts (rt "Cons") s with
              | Some [ x; r ] -> Option.map (fun r -> x :: r) (items r)
              | _ -> None in
          does env (Leaf (fun v -> match items v.t with
              | Some l -> List.concat_map put l
              | None -> let m = fresh env "m" result in [ L (assign_text env m result v.t ~note:true); B (strf "while %s is not None:" m, put (m ^ ".head") @ [ L (strf "%s = %s.tail" m m) ]) ]))) in
    start @ made @ (if i = "" then [] else [ L (i ^ " = 0") ]) @ loop () @ after
  | "List.fold_left", [ init; l ] ->
    (* (the list is worked out before the first value, as all arguments are from the last) *)
    let f = List.hd fps in
    let acc = match Option.bind f.pat var_of with Some id -> python_name (Ident.name id) | None -> "acc" in
    let acc = fresh_temp env acc (ty (type_of f)) in
    let env = enter env acc in
    let start, env, loop = loop env l (fun env _ ->
        let env, b = match Option.bind f.pat var_of with
          | Some id -> Hashtbl.replace vars (Ident.unique_name id) { py = acc; owner = env.f; kind = Plain }; (env, [])
          | None -> param env f (atom acc) in
        b @ does env (Set (acc, "", ref false))) in
    start @ stmt env (Set (acc, ty (type_of f), ref true)) init @ loop () @ finish env d (atom acc)
  | "List.find_opt", [ l ] ->
    let start, env, loop = loop ~whole:true env l (fun env x -> does env (Leaf (fun v -> match v.t with "True" -> found (some x.t) | "False" -> [] | _ -> if_ v (found (some x.t)) []))) in
    start @ first none @ loop () @ at_last none
  | "List.find_map", [ l ] ->
    let start, env, loop = loop env l (fun env _ -> does env (Leaf (fun v -> if v.t = "None" then [] else match call_parts (rt "Some") v.t with
        | Some [ _ ] -> found v
        | _ -> let o = fresh env "o" result in [ L (assign_text env o result v.t ~note:true); B (strf "if %s is not None:" o, found (atom o)) ]))) in
    start @ first none @ loop () @ at_last none
  | "List.find_index", [ l ] ->
    let env, i, zero, next = count env in
    let start, env, loop = loop env l (fun env _ -> does env (Leaf (fun v -> match v.t with "True" -> found (some i) | "False" -> [] | _ -> if_ v (found (some i)) [])) @ next) in
    start @ zero @ first none @ loop () @ at_last none
  | "List.partition", [ l ] ->
    let t = ty l.exp_type in
    let named env name = let r = fresh_temp env name t in let env, made, put = grows (enter env r) t r in (env, r, made, put) in
    let env, yes, made, put = named env "chosen" in
    let env, no, made', put' = named env "others" in
    let start, env, loop = loop ~whole:true env l (fun env x -> does env (Leaf (fun v -> if_ v (put x.t) (put' x.t)))) in
    start @ made @ made' @ loop () @ finish env d { t = strf "(%s, %s)" yes no; p = 14; k = Read }
  | "List.init", [ size ] ->
    let env, made, put, after = growing env in
    let pre, size = value env size in
    let env, keep, size = if size.k = Const then (env, [], size) else spill env "size" Predef.type_int size in
    let env, i, zero, next = count env in
    let env', b = param env last (atom i) in
    pre @ keep @ made @ zero @ [ B (strf "while %s < %s:" i (paren 6 size), b @ next @ does env' (Leaf (fun v -> put v.t))) ] @ after
  | ("List.iter2" | "List.map2"), [ l; m ] ->
    let env, made, put, after = if n = "List.map2" then growing env else (env, [], (fun _ -> []), []) in
    let pre, vs = arguments env [ (l, false); (m, false) ] in
    let at env (l : expression) (v : pe) = let at = fresh_temp env "at" (ty l.exp_type) in (enter env at, at, [ L (assign_text env at (ty l.exp_type) v.t ~note:true) ]) in
    let env, a, keep = at env l (List.nth vs 0) in
    let env, b, keep' = at env m (List.nth vs 1) in
    let env', x = param env (List.hd fps) (atom (a ^ ".head")) in
    let env', y = param env' last (atom (b ^ ".head")) in
    let body = does env' (if n = "List.map2" then Leaf (fun v -> put v.t) else Drop) in
    pre @ keep @ keep' @ made
    @ [ B (strf "while %s is not None and %s is not None:" a b, x @ y @ [ L (strf "%s = %s.tail" a a); L (strf "%s = %s.tail" b b) ] @ body);
        B (strf "if %s is not None or %s is not None:" a b, [ L (strf "raise %s(b\"%s\")" (rt "InvalidArgument") n) ]) ] @ after
  (* (the walk that the runtime's function makes) *)
  | ("Hashtbl.iter" | "Hashtbl.fold"), table :: init ->
    let folds = init <> [] in
    let env, acc, start = if not folds then (env, "", []) else begin
        let f = last in
        let acc = match Option.bind f.pat var_of with Some id -> python_name (Ident.name id) | None -> "acc" in
        let acc = fresh_temp env acc (ty (type_of f)) in
        let env = enter env acc in
        (env, acc, stmt env (Set (acc, ty (type_of f), ref true)) (List.hd init))
      end in
    let t = ty table.exp_type in
    let binding = if String.starts_with ~prefix:"Hashtbl[" t then rt "Binding" ^ String.sub t 7 (String.length t - 7) ^ " | None" else unsupported e.exp_loc "the type of this table" in
    let pre, table = value env table in
    let t' = fresh_temp env "table" t in
    let keep = [ L (assign_text env t' t table.t ~note:true) ] in
    let env = enter env t' in
    let bucket = fresh_temp env "bucket" binding in
    let env = enter env bucket in
    let at = fresh_temp env "at" binding in
    let env = enter env at in
    let env', k = param env (List.hd fps) (atom (at ^ ".key")) in
    let env', v = param env' (List.nth fps 1) (atom (at ^ ".value")) in
    let b = if not folds then does env' Drop else
        let env', b = match Option.bind last.pat var_of with
          | Some id -> Hashtbl.replace vars (Ident.unique_name id) { py = acc; owner = env.f; kind = Plain }; (env', [])
          | None -> param env' last (atom acc) in
        b @ does env' (Set (acc, "", ref false)) in
    start @ pre @ keep
    @ [ L (strf "%s.walks += 1" t');
        B (strf "for %s in %s.buckets:" bucket t',
           [ L (strf "%s: %s = %s" at binding bucket);
             B (strf "while %s is not None:" at, k @ v @ [ L (strf "%s = %s.next" at at) ] @ b) ]);
        L (strf "%s.walks -= 1" t') ]
    @ (if folds then finish env d (atom acc) else [])
  | ("Option.iter" | "Option.map" | "Option.bind"), [ o ] ->
    let pre, o' = value env o in
    let env', keep, o' = spill env "o" o.exp_type o' in
    let env', b = param env' last (atom (o'.t ^ ".v")) in
    let given = { t = o'.t ^ " is not None"; p = 5; k = Read } in
    let b = b @ does env' (match n with "Option.iter" -> Drop | "Option.map" -> Leaf (fun v -> finish env again (some v.t)) | _ -> again) in
    let b = if nothing b then [ L "pass" ] else b in
    pre @ keep @ (if n = "Option.iter" then [ B ("if " ^ given.t ^ ":", b) ] else first none @ [ B ("if " ^ given.t ^ ":", b) ] @ at_last none)
  | _ -> assert false

and calls_self t e = match e.exp_desc with
  | Texp_apply ({ exp_desc = Texp_ident (Path.Pident i, _, _); _ }, _) -> Ident.unique_name i = t.self
  | Texp_let (_, _, b) | Texp_sequence (_, b) | Texp_open (_, b) -> calls_self t b
  | Texp_ifthenelse (_, a, b) -> calls_self t a || Option.fold ~none:false ~some:(calls_self t) b
  | Texp_match (_, cs, _, _) -> List.exists (fun c -> calls_self t c.c_rhs) cs
  | Texp_apply (f, args) when full args && List.mem (std_ident f) [ Some "&&"; Some "||" ] -> List.exists (calls_self t) (the args)
  | _ -> false

and simple_ternary a b = match strip a, strip b with [ L _ ], [ L _ ] -> not (exits a) && not (exits b) | _ -> false
and strip b = List.filter (function At _ -> false | _ -> true) b
and strip_line b = match strip b with [ L s ] -> s | _ -> ""

and default env d e = let pre, v = value { env with tail = None } e in pre @ finish env d v

and never_call env f args =
  let env = { env with tail = None } in
  match std_ident f, the args with
  (* (one or another: two raises, for Python's exceptions have no type that both are of) *)
  | Some ("raise" | "raise_notrace"), [ ({ exp_desc = Texp_ifthenelse (c, a, Some b); _ } as x) ] ->
    let raising a = { x with exp_desc = Texp_apply (f, [ (Asttypes.Nolabel, Some a) ]) } in
    stmt env Drop { x with exp_desc = Texp_ifthenelse (c, raising a, Some (raising b)) }
  | Some ("raise" | "raise_notrace"), [ x ] -> let pre, v = value env x in pre @ [ L ("raise " ^ v.t) ]
  | Some (("failwith" | "invalid_arg") as n), [ x ] ->
    let pre, v = value env x in pre @ [ L (strf "raise %s(%s)" (rt (if n = "failwith" then "Failure" else "InvalidArgument")) v.t) ]
  | Some "exit", [ x ] -> let pre, v = value env x in pre @ [ L (strf "raise SystemExit(%s)" v.t) ]
  | _ ->
    let pre, v = apply env f args in
    (* (a function made in another says None: Snakehead takes NoReturn of a module's function alone) *)
    let local = match f.exp_desc with Texp_ident (Path.Pident i, _, _) -> find_var env i <> None | _ -> false in
    pre @ [ L v.t ] @ (if local then [ L ("raise " ^ rt "Unreachable" ^ "()") ] else [])

(* a loop's body: a function of its own where one made in it is kept *)
and loop_body env bound b =
  if keeps_bound bound b then begin
    let n = fresh_temp env "turn" "()" in
    let env' = { (enter env n) with f = new_scope (Some env.f) } in
    let b' = stmt env' Done b in
    [ B (strf "def %s() -> None:" n, nonlocal_line env env' @ b'); L (n ^ "()") ]
  end else stmt env Drop b

and nonlocal_line env inner =
  let own = SS.filter (fun _ -> true) inner.f.nonlocals in
  if SS.is_empty own then []
  else begin
    SS.iter (fun n -> let rec owner f = Hashtbl.mem f.used n && f == env.f in if not (owner env.f) then env.f.nonlocals <- SS.add n env.f.nonlocals) own;
    [ L ("nonlocal " ^ String.concat ", " (SS.elements own)) ]
  end

(* -- let ------------------------------------------------------------------------------------- *)

and bindings env r vbs body : env * block =
  match r, vbs with
  | Asttypes.Recursive, _ ->
    let env, names = List.fold_left (fun (env, l) vb -> match vb.vb_pat.pat_desc with
        | Tpat_var (id, _, _) -> let env, n = bind env id ("def " ^ ty vb.vb_pat.pat_type) in (env, l @ [ (id, n) ])
        | _ -> unsupported vb.vb_loc "let rec of a pattern") (env, []) vbs in
    (fun (env, b) -> if List.length vbs < 2 || env.f.parent = None || List.exists (fun vb -> staged_binding vb <> None) vbs then (env, b) else
        let l = List.map snd names and group = fresh_temp env "group" "def" in
        (enter env group, [ B (String.concat "\004" [ "\003"; group; String.concat ", " l; String.concat ", " (List.map (fun vb -> ty vb.vb_pat.pat_type) vbs) ], b) ])) @@
    (env, List.concat (List.map2 (fun vb (id, n) -> [ At (line_of vb.vb_loc) ] @ define ?own:(staged_binding vb) env n (Some id) vb.vb_expr vb.vb_pat.pat_type) vbs names))
  | Nonrecursive, _ ->
    let inner = { env with tail = None } in
    List.fold_left (fun (env', b) vb ->
        let env', b' = binding { inner with scope = SS.union inner.scope env'.scope } vb body in
        ({ env with scope = SS.union env.scope env'.scope }, b @ (At (line_of vb.vb_loc) :: b'))) (env, []) vbs

and binding env vb body : env * block =
  let e = plain_call vb.vb_expr in
  let desc = match vb.vb_pat.pat_desc with Tpat_alias ({ pat_desc = Tpat_any; _ }, id, s, u) -> Tpat_var (id, s, u) | d -> d in
  match desc, e.exp_desc with
  | Tpat_var (id, _, _), Texp_apply (f, [ (_, Some init) ]) when std_ident f = Some "ref" && env.f.parent <> None && only_read_and_written id body ->
    let t = ty init.exp_type in
    let env', n = bind ~kind:RefVar env id t in
    (env', stmt env (Set (n, t, ref true)) init)
  | Tpat_var (id, _, _), Texp_function _ ->
    let env', n = bind env id ("def " ^ ty vb.vb_pat.pat_type) in
    (env', define ?own:(staged_binding vb) env n None e vb.vb_pat.pat_type)
  | Tpat_any, _ -> (env, stmt env Drop e)
  | Tpat_var (id, _, _), _ when is_unit e.exp_type ->
    Hashtbl.replace vars (Ident.unique_name id) { py = "True"; owner = env.f; kind = Unit };
    (env, stmt env Drop e)
  | Tpat_var (id, _, _), _ ->
    (match e.exp_desc with
     | Texp_apply (f, [ (_, Some { exp_desc = Texp_ident (Path.Pident s, _, _); _ }) ]) when std_ident f = Some "String.length" -> Hashtbl.replace lengths (Ident.unique_name id) s
     | _ -> ());
    let t = ty e.exp_type in
    let env', n = bind env id t in
    (* (a call's result is named by its type too where it is a union: the port's checker needs it) *)
    let note = match e.exp_desc with
      | Texp_apply (f, _) -> (not (List.mem (std_ident f) [ Some "Hashtbl.create" ])) && String.contains (ty e.exp_type) '|'
      | Texp_ident _ | Texp_field _ -> false | _ -> true in
    (env', stmt env (Set (n, t, ref note)) e)
  | Tpat_construct (_, { cstr_name = "()"; _ }, _, _), _ -> (env, stmt env Drop e)
  | Tpat_tuple ps, Texp_tuple es when List.for_all (fun p -> match p.pat_desc with Tpat_var _ | Tpat_any -> true | _ -> false) ps ->
    let pre, vs = arguments env (List.map (fun e -> (e, false)) es) in
    let env', b = List.fold_left2 (fun (env', b) p (v, e) -> match p.pat_desc with
        | Tpat_var (id, _, _) -> let t = ty e.exp_type in let env', n = bind env' id t in (env', b @ [ L (assign_text env n t v.t ~note:true) ])
        | _ -> (env', b @ finish env Drop v)) (env, []) ps (List.combine vs es) in
    (env', pre @ b)
  | _ ->
    let pre, v = value env e in
    let env', b = destructure env vb.vb_pat v in
    (env', pre @ b)

(* An irrefutable pattern *)
and destructure env (p : pattern) (v : pe) : env * block =
  let t = p.pat_type in
  let named () = if v.p = 14 && v.k <> Eff && not (String.contains v.t '(') then (env, [], v) else spill env "t" t v in
  match p.pat_desc with
  | Tpat_any -> (env, finish env Drop v)
  | Tpat_var (id, _, _) | Tpat_alias ({ pat_desc = Tpat_any; _ }, id, _, _) -> let s = ty t in let env', n = bind env id s in (env', [ L (assign_text env n s v.t ~note:false) ])
  | Tpat_construct (_, { cstr_name = "()"; _ }, _, _) -> (env, finish env Drop v)
  | Tpat_alias (q, id, _, _) ->
    let env', n = bind env id (ty t) in
    let env', b = destructure env' q (atom n) in
    (env', L (n ^ " = " ^ v.t) :: b)
  (* (a conditional's branches may each say less than the type: the whole is named with it) *)
  | Tpat_tuple _ when v.p = 1 ->
    let env, pre, v = (let env, pre, v = spill env "t" t v in (env, pre, v)) in
    let env', b = destructure env p v in (env', pre @ b)
  | Tpat_tuple ps ->
    let env', names, later = List.fold_left (fun (env', ns, later) q -> match q.pat_desc with
        | Tpat_var (id, _, _) | Tpat_alias ({ pat_desc = Tpat_any; _ }, id, _, _) -> let env', n = bind env' id (ty q.pat_type) in (env', ns @ [ n ], later)
        (* (_ is a variable of one type too, a parameter's or another tuple's) *)
        | Tpat_any -> (env', ns @ [ fresh env' "_" (ty q.pat_type) ], later)
        | _ -> let n = fresh env' "t" (ty q.pat_type) in (enter env' n, ns @ [ n ], later @ [ (q, n) ])) (env, [], []) ps in
    let env', b = List.fold_left (fun (env', b) (q, n) -> let env', b' = destructure env' q (atom n) in (env', b @ b')) (env', []) later in
    (env', L (String.concat ", " names ^ " = " ^ v.t) :: b)
  | Tpat_record (fs, _) ->
    let env, pre, v = named () in
    let env', b = List.fold_left (fun (env', b) (_, l, q) -> let env', b' = destructure env' q (atom (v.t ^ "." ^ field_name p.pat_loc l)) in (env', b @ b')) (env, []) fs in
    (env', pre @ b)
  (* (the one constructor of its type) *)
  | Tpat_construct (_, c, ps, _) when c.cstr_consts + c.cstr_nonconsts = 1 && (match desc t with T.Tconstr (q, _, _) -> (match type_of_path q with User (_, _, { kind = Union _; _ }) -> true | _ -> false) | _ -> false) ->
    let fields = match desc t with
      | T.Tconstr (q, _, _) -> (match type_of_path q with User (_, _, { kind = Union [ (_, (k : ctor)) ]; _ }) -> k.fields | _ -> [])
      | _ -> [] in
    let env, pre, v = named () in
    let env', b = List.fold_left2 (fun (env', b) n q -> let env', b' = destructure env' q (atom (v.t ^ "." ^ n)) in (env', b @ b')) (env, []) fields ps in
    (env', pre @ b)
  | _ -> unsupported p.pat_loc "this pattern in a let"

(* -- functions ------------------------------------------------------------------------------- *)

(* ([own]: of how many parameters, where not of all its type has) *)
and define ?own env name self e t : block =
  let ps, res = match own with
    | Some n -> (first_params n t, after n t)
    | None -> signature t in
  if ps = [] then stmt env (Set (name, ty t, ref true)) e else
  let top = env.f.parent = None in
  let generics =
    if not top then []
    else begin
      let vs = List.fold_left (fun acc p -> if p.fmt then acc else tvars p.pty acc) [] ps in
      List.mapi (fun i v -> let n = if List.length vs = 1 then "T" else String.make 1 (Char.chr (65 + i)) in Hashtbl.replace tv (T.get_id v) n; n) vs
    end in
  (* the body's copies of the parameters' variables, which its calls are typed by (a format parameter's
     are left out: it may hold the variable of the result, which is what `never` looks for) *)
  let () =
    let rec go ps fps = match ps, fps with
      | p :: ps, f :: fps ->
        (if not p.fmt then match f.pat with
           | Some q ->
             List.iter (fun v -> Hashtbl.replace body_tvars (T.get_id v) ()) (tvars q.pat_type []);
             let l = ref [] in
             matches ~univ:true l p.pty q.pat_type;
             List.iter (fun (v, i) -> match T.get_desc i, Hashtbl.find_opt tv (T.get_id v) with
                 | (T.Tvar _ | Tunivar _), Some n when top && not (Hashtbl.mem tv (T.get_id i)) -> Hashtbl.replace tv (T.get_id i) n
                 | _ -> ()) !l
           | None -> ());
        go ps fps
      | _ -> () in
    go ps (fst (peel e)) in
  (* (before its body, whose own functions may have the variable of its result in their parameters) *)
  let gone = never t in
  let inner = { f = new_scope (Some env.f); scope = env.scope; tail = None } in
  let texts, result, body, _ = fn_body inner name self e t ps res in
  ignore result;
  let params = String.concat ", " (List.map (fun (n, t) -> n ^ ": " ^ t) texts) in
  [ B (strf "def %s%s(%s) -> %s:" name (if generics = [] then "" else "[" ^ String.concat ", " generics ^ "]") params (if gone then (if top then std "NoReturn" else "None") else ty res), nonlocal_line env inner @ body) ]

(* The parameters, with their types, and the body *)
(* ([alone]: the parameters, without the body) *)
and fn_body ?(alone = false) env name self e t ps res =
  ignore name;
  (* (a format's values are put in where the function is called: its result is then what the format makes of them) *)
  let rec of_format t = match desc t with
    | T.Tarrow (_, a, r, _) when is_format a -> (match snd (head a) with v :: _ -> T.get_id v = T.get_id r | [] -> false)
    | T.Tarrow (_, _, r, _) -> of_format r
    | _ -> true in
  if not (of_format t) then unsupported e.exp_loc "a function of a format whose values it gives itself";
  let fps, body = peel e in
  let rec params env ps fps = match ps, fps with
    | [], [] -> (env, [], [], [])
    | p :: ps, f :: fps ->
      let id_of = Option.bind f.pat var_of in
      if p.unit then begin
        Option.iter (fun id -> Hashtbl.replace vars (Ident.unique_name id) { py = "True"; owner = env.f; kind = Unit }) id_of;
        Hashtbl.replace vars (Ident.unique_name f.id) { py = "True"; owner = env.f; kind = Unit };
        params env ps fps
      end else begin
        let text = if p.fmt then "bytes" else ty p.pty in
        let kind = if p.fmt then Message else Plain in
        match id_of, f.default with
        | Some id, None ->
          let env, n = bind ~kind env id text in
          let env, more, late, ex = params env ps fps in (env, (n, text) :: more, late, ex)
        | _ ->
          let hint = match f.default, id_of, f.pat with Some _, Some id, _ -> Ident.name id ^ "_opt" | _, _, Some { pat_desc = Tpat_any; _ } -> "_" | _, _, Some { pat_desc = Tpat_alias (_, id, _, _); _ } -> Ident.name id | _ -> "x" in
          let n = fresh env hint text in
          let env = enter env n in
          Hashtbl.replace vars (Ident.unique_name f.id) { py = n; owner = env.f; kind };
          let env, more, late, ex = params env ps fps in
          (env, (n, text) :: more, (match f.pat with Some { pat_desc = Tpat_any; _ } -> late | Some q -> (n, q, f.default) :: late | None -> late), ex)
      end
    | p :: ps, [] ->
      if p.unit then params env ps []
      else
        let text = if p.fmt then "bytes" else ty p.pty in
        let n = fresh env "x" text in
        let env, more, late, ex = params (enter env n) ps [] in
        (env, (n, text) :: more, late, atom n :: ex)
    (* let rec f x () = ..: a sequence, which is worked out when f is called *)
    | [], { pat = Some { pat_desc = Tpat_construct (_, { cstr_name = "()"; _ }, _, _); _ }; default = None; id } :: fps when fst (head res) = "Stdlib.Seq.t" ->
      Hashtbl.replace vars (Ident.unique_name id) { py = "True"; owner = env.f; kind = Unit };
      params env [] fps
    | [], _ :: _ -> unsupported e.exp_loc "a function with more parameters than its type" in
  let env, texts, late, extra = params env ps fps in
  let short = List.length fps < List.length ps in
  let used_ = ref false in
  let given = List.map (fun f -> f.id) fps @ List.concat_map (fun f -> Option.fold ~none:[] ~some:pat_bound_idents f.pat) fps in
  let loops = match self, body with
    | Some id, Expr b when not short && tail_calls id b && not (keeps_bound given b) -> true
    | Some id, Cases (cs, _) when not short && List.exists (fun c -> tail_calls id c.c_rhs) cs && not (List.exists (fun c -> keeps_bound given c.c_rhs) cs) -> true
    | _ -> false in
  let env = if loops then { env with tail = Some { self = Ident.unique_name (Option.get self); names = List.map fst texts; used_ } } else env in
  let env, pro = List.fold_left (fun (env, b) (n, q, default) ->
      match default with
      | None -> let env, b' = destructure env q (atom n) in (env, b @ b')
      | Some d ->
        let pre, d' = value { env with tail = None } d in
        let one = { t = strf "%s.v if %s is not None else %s" n n (paren 1 d'); p = 1; k = Read } in
        let env, b' = destructure env q one in (env, b @ pre @ b')) (env, []) late in
  let d = if is_unit res || never t then Done else Ret in
  let body = match body with
    | _ when alone -> []
    | Expr b when short ->
      let pre, f = value env b in pre @ finish env d (call (paren 14 f) extra)
    | Expr b -> stmt env d b
    | Cases (cs, partial) ->
      let n = List.nth texts (List.length texts - List.length extra - 1) |> fst in
      let rest = List.filteri (fun i _ -> i >= List.length fps) ps in
      let rhs = if short then given_to env rest extra else Fun.id in
      cases_ env d e.exp_loc (atom n) (List.map (fun c -> (c.c_lhs, c.c_guard, rhs c.c_rhs)) cs) partial in
  (* (what a parameter is taken apart into, and what a default gives, is worked out again at every turn) *)
  let body = if !used_ then [ B ("while True:", pro @ body) ] else pro @ body in
  (texts, d, body, env)

(* What gives a function (function Some x -> f x | None -> null), given the other parameters, whose names are [extra] *)
and given_to env rest extra e =
  let rec idents rest extra = match rest, extra with
    | [], _ -> []
    | p :: rest, _ when p.unit -> (p, { py = "True"; owner = env.f; kind = Unit }) :: idents rest extra
    | p :: rest, x :: extra -> (p, { py = x.t; owner = env.f; kind = if p.fmt then Message else Plain }) :: idents rest extra
    | _ :: _, [] -> [] in
  let args = List.map (fun (p, v) ->
      let id = Ident.create_local "x" in
      Hashtbl.replace vars (Ident.unique_name id) v;
      (p.lbl, Some { e with exp_desc = Texp_ident (Path.Pident id, Location.mknoloc (Longident.Lident "x"),
                                                   { T.val_type = p.pty; val_kind = Types.Val_reg; val_loc = e.exp_loc; val_attributes = []; val_uid = Uid.internal_not_actually_unique });
                            exp_extra = []; exp_type = p.pty; exp_attributes = [] })) (idents rest extra) in
  let rec after n t = if n = 0 then t else match T.get_desc t with T.Tarrow (_, _, r, _) -> after (n - 1) r | _ -> t in
  let rec go e =
    if is_never e then e
    else
      let as_ d = { e with exp_desc = d; exp_type = after (List.length rest) e.exp_type } in
      match e.exp_desc with
      | Texp_let (r, bs, b) -> as_ (Texp_let (r, bs, go b))
      | Texp_sequence (a, b) -> as_ (Texp_sequence (a, go b))
      | Texp_ifthenelse (c, a, Some b) -> as_ (Texp_ifthenelse (c, go a, Some (go b)))
      | Texp_match (s, cs, [], p) -> as_ (Texp_match (s, List.map (fun c -> { c with c_rhs = go c.c_rhs }) cs, [], p))
      | Texp_apply (f, given) when full given -> as_ (Texp_apply (f, given @ args))
      | _ -> as_ (Texp_apply (e, args)) in
  go e

(* A function as a value: a lambda where one will do *)
and closure env ~lam hint e t : block * pe =
  (* (what it does before it gives a function would be done when that is called) *)
  if staged_function e <> None then unsupported e.exp_loc "a function value that does something before it gives a function";
  let ps, res = signature t in
  let try_lambda () =
    if not lam then None
    else
      let inner = { f = new_scope (Some env.f); scope = env.scope; tail = None } in
      match peel e with
      (* (a lambda whose result is a union, an option, is a def: only a type written there makes the port's
         checker see what the function it is given to expects) *)
      | fps, Expr b when simple b && not (has_union (ty res)) && List.length fps = List.length ps && List.for_all (fun f -> f.default = None && match f.pat with
          | Some { pat_desc = Tpat_any | Tpat_construct (_, { cstr_name = "()"; _ }, _, _); _ } -> true | Some p -> var_of p <> None | None -> false) fps && not (is_never b) ->
        let texts, _, _, inner = fn_body ~alone:true inner "" None e t ps res in
        let pre, v = value inner b in
        if nothing pre && v.k <> Eff && SS.is_empty inner.f.nonlocals then Some ([], { t = strf "lambda%s: %s" (match texts with [] -> "" | l -> " " ^ String.concat ", " (List.map fst l)) v.t; p = 0; k = Const }) else None
      | _ -> None in
  match try_lambda () with
  | Some r -> r
  | None ->
    let n = fresh_temp env hint "def" in
    (define env n None e t, atom n)

(* -- calls ----------------------------------------------------------------------------------- *)

(* What a match looks at. OCaml makes no tuple of the items of one written there, and works them out from the first to the last
   (unless a case takes an exception), where all else goes from the last to the first *)
and scrutinee env s = match s.exp_desc with
  | Texp_tuple l ->
    let pre, vs = arguments ~forward:true env (List.map (fun a -> (a, false)) l) in
    (pre, { t = "(" ^ String.concat ", " (List.map (paren 0) vs) ^ ")"; p = 14; k = kinds vs })
  | _ -> value env s

(* Arguments, worked out from the last to the first ([forward]: from the first); [lam]: whether a lambda will do *)
and arguments ?perm ?(forward = false) env (es : (expression * bool) list) : block * pe list =
  let n = List.length es in
  let place i = match perm with Some p -> List.nth p i | None -> i in
  let env = ref env in
  let items = (let l = List.mapi (fun i x -> (i, x)) es in if forward then l else List.rev l) |> List.map (fun (i, (e, lam)) ->
      let union_start = List.memq e !starts || (match e.exp_desc with
          | Texp_ifthenelse (_, _, Some _) -> String.contains (ty e.exp_type) '|'
          (* (ref None: Ref(None) alone says no type) *)
          | Texp_apply (f, [ (_, Some { exp_desc = Texp_construct (_, _, []); exp_type; _ }) ]) when std_ident f = Some "ref" -> String.contains (ty exp_type) '|'
          | _ -> false) in
      let e = plain_call e in
      let pre, v = match e.exp_desc with
        | Texp_function _ -> closure !env ~lam "fn" e e.exp_type
        | _ -> value !env e in
      (* (nothing, where a value of any type is: Some (f fd), f giving nothing) *)
      let pre, v = if is_unit e.exp_type && v.k = Eff then (pre @ [ L v.t ], atom "True") else (pre, v) in
      let pre, v = if union_start then let env', keep, v = spill !env "t" e.exp_type v in env := env'; (pre @ keep, v) else (pre, v) in
      List.iter (function
          | L s when String.contains s '=' ->
            (* the names this line gives, which a value computed before it must not write again *)
            let left = List.hd (String.split_on_char '=' s) in
            List.iter (fun part ->
                let n = List.hd (String.split_on_char ':' part) |> String.trim in
                if n <> "" && not (String.contains n ' ') && not (String.contains n '.') then env := enter !env n)
              (String.split_on_char ',' left)
          | B (h, _) when String.starts_with ~prefix:"def " h -> env := enter !env (List.hd (String.split_on_char '(' (String.sub h 4 (String.length h - 4))))
          | _ -> ()) pre;
      (place i, pre, v, e.exp_type)) in
  ignore n;
  arrange !env items

(* the values of a format read at run time, as a list of values of any type *)
and object_list env (vs : pe list) : block * pe =
  let b = fresh_temp env "args" "list[object]" in
  ([ L (strf "%s: list[object] = []" b) ] @ List.map (fun v -> L (strf "%s.append(%s)" b (paren 0 v))) vs, atom b)

and apply ?result env f args : block * pe =
  match f.exp_desc with
  | Texp_ident (p, _, _) when (match List.rev (flat p) with _ :: "Tree_bytes" :: _ -> true | _ -> false) && full args -> tree_bytes env f (List.hd (List.rev (flat p))) (the args)
  | _ ->
  let args = keep_units (scheme f) args in
  (* (what one constructor gives a parameter of any type is named with the union's: the other arguments' types are to be it) *)
  if std_ident f = None then begin
    let open_params = List.map (fun p -> match T.get_desc p.pty with T.Tvar _ -> true | _ -> false) (fst (signature (scheme f))) in
    List.iteri (fun i (_, a) -> match a, List.nth_opt open_params i with
        | Some ({ exp_desc = Texp_construct _ | Texp_tuple _; _ } as a), Some true when narrow a && several_classes a.exp_type && not (List.memq a !starts) -> starts := a :: !starts
        | _ -> ()) args
  end;
  let ps0, args = library_params f args in
  note_start f args;
  match std_ident f with
  | _ when full args && (match staged f with Some n -> List.length args >= n | None -> false) ->
    let n = Option.get (staged f) in
    let own = first_params n f.exp_type and later = first_params (List.length args - n) (after n f.exp_type) in
    if List.length args > n && List.length later < List.length (fst (signature (after n f.exp_type))) then unsupported f.exp_loc "some of the arguments of what a call gives";
    let kept = List.filter (fun (_, p) -> not p.unit) (List.combine (the args) (own @ later)) in
    let pre, vs = arguments env (List.map (fun (a, p) -> (a, tvars p.pty [] = [])) kept) in
    raw_staged := true;
    let pf, f' = value env f in
    let k = List.length (List.filter (fun p -> not p.unit) own) in
    let c = call (paren 14 f') (List.filteri (fun i _ -> i < k) vs) in
    (pf @ pre, if List.length args = n then c else call c.t (List.filteri (fun i _ -> i >= k) vs))
  (* what the library gives is a function, which is called: (Lazy.force f) x *)
  | Some _ when full args && ps0 <> [] && List.length args > List.length ps0 && not (List.exists (fun p -> p.fmt) ps0) ->
    let np = List.length ps0 in
    let first = List.filteri (fun i _ -> i < np) args and rest = List.filteri (fun i _ -> i >= np) (the args) in
    let given = List.filter (fun a -> not (is_unit a.exp_type)) rest in
    let pre', vs = arguments env (List.map (fun a -> (a, false)) given) in
    let t = after np f.exp_type in
    let pre, g = apply ~result:t env f first in
    let _, keep, g = spill env "f" t g in
    (pre' @ pre @ keep, call g.t vs)
  | Some n when full args -> stdcall ?result ~params:ps0 env n f (the args)
  | _ when full args && (match f.exp_desc with Texp_ident (p, _, _) -> functor_of_path p <> None | _ -> false) ->
    (match f.exp_desc with
     | Texp_ident (p, _, _) ->
       (match functor_of_path p with Some (m, fa, op) -> functor_call ?result env m fa op f (the args) | None -> assert false)
     | _ -> assert false)
  | _ ->
    let ps = ps0 in
    let np = List.length ps in
    let has_format = List.exists (fun p -> p.fmt) ps in
    let nargs = List.length args in
    if has_format && nargs >= np && full args then begin
      let given = the args in
      let before = List.filteri (fun i _ -> i < np - 1) given and rest = List.filteri (fun i _ -> i >= np) given in
      let fmt = List.nth given (np - 1) in
      let keep = List.filteri (fun i _ -> not (List.nth ps i).unit) before in
      let pre, vs = arguments env (List.map (fun a -> (a, false)) (keep @ rest)) in
      let k = List.length keep in
      let first = List.filteri (fun i _ -> i < k) vs and vals = List.filteri (fun i _ -> i >= k) vs in
      let pm, msg = match format_bytes env fmt with
        | (p, Some fmt') ->
          (p, match vals with
             | [ a ] -> call ~k:Eff (rt "printf_one") [ fmt'; a ]
             | _ -> call ~k:Eff (rt "printf_bytes") [ fmt'; { t = "[" ^ String.concat ", " (List.map (paren 0) vals) ^ "]"; p = 14; k = kinds vals } ])
        | _ -> ([], message env fmt vals) in
      let pf, f' = value env f in
      (pf @ pre @ pm, call f'.t (first @ [ msg ]))
    end
    else if nargs > np && full args then begin
      let first = List.filteri (fun i _ -> i < np) args and rest = List.filteri (fun i _ -> i >= np) args in
      if np = 0 then unsupported f.exp_loc "a call of what has no function's type";
      let pre, g = apply env f first in
      let pre', vs = arguments env (List.map (fun a -> (a, false)) (the rest)) in
      if not (nothing pre') then unsupported f.exp_loc "a call of a call's result";
      (pre @ pre', call (paren 14 g) vs)
    end
    else if nargs < np || not (full args) then partial env f args ps
    else begin
      let given = List.filteri (fun i _ -> not (List.nth ps i).unit) (the args) in
      let kept = List.filter (fun p -> not p.unit) ps in
      List.iteri (fun i a -> if (List.nth ps i).unit then match (plain_call a).exp_desc with Texp_construct _ | Texp_ident _ -> () | _ -> unsupported a.exp_loc "a unit argument that does something") (the args);
      let items = List.map2 (fun a p -> (a, tvars p.pty [] = [])) given kept in
      let pre, vs = arguments env items in
      (* (a list or an option that a given module takes as a value of any type: Snakehead widens no `C | None` to a
         union of more classes, so its None and its class go one by one) *)
      let vs = match f.exp_desc with
        | Texp_ident (path, _, _) when List.exists (Hashtbl.mem given_modules) (flat path) ->
          List.map2 (fun v ((a, _), p) ->
              let text = ty a.exp_type in
              if (match T.get_desc p.pty with T.Tvar _ -> true | _ -> false) && text <> "None" && List.mem "None" (split_union text) then
                call ~k:v.k (registered ("any of " ^ text) "any_of" (fun n ->
                    [ B (strf "def %s(v: %s) -> %s:" n text (builtin "Obj.t" []), [ B ("if v is None:", [ L "return None" ]); L "return v" ]) ])) [ v ]
              else v) vs (List.combine items kept)
        | _ -> vs in
      let pf, f' = value env f in
      (* (a field that holds a function is no method: called by a name of its own) *)
      let pf, f' = match f.exp_desc with
        | Texp_ident _ -> (pf, f')
        | _ when f'.p = 14 && String.contains f'.t '.' -> let _, keep, g = spill env "f" f.exp_type f' in (pf @ keep, g)
        | _ -> (pf, f') in
      (pf @ pre, call (paren 14 f') vs)
    end

(* some of the arguments: a function of the others *)
(* A call of Driver.Tree_bytes' *)
and tree_bytes env f name args : block * pe =
  codec_loc := f.exp_loc;
  let pre, vs = arguments env (List.map (fun a -> (a, false)) args) in
  match name, vs with
  | "to_bytes", [ at; v ] -> (pre, call ~k:Eff (bytes_writer (List.nth args 1).exp_type) [ at; v ])
  | "digest", [ at; v ] -> (pre, call ~k:Eff (rt "digest_to_hex") [ call ~k:Eff (rt "digest_string") [ call ~k:Eff (bytes_writer (List.nth args 1).exp_type) [ at; v ] ] ])
  | "of_bytes", [ at; s; from ] -> (pre, call ~k:Eff (rt "Some") [ call ~k:Eff (bytes_reader (List.hd (snd (head (snd (signature f.exp_type)))))) [ at; s; from ] ])
  | "moved", _ -> (pre, none)   (* (what of_bytes gave has the reader's paths) *)
  | _ -> unsupported f.exp_loc "Tree_bytes.%s" name

and partial env f args ps =
  let args = args @ List.init (List.length ps - List.length args) (fun _ -> (Asttypes.Nolabel, None)) in
  let inst, res = signature f.exp_type in
  let given = List.filter (fun (_, a) -> match (plain_call a).exp_desc with Texp_function _ -> false | _ -> not (is_unit a.exp_type)) (List.mapi (fun i a -> (i, a)) (the args)) in
  let given = List.map snd given in
  let pre, vs = arguments env (List.map (fun a -> (a, false)) given) in
  let env, pre, vs = List.fold_left2 (fun (env, pre, l) v a -> if v.k = Const then (env, pre, l @ [ v ]) else let env, b, v = spill env "t" a.exp_type v in (env, pre @ b, l @ [ v ])) (env, pre, []) vs given in
  let kept = List.map2 (fun v a ->
      let id = Ident.create_local "given" in
      Hashtbl.replace vars (Ident.unique_name id) { py = paren 14 v; owner = env.f; kind = Plain };
      (a, { a with exp_desc = Texp_ident (Path.Pident id, Location.mknoloc (Longident.Lident "given"), { T.val_type = a.exp_type; val_kind = Types.Val_reg; val_loc = a.exp_loc; val_attributes = []; val_uid = Uid.internal_not_actually_unique }) })) vs given in
  let missing = List.concat (List.map2 (fun (_, a) p -> if a = None then [ (p.lbl, p.pty) ] else []) args inst) in
  let e = make_function f.exp_loc f.exp_env missing res (fun l ->
      let l = ref l in
      { f with exp_desc = Texp_apply (f, List.map2 (fun (_, a) p -> match a with
            | Some a -> (p.lbl, Some (match List.assq_opt a kept with Some v -> v | None -> a))
            | None -> let x = List.hd !l in l := List.tl !l; (p.lbl, Some x)) args inst) }) in
  let pre', v = closure env ~lam:true "fn" e e.exp_type in
  (pre @ pre', v)

(* -- the standard library's functors ------------------------------------------------------------ *)

(* The argument module's hash or equal, when a Hashtbl.Make needs it as a function *)
and functor_fun env (fa : functor_app) name ~params ~res : block * pe =
  let items = match (unconstraint fa.farg).mod_desc with Tmod_structure s -> s.str_items | _ -> [] in
  let binding = List.find_map (fun it -> match it.str_desc with
      | Tstr_value (_, vbs) -> List.find_map (fun vb -> match vb.vb_pat.pat_desc with
            | Tpat_var (id, _, _) when Ident.name id = name -> Some vb | _ -> None) vbs
      | _ -> None) items in
  match binding with
  | Some vb ->
    (* what the signature of the functor gave the type (Hashtbl.hash, ( == )): the types are those here *)
    (match vb.vb_expr.exp_desc with
     | Texp_ident _ when tvars vb.vb_expr.exp_type [] <> [] ->
       let e = vb.vb_expr in
       let f = make_function e.exp_loc e.exp_env (List.map (fun t -> (Asttypes.Nolabel, t)) params) res (fun l ->
           { e with exp_desc = Texp_apply (e, List.map2 (fun t a -> (Asttypes.Nolabel, Some a)) params l) }) in
       value env f
     | _ -> value env (plain_call vb.vb_expr))
  | None ->
    (match (unconstraint fa.farg).mod_desc with
     | Tmod_ident (p, _) ->
       (match flat p with
        | [ u ] when Hashtbl.mem units u ->
          let i = load u in
          (match Hashtbl.find_opt i.values name with Some py -> ([], atom (qualify i py)) | None -> unsupported Location.none "the functor's %s" name)
        | _ -> unsupported Location.none "the functor's %s" name)
     | _ -> unsupported Location.none "the functor's %s" name)

and functor_call ?result env (m : modinfo) (fa : functor_app) op f args : block * pe =
  let loc = f.exp_loc in
  let fail () = unsupported loc "%s.%s with these arguments" (String.capitalize_ascii m.mname) op in
  let simple k g = let pre, vs = arguments env (List.map (fun a -> (a, false)) args) in let v = g vs in (pre, { v with k = worse k v.k }) in
  let one g = simple Const (function [ a ] -> g a | _ -> fail ()) in
  let two g = simple Const (function [ a; b ] -> g a b | _ -> fail ()) in
  let three g = simple Const (function [ a; b; c ] -> g a b c | _ -> fail ()) in
  let act g = let pre, vs = arguments env (List.map (fun a -> (a, false)) args) in (pre @ [ L (g vs) ], none) in
  let cmp () =
    (* (another module's functor: the comparison is written here too, whatever that module calls its own) *)
    match (if m.mname = !out_mod.mname then fa.fcmp else List.assq_opt fa !functor_compares) with
    | Some n -> n
    | None ->
      let t, home = match functor_elt m fa with Some x -> x | None -> unsupported loc "the type of a functor's argument" in
      (* (the comparison the argument module gives: its order may be another than the type's) *)
      (try
         let pre, v = Fun.protect ~finally:(fun () -> naming_helper := false) (fun () ->
             naming_helper := true;
             functor_fun { env with f = Option.value !module_frame ~default:env.f } fa "compare" ~params:[ t; t ] ~res:Predef.type_int) in
         if pre <> [] then functor_defs := pre :: !functor_defs;
         (if m.mname = !out_mod.mname then fa.fcmp <- Some v.t else functor_compares := (fa, v.t) :: !functor_compares);
         v.t
       with Unsupported _ -> within home (fun () -> comparer loc t)) in
  match fa.fkind with
  | FSet -> (match op with
      | "empty" -> ([], atom "[]")
      | "singleton" -> one (fun x -> call ~k:Const (rt "set_singleton") [ x ])
      (* (the set is first, for Snakehead takes the items' type from it: the item may be one constructor alone) *)
      | ("add" | "remove" | "mem") when List.length args = 2 ->
        let pre, vs = arguments ~perm:[ 1; 0 ] env (List.map (fun a -> (a, false)) args) in
        (match vs with
         | [ s; x ] -> let v = call ~k:Const (rt ("set_" ^ op)) [ s; x; atom (cmp ()) ] in (pre, { v with k = worse Const v.k })
         | _ -> fail ())
      | ("union" | "inter" | "diff" | "equal" | "compare" | "subset" | "disjoint") ->
        two (fun a b -> call ~k:Const (rt ("set_" ^ op)) [ a; b; atom (cmp ()) ])
      | ("is_empty" | "cardinal" | "min_elt" | "min_elt_opt" | "max_elt" | "max_elt_opt" | "choose") ->
        one (fun s -> call ~k:Const (rt ("set_" ^ op)) [ s ])
      | ("elements" | "to_list") -> one (fun s -> call ~k:Const (rt "set_elements") [ s ])
      | ("of_list" | "of_seq") -> one (fun l -> call ~k:Const (rt "set_of_list") [ l; atom (cmp ()) ])
      | "iter" -> act (function [ fn; s ] -> strf "%s(%s, %s, %s)" (rt "set_iter") s.t fn.t (cmp ()) | _ -> fail ())
      | "fold" -> simple Eff (function [ fn; s; a ] -> call ~k:Eff (rt "set_fold") [ s; a; fn; atom (cmp ()) ] | _ -> fail ())
      | ("filter" | "for_all" | "exists" | "find_first" | "find_first_opt" | "find_last" | "find_last_opt") ->
        simple Eff (function [ fn; s ] -> call ~k:Eff (rt ("set_" ^ op)) [ s; fn; atom (cmp ()) ] | _ -> fail ())
      | "partition" -> simple Eff (function [ fn; s ] -> call ~k:Eff (rt "set_partition") [ s; fn; atom (cmp ()) ] | _ -> fail ())
      | "split" -> two (fun x s -> call ~k:Const (rt "set_split") [ x; s; atom (cmp ()) ])
      | ("map" | "mapi" | "filter_map") -> simple Eff (function [ fn; s ] -> call ~k:Eff (rt ("set_" ^ op)) [ s; fn; atom (cmp ()) ] | _ -> fail ())
      | "concat" -> one (fun l -> call ~k:Const (rt "set_concat") [ l; atom (cmp ()) ])
      | _ -> unsupported loc "Set.%s" op)
  | FMap -> (match op with
      | "empty" -> ([], atom "[]")
      | "singleton" -> two (fun k v -> call ~k:Const (rt "map_singleton") [ k; v ])
      | "add" -> three (fun k v mm -> call ~k:Const (rt "map_add") [ k; v; mm; atom (cmp ()) ])
      | ("find" | "find_opt" | "mem" | "remove") -> two (fun k mm -> call ~k:Const (rt ("map_" ^ op)) [ k; mm; atom (cmp ()) ])
      | ("is_empty" | "cardinal" | "bindings" | "to_list" | "keys" | "values"
        | "min_binding" | "min_binding_opt" | "max_binding" | "max_binding_opt" | "choose" | "choose_opt") ->
        one (fun mm -> call ~k:Const (rt ("map_" ^ op)) [ mm ])
      | "of_list" -> one (fun l -> call ~k:Const (rt "map_of_list") [ l; atom (cmp ()) ])
      | "iter" -> act (function [ fn; mm ] -> strf "%s(%s, %s, %s)" (rt "map_iter") mm.t fn.t (cmp ()) | _ -> fail ())
      | "fold" -> simple Eff (function [ fn; mm; a ] -> call ~k:Eff (rt "map_fold") [ a; mm; fn; atom (cmp ()) ] | _ -> fail ())
      | ("filter" | "filter_map" | "map" | "mapi" | "for_all" | "exists"
        | "find_first" | "find_first_opt" | "find_last" | "find_last_opt" | "partition") ->
        simple Eff (function [ fn; mm ] -> call ~k:Eff (rt ("map_" ^ op)) [ mm; fn; atom (cmp ()) ] | _ -> fail ())
      | ("merge" | "union") -> simple Eff (function [ fn; a; b ] -> call ~k:Eff (rt ("map_" ^ op)) [ a; b; fn; atom (cmp ()) ] | _ -> fail ())
      | "update" -> simple Eff (function [ k; fn; mm ] -> call ~k:Eff (rt "map_update") [ k; mm; fn; atom (cmp ()) ] | _ -> fail ())
      | "split" -> two (fun k mm -> call ~k:Const (rt "map_split") [ k; mm; atom (cmp ()) ])
      | "equal" -> simple Eff (function [ eq; a; b ] -> call ~k:Eff (rt "map_equal") [ a; b; eq; atom (cmp ()) ] | _ -> fail ())
      | "compare" -> simple Eff (function [ c; a; b ] -> call ~k:Eff (rt "map_compare") [ a; b; c; atom (cmp ()) ] | _ -> fail ())
      | _ -> unsupported loc "Map.%s" op)
  | FHt -> (match op with
      | "create" ->
        let t, home = match functor_elt m fa with Some x -> x | None -> unsupported loc "the type of a functor's argument" in
        let ph, h = functor_fun env fa "hash" ~params:[ t ] ~res:Predef.type_int in
        let pe, e = functor_fun env fa "equal" ~params:[ t; t ] ~res:Predef.type_bool in
        let pre, _ = arguments env (List.map (fun a -> (a, false)) args) in
        (* (the table names the types of its keys and values: only a type written here tells the port's checker) *)
        let key = within home (fun () -> ty_arg t) in
        let value = match result with
          | Some r -> (match desc r with
              | T.Tconstr (p, l, _) when (match type_of_path p with Fun (_, g, "t") -> g == fa | _ -> false) ->
                (match List.rev l with v :: _ -> ty_arg v | [] -> "object")
              | _ -> "object")
          | None -> "object" in
        (pre @ ph @ pe, call ~k:Eff (generic (rt "Ht") [ key; value ]) [ h; e ])
      | ("add" | "replace") -> 
        let pre, vs = arguments env (List.map (fun a -> (as_arg a, false)) args) in
        (pre, call ~k:Eff (rt ("ht_" ^ op)) vs)
      | "remove" -> simple Eff (function [ t; k ] -> call ~k:Eff (rt "ht_remove") [ t; k ] | _ -> fail ())
      | ("find" | "find_opt" | "mem") -> two (fun t k -> call ~k:Const (rt ("ht_" ^ op)) [ t; k ])
      | "length" -> one (fun t -> call ~k:Const (rt "ht_length") [ t ])
      | "clear" | "reset" -> act (function [ t ] -> strf "%s(%s)" (rt ("ht_" ^ op)) t.t | _ -> fail ())
      | "copy" -> one (fun t -> call ~k:Eff (rt "ht_copy") [ t ])
      | "iter" -> act (function [ fn; t ] -> strf "%s(%s, %s)" (rt "ht_iter") t.t fn.t | _ -> fail ())
      | "fold" -> simple Eff (function [ fn; t; a ] -> call ~k:Eff (rt "ht_fold") [ t; a; fn ] | _ -> fail ())
      | ("replace_seq" | "add_seq") -> two (fun t seq -> call ~k:Eff (rt ("ht_" ^ op)) [ t; seq ])
      | _ -> unsupported loc "Hashtbl.%s" op)

and message env fmt vals : pe = match format_text fmt with
  | Some s -> formatted fmt.exp_loc s vals
  | None -> (match fmt.exp_desc with
      | Texp_ident (Path.Pident i, _, _) when (match find_var env i with Some { kind = Message; _ } -> vals = [] | _ -> false) -> atom (Option.get (find_var env i)).py
      | _ -> unsupported fmt.exp_loc "a format that is not written out")

(* a format written in a variable: the runtime reads it *)
(* a format written in a variable, as bytes: a literal, or one of two written out *)
and format_bytes env e : block * pe option =
  match format_text e with
  | Some s -> ([], Some (atom (bytes_literal s)))
  | None ->
    (match e.exp_desc with
     | Texp_ifthenelse (c, a, Some b) ->
       (match format_bytes env a, format_bytes env b with
        | (pa, Some a'), (pb, Some b') ->
          let pc, c' = value env c in
          (pc @ pa @ pb, Some { t = strf "%s if %s else %s" (paren 2 a') (paren 2 c') (paren 1 b'); p = 1; k = kinds [ c'; a'; b' ] })
        | _ -> ([], None))
     | _ -> ([], None))

and dynamic_message env fmt vals : block * pe = match fmt.exp_desc with
  (* (a function's own format, [let p fmt = bprintf b fmt]: its callers give the text made of it and its arguments) *)
  | Texp_ident (Path.Pident i, _, _) when (match find_var env i with Some { kind = Message; _ } -> true | _ -> false) ->
    if vals <> [] then unsupported fmt.exp_loc "arguments beside a function's own format";
    ([], atom (Option.get (find_var env i)).py)
  | _ ->
  let pf, f = match format_bytes env fmt with
    | (p, Some f) -> (p, f)
    | (_, None) -> value env fmt in
  match vals with
  | [ a ] -> (pf, call ~k:Eff (rt "printf_one") [ f; a ])
  | _ -> (pf, call ~k:Eff (rt "printf_bytes") [ f; { t = "[" ^ String.concat ", " (List.map (paren 0) vals) ^ "]"; p = 14; k = kinds vals } ])

and std_function loc n =
  let n = match n with "@" | "List.append" -> "append" | "Int.compare" | "Char.compare" -> "compare_int" | "String.compare" -> "compare_bytes" | "Int.min" -> "min" | "Int.max" -> "max" | "**" -> "power" | n -> n in
  let py = String.lowercase_ascii (String.map (fun c -> if c = '.' then '_' else c) n) in
  match n with
  | "max_int" | "Int.max_int" -> "0x3FFFFFFFFFFFFFFF" | "min_int" | "Int.min_int" -> "-0x4000000000000000"
  | "Int64.min_int" -> "-0x8000000000000000" | "Int64.max_int" -> "0x7FFFFFFFFFFFFFFF"
  | "Int64.zero" -> "0" | "Int64.one" -> "1" | "Sys.int_size" -> "63"
  | "Sys.win32" -> strf "%s()" (rt "sys_win32") | "Filename.null" -> strf "%s()" (rt "filename_null")
  | "infinity" | "Float.infinity" -> "float(\"inf\")" | "neg_infinity" | "Float.neg_infinity" -> "float(\"-inf\")" | "nan" | "Float.nan" -> "float(\"nan\")"
  | "==" -> rt "physical_equal"
  | "Hashtbl.hash" -> rt "ocaml_hash"
  | "Filename.dir_sep" -> strf "%s()" (rt "filename_dir_sep")
  | "Seq.exists" -> rt "list_exists"
  | "Sys.executable_name" when Hashtbl.mem units "Host_unix" && Hashtbl.mem given "Host_unix" -> of_host "executable_name" ^ "()"
  | "Sys.executable_name" -> strf "%s()" (rt "sys_executable_name")
  | "Sys.argv" -> strf "%s()" (rt "sys_argv")
  (* Int.min and Int.max: Python's own *)
  | "min" | "max" -> n
  | _ ->
  if Hashtbl.mem rt_defs py then rt py else unsupported loc "the library's %s" n

(* Is [k] the length of [t]? *)
and whole_length k t = match k.exp_desc, t.exp_desc with
  | Texp_constant (Const_int n), Texp_constant (Const_string (s, _, _)) -> n = String.length s
  | Texp_apply (f, [ (_, Some { exp_desc = Texp_ident (Path.Pident a, _, _); _ }) ]), Texp_ident (Path.Pident b, _, _) -> std_ident f = Some "String.length" && Ident.same a b
  | Texp_ident (Path.Pident n, _, _), Texp_ident (Path.Pident b, _, _) -> (match Hashtbl.find_opt lengths (Ident.unique_name n) with Some a -> Ident.same a b | None -> false)
  | _ -> false

and as_arg a = match a.exp_desc with
  | Texp_construct (l, ({ cstr_name = "()"; _ } as c), []) -> { a with exp_desc = Texp_construct (l, { c with cstr_name = "true" }, []) }
  | _ -> a

(* A list of integers or strings sorted by compare *)
and plainly_sorted n args = match n, args with
  | ("List.sort" | "List.stable_sort" | "List.fast_sort" | "List.sort_uniq"), [ c; l ] ->
    List.mem (std_ident c) [ Some "compare"; Some "Int.compare"; Some "String.compare" ]
    && (match desc l.exp_type with T.Tconstr (_, [ a ], _) -> List.mem (fst (head a)) [ "int"; "string" ] | _ -> false)
  | _ -> false

(* The library: what Python writes itself, else a function of ocaml_rt.py, which takes functions last *)
and stdcall ?result ~params env n f args : block * pe =
  let loc = f.exp_loc in
  let args = if List.mem n [ "Hashtbl.add"; "Hashtbl.replace"; "ref"; "Array.make" ] then List.map as_arg args else args in
  let keyed = List.mem n [ "Hashtbl.add"; "Hashtbl.replace"; "Hashtbl.remove"; "Hashtbl.mem"; "Hashtbl.find"; "Hashtbl.find_opt"; "Hashtbl.find_all" ] in
  let simple k g = let pre, vs = arguments env (List.map (fun a -> (a, false)) args) in let v = g vs in (pre, { v with k = worse k v.k }) in
  let two g = simple Const (function [ a; b ] -> g a b | _ -> unsupported loc "%s with other arguments" n) in
  let one g = simple Const (function [ a ] -> g a | _ -> unsupported loc "%s with other arguments" n) in
  let act g = let pre, vs = arguments env (List.map (fun a -> (a, false)) args) in (pre @ [ L (g vs) ], none) in
  let first_type () = class_of (List.hd args).exp_type in
  let ps = params in
  let printf_names = [ "Printf.sprintf"; "Printf.eprintf"; "Printf.bprintf"; "Printf.ksprintf"; "Printf.printf";
                       "Format.asprintf"; "Format.printf"; "Format.eprintf"; "Format.fprintf" ] in
  let collection_names = [ "Queue.create"; "Stack.create"; "Hashtbl.create"; "Array.make";
                           "Buffer.create"; "Buffer.add_char"; "Buffer.add_string"; "Buffer.contents"; "Buffer.clear";
                           "List.mem"; "List.memq"; "List.assoc_opt"; "List.assq_opt"; "List.assoc"; "List.assq";
                           "List.mem_assoc"; "List.mem_assq"; "List.remove_assoc";
                           "Result.is_ok"; "Result.is_error"; "Result.map"; "Result.map_error"; "Result.bind";
                           "Array.mem"; "Hashtbl.hash" ] in
  if List.length args < List.length ps && not (String.starts_with ~prefix:"Printf." n) then partial env f (List.map (fun a -> (Asttypes.Nolabel, Some a)) args) ps
  else if List.mem n printf_names then std_printf env loc n args
  else if plainly_sorted n args then std_collections ?result env loc n f args
  else if List.mem n collection_names then std_collections ?result env loc n f args
  else
  let whole = { f with exp_desc = Texp_apply (f, List.map (fun a -> (Asttypes.Nolabel, Some a)) args) } in
  match n, args with
  (* (OCaml's int is 63 bits: every operation wraps, as it does there, but where it is known to have no need) *)
  | ("+" | "-" | "*"), [ a; b ] when wraps_nowhere whole -> two (binary n (if n = "*" then 11 else 10))
  | ("succ" | "pred"), [ a ] when wraps_nowhere whole -> one (fun a -> binary (if n = "succ" then "+" else "-") 10 a (atom "1"))
  | "+", _ -> two (fun a b -> call ~k:Const (rt "int_add") [ a; b ])
  | "-", _ -> two (fun a b -> call ~k:Const (rt "int_sub") [ a; b ])
  | "*", _ -> two (fun a b -> call ~k:Const (rt "int_mul") [ a; b ])
  | "/", _ -> two (fun a b -> call ~k:Read (rt "int_div") [ a; b ]) | "mod", _ -> two (fun a b -> call ~k:Read (rt "int_mod") [ a; b ])
  | "land", _ -> two (binary "&" 8) | "lor", _ -> two (binary "|" 6) | "lxor", _ -> two (binary "^" 7)
  | "lsl", [ a; b ] when wraps_nowhere whole && const_int b <> None -> ignore a; two (binary "<<" 9)
  | "lsl", _ -> two (fun a b -> call ~k:Const (rt "int_lsl") [ a; b ])
  | "asr", [ _; b ] when (match const_int b with Some k -> k >= 0 && k < 63 | None -> false) -> two (binary ">>" 9)
  | "lsr", [ _; b ] when (match const_int b with Some k -> k > 0 && k < 63 | None -> false) ->
    two (fun a b -> binary ">>" 9 (binary "&" 8 a (atom "0x7FFFFFFFFFFFFFFF")) b)
  | "asr", _ -> two (fun a b -> call ~k:Const (rt "int_asr") [ a; b ])
  | "lsr", _ -> two (fun a b -> call ~k:Const (rt "int_lsr") [ a; b ])
  | "/.", [ _; b ] when not (match b.exp_desc with Texp_constant (Const_float f) -> float_of_string f <> 0. | _ -> false) ->
    two (fun a b -> call ~k:Const (rt "float_div") [ a; b ])   (* (Python's raises ZeroDivisionError) *)
  | ("+." | "-." | "*." | "/."), _ -> two (binary (String.sub n 0 1) (if n = "+." || n = "-." then 10 else 11))
  | "~-", _ -> one (fun a -> call ~k:Const (rt "int_neg") [ a ])
  | "lnot", _ -> one (fun a -> { a with t = "~" ^ paren 12 a; p = 12 })
  | "succ", _ -> one (fun a -> call ~k:Const (rt "int_succ") [ a ])
  | "pred", _ -> one (fun a -> call ~k:Const (rt "int_pred") [ a ])
  | "abs", _ -> one (fun a -> call ~k:Const (rt "int_abs") [ a ])
  | "^", _ -> two (fun a b -> { t = paren 10 a ^ " + " ^ paren 10 b; p = 10; k = worse a.k b.k })
  | "not", _ ->
    one (fun a -> { a with t = "not " ^ paren 5 a; p = 4 })
  | ("&&" | "||"), [ a; b ] ->
    let word, p = if n = "&&" then ("and", 3) else ("or", 2) in
    let pa, a' = value env a in
    (* (the name is chosen before it is known to be needed: [b] is worked out once, for it may hold as much again) *)
    let t = fresh_temp env "ok" "bool" in
    let pb, b' = value (enter env t) b in
    if nothing pb then (Hashtbl.remove env.f.used t; (pa, { t = paren p a' ^ " " ^ word ^ " " ^ paren p b'; p; k = worse a'.k b'.k }))
    else begin
      (pa @ [ L (t ^ " = " ^ a'.t) ] @ if_ (if n = "&&" then atom t else { t = "not " ^ t; p = 4; k = Const }) (pb @ [ L (t ^ " = " ^ b'.t) ]) [], atom t)
    end
  | "=", [ a; b ] when is_none b -> let pre, a' = value env a in (pre, binary "is" 5 a' none)
  | "<>", [ a; b ] when is_none b -> let pre, a' = value env a in (pre, binary "is not" 5 a' none)
  | ("=" | "<>"), [ { exp_desc = Texp_apply (g, [ (_, Some s); (_, Some i); (_, Some k) ]); _ }; t ] when std_ident g = Some "String.sub" && whole_length k t ->
    (* the part is not made, to be compared alone *)
    let pre, vs = arguments env (List.map (fun a -> (a, false)) [ s; i; t ]) in
    (match vs with
     | [ s; i; t ] ->
       let c = call ~k:(worse s.k (worse i.k t.k)) (paren 14 s ^ ".startswith") (if i.t = "0" then [ t ] else [ t; i ]) in
       (pre, if n = "=" then c else { c with t = "not " ^ c.t; p = 4 })
     | _ -> assert false)
  (* (whether a list is empty needs no comparison of its items) *)
  | ("=" | "<>"), [ a; { exp_desc = Texp_construct (_, { cstr_name = "[]"; _ }, []); _ } ] when (match a.exp_desc with Texp_construct (_, { cstr_name = "::"; _ }, _) -> false | _ -> true) ->
    let pre, v = value env a in
    (match a.exp_desc with
     | Texp_construct (_, { cstr_name = "[]"; _ }, _) -> (pre, atom (if n = "=" then "True" else "False"))
     | _ -> (pre, binary (if n = "=" then "is" else "is not") 5 v none))
  (* (an option against None, or against one just made) *)
  | ("=" | "<>"), ([ a; { exp_desc = Texp_construct (_, { cstr_name = "None"; _ }, []); _ } ] | [ { exp_desc = Texp_construct (_, { cstr_name = "None"; _ }, []); _ }; a ])
    when fst (head (List.hd args).exp_type) = "option" ->
    let pre, v = value env a in
    (match a.exp_desc with
     | Texp_construct (_, { cstr_name = "Some"; _ }, _) when v.k <> Eff -> (pre, atom (if n = "=" then "False" else "True"))
     | Texp_construct _ -> (pre, atom (if n = "=" then "True" else "False"))
     | _ -> (pre, binary (if n = "=" then "is" else "is not") 5 v none))
  (* an exception is no other of its class to Python *)
  | ("=" | "<>"), [ a; { exp_desc = Texp_construct (_, ({ cstr_tag = Cstr_extension _; _ } as c), []); _ } ] ->
    let pre, v = value env a in
    let is = call ~k:v.k "isinstance" [ v; atom (fst (ctor_ref loc c)) ] in
    (pre, if n = "=" then is else { t = "not " ^ is.t; p = 4; k = is.k })
  | "=", _ -> if first_type () = Unknown then unsupported loc "= of values of any type"; two (binary "==" 5)
  | "<>", _ -> if first_type () = Unknown then unsupported loc "<> of values of any type"; two (binary "!=" 5)
  | "!=", _ when same_object (List.hd args).exp_type <> None ->
    two (fun a b -> { t = "not " ^ (call (Option.get (same_object (List.hd args).exp_type)) [ a; b ]).t; p = 4; k = Read })
  | "==", _ when same_object (List.hd args).exp_type <> None ->
    two (fun a b -> call ~k:Read (Option.get (same_object (List.hd args).exp_type)) [ a; b ])
  | "String.equal", _ -> two (binary "==" 5)
  | "List.length", [ { exp_desc = Texp_construct (_, { cstr_name = "[]"; _ }, []); _ } ] -> ([], atom "0")
  (* (a variable that was just emptied is None to Snakehead, which says no type of items: it goes through a function that does) *)
  | ("List.rev" | "List.length"), [ { exp_desc = Texp_field (_, _, { lbl_mut = Mutable; _ }); _ } as a ]
  | ("List.rev" | "List.length"), [ { exp_desc = Texp_apply ({ exp_desc = Texp_ident (Path.Pdot (_, "!"), _, _); _ }, _); _ } as a ]
    when tvars a.exp_type [] = [] ->
    let text = ty a.exp_type in
    let whole = whole_of text in
    one (fun a -> call ~k:Const (std_function loc n) [ call ~k:Read whole [ a ] ])
  (* a value of any type that a module which is given holds, as one of the type it is known to have *)
  | "Obj.obj", [ _ ] when Hashtbl.length given > 0 && result <> None ->
    let t = Option.get result in
    let text = ty t and any = builtin "Obj.t" [] in
    let whole = match desc t with
      | T.Tconstr (p, args, _) -> (match type_of_path p with User (m, _, ({ kind = Union cs; _ } as i)) -> union_text m i cs args | _ -> text)
      | _ -> text in
    let cls s = match String.index_opt s '[' with Some i -> String.sub s 0 i | None -> s in
    let f = registered ("cast " ^ text) "cast" (fun n ->
        [ B (strf "def %s(v: %s) -> %s:" n any text,
             (if List.mem "None" (split_union whole) then [ B ("if v is None:", [ L "return None" ]) ] else [])
             @ [ B (strf "if isinstance(v, %s):"
                    (match List.filter (( <> ) "None") (split_union whole) with [ c ] -> cls c | l -> "(" ^ String.concat ", " (List.map cls l) ^ ")"), [ L "return v" ]);
               L ("raise " ^ rt "Unreachable" ^ "()") ]) ]) in
    one (fun v -> call ~k:Const f [ v ])
  | "==", _ -> two (binary (if first_type () = Pointer then "is" else "==") 5)
  | "!=", _ -> two (binary (if first_type () = Pointer then "is not" else "!=") 5)
  | ("<" | "<=" | ">" | ">="), _ ->
    if first_type () = Number || first_type () = Bytes then two (binary n 5)
    else let c = comparer loc (List.hd args).exp_type in two (fun a b -> binary n 5 (call ~k:Const c [ a; b ]) (atom "0"))
  | ("compare" | "String.compare" | "Int.compare" | "Char.compare"), _ ->
    (match first_type () with
     | Number when fst (head (List.hd args).exp_type) = "float" -> two (fun a b -> call ~k:Const (rt "compare_float") [ a; b ])
     | Number -> two (fun a b -> call ~k:Const (rt "compare_int") [ a; b ])
     | Bytes -> two (fun a b -> call ~k:Const (rt "compare_bytes") [ a; b ])
     | _ -> let c = comparer loc (List.hd args).exp_type in two (fun a b -> call ~k:Const c [ a; b ]))
  | ("min" | "max"), _ when first_type () = Number -> two (fun a b -> call ~k:Const n [ a; b ])
  | ("Option.is_some" | "Option.is_none"), [ { exp_desc = Texp_construct (_, { cstr_name = "None"; _ }, _); _ } ] -> ([], atom (if n = "Option.is_none" then "True" else "False"))
  | ("min" | "max"), _ when first_type () = Bytes || first_type () = Pointer ->
    let c = comparer loc (List.hd args).exp_type in two (fun a b -> call ~k:Const (rt (n ^ "_of")) [ a; b; atom c ])
  | "!", [ r ] ->
    (match r.exp_desc with
     | Texp_ident (Path.Pident i, _, _) when (match find_var env i with Some { kind = RefVar; _ } -> true | _ -> false) -> ([], atom ~k:Read (Option.get (find_var env i)).py)
     | _ -> let pre, r = value env r in (pre, atom ~k:(worse Read r.k) (paren 14 r ^ ".v")))
  | ":=", _ -> (stmt env Drop { f with exp_desc = Texp_apply (f, List.map (fun a -> (Asttypes.Nolabel, Some a)) args); exp_type = f.exp_type }, none)
  | ("incr" | "decr"), [ r ] ->
    (match r.exp_desc with
     | Texp_ident (Path.Pident i, _, _) when (match find_var env i with Some { kind = RefVar; _ } -> true | _ -> false) ->
       let x = Option.get (find_var env i) in
       if x.owner != env.f then env.f.nonlocals <- SS.add x.py env.f.nonlocals;
       if Hashtbl.mem small (Ident.unique_name i) then ([ L (x.py ^ if n = "incr" then " += 1" else " -= 1") ], none)
       else ([ L (strf "%s = %s(%s)" x.py (rt (if n = "incr" then "int_succ" else "int_pred")) x.py) ], none)
     | _ -> let pre, r = value env r in (pre @ [ L (strf "%s.v = %s(%s.v)" (paren 14 r) (rt (if n = "incr" then "int_succ" else "int_pred")) (paren 14 r)) ], none))
  | "ref", _ -> one (fun a -> call ~k:Const (rt "Ref") [ a ])
  | ("float_of_int" | "Int64.to_float" | "float"), _ -> one (fun a -> call ~k:Const "float" [ a ])
  | ("int_of_float" | "truncate"), _ -> one (fun a -> call ~k:Read "int" [ a ])
  | ("fabs" | "abs_float" | "Float.abs" | "Int64.abs"), _ -> one (fun a -> call ~k:Const "abs" [ a ])
  | ("~-." | "Float.neg"), _ -> one (fun a -> { a with t = "-" ^ paren 12 a; p = 12 })
  | "ignore", [ a ] -> (stmt env Drop a, none)
  | ("Char.code" | "Char.unsafe_chr" | "Uchar.of_char" | "Uchar.to_int" | "Int64.of_int" | "Int64.to_int" | "Fun.id"), _ -> one (fun a -> a)
  | ("fst" | "snd"), _ -> one (fun a -> atom ~k:a.k (paren 14 a ^ (if n = "fst" then "[0]" else "[1]")))
  | ("String.length" | "Array.length" | "Buffer.length" | "Bytes.length"), _ -> simple (if n = "Buffer.length" then Read else Const) (function [ a ] -> call ~k:Const "len" [ a ] | _ -> assert false)
  | ("String.get" | "String.unsafe_get" | "Array.get" | "Array.unsafe_get" | "Bytes.get" | "Bytes.unsafe_get"), _ ->
    simple Read (function [ a; i ] -> atom ~k:(worse a.k i.k) (paren 14 a ^ "[" ^ i.t ^ "]") | _ -> assert false)
  | ("Array.set" | "Array.unsafe_set" | "Bytes.set" | "Bytes.unsafe_set"), _ -> act (function [ a; i; v ] -> strf "%s[%s] = %s" (paren 14 a) i.t v.t | _ -> assert false)
  | "String.sub", [ _; _; _ ] ->
    simple Const (function
        | [ s; a; n ] when a.k <> Eff && a.p = 14 || int_of_string_opt a.t <> None ->
          let suffix = " - " ^ a.t in
          let stop = if a.t = "0" then n
            else if n.p = 10 && String.ends_with ~suffix n.t then { n with t = String.sub n.t 0 (String.length n.t - String.length suffix); p = 14 }
            else binary "+" 10 a n in
          atom ~k:(kinds [ s; a; n ]) (strf "%s[%s:%s]" (paren 14 s) (if a.t = "0" then "" else a.t) stop.t)
        | l -> call ~k:Const (rt "string_sub") l)
  | "String.contains", _ -> two (fun s c -> binary "in" 5 c s)
  | "In_channel.with_open_bin", [ p; g ] when std_ident g = Some "In_channel.input_all" ->
    let pre, p = value env p in (pre, call (rt "read_file") [ p ])
  | "Out_channel.with_open_bin", [ p; g ] ->
    let pre, p' = value env p in
    (match peel g with
     | [ _ ], Expr body ->
       (match body.exp_desc with
        | Texp_apply (f, [ (_, Some _); (_, Some data) ]) when std_ident f = Some "output_string" ->
          let pd, d = value env data in (pre @ pd, call ~k:Eff (rt "write_file") [ p'; d ])
        | Texp_apply (f, [ (_, Some _); (_, Some data) ]) when std_ident f = Some "Buffer.output_buffer" ->
          let pd, d = value env data in (pre @ pd, call ~k:Eff (rt "write_file") [ p'; call "bytes" [ d ] ])
        | _ -> unsupported loc "Out_channel.with_open_bin with this function")
     | _ -> unsupported loc "Out_channel.with_open_bin with this function")
  (* (the program's own input and output are Python's) *)
  | "flush", [ a ] when List.mem (std_ident a) [ Some "stdout"; Some "stderr" ] -> ([ L (rt "flush_std" ^ "()") ], none)
  | "set_binary_mode_out", [ a; _ ] when List.mem (std_ident a) [ Some "stdout"; Some "stderr" ] -> ([], none)
  (* (by the module that stands for Host_unix, where there is one: a signal's function runs while it waits) *)
  | "In_channel.input_all", [ a ] when std_ident a = Some "stdin" -> ([], call ~k:Eff (of_host "stdin_all") [])
  | "In_channel.input_line", [ a ] when std_ident a = Some "stdin" -> ([], call ~k:Eff (of_host "stdin_line") [])
  (* (a character is its code here; a constant one is written as it is, any other is Char.chr's check) *)
  | "Char.chr", [ { exp_desc = Texp_constant _; _ } ] -> one (fun a -> a)
  | ("string_of_int" | "Int.to_string"), _ -> one (fun a -> call ~k:Const (rt "string_of_int") [ a ])
  | _ ->
    (* functions last, so that the values before them give a lambda its types *)
    (* (what the library declares a function: a function given as a value of any type, Queue.push f q, is a value) *)
    let declared = fst (signature (scheme f)) in
    let last = List.mapi (fun i a -> is_arrow a.exp_type && (List.length declared <> List.length args || is_arrow (List.nth declared i).pty)) args in
    let k = List.length (List.filter not last) in
    let perm = List.mapi (fun i fn -> let before = List.filteri (fun j x -> j < i && x = fn) last in if fn then k + List.length before else List.length before) last in
    let g = std_function loc n in
    let key_ty = match args with _ :: k :: _ -> k.exp_type | _ -> Predef.type_int in
    let args = List.map (fun a -> match a.exp_desc with
        | Texp_construct (_, { cstr_name = "()"; _ }, _) -> None
        (* (Sys.getcwd as a value: fun x -> Sys.getcwd x) *)
        | Texp_ident (Path.Pident i, _, _) when (match Hashtbl.find_opt vars (Ident.unique_name i) with Some { kind = Unit; _ } -> true | _ -> false) -> None
        | _ -> Some a) args in
    if List.mem None args then (let pre, vs = arguments env (List.map (fun a -> (a, false)) (List.filter_map Fun.id args)) in (pre, call g vs))
    else
      let pre, vs = arguments ~perm env (List.map (fun a -> (Option.get a, true)) args) in
      (* (a table's key stays as it is, for the keys it gives back; the text it is bucketed by comes beside it) *)
      let g, pre, vs = if keyed then match vs with
        | tbl :: k :: r ->
          let env, pre, k = if k.k = Const then (env, pre, k) else let env, b, k = spill env "k" key_ty k in (env, pre @ b, k) in
          (* (the OCaml hash of the key, or its text where its type is only known at run time; the text says
             whether two keys are the same, the key itself is what iteration gives back) *)
          (* (a string is its own text: nothing is made to look it up) *)
          (* (an integer is in the hash, above OCaml's bits, and has no text but where it is too long for that) *)
          let whole = class_of key_ty = Number && fst (head key_ty) <> "float" in
          let same = if (not whole) && class_of key_ty = Pointer && hashable [] key_ty then same_key loc key_ty else None in
          let kt = if same <> None then "b\"\"" else if class_of key_ty = Bytes then k.t else if whole then strf "%s(%s)" (rt "int_key_text") k.t
            else try key_text loc key_ty k.t with Unsupported _ -> try part_key_text loc key_ty k.t with Unsupported _ -> strf "%s(%s)" (rt "any_key_text") k.t in
          let h = if whole then call ~k:Const (rt "int_key") [ k ] else match hasher loc key_ty with
            | Some n -> call ~k:Const n [ k ]
            | None -> call ~k:Const (rt "hash_bytes") [ atom kt ] in
          (match same with
           | Some same when n <> "Hashtbl.add" -> (rt ("hashtbl_" ^ String.sub n 8 (String.length n - 8) ^ "_by"), pre, tbl :: k :: h :: atom same :: r)
           | _ -> (g, pre, tbl :: k :: h :: atom kt :: r))
        | _ -> (g, pre, vs) else (g, pre, vs) in
      let quiet = List.exists (fun p -> String.starts_with ~prefix:p n) [ "String."; "Char."; "Uchar."; "Int64."; "List.length"; "List.rev"; "List.mem"; "Filename." ] && not (List.mem true last) in
      (pre, call ~k:(if quiet then Const else Eff) g vs)

(* formats: Printf's and Format's, whose text is read where it is written or at run time *)
and std_printf env loc n args : block * pe =
  match n, args with
  | "Printf.sprintf", fmt :: rest ->
    let pre, vs = arguments env (List.map (fun a -> (a, false)) rest) in
    let pm, msg = match format_text fmt with Some _ -> ([], message env fmt vs) | None -> dynamic_message env fmt vs in
    (pre @ pm, msg)
  | "Printf.eprintf", fmt :: rest ->
    let pre, vs = arguments env (List.map (fun a -> (a, false)) rest) in
    let pm, msg = match format_text fmt with Some _ -> ([], message env fmt vs) | None -> dynamic_message env fmt vs in
    (pre @ pm, { t = strf "%s(%s)" (rt "eprintf_bytes") msg.t; p = 14; k = Eff })
  | "Printf.bprintf", buf :: fmt :: rest ->
    let pb, b = value env buf in
    let pre, vs = arguments env (List.map (fun a -> (a, false)) rest) in
    let pm, msg = match format_text fmt with Some _ -> ([], message env fmt vs) | None -> dynamic_message env fmt vs in
    (pb @ pre @ pm, { t = strf "%s.extend(%s)" (paren 14 b) msg.t; p = 14; k = Eff })
  | "Printf.ksprintf", k :: fmt :: rest ->
    let pre, vs = arguments env (List.map (fun a -> (a, false)) rest) in
    let msg = message env fmt vs in
    (match peel k with
     | [ { pat = Some p; _ } ], Expr body ->
       let env, b = destructure env p msg in
       if is_never body then (pre @ b @ stmt env Drop body, none) else let pre', v = value env body in (pre @ b @ pre', v)
     | _ when List.mem (std_ident k) [ Some "failwith"; Some "invalid_arg" ] ->
       (pre @ [ L (strf "raise %s(%s)" (rt (if std_ident k = Some "failwith" then "Failure" else "InvalidArgument")) msg.t) ], none)
     | _ -> let pk, k = value env k in (pk @ pre, call (paren 14 k) [ msg ]))
  | "Printf.printf", fmt :: rest ->
    let pre, vs = arguments env (List.map (fun a -> (a, false)) rest) in
    let pm, msg = match format_text fmt with Some _ -> ([], message env fmt vs) | None -> dynamic_message env fmt vs in
    (pre @ pm, call ~k:Eff (rt "print_bytes") [ msg ])
  (* Format's own formats: boxes and breaks are directives in the text, read at run time *)
  | ("Format.asprintf" | "Format.printf" | "Format.eprintf" | "Format.fprintf"), _ ->
    let out, fmt, rest = match n, args with
      | "Format.fprintf", out :: fmt :: rest -> (Some out, fmt, rest)
      | _, fmt :: rest -> (None, fmt, rest)
      | _ -> unsupported loc "%s without a format" n in
    (match format_text fmt with
     | None -> unsupported loc "%s with a format that is not written out" n
     | Some text ->
       let pre, vs = arguments env (List.map (fun a -> (a, false)) rest) in
       let pl, l = object_list env vs in
       let f = atom (bytes_literal text) in
       (match out with
        | Some out ->
          let po, o = value env out in
          (po @ pre @ pl, call ~k:Eff (rt "format_fprintf") [ o; f; l ])
        | None ->
          let g = match n with "Format.asprintf" -> rt "format_asprintf" | "Format.printf" -> rt "format_printf" | _ -> rt "format_eprintf" in
          (pre @ pl, call ~k:Eff g [ f; l ])))
  | _ -> unsupported loc "%s with this format" n

(* the collections: lists, arrays, buffers, queues, stacks, results, and a table's hash *)
and std_collections ?result env loc n f args : block * pe =
  let simple k g = let pre, vs = arguments env (List.map (fun a -> (a, false)) args) in let v = g vs in (pre, { v with k = worse k v.k }) in
  let one g = simple Const (function [ a ] -> g a | _ -> unsupported loc "%s with other arguments" n) in
  let act g = let pre, vs = arguments env (List.map (fun a -> (a, false)) args) in (pre @ [ L (g vs) ], none) in
  match n, args with
  | "Queue.create", _ ->
    let t = match result with Some r -> (match desc r with T.Tconstr (_, [ a ], _) -> ty_arg a | _ -> "object") | None -> "object" in
    ([], call ~k:Eff (generic (rt "Queue") [ t ]) [ atom "[]" ])
  | "Stack.create", _ ->
    let t = match result with Some r -> (match desc r with T.Tconstr (_, [ a ], _) -> ty_arg a | _ -> "object") | None -> "object" in
    ([], call ~k:Eff (generic (rt "Stack") [ t ]) [ atom "[]" ])
  | "Hashtbl.create", _ ->
    (* (the table is made where its types are written: the bucket array of OCaml's size; the size is the last
       argument, a ?random: before it) *)
    let n = List.hd (List.rev args) in
    let k = match desc (snd (signature f.exp_type)) with T.Tconstr (_, l, _) -> l | _ -> [] in
    let ky, vy = match k with [ a; b ] -> (ty_arg a, ty_arg b) | _ -> ("object", "object") in
    let pre, v = value env n in
    let s = fresh_temp env "size" "int" in
    let b = fresh_temp env "buckets" (strf "list[%s[%s, %s] | None]" (rt "Binding") ky vy) in
    (pre @ [ L (strf "%s = %s(%s)" s (rt "hashtbl_size") v.t);
             L (strf "%s: list[%s[%s, %s] | None] = [None] * %s" b (rt "Binding") ky vy s) ],
     call ~k:Eff (generic (rt "Hashtbl") [ ky; vy ]) [ atom "0"; atom b; atom s ])
  | "Array.make", _ -> simple Read (function [ n; x ] -> binary "*" 11 (atom ("[" ^ x.t ^ "]")) n | _ -> assert false)
  | "Buffer.create", _ -> ([], { (call "bytearray" []) with k = Eff })
  | "Buffer.add_char", _ -> act (function [ b; c ] -> strf "%s.append(%s)" (paren 14 b) c.t | _ -> assert false)
  | ("Buffer.add_string" | "Buffer.add_buffer"), _ -> act (function [ b; s ] -> strf "%s.extend(%s)" (paren 14 b) s.t | _ -> assert false)
  | "Buffer.contents", _ -> simple Read (function [ b ] -> call ~k:Const "bytes" [ b ] | _ -> assert false)
  | "Buffer.clear", _ -> act (function [ b ] -> strf "%s.clear()" (paren 14 b) | _ -> assert false)
  (* (integers and strings by OCaml's own order: Python's) *)
  | ("List.sort" | "List.stable_sort" | "List.fast_sort" | "List.sort_uniq"), [ _; l ] ->
    let pre, l = value env l in
    let of_type = (match desc (List.nth args 1).exp_type with T.Tconstr (_, [ a ], _) when fst (head a) = "int" -> "_int" | _ -> "_text") in
    (pre, call ~k:Read (rt ((if n = "List.sort_uniq" then "list_sort_uniq" else "list_sort") ^ of_type)) [ l ])
  (* (of the list with nothing in it, which has no items' type: a function's argument, where it is written at its call) *)
  | ("List.mem" | "List.memq"), [ x; { exp_desc = Texp_construct (_, { cstr_name = "[]"; _ }, []); _ } ] ->
    let pre, v = value env x in
    ((if v.k = Const then pre else pre @ [ L v.t ]), atom "False")
  | ("List.mem" | "List.memq" | "List.assoc_opt" | "List.assq_opt" | "List.assoc" | "List.assq" | "List.mem_assoc" | "List.mem_assq" | "List.remove_assoc"), [ x; _ ] ->
    let t = x.exp_type in
    let same = String.ends_with ~suffix:"q" n || String.starts_with ~prefix:"List.assq" n in
    let pre, vs = arguments env (List.map (fun a -> (a, false)) args) in
    let x', l = match vs with [ x; l ] -> (x, l) | _ -> assert false in
    let env, keep, x' = if x'.k = Const && not (String.contains x'.t '(') then (env, [], x') else spill env "x" t x' in
    let name = if x'.t = "y" then "z" else "y" in
    let test = if same && class_of t = Pointer && same_object t <> None then call ~k:Read (Option.get (same_object t)) [ atom name; x' ]
      else if x'.t = "None" || (same && class_of t = Pointer) then binary "is" 5 (atom name) x' else binary "==" 5 (atom name) x' in
    let of_type = match fst (head t) with "int" -> Some "_int" | "string" -> Some "_text" | _ -> None in
    if of_type <> None then
      (* (of integers and strings: no function to ask) *)
      let g = match n with "List.mem" | "List.memq" -> "list_mem" | "List.assoc_opt" | "List.assq_opt" -> "list_assoc_opt" | "List.assoc" | "List.assq" -> "list_assoc" | "List.remove_assoc" -> "list_remove_assoc" | _ -> "list_mem_assoc" in
      (pre @ keep, call ~k:Read (rt (g ^ Option.get of_type)) [ l; x' ])
    else
    let g = match n with "List.mem" | "List.memq" -> "list_exists" | "List.assoc_opt" | "List.assq_opt" -> "list_assoc_opt" | "List.assoc" | "List.assq" -> "list_assoc" | "List.remove_assoc" -> "list_remove_assoc" | _ -> "list_mem_assoc" in
    (pre @ keep, call ~k:Read (rt g) [ l; { t = strf "lambda %s: %s" name test.t; p = 0; k = Const } ])
  | ("Result.is_ok" | "Result.is_error"), [ r ] ->
    let t = r.exp_type in
    let pre, v = value env r in
    let env, keep, v = spill env "r" t v in
    (pre @ keep, { t = strf "isinstance(%s, %s)" (paren 0 v) (rt (if n = "Result.is_ok" then "Ok" else "Error")); p = 14; k = Read })
  | ("Result.map" | "Result.map_error" | "Result.bind"), [ fn; r ] ->
    (* (the result is named, with its union's type: that is where the error's type is known from) *)
    let t = r.exp_type in
    let pre, vs = arguments env [ (r, false); (fn, true) ] in
    (match vs with
     | [ r; fn ] ->
       let env, keep, r = spill env "r" t r in
       let g = match n with "Result.map" -> "result_map" | "Result.map_error" -> "result_map_error" | _ -> "result_bind" in
       (pre @ keep, call ~k:Eff (rt g) [ r; fn ])
     | _ -> assert false)
  | "Array.mem", [ x; _ ] ->
    let pre, vs = arguments env (List.map (fun a -> (a, false)) args) in
    let x', l = match vs with [ x; l ] -> (x, l) | _ -> assert false in
    (pre, call ~k:Read (rt "array_mem") [ x'; l; { t = "lambda e, x: e == x"; p = 0; k = Const } ])
  | "Hashtbl.hash", [ x ] ->
    let pre, v = value env x in
    (match hasher loc x.exp_type with
     | Some n -> (pre, call ~k:Const n [ v ])
     | None ->
       let kt = try key_text loc x.exp_type v.t with Unsupported _ -> "" in
       (* (a value that may hold itself: as OCaml, only so much of it is looked at) *)
       let kt = if kt <> "" then kt else Option.value (brief_text loc 3 x.exp_type v.t) ~default:"" in
       (pre, if kt = "" then call ~k:Const (rt "hash_any") [ v ] else call ~k:Const (rt "hash_bytes") [ atom kt ]))
  | _ -> unsupported loc "%s with these arguments" n

(* a constructor's value: a class, a list's cons, an option's Some *)
and value_construct env e (c : T.constructor_description) args : block * pe =
  let loc = e.exp_loc in
  match c.cstr_name, args with
     | "()", [] -> ([], none)
     | "true", [] -> ([], atom "True") | "false", [] -> ([], atom "False")
     | "None", [] when fst (head e.exp_type) = "option" -> ([], none)
     | "[]", [] -> ([], none)
     | "Some", [ a ] when fst (head e.exp_type) = "option" -> let pre, vs = arguments env [ (as_arg a, false) ] in (pre, call ~k:Const (of_union "Some" e.exp_type a) vs)
     | "::", _ when (match items e with Some (_ :: _ :: _) -> true | _ -> false) ->
       let l = Option.get (items e) in
       let pre, vs = arguments env (List.map (fun a -> (a, false)) l) in
       if List.length l <= 8 && not (List.exists narrow l) then
         (pre, List.fold_right (fun v rest -> call ~k:Const (rt "Cons") [ v; rest ]) vs none)
       else
       let whole = { t = "[" ^ String.concat ", " (List.map (paren 0) vs) ^ "]"; p = 14; k = kinds vs } in
       if List.exists narrow l then
         let n = fresh_temp env "items" "list" in
         (pre @ [ L (strf "%s: list[%s] = %s" n (ty_arg (List.hd l).exp_type) whole.t) ], call ~k:Const (rt "of_array") [ atom n ])
       else (pre, call ~k:Const (rt "of_array") [ whole ])
     | "Nil", [] when fst (head e.exp_type) = "Stdlib.Seq.node" -> ([], none)
     | "Cons", [ a; _ ] when fst (head e.exp_type) = "Stdlib.Seq.node" ->
       let pre, vs = arguments env (List.map (fun a -> (a, false)) args) in (pre, call ~k:Const (of_union "Cons" e.exp_type a) vs)
     | "::", l -> let pre, vs = arguments env (List.map (fun a -> (a, false)) l) in (pre, call ~k:Const (of_union "Cons" e.exp_type (List.hd l)) vs)
     | _, [] when (match c.cstr_tag with Cstr_extension _ -> false | _ -> true) -> let _, s = ctor_ref loc c in ([], atom (Option.get s))
     (* (C { r with f = x }, r being an inline record of the same constructor: its object with what changes) *)
     | _, [ { exp_desc = Texp_record { fields; extended_expression = Some r; _ }; _ } ] when c.cstr_inlined <> None ->
       let l = Array.to_list fields |> List.filter_map (fun ((l : T.label_description), d) -> match d with Overridden (_, e) -> Some (field l.lbl_name, e) | Kept _ -> None) in
       let pr, r' = value env r in
       let env, keep, r' = if String.contains r'.t '.' || String.contains r'.t '(' then spill env "r" e.exp_type r' else (env, [], r') in
       let pre, vs = arguments env (List.map (fun (_, a) -> (a, false)) l) in
       (pr @ keep @ pre, call ~k:Const (std "replace") (r' :: List.map2 (fun (n, _) v -> { v with t = n ^ "=" ^ v.t }) l vs))
     | _ ->
       let args = match args with [ { exp_desc = Texp_record { fields; extended_expression = None; _ }; _ } ] when c.cstr_inlined <> None ->
         Array.to_list fields |> List.map (fun (_, d) -> match d with Overridden (_, e) -> e | Kept _ -> assert false) | l -> l in
       let args = if List.mem c.cstr_name [ "Ok"; "Error"; "Left"; "Right" ] && List.length (snd (head e.exp_type)) = 2 then List.map as_arg args else args in
       let pre, vs = arguments env (List.map (fun a -> (a, false)) args) in
       let cls = match snd (head e.exp_type), args with
         | [ t; _ ], [ a ] when c.cstr_name = "Ok" && narrow a -> generic (rt "Ok") [ ty_arg t ]
         | [ _; t ], [ a ] when c.cstr_name = "Error" && narrow a -> generic (rt "Error") [ ty_arg t ]
         (* (one of a union's classes where the type's variable is the union: Finished (Text s)) *)
         | _ when List.exists narrow args -> generic (fst (ctor_ref loc c)) (ctor_types e.exp_type c)
         | _ -> fst (ctor_ref loc c) in
       (pre, call ~k:Const cls vs)

(* a record's value, over the fields given and (`{ r with .. }`) the record it starts from *)
and value_record env e fields extended : block * pe =
  let loc = e.exp_loc in
  match extended with
  | None ->
    let c, names = record_of loc e.exp_type in
    let l = Array.to_list fields |> List.map (fun ((l : T.label_description), d) -> match d with Overridden (_, e) -> (List.assoc l.lbl_name names, e) | Kept _ -> assert false) in
    let pre, vs = arguments env (List.map (fun (_, a) -> (a, false)) l) in
    (pre, call ~k:Const c (List.map2 (fun (n, _) v -> { v with t = n ^ "=" ^ v.t }) l vs))
  | Some r ->
    let _, names = record_of loc e.exp_type in
    let l = Array.to_list fields |> List.filter_map (fun ((l : T.label_description), d) -> match d with Overridden (_, e) -> Some (List.assoc l.lbl_name names, e) | Kept _ -> None) in
    let pr, r' = value env r in
    let env, pr, r' = if String.contains r'.t '.' || String.contains r'.t '(' then let env, b, r' = spill env "r" r.exp_type r' in (env, pr @ b, r') else (env, pr, r') in
    let pre, vs = arguments env (List.map (fun (_, a) -> (a, false)) l) in
    (pr @ pre, call ~k:Const (std "replace") (r' :: List.map2 (fun (n, _) v -> { v with t = n ^ "=" ^ v.t }) l vs))

(* -- values ---------------------------------------------------------------------------------- *)

and value env e : block * pe =
  let e = plain_call e in
  let env = { env with tail = None } in
  let loc = e.exp_loc in
  let through hint =
    (* statements that leave the value in a variable *)
    let t = ty e.exp_type in
    let n = fresh_temp env hint t in
    (stmt (enter env n) (Set (n, t, ref true)) e, atom n) in
  let raw = !raw_staged in
  raw_staged := false;
  match e.exp_desc with
  | _ when is_never e -> (stmt env Drop e, none)
  (* handed on as a value: a function of all the parameters, as its type says. That is one that does what it does later, so it is
     for what writes to a buffer alone, which is given with the rest *)
  | Texp_ident _ when not raw && staged e <> None ->
    (match desc (after (Option.get (staged e)) e.exp_type) with
     | T.Tarrow (_, b, r, _) when fst (head b) = "Stdlib.Buffer.t" && is_unit r -> ()
     | _ -> unsupported loc "a function as a value that does something before it gives a function");
    let ps, res = signature e.exp_type in
    closure env ~lam:true "fn" (make_function loc e.exp_env (List.map (fun p -> (p.lbl, p.pty)) ps) res (fun l -> { e with exp_desc = Texp_apply (e, List.map2 (fun p x -> (p.lbl, Some x)) ps l) })) e.exp_type
  | Texp_ident (Path.Pident i, _, _) when Hashtbl.mem vars (Ident.unique_name i) ->
    let v = Option.get (find_var env i) in ([], atom v.py)
  | Texp_ident (Path.Pident i, _, _) ->
    (match Hashtbl.find_opt !out_mod.stamps (Ident.unique_name i) with
     | Some n -> ([], atom (variant !out_mod n e.exp_type))
     | None ->
       if Hashtbl.mem !out_mod.valiases (Ident.unique_name i) then named env loc e (vflat (Path.Pident i))
       else match Hashtbl.find_opt !out_mod.included_values (Ident.name i) with
         | Some (oi, py) -> ([], atom (qualify oi py))
         | None -> unsupported loc "the name %s" (Ident.name i))
  | Texp_ident (p, _, _) ->
    (match functor_of_path p with
     | Some (_, fa, "empty") when fa.fkind <> FHt ->
       (* (an empty list written out, with its type: the port's checker has nothing else to infer it from) *)
       let tt = ty e.exp_type in
       if String.contains tt '[' then
         let n = fresh_temp env "empty" tt in
         ([ L (strf "%s: %s = []" n tt) ], atom n)
       else ([], atom "[]")
     | Some _ when is_arrow e.exp_type -> value env (eta_functor e)
     | Some (_, _, op) -> unsupported loc "the functor's %s" op
     | None -> named env loc e (vflat p))
  | Texp_constant c -> ([], const_expr loc c)
  | Texp_construct (_, c, args) -> value_construct env e c args
  | Texp_variant (tag, None) -> ([], atom (poly_class tag false ^ "_"))
  | Texp_variant (tag, Some a) -> let pre, vs = arguments env [ (a, false) ] in (pre, call ~k:Const (if narrow a then generic (poly_class tag true) [ ty_arg a.exp_type ] else poly_class tag true) vs)
  | Texp_tuple l ->
    let pre, vs = arguments env (List.map (fun a -> (a, false)) l) in
    (pre, { t = "(" ^ String.concat ", " (List.map (paren 0) vs) ^ ")"; p = 14; k = kinds vs })
  | Texp_array [] -> let n = fresh_temp env "empty" "list" in ([ L (strf "%s: %s = []" n (ty e.exp_type)) ], atom n)
  | Texp_array l -> let pre, vs = arguments env (List.map (fun a -> (a, false)) l) in (pre, atom ~k:(worse Read (kinds vs)) ("[" ^ String.concat ", " (List.map (paren 0) vs) ^ "]"))
  | Texp_record { fields; extended_expression; _ } -> value_record env e fields extended_expression
  | Texp_field (r, _, l) ->
    let pre, r' = value env r in
    (pre, atom ~k:(if l.lbl_mut = Mutable then worse Read r'.k else r'.k) (paren 14 r' ^ "." ^ field_name loc l))
  | Texp_ifthenelse (_, a, Some b) when not (is_never a || is_never b || is_unit e.exp_type || (simple a && simple b)) -> through "t"
  | Texp_ifthenelse (c, a, Some b) when not (is_never a || is_never b) ->
    let pc, c' = value env c in
    let pa, a' = value env a in
    let pb, b' = value env b in
    if nothing pa && nothing pb && not (is_unit e.exp_type) then (pc, { t = strf "%s if %s else %s" (paren 2 a') (paren 2 c') (paren 1 b'); p = 1; k = kinds [ c'; a'; b' ] })
    else through "t"
  | Texp_function _ -> closure env ~lam:false "fn" e e.exp_type
  | Texp_apply _ when !opening && env.f.parent <> None && opened e <> None -> if is_unit e.exp_type then (stmt env Drop e, none) else through "t"
  | Texp_apply (f, args) when not (std_ident f = Some "Fun.protect" && List.length args = 2) -> apply ~result:e.exp_type env f args
  | Texp_let (r, vbs, b) -> let env, pre = bindings env r vbs b in let pre', v = value env b in (pre @ pre', v)
  | Texp_letmodule (Some id, _, _, m, b) ->
    (* let module B = Syntax.Bigint in ..: B is another name, as a module at the top is; a functor's too *)
    (match (unconstraint m).mod_desc with
     | Tmod_ident (p, _) ->
       Hashtbl.replace !out_mod.aliases (Ident.unique_name id) p;
       Hashtbl.replace !out_mod.aliases (Ident.name id) p;
       value env b
     | _ ->
       (match fkind_of m, functor_arg m with
        | Some fk, Some farg ->
          let f = { fkind = fk; farg; fcmp = None } in
          Hashtbl.replace !out_mod.functors (Ident.unique_name id) f;
          Hashtbl.replace !out_mod.functors (Ident.name id) f;
          List.iter (fun (d : Typedtree.type_declaration) -> Hashtbl.replace !out_mod.locals (Ident.unique_name d.typ_id) d.typ_type) (argument_types farg);
          value env b
        | _ -> unsupported loc "a local module"))
  | Texp_open (_, b) -> value env b
  | Texp_sequence (a, b) -> let pre = stmt env Drop a in let pre', v = value env b in (pre @ pre', v)
  | Texp_match (s, [ c ], [], Total) when c.c_guard = None && (match split_pattern c.c_lhs with
      (* an or-pattern is Python's, for each alternative binds what it matched *)
      [ (Some p, None) ] -> (match p.pat_desc with Tpat_or _ -> false | _ -> irrefutable p) | _ -> false) ->
    let pre, s' = scrutinee env s in
    let p = match split_pattern c.c_lhs with [ (Some p, None) ] -> p | _ -> assert false in
    let env, b = destructure env p s' in
    let pre', v = value env c.c_rhs in (pre @ b @ pre', v)
  | Texp_lazy a ->
    let t = fresh_temp env "make" "def" in
    let inner = { env with f = new_scope (Some env.f) } in
    let b = stmt inner Ret a in
    ([ B (strf "def %s() -> %s:" t (ty a.exp_type), nonlocal_line env inner @ b) ], call ~k:Const (rt "Lazy") [ atom t; none ])
  | Texp_apply (f, args) when full args && std_ident f = Some "Fun.protect" ->
    if is_unit e.exp_type then (stmt env Drop e, none) else through "t"
  | (Texp_while _ | Texp_for _ | Texp_setfield _) -> (stmt env Drop e, none)
  | _ when is_unit e.exp_type && (match e.exp_desc with Texp_match _ | Texp_try _ | Texp_ifthenelse _ -> true | _ -> false) -> (stmt env Drop e, none)
  | Texp_match _ | Texp_try _ | Texp_ifthenelse _ -> through "t"
  | Texp_assert (c, _) -> let pre, c = value env c in (pre @ [ L ("assert " ^ c.t) ], none)
  | _ -> unsupported loc "this expression"

and named env loc e path = match path with
     | "Stdlib" :: _ when is_arrow e.exp_type && (match e.exp_desc with Texp_ident _ -> not (std_defined (Option.get (std_ident e))) | _ -> false) -> value env (eta e)
     | "Stdlib" :: l -> ([], atom (std_function loc (String.concat "." l)))
     (* Unix and Lexing are libraries beside the standard one; their functions are named as the others *)
     | (("Unix" | "Lexing") as lib) :: (_ :: _ as l) -> ([], atom (std_function loc (lib ^ "." ^ String.concat "." l)))
     | l when value_of !out_mod (String.concat "." l) <> None ->
       let m, py = Option.get (value_of !out_mod (String.concat "." l)) in
       ([], atom (qualify m (variant m py e.exp_type)))
     | m :: (_ :: _ as l) when Hashtbl.mem units m ->
       let i = load m and n = String.concat "." l in
       (match value_of i n with Some (oi, py) -> ([], atom (qualify oi (variant oi py e.exp_type))) | None -> unsupported loc "the name %s.%s" m n)
     | l -> unsupported loc "the name %s" (String.concat "." l)

(* Cons or Some of a value that says less than its type (a constructor of several): the type is written *)
and of_union c t item = match snd (head t) with
  | [ a ] when narrow item -> generic (rt c) [ ty_arg a ]
  | _ -> rt c

(* -- match ------------------------------------------------------------------------------------ *)

and irrefutable (p : pattern) = match p.pat_desc with
  | Tpat_any | Tpat_var _ -> true
  | Tpat_alias (q, _, _, _) -> irrefutable q
  | Tpat_tuple l -> List.for_all irrefutable l
  | Tpat_record (l, _) -> List.for_all (fun (_, _, q) -> irrefutable q) l
  | Tpat_construct (_, { cstr_name = "()"; _ }, _, _) -> true
  (* one side of an or-pattern that takes everything takes everything *)
  | Tpat_or (a, b, _) -> irrefutable a || irrefutable b
  | _ -> false

(* the values' pattern and the exceptions' *)
(* A case of a computation: its value patterns, and its exception patterns (an or-pattern may hold both) *)
and split_pattern (p : computation general_pattern) : (pattern option * pattern option) list = match p.pat_desc with
  | Tpat_value v -> [ (Some (v :> pattern), None) ]
  | Tpat_exception q -> [ (None, Some q) ]
  | Tpat_or (a, b, _) ->
    (match split_pattern a, split_pattern b with
     | [ (Some a, None) ], [ (Some b, None) ] -> [ (Some { a with pat_desc = Tpat_or (a, b, None) }, None) ]
     | [ (None, Some a) ], [ (None, Some b) ] -> [ (None, Some { a with pat_desc = Tpat_or (a, b, None) }) ]
     | l, r -> l @ r)

and match_ env d loc s cs partial =
  let parts = List.concat_map (fun c -> List.map (fun (v, x) -> (v, x, c)) (split_pattern c.c_lhs)) cs in
  let vals = List.filter_map (fun (v, _, c) -> Option.map (fun v -> (v, c.c_guard, c.c_rhs)) v) parts in
  let excs = List.filter_map (fun (_, x, c) -> Option.map (fun x -> { c_lhs = x; c_cont = None; c_guard = c.c_guard; c_rhs = c.c_rhs }) x) parts in
  if excs = [] then
    let pre, s' = scrutinee { env with tail = None } s in
    (* a union's value is named, with its type: a check of one constructor is not a check of the other *)
    let pre, s', env' = if String.contains (ty s.exp_type) '|' then
        let env', keep, v = spill { env with tail = None } "t" s.exp_type s' in (pre @ keep, v, { env' with tail = env.tail })
      else (pre, s', env) in
    let env = env' in
    (* a call's value whose items the patterns look into: named, for its type to be seen *)
    let nested = List.exists (fun ((p : pattern), _, _) -> match p.pat_desc with
        | Tpat_construct (_, _, l, _) -> List.exists (fun (q : pattern) -> match q.pat_desc with Tpat_construct _ | Tpat_variant _ | Tpat_record _ -> true | _ -> false) l
        | _ -> false) vals in
    if nested && snd (head s.exp_type) <> [] && String.contains s'.t '(' && not (String.starts_with ~prefix:"(" s'.t) then
      let env', keep, s' = spill { env with tail = None } "t" s.exp_type s' in
      pre @ keep @ cases_ { env' with tail = env.tail } d loc s' vals partial
    else pre @ cases_ env d loc s' vals partial
  else begin
    let t = ty s.exp_type in
    let n = fresh_temp env "t" t in
    let env' = { (enter env n) with tail = None } in
    let env_t = enter env n in
    let set, v = if is_unit s.exp_type then (Drop, none) else (Set (n, t, ref true), atom n) in
    [ B ("try:", stmt env' set s) ] @ handlers env_t d excs @ [ B ("else:", cases_ env_t d loc v vals partial) ]
  end

and try_ env d b cs =
  let body = stmt { env with tail = None } d b in
  B ("try:", body) :: handlers env d cs @ leave env d body

(* The end of a body that was written as if in no loop (a `try`'s: a call there is not the last thing done): a function
   that returns nothing still has to leave its loop there *)
and leave env d body = if d = Done && not (exits body) then finish env d none else []

(* the classes of the exceptions a pattern takes *)
and exn_classes (p : pattern) : string list = match p.pat_desc with
  | Tpat_or (a, b, _) -> exn_classes a @ exn_classes b
  | Tpat_construct (_, k, _, _) ->
    let n = fst (ctor_ref p.pat_loc k) in if k.cstr_name = "Invalid_argument" then [ n; "IndexError" ] else [ n ]
  | Tpat_any | Tpat_var _ -> [ "Exception" ]
  | Tpat_alias (q, _, _, _) -> exn_classes q
  | _ -> unsupported p.pat_loc "this pattern of an exception"

and handlers env d cs : block =
  (* (Failure m | Sys_error m: a clause for each, for each reads what it holds by its own class) *)
  let rec apart (p : pattern) = match p.pat_desc with
    | Tpat_or (a, b, _) when pat_bound_idents p <> [] -> apart a @ apart b
    | _ -> [ p ] in
  let cs = List.concat_map (fun c -> List.map (fun p -> { c with c_lhs = p }) (apart c.c_lhs)) cs in
  let rec tests (p : pattern) = match p.pat_desc with
    | Tpat_construct (_, _, l, _) -> not (List.for_all irrefutable l)
    | Tpat_or (a, b, _) -> tests a || tests b
    | Tpat_alias (q, _, _, _) -> tests q
    | _ -> false in
  let takes c c' = let l = exn_classes c.c_lhs and l' = exn_classes c'.c_lhs in List.mem "Exception" l || List.exists (fun k -> k = "Exception" || List.mem k l) l' in
  let rec goes_on = function c :: later -> ((c.c_guard <> None || tests c.c_lhs) && List.exists (takes c) later) || goes_on later | [] -> false in
  if goes_on cs then begin
    (* where a case's condition does not hold, or its pattern, OCaml goes on to the later ones, which another `except` would
       not be: all of them in one, as the cases of a match *)
    let l = List.sort_uniq compare (List.concat_map (fun c -> exn_classes c.c_lhs) cs) in
    let hd = if List.mem "Exception" l then "Exception" else match l with [ x ] -> x | l -> "(" ^ String.concat ", " l ^ ")" in
    let n = fresh env "e" "exn" in
    let env = enter env n in
    [ B (strf "except %s as %s:" hd n, cases_ ~otherwise:[ L "raise" ] env d (List.hd cs).c_lhs.pat_loc (atom n) (List.map (fun c -> (c.c_lhs, c.c_guard, c.c_rhs)) cs) Partial) ]
  end else
  match cs with
  | [] -> []
  | c :: later ->
      let classes = exn_classes in
      let l = classes c.c_lhs in
      let hd = match l with [ x ] -> x | l -> "(" ^ String.concat ", " l ^ ")" in
      let plain = match c.c_lhs.pat_desc with
        | Tpat_any -> true
        | Tpat_construct (_, _, ps, _) -> List.for_all (fun p -> p.pat_desc = Tpat_any) ps
        | Tpat_or _ -> true | _ -> false in
      (if plain && c.c_guard = None then [ B ("except " ^ hd ^ ":", stmt env d c.c_rhs) ]
      else begin
        (* (a pattern that not every value is of: looked at in a match, whose other way is the later cases') *)
        let tried = ref [] in
        let payload env n ps =
          let env, b = List.fold_left (fun (env, (b, i)) p -> let env, b' = if p.pat_desc = Tpat_any then (env, []) else
              if irrefutable p then destructure env p (atom (strf "%s.a%d" n i)) else (tried := !tried @ [ (p, strf "%s.a%d" n i) ]; (env, [])) in (env, (b @ b', i + 1))) (enter env n, ([], 0)) ps in
          (env, fst b) in
        let env, n, b = match c.c_lhs.pat_desc with
          | Tpat_var (id, _, _) -> let env, n = bind env id "exn" in (env, n, [])
          | Tpat_construct (_, _, ps, _) -> let n = fresh env "e" "exn" in let env, b = payload env n ps in (env, n, b)
          (* E _ as e: the name is the exception itself, and its arguments are read too *)
          | Tpat_alias (q, id, _, _) ->
            let n = fresh env "e" "exn" in
            Hashtbl.replace vars (Ident.unique_name id) { py = n; owner = env.f; kind = Plain };
            let env, b = match q.pat_desc with
              | Tpat_construct (_, _, ps, _) -> payload (enter env n) n ps
              | _ -> (enter env n, []) in
            (env, n, b)
          (* E _ | F _: no alternative binds anything, so the exception itself is enough *)
          | Tpat_or _ when pat_bound_idents c.c_lhs = [] -> let n = fresh env "e" "exn" in (enter env n, n, [])
          | _ -> unsupported c.c_lhs.pat_loc "this pattern of an exception" in
        (* (no later case takes it) *)
        let otherwise _ = [ L "raise" ] in
        let guarded env = match c.c_guard with
          | None -> stmt env d c.c_rhs
          | Some g -> let pre, g = value { env with tail = None } g in pre @ if_ g (stmt env d c.c_rhs) (otherwise env) in
        let body = List.fold_left (fun body (p, v) env ->
            let env' = ref env and guards = ref [] in
            let text = pattern env' guards p in
            let guard = if !guards = [] then "" else " if " ^ String.concat " and " !guards in
            [ B ("match " ^ v ^ ":", [ B (strf "case %s%s:" text guard, body !env'); B ("case _:", otherwise env) ]) ]) guarded (List.rev !tried) env in
        [ B (strf "except %s as %s:" hd n, b @ body) ]
      end) @ handlers env d later

and cases_ ?otherwise env d loc (s : pe) (cs : (pattern * expression option * expression) list) partial : block =
  (* (a name in two tuples of an or-pattern has a type of its own in each to Snakehead: two cases, where the body is small) *)
  let few e = let n = ref 0 in iter_exprs (fun _ -> incr n; true) e; !n <= 100 in
  let rec apart ((p : pattern), g, e) = match p.pat_desc with
    | Tpat_or (({ pat_desc = Tpat_tuple _ | Tpat_or _; _ } as a), ({ pat_desc = Tpat_tuple _ | Tpat_or _; _ } as b), _) when pat_bound_idents p <> [] && few e -> apart (a, g, e) @ apart (b, g, e)
    (* (nor does it read a field of two exceptions' classes in one case) *)
    | Tpat_or (a, b, _) when fst (head p.pat_type) = "exn" && pat_bound_idents p <> [] -> apart (a, g, e) @ apart (b, g, e)
    | _ -> [ (p, g, e) ] in
  let cs = List.concat_map apart cs in
  let bool_match = List.for_all (fun ((p : pattern), g, _) -> g = None && match p.pat_desc with Tpat_construct (_, { cstr_name = "true" | "false"; _ }, _, _) | Tpat_any -> true | _ -> false) cs in
  match cs with
  | [ (p, None, e) ] when irrefutable p && (match p.pat_desc with Tpat_or _ -> false | _ -> true) ->
    let env', b = destructure { env with tail = None } p s in b @ stmt { env' with tail = env.tail } d e
  | [ (p, _, a); (_, _, b) ] when bool_match ->
    let yes = match p.pat_desc with Tpat_construct (_, { cstr_name = "true"; _ }, _, _) -> true | _ -> false in
    let a = stmt env d a and b = stmt env d b in
    if yes then if_ s a b else if_ s b a
  | _ ->
    let before = ref [] in
    let n = List.length cs in
    let one i ((p : pattern), g, e) =
      let env' = ref env and guards = ref [] in
      (* (what the cases above leave of a union is a type of its own to Snakehead, and so is the name for it) *)
      let text = match p.pat_desc with
        | Tpat_var (id, _, _) when i > 0 && has_union (ty p.pat_type) -> bind_pattern ~part:(incr count; strf " but %d" !count) env' id p.pat_type
        | _ -> pattern env' guards p in
      let own, g' = match g with
        | None -> ([], [])
        | Some g ->
          let was = !opening in
          opening := false;
          let pre, v = Fun.protect ~finally:(fun () -> opening := was) (fun () -> value { !env' with tail = None } g) in
          if nothing pre then ([], [ v ])
          else begin
            (* a condition that needs lines of its own: a function of what the pattern binds *)
            let bound = pat_bound_idents p in
            let name = fresh_temp env "guard" "def" in
            env' := enter !env' name;
            let inner = { !env' with f = new_scope (Some env.f); tail = None } in
            let ps = List.filter_map (fun id -> Option.map (fun v -> (id, v)) (Hashtbl.find_opt vars (Ident.unique_name id))) bound in
            List.iter (fun (id, v) -> Hashtbl.replace vars (Ident.unique_name id) { v with owner = inner.f }) ps;
            let body = stmt inner Ret g in
            List.iter (fun (id, v) -> Hashtbl.replace vars (Ident.unique_name id) v) ps;
            let types = List.map (fun (id, _) -> let t = ref "object" in
                                   let it = { Tast_iterator.default_iterator with pat = (fun (type k) self (q : k general_pattern) -> (match q.pat_desc with Tpat_var (i, _, _) when Ident.same i id -> t := ty q.pat_type | Tpat_alias (_, i, _, _) when Ident.same i id -> t := ty q.pat_type | _ -> ()); Tast_iterator.default_iterator.pat self q) } in
                                   it.pat it p; !t) ps in
            ([ B (strf "def %s(%s) -> bool:" name (String.concat ", " (List.map2 (fun (_, v) t -> v.py ^ ": " ^ t) ps types)), nonlocal_line env inner @ body) ],
             [ atom (strf "%s(%s)" name (String.concat ", " (List.map (fun (_, v) -> v.py) ps))) ])
          end in
      before := !before @ own;
      let guards = List.map atom !guards @ g' in
      let text = if i = n - 1 && partial = Total && guards = [] && pat_bound_idents p = [] then "_" else text in
      let guard = if guards = [] then "" else " if " ^ (match guards with [ g ] -> g.t | l -> String.concat " and " (List.map (paren 3) l)) in
      let sure = text = "_" || irrefutable p in
      ((sure && guards = []), [ At (line_of p.pat_loc); B (strf "case %s%s:" text guard, stmt !env' d e) ]) in
    let l = List.mapi one cs in
    (* what a case that takes everything leaves after it is a case Python cannot see: OCaml warns of it too *)
    let l = let rec upto acc = function
        | ((sure, _) as x) :: _ when sure -> List.rev (x :: acc)
        | x :: r -> upto (x :: acc) r
        | [] -> List.rev acc in
      upto [] l in
    let closed = List.exists fst l || (partial = Total && plainly_all cs) in
    ignore loc;
    (* (a unit has no type to Snakehead where it is looked at: only the cases' conditions say anything) *)
    let s = match cs with (p, _, _) :: _ when is_unit p.pat_type -> atom "True" | _ -> s in
    !before @ [ B ("match " ^ s.t ^ ":", List.concat_map snd l @ (if closed then [] else [ B ("case _:", Option.value otherwise ~default:[ L ("raise " ^ rt "MatchFailure" ^ "()") ]) ])) ]

(* Does a case of its own take each constructor whole? Then Python's checkers see that none is left. *)
and plainly_all cs =
  let taken = Hashtbl.create 8 in
  let rec add (p : pattern) = match p.pat_desc with
    | Tpat_or (a, b, _) -> add a; add b
    | Tpat_alias (q, _, _, _) -> add q
    | Tpat_construct (_, c, l, _) when List.for_all (fun q -> var_of q <> None || q.pat_desc = Tpat_any) l -> Hashtbl.replace taken c.cstr_name ()
    | Tpat_variant (tag, q, _) when Option.fold ~none:true ~some:(fun q -> var_of q <> None || q.pat_desc = Tpat_any) q -> Hashtbl.replace taken tag ()
    | _ -> () in
  List.iter (fun (p, g, _) -> if g = None then add p) cs;
  let rec all (p : pattern) = match p.pat_desc with
    | Tpat_or (a, _, _) -> all a
    | Tpat_alias (q, _, _, _) -> all q
    | Tpat_construct (_, c, _, _) -> c.cstr_consts + c.cstr_nonconsts
    | Tpat_variant _ -> (match T.get_desc p.pat_type with T.Tvariant row -> List.length (List.filter (fun (_, f) -> T.row_field_repr f <> T.Rabsent) (T.row_fields row)) | _ -> max_int)
    | _ -> max_int in
  match cs with (p, _, _) :: _ -> Hashtbl.length taken >= all p | [] -> false

(* A pattern as Python writes it; binds its names in [env], and adds to [guards] what a pattern cannot say *)
and pattern env guards (p : pattern) : string =
  let sub = pattern env guards in
  let all_any l = List.for_all (fun (p : pattern) -> p.pat_desc = Tpat_any) l in
  match p.pat_desc with
  | Tpat_any -> "_"
  | Tpat_var (id, _, _) -> bind_pattern env id p.pat_type
  | Tpat_alias (q, id, _, _) -> let s = sub q in let n = bind_pattern ~part:(if s = "_" then "" else s) env id p.pat_type in if s = "_" then n else (match q.pat_desc with Tpat_or _ -> "(" ^ s ^ ")" | _ -> s) ^ " as " ^ n
  | Tpat_constant (Const_float _ as c) ->
    let e = const_expr p.pat_loc c in
    (* a float Python can write as a literal is one; nan and infinity are a test *)
    if py_float_literal e.t then e.t else begin
      let n = fresh !env "x" "float" in
      env := enter !env n;
      guards := !guards @ [ strf "%s == %s" n e.t ];
      n
    end
  | Tpat_constant c -> (const_expr p.pat_loc c).t
  | Tpat_tuple l -> "(" ^ String.concat ", " (List.map sub l) ^ ")"
  | Tpat_variant (tag, None, _) -> poly_class tag false ^ "()"
  | Tpat_variant (tag, Some q, _) -> poly_class tag true ^ "(" ^ (if all_any [ q ] then "" else sub q) ^ ")"
  | Tpat_record (fs, _) ->
    let c, _ = record_of p.pat_loc p.pat_type in
    c ^ "(" ^ String.concat ", " (List.filter_map (fun (_, l, (q : pattern)) -> if q.pat_desc = Tpat_any then None else Some (field_name p.pat_loc l ^ "=" ^ sub q)) fs) ^ ")"
  | Tpat_or (a, b, _) -> pattern_or env guards a b
  | Tpat_construct (_, c, l, _) ->
    let opt = fst (head p.pat_type) = "option" in
    (match c.cstr_name, l with
     | "()", _ -> "_"
     | "true", [] -> "True" | "false", [] -> "False"
     | "None", [] when opt -> "None"
     | "Some", [ q ] when opt -> rt "Some" ^ "(" ^ (if all_any [ q ] then "" else sub q) ^ ")"
     | "[]", [] -> "None"
     | "::", l -> rt "Cons" ^ "(" ^ (if all_any l then "" else String.concat ", " (List.map sub l)) ^ ")"
     | _ ->
       let cls, single = ctor_ref p.pat_loc c in
       if single = Some cls then cls
       else match l with
         | [ { pat_desc = Tpat_record (fs, _); _ } ] when c.cstr_inlined <> None ->
           cls ^ "(" ^ String.concat ", " (List.filter_map (fun (_, (l : T.label_description), (q : pattern)) -> if q.pat_desc = Tpat_any then None else Some (field l.lbl_name ^ "=" ^ sub q)) fs) ^ ")"
         (* an inline record bound whole (`FTry t`, t.exc) is no positional argument: it is the object *)
         | [ q ] when c.cstr_inlined <> None ->
           let s = sub q in
           cls ^ "()" ^ (if s = "_" then "" else " as " ^ (match q.pat_desc with Tpat_or _ -> "(" ^ s ^ ")" | _ -> s))
         (* (an exception's class is no dataclass: its values are taken by their names) *)
         | [ { pat_desc = Tpat_any; _ } ] when c.cstr_name = "Invalid_argument" -> cls ^ "() | IndexError()"
         | l when fst (head p.pat_type) = "exn" ->
           cls ^ "(" ^ String.concat ", " (List.concat (List.mapi (fun i (q : pattern) -> if q.pat_desc = Tpat_any then [] else [ strf "a%d=%s" i (sub q) ]) l)) ^ ")"
         | l -> cls ^ "(" ^ (if all_any l then "" else String.concat ", " (List.map sub l)) ^ ")")
  | _ -> unsupported p.pat_loc "this pattern"


(* an or-pattern: Python's alternatives, or a range test where it is a run of characters *)
and pattern_or env guards (a : pattern) (b : pattern) : string =
  let sub = pattern env guards in
  let rec flat (p : pattern) = match p.pat_desc with Tpat_or (a, b, _) -> flat a @ flat b | _ -> [ p ] in
  let l = flat a @ flat b in
  (* Python's alternatives bind the same names: the same OCaml name is the same Python name, whichever
     occurrence the typed tree gave it *)
  let rec vars_of (p : pattern) acc = match p.pat_desc with
    | Tpat_var (i, _, _) -> i :: acc
    | Tpat_alias (q, i, _, _) -> vars_of q (i :: acc)
    | Tpat_construct (_, _, ps, _) | Tpat_tuple ps | Tpat_array ps ->
      List.fold_left (fun acc (q : pattern) -> vars_of q acc) acc ps
    | Tpat_record (fs, _) -> List.fold_left (fun acc (_, _, (q : pattern)) -> vars_of q acc) acc fs
    | Tpat_variant (_, Some q, _) -> vars_of q acc
    | Tpat_or (p, q, _) -> vars_of q (vars_of p acc)
    | _ -> acc in
  let first = Hashtbl.create 8 in
  List.iter (fun p -> List.iter (fun i ->
      if not (Hashtbl.mem first (Ident.name i)) then Hashtbl.replace first (Ident.name i) i) (vars_of p [])) l;
  let share p =
    List.iter (fun i -> match Hashtbl.find_opt first (Ident.name i) with
        | Some f when not (Ident.same f i) ->
          (match Hashtbl.find_opt vars (Ident.unique_name f) with
           | Some v -> Hashtbl.replace vars (Ident.unique_name i) v
           | None -> ())
        | _ -> ()) (vars_of p []) in
  let codes = List.filter_map (fun (p : pattern) -> match p.pat_desc with Tpat_constant (Const_char c) -> Some (Char.code c) | _ -> None) l in
  if List.length codes = List.length l && List.length l > 5 then begin
    (* ranges of characters *)
    let rec runs = function
      | [] -> []
      | c :: r -> (match runs r with (a, b) :: more when a = c + 1 -> (c, b) :: more | more -> (c, c) :: more) in
    let n = fresh !env "c" "int" in
    env := enter !env n;
    let show c = char_code (Char.chr c) in
    let test (a, b) = if a = b then strf "%s == %s" n (show a) else strf "%s <= %s <= %s" (show a) n (show b) in
    let l = List.map test (runs (List.sort_uniq compare codes)) in
    guards := !guards @ [ (match l with [ x ] -> x | l -> "(" ^ String.concat " or " l ^ ")") ];
    n
  end
  else
    (* (an alternative with a name of its own is in parentheses) *)
    let named s =
      let depth = ref 0 and found = ref false in
      String.iteri (fun i c -> match c with
          | '(' | '[' -> incr depth | ')' | ']' -> decr depth
          | ' ' when !depth = 0 && i + 4 <= String.length s && String.sub s i 4 = " as " -> found := true
          | _ -> ()) s;
      !found in
    String.concat " | " (List.map (fun p -> share p; let s = sub p in if named s then "(" ^ s ^ ")" else s) l)

(* [part]: the constructors that the name stands for here, which are its type to Snakehead *)
and bind_pattern ?(part = "") env id t =
  match Hashtbl.find_opt vars (Ident.unique_name id) with
  | Some v when SS.mem v.py !env.scope && v.owner == !env.f -> v.py       (* the other side of an | *)
  | _ -> let env', n = bind !env id (ty t ^ part) in env := env'; n
