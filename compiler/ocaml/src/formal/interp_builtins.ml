(* SPDX-License-Identifier: MIT AND PSF-2.0 *)
(* The HIR for the interpreter (Interp): the calls of built-in functions and methods. *)

(* Every match here is exhaustive with no catch-all over a variant (warnings 4 and 8 are
   errors): a constructor added to the HIR stops the build until this file decides about it.
   A match marked [@warning "-4"] keeps only wildcards inside constructor arguments (any value
   there). *)
[@@@warning "@4@8@11@12"]

open Hir
open Interp_tables
open Interp_func
open Interp_random
open Interp_objects
open Interp_runtime
module F = Formal_hir

let builtin env ctx pre (x : expr) (b : builtin) args order =
  (* a generator object is a list underneath: a built-in other than these would take it as one *)
  (match b.bk with
   | GenOp _ | IterOp ("iter" | "borrow" | "map" | "zip" | "enumerate" | "filter" | "filter_true") -> ()
   (* stored, not looked at: an element appended, a dict's value *)
   | Append when not (is_gen (List.hd args).ty) -> ()
   | DictSet when (match args with [ d; k; _ ] -> not (is_gen d.ty || is_gen k.ty) | _ -> false) -> ()
   | DictLit when List.for_all (fun (a : expr) -> not (is_gen a.ty)) (List.filteri (fun i _ -> i mod 2 = 0) args) -> ()
   | _ when List.exists (fun (a : expr) -> is_gen a.ty) args -> outside "a built-in of a generator value (%s)" (bk_name b)
   | Print _
   | Len
   | ParseInt
   | ParseIntBase
   | FloatToInt
   | Abs
   | RandomRandom
   | RandomSeed
   | ThirdPartyNotices
   | Append
   | DictView _
   | Contains _
   | DictLit
   | DictMerge
   | SetLit
   | DictSet
   | DelItem
   | Sorted
   | StrOf
   | ReprOf
   | Ord
   | Chr
   | ParseFloat
   | StrSlice
   | EnumName
   | EnumValue
   | EnumOf _
   | EnumNamed _
   | EnumAll _
   | Runtime
   | AssertFail
   | StoreFixed _
   | WrapFixed _
   | Round
   | RoundDigits _
   | DivMod _
   | PowMod
   | Hash _
   | IterOp _
   | FrozenSetOf
   | RangeLast
   | AnyBox
   | AnyIs _
   | AnyGet _
   | Narrow _
   | JobSubmit
   | JobOp _
   | ExecutorNew
   | ClassObject _
   | Reflect _ | Dyn _ | DynTo _ -> ());
  (* a dict or set whose keys have a user __eq__: only what user_keyed models, and what does not
     compare its keys *)
  (let keyed = List.exists (fun (a : expr) -> ukey a.ty <> None) args || ukey x.ty <> None in
   let plain = ukey x.ty = None in
   let ok = match b.bk with
     | Len | Print _ | StrOf | ReprOf | DictView _ | Sorted | IterOp _ | GenOp _ -> plain
     | Contains _ | DictLit | SetLit | DictSet | DelItem -> true
     | Runtime -> (match b.info.bcall with
         | CMethod m -> List.mem m [ "get"; "get_or_none"; "setdefault"; "pop"; "add"; "discard"; "remove"; "contains"; "clear"; "copy";
                                     "keys_view"; "values_view"; "items_view"; "mapping" ]
         | CFunc f -> plain && List.mem f [ "snakehead::iter_view"; "snakehead::reversed_view"; "snakehead::py_contains" ]
         | CForm -> false)
     | ParseInt
     | ParseIntBase
     | FloatToInt
     | Abs
     | RandomRandom
     | RandomSeed
     | ThirdPartyNotices
     | Append
     | DictMerge
     | Ord
     | Chr
     | ParseFloat
     | StrSlice
     | EnumName
     | EnumValue
     | EnumOf _
     | EnumNamed _
     | EnumAll _
     | AssertFail
     | StoreFixed _
     | WrapFixed _
     | Round
     | RoundDigits _
     | DivMod _
     | PowMod
     | Hash _
     | FrozenSetOf
     | RangeLast
     | AnyBox
     | AnyIs _
     | AnyGet _
     | Narrow _
     | JobSubmit
     | JobOp _
     | ExecutorNew
     | ClassObject _
     | Reflect _ | Dyn _ | DynTo _ -> false in
   if keyed && not ok then outside "%s on a dict or set whose keys have a user __eq__" (bk_name b));
  let raw_vs () = ordered env ctx pre (fun xs -> xp F.PTuple xs) args order None |> (function F.X (_, xs) -> xs | (F.Int _ | F.Bool _ | F.None_ | F.Local _ | F.Arith _ | F.Neg _ | F.Not _ | F.Compare _ | F.And _ | F.Or _ | F.IfExp _ | F.Call _ | F.Field _ | F.IsNone _ | F.NotNone _ | F.Str _ | F.Concat _ | F.StrCompare _ | F.Len _ | F.Format _ | F.ListLit _ | F.Index _ | F.Append _ | F.Global _) -> assert false) in
  let vs () = let xs = raw_vs () in if List.length xs = List.length args then List.map2 view_val args xs else xs in
  let p op = xp op (vs ()) in
  match[@warning "-4"] (b.bk, args) with
  | Print (to_err, sepend), _ ->
    let xs = raw_vs () in
    let sep, end_, xs = if sepend then (List.nth xs 0, List.nth xs 1, List.filteri (fun i _ -> i >= 2) xs) else (str " ", str "\n", xs) in
    let shown_args = if sepend then List.filteri (fun i _ -> i >= 2) args else args in
    (* every argument evaluated before any is shown: print(d, d.pop(k), d) shows d after the pop twice *)
    let xs = List.map (spill ctx pre) xs in
    let shown = if List.length xs = List.length shown_args then List.map2 view_text shown_args xs
                else List.map (fun v -> F.X (F.XShow false, [ v ])) xs in
    let rec inter = function [] -> [] | [ a ] -> [ a ] | a :: r -> a :: sep :: inter r in
    if to_err then (push pre (F.ExprStmt (F.Format (inter shown @ [ end_ ]))); F.None_)
    else begin
      (* stdout's errors are strict: a piece holding a lone surrogate is CPython's
         UnicodeEncodeError as that piece is written, the pieces before it written *)
      let pieces = List.map (fun e -> let t = fresh ctx in push pre (F.Assign (t, F.Format [ e ])); F.Local t) (inter shown @ [ end_ ]) in
      let text = F.Format pieces in
      let check e = F.ExprStmt (xp (F.PCodec 0) [ e; str "utf-8"; str "strict" ]) in
      let uee = [ xb "UnicodeEncodeError" ] in
      let ex = fresh ctx in
      let rec each before = function
        | [] -> []
        | e :: rest ->
          F.Try ([ check e ], [ (uee, F.Assign (ex, F.X (F.XCurExc, []))
                                      :: (if before = [] then [] else [ F.Print [ F.Format (List.rev before) ] ])
                                      @ [ raise_ (F.Local ex) ]) ], [], [])
          :: each (e :: before) rest in
      (* printed by a job on a worker thread: when, against the caller's lines, is not known *)
      if !uses_jobs then
        push pre (F.If (xp (F.PCmp F.Gt0) [ F.Global (injob_global env); int 0 ], [ F.ExprStmt (F.Neg (F.Bool true)) ], []));
      push pre (F.Try ([ check text ], [ (uee, each [] pieces) ], [], []));
      push pre (F.Print [ text ]);
      F.None_
    end
  (* the class itself as a receiver: an object that no __init__ ran on *)
  | ClassObject c, _ -> F.Call (F.Ctor (cls_index env c, 0), List.init (slots c) (fun _ -> F.None_))
  | ExecutorNew, [] -> F.ListLit (F.TNone, [ F.Bool (jobs_inline ()); F.Bool false ])
  | ExecutorNew, [ _ ] ->
    let n = spill ctx pre (List.hd (vs ())) in
    push pre (F.If (xp (F.PCmp F.LtE) [ n; int 0 ], [ raise_ (new_exc "ValueError" [ str "max_workers must be greater than 0" ]) ], []));
    F.ListLit (F.TNone, [ F.Bool false; F.Bool false ])
  | JobSubmit, _ :: { e = FuncRef fn; _ } :: rest ->
    if List.length rest <> List.length fn.fsig.params then outside "a job of an inferred function";
    let vals = List.map (spill ctx pre) (vs ()) in
    let ex = List.hd vals and xs = List.tl (List.tl vals) in
    push pre (F.If (xp F.PGetItem [ ex; int 1 ], [ raise_ (new_exc "RuntimeError" [ str "cannot schedule new futures after shutdown" ]) ], []));
    (* the future: an exception or not, the result or the exception, taken, run inline *)
    let fut = fresh ctx and d0 = fresh ctx and h0 = fresh ctx and e = fresh ctx in
    let inline = xp F.PGetItem [ ex; int 0 ] in
    let dg = depth_global env and ig = injob_global env and hg = handling_global env in
    let tc = !track_context in
    push pre (F.Assign (fut, F.ListLit (F.TNone, [ int 0; F.None_; F.Bool false; inline ])));
    push pre (F.If (inline, [], [ F.SetGlobal (ig, xp (F.PBin F.Add) [ F.Global ig; int 1 ]) ]));
    (* on a worker thread: its own depth of calls, nothing being handled (run inline, on the
       caller's thread, the caller's) *)
    push pre (F.Assign (d0, F.Global dg));
    push pre (F.If (inline, [], [ F.SetGlobal (dg, int 0) ]));
    if tc then (push pre (F.Assign (h0, F.Global hg)); push pre (F.If (inline, [], [ F.SetGlobal (hg, xp F.PList []) ])));
    push pre (F.Try ([ F.ExprStmt (xp F.PSetItem [ F.Local fut; int 1; F.Call (F.Func (fidx env (KFunc fn)), xs) ]) ],
                     [ ([ xb "BaseException" ], [ F.Assign (e, F.X (F.XCurExc, []));
                                                  F.ExprStmt (xp F.PSetItem [ F.Local fut; int 0; int 1 ]);
                                                  F.ExprStmt (xp F.PSetItem [ F.Local fut; int 1; F.Local e ]) ]) ], [],
                     [ F.SetGlobal (dg, F.Local d0) ]
                     @ (if tc then [ F.SetGlobal (hg, F.Local h0) ] else [])
                     @ [ F.If (inline, [], [ F.SetGlobal (ig, xp (F.PBin F.Sub) [ F.Global ig; int 1 ]) ]) ]));
    F.Local fut
  | JobOp "result", [ _ ] ->
    let f = spill ctx pre (List.hd (vs ())) in
    push pre (F.ExprStmt (xp F.PSetItem [ f; int 2; F.Bool true ]));
    push pre (F.If (xp (F.PCmp F.Eq0) [ xp F.PGetItem [ f; int 0 ]; int 1 ], [ raise_ (xp F.PGetItem [ f; int 1 ]) ], []));
    xp F.PGetItem [ f; int 1 ]
  | JobOp "done", [ _ ] ->
    (* a job on a worker thread may not have run yet, until its result is taken *)
    let f = spill ctx pre (List.hd (vs ())) in
    push pre (F.If (F.Or (xp F.PGetItem [ f; int 3 ], xp F.PGetItem [ f; int 2 ]), [], [ F.ExprStmt (F.Neg (F.Bool true)) ]));
    F.Bool true
  | JobOp "shutdown", [ _; _ ] ->
    let ex = spill ctx pre (List.hd (vs ())) in
    push pre (F.ExprStmt (xp F.PSetItem [ ex; int 1; F.Bool true ]));
    F.None_
  | Len, _ -> p F.PLen
  | ParseInt, _ | FloatToInt, _ -> p F.PIntOf
  | ParseIntBase, _ -> p F.PIntOf
  | ParseFloat, _ -> p F.PFloatOf
  | Abs, _ -> p F.PAbs
  | Append, _ ->
    if !sort_watch then
      (match vs () with
       | [ l; x ] -> let l = spill ctx pre l and x = spill ctx pre x in
         List.iter (push pre) (grow_note env l None); xp F.PAppend [ l; x ]
       | _ -> p F.PAppend)
    else p F.PAppend
  | DictView "keys", _ -> p F.PKeys
  | DictView "values", _ -> p F.PValues
  | DictView "items", _ -> p F.PItems
  | Contains neg, [ c; v ] when user_eq c.ty -> (
    match exprs env ctx pre [ v; c ] with
    | [ v; cv ] -> let t = user_search env ctx pre `Contains c.ty cv v in if neg then xp F.PNot [ t ] else t
    | _ -> assert false)
  | Contains neg, _ ->
    (* container, x; x evaluated first *)
    let c, v = match args with [ c; v ] -> (c, v) | _ -> outside "in" in
    (match exprs env ctx pre [ v; c ] with
     | [ vv; cv ] -> let t = xp F.PContains [ vv; view_val c cv ] in if neg then xp F.PNot [ t ] else t
     | _ -> assert false)
  | (DictLit | SetLit), _ when ukey x.ty <> None ->
    (* every item evaluated, then each put in, in order (BUILD_MAP, BUILD_SET) *)
    let kt = Option.get (ukey x.ty) in
    let xs = List.map (spill ctx pre) (vs ()) in
    let is_set = b.bk = SetLit in
    let c = fresh ctx in
    push pre (F.Assign (c, xp (if is_set then F.PSet else F.PDict) []));
    let rec go = function
      | k :: v :: r when not is_set -> ignore (user_keyed env ctx pre kt ~is_set "setitem" (F.Local c) [ k; v ]); go r
      | k :: r when is_set -> ignore (user_keyed env ctx pre kt ~is_set "add" (F.Local c) [ k ]); go r
      | [] -> ()
      | _ -> assert false in
    go xs;
    F.Local c
  | DictLit, _ -> p F.PDict
  | DictMerge, _ -> (
    match vs () with
    | [ into; other ] -> let t = spill ctx pre into in push pre (F.ExprStmt (xp F.PUpdate [ t; other ])); t
    | _ -> outside "a dict merge")
  | SetLit, _ -> p F.PSet
  | DictSet, [ ({ ty = TDict (kt, _); _ } as d); k; v ] when user_eq kt -> (
    match exprs env ctx pre [ v; d; k ] with
    | [ v; d; k ] -> Option.get (user_keyed env ctx pre kt ~is_set:false "setitem" d [ k; v ])
    | _ -> assert false)
  | DelItem, [ ({ ty = TDict (kt, _); _ } as d); _ ] when user_eq kt -> (
    match vs () with
    | [ dv; k ] -> ignore d; Option.get (user_keyed env ctx pre kt ~is_set:false "delitem" dv [ k ])
    | _ -> assert false)
  (* a comprehension's item: its key, then its value (`d[k] = v`: its value first) *)
  | DictSet, [ d; k; v ] when order = [ 0; 1; 2 ] -> (
    match exprs env ctx pre [ d; k; v ] with
    | [ d; k; v ] -> xp F.PSetItem [ d; k; v ]
    | _ -> assert false)
  | DictSet, [ d; k; v ] -> (
    match exprs env ctx pre [ v; d; k ] with
    | [ v; d; k ] -> let v = if pure d && pure k then v else spill ctx pre v in xp F.PSetItem [ d; k; v ]
    | _ -> assert false)
  | DelItem, _ -> p F.PDelItem
  | Sorted, _ -> xp F.PSorted (vs () @ [ F.Bool false ])
  | StrOf, [ a ] when (match a.ty with TDictView _ -> true | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false) -> view_text a (List.hd (raw_vs ()))
  | ReprOf, [ a ] when (match a.ty with TDictView _ -> true | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false) -> view_text a (List.hd (raw_vs ()))
  | (StrOf | ReprOf), [ { ty = TInt; _ } ] -> F.X (F.XShow false, List.map (short_int ctx pre) (vs ()))
  | (StrOf | ReprOf), [ a ] when has_frozen a.ty -> view_text a (spill ctx pre (List.hd (vs ())))
  | StrOf, [ _ ] -> F.X (F.XShow false, vs ())
  | ReprOf, [ { ty = TType _; _ } ] -> List.hd (vs ())   (* a type's text is its repr *)
  | ReprOf, [ _ ] -> F.X (F.XShow true, vs ())
  | DictView _, [ d ] -> expr env ctx pre d   (* the view's value: its dict *)
  | Ord, _ -> p F.POrd
  | Chr, _ -> p F.PChr
  | StrSlice, _ -> (match vs () with [ s; a; b ] -> xp F.PSlice [ s; a; b; F.None_ ] | _ -> outside "a str slice")
  | AssertFail, _ -> F.X (F.XRaise, [ new_exc "AssertionError" (vs ()) ])
  | Round, _ -> p F.PRound
  | RoundDigits _, _ -> p F.PRound
  | DivMod _, _ -> p F.PDivmod
  | Hash t, _ when (let rec plain (t : ty) = match t with
                     | TInt | TBool | TFloat | TStr | TBytes -> true
                     | TTuple ts -> List.for_all plain ts
                     | TTupleOf t | TFrozenSet t -> plain t
                     | TByteArray
                     | TArray _
                     | TNone
                     | TList _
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
                     | TExcType
                     | TTraceback
                     | TEnum _
                     | TFixed _
                     | TFunc _
                     | TVar _
                     | TUnion _
                     | TAny
                     | TType _
                     | TLiteral _ | TMaybe _ -> false in plain t) -> p F.PHash   (* CPython's (Prims.hash_val) *)
  (* an Enum member's: its name's (Enum.__hash__); an int's or a str's value where the member is one *)
  | Hash (TEnum e), [ _ ] when e.ekind <> EFlag ->
    let field = match e.ekind with EPlain -> 0 | (EIntEnum | EStrEnum | EFlag | EIntFlag) -> 1 in
    xp F.PHash [ F.Field (List.hd (vs ()), enum_index env e, field) ]
  | AnyBox, [ a ] -> expr env ctx pre a
  | AnyIs (TLiteral (TInt, [])), [ a ] -> type_test env TInt (spill ctx pre (expr env ctx pre a))
  | AnyIs TInt, [ a ] -> let v = spill ctx pre (expr env ctx pre a) in F.Or (type_test env TInt v, type_test env TBool v)
  (* a NamedTuple held as an object is a tuple: here an object of its class, read as the tuple of its fields *)
  | AnyIs ((TTuple _ | TTupleOf _) as t), [ a ] ->
    let v = spill ctx pre (expr env ctx pre a) in
    List.fold_left (fun test c -> F.Or (test, class_test env c v)) (type_test env t v) (List.filter is_namedtuple env.classes)
  | AnyIs t, [ a ] -> let v = spill ctx pre (expr env ctx pre a) in type_test env t v
  | AnyGet (TTuple _ | TTupleOf _), [ a ] when List.exists is_namedtuple env.classes ->
    let v = spill ctx pre (expr env ctx pre a) in
    List.fold_left (fun rest c ->
        let items = List.map (fun (f : field) -> F.Field (v, cls_index env c, field_index c f)) (layout c) in
        F.IfExp (class_test env c v, F.X (F.XTuple, items), rest)) v (List.filter is_namedtuple env.classes)
  | AnyGet _, [ a ] -> expr env ctx pre a
  | IterOp "reversed", [ a ] -> (
    match a.ty with
    | TList _ | TTupleOf _ | TStr ->
      (* CPython's reversed iterator: an index from the end, read from the sequence as it is then *)
      let l = spill ctx pre (expr env ctx pre a) in
      F.ListLit (F.TNone, [ F.X (F.XFn (fidx env (KIterGen ("rlist", 1))), []); int 0; F.None_;
                            xp (F.PBin F.Sub) [ xp F.PLen [ l ]; int 1 ]; l ])
    | ( TInt
      | TFloat
      | TBool
      | TBytes
      | TByteArray
      | TArray _
      | TNone
      | TTuple _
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
      | TLiteral _ | TMaybe _ ) as t -> outside "reversed() of a %s" (ty_name t))
  | IterOp "iter", [ a ] when is_gen a.ty -> expr env ctx pre a
  (* a generator held in a variable or a field: the generator itself, which a loop over it
     leaves open (closers takes only a generator made for the loop) *)
  | IterOp "borrow", [ a ] when is_gen a.ty -> expr env ctx pre a
  | IterOp "iter", [ a ] -> (
    match a.ty with
    | TList _ | TTupleOf _ | TStr ->
      (* a list's iterator: an object resumed as a generator is, its place and the list *)
      let l = expr env ctx pre a in
      F.ListLit (F.TNone, [ F.X (F.XFn (fidx env (KIterGen ("list", 1))), []); int 0; F.None_; int 0; l ])
    | ( TInt
      | TFloat
      | TBool
      | TBytes
      | TByteArray
      | TArray _
      | TNone
      | TTuple _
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
      | TLiteral _ | TMaybe _ ) as t -> outside "iter() of a %s" (ty_name t))
  | IterOp (("map" | "zip" | "enumerate" | "filter" | "filter_true") as k), _ ->
    (* an iterator object over iterator objects, taking their next items as it is resumed (the
       arguments evaluated in their order first) *)
    let xs = List.map (spill ctx pre) (vs ()) in
    let extra, srcs = match k, xs with
      | ("map" | "filter"), f :: srcs -> (f, srcs)
      | "filter_true", [ src ] -> (F.None_, [ src ])
      | "enumerate", [ src; st ] -> (st, [ src ])
      | "zip", srcs -> (F.None_, srcs)
      | _, _ -> outside "the iterator %s" k in
    if not (List.for_all (fun (a : expr) -> is_gen a.ty) (match k with "map" | "filter" -> List.tl args | "enumerate" -> [ List.hd args ] | _ -> args)) then
      outside "%s of a source that is not an iterator" k;
    F.ListLit (F.TNone, F.X (F.XFn (fidx env (KIterGen (k, List.length srcs))), []) :: int 0 :: F.None_ :: extra :: srcs)
  | GenOp op, _ -> (
    let xs = vs () in
    let g = spill ctx pre (List.hd xs) in
    let state = xp F.PGetItem [ g; int 1 ] in
    let stop r = new_exc "StopIteration" [] |> fun _ ->
      F.IfExp (xp F.PIs [ r; F.None_ ], new_exc "StopIteration" [], new_exc "StopIteration" [ r ]) in
    let step sent ~dflt =
      let r = fresh ctx in
      push pre (F.Assign (r, resume g sent));
      let v = xp F.PGetItem [ F.Local r; int 1 ] in
      (match dflt with
       | None -> push pre (F.If (xp F.PGetItem [ F.Local r; int 0 ], [], [ raise_ (stop v) ])); v
       | Some d -> F.IfExp (xp F.PGetItem [ F.Local r; int 0 ], v, d)) in
    match (op, xs) with
    | "next", [ _ ] -> step F.None_ ~dflt:None
    | "next_or", [ _; d ] -> let d = spill ctx pre d in step F.None_ ~dflt:(Some d)
    | "send", [ _; v ] ->
      let v = spill ctx pre v in
      push pre (F.If (F.And (xp (F.PCmp F.Eq0) [ state; int 0 ], xp F.PNot [ xp F.PIs [ v; F.None_ ] ]),
                      [ raise_ (new_exc "TypeError" [ str "can't send non-None value to a just-started generator" ]) ], []));
      step v ~dflt:None
    | "close", [ _ ] -> List.iter (push pre) (gen_close ctx g); F.None_
    | "throw", [ _; e ] ->
      let e = spill ctx pre e in
      let r = fresh ctx in
      push pre (F.Assign (r, resume_mode g (int 1) e));
      let v = xp F.PGetItem [ F.Local r; int 1 ] in
      push pre (F.If (xp F.PGetItem [ F.Local r; int 0 ], [], [ raise_ (stop v) ]));
      v
    | _, _ -> outside "the generator operation %s" op)
  | EnumName, [ { ty = TEnum e; _ } ] -> F.Field (List.hd (vs ()), enum_index env e, 0)
  | EnumValue, [ { ty = TEnum e; _ } ] -> F.Field (List.hd (vs ()), enum_index env e, 1)
  | EnumAll e, _ when is_flag e ->
    let g = F.Global (enum_global env (enum_index env e)) in
    F.ListLit (F.TNone, List.map (fun k -> xp F.PGetItem [ g; int k ]) (canonical_index e))
  | EnumAll e, _ -> xp F.PListOf [ F.Global (enum_global env (enum_index env e)) ]
  | EnumOf e, [ _ ] when is_flag e ->
    let v = spill ctx pre (List.hd (vs ())) in
    let mask = flag_mask e in
    let bad = if e.ekind = EIntFlag then xp (F.PCmp F.Lt0) [ v; int 0 ]
      else xp (F.PCmp F.NotEq) [ xp (F.PBin F.BitAnd) [ v; F.Int (Z.lognot mask) ]; int 0 ] in
    (* IntFlag: a negative value's ValueError; Flag (boundary STRICT): with the value's bits and
       the members', as wide as the wider (a negative value's sign bits are not modelled) *)
    let head = F.Format [ str (Printf.sprintf "<flag '%s'> invalid value " e.ename); F.X (F.XShow false, [ v ]) ] in
    let err = if e.ekind = EIntFlag then [ raise_ (new_exc "ValueError" [ head ]) ]
      else begin
        let w = fresh ctx and t = fresh ctx in
        let spec = F.Format [ str "0"; F.X (F.XShow false, [ F.Local w ]); str "b" ] in
        [ F.If (xp (F.PCmp F.Lt0) [ v; int 0 ], [ F.ExprStmt (F.Neg (F.Bool true)) ], []);
          F.Assign (t, xp F.PMax [ xp F.PTuple [ v; F.Int mask ] ]);
          F.Assign (w, int 0);
          F.While (xp (F.PCmp F.NotEq) [ F.Local t; int 0 ],
                   [ F.Assign (t, xp (F.PBin F.RShift) [ F.Local t; int 1 ]); F.Assign (w, xp (F.PBin F.Add) [ F.Local w; int 1 ]) ]);
          raise_ (new_exc "ValueError" [ F.Format [ head; str "\n    given 0b0 "; xp F.PFormat [ v; spec ];
                                                    str "\n  allowed 0b0 "; xp F.PFormat [ F.Int mask; spec ] ] ]) ]
      end in
    push pre (F.If (bad, err, []));
    F.Call (F.Func (fidx env (KFlagOf e)), [ v ])
  | (EnumOf e | EnumNamed e), [ _ ] ->
    let ci = enum_index env e in
    let by_name = match b.bk with EnumNamed _ -> true | (Print _ | Len | ParseInt | ParseIntBase | FloatToInt | Abs | RandomRandom | RandomSeed | ThirdPartyNotices | Append | DictView _ | Contains _ | DictLit | DictMerge | SetLit | DictSet | DelItem | Sorted | StrOf | ReprOf | Ord | Chr | ParseFloat | StrSlice | EnumName | EnumValue | EnumOf _ | EnumAll _ | Runtime | AssertFail | StoreFixed _ | WrapFixed _ | GenOp _ | Round | RoundDigits _ | DivMod _ | PowMod | Hash _ | IterOp _ | FrozenSetOf | RangeLast | AnyBox | AnyIs _ | AnyGet _ | Narrow _ | JobSubmit | JobOp _ | ExecutorNew | ClassObject _ | Reflect _ | Dyn _ | DynTo _) -> false in
    let v = spill ctx pre (List.hd (vs ())) in
    let r = fresh ctx and it = fresh ctx and k = fresh ctx and l = fresh ctx in
    push pre (F.Assign (r, F.None_));
    push pre (F.Assign (l, F.Global (enum_global env ci)));
    push pre (F.Assign (k, int 0));
    let key = F.Field (F.Local it, ci, if by_name then 0 else 1) in
    push pre (F.ListLoop (it, l, k, [ F.If (xp (F.PCmp F.Eq0) [ key; v ], [ F.Assign (r, F.Local it); F.Break ], []) ]));
    let err = if by_name then new_exc "KeyError" [ v ]
      else new_exc "ValueError" [ F.Format [ F.X (F.XShow true, [ v ]); str (" is not a valid " ^ e.ename) ] ] in
    push pre (F.If (xp F.PIs [ F.Local r; F.None_ ], [ raise_ err ], []));
    F.Local r
  | Reflect ("vars", _), [ { ty = TClass c0; _ } ] when !track_order ->
    (* the fields set on the object, in the order they were first assigned: by its own class *)
    let v = spill ctx pre (List.hd (vs ())) in
    let d = fresh ctx and nm = fresh ctx and k = fresh ctx and ord = fresh ctx in
    let stuck = F.ExprStmt (F.Neg (F.Bool true)) in
    let rec below (k : cls) = canon k :: List.concat_map below (canon k).subclasses in
    let ks = List.filter (fun k -> try ignore (cls_index env k); true with Outside _ -> false) (below c0) in
    let ks = List.stable_sort (fun a b -> Int.compare (List.length (user_mro b)) (List.length (user_mro a))) ks in
    let case (kc : cls) =
      let ci = cls_index env kc in
      let chain = List.fold_right (fun (f : field) rest ->
          [ F.If (xp (F.PCmp F.Eq0) [ F.Local nm; str (pub kc f.fname) ],
                  [ F.ExprStmt (xp F.PSetItem [ F.Local d; F.Local nm; F.Field (v, ci, field_index kc f) ]) ], rest) ])
          (layout kc) [ stuck ] in
      (* a class with slots (or a slots=True base), or one that is not closed (an exception's):
         CPython's TypeError, as compiled code raises it (row 22) *)
      let no_vars = raise_ (new_exc "TypeError" [ str "vars() argument must have __dict__ attribute" ]) in
      let body = if List.exists (fun (c : cls) -> (generic_of c).dslots) (user_mro kc) || is_exc_class kc then [ no_vars ]
        else [ F.Assign (ord, F.Field (v, ci, order_slot kc)); F.Assign (k, int 0); F.ListLoop (nm, ord, k, chain) ] in
      (class_test env kc v, body) in
    push pre (F.Assign (d, xp F.PDict []));
    push pre (List.fold_right (fun (t, body) rest -> F.If (t, body, [ rest ])) (List.map case ks) stuck);
    F.Local d
  | Reflect ((("hasattr" | "getattr" | "getattr_or" | "setattr") as op), _), { ty = TClass c0; _ } :: _ ->
    (* as compiled code answers (runtime/src/reflect.cpp, SPEC.md 4.3 rows 14 to 22), by the
       object's own class: a test of each class below the static one, the deepest first *)
    let vals = List.map (spill ctx pre) (vs ()) in
    let v = List.nth vals 0 and nm = List.nth vals 1 in
    let r = fresh ctx in
    (* what this does not model: the run stops here, not run *)
    let stuck = F.ExprStmt (F.Neg (F.Bool true)) in
    let rec below (k : cls) = canon k :: List.concat_map below (canon k).subclasses in
    let ks = List.filter (fun k -> try ignore (cls_index env k); true with Outside _ -> false) (below c0) in
    let ks = List.stable_sort (fun a b -> Int.compare (List.length (user_mro b)) (List.length (user_mro a))) ks in
    let is_ n = xp (F.PCmp F.Eq0) [ nm; str n ] in
    let q = [ str "'"; nm; str "'" ] in
    let type_err parts = raise_ (new_exc "TypeError" [ F.Format parts ]) in
    let dunder_name = type_err ([ str "cannot answer for " ] @ q @ [ str ": a dunder name is not looked up by name (SPEC.md 4.3)" ]) in
    let rec closed (c : cls) =
      c.ckind = CKPlain && c.chost = None && not c.cbuiltin && (match c.base with None -> true | Some b -> closed (canon b)) in
    (* a field's type as the runtime's FieldType reads (and strictly writes) it by name: `Yes, a
       TypeError (`No: opaque, a Literal's write, an Enum), or not modelled (`Unsure) *)
    let table_class (c : cls) =
      let c = canon c in
      not (c.value || is_typeddict c || is_protocol c || c.chost <> None || c.origin <> None || c.cbuiltin
           || Semantic.Reflect_types.is_runtime_class c) in
    let rec readable (t : ty) = match t with
      | TNone | TBool | TInt | TFloat | TStr | TAny -> `Yes
      | TFixed U64 -> `Unsure
      | TFixed _ -> `Yes
      | TLiteral (b, _) -> readable b
      | TList TAny | TDict (TStr, TAny) -> `Yes
      | TClass c | TOptional (TClass c) -> if table_class c then `Yes else `No
      | TEnum _ | TList _ | TDict _ | TSet _ | TFrozenSet _ | TTuple _ | TTupleOf _ | TFunc _ | TType _ | TBytes | TByteArray | TArray _
      | TUnion _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _ | TExcType | TTraceback -> `No
      | TOptional _ | TMaybe _ | TVar _ -> `Unsure in
    let case (k : cls) =
      let ci = cls_index env k in
      let attr_err = raise_ (new_exc "AttributeError" [ F.Format [ str ("'" ^ k.cname ^ "' object has no attribute '"); nm; str "'" ] ]) in
      let mro = user_mro k in
      let some_slotted = List.exists (fun (c : cls) -> let g = generic_of c in g.dataclass && g.dslots) mro in
      let no_dict = raise_ (new_exc "AttributeError" [ F.Format [ str ("'" ^ k.cname ^ "' object has no attribute '"); nm;
                                                                  str "' and no __dict__ for setting new attributes" ] ]) in
      let read_only = raise_ (new_exc "AttributeError" [ F.Format [ str ("'" ^ k.cname ^ "' object attribute '"); nm; str "' is read-only" ] ]) in
      let field_case (f : field) =
        let fi = field_index k f in
        let cur = F.Field (v, ci, fi) in
        let dflt = if may_be_unset k f then default_for k f else None in   (* read only where the field may be unset *)
        let unset = if may_be_unset k f then Some (xp (F.PCmp F.Eq0) [ cur; unset_mark ]) else None in
        let body = match op with
          | "hasattr" -> [ F.Assign (r, match unset with Some u when dflt = None -> xp F.PNot [ u ] | _ -> F.Bool true) ]
          | "getattr" | "getattr_or" ->
            let absent = match dflt with Some d -> [ F.Assign (r, d) ] | None -> if op = "getattr" then [ attr_err ] else [ F.Assign (r, List.nth vals 2) ] in
            let read = match readable f.fty with
              | `Yes -> [ F.Assign (r, cur) ]
              | `No -> [ type_err ([ str "field " ] @ q @ [ str (" of '" ^ k.cname ^ "' is of a type reflection does not read by name yet (reflection's step 2)") ]) ]
              | `Unsure -> [ stuck ] in
            (match unset with Some u -> [ F.If (u, absent, read) ] | None -> read)
          | _ ->
            (* a strict store: the value must be of the field's type (row 21) *)
            let value = List.nth vals 2 in
            let store e = set_field k ci v fi f.fname e @ [ F.Assign (r, F.None_) ] in
            let wrong text = type_err ([ str "field " ] @ q @ [ str (" of '" ^ k.cname ^ "' takes " ^ text ^ ", not "); xp F.PTypeName [ value ] ]) in
            let unwritable = type_err ([ str "field " ] @ q @ [ str (" of '" ^ k.cname ^ "' is of a type reflection does not write by name yet (reflection's step 2)") ]) in
            if k.frozen then [ stuck ]
            else (match f.fty with
                | TInt -> [ F.If (xp (F.PTypeIs 0) [ value ], store value, [ wrong "int" ]) ]
                | TBool -> [ F.If (xp (F.PTypeIs 1) [ value ], store value, [ wrong "bool" ]) ]
                | TStr -> [ F.If (xp (F.PTypeIs 3) [ value ], store value, [ wrong "str" ]) ]
                | TFloat -> [ F.If (xp (F.PTypeIs 2) [ value ], store value, [ wrong "float" ]) ]
                | TNone -> [ F.If (xp F.PIs [ value; F.None_ ], store value, [ wrong "None" ]) ]
                | TAny -> store value
                | TFixed F64 -> [ F.If (xp (F.PTypeIs 2) [ value ], store value, [ wrong "f64" ]) ]
                | TFixed F32 ->
                  (* f32(x)'s OverflowError first, then a float the store would round *)
                  let r32 = fresh ctx in
                  [ F.If (xp (F.PTypeIs 2) [ value ],
                          [ F.Assign (r32, F.Call (F.Func (fidx env KF32), [ value ]));
                            F.If (F.And (xp (F.PCmp F.NotEq) [ F.Local r32; value ], xp (F.PCmp F.Eq0) [ value; value ]),
                                  [ type_err ([ str "field " ] @ q @ [ str (" of '" ^ k.cname ^ "' takes f32, not float: storing would round it (reflect.set() rounds, on both sides)") ]) ],
                                  store (F.Local r32)) ],
                          [ wrong "f32" ]) ]
                | TFixed fk -> [ F.If (xp (F.PTypeIs 0) [ value ], store (wrap_fixed fk value), [ wrong (fixed_name fk) ]) ]
                | (TClass c | TOptional (TClass c)) as t when table_class c ->
                  let c = canon c in
                  let opt = (match[@warning "-4"] t with TOptional _ -> true | _ -> false) in
                  let text = c.cname ^ (if opt then " | None" else "") in
                  [ F.If (xp F.PIs [ value; F.None_ ], (if opt then store value else [ wrong text ]),
                          [ F.If (class_test env c value, store value, [ wrong text ]) ]) ]
                | TLiteral _ | TClass _ | TEnum _ | TList _ | TDict _ | TSet _ | TFrozenSet _ | TTuple _ | TTupleOf _ | TFunc _ | TType _
                | TBytes | TByteArray | TArray _ | TUnion _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _ | TExcType | TTraceback ->
                  (match f.fty with
                   | TList TAny | TDict (TStr, TAny) -> [ stuck ]   (* the object's own list[Any] or dict[str, Any] *)
                   | _ -> [ unwritable ])
                | TOptional _ | TMaybe _ | TVar _ -> [ stuck ]) in
        (is_ (pub k f.fname), body) in
      (* an InitVar: no attribute of the object, its class default (if any) a class attribute *)
      let initvar_default name =
        let rec up (c : cls option) =
          match c with
          | Some c when not c.cbuiltin && c.chost = None -> (
            let g = generic_of c in
            match List.find_opt (fun (f : field) -> f.fname = name && f.fopts.finitvar) g.dfields with
            | Some ({ fdefault = Some d; _ } as f) when g.dataclass && f.fopts.ffactory = None -> Some (Some d)
            | Some { fdefault = Some _; _ } -> None   (* not modelled *)
            | Some _ | None -> up g.base)
          | Some _ | None -> Some None in
        up (Some k) in
      let initvars =
        List.sort_uniq String.compare (List.concat_map (fun (c : cls) ->
            List.filter_map (fun (f : field) -> if f.fopts.finitvar then Some f.fname else None) (generic_of c).dfields) mro)
        |> List.filter (fun n -> not (List.exists (fun (f : field) -> f.fname = n) (layout k))) in
      let initvar_cases = List.map (fun n ->
          (is_ n, match op, initvar_default n with
            | "setattr", Some (Some _) -> [ read_only ]
            | "setattr", Some None -> [ no_dict ]
            | _, None -> [ stuck ]
            | "hasattr", Some d -> [ F.Assign (r, F.Bool (d <> None)) ]
            | ("getattr" | "getattr_or"), Some (Some d) -> (
              match const_value d with v -> [ F.Assign (r, v) ] | exception Outside _ -> [ stuck ])
            | "getattr", Some None -> [ attr_err ]
            | "getattr_or", Some None -> [ F.Assign (r, List.nth vals 2) ]
            | _, Some _ -> [ stuck ])) initvars in
      let method_gap = type_err (q @ [ str (" is a method of '" ^ k.cname ^ "': getattr() of a method, the bound method, is not supported yet (reflection's step 3)") ]) in
      let others = initvar_cases @ List.concat_map (fun (c : cls) ->
          List.map (fun (m : meth) -> (is_ m.mname, match op with
            | "hasattr" -> [ F.Assign (r, F.Bool true) ]
            | "setattr" -> [ read_only ]
            | _ when is_property m -> [ stuck ]   (* (its getter would run: not modelled) *)
            | _ -> [ method_gap ])) c.methods
          @ List.map (fun (q : const) ->
              (is_ q.kname, match (op, q.kint) with
                | "hasattr", _ -> [ F.Assign (r, F.Bool true) ]
                | ("getattr" | "getattr_or"), Some n -> [ F.Assign (r, F.Int (Z.of_int64 n)) ]
                | "setattr", _ -> [ read_only ]
                | _, _ -> [ stuck ])) c.classvars) mro in
      (* a name the tables lack: absent from a closed class; a class that is not closed (an
         exception's: CPython gives it args, add_note...) may have it, a TypeError (row 14) *)
      let open_class = type_err ([ str "cannot answer for " ] @ q @ [ str (": '" ^ k.cname ^ "' is not a closed class (SPEC.md 4.3)") ]) in
      let fallback = match op with
        | "setattr" -> [ no_dict ]
        | _ when not (closed k) -> [ open_class ]
        | "hasattr" -> [ F.Assign (r, F.Bool false) ]
        | "getattr" -> [ attr_err ]
        | _ -> [ F.Assign (r, List.nth vals 2) ] in
      let dunder = F.And (xp (F.PCmp F.Lt0) [ int 4; F.Len nm ],
                          F.And (xp (F.PCmp F.Eq0) [ xp F.PSlice [ nm; int 0; int 2; F.None_ ]; str "__" ],
                                 xp (F.PCmp F.Eq0) [ xp F.PSlice [ nm; int (-2); F.None_; F.None_ ]; str "__" ])) in
      let chain = List.fold_right (fun (t, body) rest -> [ F.If (t, body, rest) ]) (List.map field_case (layout k) @ others) fallback in
      (* a frozen dataclass's own __setattr__ refuses every name, before anything else *)
      let frozen = raise_ (new_exc "FrozenInstanceError" [ F.Format [ str "cannot assign to field "; F.X (F.XShow true, [ nm ]) ] ]) in
      (* a dunder name: `__dict__` answered from the class (absent where it has slots), any other
         a TypeError of Snakehead's (row 15); setattr's, CPython's AttributeError *)
      let dunder_case = match op with
        | "setattr" -> [ attr_err ]
        | _ ->
          let dict_case = match op with
            | _ when not (closed k) -> [ dunder_name ]
            (* the table's slots flag: the class or a base slots=True *)
            | _ when some_slotted -> (match op with "hasattr" -> [ F.Assign (r, F.Bool false) ] | "getattr" -> [ attr_err ] | _ -> [ F.Assign (r, List.nth vals 2) ])
            | "hasattr" -> [ F.Assign (r, F.Bool true) ]
            | _ -> [ dunder_name ] in
          [ F.If (xp (F.PCmp F.Eq0) [ nm; str "__dict__" ], dict_case, [ dunder_name ]) ] in
      (class_test env k v,
       if not (closed k || (is_exc_class k && k.chost = None) || (!host_on && k.chost = None && host_rooted k)) then [ stuck ]
       else if op = "setattr" && k.dataclass && k.frozen then [ frozen ]
       else if op = "setattr" && List.exists (fun (c : cls) -> c.frozen) mro then [ stuck ]
       else [ F.If (dunder, dunder_case, chain) ]) in
    push pre (F.Assign (r, F.None_));
    push pre (List.fold_right (fun (t, body) rest -> F.If (t, body, [ rest ])) (List.map case ks) stuck);
    F.Local r
  | Reflect (("dc_fields" | "dc_fields_of"), _), [ a ] -> dc_fields_value env ctx pre a
  | Reflect (("fields" | "fields_of"), _), [ a ] -> rf_fields_value env ctx pre a
  | Reflect ((("tag" | "tags") as op), Some t), [ { e = Local fv; ty = TClass fc; _ } ] when is_field_info fc ->
    (* the extras of type t exactly, by their keys *)
    let key = tag_key env t in
    let tl = fresh ctx and i = fresh ctx and r = fresh ctx in
    push pre (F.Assign (tl, xp F.PGetItem [ F.Local (local ctx fv); int 4 ]));
    push pre (F.Assign (i, int 0));
    push pre (F.Assign (r, if op = "tag" then F.None_ else F.ListLit (F.TNone, [])));
    let item k = xp F.PGetItem [ xp F.PGetItem [ F.Local tl; F.Local i ]; int k ] in
    let hit = xp (F.PCmp F.Eq0) [ item 0; str key ] in
    push pre (F.While (xp (F.PCmp F.Lt0) [ F.Local i; xp F.PLen [ F.Local tl ] ],
                       [ F.If (hit, (if op = "tag" then [ F.Assign (r, item 1); F.Break ]
                                    else [ F.ExprStmt (xp F.PAppend [ F.Local r; item 1 ]) ]), []);
                         F.Assign (i, xp (F.PBin F.Add) [ F.Local i; int 1 ]) ]));
    F.Local r
  | Reflect ("set", _), { ty = TClass c0; _ } :: _ ->
    (* reflect.set(o, name, value) as snakehead.reflect does it on CPython, a field of a plain
       or an integer fixed-width type: by the object's own class, the deepest first *)
    let vals = List.map (spill ctx pre) (vs ()) in
    let v = List.nth vals 0 and nm = List.nth vals 1 and value = List.nth vals 2 in
    let stuck = F.ExprStmt (F.Neg (F.Bool true)) in
    let rec below (k : cls) = canon k :: List.concat_map below (canon k).subclasses in
    let ks = List.filter (fun k -> try ignore (cls_index env k); true with Outside _ -> false) (below c0) in
    let ks = List.stable_sort (fun a b -> Int.compare (List.length (user_mro b)) (List.length (user_mro a))) ks in
    let is_ n = xp (F.PCmp F.Eq0) [ nm; str n ] in
    let type_err parts = raise_ (new_exc "TypeError" [ F.Format parts ]) in
    let case (k : cls) =
      let ci = cls_index env k in
      let mro = user_mro k in
      let no_dict = raise_ (new_exc "AttributeError" [ F.Format [ str ("'" ^ k.cname ^ "' object has no attribute '"); nm;
                                                                   str "' and no __dict__ for setting new attributes" ] ]) in
      let absent = raise_ (new_exc "AttributeError" [ F.Format [ str ("'" ^ k.cname ^ "' object has no attribute '"); nm; str "'" ] ]) in
      let unannotated = type_err [ str "'"; nm; str ("' of '" ^ k.cname ^ "' has no class-body annotation: reflect.get() and reflect.set() read annotated fields (M5)") ] in
      let frozen = raise_ (new_exc "FrozenInstanceError" [ F.Format [ str "cannot assign to field '"; nm; str "'" ] ]) in
      let all_dc = List.for_all (fun (c : cls) -> c.dataclass) mro in
      let field_case (f : field) =
        let fi = field_index k f in
        let body =
          if not all_dc || may_be_unset k f then [ stuck ]
          else
            let wrong text = type_err [ str ("field '" ^ pub k f.fname ^ "' of '" ^ k.cname ^ "' takes " ^ text ^ ", not "); xp F.PTypeName [ value ] ] in
            let store e = set_field k ci v fi f.fname e in
            match f.fty with
            | TInt -> [ F.If (xp (F.PTypeIs 0) [ value ], store value, [ wrong "int" ]) ]
            | TBool -> [ F.If (xp (F.PTypeIs 1) [ value ], store value, [ wrong "bool" ]) ]
            | TStr -> [ F.If (xp (F.PTypeIs 3) [ value ], store value, [ wrong "str" ]) ]
            | TFloat -> [ F.If (xp (F.PTypeIs 2) [ value ], store value,
                                [ F.If (xp (F.PTypeIs 0) [ value ], store (xp F.PToFloat [ value ]), [ wrong "float" ]) ]) ]
            | TFixed fk when fk <> F32 && fk <> F64 ->
              [ F.If (xp (F.PTypeIs 0) [ value ], store (wrap_fixed fk value), [ wrong (fixed_name fk) ]) ]
            | TFixed F32 ->
              (* a float or an int, rounded to f32 (OverflowError past its range) *)
              [ F.If (F.Or (xp (F.PTypeIs 2) [ value ], xp (F.PTypeIs 0) [ value ]),
                      store (F.Call (F.Func (fidx env KF32), [ value ])), [ wrong "f32" ]) ]
            | (TClass c | TOptional (TClass c)) as t
              when (match (canon c).ckind with CKPlain -> true | CKNamedTuple | CKTypedDict _ | CKProtocol | CKErased _ -> false)
                   && (canon c).tparams = [] && (canon c).origin = None && (canon c).chost = None
                   && (try ignore (cls_index env (canon c)); true with Outside _ -> false) ->
              let c = canon c in
              let opt = (match[@warning "-4"] t with TOptional _ -> true | _ -> false) in
              let text = c.cname ^ (if opt then " | None" else "") in
              [ F.If (xp F.PIs [ value; F.None_ ], (if opt then store value else [ wrong text ]),
                      [ F.If (class_test env c value, store value, [ wrong text ]) ]) ]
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
            | TLiteral _ | TMaybe _ -> [ stuck ] in
        (is_ (pub k f.fname), body) in
      let others = List.concat_map (fun (c : cls) ->
          List.map (fun (m : meth) -> (is_ m.mname, [ unannotated ])) c.methods
          @ List.map (fun (q : const) -> (is_ q.kname, [ unannotated ])) c.classvars) mro in
      let dunder = F.And (xp (F.PCmp F.Lt0) [ int 4; F.Len nm ],
                          F.And (xp (F.PCmp F.Eq0) [ xp F.PSlice [ nm; int 0; int 2; F.None_ ]; str "__" ],
                                 xp (F.PCmp F.Eq0) [ xp F.PSlice [ nm; int (-2); F.None_; F.None_ ]; str "__" ])) in
      let fields = if all_dc then List.map field_case (layout k) else [] in
      let chain = List.fold_right (fun (t, body) rest -> [ F.If (t, body, rest) ]) (fields @ others) [ no_dict ] in
      (class_test env k v,
       if is_exc_class k || k.chost <> None || not all_dc then [ stuck ]
       else if k.frozen then [ frozen ]
       else if List.exists (fun (c : cls) -> c.frozen) mro then [ stuck ]
       else [ F.If (dunder, [ absent ], chain) ]) in
    push pre (List.fold_right (fun (t, body) rest -> F.If (t, body, [ rest ])) (List.map case ks) stuck);
    F.None_
  | Reflect ((("get" | "get_optional") as op), Some t), { ty = TClass c0; _ } :: _
    when (match t with
        | TInt | TBool | TFloat | TStr | TEnum _ -> true
        | TClass c -> plain_class c
        | (TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false) ->
    (* reflect.get(o, name, t) of a field of a plain type, as snakehead.reflect answers it on
       CPython: by the object's own class, the deepest first *)
    let vals = List.map (spill ctx pre) (vs ()) in
    let v = List.nth vals 0 and nm = List.nth vals 1 in
    let r = fresh ctx in
    let stuck = F.ExprStmt (F.Neg (F.Bool true)) in
    let rec below (k : cls) = canon k :: List.concat_map below (canon k).subclasses in
    let ks = List.filter (fun k -> try ignore (cls_index env k); true with Outside _ -> false) (below c0) in
    let ks = List.stable_sort (fun a b -> Int.compare (List.length (user_mro b)) (List.length (user_mro a))) ks in
    let is_ n = xp (F.PCmp F.Eq0) [ nm; str n ] in
    let type_err parts = raise_ (new_exc "TypeError" [ F.Format parts ]) in
    let case (k : cls) =
      let ci = cls_index env k in
      let absent = raise_ (new_exc "AttributeError" [ F.Format [ str ("'" ^ k.cname ^ "' object has no attribute '"); nm; str "'" ] ]) in
      let unannotated = type_err [ str "'"; nm; str ("' of '" ^ k.cname ^ "' has no class-body annotation: reflect.get() and reflect.set() read annotated fields (M5)") ] in
      let all_dc = List.for_all (fun (c : cls) -> c.dataclass) (user_mro k) in
      let field_case (f : field) =
        let cur = F.Field (v, ci, field_index k f) in
        let body =
          if not all_dc then (if may_be_unset k f then [ stuck ] else [ unannotated ])
          else if may_be_unset k f then [ stuck ]
          else
            (* the field's kind as the CPython module classifies it, and whether it may be None *)
            let kind, optional = match f.fty with
              | TInt -> (Some `Int, false) | TFloat -> (Some `Float, false) | TBool -> (Some `Bool, false)
              | TStr -> (Some `Str, false) | TFixed _ -> (Some `Fixed, false) | TEnum e -> (Some (`Enum e), false)
              | TClass c when plain_class c -> (Some `Class, false)
              | TOptional (TClass c) | TUnion [ TClass c; TNone ] | TUnion [ TNone; TClass c ] when plain_class c -> (Some `Class, true)
              | TClass _ | TOptional _ | TUnion _ | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TIter _ | TGen _
              | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TFunc _
              | TVar _ | TAny | TType _ | TLiteral _ | TMaybe _ -> (None, false) in
            match kind with
            | None -> [ stuck ]
            | Some kind ->
              let x = fresh ctx in
              let wrong = type_err [ str ("field '" ^ pub k f.fname ^ "' of '" ^ k.cname ^ "' holds a "); xp F.PTypeName [ F.Local x ];
                                     str ", not the type reflect.get() asked for (only an int converts, to a float: 4.2)" ] in
              let is_int = xp (F.PTypeIs 0) [ F.Local x ] and is_float = xp (F.PTypeIs 2) [ F.Local x ] in
              let give e = [ F.Assign (r, e) ] in
              let read = match t with
                | TInt -> [ F.If ((match kind with `Int | `Fixed -> is_int | `Float | `Bool | `Str | `Enum _ | `Class -> F.Bool false),
                                  give (F.Local x), [ wrong ]) ]
                | TFloat ->
                  [ F.If ((match kind with `Float | `Fixed -> is_float | `Int | `Bool | `Str | `Enum _ | `Class -> F.Bool false), give (F.Local x),
                          [ F.If ((match kind with `Int | `Fixed -> is_int | `Float | `Bool | `Str | `Enum _ | `Class -> F.Bool false),
                                  give (xp F.PFloatOf [ F.Local x ]), [ wrong ]) ]) ]
                | TBool -> [ F.If (xp (F.PTypeIs 1) [ F.Local x ], give (F.Local x), [ wrong ]) ]
                | TStr -> [ F.If (xp (F.PTypeIs 3) [ F.Local x ], give (F.Local x), [ wrong ]) ]
                | TEnum e -> [ (match kind with `Enum e' when e' == e -> F.Pass | `Enum _ | `Int | `Float | `Bool | `Str | `Fixed | `Class -> wrong) ]
                              @ (match kind with `Enum e' when e' == e -> give (F.Local x) | `Enum _ | `Int | `Float | `Bool | `Str | `Fixed | `Class -> [])
                | TClass c -> [ F.If ((match kind with `Class -> class_test env (canon c) (F.Local x) | `Int | `Float | `Bool | `Str | `Fixed | `Enum _ -> F.Bool false),
                                      give (F.Local x), [ wrong ]) ]
                | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _
                | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TFixed _ | TFunc _ | TVar _
                | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _ -> [ stuck ] in
              let none = type_err [ str ("field '" ^ pub k f.fname ^ "' of '" ^ k.cname ^ "' is None: read it with reflect.get_optional()") ] in
              let on_none = if op = "get_optional" && kind = `Class then give F.None_ else [ none ] in
              ignore optional;
              [ F.Assign (x, cur); F.If (xp (F.PTypeIs 4) [ F.Local x ], on_none, read) ] in
        (is_ (pub k f.fname), body) in
      let others = List.concat_map (fun (c : cls) ->
          List.map (fun (m : meth) -> (is_ m.mname, [ unannotated ])) c.methods
          @ List.map (fun (q : const) -> (is_ q.kname, [ unannotated ])) c.classvars) (user_mro k) in
      let dunder = F.And (xp (F.PCmp F.Lt0) [ int 4; F.Len nm ],
                          F.And (xp (F.PCmp F.Eq0) [ xp F.PSlice [ nm; int 0; int 2; F.None_ ]; str "__" ],
                                 xp (F.PCmp F.Eq0) [ xp F.PSlice [ nm; int (-2); F.None_; F.None_ ]; str "__" ])) in
      let chain = List.fold_right (fun (t, body) rest -> [ F.If (t, body, rest) ]) (List.map field_case (layout k) @ others) [ absent ] in
      (class_test env k v, if is_exc_class k || k.chost <> None then [ stuck ] else [ F.If (dunder, [ absent ], chain) ]) in
    push pre (F.Assign (r, F.None_));
    push pre (List.fold_right (fun (t, body) rest -> F.If (t, body, [ rest ])) (List.map case ks) stuck);
    F.Local r
  | Narrow t, [ a ] ->
    (* narrow(cls, x): x when it is a cls, else CPython's TypeError naming both *)
    let v = spill ctx pre (expr env ctx pre a) in
    let name = match t with
      | TInt -> "int" | TFloat -> "float" | TBool -> "bool" | TStr -> "str" | TList _ -> "list" | TDict _ -> "dict"
      | TClass c -> (canon c).cname
      | TBytes
      | TByteArray
      | TArray _
      | TNone
      | TTuple _
      | TTupleOf _
      | TOptional _
      | TIter _
      | TGen _
      | TCoro _
      | TJob _
      | TExecutor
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
      | TLiteral _ | TMaybe _ -> outside "narrow() to a %s" (ty_name t) in
    (* isinstance's: a bool is an int *)
    let test = if t = TInt then F.Or (type_test env TInt v, type_test env TBool v) else type_test env t v in
    push pre (F.If (test, [], [ raise_ (new_exc "TypeError" [ F.Format [ str ("expected " ^ name ^ ", got "); xp F.PTypeName [ v ] ] ]) ]));
    v
  | FrozenSetOf, [ a ] ->
    (* a set underneath (its type keeps it from changing; a set is not printed) *)
    xp F.PSetOf [ expr env ctx pre a ]
  | RangeLast, _ -> (
    (* start + (stop - start - sign) // step * step: the last value range(start, stop, step) gives *)
    match List.map (spill ctx pre) (vs ()) with
    | [ a; z; st ] ->
      let bin o x y = xp (F.PBin o) [ x; y ] in
      let sgn = F.IfExp (xp (F.PCmp F.Gt0) [ st; int 0 ], int 1, int (-1)) in
      bin F.Add a (bin F.Mult (bin F.FloorDiv (bin F.Sub (bin F.Sub z a) sgn) st) st)
    | _ -> outside "RangeLast")
  | WrapFixed k, [ _ ] -> wrap_fixed k (List.hd (vs ()))
  | PowMod, [ _; _; _ ] -> (
    match vs () with
    | [ a; b; m ] ->
      (* pow(a, b, m): square and multiply; a negative b with the inverse of a modulo |m| (the
         extended Euclid), CPython's ValueError when there is none *)
      let a = spill ctx pre a and b = spill ctx pre b and m = spill ctx pre m in
      let r = fresh ctx and base = fresh ctx and e = fresh ctx in
      let bin op x y = xp (F.PBin op) [ x; y ] in
      push pre (F.If (xp (F.PCmp F.Eq0) [ m; int 0 ], [ raise_ (new_exc "ValueError" [ str "pow() 3rd argument cannot be 0" ]) ], []));
      push pre (F.Assign (r, int 1));
      push pre (F.Assign (base, bin F.Mod a m));
      push pre (F.Assign (e, b));
      let mm = fresh ctx and or_ = fresh ctx and rr = fresh ctx and os = fresh ctx and ss = fresh ctx and q = fresh ctx and t = fresh ctx in
      let l x = F.Local x in
      push pre (F.If (xp (F.PCmp F.Lt0) [ b; int 0 ],
                      [ F.Assign (mm, xp F.PAbs [ m ]);
                        F.Assign (or_, bin F.Mod a (l mm)); F.Assign (rr, l mm); F.Assign (os, int 1); F.Assign (ss, int 0);
                        F.While (xp (F.PCmp F.NotEq) [ l rr; int 0 ],
                                 [ F.Assign (q, bin F.FloorDiv (l or_) (l rr));
                                   F.Assign (t, l rr); F.Assign (rr, bin F.Sub (l or_) (bin F.Mult (l q) (l rr))); F.Assign (or_, l t);
                                   F.Assign (t, l ss); F.Assign (ss, bin F.Sub (l os) (bin F.Mult (l q) (l ss))); F.Assign (os, l t) ]);
                        F.If (xp (F.PCmp F.NotEq) [ l or_; int 1 ],
                              [ raise_ (new_exc "ValueError" [ str "base is not invertible for the given modulus" ]) ], []);
                        F.Assign (base, bin F.Mod (bin F.Mod (l os) (l mm)) m);
                        F.Assign (e, xp F.PNeg [ b ]) ], []));
      push pre (F.While (xp (F.PCmp F.Gt0) [ F.Local e; int 0 ],
                         [ F.If (xp (F.PCmp F.Eq0) [ bin F.BitAnd (F.Local e) (int 1); int 1 ],
                                 [ F.Assign (r, bin F.Mod (bin F.Mult (F.Local r) (F.Local base)) m) ], []);
                           F.Assign (base, bin F.Mod (bin F.Mult (F.Local base) (F.Local base)) m);
                           F.Assign (e, bin F.RShift (F.Local e) (int 1)) ]));
      bin F.Mod (F.Local r) m
    | _ -> assert false)
  | StoreFixed F64, [ _ ] -> xp F.PToFloat [ List.hd (vs ()) ]
  | StoreFixed F32, [ _ ] -> F.Call (F.Func (fidx env KF32), [ List.hd (vs ()) ])
  | RandomSeed, [ _ ] ->
    let n = spill ctx pre (List.hd (vs ())) in
    List.iter (push pre) (mt_seed env ctx n);
    F.None_
  | RandomRandom, [] ->
    (* genrand_res53: two words, 27 and 26 bits, as a float in [0, 1) *)
    let a = fresh ctx and b2 = fresh ctx in
    List.iter (push pre) (mt_next env ctx a);
    List.iter (push pre) (mt_next env ctx b2);
    xp F.PTrueDiv [ addi (muli (shr (F.Local a) 5) (zi "67108864")) (shr (F.Local b2) 6); zi "9007199254740992" ]
  | Runtime, _ -> runtime env ctx pre x b args order vs
  | ThirdPartyNotices, [] -> (
    (* the runtime's notices, which a program without hosts' notices returns, as CPython's copy *)
    match !notices_text with Some t -> str t | None -> outside "the built-in notices (no runtime notices given)")
  | ((RandomRandom | RandomSeed | ThirdPartyNotices | DictView _ | DictSet | StrOf | ReprOf | EnumName | EnumValue | EnumOf _ | EnumNamed _ | StoreFixed _ | WrapFixed _ | PowMod | Hash _ | IterOp _ | FrozenSetOf | AnyBox | AnyIs _ | AnyGet _ | Narrow _ | JobSubmit | JobOp _ | ExecutorNew | Reflect _ | Dyn _ | DynTo _) as k), _ -> outside "the built-in %s" (bk_name { b with bk = k })

(* A call with its arguments in parameter order, evaluated in the order given (the defaults
   left out of it after). *)
let rec call env ctx pre (x : expr) callee args order =
  let direct k = let f = fidx env k in ordered env ctx pre (fun xs -> F.Call (F.Func f, xs)) args order (Some f) in
  match callee with
  | Generic (f, tys) -> call env ctx pre x (Func (mono f (resolve_targs f tys args))) args order
  | GenericMethod (m, tys) when m.mmono <> [] -> call env ctx pre x (Method (mono_m m (recv_targs args @ tys))) args order
  | Method m when m.mmono <> [] -> call env ctx pre x (Method (mono_m m (recv_targs args))) args order
  | GenericMethod (m, tys) when not (List.mem_assq m !inst_binds) ->
    call env ctx pre x (Method (method_instance m (List.map subst_binds tys))) args order
  | GenericMethod (m, _) when List.mem_assq m !inst_binds -> call env ctx pre x (Method m) args order
  | GenericMethod (m, _) when constrained_method m && m.mmono = [] -> outside "a constrained method's type arguments"
  | GenericMethod (m, _) -> call env ctx pre x (Method m) args order
  | Method m when method_by_args m args != m -> call env ctx pre x (Method (method_by_args m args)) args order
  | Method m when List.mem_assq m !inst_binds ->
    (* a constrained method's copy: called directly (C++'s template is never virtual) *)
    if m.moverrides <> [] then outside "an overridden constrained method";
    direct (KMeth m)
  | Method m when constrained_method m && m.mmono = [] -> outside "a constrained method's type arguments"
  | Func ({ extern = Some h; _ }) when !host_on -> ordered env ctx pre (host_called env h) args order None
  | Method ({ mhost = Some h; _ }) when !host_on -> ordered env ctx pre (host_called env h) args order None
  | Func f ->
    if f.extern <> None then outside "a host function (%s)" f.name;
    direct (KFunc f)
  | Method m ->
    if m.mhost <> None then outside "a host method";
    if generated m then direct (KMeth m)
    (* a Protocol's property: a field of the object's class, or a property of it *)
    else if (canon m.mcls).ckind = CKProtocol && is_property m && List.length args = 1 && protocol_classes env m.mname <> [] then
      protocol_read env ctx pre (expr env ctx pre (List.hd args)) m.mname (fun o -> Some (F.X (F.XInvoke (mname env m.mname), [ o ])))
    else if m.mvirtual || m.moverrides <> [] || (canon m.mcls).subclasses <> [] then
      ordered env ctx pre (fun xs -> F.X (F.XInvoke (mname env m.mname), xs)) args order None
    else direct (KMeth m)
  | Super m -> direct (KMeth m)
  | Ctor (c, _) when (match (canon c).ckind with CKErased _ -> true | (CKPlain | CKNamedTuple | CKTypedDict _ | CKProtocol) -> false) -> (
    (* a Protocol's wrapper of a conforming object: the object itself, as CPython keeps it *)
    match args with [ a ] -> expr env ctx pre a | _ -> outside "a Protocol wrapper")
  | Ctor (c, _) when is_typeddict c ->
    (* the keys given, in the order given, and their values; a missing key's field None *)
    let c = canon c in
    let ci = cls_index env c in
    let names = List.map (fun i -> str (List.nth (layout c) i).fname) order in
    let lead = if field_offset c = 1 then [ xp F.PList [] ] else [] in
    ordered env ctx pre (fun xs -> F.Call (F.Ctor (ci, 0), lead @ xs @ [ F.ListLit (F.TNone, names) ])) args order None
  | Ctor (c, site) ->
    let lead = match[@warning "-4"] Hashtbl.find_opt exception_sites site with Some (Leading k) -> Some k | _ -> None in
    direct (KCtor (canon c, List.length args, lead, c.targs))
  | Builtin b ->
    (* with 64-bit ints, int arithmetic wraps (abs, round(n, -k), math's int functions, sum of
       ints); a conversion (int() of a float or a str) does not *)
    let ints = List.for_all (fun (a : expr) -> match[@warning "-4"] a.ty with
        | TInt | TBool | TFixed _ -> true
        | TList TInt -> (match[@warning "-4"] b.info.bcall with CFunc f -> String.starts_with ~prefix:"snakehead::sum" f | _ -> false)
        | _ -> false) args in
    keep_fixed (if x.ty = TInt && ints then TInt else TNone) (builtin env ctx pre x b args order)
