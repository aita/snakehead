(* SPDX-License-Identifier: MIT *)
(* The HIR for the interpreter (Interp): expressions, statements, and the bodies of generators, as state machines. *)

(* Every match here is exhaustive with no catch-all over a variant (warnings 4 and 8 are
   errors): a constructor added to the HIR stops the build until this file decides about it.
   A match marked [@warning "-4"] keeps only wildcards inside constructor arguments (any value
   there). *)
[@@@warning "@4@8@11@12"]

open Hir
open Interp_tables
open Interp_func
open Interp_objects
open Interp_runtime
open Interp_builtins
module F = Formal_hir

(* `a and b`, `a or b` of any values: the first operand deciding is the value *)
let andor_stmts env ctx pre is_and l =
  let t = fresh ctx in
  let rec go = function
    | [] -> []
    | a :: r ->
      let sub = ref [] in
      let v = expr env ctx sub a in
      let rest = go r in
      stmts_of sub @ [ F.Assign (t, v) ] @ (if r = [] then [] else
                                             if is_and then [ F.If (truth (F.Local t), rest, []) ] else [ F.If (truth (F.Local t), [], rest) ]) in
  List.iter (push pre) (go l);
  F.Local t

let andor env ctx pre (x : expr) is_and l =
  match l with
  | [] -> F.Bool is_and
  | [ a ] -> expr env ctx pre a
  | _ when x.ty = TBool && List.for_all (fun (a : expr) -> a.ty = TBool) l ->
    let subs = List.map (fun a -> let sub = ref [] in let v = expr env ctx sub a in (sub, v)) l in
    if List.for_all (fun (s, _) -> !s = []) (List.tl subs) then begin
      List.iter (fun s -> pre := !s @ !pre) [ fst (List.hd subs) ];
      let vs = List.map snd subs in
      List.fold_right (fun a acc -> match acc with None -> Some a | Some b -> Some (if is_and then F.And (a, b) else F.Or (a, b))) vs None |> Option.get
    end else andor_stmts env ctx pre is_and l
  | _ -> andor_stmts env ctx pre is_and l

let assign env ctx (v : var) (e : F.expr) : F.stmt =
  if v.vglobal <> None then F.SetGlobal (global env v, e)
  else if v.boxed then F.ExprStmt (xp F.PSetItem [ F.Local (local ctx v); int 0; e ])
  else F.Assign (local ctx v, e)

(* A condition: a bool. *)
let cond env ctx pre (c : expr) =
  let v = expr env ctx pre c in
  if c.ty = TBool then v else truth v

let dict_iter_step ctx (d : F.expr) ~back ~pos ~left ~used0 ~ver0 ~key ~(stop : F.stmt list) =
  let meta = fresh ctx and ent = fresh ctx in
  let stuck = F.ExprStmt (F.Neg (F.Bool true)) in
  [ F.If (xp (F.PCmp F.Eq0) [ F.Local left; int (-2) ], [ stuck ], []);
    F.If (xp (F.PCmp F.Lt0) [ F.Local left; int 0 ], stop, []);
    F.If (xp (F.PCmp F.NotEq) [ xp F.PLen [ d ]; F.Local used0 ],
          (if back then [ F.Assign (left, int (-2)) ] else [])
          @ [ raise_ (new_exc "RuntimeError" [ str "dictionary changed size during iteration" ]) ], []);
    F.Assign (meta, xp F.PDictMeta [ d ]);
    F.If (F.And (xp F.PGetItem [ F.Local meta; int 2 ], xp (F.PCmp F.NotEq) [ xp F.PGetItem [ F.Local meta; int 1 ]; F.Local ver0 ]),
          [ stuck ], []);
    F.Assign (ent, xp F.PDictEntry [ d; F.Local pos; F.Bool back ]);
    F.If (xp F.PIs [ F.Local ent; F.None_ ], stop, []) ]
  @ (if back then [] else
       [ F.If (xp (F.PCmp F.Eq0) [ F.Local left; int 0 ],
               [ F.Assign (left, int (-1));
                 raise_ (new_exc "RuntimeError" [ str "dictionary keys changed during iteration" ]) ], []) ])
  @ [ F.Assign (pos, xp (F.PBin (if back then F.Sub else F.Add)) [ xp F.PGetItem [ F.Local ent; int 0 ]; int 1 ]);
      F.Assign (left, xp (F.PBin F.Sub) [ F.Local left; int 1 ]);
      F.Assign (key, xp F.PGetItem [ F.Local ent; int 1 ]) ]

(* -- statements ----------------------------------------------------------------------- *)

(* Whether an __exit__ uses its exception type and traceback parameters only in `is None` tests. *)
let exit_args_only_tested (m : meth) =
  match m.msig.params with
  | [ t; _; tb ] ->
    let watched (v : var) = v.vid = t.pvar.vid || (v.vid = tb.pvar.vid && not !tb_watch) in
    let all = ref 0 and tested = ref 0 in
    let tvar (a : expr) = match[@warning "-4"] a.e with
      | Local v | NotNone ({ e = Local v; _ }, _) -> v.vid = t.pvar.vid | _ -> false in
    let type_fns = [ "snakehead::type_repr"; "snakehead::type_attr_name"; "snakehead::type_attr_module"; "snakehead::is_subtype" ] in
    List.iter (iter_expr (fun (x : expr) ->
        match[@warning "-4"] x.e with
        | Call (Builtin { info = { bcall = CFunc f; _ }; _ }, xs, _) when List.mem f type_fns ->
          List.iter (fun a -> if tvar a then incr tested) xs
        | Call (Builtin { info = { bcall = CFunc "snakehead::with_traceback"; _ }; _ }, [ _; a ], _) ->
          (match[@warning "-4"] a.e with
           | Local v | NotNone ({ e = Local v; _ }, _) when v.vid = tb.pvar.vid && not !tb_watch -> incr tested
           | _ -> ())
        | Local v when watched v -> incr all
        | IsNone ({ e = Local v; _ }, _) when watched v -> incr tested
        | Compare ((Is | IsNot), { e = Local v; _ }, { e = None_; _ }) when watched v -> incr tested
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
        | Operator _
        | EnumMember _
        | Comp _
        | Bytes _ | BigInt _ -> ())) (block_exprs m.mbody);
    !all = !tested
  | _ -> false

(* a op b of two values of a Flag: the combination's value *)
let flag_arith env ctx pre (en : enum_) op a b =
  let ci = enum_index env en in
  let a = spill ctx pre a in
  F.Call (F.Func (fidx env (KFlagOf en)), [ xp (F.PBin (binop op)) [ F.Field (a, ci, 1); F.Field (b, ci, 1) ] ])

(* The function running a class's __init__ on an object (the object first). *)
let rec init_fn ?(targs = []) env (c : cls) =
  match List.find_opt (fun (m : meth) -> m.mname = "__init__") c.methods with
  | Some m -> fidx env (KMeth (if m.mmono <> [] then mono_m m targs else m))
  | None when c.dataclass && not c.dnoinit -> fidx env (KDcInit c)
  | None -> (
    match c.base with
    | Some b when not b.cbuiltin -> init_fn env (canon b)
    | _ -> outside "a class without __init__ (%s)" c.cname)

let is_dict_source (x : expr) =
  match[@warning "-4"] x.ty, x.e with
  | (TDict _ | TDictView _), _ -> true
  | TList _, Call (Builtin { bk = DictView _; _ }, [ { ty = TDict _; _ } ], _) -> true
  | _ -> false

let fresh_gen_meth (m : meth) = fresh_gen_body m.mbody

(* The generators a loop over [x] (its iterator [v]) closes as it is left: one made for the loop
   alone, or inside an iterator made for it (map, zip, enumerate), its sources the last first *)
let rec loop_closers (x : expr) (v : F.expr) =
  match[@warning "-4"] x.e with
  | Call ((Func f | Generic (f, _)), _, _) when f.generator <> None || body_yields f.body -> [ v ]
  | Call ((Method m | GenericMethod (m, _)), _, _) when List.for_all fresh_gen_meth (m :: m.moverrides) -> [ v ]
  | Call (Super m, _, _) when fresh_gen_meth m -> [ v ]
  | CallValue ({ e = Local f; _ }, _, _) when (match Hashtbl.find_opt gen_locals f.vid with Some (Some _) -> true | _ -> false) -> [ v ]
  | Call (Builtin { bk = IterOp (("map" | "zip" | "enumerate" | "filter" | "filter_true") as k); _ }, args, _) ->
    let srcs = match k with "map" | "filter" -> List.tl args | "enumerate" -> [ List.hd args ] | _ -> args in
    List.concat (List.rev (List.mapi (fun i a -> loop_closers a (xp F.PGetItem [ v; int (4 + i) ])) srcs))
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
  | Operator _
  | EnumMember _
  | Comp _
  | Bytes _ | BigInt _ -> []

(* A local the loop statements can count with: the variable's own, or one copied into it. *)
let loop_var env ctx (v : var) =
  if v.vglobal = None && not v.boxed then (local ctx v, [])
  else let t = fresh ctx in (t, [ assign env ctx v (F.Local t) ])

let read_var env ctx (v : var) =
  if v.vglobal <> None then F.Global (global env v)
  else if v.boxed then xp F.PGetItem [ F.Local (local ctx v); int 0 ]
  else F.Local (local ctx v)

(* replayed: a loop's safe point (SPEC.md 4.6, as the lowering places it: Effects.polls), the
   first statement of its body, a marker; a range loop's outside a generator without a break,
   strip-mined, once per block *)
let safe_marked ctx (s : stmt) =
  let mark (b : stmt list) id = match b with { id = i; _ } :: _ when i = safe_id || i = block_safe_id -> b | _ -> { s = Pass; id; sloc = s.sloc } :: b in
  if not (!host_on && Semantic.Effects.polls s) then s
  else match[@warning "-4"] s.s with
    | While (c, b) -> { s with s = While (c, mark b safe_id) }
    | ForRange (v, a, z, k, b) ->
      { s with s = ForRange (v, a, z, k, mark b (if ctx.in_gen || breaks_out b then safe_id else block_safe_id)) }
    | ForList (v, x, b) -> { s with s = ForList (v, x, mark b safe_id) }
    | ForIter (v, x, b) -> { s with s = ForIter (v, x, mark b safe_id) }
    | _ -> s

let sized_elem (kind : int) (d : F.expr) (key : F.expr) =
  match kind with
  | 0 -> key
  | 1 -> xp F.PGetItem [ d; key ]
  | _ -> xp F.PTuple [ key; xp F.PGetItem [ d; key ] ]

(* A loop over a dict or a set, CPython's iterator: the keys as they were at the start; at each
   step RuntimeError when the size changed; the same size with other keys (CPython then follows
   its table's free slots) is not modelled; a value read as the dict holds it then *)
let sized_keys (d : F.expr) = xp F.PListOf [ d ]
let sized_step (d : F.expr) (keys0 : F.expr) (n0 : F.expr) (msg : F.expr) =
  [ F.If (xp (F.PCmp F.NotEq) [ xp F.PLen [ d ]; n0 ], [ raise_ (new_exc "RuntimeError" [ msg ]) ], []);
    F.If (xp (F.PCmp F.NotEq) [ sized_keys d; keys0 ], [ F.ExprStmt (F.Neg (F.Bool true)) ], []) ]

let rec stmt env ctx (s : stmt) : F.stmt list =
  let r = stmt_ env ctx s in
  match ctx.frame, ctx.tb_last with
  | Some (name, file, lines), Some last when !tb_watch && r <> [] && not (has_yield s) ->
    let line = s.sloc.line in
    let src = if line >= 1 && line <= Array.length lines then String.trim lines.(line - 1) else "" in
    let x = fresh ctx in
    let add = [ F.SetField (F.Local x, 0, tb_slot, xp F.PTuple [ str name; str file; int line; str src; F.Field (F.Local x, 0, tb_slot) ]);
                F.Assign (last, F.Local x) ] in
    let caught = F.Assign (x, F.X (F.XCurExc, [])) in
    (match[@warning "-4"] s.s with
     | Raise (None, _) | Break | Continue | Pass | SuperInit -> r
     | If _ | While _ | ForRange _ | ForList _ | ForIter _ | Try _ | With _ ->
       (* its header's exception alone: what its body raised has this frame's entry already *)
       [ F.Try (r, [ ([ xb "BaseException" ], [ caught; F.If (xp F.PIs [ F.Local x; F.Local last ], [], add); raise_ (F.Local x) ]) ], [], []) ]
     | _ -> [ F.Try (r, [ ([ xb "BaseException" ], (caught :: add) @ [ raise_ (F.Local x) ]) ], [], []) ])
  | _ -> r

and stmt_ env ctx (s : stmt) : F.stmt list =
  let pre = ref [] in
  let fin st = stmts_of pre @ st in
  match[@warning "-4"] (safe_marked ctx s).s with
  | Pass when s.id = safe_id -> [ F.ExprStmt (F.Call (F.Func (fidx env KHostSafe), [])) ]
  | ForList (v, x, body) when is_gen x.ty -> stmt_ env ctx { s with s = ForIter (v, x, body) }   (* an iterator object *)
  | Assign (v, ({ e = Widen ({ ty = TFixed U64; _ } as y); _ } as x)) when x.ty = TInt ->
    (* a u64 stored as an int (int(x), widen_u64): one above 2**63 - 1 does not fit *)
    let e = expr env ctx pre { x with e = Widen { x with e = Widen y } } in
    fin [ assign env ctx v e ]
  | Assign (v, x) when Hashtbl.find_opt owned_gens v.vid = Some true && Hashtbl.mem visible_gens v.vid ->
    (* the generator it held, if still suspended, closed as the store drops it (CPython's) *)
    let e = expr env ctx pre x in
    let old = fresh ctx in
    (* (not assigned yet: nothing held) *)
    fin [ F.Try ([ F.Assign (old, read_var env ctx v) ], [ ([ xb "UnboundLocalError" ], [ F.Assign (old, F.None_) ]) ], [], []); assign env ctx v e;
          F.If (F.And (xp (F.PTypeIs 5) [ F.Local old ], xp (F.PCmp F.Gt0) [ xp F.PGetItem [ F.Local old; int 1 ]; int 0 ]),
                [ F.Try (gen_close ctx (F.Local old), [ ([ xb "BaseException" ], []) ], [], []) ], []) ]
  | Assign (v, x) -> let e = expr env ctx pre x in fin [ assign env ctx v e ]
  | AugLocal (v, op, x) ->
    let cur = read_var env ctx v in
    (* the target read first, as CPython reads it (the value may rebind a global or a cell) *)
    let cur = if v.vglobal <> None || v.boxed then spill ctx pre cur else cur in
    let e = expr env ctx pre x in
    (match[@warning "-4"] v.vty with
     | TEnum en when is_flag en -> fin [ assign env ctx v (flag_arith env ctx pre en op cur e) ]
     | TFixed F32 -> outside "the type f32"
     | TFixed _ -> fin [ assign env ctx v (fixed_arith ctx pre v.vty op cur e) ]
     | TInt
     | TFloat
     | TBool
     | TStr
     | TBytes
     | TByteArray
     | TArray _
     | TNone
     | TList _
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
     | TFunc _
     | TVar _
     | TUnion _
     | TAny
     | TType _
     | TLiteral _ | TMaybe _ ->
       let cur = if pure cur then cur else spill ctx pre cur in
       match in_place ~note:(fun c a -> grow_note env c (Some a)) ctx v.vty op cur e with
       | Some st -> fin (st @ (if v.vglobal <> None || v.boxed then [ assign env ctx v cur ] else []))   (* stored back *)
       | None -> fin [ assign env ctx v (arith op cur e) ])
  | SetField (o, c, f, x) ->
    let v = expr env ctx pre x in
    let v = spill ctx pre v in
    let o = spill ctx pre (expr env ctx pre o) in
    fin (store_field env ctx c o f v)
  | AugField (o, c, f, op, x) ->
    let o = spill ctx pre (expr env ctx pre o) in
    let cur = if (canon c).ckind = CKProtocol then protocol_field env ctx pre o f else if may_be_unset c f then checked_field env ctx pre o c f else F.Field (o, cls_index env c, field_index c f) in
    let cur = spill ctx pre cur in   (* read before the value, as CPython reads it *)
    let e = expr env ctx pre x in
    (match f.fty with
    | TEnum en when is_flag en ->
      let t = fresh ctx in
      fin (F.Assign (t, flag_arith env ctx pre en op cur e) :: store_field env ctx c o f (F.Local t))
    | TInt
    | TFloat
    | TBool
    | TStr
    | TBytes
    | TByteArray
    | TArray _
    | TNone
    | TList _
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
    | TLiteral _ | TMaybe _ ->
    match in_place ~note:(fun c a -> grow_note env c (Some a)) ctx f.fty op cur e with
     | Some st -> fin (st @ store_field env ctx c o f cur)   (* the object updated, stored back *)
     | None ->
       let t = fresh ctx in
       fin (F.Assign (t, fixed_arith ctx pre f.fty op cur e) :: store_field env ctx c o f (F.Local t)))
  | SetIndex (l, i, x) -> (
    match exprs env ctx pre [ x; l; i ] with
    | [ v; l; i ] ->
      let v = if pure l && pure i then v else spill ctx pre v in
      fin [ F.ExprStmt (xp F.PSetItem [ l; i; v ]) ]
    | _ -> assert false)
  | AugIndex (l0, i, op, x) ->
    let elt = match l0.ty with TList t -> t | TDict (_, t) -> t | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> TNone in
    let l = spill ctx pre (expr env ctx pre l0) in
    let i = spill ctx pre (expr env ctx pre i) in
    (* a dict whose keys have a user __eq__: looked up for the read and again for the store *)
    let keyed = match l0.ty with TDict (kt, _) when user_eq kt -> Some kt | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> None in
    let store v = match keyed with
      | Some kt -> let sub = ref [] in ignore (user_keyed env ctx sub kt ~is_set:false "setitem" l [ i; v ]); List.rev !sub
      | None -> [ F.ExprStmt (xp F.PSetItem [ l; i; v ]) ] in
    let cur = spill ctx pre (match keyed with
        | Some kt -> Option.get (user_keyed env ctx pre kt ~is_set:false "getitem" l [ i ])
        | None -> xp F.PGetItem [ l; i ]) in   (* read before the value, as CPython reads it *)
    let e = expr env ctx pre x in
    (match[@warning "-4"] elt with
     | TEnum en when is_flag en -> fin (store (flag_arith env ctx pre en op cur e))
     | TList _ | TSet _ | TDict _ | TByteArray -> (
       let c = spill ctx pre cur in
       match in_place ~note:(fun c a -> grow_note env c (Some a)) ctx elt op c e with
       | Some st -> fin (st @ store c)   (* stored back *)
       | None -> fin (store (arith op c e)))
     | TFixed F32 -> outside "the type f32"
     | TInt
     | TFloat
     | TBool
     | TStr
     | TBytes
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
     | TDictView _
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
     | TLiteral _ | TMaybe _ -> fin (store (fixed_arith ctx pre elt op cur e)))
  | Unpack (vs, x) ->
    let t = spill ctx pre (expr env ctx pre x) in
    let n = List.length vs in
    let check = match x.ty with
      | TTuple _ -> []
      | TInt
      | TFloat
      | TBool
      | TStr
      | TBytes
      | TByteArray
      | TArray _
      | TNone
      | TList _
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
      | TLiteral _ | TMaybe _ ->
        let len = xp F.PLen [ t ] in
        [ F.If (xp (F.PCmp F.Gt0) [ len; int n ], [ raise_ (new_exc "ValueError" [ str (Printf.sprintf "too many values to unpack (expected %d)" n) ]) ], []);
          F.If (xp (F.PCmp F.Lt0) [ len; int n ],
                [ raise_ (new_exc "ValueError" [ F.Format [ str (Printf.sprintf "not enough values to unpack (expected %d, got " n); F.X (F.XShow false, [ len ]); str ")" ] ]) ], []) ] in
    fin (check @ List.mapi (fun k v -> assign env ctx v (xp F.PGetItem [ t; int k ])) vs)
  | ExprStmt x -> let e = expr env ctx pre x in fin (if e = F.None_ then [] else [ F.ExprStmt e ])
  | If (c, a, b) -> let c = cond env ctx pre c in fin [ F.If (c, block env ctx a, block env ctx b) ]
  | While (c, b) ->
    let sub = ref [] in
    let c' = cond env ctx sub c in
    if !sub = [] then [ F.While (c', block env ctx b) ]
    else [ F.While (F.Bool true, stmts_of sub @ [ F.If (c', [], [ F.Break ]) ] @ block env ctx b) ]
  | ForRange (v, a0, b, step, ({ id; _ } :: body)) when id = block_safe_id ->
    (* strip-mined (replayed): the safe point once per block of poll_block_steps steps *)
    let a = expr env ctx pre a0 in
    let a = spill ctx pre a in
    let b = spill ctx pre (expr env ctx pre b) in
    let i, copy = loop_var env ctx v in
    let zs = range_step a0 step in
    let first = xp (F.PCmp F.Eq0) [ xp (F.PBin F.Mod) [ xp (F.PBin F.Sub) [ F.Local i; a ]; F.Int (Z.mul zs (Z.of_int64 Semantic.Effects.short_range_steps)) ]; int 0 ] in
    fin [ F.ForRange (i, a, b, zs, F.If (first, [ F.ExprStmt (F.Call (F.Func (fidx env KHostSafe), [])) ], []) :: copy @ block env ctx body) ]
  | ForRange (v, a0, b, step, body) ->
    let a = expr env ctx pre a0 in
    let a = spill ctx pre a in
    let b = spill ctx pre (expr env ctx pre b) in
    let i, copy = loop_var env ctx v in
    fin [ F.ForRange (i, a, b, range_step a0 step, copy @ block env ctx body) ]
  | ForList (v, x, body) when sized_source x <> None && is_dict_source x ->
    let d, kind, _ = Option.get (sized_source x) in
    let d = hold ctx pre (expr env ctx pre d) in
    let pos = fresh ctx and left = fresh ctx and used0 = fresh ctx and ver0 = fresh ctx and key = fresh ctx in
    List.iter (push pre) (dict_iter_init d ~back:false ~pos ~left ~used0 ~ver0);
    fin [ F.While (F.Bool true,
                   dict_iter_step ctx d ~back:false ~pos ~left ~used0 ~ver0 ~key ~stop:[ F.Break ]
                   @ [ assign env ctx v (sized_elem kind d (F.Local key)) ]
                   @ block env ctx body) ]
  | ForList (v, x, body) when sized_source x <> None ->
    let d, kind, msg = Option.get (sized_source x) in
    let d = hold ctx pre (expr env ctx pre d) in
    let n0 = fresh ctx and tmp = fresh ctx and k = fresh ctx in
    push pre (F.Assign (n0, xp F.PLen [ d ]));
    push pre (F.Assign (tmp, sized_keys d));
    push pre (F.Assign (k, int 0));
    fin [ F.While (F.Bool true,
                   sized_step d (F.Local tmp) (F.Local n0) (str msg)
                   @ [ F.If (xp (F.PCmp F.Lt0) [ F.Local k; xp F.PLen [ F.Local tmp ] ], [], [ F.Break ]);
                     assign env ctx v (sized_elem kind d (xp F.PGetItem [ F.Local tmp; F.Local k ]));
                     F.Assign (k, xp (F.PBin F.Add) [ F.Local k; int 1 ]) ]
                   @ block env ctx body) ]
  | ForList (v, x, body) ->
    fields_ok := x :: !fields_ok;
    rf_ok := x :: !rf_ok;
    let e = expr env ctx pre x in
    let lst = match (x.ty, x.e) with
      | TList _, Local v when not (List.mem v.vid ctx.varargs) && (match v.vty with TList _ -> true | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false) -> e
      | TList _, (ListLit _ | Comp _) -> e
      | TList _, _ ->
        (* a list as it is (changes during the loop are seen); a tuple the type calls a list (args) *)
        let v = spill ctx pre e in
        F.IfExp (xp (F.PTypeIs 5) [ v ], v, xp F.PListOf [ v ])
      | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _), (Int _ | Float _ | Bool _ | Str _ | None_ | Local _ | Const _ | Self | Field _ | Call _ | Arith _ | Neg _ | Not _ | Compare _ | Chain _ | And _ | Or _ | IfExp _ | Index _ | ListLit _ | TupleLit _ | Pack _ | Format _ | ToFloat _ | Widen _ | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | IsInstance _ | InstanceOf _ | NarrowedAs _ | TypeOf _ | TypeRef _ | Closure _ | FuncRef _ | GenericRef _ | BoundMethod _ | NotNone _ | HasField _ | CallValue _ | Truth _ | IsNone _ | Operator _ | EnumMember _ | Comp _ | Bytes _ | BigInt _) -> xp F.PListOf [ e ] in
    let tmp = fresh ctx and k = fresh ctx in
    let i, copy = loop_var env ctx v in
    fin [ F.Assign (tmp, lst); F.Assign (k, int 0); F.ListLoop (i, tmp, k, copy @ block env ctx body) ]
  | ForIter (v, x, body) ->
    let t = hold ctx pre (expr env ctx pre x) in
    let t = match t with F.Local _ -> t | (F.Int _ | F.Bool _ | F.None_ | F.Arith _ | F.Neg _ | F.Not _ | F.Compare _ | F.And _ | F.Or _ | F.IfExp _ | F.Call _ | F.Field _ | F.IsNone _ | F.NotNone _ | F.Str _ | F.Concat _ | F.StrCompare _ | F.Len _ | F.Format _ | F.ListLit _ | F.Index _ | F.Append _ | F.Global _ | F.X _) -> let i = fresh ctx in push pre (F.Assign (i, t)); F.Local i in
    let r = fresh ctx in
    let lp = F.While (F.Bool true,
                      [ F.Assign (r, resume t F.None_);
                        F.If (xp F.PGetItem [ F.Local r; int 0 ], [], [ F.Break ]);
                        assign env ctx v (xp F.PGetItem [ F.Local r; int 1 ]) ]
                      @ block env ctx body) in
    (* a generator made for the loop alone: CPython closes it as the loop is left (break,
       return, an exception), when nothing holds it any more; one inside an iterator made for
       the loop (map, zip, enumerate) too, as that is dropped (its sources the last first) *)
    (* what that close raises is reported as ignored (stderr) and dropped *)
    (match loop_closers x t with
     | [] -> fin [ lp ]
     | gs -> fin [ F.Try ([ lp ], [], [], List.map (fun g -> F.Try (gen_close ctx g, [ ([ xb "BaseException" ], []) ], [], [])) gs) ])
  | Return x -> (
    match x with
    | None -> [ F.Return None ]
    | Some x -> let e = expr env ctx pre x in fin [ F.Return (Some e) ])
  | Break -> [ F.Break ]
  | Continue -> [ F.Continue ]
  | Pass -> []
  | Raise (Some x, _) ->
    let e = expr env ctx pre x in
    if !track_context then
      let e = spill ctx pre e in
      fin (note_context env ctx ~over:true e @ [ raise_ e ])
    else fin [ raise_ e ]
  | Raise (None, Some v) -> [ raise_ (read_var env ctx v) ]
  | Raise (None, None) -> (
    match ctx.handlers with
    | h :: _ -> [ raise_ (F.Local h) ]
    | [] when !track_context ->
      (* the innermost exception being handled, from a function a handler called *)
      let st = F.Global (handling_global env) in
      let top = fresh ctx in
      [ F.Assign (top, F.IfExp (xp (F.PCmp F.Gt0) [ xp F.PLen [ st ]; int 0 ], xp F.PGetItem [ st; int (-1) ], F.None_));
        F.If (xp F.PIs [ F.Local top; F.None_ ], [ raise_ (new_exc "RuntimeError" [ str "No active exception to reraise" ]) ],
              [ raise_ (F.Local top) ]) ]
    | [] -> [ raise_ (F.X (F.XCurExc, [])) ])
  | Try (b, hs, o, f) ->
    let handler (h : handler) =
      let hid = fresh ctx in
      let saved = ctx.handlers in
      ctx.handlers <- hid :: saved;
      let bind = match h.hvar with Some v -> [ assign env ctx v (F.Local hid) ] | None -> [] in
      let body = block env ctx h.hbody in
      ctx.handlers <- saved;
      let body = if !track_context then note_context env ctx ~over:false (F.Local hid) @ handling env ctx (F.Local hid) (bind @ body) else bind @ body in
      (List.map (exc_of_cls env) h.hclasses, F.Assign (hid, F.X (F.XCurExc, [])) :: body) in
    if !track_context && f <> [] then
      (* a finally run for an exception: that exception is being handled meanwhile *)
      let hit = fresh ctx and x = fresh ctx in
      let fb = block env ctx f in
      (* run for an exception, a bare raise in the finally raises that one *)
      let saved = ctx.handlers in
      ctx.handlers <- x :: saved;
      let fx = block env ctx f in
      ctx.handlers <- saved;
      [ F.Assign (hit, F.Bool false);
        F.Try ([ F.Try (block env ctx b, List.map handler hs, block env ctx o, []) ],
               [ ([ xb "BaseException" ],
                  [ F.Assign (hit, F.Bool true); F.Assign (x, F.X (F.XCurExc, [])) ]
                  @ handling env ctx (F.Local x) fx @ [ raise_ (F.Local x) ]) ],
               [], [ F.If (F.Local hit, [], fb) ]) ]
    else [ F.Try (block env ctx b, List.map handler hs, block env ctx o, block env ctx f) ]
  | With (m, var, enter, exit, body) ->
    (* PEP 343: __exit__ gets the exception as its type too, and a stand-in traceback: an
       __exit__ that does more with them than test for None is outside the translation *)
    if not (exit_args_only_tested exit) then outside "an __exit__ that reads its exception type or traceback";
    let mgr = hold ctx pre (expr env ctx pre m) in
    ignore enter;
    let value = F.X (F.XInvoke (mname env "__enter__"), [ mgr ]) in
    let hit = fresh ctx and e = fresh ctx and r = fresh ctx in
    let bind = match var with Some v -> [ assign env ctx v value ] | None -> [ F.ExprStmt value ] in
    let call_exit args = F.X (F.XInvoke (mname env "__exit__"), mgr :: args) in
    fin (bind @ [ F.Assign (hit, F.Bool false);
                  F.Try (block env ctx body,
                         [ ([ xb "BaseException" ],
                            [ F.Assign (hit, F.Bool true); F.Assign (e, F.X (F.XCurExc, [])) ]
                            @ (let ex = [ (let sub = ref [] in let k = exc_class_text env ctx sub (F.Local e) in
                               F.If (F.Bool true, stmts_of sub @ [ F.Assign (r, call_exit [ k; F.Local e; tb_value (F.Local e) ]) ], []));
                                          F.If (xp F.PTruth [ F.Local r ], [], [ raise_ (F.Local e) ]) ] in
                               (* __exit__ runs with the body's exception being handled *)
                               if !track_context then handling env ctx (F.Local e) ex else ex)) ],
                         [], [ F.If (F.Local hit, [], [ F.ExprStmt (call_exit [ F.None_; F.None_; F.None_ ]) ]) ]) ])
  | Yield _ | YieldFrom _ -> outside "a generator"
  | Await _ -> outside "await"
  | SuperInit -> []
  | BaseInit (m, xs, order) ->
    let self = match ctx.self with Some i -> F.Local i | None -> outside "super().__init__ outside a method" in
    let f = init_fn env (canon m.mcls) in
    let call = ordered env ctx pre (fun xs -> F.Call (F.Func f, self :: xs)) xs order None in
    fin [ F.ExprStmt call ]

and block env ctx (ss : stmt list) : F.stmt list = List.concat_map (stmt env ctx) ss

let two env ctx pre f a b = match exprs env ctx pre [ a; b ] with [ a; b ] -> f a b | _ -> assert false

let rec any_expr env ctx (pre : pre) (x : expr) : F.expr =
  (* (typeshed's `T | Any`, Hir.TMaybe: told by its type here, not followed) *)
  (match[@warning "-4"] x.ty with TMaybe _ -> outside "a value of the type %s" (ty_name x.ty) | _ -> ());
  let is_meta (c : expr) = match[@warning "-4"] c.e with Field (_, k, f) -> (is_dc_field k || is_field_info k) && f.fname = "metadata" | _ -> false in
  (match[@warning "-4"] x.e with
   | Call (Builtin { bk = Len; _ }, [ c ], _) when (match[@warning "-4"] c.ty with TList (TClass k) -> is_field_info k | _ -> false) ->
     rf_ok := c :: !rf_ok
   | _ -> ());
  (match[@warning "-4"] x.e with
   | Call (Builtin { bk = Len; _ }, [ c ], _) when is_meta c -> meta_ok := c :: !meta_ok
   | Call (Builtin { info = { bcall = CMethod ("get" | "__contains__"); _ }; _ }, c :: _, _) when is_meta c -> meta_ok := c :: !meta_ok
   | Compare ((In | NotIn), _, c) when is_meta c -> meta_ok := c :: !meta_ok
   | Call (Builtin { bk = Contains _; _ }, [ c; _ ], _) when is_meta c -> meta_ok := c :: !meta_ok   (* container, x *)
   | Index (c, _) when is_meta c -> meta_ok := c :: !meta_ok
   | _ -> ());
  match[@warning "-4"] x.e with
  | _ when (match[@warning "-4"] x.ty with TClass c -> is_dc_field c | _ -> false) -> outside "a dataclasses.Field as a value"
  | _ when (match[@warning "-4"] x.ty with TClass c -> is_field_info c | _ -> false) -> outside "a reflect.FieldInfo as a value"
  | _ when (match[@warning "-4"] x.ty with TList (TClass c) -> is_field_info c | _ -> false)
           && not (List.memq x !rf_ok) -> outside "reflect.fields() other than in a for loop or len()"
  | Field ({ e = Local v; _ }, c, f) when is_field_info c -> (
    match List.assoc_opt f.fname fi_attrs with
    | Some 3 when not (List.memq x !meta_ok) -> outside "a FieldInfo's metadata as a value"
    | Some i -> xp F.PGetItem [ F.Local (local ctx v); int i ]
    | None -> outside "reflect.FieldInfo.%s" f.fname)
  | Field (_, c, _) when is_field_info c -> outside "a reflect.FieldInfo as a value"
  | _ when (match[@warning "-4"] x.ty with TTupleOf (TClass c) -> is_dc_field c | _ -> false)
           && not (List.memq x !fields_ok) -> outside "dataclasses.fields() other than in a for loop"
  | Field (_, c, { fname = "metadata"; _ }) when is_dc_field c && not (List.memq x !meta_ok) ->
    outside "a dataclasses.Field's metadata as a value"
  | Field ({ e = Local v; _ }, c, f) when is_dc_field c -> (
    match List.assoc_opt f.fname dc_attrs with
    | Some i -> xp F.PGetItem [ F.Local (local ctx v); int i ]
    | None -> outside "dataclasses.Field.%s" f.fname)
  | Field (_, c, _) when is_dc_field c -> outside "a dataclasses.Field as a value"
  | Int n -> F.Int (int_lit x.ty n)
  | BigInt n -> F.Int (Z.of_string (Syntax.Bigint.to_string n))
  | Float (f, _) -> F.X (F.XFloat f, [])
  | Bool b -> F.Bool b
  | Str s -> str s
  | None_ -> F.None_
  | Local v -> read_var env ctx v
  | Const k -> (
    match k.kruntime with
    | Some SysArgv ->
      (* the program's path as the command named it, as CPython's sys.argv (no arguments) *)
      F.ListLit (F.TNone, [ str !program_path ])
    | Some _ -> outside "the runtime's constant %s" k.kname
    | None -> expr env ctx pre k.kvalue)
  | Self -> (match ctx.self with Some i -> F.Local i | None -> outside "self outside a method")
  | Field (o, c, _) when (match (canon c).ckind with CKErased _ -> true | (CKPlain | CKNamedTuple | CKTypedDict _ | CKProtocol) -> false) -> expr env ctx pre o
  (* a field the host's own code sets (its constructor does): in no event of the trace *)
  | Field (_, c, f) when !host_on && List.exists (fun (k : cls) -> k.chost <> None && List.exists (fun (g : field) -> g.fname = f.fname) k.fields) (canon c :: strict_ancestors (canon c)) ->
    outside "a host class's field"
  | Field (o, c, f) -> (
    let i = field_index c f in
    match exprs env ctx pre [ o ] with
    | [ o ] when (canon c).ckind = CKProtocol -> protocol_field env ctx pre o f
    | [ o ] when may_be_unset c f -> checked_field env ctx pre o c f
    | [ o ] -> F.Field (o, cls_index env c, i)
    | _ -> assert false)
  | Call (callee, args, order) -> call env ctx pre x callee args order
  | Arith (op, a, b) when (match x.ty with TEnum e -> is_flag e | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false) ->
    let e = match x.ty with TEnum e -> e | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> assert false in
    let ci = enum_index env e in
    two env ctx pre (fun a b -> F.Call (F.Func (fidx env (KFlagOf e)), [ xp (F.PBin (binop op)) [ F.Field (a, ci, 1); F.Field (b, ci, 1) ] ])) a b
  | Arith (op, a, b) -> (
    match ((op : Syntax.Ast.binop), a.ty, b.ty) with
    | _, TFixed F32, _ | _, _, TFixed F32 when x.ty = TFixed F32 -> outside "f32 arithmetic kept in f32"
    | _, TFixed F32, _ | _, _, TFixed F32 -> two env ctx pre (arith op) a b   (* an f32 is a float: arithmetic gives a float *)
    | _, TFixed _, _ | _, _, TFixed _ -> two env ctx pre (fixed_arith ctx pre x.ty op) a b
    | Mult, TStr, TInt | Mult, TInt, TStr -> two env ctx pre (fun a b -> xp F.PStrMul [ a; b ]) a b
    | Mult, TList elem, TInt | Mult, TInt, TList elem ->
      two env ctx pre (fun a' b' ->
          let a' = spill ctx pre a' and b' = spill ctx pre b' in
          let xs, n = (match[@warning "-4"] a.ty with TList _ -> (a', b') | _ -> (b', a')) in
          List.iter (push pre) (list_repeat_check elem xs n);
          arith op a' b') a b
    | Pow, TFloat, (TFloat | TInt | TBool) | Pow, (TInt | TBool), TFloat -> (
      (* a finite float ** past the range: CPython's OverflowError from errno, (34, strerror(ERANGE)) *)
      match !erange_text with
      | None -> outside "a float ** without the C library's ERANGE text"
      | Some why ->
        two env ctx pre (fun a b ->
            let a = spill ctx pre a and b = spill ctx pre b in
            let fl v = xp F.PToFloat [ v ] in
            let finite v = xp (F.PCmp F.Eq0) [ xp (F.PBin F.Sub) [ fl v; fl v ]; F.X (F.XFloat 0.0, []) ] in
            let r = xp (F.PFloatOp 60) [ fl a; fl b ] in
            let inf = xp (F.PCmp F.Eq0) [ xp F.PAbs [ r ]; F.X (F.XFloat Float.infinity, []) ] in
            (* (0.0 to a power below 0 is the operation's own ZeroDivisionError) *)
            let zero = xp (F.PCmp F.Eq0) [ fl a; F.X (F.XFloat 0.0, []) ] in
            push pre (F.If (F.And (finite a, F.And (finite b, F.And (inf, xp F.PNot [ zero ]))), [ raise_ (new_exc "OverflowError" [ int 34; str why ]) ], []));
            arith op a b) a b)
    | (Syntax.Ast.Add | Syntax.Ast.Sub | Syntax.Ast.Mult | Syntax.Ast.MatMult | Syntax.Ast.Div | Syntax.Ast.Mod | Syntax.Ast.Pow | Syntax.Ast.LShift | Syntax.Ast.RShift | Syntax.Ast.BitOr | Syntax.Ast.BitXor | Syntax.Ast.BitAnd | Syntax.Ast.FloorDiv), (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _), (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> keep_fixed x.ty (two env ctx pre (arith op) a b))
  | Neg a -> keep_fixed x.ty (xp F.PNeg (exprs env ctx pre [ a ]))
  | Not a -> xp F.PNot (exprs env ctx pre [ a ])
  | Compare ((In | NotIn) as op, a, b) ->
    (match exprs env ctx pre [ a; b ] with [ a; b ] -> compare op a b | _ -> assert false)
  | Compare (op, { e = TypeOf a; _ }, { e = TypeOf b; _ }) when op = Is || op = Eq || op = IsNot || op = NotEq ->
    (match exprs env ctx pre [ a; b ] with
     | [ a; b ] ->
       let same = xp (F.PCmp F.Eq0) [ xp F.PTypeName [ a ]; xp F.PTypeName [ b ] ] in
       if op = Is || op = Eq then same else xp F.PNot [ same ]
     | _ -> assert false)
  | Compare (op, { e = TypeOf a; _ }, { e = TypeRef (TClass c); _ }) when op = Is || op = Eq || op = IsNot || op = NotEq ->
    let a = expr env ctx pre a in
    let same = xp (F.PCmp F.Eq0) [ xp F.PTypeName [ a ]; str (canon c).cname ] in
    if op = Is || op = Eq then same else xp F.PNot [ same ]
  | Compare (((Is | Eq | IsNot | NotEq) as op), ({ ty = TType _; _ } as a), ({ ty = TType _; _ } as b)) ->
    (* type values: their texts *)
    (match exprs env ctx pre [ a; b ] with
     | [ a; b ] -> let same = xp (F.PCmp F.Eq0) [ a; b ] in if op = Is || op = Eq then same else xp F.PNot [ same ]
     | _ -> assert false)
  | Compare (((Eq | NotEq) as op), a, b) when user_eq a.ty || user_eq b.ty -> (
    let direct t = match t with TClass _ | TOptional (TClass _) -> true | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false in
    match exprs env ctx pre [ a; b ] with
    | [ va; vb ] when direct a.ty || direct b.ty -> rich_eq env ctx pre ~ne:(op = NotEq) a.ty b.ty va vb
    | [ va; vb ] ->
      let r = deep_eq env ctx pre a.ty va vb in
      if op = Eq then r else xp F.PNot [ r ]
    | _ -> assert false)
  | Compare (((Lt | LtE | Gt | GtE) as op), ({ ty = TSet _ | TFrozenSet _; _ } as a), ({ ty = TSet _ | TFrozenSet _; _ } as b)) -> (
    (* subset and superset: by the differences' sizes *)
    match exprs env ctx pre [ a; b ] with
    | [ va; vb ] ->
      let va = spill ctx pre va and vb = spill ctx pre vb in
      let within x y = xp (F.PCmp F.Eq0) [ xp F.PLen [ xp (F.PBin F.Sub) [ x; y ] ]; int 0 ] in
      let fewer x y = xp (F.PCmp F.Lt0) [ xp F.PLen [ x ]; xp F.PLen [ y ] ] in
      (match op with
       | LtE -> within va vb
       | GtE -> within vb va
       | Lt -> F.And (within va vb, fewer va vb)
       | Syntax.Ast.Eq
       | Syntax.Ast.NotEq
       | Syntax.Ast.Gt
       | Syntax.Ast.Is
       | Syntax.Ast.IsNot
       | Syntax.Ast.In
       | Syntax.Ast.NotIn -> F.And (within vb va, fewer vb va))
    | _ -> assert false)
  | Compare (((Lt | LtE | Gt | GtE) as op), ({ ty = TClass ca; _ } as a), ({ ty = TClass cb; _ } as b))
    when canon ca == canon cb && (is_namedtuple (canon ca) || List.exists (fun (k : cls) -> k.dataclass && k.dorder) (user_mro (canon ca))) ->
    (* @dataclass(order=True): the compared fields as tuples, as CPython's generated __lt__; a
       NamedTuple: its fields, as a tuple *)
    let c = canon ca in
    if hierarchy_unset c then outside "an ordered dataclass whose field may be unset";
    let compared =
      if is_namedtuple c then layout c
      else
        let data = List.find (fun (k : cls) -> k.dataclass && k.dorder) (user_mro c) in
        List.filter (fun (f : field) -> List.exists (fun (g : field) -> g.fname = f.fname && g.fopts.fcompare) data.dfields) (layout c) in
    let ci = cls_index env c in
    (* a field as a value Prims orders: plain values, lists of them, NamedTuples as tuples *)
    let rec plain t = match t with TInt | TFloat | TStr | TBool -> true | TList t | TTupleOf t -> plain t | TTuple ts -> List.for_all plain ts | (TBytes | TByteArray | TArray _ | TNone | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false in
    let rec as_val v (t : ty) = match t with
      | _ when plain t -> v
      | TClass k when is_namedtuple (canon k) ->
        let k = canon k in
        let o = v in
        xp F.PTuple (List.map (fun (f : field) -> as_val (F.Field (o, cls_index env k, field_index k f)) f.fty) (layout k))
      | TClass k when (let k = canon k in
                       let rec no_float t = match t with TFloat -> false | TList t | TTupleOf t -> no_float t | TTuple ts -> List.for_all no_float ts | (TInt | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> true in
                       (match subtree k with [ k' ] -> k' == k | _ -> false)
                       && (not (hierarchy_unset k))
                       && (match List.find_opt (fun (d : cls) -> d.dataclass) (user_mro k) with
                           | Some d -> d.dorder && d.deq && List.for_all (fun (f : field) -> no_float f.fty) d.dfields
                           | None -> false)
                       && not (List.exists (fun m -> List.exists (fun k -> own_meth k m) (user_mro k)) [ "__eq__"; "__ne__"; "__lt__"; "__le__"; "__gt__"; "__ge__" ])) ->
        (* a nested ordered dataclass: its compared fields as a tuple (with no float, == and the
           order of the tuples are those of the objects, identity aside) *)
        let k = canon k in
        let d = List.find (fun (d : cls) -> d.dataclass) (user_mro k) in
        let fs = List.filter (fun (f : field) -> List.exists (fun (g : field) -> g.fname = f.fname && g.fopts.fcompare) d.dfields) (layout k) in
        xp F.PTuple (List.map (fun (f : field) -> as_val (F.Field (v, cls_index env k, field_index k f)) f.fty) fs)
      | TInt
      | TFloat
      | TBool
      | TStr
      | TBytes
      | TByteArray
      | TArray _
      | TNone
      | TList _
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
      | TLiteral _ | TMaybe _ -> outside "an ordered class with a field Prims does not order" in
    (match exprs env ctx pre [ a; b ] with
     | [ va; vb ] ->
       let va = spill ctx pre va in
       let vb = spill ctx pre vb in
       let tup v = xp F.PTuple (List.map (fun (f : field) -> as_val (F.Field (v, ci, field_index c f)) f.fty) compared) in
       (* a subclass's object compared with its base's is not modelled (CPython: NotImplemented) *)
       push pre (F.If (xp (F.PCmp F.Eq0) [ xp F.PTypeName [ va ]; xp F.PTypeName [ vb ] ], [], [ F.ExprStmt (F.Neg (F.Bool true)) ]));
       if is_namedtuple c then compare op (tup va) (tup vb)
       else
         (* (one dataclass object is not less than itself, whatever its fields say) *)
         F.IfExp (xp F.PIs [ va; vb ], F.Bool (op = Syntax.Ast.LtE || op = Syntax.Ast.GtE), compare op (tup va) (tup vb))
     | _ -> assert false)
  | Compare (op, a, b) ->
    (* an int the checker promoted (the ToFloat at the int's own place) compares exactly; an
       explicit float(n) (at the call's place) is the rounded float *)
    let unf (e : expr) = match e.e with ToFloat i when i.loc = e.loc -> i | (Int _ | Float _ | Bool _ | Str _ | None_ | Local _ | Const _ | Self | Field _ | Call _ | Arith _ | Neg _ | Not _ | Compare _ | Chain _ | And _ | Or _ | IfExp _ | Index _ | ListLit _ | TupleLit _ | Pack _ | Format _ | ToFloat _ | Widen _ | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | IsInstance _ | InstanceOf _ | NarrowedAs _ | TypeOf _ | TypeRef _ | Closure _ | FuncRef _ | GenericRef _ | BoundMethod _ | NotNone _ | HasField _ | CallValue _ | Truth _ | IsNone _ | Operator _ | EnumMember _ | Comp _ | Bytes _ | BigInt _) -> e in
    (match exprs env ctx pre [ unf a; unf b ] with [ va; vb ] -> compare op (view_val a va) (view_val b vb) | _ -> assert false)
  | Chain (es, ops) ->
    (* a < b < c: each operand evaluated once, the comparisons stopping at the first false *)
    let t = fresh ctx in
    let first = let e = List.hd es in expr env ctx pre (match e.e with ToFloat i when i.loc = e.loc -> i | (Int _ | Float _ | Bool _ | Str _ | None_ | Local _ | Const _ | Self | Field _ | Call _ | Arith _ | Neg _ | Not _ | Compare _ | Chain _ | And _ | Or _ | IfExp _ | Index _ | ListLit _ | TupleLit _ | Pack _ | Format _ | ToFloat _ | Widen _ | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | IsInstance _ | InstanceOf _ | NarrowedAs _ | TypeOf _ | TypeRef _ | Closure _ | FuncRef _ | GenericRef _ | BoundMethod _ | NotNone _ | HasField _ | CallValue _ | Truth _ | IsNone _ | Operator _ | EnumMember _ | Comp _ | Bytes _ | BigInt _) -> e) in
    let rec go prev es ops =
      match (es, ops) with
      | e :: es', op :: ops' ->
        let sub = ref [] in
        let e = match e.e with ToFloat i when i.loc = e.loc -> i | (Int _ | Float _ | Bool _ | Str _ | None_ | Local _ | Const _ | Self | Field _ | Call _ | Arith _ | Neg _ | Not _ | Compare _ | Chain _ | And _ | Or _ | IfExp _ | Index _ | ListLit _ | TupleLit _ | Pack _ | Format _ | ToFloat _ | Widen _ | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | IsInstance _ | InstanceOf _ | NarrowedAs _ | TypeOf _ | TypeRef _ | Closure _ | FuncRef _ | GenericRef _ | BoundMethod _ | NotNone _ | HasField _ | CallValue _ | Truth _ | IsNone _ | Operator _ | EnumMember _ | Comp _ | Bytes _ | BigInt _) -> e in
        let v = spill ctx sub (expr env ctx sub e) in
        let rest = if es' = [] then [] else [ F.If (F.Local t, go v es' ops', []) ] in
        stmts_of sub @ [ F.Assign (t, compare op prev v) ] @ rest
      | _, _ -> [] in
    let p0 = spill ctx pre first in
    List.iter (push pre) (go p0 (List.tl es) ops);
    F.Local t
  | And l -> andor env ctx pre x true l
  | Or l -> andor env ctx pre x false l
  | IfExp (c, a, b) ->
    let c = cond env ctx pre c in
    let sa = ref [] and sb = ref [] in
    let a = expr env ctx sa a and b = expr env ctx sb b in
    if !sa = [] && !sb = [] then F.IfExp (c, a, b)
    else (
      let t = fresh ctx in
      push pre (F.If (c, stmts_of sa @ [ F.Assign (t, a) ], stmts_of sb @ [ F.Assign (t, b) ]));
      F.Local t)
  | Index (({ ty = TDict (kt, _); _ } as a), i) when user_eq kt -> (
    match exprs env ctx pre [ a; i ] with
    | [ d; k ] -> Option.get (user_keyed env ctx pre kt ~is_set:false "getitem" d [ k ])
    | _ -> assert false)
  | Index (a, i) -> xp F.PGetItem (exprs env ctx pre [ a; i ])
  | ListLit es -> F.ListLit (F.TNone, exprs env ctx pre es)
  | TupleLit es -> xp F.PTuple (exprs env ctx pre es)
  | Pack parts ->
    let es = exprs env ctx pre (List.map fst parts) in
    let pieces = List.map2 (fun e (_, spread) -> if spread then xp F.PTupleOf [ e ] else xp F.PTuple [ e ]) es parts in
    (match pieces with
     | [] -> xp F.PTuple []
     | p :: r -> if List.for_all (fun (_, s) -> not s) parts then xp F.PTuple es
       else List.fold_left (fun acc p -> xp (F.PBin F.Add) [ acc; p ]) p r)
  | Format parts ->
    let vals = List.filter_map (function FValue e | FFixed (e, _) -> Some e | FLit _ -> None) parts in
    (* an int too long to be text: the error, once the values are there (one that comes before an operand's
       own effects has its test there, snakehead::int_text) *)
    let texts = List.filter_map (function FValue e -> Some (e.ty = TInt) | FFixed _ -> Some false | FLit _ -> None) parts in
    let vs = exprs env ctx pre vals in
    let vs = if List.mem true texts then List.map2 (fun int v -> if int then short_int ctx pre v else v) texts (List.map (spill ctx pre) vs) else vs in
    let vs = ref vs in
    F.Format (List.map (function
        | FLit s -> str s
        | FValue e ->
          let v = List.hd !vs in
          vs := List.tl !vs;
          view_text e v
        | FFixed (_, k) ->
          let v = List.hd !vs in
          vs := List.tl !vs;
          xp F.PFormat [ v; str (Printf.sprintf ".%df" k) ]) parts)
  | ToFloat a -> float_of ctx pre a.ty (List.hd (exprs env ctx pre [ a ]))
  | Widen ({ ty = TFixed F32; _ } as y) -> expr env ctx pre y   (* an f32 is a float *)
  | Widen { e = Widen ({ ty = TFixed U64; _ } as y); _ } when not !Syntax.Int_mode.bigint ->
    (* int(x) of a u64 (Builtins.int_of): one above 2**63 - 1 does not fit a 64-bit int *)
    let v = spill ctx pre (expr env ctx pre y) in
    push pre (F.If (xp (F.PCmp F.GtE) [ v; F.Int (Z.shift_left Z.one 63) ],
                    [ raise_ (new_exc "OverflowError" [ str "a u64 value above 2**63 - 1 does not fit in an int" ]) ], []));
    v
  | Widen y -> expr env ctx pre y
  | ToUnion (_, a) | WidenUnion a | UnionCast a | UnionGet (a, _) -> expr env ctx pre a
  | IsInstance (a, k) -> (
    match a.ty with
    | TUnion ts -> let v = spill ctx pre (expr env ctx pre a) in type_test env (List.nth ts k) v
    | TInt
    | TFloat
    | TBool
    | TStr
    | TBytes
    | TByteArray
    | TArray _
    | TNone
    | TList _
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
    | TAny
    | TType _
    | TLiteral _ | TMaybe _ -> outside "isinstance of a value that is not a union")
  | InstanceOf (a, c) -> class_test env c (expr env ctx pre a)
  | NarrowedAs (a, c, attr, use) -> (
    match use with
    | Passed when attr <> None ->
      (* getattr(x, "a") of a field only a subclass has: CPython's AttributeError on another object *)
      let n = Option.get attr in
      let v = spill ctx pre (expr env ctx pre a) in
      let msg = F.Format [ str "'"; xp F.PTypeName [ v ]; str (Printf.sprintf "' object has no attribute '%s'" n) ] in
      push pre (F.If (xp F.PNot [ class_test env c v ], [ raise_ (new_exc "AttributeError" [ msg ]) ], []));
      v
    | Passed | KeyOf | Raises _ -> expr env ctx pre a
    | Attr n | AttrStore n ->
      (* None, or another object, has no such attribute: CPython's AttributeError *)
      let v = spill ctx pre (expr env ctx pre a) in
      let msg = F.Format ([ str "'"; xp F.PTypeName [ v ]; str (Printf.sprintf "' object has no attribute '%s'" n) ]
                          @ (match use with AttrStore _ -> [ str " and no __dict__ for setting new attributes" ] | (Passed | KeyOf | Raises _ | Attr _) -> [])) in
      let msg = match use with
        | AttrStore _ -> F.IfExp (xp F.PIs [ v; F.None_ ], msg, F.Format [ str "'"; xp F.PTypeName [ v ]; str (Printf.sprintf "' object has no attribute '%s'" n) ])
        | Passed | KeyOf | Raises _
        | Attr _ -> msg in
      push pre (F.If (xp F.PNot [ class_test env c v ], [ raise_ (new_exc "AttributeError" [ msg ]) ], []));
      v)
  | TypeOf a when !host_on ->
    let v = spill ctx pre (expr env ctx pre a) in
    unseen_check env ctx pre a v;
    type_text env ctx pre a v
  | TypeOf a -> type_text env ctx pre a (spill ctx pre (expr env ctx pre a))
  | TypeRef t -> (match static_type_text t with Some x -> str x | None -> outside "the type %s as a value" (ty_name t))
  | Closure f ->
    let caps = List.map (fun (v : var) -> F.Local (local ctx v)) f.captures in
    let caps = if f.captures_self <> None then (match ctx.self with Some s -> F.Local s | None -> outside "self in a closure") :: caps else caps in
    F.X (F.XFn (fidx env (KFunc f)), caps)
  | GenericRef (f, tys) -> expr env ctx pre { x with e = FuncRef (mono f tys) }
  | FuncRef f ->
    if f.extern <> None then outside "a host function";
    F.X (F.XFn (fidx env (KFunc f)), [])
  | BoundMethod (o, m) -> F.X (F.XFn (fidx env (KInvoke m)), exprs env ctx pre [ o ])
  | NotNone (a, Passed) -> expr env ctx pre a  (* CPython passes the None on *)
  | NotNone (a, use) ->
    let v = spill ctx pre (expr env ctx pre a) in
    let what = match use with
      | Passed -> new_exc "TypeError" [ str "an object that is no longer None was expected" ]
      | Attr n -> new_exc "AttributeError" [ str (Printf.sprintf "'NoneType' object has no attribute '%s'" n) ]
      | AttrStore n -> new_exc "AttributeError" [ str (Printf.sprintf "'NoneType' object has no attribute '%s' and no __dict__ for setting new attributes" n) ]
      | KeyOf -> new_exc "KeyError" [ F.None_ ]
      | Raises text -> new_exc "TypeError" [ str text ] in
    push pre (F.If (xp F.PIs [ v; F.None_ ], [ raise_ what ], []));
    v
  | HasField (o, f, may_none) -> (
    match o.ty with
    | TClass c | TOptional (TClass c) ->
      let v = spill ctx pre (expr env ctx pre o) in
      let set = if may_be_unset c f then xp (F.PCmp F.NotEq) [ F.Field (v, cls_index env c, field_index c f); unset_mark ] else F.Bool true in
      (* not set, the class attribute the object's class gives answers *)
      let ks = List.filter (fun k -> try ignore (cls_index env k); true with Outside _ -> false) (classes_below c) in
      let ks = List.stable_sort (fun a b -> Int.compare (List.length (user_mro b)) (List.length (user_mro a))) ks in
      let set = if may_be_unset c f && List.exists (fun k -> default_for k f <> None) ks then
          F.Or (set, List.fold_right (fun k rest -> F.IfExp (class_test env k v, F.Bool (default_for k f <> None), rest)) ks (F.Bool false))
        else set in
      if may_none || (match o.ty with TOptional _ -> true | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false) then F.And (xp F.PNot [ xp F.PIs [ v; F.None_ ] ], set) else set
    | TInt
    | TFloat
    | TBool
    | TStr
    | TBytes
    | TByteArray
    | TArray _
    | TNone
    | TList _
    | TTuple _
    | TTupleOf _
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
    | TLiteral _ | TMaybe _ -> outside "hasattr of a %s" (ty_name o.ty))
  | CallValue (f, args, order) ->
    if order = List.init (List.length args) Fun.id then F.X (F.XCallV, exprs env ctx pre (f :: args))
    else begin
      (* the function first, then the arguments in the order written, passed in parameter order *)
      let fv = spill ctx pre (expr env ctx pre f) in
      ordered env ctx pre (fun xs -> F.X (F.XCallV, fv :: xs)) args order None
    end
  | Truth a -> truth (expr env ctx pre a)
  | IsNone (a, is_) ->
    let t = xp F.PIs [ expr env ctx pre a; F.None_ ] in
    if is_ then t else xp F.PNot [ t ]
  | Operator (_, _, m, a, b) -> F.Call (F.Func (fidx env (KMeth m)), exprs env ctx pre [ a; b ])
  | Comp (ss, v) ->
    List.iter (push pre) (block env ctx ss);
    read_var env ctx v
  | EnumMember (e, k) ->
    let i = enum_index env e in
    xp F.PGetItem [ F.Global (enum_global env i); int k ]
  | Bytes b -> xp F.PBytes [ F.Str (List.init (String.length b) (fun i -> Char.code b.[i])) ]

(* A generator's whole list from a value of one (drained): list(g), sorted(g), ... *)
let drain ctx pre (g : F.expr) =
  let g = spill ctx pre g in
  let l = fresh ctx and r = fresh ctx in
  push pre (F.Assign (l, F.ListLit (F.TNone, [])));
  push pre (F.While (F.Bool true,
                     [ F.Assign (r, resume g F.None_);
                       F.If (xp F.PGetItem [ F.Local r; int 0 ], [], [ F.Break ]);
                       F.ExprStmt (xp F.PAppend [ F.Local l; xp F.PGetItem [ F.Local r; int 1 ] ]) ]));
  F.Local l

(* The body of a generator's resume function: the generator in local 0, the value sent in
   local 1, the generator function's own locals from 2 on ([ctx] has them up to [np]: self,
   captures, parameters); [wrap] makes the boxed locals' cells, on the first resumption. The
   body is cut into blocks at each yield and each loop or if around one; a dispatch loop runs
   the block the state names. A yield inside a try or a with is outside the translation (close()
   and throw() at such a yield would run handlers). *)
let gen_body env ctx ~np ~(wrap : F.stmt list) (body : stmt list) : F.stmt list =
  ctx.in_gen <- true;
  let g = F.Local 0 and mode = F.Local 1 and value = F.Local 2 in
  let pc = fresh ctx and susp = fresh ctx in
  (* __context__: the generator's frame has its own exceptions being handled (gh, innermost
     last), on top of the caller's while it runs (from base on), taken off as it suspends; the
     number of them is known at each point (hdepth: the handlers and finallys that yield
     around it) *)
  let tc = !track_context in
  let gh = if tc then fresh ctx else 0 and base = if tc then fresh ctx else 0 in
  let hdepth = ref 0 in
  let hst = F.Global (handling_global env) in
  let trunc d = if not tc then [] else
      [ F.ExprStmt (xp F.PDelSlice [ F.Local gh; int d; F.None_; F.None_ ]);
        F.ExprStmt (xp F.PDelSlice [ hst; xp (F.PBin F.Add) [ F.Local base; int d ]; F.None_; F.None_ ]) ] in
  let hpush x = if not tc then [] else [ F.ExprStmt (xp F.PAppend [ F.Local gh; x ]); F.ExprStmt (xp F.PAppend [ hst; x ]) ] in
  let hpop () = if not tc then [] else [ F.ExprStmt (xp F.PPop [ F.Local gh ]); F.ExprStmt (xp F.PPop [ hst ]) ] in
  (* what throw() raises in the frame gets the frame's own innermost one as its context *)
  let chain x =
    if not tc then [] else
      let t = fresh ctx in
      [ F.If (xp (F.PCmp F.Gt0) [ xp F.PLen [ F.Local gh ]; int 0 ],
              [ F.Assign (t, xp F.PGetItem [ F.Local gh; int (-1) ]);
                F.If (xp F.PIs [ F.Local t; x ], [], [ F.ExprStmt (xp F.PSetItem [ F.Global (contexts_global env); x; F.Local t ]) ]) ], []) ] in
  (* blocks, each in a region: the trys (by number) around it, innermost first *)
  let blocks : (int, F.stmt list * int list) Hashtbl.t = Hashtbl.create 8 in
  let trys : (int, int list * ((F.exc list * F.stmt list) list) * F.stmt list) Hashtbl.t = Hashtbl.create 4 in
  let region = ref [] and ntry = ref 0 in
  let cur = ref (List.rev wrap) and cur_id = ref 0 and cur_region = ref [] and next = ref 0 in
  let loops = ref [] and loop_depths = ref [] in
  let emit ss = cur := List.rev_append ss !cur in
  let label () = incr next; !next in
  (* tracebacks: the line the frame runs, set by each statement that yields (the others add
     their entries as a function's do, Interp.stmt) and at each block it starts with *)
  let lines = ref [] and lstack = ref [] in
  let set_line l = match ctx.tb_line with
    | Some v when !tb_watch -> if not (List.mem l !lines) then lines := l :: !lines; [ F.Assign (v, int l) ]
    | _ -> [] in
  (* the frame's entry, at the line it runs, added to [x] unless it has it already *)
  let tb_add_dyn (x : F.expr) = match ctx.frame, ctx.tb_line, ctx.tb_last with
    | Some (name, file, src), Some v, Some last when !tb_watch ->
      let text l = if l >= 1 && l <= Array.length src then String.trim src.(l - 1) else "" in
      let srcx = List.fold_left (fun rest l -> F.IfExp (xp (F.PCmp F.Eq0) [ F.Local v; int l ], str (text l), rest)) (str "") !lines in
      [ F.If (xp F.PIs [ x; F.Local last ], [],
              [ F.SetField (x, 0, tb_slot, xp F.PTuple [ str name; str file; F.Local v; srcx; F.Field (x, 0, tb_slot) ]); F.Assign (last, x) ]) ]
    | _ -> [] in
  let jump l = [ F.Assign (pc, int l); F.Continue ] in
  let start l =
    Hashtbl.replace blocks !cur_id (List.rev !cur, !cur_region);
    cur_id := l; cur := []; cur_region := !region;
    (match !lstack with t :: _ when l >= 0 -> emit (set_line t) | _ -> ()) in
  let finish e = [ F.ExprStmt (xp F.PSetItem [ g; int 1; int (-1) ]);
                   F.Return (Some (xp F.PTuple [ F.Bool false; (match e with Some e -> e | None -> F.None_) ])) ] in
  (* leaving the handlers that yield inside the loop: they are done *)
  let to_loop () = match !loop_depths with d :: _ when d < !hdepth -> trunc d | _ -> [] in
  let rec remap depth (st : F.stmt) : F.stmt list =
    let m d = List.concat_map (remap d) in
    match st with
    | F.Break when depth = 0 -> (match !loops with (x, _) :: _ -> to_loop () @ jump x | [] -> [ st ])
    | F.Continue when depth = 0 -> (match !loops with (_, c) :: _ -> to_loop () @ jump c | [] -> [ st ])
    | F.Return e -> finish e
    | F.If (c, a, b) -> [ F.If (c, m depth a, m depth b) ]
    | F.While (c, b) -> [ F.While (c, m (depth + 1) b) ]
    | F.ForRange (i, a, b, st', body) -> [ F.ForRange (i, a, b, st', m (depth + 1) body) ]
    | F.ListLoop (x, t, k, body) -> [ F.ListLoop (x, t, k, m (depth + 1) body) ]
    | F.Try (b, hs, o, f) -> [ F.Try (m depth b, List.map (fun (c, h) -> (c, m depth h)) hs, m depth o, m depth f) ]
    | F.Assign _
    | F.SetField _
    | F.ExprStmt _
    | F.SetIndex _
    | F.SetGlobal _
    | F.Print _
    | F.Raise _
    | F.Break
    | F.Continue
    | F.Pass -> [ st ] in
  (* suspending: the locals saved, the state the resumption point's; resumed by throw(), the
     exception raised there *)
  let suspend (v : F.expr) =
    let l = label () in
    let v = if pure v then v else (let t = fresh ctx in emit [ F.Assign (t, v) ]; F.Local t) in
    emit [ gen_store_mark; F.ExprStmt (xp F.PSetItem [ g; int 1; int l ]); F.Assign (susp, F.Bool true);
           F.Return (Some (xp F.PTuple [ F.Bool true; v ])) ];
    start l;
    l in
  let raise_thrown () = emit [ F.If (xp (F.PCmp F.Eq0) [ mode; int 1 ], chain value @ [ raise_ value ], []) ] in
  let rec comp (st : stmt) =
    let st = safe_marked ctx st in
    if not (has_yield st) then emit (List.concat_map (remap 0) (stmt env ctx st))
    else begin
      lstack := st.sloc.line :: !lstack;
      emit (set_line st.sloc.line);
      comp_y st;
      lstack := List.tl !lstack
    end
  and comp_y (st : stmt) =
      let pre = ref [] in
      match st.s with
      | ForList (v, x, body) when is_gen x.ty -> comp_y { st with s = ForIter (v, x, body) }
      | Yield (e, var) ->
        let v = expr env ctx pre e in
        emit (stmts_of pre);
        ignore (suspend v);
        raise_thrown ();
        (match var with Some x -> emit [ assign env ctx x value ] | None -> ())
      | YieldFrom (e, var) when is_gen e.ty ->
        (* what is sent or thrown goes on to the generator delegated to *)
        let t = fresh ctx and sm = fresh ctx and sv = fresh ctx and r = fresh ctx in
        let v = expr env ctx pre e in
        emit (stmts_of pre @ [ F.Assign (t, v); F.Assign (sm, int 0); F.Assign (sv, F.None_) ]);
        let lh = label () and lx = label () in
        emit (jump lh);
        start lh;
        let step = F.Assign (r, resume_mode (F.Local t) (F.Local sm) (F.Local sv)) in
        let step = if not tc then step else
            (* thrown on, and raised by the generator delegated to: raised in this frame too *)
            let ex = fresh ctx in
            F.Try ([ step ], [ ([ xb "BaseException" ], F.Assign (ex, F.X (F.XCurExc, [])) ::
                                                        [ F.If (xp (F.PCmp F.Eq0) [ F.Local sm; int 1 ], chain (F.Local ex), []);
                                                          raise_ (F.Local ex) ]) ], [], []) in
        emit [ step;
               F.If (xp F.PGetItem [ F.Local r; int 0 ], [],
                     (match var with Some x -> [ assign env ctx x (xp F.PGetItem [ F.Local r; int 1 ]) ] | None -> []) @ jump lx) ];
        ignore (suspend (xp F.PGetItem [ F.Local r; int 1 ]));
        emit (F.Assign (sm, mode) :: F.Assign (sv, value) :: jump lh);
        start lx
      | YieldFrom (e, var) ->
        let t = fresh ctx and k = fresh ctx in
        let v = expr env ctx pre e in
        emit (stmts_of pre @ [ F.Assign (t, xp F.PListOf [ v ]); F.Assign (k, int 0) ]);
        let lh = label () and lx = label () in
        emit (jump lh);
        start lh;
        emit [ F.If (xp (F.PCmp F.Lt0) [ F.Local k; xp F.PLen [ F.Local t ] ], [], jump lx) ];
        let it = fresh ctx in
        emit [ F.Assign (it, xp F.PGetItem [ F.Local t; F.Local k ]); F.Assign (k, xp (F.PBin F.Add) [ F.Local k; int 1 ]) ];
        ignore (suspend (F.Local it));
        raise_thrown ();
        emit (jump lh);
        start lx;
        (match var with Some x -> emit [ assign env ctx x F.None_ ] | None -> ())
      | If (c, a, b) ->
        let c = cond env ctx pre c in
        let la = label () and lb = label () and lj = label () in
        emit (stmts_of pre @ [ F.If (c, jump la, jump lb) ]);
        start la; List.iter comp a; emit (jump lj);
        start lb; List.iter comp b; emit (jump lj);
        start lj
      | While (c, b) ->
        let lh = label () and lx = label () in
        emit (jump lh);
        start lh;
        let c = cond env ctx pre c in
        emit (stmts_of pre @ [ F.If (c, [], jump lx) ]);
        loop lx lh b;
        emit (jump lh);
        start lx
      | ForRange (v, a0, b, step, body) ->
        let zstep = range_step a0 step in
        let a = expr env ctx pre a0 in
        let c = fresh ctx and e = fresh ctx in
        emit (stmts_of pre);
        emit [ F.Assign (c, a) ];
        let pre2 = ref [] in
        let bv = expr env ctx pre2 b in
        emit (stmts_of pre2 @ [ F.Assign (e, bv) ]);
        let lh = label () and li = label () and lx = label () in
        emit (jump lh);
        start lh;
        let test = if Z.sign zstep > 0 then xp (F.PCmp F.Lt0) [ F.Local c; F.Local e ] else xp (F.PCmp F.Gt0) [ F.Local c; F.Local e ] in
        emit [ F.If (test, [], jump lx); assign env ctx v (F.Local c) ];
        loop lx li body;
        emit (jump li);
        start li;
        emit (F.Assign (c, xp (F.PBin F.Add) [ F.Local c; F.Int zstep ]) :: jump lh);
        start lx
      | ForList (v, x, body) ->
        fields_ok := x :: !fields_ok;
        rf_ok := x :: !rf_ok;
        let sized = sized_source x in
        if sized <> None && is_dict_source x then begin
          let d, kind, _ = Option.get sized in
          let dv = fresh ctx in
          let de = expr env ctx pre d in
          let pos = fresh ctx and left = fresh ctx and used0 = fresh ctx and ver0 = fresh ctx and key = fresh ctx in
          emit (stmts_of pre @ (F.Assign (dv, de) :: dict_iter_init (F.Local dv) ~back:false ~pos ~left ~used0 ~ver0));
          let lh = label () and lx = label () in
          emit (jump lh);
          start lh;
          emit (dict_iter_step ctx (F.Local dv) ~back:false ~pos ~left ~used0 ~ver0 ~key ~stop:(jump lx));
          emit [ assign env ctx v (sized_elem kind (F.Local dv) (F.Local key)) ];
          loop lx lh body;
          emit (jump lh);
          start lx
        end else
        let tmp = fresh ctx and k = fresh ctx and n0 = fresh ctx in
        let check, elem = match sized with
          | Some (d, kind, msg) ->
            let dv = fresh ctx in
            let d = expr env ctx pre d in
            emit (stmts_of pre @ [ F.Assign (dv, d); F.Assign (n0, xp F.PLen [ F.Local dv ]); F.Assign (tmp, sized_keys (F.Local dv)) ]);
            (sized_step (F.Local dv) (F.Local tmp) (F.Local n0) (str msg), sized_elem kind (F.Local dv))
          | None ->
            let e = expr env ctx pre x in
            let lst = match x.ty with TList _ -> e | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> xp F.PListOf [ e ] in
            emit (stmts_of pre @ [ F.Assign (tmp, lst) ]);
            ([], Fun.id) in
        emit [ F.Assign (k, int 0) ];
        let lh = label () and lx = label () in
        emit (jump lh);
        start lh;
        emit check;
        emit [ F.If (xp (F.PCmp F.Lt0) [ F.Local k; xp F.PLen [ F.Local tmp ] ], [], jump lx);
               assign env ctx v (elem (xp F.PGetItem [ F.Local tmp; F.Local k ]));
               F.Assign (k, xp (F.PBin F.Add) [ F.Local k; int 1 ]) ];
        loop lx lh body;
        emit (jump lh);
        start lx
      | ForIter (v, x, body) ->
        let t = fresh ctx and r = fresh ctx in
        let e = expr env ctx pre x in
        emit (stmts_of pre @ [ F.Assign (t, e) ]);
        let lh = label () and lx = label () in
        let run () =
          start lh;
          emit [ F.Assign (r, resume (F.Local t) F.None_);
                 F.If (xp F.PGetItem [ F.Local r; int 0 ], [], jump lx);
                 assign env ctx v (xp F.PGetItem [ F.Local r; int 1 ]) ];
          loop lx lh body;
          emit (jump lh);
          start lx in
        (match loop_closers x (F.Local t) with
         | [] -> emit (jump lh); run ()
         | gs ->
           (* a generator made for the loop alone: closed as the loop is left, however (CPython's,
              as the loop drops it; an ended one runs nothing), what that close raises dropped *)
           try_region (fun () -> emit (jump lh); run ()) (fun _ -> [])
             (fun () -> List.map (fun g -> F.Try (gen_close ctx g, [ ([ xb "BaseException" ], []) ], [], [])) gs)
             (fun () -> []))
      | Try (b, hs, o, f) when f <> [] && (hs <> [] || o <> []) ->
        (* try/except/else/finally: the finally around a try/except/else *)
        comp { st with s = Try ([ { st with s = Try (b, hs, o, []) } ], [], [], f) }
      | Try (b, [], [], f) when body_yields f ->
        (* a finally that yields: run as a block after the body, which a catch-all enters with
           the exception held, to raise it again at the finally's end *)
        let rec escapes depth (s : stmt) =
          match s.s with
          | Return _ -> true
          | Break | Continue -> depth = 0
          | While (_, b) | ForRange (_, _, _, _, b) | ForList (_, _, b) | ForIter (_, _, b) -> List.exists (escapes (depth + 1)) b
          | Assign _
          | SetField _
          | SetIndex _
          | AugLocal _
          | AugField _
          | AugIndex _
          | Unpack _
          | ExprStmt _
          | If _
          | Pass
          | Raise _
          | Try _
          | With _
          | Yield _
          | YieldFrom _
          | Await _
          | SuperInit
          | BaseInit _ -> List.exists (List.exists (escapes depth)) (stmt_blocks s) in
        if List.exists (escapes 0) b then outside "a yield in a finally whose try is left by break, continue or return";
        let fe = fresh ctx and act = fresh ctx in
        let lfin = label () in
        try_region (fun () -> List.iter comp b; emit (F.Assign (act, int 0) :: jump lfin))
          (fun _ -> [ ([ xb "BaseException" ], [ F.Assign (fe, F.X (F.XCurExc, [])); F.Assign (act, int 1) ] @ jump lfin) ])
          (fun () -> []) (fun () -> [])
          ~extra:(fun lafter ->
              start lfin;
              (* run for an exception, that one is being handled meanwhile; else what was *)
              emit (hpush (F.IfExp (xp (F.PCmp F.Eq0) [ F.Local act; int 1 ], F.Local fe,
                                    F.IfExp (xp (F.PCmp F.Gt0) [ xp F.PLen [ hst ]; int 0 ], xp F.PGetItem [ hst; int (-1) ], F.None_))));
              incr hdepth;
              List.iter comp f;
              decr hdepth;
              emit (hpop ());
              emit [ F.If (xp (F.PCmp F.Eq0) [ F.Local act; int 1 ], [ raise_ (F.Local fe) ], []) ];
              emit (jump lafter))
      | Try (b, hs, o, f) ->
        (* an else that yields: its blocks after the try's, outside its handlers *)
        let else_comp = if body_yields o then Some (fun () -> List.iter comp o) else None in
        let later = ref [] in
        let handler lafter (h : handler) =
          let hid = fresh ctx in
          let bind = match h.hvar with Some v -> [ assign env ctx v (F.Local hid) ] | None -> [] in
          if body_yields h.hbody then begin
            (* a handler that yields: its body a block after the try, entered with the exception held *)
            let lh = label () in
            later := (lh, hid, h) :: !later;
            (List.map (exc_of_cls env) h.hclasses, (F.Assign (hid, F.X (F.XCurExc, [])) :: bind) @ jump lh)
          end else begin
            let saved = ctx.handlers in
            ctx.handlers <- hid :: saved;
            let hb = List.concat_map (remap 0) (block env ctx h.hbody) in
            ctx.handlers <- saved;
            (List.map (exc_of_cls env) h.hclasses, (F.Assign (hid, F.X (F.XCurExc, [])) :: bind) @ hb @ jump lafter)
          end in
        try_region (fun () -> List.iter comp b) (fun lafter -> List.map (handler lafter) hs)
          (fun () -> List.concat_map (remap 0) (block env ctx f))
          (fun () -> if else_comp <> None then [] else List.concat_map (remap 0) (block env ctx o))
          ?else_comp
          ~extra:(fun lafter ->
              List.iter (fun (lh, hid, (h : handler)) ->
                  start lh;
                  let saved = ctx.handlers in
                  ctx.handlers <- hid :: saved;
                  emit (hpush (F.Local hid));
                  incr hdepth;
                  List.iter comp h.hbody;
                  decr hdepth;
                  emit (hpop ());
                  ctx.handlers <- saved;
                  emit (jump lafter)) (List.rev !later))
      | With (m, var, _, exit, body) ->
        if not (exit_args_only_tested exit) then outside "an __exit__ that reads its exception type or traceback";
        let mgr = hold ctx pre (expr env ctx pre m) in
        let mgr = match mgr with F.Local _ -> mgr | (F.Int _ | F.Bool _ | F.None_ | F.Arith _ | F.Neg _ | F.Not _ | F.Compare _ | F.And _ | F.Or _ | F.IfExp _ | F.Call _ | F.Field _ | F.IsNone _ | F.NotNone _ | F.Str _ | F.Concat _ | F.StrCompare _ | F.Len _ | F.Format _ | F.ListLit _ | F.Index _ | F.Append _ | F.Global _ | F.X _) -> let i = fresh ctx in push pre (F.Assign (i, mgr)); F.Local i in
        let value = F.X (F.XInvoke (mname env "__enter__"), [ mgr ]) in
        let hit = fresh ctx and e = fresh ctx and r = fresh ctx in
        emit (stmts_of pre);
        emit ((match var with Some v -> [ assign env ctx v value ] | None -> [ F.ExprStmt value ]) @ [ F.Assign (hit, F.Bool false) ]);
        let call_exit args = F.X (F.XInvoke (mname env "__exit__"), mgr :: args) in
        try_region (fun () -> List.iter comp body)
          (fun lafter -> [ ([ xb "BaseException" ],
                            [ F.Assign (hit, F.Bool true); F.Assign (e, F.X (F.XCurExc, []));
                              (let sub = ref [] in let k = exc_class_text env ctx sub (F.Local e) in
                               F.If (F.Bool true, stmts_of sub @ [ F.Assign (r, call_exit [ k; F.Local e; tb_value (F.Local e) ]) ], []));
                              F.If (xp F.PTruth [ F.Local r ], [], [ raise_ (F.Local e) ]) ] @ jump lafter) ])
          (fun () -> [ F.If (F.Local hit, [], [ F.ExprStmt (call_exit [ F.None_; F.None_; F.None_ ]) ]) ])
          (fun () -> [])
      | Assign _
      | SetField _
      | SetIndex _
      | AugLocal _
      | AugField _
      | AugIndex _
      | Unpack _
      | ExprStmt _
      | Return _
      | Break
      | Continue
      | Pass
      | Raise _
      | Await _
      | SuperInit
      | BaseInit _ -> outside "a yield inside this statement"
  (* a try's body as a region of blocks, run inside an F.Try that the dispatch enters for any of
     them; leaving it (a jump out) runs the finally, suspending does not *)
  and try_region ?(extra = fun _ -> ()) ?else_comp body handlers fin orelse =
    let t = !ntry in
    incr ntry;
    let lbody = label () and lafter = label () in
    let o = orelse () in
    let has_else = o <> [] || else_comp <> None in
    let lend = if has_else then label () else lafter in
    emit (jump lbody);
    region := t :: !region;
    start lbody;
    body ();
    emit (jump lend);
    region := List.tl !region;
    let d = !hdepth in
    let hs' = List.map (fun (c, h) ->
        let h = match ctx.tb_line with
          | Some _ when !tb_watch -> let x = fresh ctx in F.Assign (x, F.X (F.XCurExc, [])) :: tb_mark (F.Local x) :: h
          | _ -> h in
        if not tc then (c, h) else
          (* caught here: what left the handlers inside gets its context, which are done *)
          let ex = fresh ctx in
          (c, (F.Assign (ex, F.X (F.XCurExc, [])) :: note_context env ctx ~over:false (F.Local ex)) @ trunc d @ h)) (handlers lafter) in
    let fin = fin () in
    Hashtbl.replace trys t (!region, hs', fin);
    extra lafter;
    if has_else then begin
      start lend;
      (match else_comp with Some f -> f () | None -> emit o);
      emit (jump lafter)
    end;
    start lafter
  and loop lx lc b =
    loops := (lx, lc) :: !loops;
    loop_depths := !hdepth :: !loop_depths;
    List.iter comp b;
    loops := List.tl !loops;
    loop_depths := List.tl !loop_depths in
  List.iter comp body;
  emit (finish None);
  start (-1);
  let n = ctx.n in
  let rec fill (st : F.stmt) : F.stmt list =
    let m = List.concat_map fill in
    if st = gen_store_mark then List.init (n - 3) (fun i -> F.ExprStmt (xp F.PSetItem [ g; int (i + 3); F.Local (i + 3) ]))
    else match (match[@warning "-4"] st with F.ExprStmt (F.X (F.XPrim F.PTuple, [ F.Str m; x ])) when m = tb_mark_text -> Some x | _ -> None) with
    | Some x -> tb_add_dyn x
    | None -> match st with
      | F.If (c, a, b) -> [ F.If (c, m a, m b) ]
      | F.While (c, b) -> [ F.While (c, m b) ]
      | F.ForRange (i, a, b, s', body) -> [ F.ForRange (i, a, b, s', m body) ]
      | F.ListLoop (x, t, k, body) -> [ F.ListLoop (x, t, k, m body) ]
      | F.Try (b, hs, o, f) -> [ F.Try (m b, List.map (fun (c, h) -> (c, m h)) hs, m o, m f) ]
      | F.Assign _
      | F.SetField _
      | F.ExprStmt _
      | F.SetIndex _
      | F.SetGlobal _
      | F.Print _
      | F.Return _
      | F.Raise _
      | F.Break
      | F.Continue
      | F.Pass -> [ st ] in
  let ids = List.sort Int.compare (Hashtbl.fold (fun k _ acc -> if k >= 0 then k :: acc else acc) blocks []) in
  (* the dispatch of a region (rg: its trys, innermost first): its own blocks, then for each
     try directly inside it the F.Try that runs that try's blocks *)
  let rec dispatch rg ~outer =
    let own = List.filter (fun k -> snd (Hashtbl.find blocks k) = rg) ids in
    let inner = Hashtbl.fold (fun t (r, _, _) acc -> if r = rg then t :: acc else acc) trys [] |> List.sort Int.compare in
    let within t = List.filter (fun k -> let r = snd (Hashtbl.find blocks k) in List.mem t r) ids in
    let rest = if outer then [ F.Return (Some (xp F.PTuple [ F.Bool false; F.None_ ])) ] else [ F.Break ] in
    let tries = List.fold_right (fun t rest ->
        let _, hs, fin = Hashtbl.find trys t in
        let ks = within t in
        [ F.If (xp F.PContains [ F.Local pc; xp F.PTuple (List.map int ks) ],
                [ F.Try ([ F.While (F.Bool true, dispatch (t :: rg) ~outer:false) ], List.map (fun (c, h) -> (c, List.concat_map fill h)) hs, [],
                         if fin = [] then [] else [ F.If (F.Local susp, [], fin) ]);
                  F.Continue ],
                rest) ]) inner rest in
    List.fold_right (fun k rest ->
        [ F.If (xp (F.PCmp F.Eq0) [ F.Local pc; int k ], List.concat_map fill (fst (Hashtbl.find blocks k)), rest) ])
      own tries in
  let in_try = List.filter (fun k -> snd (Hashtbl.find blocks k) <> []) ids in
  gen_try_states := in_try;
  let state = xp F.PGetItem [ g; int 1 ] in
  (* -2 while it runs *)
  (if not tc then [] else
     (* what throw() raises gets a context only from the frame (chain), never as an exception
        the runtime raised does: its context decided *)
     let cs = F.Global (contexts_global env) in
     [ F.If (F.And (xp (F.PCmp F.Eq0) [ mode; int 1 ], xp F.PNot [ xp F.PContains [ value; cs ] ]),
             [ F.ExprStmt (xp F.PSetItem [ cs; value; F.None_ ]) ], []) ])
  @ [ F.If (xp (F.PCmp F.Eq0) [ state; int (-2) ], [ raise_ (new_exc "ValueError" [ str "generator already executing" ]) ], []);
    F.If (xp (F.PCmp F.Eq0) [ state; int 0 ],
          [ F.ExprStmt (xp F.PExtend [ g; F.ListLit (F.TNone, List.init (max 0 (n - 3 - np)) (fun _ -> F.None_)) ]) ], []);
    (* thrown into a generator not started or finished: it ends, the exception raised *)
    F.If (F.And (xp (F.PCmp F.Eq0) [ mode; int 1 ], F.Or (xp (F.PCmp F.Eq0) [ state; int 0 ], xp (F.PCmp F.Eq0) [ state; int (-1) ])),
          [ F.ExprStmt (xp F.PSetItem [ g; int 1; int (-1) ]); raise_ value ], []) ]
  @ List.init (n - 3) (fun i -> F.Assign (i + 3, xp F.PGetItem [ g; int (i + 3) ]))
  @ [ F.If (xp (F.PCmp F.Eq0) [ state; int (-1) ], [ F.Return (Some (xp F.PTuple [ F.Bool false; F.None_ ])) ], []) ]
  @ (if not tc then [] else
       [ F.If (xp (F.PCmp F.Eq0) [ state; int 0 ], [ F.Assign (gh, F.ListLit (F.TNone, [])) ], []);
         F.Assign (base, xp F.PLen [ hst ]);
         F.ExprStmt (xp F.PExtend [ hst; F.Local gh ]) ])
  @ [ F.Assign (pc, state);
      F.Assign (susp, F.Bool false);
      F.ExprStmt (xp F.PSetItem [ g; int 1; int (-2) ]);
      (let ex = fresh ctx in
       let rt = fresh ctx in
       let run = [ F.While (F.Bool true, dispatch [] ~outer:true) ] in
       let run = match ctx.tb_line with
         | Some _ when !tb_watch -> let x = fresh ctx in [ F.Try (run, [ ([ xb "BaseException" ], [ F.Assign (x, F.X (F.XCurExc, [])) ] @ tb_add_dyn (F.Local x) @ [ raise_ (F.Local x) ]) ], [], []) ]
         | _ -> run in
       F.Try ([ F.Try (run,
                       (* PEP 479: a StopIteration leaving the body is a RuntimeError, with it
                          as its cause and context *)
                       [ ([ xb "StopIteration" ],
                          [ F.Assign (ex, F.X (F.XCurExc, []));
                            F.ExprStmt (xp F.PSetItem [ g; int 1; int (-1) ]);
                            F.Assign (rt, new_exc "RuntimeError" [ str "generator raised StopIteration" ]);
                            F.ExprStmt (xp F.PSetItem [ F.Global (causes_global env); F.Local rt; F.Local ex ]) ]
                          @ (if tc then [ F.ExprStmt (xp F.PSetItem [ F.Global (contexts_global env); F.Local rt; F.Local ex ]) ] else [])
                          @ [ raise_ (F.Local rt) ]);
                         ([ xb "BaseException" ],
                          (F.Assign (ex, F.X (F.XCurExc, [])) :: (if tc then note_context env ctx ~over:false (F.Local ex) else []))
                          @ [ F.ExprStmt (xp F.PSetItem [ g; int 1; int (-1) ]); raise_ (F.Local ex) ]) ], [], []) ],
              [], [], if tc then [ F.ExprStmt (xp F.PDelSlice [ hst; F.Local base; F.None_; F.None_ ]) ] else [])) ]
