(* SPDX-License-Identifier: MIT *)
(* Checking what makes an iterator: iter(), next(), reversed(), map(), zip(), enumerate(), filter(), and frozenset. *)

open Hir
open Context
open Types
open Builtins
open Check_base
open Check_tools
open Check_comprehensions
open Check_dunders
open Check_functions
open Check_arguments
open Check_calls
module A = H1.Tree
module W = H1.Walk

(* [x] where an Iterator is written, or a value of another type *)
let as_iterator ty (x : expr) =
  (match ty with
   (* (what the compiler writes of such a method that a class below overrides gives its call on) *)
   | TIter t when iterable_only x && not (match fctx.meth with Some m -> m.mloc = x.loc | None -> false) -> error x.loc "expected Iterator[%s], got Iterable[%s]: write -> Iterator[%s] for the generator's result" (ty_name t) (ty_name t) (ty_name t)
   | _ -> ());
  x

let next_default ~float y (d : expr) =
  if float && y = TFloat && d.ty = TInt then expect_ty d.loc ~target:y d
  (* (beside items that may be anything the default is one of those, in dynamic code) *)
  else if y = TAny && d.ty <> TAny && dynamic_now () && dyn_boxable [ d ] then to_any d.loc d
  else d

(* The first iterable of a generator expression whose default is evaluated after it: the
   statements holding what it is made of, and the iterable of those (range(a, b) of two locals).
   An iterator made here cannot be held: the loop closes the one it makes itself. *)
let hold_iterable fs hold (it : A.expr) =
  let rec plain (x : expr) = match x.e with
    | Local _ | Self -> true
    | Field (o, _, _) -> plain o
    | NotNone (y, _) | NarrowedAs (y, _, _, _) -> plain y
    | _ -> false in
  let rec go (e : A.expr) : stmt list * A.expr =
    match e.desc with
    | A.Constant _ -> ([], e)
    | A.UnaryOp (_, { desc = A.Constant _; _ }) -> ([], e)
    | A.Call (({ desc = A.Name (n, _); _ } as f), args, kws)
      when builtin_name fs n && List.mem n [ "range"; "enumerate"; "zip"; "reversed" ]
           && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws ->
      let args = List.map go args in
      let kws = List.map (fun (k : A.keyword) -> let s, value = go k.value in (s, { k with value })) kws in
      (List.concat_map fst args @ List.concat_map fst kws, { e with desc = A.Call (f, List.map snd args, List.map snd kws) })
    | A.Call (({ desc = A.Attribute (o, (("keys" | "values" | "items") as m)); _ } as f), [], [])
      when (match (check_expr fs o).ty with TDict _ -> true | _ -> false) ->
      let s, o = go o in
      (s, { e with desc = A.Call ({ f with desc = A.Attribute (o, m) }, [], []) })
    | _ ->
      let x = check_expr fs e in
      match x.ty with
      | TInt | TBool | TList _ | TDict _ | TTuple _ | TTupleOf _ | TStr | TBytes | TByteArray | TArray _ | TSet _ | TFrozenSet _ ->
        let v, s = hold "iterable" e.loc x in
        ([ s ], a_name v.vname e.loc)
      | (TIter _ | TGen _) when plain x ->
        let v, s = hold "iterable" e.loc x in
        ([ s ], a_name v.vname e.loc)
      | t ->
        error e.loc "next() of a generator expression over this %s with a default that is not a constant or a local of this function alone is not supported yet (CPython evaluates the default after the iterable): assign the iterator to a variable first" (ty_name t) in
  go it

(* next(e for x in xs if c), with a default or not: the loops, left at the first element (kept in
   the comprehension's hidden list). CPython evaluates the first iterable, then the default, then
   runs the loops: where the default could tell, what the iterable is made of is held first
   (hold_iterable). *)
let next_of_genexp fs ~float loc (g : A.expr) (x : A.expr) (gens : A.comprehension list) (d : A.expr option) =
  no_super_in_genexp g;
  let first, others = match gens with f :: r -> (f, r) | [] -> assert false in
  let hold what l e = hold_hidden fs loc what l e in
  (* a default no iterable can change: a constant, or a local only this function assigns *)
  let rec constant (d : A.expr) = match d.desc with
    | A.Constant _ -> true
    | A.UnaryOp (_, x) -> constant x
    | _ -> false in
  let rec binds n (e : A.expr) =
    (match e.desc with A.NamedExpr (t, _) -> (match t.desc with A.Name (m, _) -> m = n | _ -> false) | _ -> false)
    || List.exists (binds n) (W.children e) in
  let empty (d : A.expr) = match d.desc with A.List [] | A.Dict ([], []) -> true | _ -> false in
  let own_local (d : A.expr) = match d.desc with
    | A.Name (n, _) -> (
      match lookup_local fs n with
      | Some v ->
        v.vglobal = None && not v.boxed && not (Hashtbl.mem fs.cells n) && not (List.mem n fs.nonlocals)
        && (match !top_scope with Some t -> t != fs | None -> true) && not (binds n first.iter)
      | None -> false)
    | _ -> false in
  let before, d', iter = match d with
    | None -> ([], None, first.iter)
    | Some d when constant d || empty d -> ([], None, first.iter)
    | Some d ->
      let held, iter = if own_local d then ([], first.iter) else hold_iterable fs hold first.iter in
      let e = check_expr fs d in
      if e.ty = TNone then (held @ [ mk_stmt (ExprStmt e) loc ], Some (mk None_ TNone d.loc), iter)
      else
        let v, s = hold "default" d.loc e in
        (held @ [ s ], Some (mk (Local v) e.ty d.loc), iter) in
  let pre, name = desugar_comp fs ~expected:None loc `First [ x ] (as_genexp ({ first with iter } :: others)) in
  let pre = before @ pre in
  let res = Hashtbl.find fs.vars name in
  let first = mk (Local res) res.vty loc in
  let y = match res.vty with TList t -> t | t -> t in
  let some = mk (Compare (A.Gt, call_builtin Len TInt loc [ first ], mk (Int 0L) TInt loc)) TBool loc in
  let d' = match d with
    | Some d when constant d -> Some (check_expr fs d)
    | Some d when empty d -> Some (check_expr fs ~expected:y d)   (* of the elements' type *)
    | _ -> d' in
  match d' with
  | None ->
    let stop = Exceptions.find "StopIteration" in
    let e = call_rt (runtime ~allocates:(Some "allocates a StopIteration") ~level:Heap
                       (CFunc "snakehead::exception_with<snakehead::StopIteration>")) (TClass stop) loc [] in
    let v, s = hold "next" loc (mk (Index (first, mk (Int 0L) TInt loc)) y loc) in
    mk (Comp (pre @ [ mk_stmt (If (mk (Not some) TBool loc, [ mk_stmt (Raise (Some e, None)) loc ], [])) loc; s ], v)) y loc
  | Some d' ->
    let d' = next_default ~float y d' in
    let ty = if equal_ty d'.ty y || (match (d'.ty, y) with TClass a, TClass b -> subclass a b | _ -> false) then y
      else if d'.ty = TNone && is_reference y then TOptional y
      else union_ty d'.loc [ (g.loc, y); (d'.loc, d'.ty) ] in
    (* a loop over the element, if any: xs[0] could raise, for all the compiler knows *)
    let v, s = hold_hidden fs loc ~ty "next" loc (expect_ty d'.loc ~target:ty d') in
    let e = new_var (Hidden.part "found" loc) y in
    Hashtbl.replace fs.vars e.vname e;
    let found = mk_stmt (Assign (v, expect_ty loc ~target:ty (mk (Local e) y loc))) loc in
    mk (Comp (pre @ [ s; mk_stmt (ForList (e, first, [ found ])) loc ], v)) ty loc

(* [float]: where a float is expected, so an int default is converted to one, as an int there is *)
let builtin_next fs ?(float = false) loc (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "next() takes no keyword arguments";
  let g, d = match args with
    | [ g ] -> (g, None)
    | [ g; d ] -> (g, Some d)
    | _ -> error loc "next() takes a generator and maybe a default" in
  match g.desc with
  | A.Comp (`Gen, [ x ], gens) when not (dynamic_now ()) -> next_of_genexp fs ~float loc g x gens d
  | _ ->
  (match g.desc with A.Comp (`Gen, _, _) -> Hashtbl.replace used_up (!cur_mod, g.loc) () | _ -> ());   (* (dynamic code's: a generator that no one else has) *)
  let g' = check_expr fs g in
  if iterable_only g' then error g.loc "next() takes an Iterator, and this is an Iterable: write -> Iterator[T] for the generator's result (mypy refuses it too)";
  match (g'.ty, d) with
  | TClass c, None when Dunders.find g'.ty "__next__" <> None ->
    let twin = then_close "__next__" in
    dunder_of fs loc g' c (if unnamed_file g' && Dunders.find g'.ty twin <> None then twin else "__next__") [] ~order:[ 0 ]
  | _ ->
  let g' = match g'.ty with
    (* next(open(p), d): its first line, the file closed before it is given *)
    | TClass c when unnamed_file g' && find_method c (then_close "first") <> None ->
      let m = Option.get (find_method c (then_close "first")) in
      mk (Call (Method m, [ g' ], [ 0 ])) (member_ty c m.msig.ret) g'.loc
    | _ -> Option.value (iterated_object fs loc g') ~default:g' in
  if dyn_any [ g' ] || (match g'.ty with TClass _ -> dyn_boxable [ g' ] | _ -> false) then dyn "next" TAny loc (g' :: List.map (fun d -> as_bound (check_any fs d)) (Option.to_list d)) else
  let y = match g'.ty with
    | TIter y | TGen (y, _, _) -> y
    | t -> error g.loc "next() of a %s is not supported (only of a generator or an object with __next__)" (ty_name t) in
  match d with
  | None -> call_builtin (GenOp "next") y loc [ g' ]
  | Some d ->
    let d' = next_default ~float y (check_expr fs ~expected:y d) in
    if equal_ty d'.ty y || (d'.ty = TNone && is_reference y) then
      call_builtin (GenOp "next_or") (if equal_ty d'.ty y then y else TOptional y) loc [ g'; d' ]
    else begin
      (* a default of another type: the union of the two, as mypy gives (`int | None`); the
         runtime returns the default's type, the union *)
      let r = union_ty d.loc [ (g.loc, y); (d.loc, d'.ty) ] in
      if equal_ty r y then call_builtin (GenOp "next_or") y loc [ g'; expect_ty d.loc ~target:y d' ]
      else begin
        (match r with
         | TUnion _ -> ()
         | _ -> error d.loc "a default of type %s for a generator of %s is not supported (give one of type %s)" (ty_name d'.ty) (ty_name y) (ty_name y));
        call_builtin (GenOp "next_or") r loc [ g'; expect_ty d.loc ~target:r d' ]
      end
    end

(* iter(x): a list's or a str's iterator, or the generator itself *)
let builtin_iter fs loc (args : A.expr list) (kws : A.keyword list) =
  match simple_args fs loc "iter" args kws 1 with
  | [ ({ ty = TIter _ | TGen _; _ } as g) ] -> g
  | [ x ] -> { (fst (iter_source fs x)) with loc }
  | _ -> assert false

(* reversed(xs) of a list or a str; reversed(range(...)) only in a for loop (check_for) *)
let builtin_reversed fs loc (args : A.expr list) (kws : A.keyword list) =
  (match args with
   | [ { desc = A.Call ({ desc = A.Name ("range", _); _ }, _, _); _ } ] when builtin_name fs "range" ->
     error loc "reversed(range(...)) is supported only in a for loop"
   | _ -> ());
  match List.map (fun (x : expr) -> match x.ty with TDictView _ -> x | TDict _ -> dict_keys_view x | _ -> as_seq x) (simple_args fs loc "reversed" args kws 1) with
  | [ ({ ty = TDictView (w, k, v); _ } as x) ] ->
    (* a dict view, from its last entry, live as CPython's reverse iterator *)
    call_rt (runtime ~allocates:(Some "allocates an iterator") (CFunc "snakehead::reversed_view")) (TIter (dview_elt w k v)) loc [ x ]
  | [ ({ ty = TList t; _ } as x) ] -> call_builtin (IterOp "reversed") (TIter t) loc [ x ]
  | [ ({ ty = TStr; _ } as x) ] ->
    let chars = call_rt_ (method_fact ~allocates:(Some "allocates a list") ~writes:false ~fails:false "chars") (TList TStr) x.loc [ x ] [ 0 ] in
    call_builtin (IterOp "reversed") (TIter TStr) loc [ chars ]
  | [ ({ ty = TClass c; _ } as x) ] when Dunders.find x.ty "__reversed__" <> None -> dunder_iter fs ~name:"__reversed__" loc x c
  | [ { ty = TIter _ | TGen _; _ } ] -> error loc "reversed() of an iterator: it has no end to start from (CPython: TypeError)"
  | [ x ] -> error loc "reversed() of a %s is not supported yet (of a list, a str or a dict it is)" (ty_name x.ty)
  | _ -> assert false

(* The function map() or filter() calls, of the sources' element types [elts]: a function
   value, a lambda, or a built-in of one argument (map(str, xs)) as the lambda calling it *)
let iter_fn fs which (elts : ty list) (f : A.expr) =
  let builtin = builtin_name fs in
  let lambda body =
    let x = { A.name = Hidden.key; annotation = None; aloc = f.loc } in
    let args = { A.posonlyargs = []; args = [ x ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
    A.mk (A.Lambda (args, body (A.mk (A.Name (Hidden.key, A.Made)) f.loc))) f.loc in
  let f' = match f.desc with
    | A.Name (n, _) when builtin n && List.length elts = 1
                    && List.mem n [ "len"; "abs"; "str"; "int"; "float"; "ord"; "chr"; "repr"; "bool"; "round"; "hash"; "hex"; "bin"; "oct" ] ->
      lambda (fun x -> A.mk (A.Call (f, [ x ], [])) f.loc)
    | A.Attribute ({ desc = A.Name ("str", _); _ }, m) when builtin "str" && List.length elts = 1 ->
      lambda (fun x -> A.mk (A.Call (A.mk (A.Attribute (x, m)) f.loc, [], [])) f.loc)
    | _ -> f in
  let x = match f'.desc with
    | A.Lambda _ -> check_expr fs ~expected:(TFunc (elts, TVar "R'")) f'
    | _ -> callable_wanted fs ~expected:(TFunc (elts, TVar "R'")) (check_expr fs f') in
  match x.ty with
  | TFunc (ps, r) when List.length ps = List.length elts && List.for_all2 equal_ty ps elts -> (x, r)
  | TVar n when !Implicit.active && Implicit.is_placeholder x.ty && Hashtbl.mem Implicit.placeholders n -> (
    (* a function whose types are inferred: its instance for the elements *)
    match Hashtbl.find Implicit.placeholders n with
    | Implicit.PFunc k -> let r = (Hashtbl.find Implicit.fvalues k).fv_call f.loc elts in ({ x with ty = TFunc (elts, r) }, r)
    | _ -> error f.loc "%s() needs a function here" which)
  | t ->
    error f.loc "%s() needs a function of %s here (this is %s)" which
      (String.concat ", " (List.map ty_name elts)) (ty_name t)

(* The iterators of the sources [xs] of zip(), map() and enumerate(), and what [build] makes of them, with [after]
   that is evaluated after them too (enumerate()'s start). CPython evaluates every argument before it takes the first
   iterator: where that runs an object's __iter__, what comes after the object is held in locals first. [first]: what
   [build] makes that is evaluated before them all (map()'s function). *)
let with_iterators fs loc ?(after = []) (xs : expr list) (build : first:(expr -> expr) -> (expr * ty) list -> expr list -> expr) =
  let runs (x : expr) = match x.ty with TClass _ -> Dunders.find x.ty "__iter__" <> None | _ -> false in
  let still (x : expr) = match x.e with
    | Local _ | Self | Int _ | Float _ | Str _ | Bytes _ | Bool _ | None_ | Const _ | FuncRef _ -> true
    | _ -> false in
  let rec out_of_order = function
    | x :: rest -> (runs x && not (List.for_all still (rest @ after))) || out_of_order rest
    | [] -> false in
  if not (out_of_order xs) then build ~first:Fun.id (List.map (iter_source fs) xs) after
  else begin
    let held = ref [] in
    let hold (x : expr) =
      if (match x.e with Int _ | Float _ | Str _ | Bytes _ | Bool _ | None_ | Const _ -> true | _ -> false) then x
      else begin
        let v, s = hold_hidden fs loc "source" x.loc x in
        held := s :: !held;
        mk (Local v) x.ty x.loc
      end in
    let xs = List.map hold xs in
    let after = List.map hold after in
    let early = ref [] in
    let first (x : expr) = match x.e with
      | Closure _ -> x
      | _ when still x -> x
      | _ -> let v, s = hold_hidden fs loc "function" x.loc x in early := s :: !early; mk (Local v) x.ty x.loc in
    let made = build ~first (List.map (iter_source fs) xs) after in
    let v, s = hold_hidden fs loc "sources" loc made in
    mk (Comp (!early @ List.rev (s :: !held), v)) made.ty loc
  end

(* map(f, xs, ...): an iterator of f of each source's next element, until one ends *)
let builtin_map fs loc (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "map() takes no keyword arguments";
  match args with
  | f :: (_ :: _ as sources) ->
    (* CPython evaluates the function, then the sources, then takes their iterators *)
    with_iterators fs loc (List.map (check_expr fs) sources) (fun ~first sources _ ->
        let fx, r = iter_fn fs "map" (List.map snd sources) f in
        if r = TNone then error f.loc "map() of a function that returns None is not supported";
        let fx_first = first fx :: List.map fst sources in
        (* the function is evaluated first: argument 0 *)
        call_builtin (IterOp "map") (TIter r) loc fx_first)
  | _ -> error loc "map() takes a function and at least one iterable"

(* zip(xs, ys, ...): an iterator of tuples of the sources' elements, until one ends *)
let builtin_zip fs loc (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "zip() takes no keyword arguments here (strict= is not supported yet)";
  if args = [] then error loc "zip() takes at least one iterable here";
  with_iterators fs loc (List.map (check_expr fs) args) @@ fun ~first:_ sources _ ->
  List.iter (fun ((x : expr), t) -> if t = TNone then error x.loc "None in this tuple needs a type: annotate the variable, with T | None in its place (x: tuple[str, int | None] = ...)") sources;
  call_builtin (IterOp "zip") (TIter (TTuple (List.map snd sources))) loc (List.map fst sources)

(* enumerate(xs, start=0): an iterator of (count, element) pairs. A for loop over it (and a
   comprehension) is a loop over xs with a count instead (check_for_), which makes no
   iterator. *)
let builtin_enumerate fs loc (args : A.expr list) (kws : A.keyword list) =
  let src, start = match (args, kws) with
    | [ s ], [] -> (s, None)
    | [ s; st ], [] -> (s, Some st)
    | [ s ], [ { A.arg = Some "start"; value; _ } ] -> (s, Some value)
    | _ -> error loc "enumerate() takes an iterable and a start (an int)" in
  let src = check_expr fs src in
  let st = match start with
    | None -> mk (Int 0L) TInt loc
    | Some e -> int_arg fs e "enumerate()'s start must be an int" in
  with_iterators fs loc ~after:[ st ] [ src ] (fun ~first:_ sources after ->
      let s, t = List.hd sources in
      call_builtin (IterOp "enumerate") (TIter (TTuple [ TInt; t ])) loc (s :: after))

(* what filter() can take as true or false *)
let truth_testable loc t =
  Dunders.check_truth loc t;
  match t with
  | TClass _ | TOptional (TClass _) when Dunders.truth (match t with TOptional t -> t | t -> t) <> None ->
    error loc "filter() testing a %s by its __bool__ or __len__ is not supported yet: write a comprehension with an if" (ty_name t)
  | TBool | TInt | TFloat | TStr | TBytes | TByteArray | TArray _ | TList _ | TDict _ | TSet _ | TOptional _ | TClass _ -> ()
  | t -> error loc "filter() testing a %s as true or false is not supported yet" (ty_name t)

(* filter(f, xs): an iterator of the elements f finds true; filter(None, xs) of those true *)
let builtin_filter fs loc (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "filter() takes no keyword arguments";
  match args with
  | [ { desc = A.Constant A.None_; _ }; src ] ->
    let s, t = iter_source fs (check_expr fs src) in
    truth_testable src.loc t;
    call_builtin (IterOp "filter_true") (TIter t) loc [ s ]
  | [ f; src ] ->
    let s, t = iter_source fs (check_expr fs src) in
    let fx, r = iter_fn fs "filter" [ t ] f in
    truth_testable f.loc r;
    call_builtin (IterOp "filter") (TIter t) loc [ fx; s ]
  | _ -> error loc "filter() takes a function (or None) and an iterable"

(* -- frozenset ------------------------------------------------------------------------- *)

(* frozenset(xs) of a list, a set, a frozenset, a generator expression or an iterator *)
let builtin_frozenset fs ?expected loc (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "frozenset() takes no keyword arguments";
  match args with
  | [] -> (
    match expected with
    | Some (TFrozenSet t) -> call_builtin FrozenSetOf (TFrozenSet t) loc [ call_builtin_ SetLit (TSet t) loc [] [] ]
    | _ -> error loc "an empty frozenset needs a type: annotate the variable (s: frozenset[int] = frozenset())")
  | [ a ] -> (
    let expected_list = match expected with Some (TFrozenSet t) -> Some (TList t) | _ -> None in
    let x = check_expr fs ?expected:expected_list (as_list_arg fs a) in
    no_any x "passing it to frozenset()";
    let x = as_seq x in
    match x.ty with
    | TFrozenSet _ -> x   (* CPython gives the frozenset itself *)
    | TStr ->   (* its code points *)
      let chars = call_rt_ (method_fact ~allocates:(Some "allocates a list") ~writes:false ~fails:false "chars") (TList TStr) x.loc [ x ] [ 0 ] in
      call_builtin FrozenSetOf (TFrozenSet TStr) loc [ chars ]
    | TList t | TSet t ->
      require_hashable `Elt a.loc t;
      call_builtin FrozenSetOf (TFrozenSet t) loc [ x ]
    | t -> error a.loc "frozenset() of a %s is not supported yet" (ty_name t))
  | _ -> error loc "frozenset() takes at most one argument"

(* A frozenset's methods: union, intersection, difference, symmetric_difference of one
   other, issubset, issuperset, isdisjoint *)
let frozenset_method fs loc (b : expr) t attr (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "%s() takes no keyword arguments" attr;
  let other () = match args with
    | [ a ] -> expect_ty a.loc ~target:(TFrozenSet t) (check_expr fs ~expected:(TFrozenSet t) a)
    | _ -> error loc "frozenset.%s() takes one frozenset here" attr in
  let op o = let y = other () in mk (Arith (o, b, y)) b.ty loc in
  let cmp o = let y = other () in mk (Compare (o, b, y)) TBool loc in
  match attr with
  | "union" -> op A.BitOr
  | "intersection" -> op A.BitAnd
  | "difference" -> op A.Sub
  | "symmetric_difference" -> op A.BitXor
  | "issubset" -> cmp A.LtE
  | "issuperset" -> cmp A.GtE
  | "isdisjoint" -> let y = other () in call_rt (runtime ~allocates:nothing (CFunc "snakehead::frozenset_isdisjoint")) TBool loc [ b; y ]
  | "copy" when args = [] -> b
  | _ -> error loc "frozenset.%s() is not supported" attr

(* g.send(x), g.throw(e), g.close() of a generator *)
let generator_method_call fs loc (b : expr) (y : ty) (t : ty) attr (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "%s() takes no keyword arguments" attr;
  match (attr, args, t) with
  | ("throw" | "close"), _, TIter _ when dynamic_now () -> method_by_name fs loc (to_any loc b) attr args kws
  | ("throw" | "close"), _, TIter _ ->
    error loc "an Iterator has no %s(): annotate the generator Generator[Y, S, R]" attr
  | "close", [], _ when dynamic_now () -> method_by_name fs loc (to_any loc b) attr args kws   (* (it gives what the generator returned) *)
  | "close", [], _ -> call_builtin (GenOp "close") TNone loc [ b ]
  | "send", [ a ], TGen (_, s, _) ->
    let x = expect_ty a.loc ~target:s (check_expr fs ~expected:s a) in
    call_builtin (GenOp "send") y loc [ b; x ]
  | "send", [ _ ], _ -> error loc "send() needs the generator's send type: annotate it Generator[Y, S, R]"
  | "throw", [ a ], _ ->
    let x = match a.desc with
      | A.Name (n, _) when (match Hashtbl.find_opt fs.menv.globals n with Some (GClass _) -> lookup_local fs n = None | _ -> false) ->
        check_expr fs { a with desc = A.Call (a, [], []) }   (* g.throw(Stop): an instance of it *)
      | _ -> check_expr fs a in
    (match x.ty with
     | TClass c when subclass c (base_exception fs.menv) -> ()
     | t -> error a.loc "throw() takes an exception, not a %s" (ty_name t));
    call_builtin (GenOp "throw") y loc [ b; x ]
  | _ -> error loc "%s.%s() with %d argument(s) is not supported" (ty_name t) attr (List.length args)
