(* SPDX-License-Identifier: MIT *)
(* The HIR for the proofs (Bridge): expressions, and those outside the slice as opaque constructs (XOpaque). *)

(* Every match here is exhaustive with no catch-all over a variant (warnings 4 and 8 are
   errors): a constructor added to the HIR stops the build until this file decides about it.
   A match marked [@warning "-4"] keeps only wildcards inside constructor arguments (any value
   there). *)
[@@@warning "@4@8@11@12"]

open Hir
open Bridge_base
module F = Formal_hir

(* Inference only (types): the encodings of [tagged] *)
let any_bool = F.X (F.XOpaque (F.TBool, [], [], []), [])

let item i e = F.X (F.XTupleGet i, [ e ])

(* [e], evaluated beside [others] (their calls are seen) *)
let beside e others = if others = [] then e else item 0 (F.X (F.XTuple, e :: others))

let zero = F.Int Big_int_Z.zero_big_int

(* An element of the iterable [e] of type [t], as iterating it gives *)
let elem (t : ty) (e : F.expr) : F.expr option =
  let row = F.Index (e, zero) in
  match[@warning "-4"] t with
  | TList _ -> Some row
  | TIter _ | TGen _ | TTupleOf _ | TSet _ | TFrozenSet _ | TDictView (VKeys, _, _) -> Some (item 1 row)
  | TDictView (VValues, _, _) -> Some (item 2 row)
  | TDictView (VItems, _, _) -> Some (F.X (F.XTuple, [ item 1 row; item 2 row ]))
  | TDict _ -> Some (F.Index (F.X (F.XDictKeys, [ e ]), zero))
  | TStr -> Some e
  | _ -> None

(* The functions a value of function type [t] may be, by its kind's class *)
let fv_table env (t : ty) =
  List.map (fun k ->
      let kind = fst (List.nth !fv_list (k - List.length env.classes)) in
      match unit_index env (UVal kind) with
      | Some i -> (k, i)
      | None -> outside "a call of a function value whose function is outside the slice") (fv_kinds env (sub_ty t))

(* What an instance of the generic function [u] puts in for the type arguments [tys]: a type for
   each of its type parameters and of the types [derived] from them, and a class for each of its own *)
let type_args env (o : own) u tys : F.binding * int list =
  let own = List.map2 (fun (p : Syntax.Ast.type_param) t -> (p.tname, t)) (unit_tparams u) tys in
  let rec put t = match[@warning "-4"] t with TVar n when List.mem_assoc n own -> List.assoc n own | t -> Semantic.Types.map_ty put t in
  ( List.map (fun (n, t) -> (tvar_index n (TVar n), ty env t)) own
    @ List.map (fun (n, t) -> (derived_index n t, ty env (put t))) o.derived,
    List.map (fun (g, k) -> cls_index env (Semantic.Types.instantiate g (List.map put k))) o.rows )

let generic_init (c : cls) =
  if !entries = None then None
  else match own_method (generic_of c) "__init__" with
    | Some m when generic_index (UInit (m, heap_site)) <> None -> Some (UInit (m, heap_site), class_args c)
    | Some _ | None -> None

(* A method of a generic class or a generic method, of those translated once, with the type
   arguments the call gives it: its object's, then its own *)
let generic_meth (m : meth) tys args =
  if !entries = None || m.moverrides <> [] || m.mvirtual then None
  else
    let g = generic_of m.mcls in
    let base = Option.value (own_method g m.mname) ~default:m in
    let of_class = match[@warning "-4"] args with
      | _ when g.tparams = [] -> Some []
      | { ty = TClass c; _ } :: _ when generic_of c == g -> Some (class_args c)
      | _ -> None in
    match of_class with
    | Some cs when generic_index (UMeth base) <> None -> Some (UMeth base, cs @ tys)
    | Some _ | None -> None

(* The function of an abstract class's __init__ (its own or the nearest base's), taking the
   object first *)
let rec init_unit env (c : cls) =
  match own_method c "__init__", c.base with
  | Some m, _ -> unit_index env (UMeth m)
  | None, Some b when not c.dataclass -> init_unit env b
  | None, _ -> None

(* The function that makes an object of [c], where [c] has the slice's shape but was left out *)
let made_by env (c : cls) = Option.bind (init_of c) (fun m -> unit_index env (UInit (m, heap_site)))

(* The function that makes the object of [site]: the site's own where the compiler places it in a
   frame *)
let maker_site env site = if (env.opq = 1 || env.opq = 2) && Semantic.Escape.is_frame site then site else heap_site

(* The type of an operand of an opaque part: in an instance, a value of a bounded type parameter,
   or a Protocol's, is of its own *)
let part_ty env (y : expr) = ty env (if env.opq <> 3 && !entries = None && as_bound y then own_ty y else y.ty)

(* The element type of a type that is a list's for inference *)
let row_ty env t = match[@warning "-4"] ty env t with F.TList r -> r | _ -> outside "a type inference takes as no list"

let tag n = F.X (F.XOpaque (F.TParam (tag_index n), [], [], []), [])

(* A value of kind [n] holding elements of these: each of [es] a row of them *)
let tagged_lit env t n (rows : F.expr list list) = F.ListLit (row_ty env t, List.map (fun r -> F.X (F.XTuple, tag n :: r)) rows)

(* The operands of an expression outside the slice that evaluates each of them, once, in order,
   and then does what only it does: an opaque part over them. None: an expression that may
   skip one, or that makes an object in a frame. *)
let strict_parts env ls (x : expr) : expr list option =
  match x.e with
  | Const _ | EnumMember _ | TypeRef _ | Bytes _ | FuncRef _ | GenericRef _ -> Some []
  | Int _ | BigInt _ -> if x.ty = TInt then None else Some []
  | Local v -> if v.vglobal <> None then Some [] else None
  | Field _ | Arith _ | Neg _ | Not _ | Compare _ | Index _ | TupleLit _ | Pack _ | Format _ | ToFloat _ | Widen _
  | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | IsInstance _ | InstanceOf _ | NarrowedAs _ | TypeOf _
  | BoundMethod _ | NotNone _ | HasField _ | Truth _ | IsNone _ | Operator _ -> Some (children x)
  | CallValue (_, _, order) -> if in_order order || env.opq = 3 then Some (children x) else None
  (* its captured values, which it keeps *)
  | Closure f ->
    if env.opq = 3 then Some []
    else if List.exists (fun (v : var) -> v.boxed || v.vglobal <> None) f.captures || (f.captures_self <> None && ls.self = None) then None
    else Some ((match f.captures_self with Some c -> [ mk Self (TClass c) x.loc ] | None -> [])
               @ List.map (fun (v : var) -> mk (Local v) v.vty x.loc) f.captures)
  (* the types are the same whichever operand runs *)
  | Chain _ | And _ | Or _ | IfExp _ | ListLit _ | Call _ -> if env.opq = 3 then Some (children x) else None
  | Float _ | Bool _ | Str _ | None_ | Self | Comp _ -> None

let rec expr env ls (x : expr) : F.expr =
  (* (the node itself where nothing changes: the compiler's facts are found by it) *)
  let x = if env.opq > 0 && List.exists (fun y -> as_tuple y != y) (children x) then map_children as_tuple x else x in
  match expr_in env ls x with
  | ( F.Int _
    | F.Bool _
    | F.None_
    | F.Local _
    | F.Arith _
    | F.Neg _
    | F.Not _
    | F.Compare _
    | F.And _
    | F.Or _
    | F.IfExp _
    | F.Call _
    | F.Field _
    | F.IsNone _
    | F.NotNone _
    | F.Str _
    | F.Concat _
    | F.StrCompare _
    | F.Len _
    | F.Format _
    | F.ListLit _
    | F.Index _
    | F.Append _
    | F.Global _
    | F.X _ ) as e -> e
  | exception (Outside _ as out) when env.opq > 0 -> (
    match opaque env ls x with Some e -> e | None -> raise out)

(* A call outside the slice, its arguments inside: an opaque construct over them (evaluated in
   their order first, then anything the call may do; Syntax.v's XOpaque). Not an object made
   at a frame site: the escape proof takes an opaque construct as giving back no frame
   object. *)
and opaque env ls (x : expr) : F.expr option =
  let call = match[@warning "-4"] x.e with
    | Call (((Func _ | Generic _ | Method _ | GenericMethod _ | Super _ | Builtin _) as c), args, order) -> Some (Some c, args, order)
    | Call ((Ctor (_, site) as c), args, order) when not (Semantic.Escape.is_frame site) -> Some (Some c, args, order)
    | Operator (_, _, m, a, b) -> Some (Some (Method m), [ a; b ], [ 0; 1 ])
    (* float arithmetic and comparisons (the slice takes float literals only): no callee, their
       operands numbers *)
    | Arith (_, a, b) | Compare (_, a, b) when List.for_all (fun (y : expr) -> y.ty = TInt || y.ty = TFloat || y.ty = TBool) [ a; b ]
                                               && (a.ty = TFloat || b.ty = TFloat || x.ty = TFloat) ->
      Some (None, [ a; b ], [ 0; 1 ])
    | Neg a when a.ty = TFloat -> Some (None, [ a ], [ 0 ])
    | ToFloat a when a.ty = TInt || a.ty = TBool -> Some (None, [ a ], [ 0 ])
    | Int _
    | Float _
    | Bool _
    | Str _
    | None_
    | Local _
    | Const _
    | Self
    | Field _
    | Call _
    | Arith _
    | Neg _
    | Not _
    | Compare _
    | Chain _
    | And _
    | Or _
    | IfExp _
    | Index _
    | ListLit _
    | TupleLit _
    | Pack _
    | Format _
    | ToFloat _
    | Widen _
    | ToUnion _
    | WidenUnion _
    | UnionCast _
    | UnionGet _
    | IsInstance _
    | InstanceOf _
    | NarrowedAs _
    | TypeOf _
    | TypeRef _
    | Closure _
    | FuncRef _
    | GenericRef _
    | BoundMethod _
    | NotNone _
    | HasField _
    | CallValue _
    | Truth _
    | IsNone _
    | EnumMember _
    | Comp _
    | Bytes _ | BigInt _ -> None in
  match call with
  (* inference: reading or making an exception object, or a test of one, is of its type *)
  | None when env.opq = 3 && of_exception x ->
    (match ty env x.ty with
     | t -> Some (F.X (F.XOpaque (t, [], [ exc_of Semantic.Exceptions.base_exc ], []), []))
     | exception Outside _ -> None)
  | None -> (
    match strict_parts env ls x with
    | None -> None
    | Some parts -> (
      try
        let rs = if env.opq = 2 then opaque_raises x else [ exc_of Semantic.Exceptions.base_exc ] in
        Some (match[@warning "-4"] part ~lent:(fun y -> env.opq = 2 && lent_by x y) env ls x.ty rs parts with
            | F.X (F.XOpaque (t, ts, rs, [ false ]), args) when passes_on x -> F.X (F.XOpaque (t, ts, rs, same), args)
            | e -> e)
      with Outside _ -> None))
  | Some (c, args, order) -> (
    try
      (* a built-in that gives back one of its arguments, the others constants (the test of a TypedDict's
         key): of that one alone *)
      let args, order = match[@warning "-4"] c, Semantic.Escape.gives_back x with
        | Some (Builtin _), [ y ] when List.for_all (fun (a : expr) -> a == y || match a.e with Int _ | Str _ | Bool _ | None_ -> true | _ -> false) args -> ([ y ], [ 0 ])
        | _ -> (args, order) in
      let t = ty env x.ty in
      let n = List.length args in
      let perm = order @ List.filter (fun i -> not (List.mem i order)) (List.init n Fun.id) in
      let hoisted = List.map (fun i -> let a = List.nth args i in (i, expr env ls a, part_ty env a)) perm in
      (* an argument of a type with no references cannot be an object of the frame: lent *)
      let plain i = match (List.nth args i).ty with TInt | TBool | TNone | TStr | TFloat -> true | (TBytes | TByteArray | TArray _ | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false in
      let rs, bs = if env.opq = 1 || env.opq = 3 then ([ exc_of Semantic.Exceptions.base_exc ], List.map (fun (i, _, _) -> plain i) hoisted)
        else (opaque_raises x, List.map (fun (i, _, _) -> plain i || (match[@warning "-4"] c with Some (Builtin _) | None -> lent_by x (List.nth args i) | Some c -> not (Semantic.Escape.arg_escapes c i))) hoisted) in
      let bs = if bs = [ false ] && passes_on x then same else bs in
      let back = Semantic.Escape.gives_back x in
      let kept y = List.exists (fun (z, _) -> z == y) (Semantic.Escape.kept_operands x) in
      if env.opq = 2 && n > 1 && back <> [] && (match[@warning "-4"] c with Some (Builtin _) -> true | _ -> false) && not (no_object x.ty)
         && List.for_all (fun y -> read_again y && not (kept y)) back then
        (* a built-in of several arguments that may give back one of them and keeps none of those: it runs on them, then what it gives is
           one of these or anything else (an opaque part of several operands can only be said to keep one or not) *)
        let runs = F.X (F.XOpaque (F.TBool, List.map (fun (_, _, t) -> t) hoisted, rs, List.map (fun (i, _, _) -> plain i || not (kept (List.nth args i))) hoisted), List.map (fun (_, e, _) -> e) hoisted) in
        let any_bool = F.X (F.XOpaque (F.TBool, [], [], []), []) in
        Some (fst (List.fold_left (fun (rest, left) y ->
            (F.IfExp ((if left = 1 then runs else any_bool), F.X (F.XOpaque (t, [ part_ty env y ], [], same), [ expr env ls y ]), rest), left - 1))
            (F.X (F.XOpaque (t, [], [], []), []), List.length back) (List.rev back)))
      else
      Some (F.X (F.XOpaque (t, List.map (fun (_, _, t) -> t) hoisted, rs, bs), List.map (fun (_, e, _) -> e) hoisted))
    with Outside _ -> None)

(* An opaque part of type [t] over [parts]: they are evaluated in order, then it raises one of
   [rs] or gives any value of its type; a part that may hold an object of a frame is kept. *)
and part ?(lent = fun _ -> false) env ls (t : ty) rs (parts : expr list) : F.expr =
  let plain (y : expr) = lent y || match[@warning "-4"] y.ty with TInt | TBool | TNone | TStr | TFloat -> true | _ -> false in
  F.X (F.XOpaque (ty env t, List.map (part_ty env) parts, rs, List.map plain parts), List.map (expr env ls) parts)

and typed_builtin env ls (x : expr) (b : builtin) (args : expr list) : F.expr option =
  let e a = expr env ls a in
  let elems xs = let es = List.map (fun (a : expr) -> elem a.ty (e a)) xs in
    if List.for_all Option.is_some es then Some (List.map Option.get es) else None in
  (* a new value of the result's type over one row *)
  let made row = match[@warning "-4"] x.ty, tag_of x.ty, row with
    | TList _, _, [ r ] -> Some (F.ListLit (row_ty env x.ty, [ r ]))
    | (TIter _ | TSet _ | TFrozenSet _ | TTupleOf _), Some (n, _), [ r ] -> Some (tagged_lit env x.ty n [ [ r ] ])
    | _ -> None in
  let fn = match b.info.bcall with CFunc f -> f | CMethod f -> "." ^ f | CForm -> "" in
  match[@warning "-4"] b.bk, fn, args with
  | IterOp ("iter" | "reversed" | "borrow" | "filter_true"), _, [ a ] | Sorted, _, [ a ]
  | FrozenSetOf, _, [ a ] | Runtime, ("snakehead::set_of" | "snakehead::sorted" | "snakehead::to_list" | "snakehead::list_of"), [ a ] ->
    let t1 = element a.ty and t2 = element x.ty in
    (match e a with
     | F.ListLit (_, []) -> (match tag_of x.ty with Some (n, _) -> Some (tagged_lit env x.ty n []) | None -> Some (F.ListLit (row_ty env x.ty, [])))
     | a' when Option.is_some t1 && Option.is_some t2 && equal_ty (sub_ty (Option.get t1)) (sub_ty (Option.get t2)) ->
       Option.bind (elem a.ty a') (fun r -> made [ r ])
     | _ -> None)
  | IterOp "filter", _, [ f; a ] -> Option.bind (elem a.ty (e a)) (fun r -> Option.map (fun m -> beside m [ e f ]) (made [ r ]))
  | IterOp "enumerate", _, [ a; st ] -> Option.bind (elem a.ty (e a)) (fun r -> made [ F.X (F.XTuple, [ e st; r ]) ])
  | IterOp "zip", _, xs -> Option.bind (elems xs) (fun rs -> made [ F.X (F.XTuple, rs) ])
  | IterOp "map", _, ({ ty = TFunc (_, r); _ } as f) :: xs ->
    Option.bind (elems xs) (fun rs -> match F.Call (F.Virt (fv_table env f.ty, ty env r), e f :: rs) with
        | c -> made [ c ]
        | exception Outside _ -> None)
  | GenOp "next", _, [ g ] -> elem g.ty (e g)
  | GenOp "next_or", _, [ g; d ] -> Option.map (fun r -> F.IfExp (any_bool, r, e d)) (elem g.ty (e g))
  | SetLit, _, xs -> (match tag_of x.ty with Some (n, _) -> Some (tagged_lit env x.ty n (List.map (fun a -> [ e a ]) xs)) | None -> None)
  | DictView _, _, [ ({ ty = TDict _; _ } as d) ] ->
    let d = e d in
    let k = F.Index (F.X (F.XDictKeys, [ d ]), zero) in
    Option.map (fun (n, _) -> tagged_lit env x.ty n [ [ k; F.X (F.XDictGet, [ d; k ]) ] ]) (tag_of x.ty)
  | Runtime, ".add", [ ({ ty = TSet _; _ } as s); a ] -> Some (F.Append (e s, F.X (F.XTuple, [ tag "set"; e a ])))
  | Runtime, (".get" | ".get_or_none"), [ ({ ty = TDict _; _ } as d); k ] -> Some (F.IfExp (any_bool, F.X (F.XDictGet, [ e d; e k ]), F.None_))
  | Runtime, (".get" | ".pop"), [ ({ ty = TDict _; _ } as d); k; v ] -> Some (F.IfExp (any_bool, F.X (F.XDictGet, [ e d; e k ]), e v))
  | (Runtime | DelItem), ".pop", [ ({ ty = TDict _; _ } as d); k ] -> Some (F.X (F.XDictGet, [ e d; e k ]))
  | Runtime, ".pop", ({ ty = TList _; _ } as l) :: rest -> Some (beside (F.Index (e l, zero)) (List.map e rest))
  | Runtime, ".insert", [ ({ ty = TList _; _ } as l); i; a ] -> Some (beside (F.Append (e l, e a)) [ e i ])
  | Runtime, ".copy", [ a ] when equal_ty a.ty x.ty -> Some (e a)
  | StrSlice, _, a :: rest when a.ty = TStr -> Some (beside (e a) (List.map e rest))
  | Runtime, ".slice", a :: rest when equal_ty a.ty x.ty -> Some (beside (e a) (List.map e rest))
  | _ -> None

and expr_in env ls (x : expr) : F.expr =
  match[@warning "-4"] (if env.opq = 3 then x.e else None_) with
  | Call (Builtin b, args, _) -> (
    match (try typed_builtin env ls x b args with Outside _ -> None) with Some e -> e | None -> expr_slice env ls x)
  (* xs + ys, xs * n of lists: a list of what both hold *)
  | Arith (Syntax.Ast.Add, a, b) when (match[@warning "-4"] x.ty with TList _ -> equal_ty a.ty x.ty && equal_ty b.ty x.ty | _ -> false) ->
    F.IfExp (any_bool, expr env ls a, expr env ls b)
  | Arith (Syntax.Ast.Mult, a, b) when (match[@warning "-4"] x.ty with TList _ -> equal_ty a.ty x.ty | _ -> false) -> beside (expr env ls a) [ expr env ls b ]
  | Pack xs when tag_of x.ty <> None ->
    let row ((a : expr), spread) = if spread then (match elem a.ty (expr env ls a) with Some r -> [ r ] | None -> outside "a spread of something else") else [ expr env ls a ] in
    tagged_lit env x.ty (fst (Option.get (tag_of x.ty))) (List.map row xs)
  | NotNone (a, _) when (match[@warning "-4"] ty env a.ty with F.TOptional _ -> true | _ -> false) -> F.NotNone (expr env ls a)
  | _ -> expr_slice env ls x

and expr_slice env ls (x : expr) : F.expr =
  match[@warning "-4"] x.e with
  | (Int _ | BigInt _) when env.opq > 0 && not (has_ty env x.ty) -> outside "a constant of a type outside the slice"
  | Int n -> F.Int (Big_int_Z.big_int_of_int64 n)
  | BigInt n -> F.Int (Z.of_string (Syntax.Bigint.to_string n))
  | Bool b -> F.Bool b
  | None_ when whole_union x.ty -> F.X (F.XOpaque (ty env x.ty, [], [], []), [])
  | None_ -> F.None_
  (* a value of a bounded type parameter read as its bound, where the parameter is abstract *)
  | (Local _ | Field _ | Index _ | Call _) when !entries <> None && as_bound x ->
    F.X (F.XOpaque (ty env x.ty, [ ty env (own_ty x) ], [], same), [ expr env ls { x with ty = own_ty x } ])
  (* (a cast of the object the Protocol's wrapper holds: no class below the Protocol) *)
  | Local v when (match[@warning "-4"] v.vty, x.ty with
      | (TClass p | TOptional (TClass p)), TClass c -> is_protocol p && not (is_protocol c)
      | _ -> false) -> outside "a Protocol's value narrowed to its object's class"
  (* a module variable: an opaque part of its declared type, which every store into it keeps *)
  | Local v when v.vglobal <> None -> F.Global (global env v)
  | Local v when v.boxed && v.vglobal = None -> F.Field (F.Local (cell_local env ls v), cell_index env v, 0)
  (* a *args parameter read as a list of its values (inference) *)
  | Local ({ vty = TTupleOf t; _ } as v) when env.opq = 3 && (match[@warning "-4"] x.ty with TList _ -> true | _ -> false) ->
    F.ListLit (ty env t, [ Option.get (elem v.vty (F.Local (local env ls v))) ])
  | Local ({ vty = TTupleOf _; _ } as v) when env.opq > 0 && not (equal_ty v.vty x.ty) ->
    F.X (F.XOpaque (ty env x.ty, [ ty env v.vty ], [], same), [ F.Local (local env ls v) ])
  (* a local narrowed to a class below its own, by a test the slice has no fact for *)
  | Local v when env.opq > 0 && (narrowed_class v.vty x.ty || not (has_ty env v.vty)) && ty env v.vty <> ty env x.ty ->
    F.X (F.XOpaque (ty env x.ty, [ ty env v.vty ], [], same), [ F.Local (local env ls v) ])
  | Local v -> F.Local (local env ls v)
  | Field (o, c, ({ fty = TTupleOf t; _ } as f)) when env.opq = 3 && (match[@warning "-4"] x.ty with TList _ -> true | _ -> false) ->
    F.ListLit (ty env t, [ Option.get (elem f.fty (expr env ls { x with e = Field (o, c, f); ty = f.fty })) ])
  (* ... or a field of one, elsewhere: an opaque reading *)
  | Field (o, c, ({ fty = TTupleOf _; _ } as f)) when env.opq > 0 && (match[@warning "-4"] x.ty with TList _ -> true | _ -> false) ->
    F.X (F.XOpaque (ty env x.ty, [ ty env f.fty ], [], same), [ expr env ls { x with e = Field (o, c, f); ty = f.fty } ])
  | Field (o, c, f) -> let c = recv_cls o c in F.Field (expr env ls o, cls_index env c, field_index env c f)
  | Call (Func f, args, order) -> call env ls (UFunc f) args order
  (* in a generic function translated once: a call of another (or itself), by its signature with
     the call's type arguments *)
  | Call (Generic (f, tys), args, order) when generic_index (UFunc f) <> None && not (is_generator (UFunc f)) -> generic_call env ls (UFunc f) tys args order
  | Call (Method m, args, order) when generic_meth m [] args <> None ->
    let u, tys = Option.get (generic_meth m [] args) in
    generic_call env ls u tys args order
  | Call (GenericMethod (m, tys), args, order) when generic_meth m tys args <> None ->
    let u, tys = Option.get (generic_meth m tys args) in
    generic_call env ls u tys args order
  | Call (Ctor (c, _), args, order) when generic_init (made_cls x c) <> None ->
    let u, tys = Option.get (generic_init (made_cls x c)) in
    generic_call env ls u tys args order
  (* a constrained generic function's call: its combination's copy, a function of those types *)
  | Call (Generic (f, tys), args, order) when mono_copy f tys <> None -> call env ls (UFunc (Option.get (mono_copy f tys))) args order
  | Call (Method m, args, order) when m.moverrides = [] && not m.mvirtual -> call env ls (UMeth (norm_meth m [] args)) args order
  | Call (GenericMethod (m, tys), args, order) when m.moverrides = [] && not m.mvirtual && not (norm_meth m tys args == m) ->
    call env ls (UMeth (norm_meth m tys args)) args order
  (* inference: a virtual call on an object of an abstract type is a call of one of the
     methods that may run, an opaque test choosing *)
  | Call (Method m, args, _) when env.opq = 3 && (match[@warning "-4"] args with { ty = TClass rc; _ } :: _ -> not (has_ty env (TClass rc)) | _ -> true) ->
    let units = List.filter_map (fun (m : meth) -> unit_index env (UMeth m)) (m :: Semantic.Effects.all_overrides m) in
    let test = F.X (F.XOpaque (F.TBool, [], [], []), []) in
    let args = List.map (expr env ls) args in
    (match units with
     | [] -> outside "a method call that may be overridden"
     | u :: us -> List.fold_left (fun e u -> F.IfExp (test, F.Call (F.Func u, args), e)) (F.Call (F.Func u, args)) us)
  (* ... and C(args) of an abstract class with an __init__ a call of it, then an object *)
  | Call (Ctor (c, _), args, _) when env.opq = 3 && not (has_ty env x.ty) && made_by env (made_cls x c) <> None ->
    F.Call (F.Func (Option.get (made_by env (made_cls x c))), List.map (expr env ls) args)
  | Call (Ctor (c, _), args, _) when env.opq = 3 && not (has_ty env x.ty) && init_unit env (made_cls x c) <> None ->
    let i = Option.get (init_unit env (made_cls x c)) in
    let t = ty env x.ty in
    let o = F.X (F.XOpaque (t, [], [], []), []) in
    F.X (F.XOpaque (t, [ F.TNone ], [ exc_of Semantic.Exceptions.base_exc ], [ true ]), [ F.Call (F.Func i, o :: List.map (expr env ls) args) ])
  | Operator (_, _, m, a, b) when env.opq = 3 && unit_index env (UMeth m) <> None ->
    F.Call (F.Func (Option.get (unit_index env (UMeth m))), [ expr env ls a; expr env ls b ])
  (* a virtual call: the method of the receiver's class, of each class its type may hold *)
  | Call (Method m, (({ ty = TClass rc; _ } :: _) as args), order) ->
    if not (in_order order) then outside "arguments evaluated out of parameter order";
    let rec resolve (d : cls) =
      match own_method d m.mname with
      | Some md -> md
      | None -> (match d.base with Some b -> resolve b | None -> outside "a virtual call with no method for %s" d.cname) in
    let tbl = List.map (fun d ->
        match unit_index env (UMeth (resolve d)) with
        | Some i -> (cls_index env d, i)
        | None -> outside "a virtual call of a method outside the slice") (subtree rc) in
    F.Call (F.Virt (tbl, ty env x.ty), List.map (expr env ls) args)
  (* super().m(...): the base class's method itself, never virtual *)
  | Call (Super m, args, order) when m.mname <> "__init__" -> call env ls (UMeth m) args order
  | Call (Ctor (c, site), args, order) when init_of (made_cls x c) <> None ->
    let c = made_cls x c in
    ignore (cls_index env c);
    call env ls (UInit (Option.get (init_of c), maker_site env site)) args order
  (* a generic class made in a generic function, whose __init__ is not among those checked once *)
  | Call (Ctor (c, _), _, _) when !entries <> None && (made_cls x c).targs <> [] && own_method (generic_of (made_cls x c)) "__init__" <> None ->
    outside "an object made by an __init__ outside the slice"
  | Call (Ctor (c, site), args, order) ->
    let c = made_cls x c in
    if not (in_order order) then outside "arguments evaluated out of parameter order";
    F.Call (F.Ctor (cls_index env c, site), List.map (expr env ls) args)
  | Self -> (match ls.self with Some i -> F.Local i | None -> outside "self before its fields are set")
  (* a constant, as the compiler folds it (`2**32`) *)
  | Arith _ when x.ty = TInt && env.opq > 0 && !Syntax.Int_mode.bigint && Semantic.Types.const_big x <> None ->
    F.Int (Z.of_string (Syntax.Bigint.to_string (Option.get (Semantic.Types.const_big x))))
  | Arith _ when x.ty = TInt && env.opq > 0 && (not !Syntax.Int_mode.bigint) && Semantic.Types.const_value x <> None ->
    (* folded as an int of a fixed size wraps (`a // (1 << 40)` divides by no 0; `1 << 64` is 0) *)
    F.Int (Z.of_int64 (Option.get (Semantic.Types.const_value x)))
  | Arith (op, a, b) when x.ty = TInt -> int_arith op b (expr env ls a) (expr env ls b)
  | Neg a when x.ty = TInt -> F.Neg (expr env ls a)
  | Not a -> F.Not (expr env ls a)
  (* `a == b` of a class with its own __eq__ (no subclass, so no reflected __eq__ comes first):
     a.__eq__(b); `!=` its negation, as object.__ne__ (where the class has no __ne__). Not where it may
     return NotImplemented: b's is asked too then *)
  | Compare (((Eq | NotEq) as op), ({ ty = TClass c; _ } as a), b)
    when c.subclasses = [] && own_method (norm_cls c) "__eq__" <> None && own_method c "__ne__" = None
      && not (Semantic.Dunders.eq_may_decline c) ->
    let m = Option.get (own_method (norm_cls c) "__eq__") in
    let call = expr env ls { x with e = Call (Method m, [ a; b ], [ 0; 1 ]); ty = TBool } in
    if op = Eq then call else F.Not call
  | Widen y when (match[@warning "-4"] y.ty, x.ty with TMaybe _, _ | _, TMaybe _ -> true | _ -> false) -> expr env ls y
  | Widen y when env.opq > 0 && (match[@warning "-4"] y.ty with TLiteral _ -> true | _ -> false) -> expr env ls y
  | Compare (op, a, b) when a.ty = TInt && b.ty = TInt -> F.Compare (cmpop op, expr env ls a, expr env ls b)
  | Compare (op, a, b) when a.ty = TStr && b.ty = TStr -> F.StrCompare (cmpop op, expr env ls a, expr env ls b)
  | Str s -> F.Str (code_points s)
  | Arith (Add, a, b) when x.ty = TStr && a.ty = TStr && b.ty = TStr -> F.Concat (expr env ls a, expr env ls b)
  | Call (Builtin { bk = Len; _ }, [ a ], _) when a.ty = TStr -> F.Len (expr env ls a)
  | Call (Builtin { bk = Len; _ }, [ ({ ty = TList _; _ } as a) ], _) -> F.Len (expr env ls a)
  | (Call (Builtin { bk = Len | Contains _; _ }, ({ ty = TDict _; _ } as d) :: _, _) | Index (({ ty = TDict _; _ } as d), _)) when not (has_ty env d.ty) ->
    outside "a dict whose keys are not ints or strs"
  | Call (Builtin { bk = Len; _ }, [ ({ ty = TDict _; _ } as a) ], _) -> F.X (F.XDictLen, [ expr env ls a ])
  (* a dict display: its keys and values in order, a later key's value replacing an earlier's *)
  | Call (Builtin { bk = DictLit; _ }, args, order) -> (
    if not (in_order order) then outside "arguments evaluated out of parameter order";
    match[@warning "-4"] x.ty with
    | TDict _ when not (has_ty env x.ty) -> outside "a dict whose keys are not ints or strs"
    | TDict (k, v) -> F.X (F.XDictNew (ty env k, ty env v), List.map (expr env ls) args)
    | _ -> outside "a dict display of no dict type")
  | Index (({ ty = TDict _; _ } as d), k) -> F.X (F.XDictGet, [ expr env ls d; expr env ls k ])
  (* `k in d` evaluates k first: kept to a dict in a local, whose read does nothing *)
  | Call (Builtin { bk = Contains neg; _ }, [ ({ ty = TDict _; e = Local _; _ } as d); k ], _) ->
    let t = F.X (F.XDictHas, [ expr env ls d; expr env ls k ]) in
    if neg then F.Not t else t
  | ListLit es -> (
    match x.ty with
    | TList t -> F.ListLit (ty env t, List.map (expr env ls) es)
    | TInt
    | TFloat
    | TBool
    | TStr
    | TBytes
    | TByteArray
    | TArray _
    | TNone
    | TTuple _
    | TTupleOf _
    | TClass _
    | TOptional _
    | TIter _
    | TGen _
    | TCoro _
    | TJob _
    | TExecutor
    | TDict _
    | TDictView _
    | TSet _
    | TFrozenSet _
    | TExcType
    | TTraceback
    | TEnum _
    | TFixed _
    | TFunc _
    | TVar _
    | TUnion _
    | TAny
    | TType _
    | TLiteral _ | TMaybe _ -> outside "a list literal of no list type")
  | Index (({ ty = TList t; _ } as l), i) when i.ty = TInt && safe_index l ->
    F.X (F.XOpaque (ty env t, [ ty env l.ty; F.TInt ], [], [ false; true ]), [ expr env ls l; expr env ls i ])
  | Index (({ ty = TList _; _ } as l), i) when i.ty = TInt -> F.Index (expr env ls l, expr env ls i)
  (* an item of a tuple at a constant index: in range, as the compiler checks *)
  | Index (({ ty = TTuple ts; _ } as a), { e = Int k; _ }) ->
    let n = List.length ts in
    let k = Int64.to_int k in
    let k = if k < 0 then n + k else k in
    if k < 0 || k >= n then outside "a tuple index out of range";
    F.X (F.XTupleGet k, [ expr env ls a ])
  | Call (Builtin { bk = Append; _ }, [ l; a ], order) ->
    if not (in_order order) then outside "arguments evaluated out of parameter order";
    F.Append (expr env ls l, expr env ls a)
  | Call (Builtin { bk = StrOf; _ }, [ a ], _) when printable a.ty -> F.Format [ expr env ls a ]
  | Format parts ->
    F.Format (List.map (function
        | FLit s -> F.Str (code_points s)
        | FValue a when printable a.ty -> expr env ls a
        | FValue _ -> outside "an f-string of a value other than an int, a bool, None or a str"
        | FFixed _ -> outside "an f-string with a format spec") parts)
  | And l when x.ty = TBool -> chain env ls (fun a b -> F.And (a, b)) l
  | Or l when x.ty = TBool -> chain env ls (fun a b -> F.Or (a, b)) l
  | IfExp (c, a, b) -> F.IfExp (expr env ls c, expr env ls a, expr env ls b)
  | IsNone (a, is_) -> F.IsNone (expr env ls a, is_)
  | NotNone (a, (Passed | Raises _)) when env.opq > 0 && (match[@warning "-4"] ty env a.ty with F.TOptional _ -> false | _ -> true) ->
    outside "a narrowed read of a type outside the slice"
  | NotNone (a, (Passed | Raises _)) -> F.NotNone (expr env ls a)
  (* None read for an attribute raises AttributeError, not the TypeError NotNone raises *)
  | NotNone (_, (Attr _ | AttrStore _)) -> outside "a narrowed field read for an attribute"
  | NotNone (_, KeyOf) -> outside "a key that may be None"
  (* a condition that is not a bool: an int is true unless 0; an object (a plain dataclass,
     without __bool__ or __len__) is true unless None *)
  | Truth a when a.ty = TInt -> F.Compare (F.NotEq, expr env ls a, F.Int Big_int_Z.zero_big_int)
  | Truth a when a.ty = TStr -> F.StrCompare (F.NotEq, expr env ls a, F.Str [])
  | Truth ({ ty = TClass _ | TOptional (TClass _); _ } as a) when has_ty env a.ty -> F.IsNone (expr env ls a, false)
  | Truth ({ ty = TOptional u; e = Local _; _ } as a) when env.opq > 0 ->
    F.And (F.IsNone (expr env ls a, false), part env ls TBool (if env.opq = 2 then opaque_raises x else [ exc_of Semantic.Exceptions.base_exc ]) [ a ])
    |> fun e -> ignore (ty env u); e
  (* t[k] of a tuple, k a constant within it (Check_tools.tuple_item) *)
  | Call (Builtin { bk = Runtime; info = { bcall = CFunc fn; _ }; _ }, [ ({ ty = TTuple ts; _ } as a) ], _)
    when String.length fn > 9 && String.sub fn 0 9 = "std::get<" ->
    let k = int_of_string (String.sub fn 9 (String.length fn - 10)) in
    if k < 0 || k >= List.length ts then outside "a tuple index out of range";
    F.X (F.XTupleGet k, [ expr env ls a ])
  (* Any: a value boxed as it is; a test of its kind; a read as a type, which tests it again *)
  | Call (Builtin { bk = AnyBox; _ }, [ a ], _) -> expr env ls a
  | Call (Builtin { bk = AnyIs t; _ }, [ ({ e = Local _; _ } as a) ], _) -> (
    let test k = F.X (F.XIsKind k, [ expr env ls a ]) in
    match[@warning "-4"] t with
    (* isinstance(True, int) holds: an int test takes a bool too *)
    | TLiteral (TInt, []) -> test F.VKInt
    | TInt -> F.Or (test F.VKInt, test F.VKBool)
    | TBool -> test F.VKBool
    | TFloat -> test F.VKFloat
    | TStr -> test F.VKStr
    | TNone -> test F.VKNone
    | t -> outside "an isinstance of an Any against %s" (ty_name t))
  | Call (Builtin { bk = AnyGet t; _ }, [ a ], _) -> (
    let get k = F.X (F.XAnyGet k, [ expr env ls a ]) in
    match[@warning "-4"] t with
    | TInt -> get F.VKInt
    | TBool -> get F.VKBool
    | TFloat -> get F.VKFloat
    | TStr -> get F.VKStr
    | TNone -> get F.VKNone
    | t -> outside "an Any read as %s" (ty_name t))
  | Call (Builtin b, _, _) -> outside "a built-in call (%s)" (builtin_name b.bk)
  | Call ((Method _ | GenericMethod _ | Super _), _, _) -> outside "a method call that may be overridden"
  | Float (f, _) -> F.X (F.XFloat f, [])
  (* a union holds its member's value as it is: a member is a union by subtyping *)
  | (ToUnion (_, a) | WidenUnion a) when whole_union x.ty && not (whole_union a.ty) ->
    F.X (F.XOpaque (ty env x.ty, [ ty env a.ty ], [], same), [ expr env ls a ])
  | ToUnion (_, a) | WidenUnion a -> ignore (ty env x.ty); expr env ls a
  (* a member read: the checker takes it from what the tests showed *)
  (* (what a test shows of a module variable, or of a local shared with a closure, is the
     compiler's to know: it may test again, an opaque part) *)
  | UnionGet (({ e = Local v; _ } as a), _) when has_ty env a.ty && told_apart env a.ty && not (env.opq > 0 && (v.vglobal <> None || may_change a)) -> expr env ls a
  | UnionGet _ -> outside "a member read of a union other than a local's"
  | IsInstance (a, _) when env.opq > 0 && not (told_apart env a.ty) -> outside "a test of a union with a member of a type outside the slice"
  | IsInstance (a, i) -> (
    match a.ty with
    | TUnion ts -> (
      if not (has_ty env a.ty) then outside "a union whose members a run-time test cannot tell apart";
      match member_kinds (List.nth ts i) with
      | [ k ] -> F.X (F.XIsKind k, [ expr env ls a ])
      | _ -> outside "an isinstance of a member of two kinds")
    | _ -> outside "an isinstance of something other than a union")
  | ToFloat _ -> outside "a conversion to float"
  | Index _ -> outside "an index of something other than a list"
  | TupleLit es when (match[@warning "-4"] x.ty with TTuple _ -> true | _ -> false) -> F.X (F.XTuple, List.map (expr env ls) es)
  | TupleLit _ -> outside "a tuple"
  (* a function value: an object of its kind, its captured values read now *)
  | Closure f | FuncRef f -> fv_new env ls x f
  | GenericRef (g, tys) -> (
    match mono_copy g (List.map sub_ty tys) with
    | Some g' -> fv_new env ls x g'
    | None -> outside "a generic function as a value")
  (* a call of a function value: the function of the value's kind *)
  | CallValue (({ ty = TFunc (_, r); _ } as fx), args, order) ->
    if not (in_order order || env.opq = 3) then outside "arguments evaluated out of parameter order";
    let tbl = fv_table env fx.ty in
    F.Call (F.Virt (tbl, ty env r), expr env ls fx :: List.map (expr env ls) args)
  | CallValue _ -> outside "a call of a function value"
  | Comp _ -> outside "a comprehension"
  | Const { kvalue = { e = Int _ | Bool _ | Str _; _ } as y; _ } when env.opq > 0 && equal_ty y.ty x.ty -> expr env ls y
  | Const _ -> outside "an expression outside the slice (a constant)"
  | Call _ -> outside "an expression outside the slice (a call)"
  | Arith _ -> outside "an expression outside the slice (an arithmetic operation)"
  | Neg _ -> outside "an expression outside the slice (a negation)"
  | Compare _ -> outside "an expression outside the slice (a comparison)"
  | Chain _ -> outside "an expression outside the slice (a chained comparison)"
  | And _ | Or _ -> outside "an expression outside the slice (and/or)"
  | Pack _ -> outside "an expression outside the slice (a pack)"
  | Widen _ -> outside "an expression outside the slice (a widening)"
  | UnionCast _ -> outside "an expression outside the slice (a union cast)"
  | InstanceOf _ -> outside "an expression outside the slice (isinstance)"
  | NarrowedAs _ -> outside "an expression outside the slice (a narrowed value)"
  | TypeOf _ | TypeRef _ -> outside "an expression outside the slice (a type value)"
  | BoundMethod _ -> outside "an expression outside the slice (a bound method)"
  | HasField _ -> outside "an expression outside the slice (hasattr)"
  | Truth _ -> outside "an expression outside the slice (a truth test)"
  | Operator _ -> outside "an expression outside the slice (an operator method)"
  | EnumMember _ -> outside "an expression outside the slice (an enum member)"
  | Bytes _ -> outside "an expression outside the slice (bytes)"

and fv_new env ls (x : expr) (f : func) =
  match index_of (fun a (b, _) -> same_fv a b) (match[@warning "-4"] x.e with Closure _ -> FClo f | _ -> FRef f) !fv_list with
  | None -> outside "a function value the slice did not find"
  | Some i ->
    let kind, _ = List.nth !fv_list i in
    ignore (fv_kinds env (sub_ty x.ty));
    let caps, self = match kind with FClo f -> (f.captures, f.captures_self <> None) | FRef _ -> ([], false) in
    F.Call (F.Ctor (List.length env.classes + i, init_site_fv),
            (if self then [ expr env ls { x with e = Self } ] else [])
            @ List.map (fun (v : var) -> if v.boxed then F.Local (cell_local env ls v) else F.Local (local env ls v)) caps)

and call env ls u args order =
  if not (in_order order || env.opq = 3) then outside "arguments evaluated out of parameter order";
  if env.opq <> 3 && is_generator u then outside "a generator made";
  match unit_index env u with
  | Some i -> F.Call (F.Func i, List.map (expr env ls) args)
  | None -> outside "a call of %s, outside the slice" (unit_name u)

and generic_call env ls u tys args order =
  if not (in_order order) then outside "arguments evaluated out of parameter order";
  let e = Option.get !entries in
  let call = (Option.get (generic_index u), type_args env (known_own e.known u) u tys) in
  (* a member (None, a dict) where the callee takes a union that is a parameter of its own: a value of it *)
  let own = List.map2 (fun (p : Syntax.Ast.type_param) t -> (p.tname, t)) (unit_tparams u) tys in
  let rec put t = match[@warning "-4"] t with TVar n when List.mem_assoc n own -> List.assoc n own | t -> Semantic.Types.map_ty put t in
  let ps = match u with
    | UFunc f | UVal (FClo f | FRef f) -> List.map (fun (p : param) -> Some p.pty) f.fsig.params
    | UMeth m -> None :: List.map (fun (p : param) -> Some p.pty) m.msig.params
    | UInit (m, _) -> List.map (fun (p : param) -> Some p.pty) m.msig.params in
  let arg i (a : expr) = match Option.join (List.nth_opt ps i) with
    | Some t when whole_union (put t) && not (equal_ty a.ty (put t)) -> F.X (F.XOpaque (ty env (put t), [ ty env a.ty ], [], same), [ expr env ls a ])
    | Some _ | None -> expr env ls a in
  let args = List.mapi arg args in
  let k = match index_of ( = ) call e.calls with
    | Some k -> k
    | None -> e.calls <- e.calls @ [ call ]; List.length e.calls - 1 in
  F.Call (F.Func (e.before + k), args)

and chain env ls mk = function
  | [] -> outside "an empty and/or"
  | [ a ] -> expr env ls a
  | a :: r -> mk (expr env ls a) (chain env ls mk r)

(* The slice evaluates `o.f = e` object first, CPython value first: only an object that is a
   local or `self` (so the order cannot show) is taken. *)
let target env ls (o : expr) =
  match o.e with Local _ | Self -> expr env ls o | (Int _ | Float _ | Bool _ | Str _ | None_ | Const _ | Field _ | Call _ | Arith _ | Neg _ | Not _ | Compare _ | Chain _ | And _ | Or _ | IfExp _ | Index _ | ListLit _ | TupleLit _ | Pack _ | Format _ | ToFloat _ | Widen _ | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | IsInstance _ | InstanceOf _ | NarrowedAs _ | TypeOf _ | TypeRef _ | Closure _ | FuncRef _ | GenericRef _ | BoundMethod _ | NotNone _ | HasField _ | CallValue _ | Truth _ | IsNone _ | Operator _ | EnumMember _ | Comp _ | Bytes _ | BigInt _) -> outside "a field store on an object that is not a local"
