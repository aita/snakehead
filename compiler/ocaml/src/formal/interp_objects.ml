(* SPDX-License-Identifier: MIT *)
(* The HIR for the interpreter (Interp): equality, hashes and order of objects, by the methods that the program gives
   their classes, and the dicts and sets whose keys are such. *)

(* Every match here is exhaustive with no catch-all over a variant (warnings 4 and 8 are
   errors): a constructor added to the HIR stops the build until this file decides about it.
   A match marked [@warning "-4"] keeps only wildcards inside constructor arguments (any value
   there). *)
[@@@warning "@4@8@11@12"]

open Hir
open Interp_tables
open Interp_func
module F = Formal_hir

let bk_name (b : builtin) =
  match b.bk with
      | Runtime -> (match b.info.bcall with CFunc f -> f | CMethod m -> "method " ^ m | CForm -> "form")
      | GenOp s -> "generator " ^ s | IterOp s -> "iterator " ^ s | Reflect (s, _) -> "reflect " ^ s
      | RangeLast -> "RangeLast" | FrozenSetOf -> "frozenset" | PowMod -> "pow(a, b, m)" | Hash _ -> "hash"
      | JobSubmit | JobOp _ | ExecutorNew -> "a job" | EnumName | EnumValue | EnumOf _ | EnumNamed _ | EnumAll _ -> "an enum's"
      | StoreFixed _ | WrapFixed _ -> "a fixed-width type's" | RandomRandom | RandomSeed -> "random"
      | ClassObject _ -> "a class as a receiver" | ThirdPartyNotices -> "notices" | DictView v -> "dict view " ^ v | Sorted -> "sorted" | AnyIs _ -> "AnyIs"
      | Dyn _ | DynTo _ -> "dynamic code" | Narrow _ -> "narrow" | (Print _ | Len | ParseInt | ParseIntBase | FloatToInt | Abs | Append | Contains _ | DictLit | DictMerge | SetLit | DictSet | DelItem | StrOf | ReprOf | Ord | Chr | ParseFloat | StrSlice | AssertFail | Round | RoundDigits _ | DivMod _ | AnyBox | AnyGet _) -> "(other)"

(* Whether a function may add to a list (directly or through the functions it calls): a key that
   does so during list.sort is outside the translation, as CPython tells such a change from the
   list's allocation, even where the list is empty again after it. *)
let rec may_grow_lists ?(depth = 3) (f : func) =
  depth > 0
  && List.exists (fun (x : expr) ->
         exists_expr (fun (y : expr) ->
             match[@warning "-4"] y.e with
             | Call (Builtin { info = { bcall = CMethod ("append" | "insert" | "extend" | "push_back"); _ }; _ }, _, _) -> true
             | Call ((Func g | Generic (g, _)), _, _) -> g != f && may_grow_lists ~depth:(depth - 1) g
             | Call (Method _, _, _) | Call (Super _, _, _) -> true
             | Closure g -> g != f && may_grow_lists ~depth:(depth - 1) g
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
             | Bytes _ | BigInt _ -> false) x) (block_exprs f.body)

(* hash(x) of a key: a user __hash__'s result as CPython's slot keeps it (the int itself where
   it fits a Py_ssize_t, -1 as -2, else its hash); a dataclass's generated one, the hash of its
   hashed fields as a tuple *)
let own_meth (k : cls) n = List.exists (fun (m : meth) -> m.mname = n && m.mast.body <> []) k.methods

(* v == w (v != w with ne) of two values that may be objects with a user __eq__, as CPython's
   do_richcompare: where w's class is a strict subclass of v's, w's method first (reflected);
   else v's, and where v's is object's (it answers NotImplemented but for the same object, as
   None's does) w's. A dataclass's generated __eq__ answers NotImplemented for another class:
   not modelled where that class may have an __eq__ of its own. *)
let rich_eq env ctx pre ~ne (ta : ty) (tb : ty) (v : F.expr) (w : F.expr) : F.expr =
  let name = if ne then "__ne__" else "__eq__" in
  let classes t = match t with TClass c | TOptional (TClass c) -> subtree (canon c) | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> [] in
  let ca = classes ta and cb = classes tb in
  let mro_has k n = List.exists (fun (m : cls) -> own_meth m n) (user_mro k) in
  let data_eq k = List.exists (fun (m : cls) -> (m.dataclass && m.deq) || is_typeddict m) (user_mro k) in
  let has_eq k = mro_has k "__eq__" || data_eq k in
  let default k = not (has_eq k || (ne && mro_has k "__ne__")) in
  let strict_subs k = List.filter (fun s -> s != k && List.memq k (user_mro s)) in
  (* a generated __eq__ (NotImplemented for another class) meeting a class with an __eq__ of
     its own that is not a strict subclass (where the reflected one runs first): not modelled,
     stuck where it runs *)
  if List.exists (fun k ->
      data_eq k && not (mro_has k "__eq__")
      && List.exists (fun j -> j != k && mro_has j "__eq__" && not (List.memq k (user_mro j))) (ca @ cb)) (ca @ cb)
  then push pre (F.ExprStmt (F.Neg (F.Bool true)));
  let v = spill ctx pre v and w = spill ctx pre w in
  let isinst ks x = match ks with [] -> F.Bool false | _ -> xp (F.PIsInst (List.map (cls_index env) ks)) [ x ] in
  let exactly k x = match strict_subs k (subtree k) with [] -> isinst [ k ] x | subs -> F.And (isinst [ k ] x, xp F.PNot [ isinst subs x ]) in
  let swap = List.fold_left (fun acc k -> match strict_subs k cb with
      | [] -> acc
      | subs -> F.Or (acc, F.And (exactly k v, isinst subs w))) (F.Bool false) ca in
  let call x y = xp F.PTruth [ F.X (F.XInvoke (mname env name), [ x; y ]) ] in
  let same = xp F.PIs [ v; w ] in
  let dflt = if ca = [] then F.Bool true else F.Or (xp F.PIs [ v; F.None_ ], isinst (List.filter default ca) v) in
  let w_obj = match cb with [] -> F.Bool false | _ -> xp F.PNot [ xp F.PIs [ w; F.None_ ] ] in
  let identity = if ne then xp F.PNot [ same ] else same in
  if List.exists Semantic.Dunders.eq_may_decline (ca @ cb) then begin
    (* one operand's method, the other's where it declines, then identity *)
    let swap = spill ctx pre swap in
    let first = spill ctx pre (F.IfExp (swap, w, v)) in
    let second = spill ctx pre (F.IfExp (swap, v, w)) in
    let plain = List.filter default (ca @ cb) in
    let r = fresh ctx in
    let ask x y = F.If (F.Or (xp F.PIs [ x; F.None_ ], isinst plain x), [], [ F.Assign (r, F.X (F.XInvoke (mname env name), [ x; y ])) ]) in
    push pre (F.Assign (r, declined));
    push pre (ask first second);
    push pre (F.If (has_declined (F.Local r), [ ask second first ], []));
    push pre (F.If (has_declined (F.Local r), [ F.Assign (r, identity) ], []));
    spill ctx pre (xp F.PTruth [ F.Local r ])
  end
  else
  spill ctx pre
    (F.IfExp (swap, call w v,
              F.IfExp (dflt, F.IfExp (same, F.Bool (not ne), F.IfExp (w_obj, call w v, identity)), call v w)))

(* The key type of a dict or set whose keys have a user __eq__ *)
let ukey (t : ty) = match t with TDict (k, _) | TSet k | TFrozenSet k when user_eq k -> Some k | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> None

let user_hash_cls (c : cls) =
  let c = canon c in
  let all = user_mro c @ subtree c in
  (* a class with its own __eq__ and no __hash__ of its own has none (CPython sets it to None) *)
  if List.exists (fun k -> own_meth k "__eq__" && not (own_meth k "__hash__")) all then None
  else if List.exists (fun k -> own_meth k "__hash__") (user_mro c)
       && not (List.exists (fun (k : cls) -> k.dataclass && k.dhash) all) then Some `User
  else match List.find_opt (fun (k : cls) -> k.dataclass) (user_mro c) with
    | Some d when d.dhash && (match subtree c with [ k ] -> k == c | _ -> false) && not (List.exists (fun k -> own_meth k "__hash__") (user_mro c)) -> Some (`Data d)
    | _ -> None

(* A value whose hash is the hash of the value (CPython's tuple hash uses its items' hashes) *)
let rec hash_proxy env ctx pre (t : ty) (v : F.expr) : F.expr =
  match t with
  | TInt | TBool | TStr | TFloat | TNone | TBytes -> v
  | TOptional t' -> let v = spill ctx pre v in F.IfExp (xp F.PIs [ v; F.None_ ], F.None_, hash_proxy env ctx pre t' v)
  | TTuple ts -> let v = spill ctx pre v in xp F.PTuple (List.mapi (fun i t -> hash_proxy env ctx pre t (xp F.PGetItem [ v; int i ])) ts)
  | TEnum e when e.ekind = EPlain -> F.Field (v, enum_index env e, 0)   (* Enum's hash: its name's *)
  | TEnum e when e.ekind = EIntEnum || e.ekind = EStrEnum -> F.Field (v, enum_index env e, 1)   (* int's or str's *)
  | TClass c -> (
    let c = canon c in
    match user_hash_cls c with
    | Some (`Data d) ->
      let v = spill ctx pre v in
      let hashed = List.filter (fun (f : field) -> List.exists (fun (g : field) -> g.fname = f.fname && hash_field g) d.dfields) (layout c) in
      if List.exists (fun f -> may_be_unset c f) hashed then outside "a hash of a dataclass whose field may be unset";
      xp F.PTuple (List.map (fun (f : field) -> hash_proxy env ctx pre f.fty (F.Field (v, cls_index env c, field_index c f))) hashed)
    | Some `User ->
      (* its hash as an int whose own hash it is *)
      let h = spill ctx pre (F.X (F.XInvoke (mname env "__hash__"), [ v ])) in
      let p = F.Int (Z.pred (Z.shift_left Z.one 61)) in
      push pre (F.If (F.And (F.And (xp (F.PCmp F.Lt0) [ xp F.PNeg [ p ]; h ], xp (F.PCmp F.Lt0) [ h; p ]), xp (F.PCmp F.NotEq) [ h; int (-1) ]),
                      [], [ F.ExprStmt (F.Neg (F.Bool true)) ]));
      h
    | None -> outside "a hash of a %s" (ty_name t))
  | TByteArray
  | TArray _
  | TList _
  | TTupleOf _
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
  | TLiteral _ | TMaybe _ -> outside "a hash of a %s" (ty_name t)

let user_hash env ctx pre (k : ty) (x : F.expr) : F.expr =
  match k with
  | TClass c when (match user_hash_cls c with Some `User -> true | _ -> false) ->
    let r = spill ctx pre (F.X (F.XInvoke (mname env "__hash__"), [ x ])) in
    let fits = F.And (xp (F.PCmp F.GtE) [ r; F.Int (Z.neg (Z.shift_left Z.one 63)) ], xp (F.PCmp F.Lt0) [ r; F.Int (Z.shift_left Z.one 63) ]) in
    spill ctx pre (F.IfExp (fits, F.IfExp (xp (F.PCmp F.Eq0) [ r; int (-1) ], int (-2), r), xp F.PHash [ r ]))
  | TClass _ -> spill ctx pre (xp F.PHash [ hash_proxy env ctx pre k x ])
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
  | TLiteral _ | TMaybe _ -> outside "a hash of a %s with a user __eq__" (ty_name k)

(* CPython's lookup of x (its hash hx) in a dict or set whose keys have a user __eq__: the keys
   met in the order they went in (with no key taken out, the order CPython's probes meet the
   keys of one hash in), each with the same hash compared: the same object, else the stored
   key's == (stored == x). Gives (found, the stored key). *)
let user_lookup env ctx pre ~is_set (kt : ty) (c : F.expr) (tab : F.expr) (hx : F.expr) (x : F.expr) =
  let stuck = F.ExprStmt (F.Neg (F.Bool true)) in
  let found = fresh ctx and fk = fresh ctx and l = fresh ctx and it = fresh ctx and k = fresh ctx and cnt = fresh ctx and n0 = fresh ctx in
  push pre (F.Assign (found, F.Bool false));
  push pre (F.Assign (fk, F.None_));
  push pre (F.Assign (cnt, int 0));
  push pre (F.Assign (l, xp F.PListOf [ if is_set then c else xp F.PKeys [ c ] ]));
  push pre (F.Assign (k, int 0));
  let ith = F.Local it in
  let hit = [ F.Assign (found, F.Bool true); F.Assign (fk, ith); F.Break ] in
  let eq_pre, eq_e = let sub = ref [] in let e = rich_eq env ctx sub ~ne:false kt kt ith x in (stmts_of sub, e) in
  push pre (F.ListLoop (it, l, k,
    [ F.If (xp F.PContains [ ith; tab ], [], [ stuck ]);
      F.If (xp F.PIs [ ith; x ], (F.If (xp (F.PCmp F.NotEq) [ xp F.PGetItem [ tab; ith ]; hx ], [ stuck ], []) :: hit), []);
      F.If (xp (F.PCmp F.Eq0) [ xp F.PGetItem [ tab; ith ]; hx ],
            [ F.Assign (cnt, xp (F.PBin F.Add) [ F.Local cnt; int 1 ]);
              (* a set's probes run linearly for nine slots, then jump: past that its order is the table's *)
              F.If (F.And (F.Bool is_set, xp (F.PCmp F.Gt0) [ F.Local cnt; int 8 ]), [ stuck ], []);
              F.Assign (n0, xp F.PLen [ c ]) ]
            @ eq_pre @ [
              F.If (eq_e,
                    [ F.If (xp (F.PCmp F.NotEq) [ xp F.PLen [ c ]; F.Local n0 ], [ stuck ], []) ] @ hit,
                    (* an __eq__ that changed the container: CPython starts the lookup again *)
                    [ F.If (xp (F.PCmp F.NotEq) [ xp F.PLen [ c ]; F.Local n0 ], [ stuck ], []) ]) ], []) ]));
  (F.Local found, F.Local fk)

(* The container's table of hashes (made for an empty one; stuck where there is none) *)
let user_tab env ctx pre (c : F.expr) : F.expr =
  let stuck = F.ExprStmt (F.Neg (F.Bool true)) in
  let g = F.Global (htab_global env) in
  let cid = spill ctx pre (xp F.PId [ c ]) in
  push pre (F.If (xp F.PContains [ cid; g ], [],
                  [ F.If (xp (F.PCmp F.Eq0) [ xp F.PLen [ c ]; int 0 ], [ F.ExprStmt (xp F.PSetItem [ g; cid; xp F.PDict [] ]) ], [ stuck ]) ]));
  let tab = spill ctx pre (xp F.PGetItem [ g; cid ]) in
  push pre (F.If (xp F.PIs [ tab; F.None_ ], [ stuck ], []));
  tab

(* An operation on a dict or set whose keys have a user __eq__ (key type kt): None where it is
   not one of these *)
let user_keyed env ctx pre (kt : ty) ~is_set (op : string) (c : F.expr) (rest : F.expr list) : F.expr option =
  let stuck = F.ExprStmt (F.Neg (F.Bool true)) in
  let c = spill ctx pre c in
  let start x =
    let x = spill ctx pre x in
    let hx = user_hash env ctx pre kt x in
    let tab = user_tab env ctx pre c in
    let found, fk = user_lookup env ctx pre ~is_set kt c tab hx x in
    (x, hx, tab, found, fk) in
  (* a key that the stored ones do not equal but the interpreter's own == would: not modelled *)
  let fresh_key x = F.If (xp F.PContains [ x; c ], [ stuck ], []) in
  let poison () = push pre (F.ExprStmt (xp F.PSetItem [ F.Global (htab_global env); xp F.PId [ c ]; F.None_ ])) in
  let insert tab x hx store = [ fresh_key x; store; F.ExprStmt (xp F.PSetItem [ tab; x; hx ]) ] in
  match op, rest with
  | "contains", [ x ] -> let _, _, _, found, _ = start x in Some found
  | "getitem", [ x ] ->
    let x, _, _, found, fk = start x in
    push pre (F.If (found, [], [ fresh_key x ]));
    Some (F.IfExp (found, xp F.PGetItem [ c; fk ], xp F.PGetItem [ c; x ]))
  | "get", [ x; dflt ] ->
    let dflt = spill ctx pre dflt in
    let x, _, _, found, fk = start x in
    push pre (F.If (found, [], [ fresh_key x ]));
    Some (F.IfExp (found, xp F.PGetItem [ c; fk ], dflt))
  | "setitem", [ x; v ] ->
    let v = spill ctx pre v in
    let x, hx, tab, found, fk = start x in
    push pre (F.If (found, [ F.ExprStmt (xp F.PSetItem [ c; fk; v ]) ], insert tab x hx (F.ExprStmt (xp F.PSetItem [ c; x; v ]))));
    Some F.None_
  | "setdefault", [ x; v ] ->
    let v = spill ctx pre v in
    let x, hx, tab, found, fk = start x in
    push pre (F.If (found, [], insert tab x hx (F.ExprStmt (xp F.PSetItem [ c; x; v ])) @ [ F.Assign ((match fk with F.Local i -> i | (F.Int _ | F.Bool _ | F.None_ | F.Arith _ | F.Neg _ | F.Not _ | F.Compare _ | F.And _ | F.Or _ | F.IfExp _ | F.Call _ | F.Field _ | F.IsNone _ | F.NotNone _ | F.Str _ | F.Concat _ | F.StrCompare _ | F.Len _ | F.Format _ | F.ListLit _ | F.Index _ | F.Append _ | F.Global _ | F.X _) -> assert false), x) ]));
    Some (xp F.PGetItem [ c; fk ])
  | "add", [ x ] ->
    let x, hx, tab, found, _ = start x in
    push pre (F.If (found, [], insert tab x hx (F.ExprStmt (xp F.PAdd [ c; x ]))));
    Some F.None_
  | ("delitem" | "pop" | "remove" | "discard"), x :: dflt ->
    let dflt = List.map (spill ctx pre) dflt in
    let x, _, _, found, fk = start x in
    let r = fresh ctx in
    let take = match op with
      | "delitem" -> F.ExprStmt (xp F.PDelItem [ c; fk ])
      | "pop" -> F.Assign (r, xp F.PDPop [ c; fk ])
      | _ -> F.ExprStmt (xp F.PDiscard [ c; fk ]) in
    let miss = match op, dflt with
      | "pop", [ d ] -> F.Assign (r, d)
      | "discard", _ -> F.Pass
      | "pop", _ -> F.Assign (r, xp F.PDPop [ c; x ])   (* its KeyError *)
      | "remove", _ -> F.ExprStmt (xp F.PSRemove [ c; x ])
      | _, _ -> F.ExprStmt (xp F.PDelItem [ c; x ]) in
    push pre (F.Assign (r, F.None_));
    push pre (F.If (found, [ take; F.ExprStmt (xp F.PSetItem [ F.Global (htab_global env); xp F.PId [ c ]; F.None_ ]) ],
                    [ fresh_key x; miss ]));
    ignore poison;
    Some (F.Local r)
  | "clear", [] ->
    push pre (F.ExprStmt (xp F.PClear [ c ]));
    push pre (F.ExprStmt (xp F.PSetItem [ F.Global (htab_global env); xp F.PId [ c ]; xp F.PDict [] ]));
    Some F.None_
  | _, _ -> None

(* x in a list, list.index(x), list.count(x) where == is a user's: CPython's item == x for each
   item (identity first), the item on the left. *)
let user_search env ctx pre kind (cty : ty) (c : F.expr) (x : F.expr) =
  match (kind, ukey cty) with
  | `Contains, None when (match cty with TDict (k, _) -> not (user_eq k) | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false) -> xp F.PContains [ x; c ]
  | `Contains, Some kt ->
    (match user_keyed env ctx pre kt ~is_set:(match cty with TDict _ -> false | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> true) "contains" c [ x ] with
     | Some r -> r
     | None -> assert false)
  | _, _ ->
  (match cty with
   | TList (TClass _ | TOptional (TClass _)) -> ()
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
   | TLiteral _ | TMaybe _ -> outside "a search of values with a user __eq__ in a %s" (ty_name cty));
  let c = spill ctx pre c and x = spill ctx pre x in
  let r = fresh ctx and it = fresh ctx and k = fresh ctx and n = fresh ctx in
  push pre (F.Assign (r, match kind with `Contains -> F.Bool false | `Index | `Remove -> int (-1) | `Count -> int 0));
  push pre (F.Assign (n, int 0));
  push pre (F.Assign (k, int 0));
  (* the item == x: None's == answers NotImplemented, so x's own is called (reflected) *)
  let elt = match cty with TList t -> t | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> TNone in
  let hit_pre = ref [] in
  let hit_e = rich_eq env ctx hit_pre ~ne:false elt elt (F.Local it) x in
  let on_hit = match kind with
    | `Contains -> [ F.Assign (r, F.Bool true); F.Break ]
    | `Index | `Remove -> [ F.Assign (r, F.Local n); F.Break ]
    | `Count -> [ F.Assign (r, xp (F.PBin F.Add) [ F.Local r; int 1 ]) ] in
  let cl = fresh ctx in
  push pre (F.Assign (cl, c));
  push pre (F.ListLoop (it, cl, k, [ F.If (xp F.PIs [ F.Local it; x ], on_hit, stmts_of hit_pre @ [ F.If (hit_e, on_hit, []) ]);
                                     F.Assign (n, xp (F.PBin F.Add) [ F.Local n; int 1 ]) ]));
  (match kind with
   | `Index -> push pre (F.If (xp (F.PCmp F.Eq0) [ F.Local r; int (-1) ],
                               [ raise_ (new_exc "ValueError" [ str "list.index(x): x not in list" ]) ], []))
   | `Remove -> push pre (F.If (xp (F.PCmp F.Eq0) [ F.Local r; int (-1) ],
                                [ raise_ (new_exc "ValueError" [ str "list.remove(x): x not in list" ]) ], []))
   | _ -> ());
  F.Local r

(* Two items of a container are the same nan or equal, as `in` asks it *)
let same_item (a : F.expr) (b : F.expr) : F.expr = xp F.PContains [ a; xp F.PTuple [ b ] ]

(* == of two values of type t that may hold objects with a user __eq__, as CPython's
   containers compare their items (PyObject_RichCompareBool: the same object is equal, else
   ==): lists by length first, tuples item by item, dicts by each key's value *)
let rec deep_eq env ctx pre (t : ty) (a : F.expr) (b : F.expr) : F.expr =
  let a = spill ctx pre a and b = spill ctx pre b in
  let r = fresh ctx in
  let eqs t x y = let sub = ref [] in let e = deep_eq env ctx sub t x y in (List.rev !sub, e) in
  (match t with
   (* (an item: a nan is the same as a nan, as `in` takes it) *)
   | _ when not (user_eq t) -> push pre (F.Assign (r, same_item a b))
   | TClass _ | TOptional (TClass _) ->
     (* the same object; None against an object: the object's __eq__ with None *)
     let sub = ref [] in
     let e = rich_eq env ctx sub ~ne:false t t a b in
     push pre (F.If (xp F.PIs [ a; b ], [ F.Assign (r, F.Bool true) ], stmts_of sub @ [ F.Assign (r, e) ]))
   | TOptional t' ->
     let st, e = eqs t' a b in
     push pre (F.If (xp F.PIs [ a; b ], [ F.Assign (r, F.Bool true) ],
                     [ F.If (F.Or (xp F.PIs [ a; F.None_ ], xp F.PIs [ b; F.None_ ]), [ F.Assign (r, F.Bool false) ], st @ [ F.Assign (r, e) ]) ]))
   | TList t' | TTupleOf t' ->
     let is_list = match t with TList _ -> true | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false in
     let i = fresh ctx in
     let st, e = eqs t' (xp F.PGetItem [ a; F.Local i ]) (xp F.PGetItem [ b; F.Local i ]) in
     let n = xp F.PLen [ a ] and m = xp F.PLen [ b ] in
     let lt x y = xp (F.PCmp F.Lt0) [ x; y ] in
     (* the first unequal item (within both, as they are now); then the lengths *)
     let loop = [ F.Assign (r, F.Bool true); F.Assign (i, int 0);
                  F.While (F.And (lt (F.Local i) n, lt (F.Local i) m),
                           st @ [ F.If (e, [ F.Assign (i, xp (F.PBin F.Add) [ F.Local i; int 1 ]) ], [ F.Assign (r, F.Bool false); F.Break ]) ]);
                  F.If (F.Local r, [ F.Assign (r, xp (F.PCmp F.Eq0) [ n; m ]) ], []) ] in
     if is_list then push pre (F.If (xp (F.PCmp F.NotEq) [ n; m ], [ F.Assign (r, F.Bool false) ], loop))
     else List.iter (push pre) loop
   | TTuple ts ->
     push pre (F.Assign (r, F.Bool true));
     let rec go i = function
       | [] -> []
       | t' :: rest ->
         let st, e = eqs t' (xp F.PGetItem [ a; int i ]) (xp F.PGetItem [ b; int i ]) in
         st @ [ F.If (e, go (i + 1) rest, [ F.Assign (r, F.Bool false) ]) ] in
     List.iter (push pre) (go 0 ts)
   | TDict (k, v) when not (user_eq k) ->
     let l = fresh ctx and it = fresh ctx and kk = fresh ctx in
     let st, e = eqs v (xp F.PGetItem [ a; F.Local it ]) (xp F.PGetItem [ b; F.Local it ]) in
     push pre (F.Assign (r, xp (F.PCmp F.Eq0) [ xp F.PLen [ a ]; xp F.PLen [ b ] ]));
     push pre (F.If (F.Local r,
                     [ F.Assign (l, xp F.PListOf [ xp F.PKeys [ a ] ]); F.Assign (kk, int 0);
                       F.ListLoop (it, l, kk,
                                   [ F.If (xp F.PContains [ F.Local it; b ], st @ [ F.If (e, [], [ F.Assign (r, F.Bool false); F.Break ]) ],
                                           [ F.Assign (r, F.Bool false); F.Break ]) ]) ], []))
   | TInt
   | TFloat
   | TBool
   | TStr
   | TBytes
   | TByteArray
   | TArray _
   | TNone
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
     (* not modelled: stuck where it runs (a generated __eq__ is written out whether it runs or not) *)
     push pre (F.ExprStmt (F.Neg (F.Bool true))); push pre (F.Assign (r, F.Bool false)));
  F.Local r

(* s.find(t, start, end) and its kin: t in s[start:end], at its index in s; -1 (or index's
   ValueError) where it is not, or where start is past end or past the str. *)
let str_find ctx pre ~rev ~must s t range =
  let s = spill ctx pre s and t = spill ctx pre t in
  let n = spill ctx pre (xp F.PLen [ s ]) in
  let lt a b = xp (F.PCmp F.Lt0) [ a; b ] and add a b = xp (F.PBin F.Add) [ a; b ] in
  let norm v ~dflt =
    match v with
    | None -> dflt
    | Some v ->
      let v = spill ctx pre v in
      spill ctx pre (F.IfExp (xp F.PIs [ v; F.None_ ], dflt,
                              F.IfExp (lt v (int 0), F.IfExp (lt (add n v) (int 0), int 0, add n v),
                                       F.IfExp (lt n v, n, v)))) in
  let start_raw = match range with a :: _ -> Some a | [] -> None in
  let st = match start_raw with
    | None -> int 0
    | Some a ->
      let a = spill ctx pre a in
      (* past the end stays past it: start > len gives -1 *)
      spill ctx pre (F.IfExp (xp F.PIs [ a; F.None_ ], int 0,
                              F.IfExp (lt a (int 0), F.IfExp (lt (add n a) (int 0), int 0, add n a), a))) in
  let en = norm (match range with [ _; b ] -> Some b | _ -> None) ~dflt:n in
  let sub = xp F.PSlice [ s; st; en; F.None_ ] in
  let r = fresh ctx in
  push pre (F.Assign (r, F.IfExp (F.Or (lt n st, lt en st), int (-1),
                                  xp F.PFind [ sub; t; F.Bool rev ])));
  push pre (F.If (lt (F.Local r) (int 0), (if must then [ raise_ (new_exc "ValueError" [ str "substring not found" ]) ] else []),
                  [ F.Assign (r, add (F.Local r) st) ]));
  F.Local r

(* g.close(): GeneratorExit thrown in, the generator may not yield again *)
let gen_close ctx (g : F.expr) =
  let r = fresh ctx in
  [ F.Try ([ F.Assign (r, resume_mode g (int 1) (new_exc "GeneratorExit" []));
             F.If (xp F.PGetItem [ F.Local r; int 0 ],
                   [ raise_ (new_exc "RuntimeError" [ str "generator ignored GeneratorExit" ]) ], []) ],
           [ ([ xb "GeneratorExit"; xb "StopIteration" ], []) ], [], []) ]

let keyed env ctx pre key xs =
  (* the keys of a sort, max or min: key(x) of each x, in a new list *)
  let xs = spill ctx pre xs and key = spill ctx pre key in
  let ks = fresh ctx and it = fresh ctx and k = fresh ctx and tmp = fresh ctx in
  push pre (F.Assign (ks, F.ListLit (F.TNone, [])));
  push pre (F.Assign (tmp, xp F.PListOf [ xs ]));
  push pre (F.Assign (k, int 0));
  push pre (F.ListLoop (it, tmp, k, [ F.ExprStmt (xp F.PAppend [ F.Local ks; F.X (F.XCallV, [ key; F.Local it ]) ]) ]));
  (F.Local ks, xs)

(* type(a) of the value v: by its own class, the deepest first, for an object; by the value's
   type name for a built-in one *)
let type_text env ctx pre (a : expr) (v : F.expr) : F.expr =
  let stuck = F.ExprStmt (F.Neg (F.Bool true)) in
  let by_class (c0 : cls) =
    let rec below (k : cls) = canon k :: List.concat_map below (canon k).subclasses in
    let ks = List.filter (fun k -> try ignore (cls_index env k); true with Outside _ -> false) (below c0) in
    let ks = List.stable_sort (fun a b -> Int.compare (List.length (user_mro b)) (List.length (user_mro a))) ks in
    let r = fresh ctx in
    push pre (F.Assign (r, F.None_));
    push pre (List.fold_right (fun k rest -> F.If (class_test env k v, [ F.Assign (r, str (class_text k)) ], [ rest ]))
                ks (F.If (xp (F.PTypeIs 4) [ v ], [ F.Assign (r, str (builtin_text "NoneType")) ], [ stuck ])));
    F.Local r in
  match a.ty with
  | TClass c when is_exc_class c -> outside "type() of an exception as a value"
  | TClass c when (match c.ckind with CKTypedDict _ -> false | CKPlain | CKNamedTuple | CKProtocol | CKErased _ -> true) -> by_class (canon c)
  | TOptional (TClass c) when (match c.ckind with CKTypedDict _ -> false | CKPlain | CKNamedTuple | CKProtocol | CKErased _ -> true) -> by_class (canon c)
  | TEnum e -> str (enum_text e)
  | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TDict _ | TSet _ | TFrozenSet _ | TTuple _
  | TTupleOf _ | TLiteral _ | TClass _ | TOptional (TInt | TFloat | TBool | TStr) ->
    F.Format [ str "<class '"; xp F.PTypeName [ v ]; str "'>" ]
  | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _ | TExcType | TTraceback | TFixed _
  | TFunc _ | TVar _ | TUnion _ | TMaybe _ | TAny | TType _ -> outside "type() of a %s" (ty_name a.ty)

(* A tag's type as a key: a constant's type exactly (type(x) is t) *)
let tag_key env (t : ty) =
  match t with
  | TInt -> "int" | TFloat -> "float" | TBool -> "bool" | TStr -> "str" | TNone -> "None"
  | TEnum e -> Printf.sprintf "enum %d" (enum_index env e)
  | TClass c -> Printf.sprintf "class %d" (cls_index env (canon c))
  | TBytes | TByteArray | TArray _ | TList _ | TTuple _ | TTupleOf _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor
  | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny
  | TType _ | TLiteral _ | TMaybe _ -> outside "a tag of type %s" (ty_name t)
