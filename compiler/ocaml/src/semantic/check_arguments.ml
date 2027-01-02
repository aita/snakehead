(* SPDX-License-Identifier: MIT *)
(* Checking a call's arguments against the parameters: by name, by default, spread by * and **. *)

open Hir
open Context
open Types
open Builtins
open Check_base
open Check_tools
open Check_names
open Check_comprehensions
open Check_dunders
open Check_functions
module A = H1.Tree
module W = H1.Walk

(* An argument for an Iterable[t] parameter of a standard module's class ([whole]: of its
   constructor, which takes every item before anything else sees the object): its iterator, as
   CPython's C code calls iter() on what it is given. range(...) is the list of its ints, and
   for a constructor a generator expression the list of its items. [open_]: t is still to be
   inferred from the argument. *)
let iterable_arg fs ~whole ?(open_ = false) ?(held = false) ?recv t (a : A.expr) =
  let a = enum_as_list fs a in
  let a = match a.desc with
    | A.Call ({ desc = A.Name ("range", _); _ }, _, []) when builtin_name fs "range" ->
      let v = A.mk (A.Name (Hidden.elt, A.Made)) a.loc in
      { a with desc = A.Comp (`List, [ v ], [ { A.target = v; iter = a; ifs = [] } ]) }
    | A.Comp (`Gen, _, _) when whole -> genexp_as_list a
    | A.Comp (`Gen, _, _) -> error a.loc "a generator expression here is not supported yet: write a list comprehension"
    | A.Tuple (_ :: _ as xs) when not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) xs) ->
      { a with desc = A.List xs }
    | A.Tuple [] -> { a with desc = A.List [] }
    | _ -> a in
  let x = if open_ then check_expr fs a else check_expr fs ~expected:(TList t) a in
  match x.ty with
  | TOptional (TIter _) when Stdmods.in_std_module () -> x   (* passed on as it was taken *)
  | TNone | TOptional _ -> error a.loc "expected an Iterable, got %s" (ty_name x.ty)
  | TIter _ | TGen _ -> x   (* itself: iter(it) is it *)
  | TDict _ -> fst (iter_source fs (dict_keys_view x))
  | TTuple (u :: us) when List.for_all (equal_ty u) us && fixed_tuple_read x ->
    fst (iter_source fs (mk (ListLit (List.mapi (fun i _ -> tuple_item a.loc x i) (u :: us))) (TList u) a.loc))
  (* (ints for an Iterable[float], random.choices' weights: a copy of them as floats) *)
  | TList (TInt | TBool as u) when t = TFloat ->
    (* (a deque keeps them) *)
    if held then (match u with
        | TInt -> warn_int_as_float x.loc ~hint:"give it [float(x) for x in ...]"
        | _ -> error x.loc "expected an Iterable of float, got a list[bool]: CPython keeps the bools");
    std_float fs (TIter TFloat) x
  | _ -> iter_for fs recv x

(* The value of *args: the tuple[T, ...] of the items; a tuple[T, ...] t spread alone is t itself,
   as in CPython (a tuple is never changed) *)
let pack_args ty loc (items : (expr * bool) list) =
  match items with
  | [ (x, true) ] when equal_ty x.ty ty -> x
  | _ ->
    if List.exists (fun ((x : expr), spread) -> spread && match x.ty with TList _ -> true | _ -> false) items then Hold.any_spread := true;
    mk (Pack items) ty loc

(* a literal spread out (f( *(a, b)), f( *[a, b])) is its items given one by one *)
let spread_literals (args : A.expr list) =
  List.concat_map (fun (a : A.expr) ->
      match a.desc with
      | A.Starred { desc = A.Tuple xs | A.List xs; _ } when not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) xs) -> xs
      | _ -> [ a ]) args

(* Arguments to parameters: positional, then keywords, then defaults. The positional
   arguments past the parameters taken by position go to *args (a Pack, empty when there are
   none); `*xs` spreads a list or a tuple there, or fills parameters by position from a tuple
   local, whose length is known. [held]: a parameter that takes what an object of a standard generic class holds
   (deque.append's), and whether a hint gives the object's type: CPython keeps such a value as it is, no C code
   converts it, so an int among floats is as one given to a list is. *)
let bind_args ?(floats = false) ?(held = fun _ -> None) ?(iters : [ `No | `Iter | `Whole ] = `No) ?recv fs loc (params : param list) (args : A.expr list) (kws : A.keyword list) =
  let args = spread_literals args in
  (* a standard module's float parameter takes an int ([floats]: std_float) *)
  let conv ?(held = false) target (x : expr) =
    let kept = held && (match target with TInt | TFloat | TUnion _ -> true | _ -> false)
               (* (dynamic code's bool for typed code's object, a deque[int], is the int, as in a list[int]) *)
               && not (x.ty = TBool && (Hashtbl.mem marked_mods !cur_mod || mixed_now ()) && as_typed ()) in
    if floats && not kept then std_float fs target x else x in
  (* what an argument is checked against: for an Iterable[T] parameter of a standard module a
     list[T], so that a literal ([], [1.0, 2.0]) or an inferred local is typed by it *)
  let guide ty = match ty with TIter t when floats -> TList t | ty -> ty in
  (* an argument of a standard module's function: a list literal for an Iterable[int] or
     Iterable[float] parameter has each item converted as an argument is ([1, 2.5], [True, 2]),
     where checked as a list[float] its ints would be warned about, its bools errors *)
  let rec std_arg ?held ty (a : A.expr) =
    let a = match ty with TIter _ when floats -> enum_as_list fs a | _ -> a in
    match (floats, ty, a.desc) with
    (* (random.choices' weights, which may be None) *)
    | true, TOptional (TIter TFloat as t), _ when (match (check_expr fs a).ty with TList _ | TTuple _ | TTupleOf _ -> true | _ -> false) -> std_arg ?held t a
    | _ when iters <> `No && Dunders.iterable_param ty <> None -> iterable_arg fs ~whole:(iters = `Whole) ?held ?recv (Option.get (Dunders.iterable_param ty)) a
    | true, TIter ((TFloat | TInt) as t), A.List ((_ :: _) as elts)
      when not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) elts) ->
      let items = List.map (fun (x : A.expr) -> expect_ty x.loc ~target:t (std_float fs t (check_expr fs ~expected:t x))) elts in
      fst (iter_source fs (mk (ListLit items) (TList t) a.loc))
    | true, TIter t, _ when dynamic_now () && dyn_reads_as (TList t) ->
      (* dynamic code's Any: its values, taken here, each of the type *)
      let x = check_expr fs ~expected:(guide ty) a in
      if x.ty <> TAny && not (dyn_boxable [ x ] && (match x.ty with TList u | TIter u -> not (equal_ty u t) | _ -> true)) then conv ty x
      else fst (iter_source fs (dyn_to a.loc ~target:(TList t) (dyn (if t = TFloat then "builtin:reals" else "builtin:list") TAny a.loc [ to_any a.loc x ])))
    | _ -> conv ?held ty (check_expr fs ~expected:(guide ty) a) in
  (* the argument of parameter p *)
  let arg (p : param) (a : A.expr) = into ?who:(param p.pvar) ?hint:(var_hint p.pvar p.pty) (Option.value (held p) ~default:(floats || hinted_var p.pvar)) @@ fun () ->
    if is_dynamic_any p && not (dynamic_now ()) then given_to_dynamic fs a
    else
      let x = std_arg ~held:(held p <> None) p.pty a in
      (* (every parameter `data` of a standard module takes what holds bytes: what they are at the call) *)
      let x = if not (floats && p.pty = TBytes && p.pname = "data") then x
        else if x.ty = TAny && dynamic_now () && not (Stdmods.in_std_module ()) then dyn_to a.loc ~target:TBytes (dyn "builtin:bytes_like" TAny a.loc [ x ])
        else Bytes_check.as_bytes x in
      expect_ty a.loc ~target:p.pty x in
  let n = List.length params in
  let positional = List.filter (fun p -> p.pkind = Positional || p.pkind = PosOnly) params in
  let npos = List.length positional in
  let vararg = List.find_index (fun p -> p.pkind = VarArgs) params in
  let kwarg = List.find_index (fun p -> p.pkind = KwArgs) params in
  let extra = ref [] in   (* the keyword arguments of **kwargs, last first *)
  let slots = Array.make n None in
  let order = ref [] in
  let next = ref 0 in   (* the next parameter taken by position *)
  let pack = ref [] in   (* the extra arguments, last first *)
  let too_many () =
    let given = List.length (List.filter (fun (a : A.expr) -> match a.desc with A.Starred _ -> false | _ -> true) args) in
    error loc "too many arguments (%d given, %d expected)%s" given npos
      (if List.exists (fun p -> p.pkind = KwOnly) params then ": the parameters after * are passed only by keyword" else "") in
  let to_pack (a : A.expr) x spread =
    match vararg with
    | None -> too_many ()
    | Some vi ->
      if !pack = [] then order := vi :: !order;   (* evaluated where the first one is *)
      pack := (x, spread, a.loc) :: !pack in
  let bind_positional i x =
    slots.(i) <- Some x;
    order := i :: !order in
  List.iter (fun (a : A.expr) ->
      match a.desc with
      | A.Starred s -> (
        let elt = match vararg with Some vi -> (match (List.nth params vi).pty with TTupleOf t -> Some t | _ -> None) | None -> None in
        let looked_for = dynamic_now () || types_looked_for () in
        let x = check_expr fs ?expected:(match elt with Some TAny when looked_for -> None | _ -> Option.map (fun t -> TList t) elt) s in
        (* dynamic code's Any, all of it for *args: its values *)
        let x = if (match x.ty with TAny | TTupleOf TAny | TList TAny -> true | _ -> false) && dynamic_now () && (elt = Some TFloat || elt = Some TInt) && floats && !next >= npos
          then dyn_to s.loc ~target:(TList (Option.get elt)) (dyn (if elt = Some TInt then "builtin:indexes" else "builtin:reals") TAny s.loc [ to_any s.loc x ]) else x in
        let x = match elt with
          | Some t when x.ty = TAny && dynamic_now () && !next >= npos && (t = TAny || dyn_reads_as (TList t)) ->
            dyn_to s.loc ~target:(TList t) (dyn "builtin:list*1" TAny s.loc [ x ])
          | _ -> x in
        (* ... and a typed tuple's or list's, each made an Any: nothing keeps the tuple *)
        let boxed ts = List.exists (fun t -> t <> TAny) ts && List.for_all (fun t -> unboxable t = None && not (copied t)) ts in
        let x = match x.ty with
          | (TTuple _ | TTupleOf _ | TList _) when looked_for && elt = Some TAny && !next >= npos
                                                   && boxed (match x.ty with TTuple ts -> ts | TTupleOf t | TList t -> [ t ] | _ -> []) -> (
            for_dynamic @@ fun () -> match x.ty with
            | TList _ -> dyn_to s.loc ~target:(TList TAny) (Builtin_facts.call (Dyn "boxlist") TAny s.loc [ x ])
            | _ -> dyn_to s.loc ~target:(TTupleOf TAny) (Builtin_facts.call AnyBox TAny s.loc [ x ]))
          | _ -> x in
        let item_tys = match x.ty with
          | TTuple ts -> ts
          | TList _ | TTupleOf _ -> []
          | t -> error s.loc "*%s: only a list or a tuple can be spread into arguments" (ty_name t) in
        if !next >= npos then begin
          (* all of it goes to *args *)
          (match (elt, x.ty) with
           | None, _ -> too_many ()
           | Some t, (TList u | TTupleOf u) when spreads_as t u -> ()
           | Some t, TTuple us when List.for_all (spreads_as t) us -> ()
           | Some t, _ -> error s.loc "a %s spread into *args, whose items are of type %s" (ty_name x.ty) (ty_name t));
          to_pack a x true
        end else begin
          match (x.e, item_tys) with
          | Local _, (_ :: _ as ts) ->
            (* a tuple local of known length: its items one by one, read where they go *)
            List.iteri (fun k t ->
                let item = call_rt (runtime ~allocates:nothing (CFunc (Printf.sprintf "std::get<%d>" k))) t s.loc [ x ] in
                if !next < npos then begin
                  let i = !next in
                  let p = List.nth params i in
                  bind_positional i (into ?who:(param p.pvar) ?hint:(var_hint p.pvar p.pty) (floats || hinted_var p.pvar) (fun () -> expect_ty s.loc ~target:p.pty item));
                  incr next
                end else (
                  match elt with
                  | Some et -> to_pack a (expect_ty s.loc ~target:et item) false
                  | None -> too_many ())) ts
          | _, _ :: _ ->
            error s.loc "a tuple spread into parameters taken by position must be a variable here: assign it to one first"
          | _, [] ->
            error s.loc "a %s spread into parameters taken by position: its length is known only when the program runs (only *args may take it)"
              (ty_name x.ty)
        end)
      | _ ->
        if !next < npos then begin
          let i = !next in
          let p = List.nth params i in
          bind_positional i (arg p a);
          incr next
        end else (
          match vararg with
          | Some vi -> (
            match (List.nth params vi).pty with
            | TTupleOf t -> to_pack a (into ?who:(param (List.nth params vi).pvar) ?hint:(var_hint (List.nth params vi).pvar t) (floats || hinted_var (List.nth params vi).pvar) (fun () -> expect_ty a.loc ~target:t (conv t (check_expr fs ~expected:t a)))) false
            | _ -> assert false)
          | None -> too_many ())) args;
  (match vararg with
   | Some vi ->
     let p = List.nth params vi in
     slots.(vi) <- Some (pack_args p.pty loc (List.rev_map (fun (x, spread, _) -> (x, spread)) !pack))
   | None -> ());
  List.iter (fun (k : A.keyword) ->
      match k.arg with
      (* (bound_super's: the whole dict of **kwargs) *)
      | None when dynamic_now () && (match kwarg with Some ki -> slots.(ki) = None && !extra = [] && (List.nth params ki).pty = TDict (TStr, TAny) | None -> false) ->
        let ki = Option.get kwarg in
        slots.(ki) <- Some (dyn_to k.kloc ~target:(TDict (TStr, TAny)) (to_any k.kloc (check_expr fs k.value)));
        order := ki :: !order
      | None -> error k.kloc "** arguments are not supported"
      | Some name when kwarg <> None
                       && not (List.exists (fun p -> p.pname = name && (p.pkind = Positional || p.pkind = KwOnly)) params) ->
        (* a name no parameter has: an item of **kwargs *)
        let ki = Option.get kwarg in
        if List.mem_assoc name !extra then error k.kloc "argument %s given twice" name;
        (match (List.nth params ki).pdefault with
         | Some { e = Str own; _ } when own = name -> error k.kloc "got multiple values for argument '%s' (CPython raises TypeError)" name
         | _ -> ());
        let t = match (List.nth params ki).pty with TDict (_, t) -> t | _ -> assert false in
        if !extra = [] then order := ki :: !order;
        let v = (List.nth params ki).pvar in
        extra := (name, into ?hint:(var_hint v t) (floats || hinted_var v) (fun () -> expect_ty k.value.loc ~target:t (std_arg t k.value))) :: !extra
      | Some name -> (
        let rec find i = function
          | [] when name = "args" && List.exists (fun p -> p.pname = "_target_name") params ->
            error k.kloc "Thread's args= is taken where Thread is called by its name (or as threading.Thread): elsewhere give target= a lambda that passes the arguments"
          | [] -> error k.kloc "unexpected keyword argument %s" name
          | p :: rest -> if p.pname = name && p.pkind <> VarArgs && p.pkind <> KwArgs then i else find (i + 1) rest
        in
        let i = find 0 params in
        let p = List.nth params i in
        if p.pkind = PosOnly then error k.kloc "%s is a positional-only parameter: pass it by position" name;
        if slots.(i) <> None then error k.kloc "argument %s given twice" name;
        let x = arg p k.value in
        slots.(i) <- Some x;
        order := i :: !order)) kws;
  (* **kwargs: a dict of the keyword arguments no parameter names *)
  Option.iter (fun ki ->
      if slots.(ki) = None then
      let p = List.nth params ki in
      if !extra = [] then order := ki :: !order;
      let items = List.concat_map (fun (n, (x : expr)) -> [ mk (Str n) TStr x.loc; x ]) (List.rev !extra) in
      slots.(ki) <- Some (call_builtin_ DictLit p.pty loc items (List.mapi (fun i _ -> i) items))) kwarg;
  let exprs =
    List.mapi (fun i p ->
        match slots.(i) with
        | Some x ->
          (* an empty *args is made after the arguments, like a default *)
          if p.pkind = VarArgs && !pack = [] then order := i :: !order;
          x
        | None -> (
          match p.pdefault with
          | Some ({ e = (None_ | ToUnion (_, { e = None_; _ })); _ } as d) when has_type_var d.ty && not (equal_ty d.ty p.pty) ->
            (* None of a generic class's parameter, of the instance's type *)
            order := i :: !order;
            expect_ty loc ~target:p.pty (mk None_ TNone d.loc)
          | Some d -> order := i :: !order; d
          | None ->
            error loc "missing %sargument %s" (if p.pkind = KwOnly then "keyword-only " else "") p.pname)) params
  in
  (exprs, List.rev !order)

(* The arguments of a call of a standard module's class or method with a _mapping parameter
   (Dunders.mapping_param): a dict (or a class that is one in CPython) given for the Iterable
   parameter goes to it, and so do the keywords that name no parameter (Counter(a=1)). *)
let mapping_args fs loc (params : param list) (args : A.expr list) (kws : A.keyword list) =
  if not (List.exists (fun p -> p.pname = Dunders.mapping_param) params) then (args, kws)
  else begin
    let is_iterable i = match List.nth_opt params i with Some p -> Dunders.iterable_param p.pty <> None | None -> false in
    let mapping (a : A.expr) =
      match a.desc with
      | A.Dict _ | A.Comp (`Dict, _, _) -> Some a
      | A.List _ | A.Tuple _ | A.Constant _ | A.Comp ((`Gen | `List), _, _) | A.Starred _ -> None
      | A.Call ({ desc = A.Name ("range", _); _ }, _, _) -> None
      | _ -> (
        let t = (check_expr fs a).ty in
        match t with
        | TDict _ -> Some a
        | _ when Dunders.as_dict t <> None -> Some (A.mk (A.Call (A.mk (A.Attribute (a, "_as_dict")) a.loc, [], [])) a.loc)
        | _ -> None) in
    let given = ref None in
    let args = List.concat (List.mapi (fun i a ->
        if not (is_iterable i) then [ a ]
        else match mapping a with Some m -> given := Some m; [] | None -> [ a ]) args) in
    let named, extra = List.partition (fun (k : A.keyword) ->
        match k.arg with None -> true | Some n -> List.exists (fun p -> p.pname = n && p.pkind <> PosOnly) params) kws in
    let kw (a : A.expr) = { A.arg = Some Dunders.mapping_param; value = a; kloc = a.loc } in
    match (!given, extra) with
    | None, [] -> (args, named)
    | Some m, [] -> (args, named @ [ kw m ])
    | None, _ ->
      (args, named @ [ kw (A.mk (A.Dict (List.map (fun (k : A.keyword) -> Some (A.mk (A.Constant (A.Str (Option.get k.arg))) k.kloc)) extra,
                                         List.map (fun (k : A.keyword) -> k.value) extra)) loc) ])
    | Some _, k :: _ -> error k.kloc "a mapping and keyword arguments together are not supported yet: update() with one of them after"
  end

(* repr() of the class [n] names *)
let class_text fs n =
  let name = match global_of fs n with
    | Some (GClass c) when not (builtin_name fs n) -> py_module_of c ^ "." ^ c.cname
    | _ -> n in
  "<class '" ^ name ^ "'>"

(* defaultdict(int): the text of the class, which the repr shows, for its _shown parameter *)
let shown_class fs (params : param list) (args : A.expr list) (xs : expr list) =
  match args with
  | ({ desc = A.Name (n, _); _ } as f) :: _ when class_as_callable fs n ->
    List.map2 (fun p (x : expr) ->
        if p.pname <> Dunders.shown_param then x
        else mk (Str (class_text fs n)) TStr f.loc) params xs
  | ({ desc = A.Attribute (o, "default_factory"); _ } as f) :: _ when Dunders.is_path o && Dunders.as_dict (check_expr fs o).ty <> None ->
    let shown = check_expr fs { f with desc = A.Attribute (o, "_shown") } in
    List.map2 (fun p (x : expr) -> if p.pname = Dunders.shown_param then shown else x) params xs
  | _ -> xs

(* Whether a call spreads a value whose items are known when it runs: f( *xs), f( **kw) *)
let spreads_args (args : A.expr list) (kws : A.keyword list) =
  List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args
  || List.exists (fun (k : A.keyword) -> k.arg = None) kws

(* struct.pack(fmt, *xs) of a list, a tuple or an Any, the last argument: a call of the function, which gives a bytes *)
let struct_packs fs (f : A.expr) (args : A.expr list) (kws : A.keyword list) =
  mixed_now () && kws = []
  && (match Option.map (global_of fs) (W.dotted_name f) with Some (Some (GFunc fn)) -> fn.name = "pack" && struct_module fn.fmod | _ -> false)
  && (match List.rev args with
      | { desc = A.Starred x; _ } :: (_ :: _ as before) ->
        List.for_all (fun (a : A.expr) -> match a.desc with A.Starred _ -> false | _ -> true) before
        && (match (try Syntax.Diag.quietly (fun () -> (check_expr fs x).ty) with Syntax.Diag.Error _ -> TNone) with
            | TAny | TList _ | TTuple _ | TTupleOf _ -> true
            | _ -> false)
      | _ -> false)

(* Whether dynamic code calls [f] with spread arguments as a value: not super().m, print() (its
   own form takes them) or a name of typing's *)
let dyn_spreadable fs (f : A.expr) =
  match f.desc with
  | A.Attribute ({ desc = A.Call ({ desc = A.Name ("super", _); _ }, _, _); _ }, _) -> false
  | A.Name (n, _) when lookup_local fs n = None && not (Hashtbl.mem fs.local_names n) -> (
    match global_of fs n with
    | Some (GTyping _) -> false
    | Some (GFunc fn) -> fn.fast.type_params = [] && not (Hashtbl.mem overloads (func_key fn))
    | Some (GClass c) -> not (subclass c Exceptions.base_exc)
    | None -> not (List.mem n [ "print"; "super"; "isinstance"; "issubclass"; "type"; "range"; "len" ])
    | _ -> true)
  | _ -> true

(* The built-in [name] of items, each whether it is spread, its expressions and their check. One
   that is spread is read before a later item runs code, which may change it: the items up to it
   are then a container of their own (of the built-in [part]), spread in their place. [of_]: what is called, by a name that is read again
   for the text of an error, and its method *)
let dyn_spread ?of_ name part loc (items : (bool * A.expr list * (unit -> expr list)) list) =
  let made name items =
    let callee, attr = match of_ with Some (f, attr) when List.length items > 1 -> ([ f ], "of" ^ attr) | _ -> ([], "") in
    dyn (Printf.sprintf "builtin:%s%s*%s" name attr (String.concat "" (List.map (fun (s, _) -> if s then "1" else "0") items)))
      TAny loc (callee @ List.concat_map snd items) in
  let runs (_, es, _) = List.exists (fun (e : A.expr) -> match e.desc with A.Name _ | A.Constant _ -> false | _ -> true) es in
  let rec go before = function
    | [] -> made name (List.rev before)
    | (spread, _, check) :: rest ->
      let before = (spread, check ()) :: before in
      if spread && List.exists runs rest then go [ (true, [ made part (List.rev before) ]) ] rest else go before rest in
  go [] items

(* A list, tuple, set or call's arguments of dynamic code with `*x` among the items: the
   built-in [name] told which are spread (list*01: the second) *)
let dyn_items fs name loc (elts : A.expr list) =
  dyn_spread name "list" loc (List.map (fun (x : A.expr) ->
      let spread, e = match x.desc with A.Starred s -> (true, s) | _ -> (false, x) in
      (spread, [ e ], fun () ->
          let v = as_bound (check_expr fs ~expected:TAny e) in
          match v.ty with
          | _ when not spread -> [ v ]   (* (a tuple stays one) *)
          (* (a typed tuple, or a tuple[T, ...]: its items, each boxed) *)
          | TTuple (_ :: _) when dyn_boxable [ v ] ->
            let xs = items_taken fs v in
            [ (match xs.ty with TList TAny -> to_any e.loc xs | _ -> Builtin_facts.call (Dyn "boxlist") TAny e.loc [ xs ]) ]
          | TTupleOf t when t <> TAny && unboxable t = None -> [ Builtin_facts.call (Dyn "boxlist") TAny e.loc [ as_seq v ] ]
          | TTupleOf t when t <> TAny -> error e.loc "a %s spread in dynamic code is not supported yet" (ty_name v.ty)
          | _ -> [ v ])) elts)

(* A dict display with `**d` among its items, or a call's keyword arguments ([name] "kwargs",
   where a name given twice is CPython's TypeError): an item is a key and a value (0) or a
   mapping (1) *)
let dyn_dict_items ?of_ fs name loc (items : (A.expr option * A.expr) list) =
  let any e = as_bound (check_expr fs ~expected:TAny e) in
  dyn_spread ?of_ name name loc (List.map (fun (k, v) ->
      let es = Option.to_list k @ [ v ] in
      (k = None, es, fun () -> List.map any es)) items)

(* A call of dynamic code with spread arguments: its positional arguments as a list and its
   keyword arguments as a dict, bound when it runs ("callmethod:m/*", "call:/*") *)
let dyn_spread_call fs loc (f : A.expr) (args : A.expr list) (kws : A.keyword list) =
  let pos () = match args with
    (* (f( *xs, k=v): xs as it is, whose items the call takes once the keywords' values are computed) *)
    | [ { desc = A.Starred x; _ } ] when kws <> [] && (check_any fs x).ty = TAny -> as_bound (check_any fs x)
    | _ -> dyn_items fs (match args with [ { desc = A.Starred _; _ } ] -> "args" | _ -> "list") loc args in
  let rec read_again (c : expr) = match c.e with Local _ | FuncRef _ -> true | Call (Builtin { bk = AnyBox; _ }, [ x ], _) -> read_again x | _ -> false in
  let named ?of_ () =
    let of_ = match of_ with
      (* (a function says its module where the program gives one another) *)
      | Some (c, attr) when Dynamic.is_stored "__module__" && read_again c && List.exists (fun (k : A.keyword) -> k.arg = None) kws -> Some (to_any loc c, attr) | _ -> None in
    dyn_dict_items ?of_ fs "kwargs" loc (List.map (fun (k : A.keyword) ->
      (Option.map (fun n -> A.mk (A.Constant (A.Str n)) k.kloc) k.arg, k.value)) kws) in
  match f.desc with
  | A.Name (n, _) when builtin_name fs n -> (
    let p = pos () in
    dyn ("builtin:" ^ n ^ "/*") TAny loc [ p; named () ])
  | A.Attribute ({ desc = A.Name (m, _); _ }, _)
    when lookup_local fs m = None && (match global_of fs m with Some (GModule _ | GClass _ | GEnum _) -> true | _ -> false) ->
    let c = check_expr fs f in
    let p = pos () in
    dyn "call:/*" TAny loc [ c; p; named () ]
  | A.Attribute (base, attr) ->
    let b = as_bound (check_any fs base) in
    let b = having_method loc b attr args kws in
    let p = pos () in
    dyn ("callmethod:" ^ attr ^ "/*") TAny loc [ b; p; named ~of_:(b, ":" ^ attr) () ]
  | _ ->
    let c = as_bound (check_any fs f) in
    let p = pos () in
    dyn "call:/*" TAny loc [ c; p; named ~of_:(c, "") () ]

let simple_args fs loc name (args : A.expr list) (kws : A.keyword list) k =
  if kws <> [] then error loc "%s takes no keyword arguments" name;
  if List.length args <> k then error loc "%s takes %d argument(s)" name k;
  let xs = List.map (fun a -> as_bound (check_any fs a)) args in
  List.iter (fun x -> no_any x (Printf.sprintf "passing it to %s()" name)) xs;
  (* an IntEnum or StrEnum member as an int or a str where these builtins take one *)
  (* (not a Flag value's len(): its bits) *)
  let as_value (x : expr) = match x.ty with TEnum en when name = "len" && is_flag en -> x | _ -> enum_as_value x in
  if List.mem name [ "len"; "int"; "float"; "abs"; "bool"; "ord"; "chr" ] then List.map as_value xs else xs

(* Whether the error [m] at [l] is that a call at [loc] has not the arguments that its function takes *)
let own_arguments loc (kws : A.keyword list) l m =
  let has part = let k = String.length part and n = String.length m in
    let rec at i = i + k <= n && (String.sub m i k = part || at (i + 1)) in at 0 in
  (l = loc || List.exists (fun (k : A.keyword) -> k.kloc = l) kws)
  && (has "argument(s) is not supported yet" || ((List.exists has [ "too many arguments"; "missing "; "unexpected keyword argument"; " given twice"; "got multiple values for"; "positional-only parameter"; "print() has no parameter" ]
      || (has "takes " && has "argument"))
     && not (List.exists has [ "not supported"; " yet"; "Thread"; " here"; "written out" ])))

(* CPython's words where a built-in function is called with fewer or more arguments than it takes, by position *)
let few_or_many fs (f : A.expr) (args : A.expr list) : string option = match f.desc with
  | A.Name (n, _) when builtin_name fs n ->
    let k = List.length args in
    let s k = if k = 1 then "" else "s" in
    let expected least most =
      if k < least then Some (Printf.sprintf "%s expected %s%d argument%s, got %d" n (if least = most then "" else "at least ") least (s least) k)
      else if k > most then Some (Printf.sprintf "%s expected %s%d argument%s, got %d" n (if least = most then "" else "at most ") most (s most) k)
      else None in
    let at_most m = if k > m then Some (Printf.sprintf "%s() takes at most %d arguments (%d given)" n m k) else None in
    let missing what = Some (Printf.sprintf "%s() missing required argument %s" n what) in
    (match n with
     | "len" | "abs" | "ord" | "chr" | "hash" | "id" | "callable" | "repr" | "ascii" | "bin" | "oct" | "hex" | "any" | "all" | "aiter" ->
       if k = 1 then None else Some (Printf.sprintf "%s() takes exactly one argument (%d given)" n k)
     | "isinstance" | "issubclass" | "hasattr" | "delattr" | "divmod" | "filter" -> expected 2 2
     | "reversed" | "sorted" -> expected 1 1
     | "setattr" -> expected 3 3 | "getattr" -> expected 2 3
     | "int" -> expected 0 2 | "str" -> expected 0 3
     | "float" | "bool" | "list" | "tuple" | "set" | "frozenset" | "dict" | "vars" | "input" | "dir" -> expected 0 1
     | "bytes" | "bytearray" -> at_most 3 | "complex" -> at_most 2
     | "range" | "slice" -> expected 1 3 | "next" | "iter" | "format" -> expected 1 2
     | "min" | "max" -> expected 1 max_int
     | "object" -> if k = 0 then None else Some "object() takes no arguments"
     | "enumerate" -> if k = 0 then missing "'iterable'" else at_most 2
     | "round" -> if k = 0 then missing "'number' (pos 1)" else at_most 2
     | "sum" -> if k = 0 then Some "sum() takes at least 1 positional argument (0 given)" else at_most 2
     | "pow" -> if k = 0 then missing "'base' (pos 1)" else if k = 1 then missing "'exp' (pos 2)" else at_most 3
     | "map" -> if k < 2 then Some "map() must have at least two arguments." else None
     | _ -> None)
  | _ -> None

(* Whether [f] is a function value whose parameters' default values its type does not say: another load of the program has it as an Any *)
let of_unknown_defaults fs (f : A.expr) =
  (match f.desc with
   | A.Name (n, _) -> (match lookup_local fs n with
       | Some v -> local_func fs v = None && not (List.exists (fun (s : A.stmt) -> match s.s with A.FunctionDef d -> d.fname = n | _ -> false) fs.body_ast) | None -> (match global_of fs n with Some (GVar _) -> true | _ -> false))
   | _ -> true)
  && (match (check_any fs f).ty with TFunc _ -> true | _ -> false | exception Syntax.Diag.Error _ -> true)

(* super().m(...) with other arguments than m's: CPython's words *)
let super_arguments fs attr (args : A.expr list) (kws : A.keyword list) =
  match Option.bind fctx.cls (fun (c : cls) -> Option.bind c.base (fun b -> find_method b attr)) with
  | None -> None
  | Some m ->
    let has k = List.exists (fun p -> p.pkind = k) m.msig.params in
    let params = List.filter (fun p -> p.pkind <> VarArgs && p.pkind <> KwArgs) m.msig.params in
    let positional = List.filter (fun p -> p.pkind <> KwOnly) params in
    let what = Printf.sprintf "%s.%s()" (Syntax.Made.written_name m.mcls.cname) attr and k = List.length args in
    let names xs = match List.rev_map (fun p -> "'" ^ p.pname ^ "'") xs with
      | [ x ] -> x | [ y; x ] -> x ^ " and " ^ y | y :: rest -> String.concat ", " (List.rev rest) ^ ", and " ^ y | [] -> "" in
    let named p = List.exists (fun (k : A.keyword) -> k.arg = Some p.pname) kws in
    let s n = if n = 1 then "" else "s" in
    match List.find_opt (fun (k : A.keyword) -> not (has KwArgs || List.exists (fun p -> Some p.pname = k.arg) params)) kws with
    | Some k -> Some (Printf.sprintf "%s got an unexpected keyword argument '%s'" what (Option.value k.arg ~default:"**"))
    | None ->
      match List.find_opt named (List.filteri (fun i _ -> i < k) positional) with
      | Some p -> Some (Printf.sprintf "%s got multiple values for argument '%s'" what p.pname)
      | None ->
        let most = List.length positional + 1 in
        let least = List.length (List.filter (fun p -> p.pdefault = None) positional) + 1 in
        if k + 1 > most && not (has VarArgs) then
          Some (if least = most then Printf.sprintf "%s takes %d positional argument%s but %d %s given" what most (s most) (k + 1) (if k = 0 then "was" else "were")
                else Printf.sprintf "%s takes from %d to %d positional arguments but %d were given" what least most (k + 1))
        else
          let lacks xs = List.filter (fun p -> p.pdefault = None && not (named p)) xs in
          match lacks (List.filteri (fun i _ -> i >= k) positional), lacks (List.filter (fun p -> p.pkind = KwOnly) params) with
          | [], [] -> None
          | [], xs -> Some (Printf.sprintf "%s missing %d required keyword-only argument%s: %s" what (List.length xs) (s (List.length xs)) (names xs))
          | xs, _ -> Some (Printf.sprintf "%s missing %d required positional argument%s: %s" what (List.length xs) (s (List.length xs)) (names xs))

let called_so fs (f : A.expr) (args : A.expr list) (kws : A.keyword list) =
  not (spreads_args args kws)
  && (match f.desc with
      | A.Name (n, _) -> n <> "super" && not (String.starts_with ~prefix:"$" n) && not (of_unknown_defaults fs f)
      | A.Call _ | A.Subscript _ | A.IfExp _ -> not (of_unknown_defaults fs f)
      | A.Attribute ({ desc = A.Call ({ desc = A.Name ("super", _); _ }, _, _); _ }, attr) -> super_arguments fs attr args kws <> None
      | _ -> true)

(* The arguments' values, then TypeError(text) *)
let raises_type_error fs loc text (args : A.expr list) (kws : A.keyword list) =
  dyn "builtin:wrong_arguments" TAny loc (mk (Str text) TStr loc :: List.map (fun a -> to_any loc (as_bound (check_any fs a))) (args @ List.map (fun (k : A.keyword) -> k.value) kws))

(* b.attr(...) found by the object's class when it runs *)
let dyn_method_call fs loc (b : expr) attr (args : A.expr list) (kws : A.keyword list) =
  if List.exists (fun (k : A.keyword) -> k.arg = None) kws then error loc "** arguments in a call of an Any's method are not supported yet";
  let kw_names = List.map (fun (k : A.keyword) -> Option.get k.arg) kws in
  let spec = attr ^ (if kws = [] then "" else "/" ^ String.concat "," kw_names) in
  dyn ("callmethod:" ^ spec) TAny loc
    ((having_method loc b attr args kws :: List.map (fun a -> as_bound (check_any fs a)) args) @ List.map (fun (k : A.keyword) -> as_bound (check_any fs k.value)) kws)

(* Such a call in dynamic code is one of the function's value, for CPython's TypeError where it runs *)
let wrong_arguments fs loc (f : A.expr) (args : A.expr list) (kws : A.keyword list) (l, m) =
  let again g = try g () with Syntax.Diag.Error _ -> raise (Syntax.Diag.Error (l, m)) in
  if not (String.ends_with ~suffix:"not supported yet" m) then
    Syntax.Diag.warn Syntax.Diag.Raises l ~hint:"give the arguments that it takes" "%s: TypeError when it runs, as in CPython" m;
  match f.desc with
  | A.Name ("print", _) when String.starts_with ~prefix:"print() has no parameter" m ->
    raises_type_error fs loc (Printf.sprintf "print() got an unexpected keyword argument '%s'" (List.nth (String.split_on_char ' ' m) 4)) args kws
  | _ when kws = [] && few_or_many fs f args <> None -> raises_type_error fs loc (Option.get (few_or_many fs f args)) args kws
  | A.Attribute ({ desc = A.Call ({ desc = A.Name ("super", _); _ }, _, _); _ }, attr) ->
    raises_type_error fs loc (Option.get (super_arguments fs attr args kws)) args kws
  | A.Attribute (o, attr) when (match (as_bound (check_any fs o)).ty with
      | TClass k when (match find_method k attr with Some m -> is_static_method m | None -> false) -> false | _ -> true | exception Syntax.Diag.Error _ -> false) ->
    again (fun () -> dyn_method_call fs loc (to_any loc (as_bound (check_any fs o))) attr args kws)
  | _ -> again (fun () -> call_of_any fs loc (to_any loc (check_any fs f)) args kws)

(* the statements that hold them, and the arguments of those *)
let star_held fs loc (f : A.expr) (args : A.expr list) (kws : A.keyword list) =
  let quiet (e : A.expr) = match e.desc with A.Constant _ | A.Lambda _ | A.Name _ -> true | _ -> false in
  let callee = W.dotted_name f <> None || (match f.desc with A.Attribute ({ desc = A.Call ({ desc = A.Name ("super", _); _ }, [], []); _ }, _) -> true | _ -> false) in
  match args with
  | [ ({ desc = A.Starred x; _ } as star) ]
    when dynamic_now () && callee && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws && not (List.for_all (fun (k : A.keyword) -> quiet k.value) kws) ->
    let held k (e : expr) (at : A.loc) = let v, s = hold_hidden fs loc k loc e in (a_name v.vname at, s) in
    let xs, first = held "spread" (as_bound (check_any fs x)) x.loc in
    let pairs = List.mapi (fun i (k : A.keyword) ->
        if quiet k.value then (k, [])
        else let v, s = held (Printf.sprintf "keyword_%d" i) (as_bound (check_any fs k.value)) k.value.loc in ({ k with value = v }, [ s ])) kws in
    Some (first :: List.concat_map snd pairs, [ { star with desc = A.Starred xs } ], List.map fst pairs)
  | _ -> None

(* add = xs.append, a statement of a function's own body, where [xs] is a list, a dict, a set or a text and every other use
   of [add] is a call after it: the object is held, and each call is of its method. (Its methods cannot be replaced.)
   A statement that holds the object, for that one *)
let bound_method fs (st : A.stmt) =
  let built_in_name = function
    | TList _ -> "list" | TDict _ -> "dict" | TSet _ -> "set" | TByteArray -> "bytearray" | TStr -> "str" | TBytes -> "bytes" | _ -> "" in
  match st.s with
  | A.Assign ([ { desc = A.Name (n, _); loc } ], { desc = A.Attribute (o, attr); _ })
    when types_looked_for () && Whose.is_built_in attr && not (String.starts_with ~prefix:"__" attr) && fs.comp_state = None
         && List.memq st fs.body_ast && not (match !top_scope with Some t -> t == fs | None -> false)
         && not (List.mem n fs.param_names || Hashtbl.mem fs.cells n) && called_only n st fs.body_ast ->
    (match (try Anys.tried (fun () -> Anys.unreached (fun () -> (as_bound (check_expr fs o)).ty)) with Syntax.Diag.Error _ -> TAny) with
     (* (an attribute that the type has not is an AttributeError here, whether or not [add] is ever called) *)
     | (TList _ | TDict _ | TSet _ | TByteArray | TStr | TBytes) as t when List.mem attr (Unchecked.attributes (built_in_name t)) ->
       let held = "_dyn_self_" ^ n in
       fs.bound_methods <- (n, (held, attr)) :: List.remove_assoc n fs.bound_methods;
       Hashtbl.replace fs.local_names held ();
       Some { st with s = A.Assign ([ a_name held loc ], o) }
     | _ -> None)
  | _ -> None

let method_of_bound fs (f : A.expr) n =
  let held, attr = List.assoc n fs.bound_methods in
  { f with desc = A.Attribute (a_name held f.loc, attr) }
