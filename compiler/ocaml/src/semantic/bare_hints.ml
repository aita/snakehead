(* SPDX-License-Identifier: MIT *)
(* `list`, `dict`, `set`, `tuple`, `frozenset`, `deque` as a hint with no arguments, in dynamic code (SPEC.md 3.2).

   It means one filled with Anys, as mypy takes it (Types.ann_ty). Where the inference finds the elements' type that
   hint is met too, and the program is faster: so a module taken with inferred types has such hints left out of its
   tree first, where the type found can only be one of that kind or is compared with it (Infer: met). A name whose
   type is not, or that an error blames, has its hint back in the next load, as an exception's Any is written (Anys).

   `Any` as a hint is left out too, of a program seen whole that is no ordinary one ([any]): what the names hold is then found as for
   one without a hint, and where no type is, the hint is back. Not in a module that asks for its hints when it runs. So is a container of
   Anys, `list[Any]`, `dict[str, Any]`: a list that is only ever given ints is a list[int], under each of its names.
   SNAKEHEAD_ANY_HINTS=0 is without this. *)
open Syntax
module A = Ast

type kind = List | Dict | Set | Tuple | Frozenset | Deque | Anything
type t = { kind : kind; optional : bool;
           of_any : bool;  (** written with Any for its items, `list[Any]`: left out with the hints that are Any *)
           str_keys : bool  (** dict[str, Any] *) }

let kinds = [ ("list", List); ("dict", Dict); ("set", Set); ("tuple", Tuple); ("frozenset", Frozenset); ("deque", Deque) ]

(* The names of typing's Any in the module being looked at, where such hints are left out *)
let any_names : string list ref = ref []
let any_hints = Sys.getenv_opt "SNAKEHEAD_ANY_HINTS" <> Some "0"
(* Whether they stay as they are written, and whether there were such (Front.load_program: a program is loaded as it is written
   first, whose errors are the program's, and then without them) *)
let keep_any = ref false
let any_seen = ref false
(* Whether the flow of types has found no type for a name (Flow): a container of Anys stays as it is written then *)
let no_type : (Anys.key -> bool) ref = ref (fun _ -> false)

let rec of_hint (e : A.expr) = match e.desc with
  | A.Name n when List.mem n !any_names -> Some { kind = Anything; optional = true; of_any = false; str_keys = false }
  | A.Name n -> Option.map (fun kind -> { kind; optional = false; of_any = false; str_keys = false }) (List.assoc_opt n kinds)
  | A.Attribute ({ desc = A.Name "collections"; _ }, "deque") -> Some { kind = Deque; optional = false; of_any = false; str_keys = false }
  | A.Subscript ({ desc = A.Name n; _ }, args) when !any_names <> [] && List.mem_assoc n kinds ->
    let any (e : A.expr) = match e.desc with A.Name n -> List.mem n !any_names | _ -> false in
    let made str_keys = Some { kind = List.assoc n kinds; optional = false; of_any = true; str_keys } in
    (match n, args.desc with
     | "dict", A.Tuple [ { desc = A.Name "str"; _ }; v ] when any v -> made true
     | "dict", A.Tuple [ k; v ] when any k && any v -> made false
     | "tuple", A.Tuple [ v; { desc = A.Constant A.Ellipsis; _ } ] when any v -> made false
     | ("list" | "set" | "frozenset" | "deque"), _ when any args -> made false
     | _ -> None)
  | A.BinOp (a, A.BitOr, { desc = A.Constant A.None_; _ }) | A.BinOp ({ desc = A.Constant A.None_; _ }, A.BitOr, a)
  | A.Subscript ({ desc = A.Name "Optional"; _ }, a) -> Option.map (fun b -> { b with optional = true }) (of_hint a)
  | _ -> None

let of_kind kind (t : Hir.ty) = match kind, t with
  | Anything, _ -> true
  | List, TList _ | Dict, TDict _ | Set, TSet _ | Tuple, (TTuple _ | TTupleOf _) | Frozenset, TFrozenSet _ -> true
  | Deque, TClass c -> c.cname = "deque" || String.starts_with ~prefix:"deque[" c.cname
  | _ -> false

(* Whether a type that was inferred is one that the hint names *)
let met b (t : Hir.ty) =
  let own t = of_kind b.kind t && (not b.str_keys || (match t with Hir.TDict (TStr, _) -> true | _ -> false)) in
  match t with
  | TOptional t -> b.optional && own t
  | TNone -> b.optional
  | t -> own t

(* The hints left out, by the name that had them *)
let left_out : (Anys.key, t) Hashtbl.t = Hashtbl.create 16
let reset () = Hashtbl.reset left_out
let () = Anys.keeps_kind := (fun k -> match Hashtbl.find_opt left_out k with Some { kind = List | Tuple | Deque; _ } -> true | _ -> false)

(* An inferred type that does not meet the hint of its name: the hint is back in the next load *)
let compare_ key t = match Hashtbl.find_opt left_out key with
  | Some b when not (met b t) -> ignore (Anys.add [ key ])
  | _ -> ()

let named names (e : A.expr) = match e.desc with
  | A.Name n | A.Attribute (_, n) -> List.mem n names
  | A.Call ({ desc = A.Name n | A.Attribute (_, n); _ }, _, _) -> List.mem n names
  | _ -> false

(* Whether a body may reach its end, as far as its last statement tells *)
let rec falls (body : A.stmt list) =
  match List.rev body with
  | [] -> true
  | (s : A.stmt) :: _ -> (match s.s with
      | A.Return _ | A.Raise _ -> false
      | A.If (_, a, b) -> falls a || falls b
      | A.While ({ desc = A.Constant (A.Bool true); _ }, b, _) -> Ast_walk.breaks b
      | A.While ({ desc = A.Constant (A.Int n); _ }, b, _) when int_of_string_opt n <> Some 0 -> Ast_walk.breaks b
      | A.Try (b, hs, o, f) -> falls f && (falls (b @ o) || List.exists (fun (h : A.handler) -> falls h.hbody) hs)
      | _ -> true)

(* typing's Any by its names in [m] *)
let names_of_any (m : A.module_) =
  List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.ImportFrom (Some "typing", names, _) -> List.filter_map (fun (a : A.alias) -> if a.aname = "Any" then Some (Option.value a.asname ~default:"Any") else None) names
      | _ -> []) m.body

let rec has_any ?(i = 0) t = i + 3 <= String.length t && (String.sub t i 3 = "Any" || has_any ~i:(i + 1) t)

(* Whether [m], a module as it is written, has a hint that is Any or a container of Anys. (The passes of dynamic code write such
   hints too, and import Any for them: without those alone a program is no other, and a load of it from the start for nothing) *)
let writes_any (m : A.module_) =
  let names = names_of_any m in
  let hint e =
    let was = !any_names in
    any_names := names;
    let b = of_hint e in
    any_names := was;
    (match b with Some b -> b.kind = Anything || b.of_any | None -> false)
    (* (`typing.Any`, and a hint in quotes, which may have one: names by the time that hints are left out) *)
    || Ast_walk.exists_expr (fun e -> match e.desc with
        | A.Attribute (_, "Any") -> true
        | A.Constant (A.Str t) -> has_any t
        | _ -> false) e in
  let hint (e : A.expr) = hint e || (match e.desc with A.Subscript ({ desc = A.Name "ClassVar"; _ }, a) -> hint a | _ -> false) in
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.FunctionDef f ->
       let a = f.fargs in
       Option.fold ~none:false ~some:hint f.returns
       || List.exists (fun (x : A.arg) -> Option.fold ~none:false ~some:hint x.annotation) (a.posonlyargs @ a.args @ a.kwonlyargs)
       || List.exists stmt f.body
     | A.ClassDef c -> List.exists stmt c.cbody
     | A.AnnAssign (_, h, _, _) -> hint h
     | _ -> false)
    || List.exists (List.exists stmt) (Ast_walk.blocks s) in
  List.exists stmt m.body

(* (of a module whose names are all Anys, only the class attributes) [written]: the module as its source has it *)
let module_ ?(any = false) ~(written : A.module_ Lazy.t) path (m : A.module_) : A.module_ =
  let asks_hints = lazy (
    let asks (e : A.expr) = match e.desc with
      | A.Name n | A.Attribute (_, n) -> List.mem n [ "__annotations__"; "get_type_hints"; "get_annotations"; "signature"; "__annotate__" ]
      | _ -> false in
    let rec block b = List.exists (fun (s : A.stmt) -> List.exists (Ast_walk.exists_expr asks) (Ast_walk.own_exprs s) || List.exists block (Ast_walk.blocks s)) b in
    block m.body) in
  any_names := if any && any_hints && not (Lazy.force asks_hints) then names_of_any m else [];
  if !keep_any then (any_seen := !any_seen || (!any_names <> [] && writes_any (Lazy.force written)); any_names := []);
  let own = List.filter (fun (n, _) -> n <> "deque" && Implicit_import.binds n m.body) kinds in
  let of_hint (e : A.expr) =
    match of_hint e with
    | Some b when List.exists (fun (_, k) -> k = b.kind) own -> None
    | b -> b in
  let class_var (e : A.expr) = match e.desc with
    | A.Subscript ({ desc = A.Name "ClassVar"; _ }, a) -> of_hint a <> None
    | _ -> false in
  let leaves key b = if Anys.is path key || (b.of_any && !no_type key) then false else (Hashtbl.replace left_out key b; true) in
  (* what is surely of the kind: a display, a call of the class, a parameter with such a hint *)
  let sure params b (v : A.expr) =
    match b.kind, v.desc with
    | Anything, _ -> true
    (* (the program has passed as it is written, and a hint does nothing when it runs) *)
    | _ when b.of_any -> true
    | _, A.Constant A.None_ -> b.optional
    | List, (A.List _ | A.ListComp _) | Dict, (A.Dict _ | A.DictComp _) | Set, (A.Set _ | A.SetComp _) | Tuple, A.Tuple _ -> true
    | _, A.Call (f, _, _) -> (match of_hint f with Some f -> f.kind = b.kind | None -> false)
    | _, A.Name n -> (match List.assoc_opt n params with Some p -> p.kind = b.kind && (b.optional || not p.optional) | None -> false)
    | _ -> false in
  let global_names = ref [] in
  let rec stmt ~fn ~params (s : A.stmt) : A.stmt =
    let block = List.map (stmt ~fn ~params) in
    match s.s with
    | A.FunctionDef f when List.exists (named [ "overload"; "abstractmethod" ]) f.decorators || f.type_params <> [] -> s
    | A.FunctionDef f ->
      let key n = Anys.Local (path, Anys.at s.sloc, n) in
      let hints = ref [] in
      let arg (x : A.arg) = match Option.bind x.annotation of_hint with
        | Some b ->
          hints := (x.name, b) :: !hints;
          if leaves (key x.name) b then { x with annotation = None } else x
        | None -> x in
      let a = f.fargs in
      let fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; kwonlyargs = List.map arg a.kwonlyargs } in
      let returns = match Option.bind f.returns of_hint with
        (* (`-> Any` of a def that may end without a value is an error, which stays one) *)
        | Some b when not (f.is_async || Anys.yields f.body) && not (b.kind = Anything && falls f.body) && leaves (Anys.Result (path, Anys.at s.sloc)) b -> None
        | _ -> f.returns in
      let saved = !global_names in
      global_names := List.map fst (Ast_walk.global_decls f.body) @ Ast_walk.nonlocal_names f.body;
      let rebound = Ast_walk.assigned_names f.body in
      let params = List.filter (fun (n, _) -> not (Hashtbl.mem rebound n)) !hints in
      let body = List.map (stmt ~fn:(Some s.sloc) ~params) f.body in
      global_names := saved;
      { s with s = A.FunctionDef { f with fargs; returns; body } }
    | A.ClassDef c when c.cdecorators <> [] || List.exists (named [ "Protocol"; "NamedTuple"; "TypedDict"; "Enum" ]) c.bases ->
      (* (its fields are their hints) *)
      let member (s : A.stmt) = match s.s with
        | A.FunctionDef _ when not (List.exists (named [ "Protocol" ]) c.bases) -> stmt ~fn:None ~params:[] s
        | A.AnnAssign (t, hint, Some v, _) when class_var hint -> { s with s = A.Assign ([ t ], v) }
        | _ -> s in
      { s with s = A.ClassDef { c with cbody = List.map member c.cbody } }
    | A.ClassDef c ->
      (* `items: list` in the body, where __init__ gives it a value that is surely one *)
      let given x b = List.exists (fun (s : A.stmt) -> match s.s with
          | A.FunctionDef ({ fname = "__init__"; _ } as f) ->
            let rebound = Ast_walk.assigned_names f.body in
            let params = List.filter_map (fun (a : A.arg) -> if Hashtbl.mem rebound a.name then None else Option.map (fun b -> (a.name, b)) (Option.bind a.annotation of_hint)) (f.fargs.args @ f.fargs.kwonlyargs) in
            List.exists (fun (s : A.stmt) -> match s.s with
                | A.Assign ([ { desc = A.Attribute ({ desc = A.Name "self"; _ }, y); _ } ], v) -> x = y && sure params b v
                | _ -> false) f.body
          | _ -> false) c.cbody in
      let member (s : A.stmt) = match s.s with
        | A.AnnAssign ({ desc = A.Name x; _ }, hint, None, _) -> (
          match of_hint hint with
          | Some b when given x b && leaves (Anys.Field x) b -> { s with s = A.Pass }
          | _ -> s)
        (* (a list or a dict there is no constant, which a field with a hint takes: an attribute without one) *)
        | A.AnnAssign (({ desc = A.Name _; _ } as t), hint, Some v, _) when of_hint hint <> None || class_var hint -> { s with s = A.Assign ([ t ], v) }
        | _ -> stmt ~fn:None ~params:[] s in
      { s with s = A.ClassDef { c with cbody = List.map member c.cbody } }
    | A.AnnAssign (t, hint, Some v, _) -> (
      let key = match t.desc, fn with
        | A.Name n, Some at when not (List.mem n !global_names) -> Some (Anys.Local (path, Anys.at at, n))
        | A.Name n, None -> Some (Anys.Global (path, n))
        | A.Attribute ({ desc = A.Name "self"; _ }, x), Some _ -> Some (Anys.Field x)
        | _ -> None in
      match of_hint hint, key with
      | Some b, Some key when sure params b v && leaves key b -> { s with s = A.Assign ([ t ], v) }
      | _ -> s)
    | _ -> Ast_walk.map_blocks block s in
  { A.body = List.map (stmt ~fn:None ~params:[]) m.body }
