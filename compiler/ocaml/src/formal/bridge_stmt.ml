(* SPDX-License-Identifier: MIT *)
(* The HIR for the proofs (Bridge): statements. *)

(* Every match here is exhaustive with no catch-all over a variant (warnings 4 and 8 are
   errors): a constructor added to the HIR stops the build until this file decides about it.
   A match marked [@warning "-4"] keeps only wildcards inside constructor arguments (any value
   there). *)
[@@@warning "@4@8@11@12"]

open Hir
open Bridge_base
open Bridge_expr
module F = Formal_hir

(* The locals that a loop's [body] has given a value at each of its own breaks, those of [set] among them; None: it has none *)
let rec at_breaks (set : var list) (body : stmt list) : var list option =
  let both a b = match a, b with
    | None, o | o, None -> o
    | Some a, Some b -> Some (List.filter (fun v -> List.memq v b) a) in
  let found = ref None in
  (* what is assigned after the statements; None: nothing runs on *)
  let rec run set (l : stmt list) : var list option =
    match[@warning "-4"] l with
    | [] -> Some set
    | { s = ForRange (v, _, _, _, b) | ForList (v, _, b) | ForIter (v, _, b); _ } :: { s = If ({ e = Not { e = Local f; _ }; _ }, e, []); _ } :: rest
      when Semantic.Context.Hidden.is_broke f.vname -> on (both (at_breaks (v :: set) b) (run set e)) rest
    | s :: rest -> on (step set s) rest
  and on st rest = Option.bind st (fun set -> run set rest)
  and step set (s : stmt) : var list option =
    match[@warning "-4"] s.s with
    | Assign (v, _) -> Some (v :: set)
    | If (_, a, b) -> let a = run set a in both a (run set b)
    | Break -> found := both !found (Some set); None
    | Continue | Return _ | Raise _ -> None
    (* (a finally that breaks or goes on itself is followed from what held before) *)
    | Try (b, hs, o, f) ->
      let ran = on (run set b) o in
      let after = List.fold_left (fun acc h -> both acc (run set h.hbody)) ran hs in
      (match run set f with None -> None | Some _ -> after)
    | _ -> Some set in
  ignore (run set body);
  !found

(* The test that a condition f(x) of a TypeIs[T] ends in (Check_operators.told: [said] is the call, [is] the test, a TypeError where the
   two differ, then [is]): asked again in the place of the hidden local that holds it, so that the condition says what the
   test does. The same value: only tests of it and raises come between, and the test reads locals and fields alone. *)
let told_test (ss : stmt list) (h : var) : expr option =
  let rec reads (x : expr) = match[@warning "-4"] x.e with
    | Local v -> v.vglobal = None && not v.boxed
    | Self -> true
    | Field (o, _, _) -> reads o
    | _ -> false in
  let rec test (x : expr) = match[@warning "-4"] x.e with
    | IsInstance (a, _) | InstanceOf (a, _) | IsNone (a, _) -> reads a
    | Not a | Truth a -> test a
    | And xs | Or xs -> List.for_all test xs
    | _ -> false in
  let stops (s : stmt) = match[@warning "-4"] s.s with If (_, [ { s = Raise _; _ } ], []) -> true | _ -> false in
  let rec from (ss : stmt list) = match[@warning "-4"] ss with
    | { s = Assign (v, x); _ } :: rest when v == h -> if test x && List.for_all stops rest then Some x else None
    | _ :: rest -> from rest
    | [] -> None in
  from ss

(* A comprehension (Comp: the statements that build its hidden local, then the local) where the
   slice's expressions cannot have statements: run before the statement, when nothing the
   statement evaluates before it can tell (only literals and locals: the comprehension's
   statements assign only its own locals), so the order of effects and exceptions is CPython's.
   The comprehensions of [x] evaluated first, and [x] with each of them its hidden local. *)
let hoist_expr all (x : expr) : stmt list * expr =
  let pre = ref [] and ok = ref true in
  let rec go (x : expr) : expr =
    match[@warning "-4"] x.e with
    (* (inference compares types only: any of them) *)
    | _ when all && (match[@warning "-4"] x.e with Comp _ -> false | _ -> true) -> map_children go x
    | Comp (ss, h) when !ok || all ->
      pre := !pre @ ss;
      (match told_test ss h with Some test when not all -> { test with loc = x.loc } | _ -> Hir.mk (Local h) x.ty x.loc)
    | Int _ | Bool _ | Str _ | None_ | Float _ -> x
    | Local v when v.vglobal = None -> x
    | Call (c, args, order) when in_order order && (match[@warning "-4"] c with Func _ | Generic _ | Method _ | Super _ | Builtin _ | Ctor _ -> true | _ -> false) ->
      let args = List.map go args in
      ok := false;
      { x with e = Call (c, args, order) }
    | Arith (op, a, b) -> let a = go a in let b = go b in ok := false; { x with e = Arith (op, a, b) }
    | Compare (op, a, b) -> let a = go a in let b = go b in ok := false; { x with e = Compare (op, a, b) }
    | Neg a -> let a = go a in ok := false; { x with e = Neg a }
    | Not a -> let a = go a in ok := false; { x with e = Not a }
    | Truth a -> let a = go a in ok := false; { x with e = Truth a }
    | ToFloat a -> let a = go a in ok := false; { x with e = ToFloat a }
    | Field (o, c, f) -> let o = go o in ok := false; { x with e = Field (o, c, f) }
    | ListLit es -> let es = List.map go es in ok := false; { x with e = ListLit es }
    | _ -> ok := false; x in
  let x = go x in
  (!pre, x)

let hoist_stmt ?(all = false) (s : stmt) : stmt list * stmt =
  let with_ x mk = match hoist_expr all x with [], _ -> ([], s) | pre, x' -> (pre, { s with s = mk x' }) in
  match[@warning "-4"] s.s with
  | Assign (v, x) -> with_ x (fun x -> Assign (v, x))
  | AugLocal (v, op, x) when v.vglobal = None -> with_ x (fun x -> AugLocal (v, op, x))
  | ExprStmt x -> with_ x (fun x -> ExprStmt x)
  | Return (Some x) -> with_ x (fun x -> Return (Some x))
  | If (c, a, b) -> with_ c (fun c -> If (c, a, b))
  | ForList (v, xs, body) -> with_ xs (fun xs -> ForList (v, xs, body))
  | While (c, body) when all -> with_ c (fun c -> While (c, body))
  | ForIter (v, xs, body) when all -> with_ xs (fun xs -> ForIter (v, xs, body))
  | Unpack (vs, x) when all -> with_ x (fun x -> Unpack (vs, x))
  | Yield (x, v) when all -> with_ x (fun x -> Yield (x, v))
  | YieldFrom (x, v) when all -> with_ x (fun x -> YieldFrom (x, v))
  | Raise (Some x, v) when all -> with_ x (fun x -> Raise (Some x, v))
  | With (x, v, a, b, body) when all -> with_ x (fun x -> With (x, v, a, b, body))
  | SetField (o, c, f, x) when all -> with_ x (fun x -> SetField (o, c, f, x))
  | AugField (o, c, f, op, x) when all -> with_ x (fun x -> AugField (o, c, f, op, x))
  | SetIndex (l, i, x) when all -> with_ x (fun x -> SetIndex (l, i, x))
  | AugIndex (l, i, op, x) when all -> with_ x (fun x -> AugIndex (l, i, op, x))
  | ForRange (v, a, b, k, body) when all ->
    let pre, a = hoist_expr all a in
    let pre', b = hoist_expr all b in
    if pre @ pre' = [] then ([], s) else (pre @ pre', { s with s = ForRange (v, a, b, k, body) })
  | _ -> ([], s)

(* `case True: A`, `case False: B`, then C, of a local that is a union with bool in it: if it is a bool, A or B by its value,
   else C. The same in the same order (each test only reads the local), and what is left in C is seen to be no bool. *)
let bool_cases (s : stmt) : stmt option =
  let case (c : expr) = match[@warning "-4"] c.e with
    | And [ ({ e = IsInstance ({ e = Local v; _ }, i); _ } as is); ({ e = UnionGet ({ e = Local w; _ }, k); _ } as got) ] when v == w && i = k && got.ty = TBool -> Some (v, is, got, true)
    | And [ ({ e = IsInstance ({ e = Local v; _ }, i); _ } as is); { e = Not ({ e = UnionGet ({ e = Local w; _ }, k); _ } as got); _ } ] when v == w && i = k && got.ty = TBool -> Some (v, is, got, false)
    | _ -> None in
  match[@warning "-4"] s.s with
  | If (c, a, [ ({ s = If (d, b, rest); _ } as inner) ]) -> (
    match case c, case d with
    | Some (v, is, got, yes), Some (w, _, _, no) when v == w && yes <> no && not v.boxed && v.vglobal = None ->
      let on_true, on_false = if yes then (a, b) else (b, a) in
      Some { s with s = If (is, [ { inner with s = If (got, on_true, on_false) } ], rest) }
    | _ -> None)
  | _ -> None

(* The unit of a method no subclass overrides, where the slice has it *)
let own_unit env (m : meth) = if m.moverrides = [] then unit_index env (UMeth (norm_meth m [] [])) else None

(* [e] yielded: a row of the generator's *)
let yielded env ls (e : F.expr) =
  let g, t = Option.get ls.gen in
  let n, rest = match[@warning "-4"] tag_of t with Some (n, _ :: rest) -> (n, rest) | _ -> outside "a generator of no iterator type" in
  F.ExprStmt (F.Append (F.Local g, F.X (F.XTuple, tag n :: e :: List.map (fun t -> F.X (F.XOpaque (ty env t, [], [], []), [])) rest)))

let rec stmt env ls (s : stmt) : F.stmt =
  match[@warning "-4"] s.s with
  | Assign (v, x) when v.vglobal <> None -> F.SetGlobal (global env v, expr env ls x)
  | Assign (v, x) when v.boxed ->
    let e = expr env ls x in
    let c = cell_local env ls v in
    F.SetField (F.Local c, cell_index env v, 0, e)
  | AugLocal (v, op, x) when v.boxed && v.vglobal = None && List.mem (sub_ty v.vty) [ TInt; TFloat; TStr ] ->
    let t = sub_ty v.vty in
    stmt env ls { s with s = Assign (v, { e = Arith (op, { e = Local v; ty = t; loc = x.loc }, x); ty = t; loc = x.loc }) }
  | Assign (v, x) -> F.Assign (local env ls v, expr env ls x)
  | AugLocal (v, op, x) when sub_ty v.vty = TInt && v.vglobal <> None ->
    let g = global env v in
    F.SetGlobal (g, int_arith op x (F.Global g) (expr env ls x))
  | AugLocal (v, op, x) when sub_ty v.vty = TInt ->
    let i = local env ls v in
    F.Assign (i, int_arith op x (F.Local i) (expr env ls x))
  (* `v op= x` of a float or a str: `v = v op x` (an immutable value: no in-place operator) *)
  | AugLocal (v, op, x) when v.vglobal = None && (sub_ty v.vty = TFloat || sub_ty v.vty = TStr) ->
    let t = sub_ty v.vty in
    let i = local env ls v in
    F.Assign (i, expr env ls { e = Arith (op, { e = Local v; ty = t; loc = x.loc }, x); ty = t; loc = x.loc })
  | SetField (o, c, f, x) -> let c = recv_cls o c in F.SetField (target env ls o, cls_index env c, field_index env c f, expr env ls x)
  | AugField (o, c, f, op, x) when f.fty = TInt ->
    let c = recv_cls o c in
    let o' = target env ls o and ci = cls_index env c and fi = field_index env c f in
    F.SetField (o', ci, fi, int_arith op x (F.Field (o', ci, fi)) (expr env ls x))
  (* a print of other values: for the checker, an opaque part over its arguments (the
     interpreter's text of them is Prims', not the typed slice's) *)
  | ExprStmt ({ e = Call (Builtin { bk = Print (false, false); _ }, args, _); _ } as x)
    when env.opq > 0 && (not env.run) && not (List.for_all (fun (a : expr) -> printable a.ty) args) ->
    (match opaque env ls x with Some e -> F.ExprStmt e | None -> outside "a print of a value outside the slice")
  | ExprStmt { e = Call (Builtin { bk = Print (false, false); _ }, args, order); _ } ->
    if not (in_order order) then outside "arguments evaluated out of parameter order";
    List.iter (fun (a : expr) ->
        if not (printable a.ty) then outside "a print of a value other than an int, a bool, None or a str") args;
    F.Print (List.map (expr env ls) args)
  | ExprStmt x -> (
    (* a value thrown away: an opaque call's may be of any type, taken as None *)
    match expr env ls x with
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
      | F.X _ ) as e -> F.ExprStmt e
    | exception (Outside _ as out) when env.opq > 0 -> (
      match opaque env ls { x with ty = TNone } with Some e -> F.ExprStmt e | None -> raise out))
  | If (c, a, b) -> F.If (expr env ls c, block env ls a, block env ls b)
  | While (c, b) -> F.While (expr env ls c, block env ls b)
  | ForRange (v, a, b, step, body) when sub_ty v.vty = TInt ->
    let i = local env ls v in
    F.ForRange (i, expr env ls a, expr env ls b, Big_int_Z.big_int_of_int64 step, block env ls body)
  (* an __init__ returns the object it made *)
  | Return None when ls.init -> F.Return (Some (F.Local (Option.get ls.self)))
  | Return x -> F.Return (Option.map (expr env ls) x)
  | Break -> F.Break
  | Continue -> F.Continue
  | Pass -> F.Pass
  (* `raise ValueError` / `raise ValueError()`: the runtime makes a built-in exception *)
  | Raise (Some { e = Call (Builtin { bk = Runtime; info = { bcall = CFunc fn; _ } }, [], _); ty = TClass c; _ }, None)
    when fn = "snakehead::exception_with<snakehead::" ^ c.cname ^ ">" -> F.Raise (exc_of c)
  (* `raise ValueError("...")`: a literal message (its args, boxed as Any), which only a handler
     binding the exception (outside the slice) or the traceback (stderr) reads *)
  | Raise (Some { e = Call (Builtin { bk = Runtime; info = { bcall = CFunc fn; _ } },
                           [ { e = Call (Builtin { bk = AnyBox; _ }, [ { e = Str _; _ } ], _); _ } ], _); ty = TClass c; _ }, None)
    when fn = "snakehead::exception_with<snakehead::" ^ c.cname ^ ">" -> F.Raise (exc_of c)
  | Raise (Some { e = Call (Builtin { bk = Runtime; _ }, _ :: _, _); _ }, None) -> outside "an exception with arguments"
  (* inference: only that the statement ends its block, and what its value names *)
  | Raise _ when env.opq = 3 ->
    F.Raise (exc_of Semantic.Exceptions.base_exc)
  | Raise (None, _) -> outside "a re-raise"
  | Raise (_, Some _) -> outside "a raise from"
  | Raise _ -> outside "a raise outside the slice"
  | Try (b, hs, o, f) ->
    let handler (h : handler) =
      let bound = match h.hvar with
        | None -> []
        (* the exception object: any value of its (abstract) type *)
        | Some v when env.opq > 0 ->
          let t = ty env v.vty in
          [ F.Assign (local env ls v, F.X (F.XOpaque (t, [], [], []), [])) ]
        | Some _ -> outside "a handler binding the exception" in
      (List.map class_exc h.hclasses, bound @ block env ls h.hbody)
    in
    F.Try (block env ls b, List.map handler hs, block env ls o, block env ls f)
  | ForIter _ -> outside "a for over a generator"
  | SetIndex (({ ty = TList t; _ } as l), i, x) when i.ty = TInt && safe_index l ->
    F.ExprStmt (F.X (F.XOpaque (F.TNone, [ ty env l.ty; F.TInt; ty env t ], [], [ false; true; false ]), [ expr env ls l; expr env ls i; expr env ls x ]))
  | SetIndex (({ ty = TList _; _ } as l), i, x) when i.ty = TInt ->
    F.SetIndex (expr env ls l, expr env ls i, expr env ls x)
  | SetIndex _ -> outside "an index store into something other than a list"
  | AugIndex _ -> outside "an augmented index store"
  | Unpack _ -> outside "an unpacking assignment of something other than a tuple"
  | With _ -> outside "a with statement"
  | AugLocal _
  | AugField _
  | ForRange _
  | ForList _
  | Yield _
  | YieldFrom _
  | Await _
  | SuperInit
  | BaseInit _ -> outside "a statement outside the slice"

(* `for v in xs`: the list and the next position in two hidden locals, then the loop. *)
and stmts env ls (s : stmt) : F.stmt list =
  match hoist_stmt ~all:(env.opq = 3) s with
  | [], _ -> stmts_of env ls s
  | pre, s' -> block env ls pre @ stmts env ls s'

and stmts_of env ls (s : stmt) : F.stmt list =
  (* (what the statement keeps is Escape's word too) *)
  let act t parts =
    let kept = Semantic.Escape.kept_by s in
    F.ExprStmt (part ~lent:(fun y -> env.opq = 2 && not (List.exists (fun (z, _) -> z == y) kept)) env ls t (part_raises env s) parts) in
  (* [v = e] for a variable of any kind: a module variable's store is an opaque part taking a
     value of its declared type *)
  let set (v : var) (e : F.expr) =
    if v.vglobal <> None then begin
      if env.opq = 0 then only_run env "a module variable";
      let plain = match[@warning "-4"] v.vty with TInt | TBool | TNone | TStr | TFloat -> true | _ -> false in
      F.ExprStmt (F.X (F.XOpaque (F.TNone, [ ty env v.vty ], [], [ plain ]), [ e ]))
    end
    else if v.boxed then (let c = cell_local env ls v in F.SetField (F.Local c, cell_index env v, 0, e))
    else F.Assign (local env ls v, e) in
  (* the loop of `for v in it` over what is not a list: any number of times, any value of the
     variable's type *)
  let any_loop (v : var) (it : expr) body =
    let e = expr env ls it in
    let tmp = fresh_local ls it.ty in
    let given = if env.opq = 3 then elem it.ty (F.Local tmp) else None in
    (* what iterating it raises, by the compiler's word that of the loop with no body; it keeps
       nothing *)
    let bare = match[@warning "-4"] s.s with ForList _ -> ForList (v, it, []) | _ -> ForIter (v, it, []) in
    (* (the RuntimeError of a dict that changes its size is raised by what the body does to it) *)
    let rs = if env.opq = 2 then slice_raises (Semantic.Effects.(union (stmt_raises { s with s = bare }) (stmt_op_raises s))) else part_raises env s in
    let next t = F.X (F.XOpaque (t, [ ty env it.ty ], rs, [ env.opq = 2 ]), [ F.Local tmp ]) in
    [ F.Assign (tmp, e); F.While ((if given = None then next F.TBool else any_bool), set v (match given with Some e -> e | None -> next (ty env v.vty)) :: block env ls body) ] in
  let types_only = env.opq = 3 in
  let dict_set d k v =
    (* `d[k] = v` evaluates v first, then d and k: v into a new local *)
    let e = expr env ls v in
    let tmp = fresh_local ls v.ty in
    [ F.Assign (tmp, e); F.ExprStmt (F.X (F.XDictSet, [ expr env ls d; expr env ls k; F.Local tmp ])) ]
  in
  let s = match bool_cases s with Some s -> s | None -> s in
  match[@warning "-4"] s.s with
  | ExprStmt { e = Call (Builtin { bk = DictSet; _ }, [ ({ ty = TDict _; _ } as d); k; v ], _); _ } when has_ty env d.ty -> dict_set d k v
  | SetIndex (({ ty = TDict _; _ } as d), k, v) when has_ty env d.ty -> dict_set d k v
  (* `a, b = t` of a tuple: t into a new local, then each item in order (CPython unpacks the
     whole tuple first, but a tuple's items are read without effects) *)
  | Unpack (vs, ({ ty = TTuple ts; _ } as x)) when List.length vs = List.length ts ->
    let e = expr env ls x in
    let tmp = fresh_local ls x.ty in
    F.Assign (tmp, e)
    :: List.mapi (fun i (v : var) ->
        if v.vglobal <> None then outside "an unpacking into a module variable";
        F.Assign (local env ls v, F.X (F.XTupleGet i, [ F.Local tmp ]))) vs
  (* a failed assert: its message evaluated, then the error *)
  | While (({ e = Bool true; _ } as c), b) when !no_way_past && not (Semantic.Defassign.breaks b) ->
    [ F.While (expr env ls c, block env ls b); F.Raise (exc_of Semantic.Exceptions.base_exc) ]
  | ExprStmt { e = Call (Builtin { info = { bcall = CFunc "snakehead::unreachable"; _ }; _ }, _, _); _ } when !no_way_past ->
    [ F.Raise (exc_of Semantic.Exceptions.base_exc) ]
  | ExprStmt { e = Call (Builtin { bk = AssertFail; _ }, args, _); _ } when env.opq > 0 ->
    (if args = [] then [] else
       let rs = if env.opq = 2 then slice_raises (List.concat_map Semantic.Effects.expr_raises args) else [ exc_of Semantic.Exceptions.base_exc ] in
       [ F.ExprStmt (part env ls TNone rs args) ])
    @ [ F.Raise (match List.find_opt (fun (n, _, _) -> n = "AssertionError") excs with Some (_, x, _) -> x | None -> outside "AssertionError") ]
  (* with opaque parts: *)
  | Assign (v, x) when v.vglobal <> None && env.opq > 0 -> [ set v (expr env ls x) ]
  (* `v op= x` of a type the slice has no operator for: `v = v op x`, the operator opaque *)
  | AugLocal (v, op, x) when env.opq > 0 && not (v.vglobal = None && List.mem (sub_ty v.vty) [ TInt; TFloat; TStr ]) ->
    [ set v (expr env ls (mk (Arith (op, mk (Local v) v.vty x.loc, x)) v.vty x.loc)) ]
  | AugField (o, c, f, op, x) when env.opq > 0 && not (f.fty = TInt && has_ty env (TClass (recv_cls o c))) ->
    let t = sub_ty f.fty in
    stmts_of env ls { s with s = SetField (o, c, f, mk (Arith (op, mk (Field (o, c, f)) t x.loc, x)) t x.loc) }
  | SetField (o, _, _, x) when env.opq > 0 && (match target env ls o with _ -> not (has_ty env o.ty) | exception Outside _ -> true) ->
    [ act TNone [ o; x ] ]
  | AugIndex (l, i, op, x) when types_only && (match[@warning "-4"] l.ty with TList _ | TDict _ -> true | _ -> false) ->
    let t = match[@warning "-4"] l.ty with TList t | TDict (_, t) -> t | t -> t in
    stmts_of env ls { s with s = SetIndex (l, i, mk (Arith (op, mk (Index (l, i)) t x.loc, x)) t x.loc) }
  | (SetIndex (l, i, x) | AugIndex (l, i, _, x)) when env.opq > 0 && (match[@warning "-4"] s.s, l.ty with SetIndex _, TList _ -> i.ty <> TInt | _ -> true) ->
    [ act TNone [ l; i; x ] ]
  | Unpack (vs, x) when env.opq > 0 && not (match[@warning "-4"] x.ty with TTuple ts -> List.length vs = List.length ts && List.for_all (fun (v : var) -> v.vglobal = None && not v.boxed) vs | _ -> false) ->
    let e = expr env ls x in
    let tmp = fresh_local ls x.ty in
    let rs = part_raises env s in
    let item i (v : var) = match[@warning "-4"] x.ty with
      | TTuple ts when List.length vs = List.length ts -> F.X (F.XTupleGet i, [ F.Local tmp ])
      | TList _ when types_only -> F.Index (F.Local tmp, F.Int Big_int_Z.zero_big_int)
      | _ -> F.X (F.XOpaque (ty env v.vty, [ ty env x.ty ], rs, if rs = [] then same else [ false ]), [ F.Local tmp ]) in
    F.Assign (tmp, e) :: List.mapi (fun i v -> set v (item i v)) vs
  (* a built-in exception made with arguments: they are evaluated, then it is raised *)
  | Raise (Some { e = Call (Builtin { bk = Runtime; info = { bcall = CFunc fn; _ } }, (_ :: _ as args), _); ty = TClass c; loc; _ }, None)
    when env.opq > 0 && fn = "snakehead::exception_with<snakehead::" ^ c.cname ^ ">"
         && not (match[@warning "-4"] args with [ { e = Call (Builtin { bk = AnyBox; _ }, [ { e = Str _; _ } ], _); _ } ] -> true | _ -> false) ->
    let rs = if env.opq = 2 then slice_raises (List.concat_map Semantic.Effects.expr_raises args) else [ exc_of Semantic.Exceptions.base_exc ] in
    ignore loc;
    [ F.ExprStmt (part env ls TNone rs args); F.Raise (exc_of c) ]
  (* any other: what it evaluates, then an object of the class, or of one below it ([part] raises
     any of them) *)
  | Raise (x, hv) when not types_only && env.opq > 0 && (match stmt env ls s with _ -> false | exception Outside _ -> true) ->
    let c = match x, hv with
      | Some { ty = TClass c; _ }, _ | None, Some { vty = TClass c; _ } -> c
      | _ -> Semantic.Exceptions.base_exc in
    let made = match[@warning "-4"] x with
      | Some { e = Call (Ctor _, args, order); _ } when in_order order -> args
      | x -> Option.to_list x in
    let rs = if env.opq = 2 then slice_raises (List.concat_map Semantic.Effects.expr_raises (Option.to_list x)) else [ exc_of Semantic.Exceptions.base_exc ] in
    [ F.ExprStmt (part env ls TNone (List.sort_uniq compare (class_exc c :: rs)) made); F.Raise (class_exc c) ]
  | Raise (x, _) when types_only ->
    (match x with Some x -> [ F.ExprStmt (expr env ls x) ] | None -> []) @ [ F.Raise (exc_of Semantic.Exceptions.base_exc) ]
  | ForIter (v, it, body) when env.opq > 0 -> any_loop v it body
  | ForList (v, it, body) when env.opq > 0 && (match[@warning "-4"] (as_tuple it).ty with TTupleOf _ -> true | _ -> false) ->
    any_loop v (as_tuple it) body
  | ForList (v, xs, body) when env.opq > 0 && (Semantic.Effects.iterates_dict xs || match[@warning "-4"] xs.ty with TList t -> v.vglobal <> None || v.boxed || not (equal_ty (sub_ty v.vty) (sub_ty t)) | _ -> true) ->
    any_loop v xs body
  | ForRange (v, a, b, step, body) when env.opq > 0 && (sub_ty v.vty <> TInt || v.vglobal <> None || v.boxed) ->
    let i = fresh_local ls TInt in
    let it = if sub_ty v.vty = TInt then F.Local i else F.X (F.XOpaque (ty env v.vty, [], [], []), []) in
    [ F.ForRange (i, expr env ls a, expr env ls b, Big_int_Z.big_int_of_int64 step, set v it :: block env ls body) ]
  (* inference (types only): the manager entered, its target set, the body, then left *)
  | With (m, v, enter, exit_, body) when types_only ->
    let e = expr env ls m in
    let tmp = fresh_local ls m.ty in
    let got = match own_unit env enter with
      | Some i -> F.Call (F.Func i, [ F.Local tmp ])
      | None -> F.X (F.XOpaque (ty env (match v with Some v -> v.vty | None -> enter.msig.ret), [ ty env m.ty ], [], [ false ]), [ F.Local tmp ]) in
    ignore exit_;
    (F.Assign (tmp, e) :: (match v with Some v -> set v got | None -> F.ExprStmt got) :: block env ls body)
  | SuperInit when env.opq > 0 -> [ F.Pass ]
  (* a generator: its yields gathered in a local it gives back (inference) *)
  | Yield (x, v) when ls.gen <> None ->
    yielded env ls (expr env ls x)
    :: (match v with Some v -> [ set v (F.X (F.XOpaque (ty env v.vty, [], [], []), [])) ] | None -> [])
  | YieldFrom (x, v) when ls.gen <> None ->
    let e = expr env ls x in
    let tmp = fresh_local ls x.ty in
    F.Assign (tmp, e)
    :: (match elem x.ty (F.Local tmp) with Some r -> [ yielded env ls r ] | None -> outside "a yield from of something other than an iterator")
    @ (match v with Some v -> [ set v (F.X (F.XOpaque (ty env v.vty, [], [], []), [])) ] | None -> [])
  (* a generator's body: the value given out, then anything at all, until it is resumed with a
     value or an exception (throw(), close()) *)
  | (Yield (x, v) | YieldFrom (x, v) | Await (x, v)) when env.opq > 0 ->
    let e = part env ls (match v with Some v -> v.vty | None -> TNone) (part_raises env s) [ x ] in
    (* a value yielded is of the type the generator is declared to give *)
    let e = match[@warning "-4"] s.s, !yields, e with
      | Yield _, Some t, F.X (F.XOpaque (r, [ _ ], rs, bs), args) -> F.X (F.XOpaque (r, [ (if !wrong_yield then F.TClass (-1) else ty env t) ], rs, bs), args)
      | _ -> e in
    [ (match v with Some v -> set v e | None -> F.ExprStmt e) ]
  | Return x when ls.gen <> None ->
    (match x with Some x -> [ F.ExprStmt (expr env ls x) ] | None -> []) @ [ F.Return (Some (F.Local (fst (Option.get ls.gen)))) ]
  (* super().__init__(args), as a call: of the function of an abstract class's __init__ on the
     object, or of the one that makes an object of a class of the slice *)
  | BaseInit (m, args, _) when types_only ->
    let args' = List.map (expr env ls) args in
    (match unit_index env (UMeth m), unit_index env (UInit (m, heap_site)) with
     | Some i, _ -> [ F.ExprStmt (F.Call (F.Func i, expr env ls (mk Self (TClass m.mcls) s.sloc) :: args')) ]
     | None, Some i -> [ F.ExprStmt (F.Call (F.Func i, args')) ]
     | None, None -> [ act TNone args ])
  | ForList (v, xs, body) -> (
    match xs.ty with
    | TList t ->
      let x = local env ls v in
      let l = expr env ls xs in
      let tmp = fresh_local ls (TList t) and k = fresh_local ls TInt in
      if not (equal_ty (sub_ty v.vty) t) then outside "a for whose variable is not of the element type";
      [ F.Assign (tmp, l); F.Assign (k, F.Int Big_int_Z.zero_big_int); F.ListLoop (x, tmp, k, block env ls body) ]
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
    | TLiteral _ | TMaybe _ -> outside "a for over something other than a list")
  | Assign _
  | SetField _
  | SetIndex _
  | AugLocal _
  | AugField _
  | AugIndex _
  | Unpack _
  | ExprStmt _
  | If _
  | While _
  | ForRange _
  | ForIter _
  | Return _
  | Break
  | Continue
  | Pass
  | Raise _
  | Try _
  | With _
  | Yield _
  | YieldFrom _
  | Await _
  | SuperInit
  | BaseInit _ -> [ stmt env ls s ]

(* What every break of a loop gives a value has one after the loop's else, where the flag (Context.Hidden.broke) says that a break
   ended it. The verified analysis of raises does not follow flags: such a name is given a value there by the compiler's word,
   an opaque one of its type, as what a | pattern captures is. *)
and block env ls (l : stmt list) =
  match[@warning "-4"] l with
  | ({ s = ForRange (_, _, _, _, body) | ForList (_, _, body) | ForIter (_, _, body) | While (_, body); _ } as loop)
    :: ({ s = If ({ e = Not { e = Local b; _ }; _ }, _, []); _ } as last) :: rest when Semantic.Context.Hidden.is_broke b.vname ->
    let target = match[@warning "-4"] loop.s with ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> [ v ] | _ -> [] in
    let given = List.filter (fun (v : var) -> v.vglobal = None && not v.boxed && v != b) (Option.value (at_breaks target body) ~default:[]) in
    let asked = List.filter (fun (v : var) -> List.exists (exists_stmt (fun s -> List.exists (exists_expr (fun (x : expr) ->
        match[@warning "-4"] x.e with Local w -> w == v | _ -> false)) (stmt_exprs s))) rest) given in
    if asked <> [] && env.opq = 0 then outside "a name that every break of a loop gives a value";
    let after = List.map (function
        | F.If (c, e, []) -> F.If (c, e, List.map (fun (v : var) -> F.Assign (local env ls v, F.X (F.XOpaque (ty env v.vty, [], [], []), []))) asked)
        | s -> s) (stmts env ls last) in
    let first = stmts env ls loop in
    first @ after @ block env ls rest
  | s :: rest -> let first = stmts env ls s in first @ block env ls rest
  | [] -> []

(* A generator's body, its yields' local made first *)
let gen_body env ls (ret : ty) body =
  let g = fresh_local ls ret in
  ls.names <- (g, yields_name) :: ls.names;
  ls.gen <- Some (g, sub_ty ret);
  let b = block env ls body in
  (F.Assign (g, F.ListLit (row_ty env ret, [])) :: b) @ [ F.Return (Some (F.Local g)) ]

let params env ls (sg : signature) =
  List.map (fun (p : param) ->
      if p.pkind = VarArgs && env.opq = 0 then outside "a *args parameter";
      ignore (if p.pvar.boxed then plain_local env ls p.pvar else local env ls p.pvar);
      ty env (if p.pkind = VarArgs then p.pvar.vty else p.pty)) sg.params

let finish env ls params ret body =
  last_names := ls.names;
  let np = List.length params in
  let extra = List.filteri (fun i _ -> i >= np) (List.rev ls.tys) in
  { F.fparams = params;
    fextra = List.mapi (fun k t -> match List.assoc_opt (np + k) ls.ftys with Some ft -> ft | None -> ty env t) extra;
    fret = ret; fbody = ls.pro @ body }

(* An __init__'s statements that set the object's fields, in field order, before anything else:
   the values they store, and the statements after them. *)
let rec field_inits (fields : field list) (body : stmt list) =
  match[@warning "-4"] (fields, body) with
  | [], rest -> ([], rest)
  | f :: fs, { s = SetField ({ e = Self; _ }, _, f', x); _ } :: rest when f' == f || f'.fname = f.fname ->
    let xs, rest = field_inits fs rest in
    (x :: xs, rest)
  | _, _ -> outside "an __init__ that does not first set every field, in order"

(* The HIR with the combination's types for its type parameters (tsubst): each expression's
   type, and the type arguments of the calls in it. Expressions the slice does not take keep
   their own (the slice then leaves them out). *)
let rec sub_expr (x : expr) : expr =
  let x' = map_children sub_expr x in
  let e = match[@warning "-4"] x'.e with
    | Call (Generic (f, tys), xs, o) -> Call (Generic (f, List.map sub_ty tys), xs, o)
    | Call (GenericMethod (m, tys), xs, o) -> Call (GenericMethod (m, List.map sub_ty tys), xs, o)
    | e -> e in
  let copy = { x' with e; ty = sub_ty x.ty } in
  Range_bridge.copied ~from:x copy;
  (match[@warning "-4"] x.ty, copy.ty with TVar _, TFunc _ -> Semantic.Relations.Phys.replace any_value copy x.ty | _ -> ());
  copy

let rec sub_stmt (st : stmt) : stmt =
  let b = List.map sub_stmt in
  let s = match[@warning "-4"] st.s with
    | Assign (v, x) -> Assign (v, sub_expr x)
    | SetField (o, c, f, x) -> SetField (sub_expr o, c, f, sub_expr x)
    | SetIndex (l, i, x) -> SetIndex (sub_expr l, sub_expr i, sub_expr x)
    | AugLocal (v, op, x) -> AugLocal (v, op, sub_expr x)
    | ExprStmt x -> ExprStmt (sub_expr x)
    | If (c, s1, s2) -> If (sub_expr c, b s1, b s2)
    | While (c, s1) -> While (sub_expr c, b s1)
    | ForRange (v, x, y, k, s1) -> ForRange (v, sub_expr x, sub_expr y, k, b s1)
    | ForList (v, x, s1) -> ForList (v, sub_expr x, b s1)
    | Return x -> Return (Option.map sub_expr x)
    | Try (s1, hs, s2, s3) -> Try (b s1, List.map (fun h -> { h with hbody = b h.hbody }) hs, b s2, b s3)
    | s -> s in
  { st with s }

let new_locals init = { tbl = Hashtbl.create 8; tys = []; self = None; init; names = []; ftys = []; cells = []; pro = []; gen = None }

let init_fn env site (m : meth) : F.func =
  (* C(args): the object made with the values the __init__ first stores in its fields (as
     the compiler allocates it whole), then the rest of the __init__ run on it *)
  let c = m.mcls in
  let ls = new_locals true in
  let ps = params env ls m.msig in
  (* a subclass's: first its base's __init__ (super().__init__(args)), its parameters set to
     the arguments, which sets the base's fields and does nothing else *)
  let rec base_part (c : cls) body =
    match[@warning "-4"] c.base, body with
    | None, _ -> ([], [], body)
    | Some _, { s = BaseInit (bm, args, order); _ } :: rest ->
      if not (in_order order) then outside "arguments evaluated out of parameter order";
      if List.length args <> List.length bm.msig.params then outside "a base __init__ call with defaults";
      let sets = List.map2 (fun (p : param) a -> let x = local env ls p.pvar in
          (* (annotated in the base: no hole of this one's) *)
          ls.names <- (x, base_param) :: List.remove_assoc x ls.names;
          F.Assign (x, expr env ls a)) bm.msig.params args in
      let pre, vals, brest = base_part bm.mcls bm.mbody in
      let own, brest = field_inits bm.mcls.fields brest in
      if brest <> [] then outside "a base __init__ that does more than set its fields";
      (sets @ pre, vals @ own, rest)
    | Some _, _ -> outside "a subclass's __init__ that does not first call its base's"
  in
  let pre, base_vals, body = base_part c (if !tsubst = [] then m.mbody else List.map sub_stmt m.mbody) in
  let inits, rest = field_inits c.fields body in
  let inits = List.map (expr env ls) (base_vals @ inits) in
  let s = fresh_local ls (TClass c) in
  let mk = F.Assign (s, F.Call (F.Ctor (cls_index env c, site), inits)) in
  ls.self <- Some s;
  let rest = block env ls rest in
  finish env ls ps (ty env (TClass c)) ((pre @ mk :: rest) @ [ F.Return (Some (F.Local s)) ])

(* What the compiler says an opaque part may raise rests on the ranges of the ints of the function it
   is in (float(n) of an n that may be past a float's range): its body translated with them *)
let in_ranges (ps : param list) body k = Semantic.Effects.with_ranges ps body (fun () -> k body)

(* Whether an instance's body compares functions, alone or in a container: the compiler refuses a program that calls one
   that does (Semantic.Passes.compared_functions), so this one is never called *)
let compares_functions (body : stmt list) =
  let rec func (t : ty) = match[@warning "-4"] t with
    | TFunc _ -> true
    | TOptional t | TMaybe t | TList t | TTupleOf t | TDict (_, t) -> func t
    | TTuple ts | TUnion ts -> List.exists func ts
    | _ -> false in
  let found = ref false in
  List.iter (iter_stmt (fun s -> List.iter (iter_expr (fun (x : expr) -> match[@warning "-4"] x.e with
      | Compare ((Eq | NotEq), a, _) when func a.ty -> found := true
      | Call (Builtin ({ bk = Contains _; _ }
                      | { info = { bcall = CMethod ("contains" | "index" | "count" | "remove")
                                         | CFunc ("snakehead::py_contains" | "snakehead::py_index" | "snakehead::py_count" | "snakehead::py_remove" | "snakehead::py_eq" | "snakehead::py_ne"); _ }; _ }),
              { ty = TList _ | TTuple _ | TTupleOf _ | TFunc _ as t; _ } :: _, _) when func t -> found := true
      | _ -> ())) (stmt_exprs s))) body;
  !found
