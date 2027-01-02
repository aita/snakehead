(* SPDX-License-Identifier: MIT *)
(* Checking what calls a special method (Dunders): `x[k]`, len(), truth, iteration, `op=`; and TypedDict's items. *)

open Hir
open Types
open Narrow
open Builtins
open Decl
open Check_base
open Check_tools
open Check_names
open Check_comprehensions
open Check_inferred
module A = H1.Tree
module W = H1.Walk

let by_operand (c : cls) name (t : ty) =
  let n = Printf.sprintf "_%s_by_%s" (String.sub name 2 (String.length name - 4))
      (match t with TClass k -> k.cname | TInt -> "int" | TFloat -> "float" | _ -> "") in
  if find_method c n = None then None else Some n

(* The generator that Iterclass gave the class of [x]; of one whose __next__ has no hint, what it yields is inferred *)
let iterated_object fs loc (x : expr) =
  match iterate_object x with
  | Some ({ e = Call (Method m, [ _ ], _); _ } as it) when implicit_meth m -> Some { it with ty = instantiate_method fs loc m [] }
  | it -> it

(* An iterable as what map() and filter() take: an iterator over a list or a str (its code
   points), or a generator itself; one held elsewhere (a local, a field) is borrowed, so that
   closing the map leaves it open, as CPython leaves an object something else refers to. *)
let rec iter_source fs (x : expr) : expr * ty =
  no_any x "iterating it";
  match x.ty with
  | TDictView (w, k, v) ->
    (* a dict view: the dict's own iterator, live as CPython's (RuntimeError when the dict
       changes size between two steps) *)
    let t = dview_elt w k v in
    (call_rt (runtime ~allocates:(Some "allocates an iterator") (CFunc "snakehead::iter_view")) (TIter t) x.loc [ x ], t)
  | _ ->
  let x = match x.ty with
    | TTuple (t :: rest) when List.for_all (equal_ty t) rest -> items_taken fs x
    | _ -> as_seq x in
  match x.ty with
  | TList t -> (call_builtin (IterOp "iter") (TIter t) x.loc [ x ], t)
  | TStr ->
    let chars = call_rt_ (method_fact ~allocates:(Some "allocates a list") ~writes:false ~fails:false "chars") (TList TStr) x.loc [ x ] [ 0 ] in
    (call_builtin (IterOp "iter") (TIter TStr) x.loc [ chars ], TStr)
  | TIter t | TGen (t, _, _) -> (
    match x.e with
    | Local _ | Field _ | Self -> (call_builtin (IterOp "borrow") (TIter t) x.loc [ x ], t)
    | _ -> (x, t))
  | TClass c when Dunders.find x.ty "__iter__" <> None ->
    let it = dunder_iter fs x.loc x c in
    (it, (match it.ty with TIter t | TGen (t, _, _) -> t | _ -> assert false))
  | TClass _ when Dunders.host_container x.ty <> None ->
    error x.loc "a %s, a host's container, as an iterator (iter(), zip(), map(), filter(), an Iterable parameter) is not supported yet: loop over it with for, or give list(...) of it" (ty_name x.ty)
  | TDict _ -> error x.loc "a dict through iter(), map(), filter() or zip() is not supported yet: loop over it with for"
  | TSet _ | TFrozenSet _ -> error x.loc "a set is iterated through sorted(s): its own order is CPython's hash order"
  | t -> error x.loc "iterating a %s is not supported yet" (ty_name t)

(* An argument of a standard module's (non-generic) function: an int (or a bool) for a float
   parameter, or a bool for an int one, is converted, as CPython's C code converts it
   (math.sqrt(2)), and without the cpython-diff warning a user function's argument gets (CPython
   converts there too, nothing differs; Types.expect_ty warns for a user function's float
   parameter, which takes an int since but keeps it an int in CPython); a list, a tuple or a
   str for an Iterable[T] parameter is its iterator, as for a generic one (infer_generic), a list
   of ints or bools for an Iterable[float] one a copy of its items as floats. *)
and std_float fs target (x : expr) =
  match (target, x.ty) with
  | TFloat, TInt -> to_float x
  (* a real number where cmath takes a complex one *)
  | TClass c, (TInt | TFloat | TBool) when is_complex c -> Option.value (as_complex target x) ~default:x
  | (TOptional (TClass c as t) | TUnion [ (TClass c as t); TNone ]), (TInt | TFloat | TBool) when is_complex c -> std_float fs t x
  (* a bool where an int or a float is taken (math.floor(True)): 1 or 0, as CPython's C code
     reads it *)
  | TInt, TBool -> mk (IfExp (x, mk (Int 1L) TInt x.loc, mk (Int 0L) TInt x.loc)) TInt x.loc
  | TFloat, TBool -> mk (IfExp (x, mk (Float (1.0, "1.0")) TFloat x.loc, mk (Float (0.0, "0.0")) TFloat x.loc)) TFloat x.loc
  (* a union taking an int or a float (math.nextafter's steps: int | None): the bool or the int as it *)
  | TUnion ts, TBool when not (List.mem TBool ts) && List.mem TInt ts -> std_float fs TInt x
  | TUnion ts, TBool when not (List.mem TBool ts) && List.mem TFloat ts -> std_float fs TFloat x
  | TUnion ts, TInt when not (List.mem TInt ts) && List.mem TFloat ts -> std_float fs TFloat x
  | TIter TFloat, TList (TInt | TBool) when (match x.e with ListLit _ -> false | _ -> true) ->
    (* a list of ints (math.fsum(ints)): CPython converts each element as it reads it; a copy of
       them as floats, as a literal's items are converted one by one (std_arg) *)
    fst (iter_source fs (call_rt (runtime ~allocates:(Some "allocates a list") ~escape:ArgsPrinted (CFunc "snakehead::list_as_floats")) (TList TFloat) x.loc [ x ]))
  | TIter t, TList _ -> fst (iter_source fs (expect_ty x.loc ~target:(TList t) x))   (* a list still being inferred too *)
  | TIter _, (TTupleOf _ | TStr) -> fst (iter_source fs x)
  | TIter _, TClass _ when Dunders.find x.ty "__iter__" <> None -> fst (iter_source fs x)
  (* (of dynamic code: a Decimal, a Fraction, an object with a __float__) *)
  | TFloat, TAny when dynamic_now () -> dyn_to x.loc ~target:TFloat (dyn "builtin:real" TAny x.loc [ x ])
  | TInt, TAny when dynamic_now () -> dyn_to x.loc ~target:TInt (dyn "builtin:index_of" TAny x.loc [ x ])
  | TIter TFloat, TAny when dynamic_now () ->
    fst (iter_source fs (dyn_to x.loc ~target:(TList TFloat) (dyn "builtin:reals" TAny x.loc [ x ])))
  | TIter TAny, TAny when dynamic_now () -> dyn "iter" (TIter TAny) x.loc [ x ]   (* iter() of it, walked as the function walks *)
  | TIter t, TAny when dynamic_now () && dyn_reads_as (TList t) ->   (* any iterable of dynamic code: its values *)
    fst (iter_source fs (dyn_to x.loc ~target:(TList t) (dyn "builtin:list" TAny x.loc [ x ])))
  | TIter t, TTuple ts -> (
    (* a fixed tuple (math.dist((0.0, 1.0), (5.0, 1.0))): its items as a list, each converted
       and checked as an item of Iterable[T]; a literal's items, or a local's read one by one *)
    let items = match x.e with
      | TupleLit xs -> Some xs
      | Local _ -> Some (List.mapi (fun k t -> call_rt (runtime ~allocates:nothing (CFunc (Printf.sprintf "std::get<%d>" k))) t x.loc [ x ]) ts)
      | _ -> None in
    match items with
    | Some xs ->
      let xs = List.map (fun (e : expr) -> expect_ty e.loc ~target:t (std_float fs t e)) xs in
      fst (iter_source fs (mk (ListLit xs) (TList t) x.loc))
    | None -> x)
  | _ -> x

(* The same, the arguments checked. *)
and dunder_of fs loc (b : expr) (c : cls) name (args : (A.loc * expr) list) ~order =
  let m = Option.get (find_method c name) in
  Dunders.check_shape loc c m (List.length args);
  (* (where the operand may be anything, the method may hand on to the other's: dynamic code asks both) *)
  let declines ~statements_too (body : A.stmt list) =
    let is_it (e : A.expr) = A.is_name "NotImplemented" e in
    let rec stmt (s : A.stmt) = (match s.s with
        | A.Return (Some e) when is_it e -> statements_too
        | _ -> List.exists (W.exists_expr is_it) (W.own_exprs s)) || List.exists (List.exists stmt) (W.blocks s) in
    List.exists stmt body in
  if !typed_only && declines ~statements_too:(List.exists (fun (p : param) -> p.pty = TAny) m.msig.params) m.mast.body then
    error loc "whether %s.%s gives NotImplemented is known only when it runs" c.cname name;
  if implicit_meth m then
    mk (Call (Method m, b :: List.map snd args, order)) (instantiate_method fs loc m (List.map (fun (_, (x : expr)) -> x.ty) args)) loc
  else match method_overloads c m with
  (* (an overload whose operand's class is known, which a standard class has as a method of its own: _sub_by_date) *)
  | Some _ when Stdmods.is_std_module m.mcls.cmod && not m.mvirtual && (match args with [ (_, x) ] -> by_operand c name x.ty <> None | _ -> false) ->
    dunder_of fs loc b c (Option.get (by_operand c name (snd (List.hd args)).ty)) args ~order
  | Some sigs -> method_overload_call fs loc c m sigs (List.map snd args) [] (fun xs _ -> mk (Call (Method m, b :: xs, order)))
  | None -> begin
    let xs = List.mapi (fun i (at, (x : expr)) ->
        let target = member_ty c (List.nth m.msig.params i).pty in
        (* d | other of two classes that are dicts in CPython: the other's dict *)
        let x = match (target, Dunders.as_dict x.ty) with
          | TDict _, Some k when Dunders.trusted c -> dunder_of fs at x k "_as_dict" [] ~order:[ 0 ]
          | _ -> x in
        let p = List.nth m.msig.params i in
        into ?who:(param p.pvar) ?hint:(var_hint p.pvar target) (Option.value (held_by b m p) ~default:(hinted_var p.pvar)) (fun () -> expect_ty at ~target x)) args in
    List.iter (fun p -> no_inner_self loc c m.mcls p.pty) m.msig.params;
    self_result fs loc c m.mcls m.msig.ret (fun t -> mk (Call (Method m, b :: xs, order)) t loc)
  end

(* A call of the overloaded method [m] of an object of a [c]: [call] makes it of the arguments
   and their order (without self) *)
and method_overload_call fs loc (c : cls) (m : meth) sigs pos named call =
  let impl = { params = List.map (fun p -> { p with pty = member_ty c p.pty }) m.msig.params; ret = member_ty c m.msig.ret } in
  List.iter (fun p -> no_inner_self loc c m.mcls p.pty) m.msig.params;
  if mentions_self m.msig.ret then no_inner_self loc c m.mcls (TList m.msig.ret);
  overload_pick fs loc (m.mcls.cname ^ "." ^ m.mname) ~std:(Dunders.trusted m.mcls) sigs impl pos named (fun xs order -> call xs order impl.ret loc)

(* iter(o) and reversed(o): the iterator __iter__ (__reversed__) gives *)
and dunder_iter fs ?(name = "__iter__") loc (b : expr) (c : cls) =
  (* (its class's __next__ may have no hint: Iterclass's generator then has no item type) *)
  (* (in dynamic code such an object is walked as one in an Any is) *)
  let untyped = dynamic_now () && name = "__iter__" && Hashtbl.mem Types.dynamic_mods c.cmod in
  let walked () = dyn "iter" (TIter TAny) loc [ to_any loc b ] in
  let known (of_ : expr) (it : expr) = match it.ty with
    | TIter _ | TGen _ -> it
    | _ when untyped -> walked ()
    | _ -> error loc "iterating %s: the type of its items is not known: annotate the result of its __next__" (ty_name of_.ty) in
  let iterate_object x = iterated_object fs loc x in
  if name = "__iter__" && unnamed_file b && iterate_object b <> None then known b (Option.get (iterate_object b)) else
  let it = dunder_of fs loc b c name [] ~order:[ 0 ] in
  match (it.ty, iterate_object it) with
  | (TIter _ | TGen _), _ -> it
  | _, Some items -> known it items
  | _ when untyped -> walked ()
  | _ -> error loc "%s of %s must give an iterator: an Iterator[T] (a generator, or iter() of something), or an object of a class with __next__" name c.cname

(* The call of the overloads [sigs] of an implementation of signature [impl] with the arguments
   [pos] and [named]; [call] makes it of the implementation's arguments and their order. *)
and overload_pick ?(skip = 0) fs loc name ~std (sigs : signature list) (impl : signature) (pos : expr list) (named : (string * expr) list) call =
  (* the arguments by the overload's parameters, converted to them, in source order *)
  (* (dynamic code: where another overload takes any value, one that would change the argument, or ask its type, is not the call's) *)
  let marked = Hashtbl.mem marked_mods !cur_mod in
  let free = if dynamic_now () || marked then List.concat_map (fun (sg : signature) -> List.filter_map (fun p -> if p.pty = TAny then Some p.pname else None) sg.params) sigs else [] in
  let changes (p : param) (x : expr) =
    List.mem p.pname free && p.pty <> TAny
    && (let into = match p.pty with TOptional t -> [ t ] | TUnion ts -> ts | t -> [ t ] in
        match x.ty with
        | TAny -> true
        | TInt -> not (List.mem TInt into) && List.mem TFloat into
        | TBool -> not (List.mem TBool into) && (List.mem TInt into || List.mem TFloat into)
        | _ -> false) in
  (* (in a module with the marker that is checked as typed code so far, such a call makes it dynamic code) *)
  let changes = if not marked then changes else begin
      let changed = List.exists (fun (sg : signature) -> List.exists (fun (n, x) -> match List.find_opt (fun p -> p.pname = n) sg.params with
          | Some p -> changes p x | None -> false) (named @ List.mapi (fun i x ->
              ((match List.nth_opt sg.params i with Some p -> p.pname | None -> ""), x)) pos)) sigs in
      if changed then ignore (known_when_run loc (Printf.sprintf "the type of what %s() gives" name));
      fun _ _ -> false
    end in
  let try_sig (sg : signature) =
    let n = List.length (List.filter (fun p -> p.pkind <> KwOnly) sg.params) in
    if List.length pos > n then None else
    try
      let given = List.mapi (fun i x -> (List.nth sg.params i, x)) pos
                  @ List.map (fun (nm, x) ->
                      match List.find_opt (fun p -> p.pname = nm) sg.params with
                      | Some p -> (p, x)
                      | None -> raise Not_found) named in
      let names = List.map (fun ((p : param), _) -> p.pname) given in
      if List.length (List.sort_uniq compare names) <> List.length names || List.exists (fun (p, x) -> changes p x) given then raise Not_found;
      List.iter (fun p -> if p.pdefault = None && not (List.mem p.pname names) then raise Not_found) sg.params;
      Some (List.map (fun ((p : param), (x : expr)) ->
          (p.pname, into ?who:(param p.pvar) ?hint:(var_hint p.pvar p.pty) (hinted_var p.pvar) (fun () -> expect_ty x.loc ~target:p.pty (if std then std_float fs p.pty x else x)))) given)
    with Not_found | Syntax.Diag.Error _ -> None in
  let try_sig sg = let was = !Syntax.Diag.probing in Syntax.Diag.probing := true; Fun.protect ~finally:(fun () -> Syntax.Diag.probing := was) (fun () -> try_sig sg) in
  let rec pick = function
    | [] when name = "open" && std
              && (match List.nth_opt pos 1 with Some x -> x.ty = TStr && lit_of_expr x = None
                                              | None -> (match List.assoc_opt "mode" named with Some x -> x.ty = TStr && lit_of_expr x = None | None -> false)) ->
      error loc "open()'s mode is not known when compiling, and it chooses the class of the file: write it as a literal (an `if` with an open() for each mode), or give the parameter a Literal type"
    | [] ->
      error loc "no overload of %s takes (%s)%s" name
        (String.concat ", " (List.map (fun (x : expr) -> ty_name x.ty) (List.filteri (fun i _ -> i >= skip) pos) @ List.map (fun (n, (x : expr)) -> n ^ "=" ^ ty_name x.ty) named))
        (if List.exists (fun (x : expr) -> x.ty = TAny) (pos @ List.map snd named)
         then ": an Any argument must be narrowed first (isinstance(x, T)), as for object" else "")
    | sg :: rest -> (match try_sig sg with Some g -> (sg, g) | None -> pick rest) in
  let sg, given = pick sigs in
  let params = impl.params in
  let index nm = Option.get (List.find_index (fun (p : param) -> p.pname = nm) params) in
  let slots = List.map (fun (p : param) ->
      match List.assoc_opt p.pname given with
      | Some x -> if std then into true (fun () -> expect_ty x.loc ~target:p.pty x) else expect_ty x.loc ~target:p.pty x
      | None -> (match p.pdefault with Some d -> d | None -> error loc "missing argument %s" p.pname)) params in
  let order = List.map (fun (nm, _) -> index nm) given in
  let order = order @ List.filter (fun i -> not (List.mem i order)) (List.init (List.length params) Fun.id) in
  let call = call slots order in
  (* the result as the overload gives it *)
  if equal_ty sg.ret impl.ret then call
  else
    match (impl.ret, sg.ret) with
    | TUnion ts, TUnion _ -> mk (UnionCast call) sg.ret loc
    | TUnion ts, r ->
      let k = Option.get (List.find_index (equal_ty r) ts) in
      call_rt (runtime ~allocates:nothing ~fails:true (CFunc (Printf.sprintf "snakehead::overload_member<%d>" k))) r loc [ call ]
    | TOptional _, r -> call_rt (runtime ~allocates:nothing ~fails:true (CFunc "snakehead::overload_not_none")) r loc [ call ]
    | TAny, r when (match r with TOptional _ | TUnion _ -> true | _ -> not (any_reads_as r)) -> dyn_to loc ~target:r call   (* (a dynamic standard module's) *)
    | TAny, r -> any_get call r   (* the box read as the overload's type, its tag checked *)
    | _ -> assert false

(* The iterator of [x] given to a method of [recv]: where both are of one class with an
   _iter_of(self, other), what that gives (d.extend(d) takes the items d had, as CPython's) *)
let iter_for fs recv (x : expr) =
  match recv with
  | Some ({ ty = TClass c; e = (Local _ | Self | Field ({ e = Local _ | Self; _ }, _, _)); _ } as b)
    when equal_ty b.ty x.ty && Dunders.trusted c && find_method c "_iter_of" <> None ->
    dunder_of fs x.loc b c "_iter_of" [ (x.loc, x) ] ~order:[ 0; 1 ]
  | _ -> fst (iter_source fs x)

(* What a built-in gives of an object [x] through the first of its class's methods [names]: abs(x)
   is x.__abs__(), round(x, n) x.__round__(n) with [args] the rest. None where [x] is no object
   with one. [ret]: the type the built-in's result must have. *)
let special_result fs loc (x : expr) names (args : expr list) (ret : ty option) =
  match (x.ty, List.find_opt (fun n -> Dunders.find x.ty n <> None) names) with
  | TClass c, Some n ->
    let m = Option.get (find_method c n) in
    let r = match method_overloads c m with
      | Some sigs ->
        method_overload_call fs loc c m sigs args [] (fun xs order -> mk (Call (Method m, x :: xs, 0 :: List.map (fun i -> i + 1) order)))
      | None ->
        let ps = m.msig.params in
        let given = List.length args in
        if given > List.length ps || List.exists (fun p -> p.pkind = KwOnly || p.pkind = VarArgs) ps then
          error loc "%s.%s does not take the %d argument(s) this call gives it" c.cname n given;
        (* the others by their defaults *)
        let rest = List.filteri (fun i _ -> i >= given) ps in
        let rest = List.map (fun (p : param) -> match p.pdefault with
            | Some d -> d
            | None -> error loc "%s.%s needs its argument %s here" c.cname n p.pname) rest in
        let xs = List.mapi (fun i (a : expr) -> expect_ty a.loc ~target:(member_ty c (List.nth ps i).pty) a) args in
        if m.mast.type_params <> [] || implicit_meth m then
          dunder_of fs loc x c n (List.map (fun (a : expr) -> (a.loc, a)) args) ~order:(List.init (1 + given) Fun.id)
        else
          let left_out = List.mapi (fun i _ -> i >= given) ps in
          (* (a default an override gives otherwise: as object_method_call) *)
          match trampoline_of m with
          | Some w when List.exists2 (fun l v -> l && v) left_out (varying_defaults m) ->
            let mask = List.fold_left (fun acc (i, l) -> if l then acc lor (1 lsl i) else acc) 0 (List.mapi (fun i l -> (i, l)) left_out) in
            self_result fs loc c m.mcls m.msig.ret (fun t ->
                mk (Call (Method w, x :: mk (Int (Int64.of_int mask)) TInt loc :: xs @ rest, List.init (2 + List.length ps) Fun.id)) t loc)
          | _ -> self_result fs loc c m.mcls m.msig.ret (fun t -> mk (Call (Method m, x :: xs @ rest, List.init (1 + List.length ps) Fun.id)) t loc) in
    (match ret with
     | Some t when not (equal_ty r.ty t) -> error loc "%s of %s must be annotated -> %s" n c.cname (ty_name t)
     | _ -> ());
    Some r
  | _ -> None

(* len(o): __len__'s result, checked as CPython's len() does (a standard module's own is not
   negative) *)
let dunder_len fs loc (b : expr) (c : cls) =
  let n = dunder_of fs loc b c "__len__" [] ~order:[ 0 ] in
  if n.ty <> TInt then error loc "__len__ of %s must be annotated -> int" c.cname;
  if Dunders.trusted c then n else call_rt (runtime ~allocates:nothing ~fails:true ~escape:ArgsPrinted (CFunc "snakehead::len_result")) TInt loc [ n ]

(* The truth of an object: its __bool__, else its __len__ is not 0 *)
let dunder_truth fs loc (b : expr) (c : cls) =
  match Dunders.truth b.ty with
  | Some "__bool__" ->
    let t = dunder_of fs loc b c "__bool__" [] ~order:[ 0 ] in
    if t.ty <> TBool then error loc "__bool__ of %s must be annotated -> bool" c.cname;
    t
  | _ -> mk (Compare (A.NotEq, dunder_len fs loc b c, mk (Int 0L) TInt loc)) TBool loc

(* x op= v where x's class has the in-place method (__iadd__): what x becomes *)
let dunder_iop fs loc (x : expr) op (v : expr) =
  match (Dunders.iop x.ty op, x.ty) with
  | Some name, TClass c ->
    let m = Option.get (find_method c name) in
    let v = match (m.msig.params, v.ty) with
      | [ { pty = TIter _; _ } ], (TIter _ | TGen _) -> v
      | [ { pty = TIter _; _ } ], _ when Dunders.trusted m.mcls -> iter_for fs (Some x) v
      | _ -> v in
    Some (dunder_of fs loc x c name [ (loc, v) ] ~order:[ 0; 1 ])
  | _ -> None

(* -- TypedDict ------------------------------------------------------------------------ *)

(* The facts of the runtime's TypedDict helpers (snakehead::key_check...): they read the object (or
   write its keys) and keep nothing. *)
let td_fact ?(fails = false) ?(writes = false) ~level name = runtime ~allocates:nothing ~fails ~writes ~level ~escape:ArgsPrinted (CFunc name)

(* TypedDict [c]'s key written as [k] (a str literal): its field and place. *)
let td_key (c : cls) (k : A.expr) =
  match k.desc with
  | A.Constant (A.Str n) -> (
    let fields = (generic_of c).fields in
    match List.find_index (fun f -> f.fname = n) fields with
    | Some i -> (List.nth fields i, i)
    | None -> error k.loc "TypedDict %s has no key \"%s\"" c.cname n)
  | _ -> error k.loc "a TypedDict's key must be a str literal (each key has its own type)"

(* ... that is written or deleted *)
let td_written (c : cls) (k : A.expr) =
  let f, i = td_key c k in
  let g = generic_of c in
  if Hashtbl.mem Types.read_only (g.cmod, g.cname, f.fname) then
    error k.loc "ReadOnly TypedDict key \"%s\" of %s is mutated: a type checker refuses it (CPython takes it)" f.fname c.cname;
  (f, i)

(* A TypedDict read more than once (d.get(k), "k" in d of a required key): a name or a field *)
let td_simple (d : expr) what =
  match d.e with
  | Local _ | Self | Field ({ e = Local _ | Self; _ }, _, _) -> ()
  | _ -> error d.loc "%s on a TypedDict is supported on a name or a field yet" what

(* d["k"]: its field; for a key not required, once d is known to have it (snakehead::key_check, a
   KeyError otherwise) *)
let td_read loc (d : expr) (c : cls) ((f : field), i) =
  let obj = if td_required c f.fname then d
    else call_rt (td_fact ~fails:true ~level:Pure "snakehead::key_check") d.ty loc
        [ d; mk (Int (Int64.of_int i)) TInt loc; mk (Str f.fname) TStr loc ] in
  mk (Field (obj, c, f)) (member_ty c f.fty) loc

(* d.get("k"), d.get("k", default): a required key's value; a missing one's None or default *)
let td_get fs loc (d : expr) (c : cls) (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "get() takes no keyword arguments";
  let k, default = match args with
    | [ k ] -> (k, None)
    | [ k; v ] -> (k, Some v)
    | _ -> error loc "get() takes a key and maybe a default" in
  let f, i = td_key c k in
  let t = member_ty c f.fty in
  let value = mk (Field (d, c, f)) t loc in
  if td_required c f.fname then begin
    (match default with Some v -> ignore (check_expr fs ~expected:t v); td_simple d "get() with a default" | None -> ());
    value
  end else begin
    td_simple d "get() of a key that is not required";
    let has = call_rt (td_fact ~level:Pure "snakehead::has_key") TBool loc [ d; mk (Int (Int64.of_int i)) TInt loc ] in
    match default with
    | Some v ->
      let x = check_expr fs ~expected:t v in
      if not (equal_ty (unwiden x).ty t || equal_ty x.ty (base_ty t)) then
        error v.loc "a default of type %s for a key of type %s is not supported yet (give one of type %s)" (ty_name x.ty) (ty_name t) (ty_name t);
      mk (IfExp (has, value, expect_ty v.loc ~target:t x)) t loc
    | None ->
      let r = union_ty loc [ (loc, base_ty t); (loc, TNone) ] in
      mk (IfExp (has, expect_ty loc ~target:r (widen value), expect_ty loc ~target:r (mk None_ TNone loc))) r loc
  end

(* A TypedDict from its keys and values in source order (a dict literal, keyword arguments):
   every required key given, each once, each value of its key's type. The constructor takes
   them in the class's order, a missing key's place empty (None_, not evaluated), and the
   order they were given in (the call's evaluation order), which is the dict's. *)
let td_make fs loc (c : cls) (items : (string * A.loc * A.expr) list) =
  let fields = (generic_of c).fields in
  let given = List.map (fun (n, kloc, (v : A.expr)) ->
      match List.find_index (fun f -> f.fname = n) fields with
      | Some i ->
        let t = member_ty c (List.nth fields i).fty in
        (i, expect_ty v.loc ~target:t (check_expr fs ~expected:t v))
      | None -> error kloc "TypedDict %s has no key \"%s\"" c.cname n) items in
  let order = List.map fst given in
  if List.length (List.sort_uniq compare order) <> List.length order then error loc "a key given twice";
  List.iteri (fun i f ->
      if td_required c f.fname && not (List.mem i order) then error loc "missing key \"%s\" for TypedDict %s" f.fname c.cname) fields;
  let xs = List.mapi (fun i _ -> match List.assoc_opt i given with Some x -> x | None -> mk None_ TNone loc) fields in
  mk (Call (Ctor (c, fresh_site ()), xs, order)) (TClass c) loc

(* p._replace(f=v): a new NamedTuple of p's fields, those named replaced (p read again for each
   other field, so it must be a name or a field). *)
let nt_replace fs loc (b : expr) (c : cls) (args : A.expr list) (kws : A.keyword list) =
  if args <> [] then error loc "_replace() takes keyword arguments only";
  (match b.e with
   | Local _ | Self | Field ({ e = Local _ | Self; _ }, _, _) -> ()
   | _ -> error loc "_replace() is supported on a name or a field yet");
  let fields = (generic_of c).fields in
  let given = List.map (fun (k : A.keyword) ->
      match k.arg with
      | Some n -> (
        match List.find_index (fun f -> f.fname = n) fields with
        | Some i ->
          let t = member_ty c (List.nth fields i).fty in
          (i, expect_ty k.value.loc ~target:t (check_expr fs ~expected:t k.value))
        | None -> error k.kloc "%s has no field %s" c.cname n)
      | None -> error k.kloc "** arguments are not supported") kws in
  let xs = List.mapi (fun i f ->
      match List.assoc_opt i given with
      | Some x -> x
      | None -> mk (Field (b, c, f)) (member_ty c f.fty) loc) fields in
  let order = List.map fst given in
  let order = order @ List.filter (fun i -> not (List.mem i order)) (List.init (List.length fields) Fun.id) in
  mk (Call (Ctor (c, fresh_site ()), xs, order)) b.ty loc
