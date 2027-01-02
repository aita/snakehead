(* SPDX-License-Identifier: MIT *)
(* Checking calls of generic functions and of overloaded ones: which type arguments, which overload. *)

open Hir
open Context
open Types
open Builtins
open Check_base
open Check_tools
open Check_names
open Check_inferred
open Check_dunders
open Check_functions
open Check_arguments
open Check_calls
module A = H1.Tree
module W = H1.Walk

(* What was narrowed where each `:=` of the unit being checked was first met: some forms check an
   operand more than once, and binding x ends what the value of `x := x.next` is read under. *)
let objects_variant n =
  let n = match n with "bisect" -> "bisect_right" | "insort" -> "insort_right" | n -> n in
  "_" ^ n ^ "_objects"

(* gzip.open() and its kin: a standard open() that takes a file too, whose implementation takes any mode *)
let opens_file (fn : func) =
  fn.name = "open" && Stdmods.is_std_module fn.fmod
  && (match fn.fsig.params with
      | { pty = TUnion ts; _ } :: _ -> List.exists (function TClass c -> not (is_protocol c) | _ -> false) ts
      | _ -> false)

(* The arguments of a call of overloads, checked without a type expected *)
let overload_args fs (args : A.expr list) (kws : A.keyword list) =
  (List.map (fun a -> check_expr fs a) args,
   List.map (fun (k : A.keyword) ->
       match k.arg with
       | Some n -> (n, check_expr fs k.value)
       | None -> error k.kloc "** arguments are not supported") kws)

(* A call of an overloaded function: its arguments checked once, then matched against its
   overloads in order, as mypy does; the first that takes them is the call's, which gives its
   result type. The call is the implementation's, each argument converted to its parameter and
   the result from the implementation's type to the overload's. *)
let overload_call ?self ?name fs loc (fn : func) (args : A.expr list) (kws : A.keyword list) =
  let std = Stdmods.is_std_module fn.fmod in
  let pos, named = overload_args fs args kws in
  let pos = Option.to_list self @ pos in
  (* dynamic code's open(p): the path, an Any, is a str or what gives one, so that a literal mode chooses the class;
     one that also takes a file (gzip.open()) tells them apart itself *)
  let takes_file = opens_file fn in
  let pos = match pos with
    | x :: rest when x.ty = TAny && dynamic_now () && fn.name = "open" && std && not takes_file ->
      into true (fun () -> expect_ty x.loc ~target:TStr (dyn "builtin:fspath" TAny x.loc [ x ])) :: rest
    | _ -> pos in
  let picked () =
    overload_pick ~skip:(if self = None then 0 else 1) fs loc (Option.value name ~default:fn.name) ~std (List.map fst (Hashtbl.find overloads (func_key fn))) fn.fsig pos named
      (fun slots order -> mk (Call (Func fn, slots, order)) fn.fsig.ret loc) in
  (* dynamic code's open(): the mode, any str, chooses the class when the program runs, and the file is
     an Any *)
  let dynamic = if self = None && dynamic_now () && fn.name = "open" && std
                   && (match Syntax.Diag.quietly picked with _ -> false | exception Syntax.Diag.Error _ -> true)
    then (match Option.bind (Hashtbl.find_opt pctx.module_globals fn.fmod) (fun g -> Hashtbl.find_opt g "open_dynamic") with
        | None when takes_file -> Some (GFunc fn)   (* (its implementation takes any mode) *)
        | found -> found) else None in
  match dynamic with
  | Some (GFunc any) ->
    let params = any.fsig.params in
    if List.length pos > List.length params then error loc "open() takes at most %d arguments here" (List.length params);
    List.iter (fun (n, _) -> if not (List.exists (fun p -> p.pname = n) params) then error loc "open() has no parameter %s" n) named;
    let slots = List.mapi (fun i p ->
        match (List.nth_opt pos i, List.assoc_opt p.pname named, p.pdefault) with
        | Some x, _, _ | None, Some x, _ -> into true (fun () -> expect_ty x.loc ~target:p.pty x)
        | None, None, Some d -> d
        | None, None, None -> error loc "missing argument %s" p.pname) params in
    to_any loc (mk (Call (Func any, slots, List.init (List.length params) Fun.id)) any.fsig.ret loc)
  | _ -> picked ()

(* The defs of the other overloads of [fn], where one is generic (Syntax.Overloads.variants) *)
let func_variants fs (fn : func) =
  if fn.name = "" || fn.name.[0] = '$' then []
  else
    let globals = (module_menv fs fn.fmod).globals in
    let rec from k = match Hashtbl.find_opt globals (Syntax.Overloads.variant k fn.name) with
      | Some (GFunc g) when g.fmod = fn.fmod -> g :: from (k + 1)
      | _ -> [] in
    from 1

let meth_variants (c : cls) (m : meth) =
  if m.mname = "" || m.mname.[0] = '$' then []
  else
    let rec from k = match List.find_opt (fun (o : meth) -> o.mname = Syntax.Overloads.variant k m.mname) m.mcls.methods with
      | Some o -> o :: from (k + 1)
      | None -> [] in
    ignore c; from 1

(* The call of the first of the overloads' defs that takes the arguments, as mypy does *)
let variant_call : 'a. A.loc -> string -> 'a list -> ('a -> expr) -> expr = fun loc name defs call ->
  match List.find_opt (fun d -> try Syntax.Diag.quietly (fun () -> ignore (call d)); true with Syntax.Diag.Error _ -> false) defs with
  | Some d -> call d
  | None -> error loc "no overload of %s takes these arguments" name

(* The same of the defs of one with a parameter of Iterable, Sequence or Mapping (Syntax.Read_params), each with
   its place: the first that takes the arguments; or, where the body reads such a parameter once, an iterator of
   what a call gives (a str, a dict, a range, a view). [asked]: the arguments by the names of their parameters. *)
let read_call : 'a. fscope -> A.loc -> string -> (string * A.loc) list -> 'a list -> names:string list -> A.expr list -> A.keyword list
  -> ('a -> A.expr list -> A.keyword list -> expr) -> expr = fun fs loc name places defs ~names (args : A.expr list) (kws : A.keyword list) call ->
  let made = Option.get (Hashtbl.find_opt Syntax.Read_params.of_def (List.hd places)) in
  let quiet f = try Syntax.Diag.quietly (fun () -> ignore (f ())); true with Syntax.Diag.Error _ -> false in
  let all = List.combine places defs in
  let takes args kws = List.find_opt (fun (at, d) -> not (Hashtbl.mem read_failed at) && quiet (fun () -> call d args kws)) all in
  let made_of args kws (at, d) = Hashtbl.replace read_called at loc; call d args kws in
  let iterator (a : A.expr) =
    let l = a.loc in
    match a.desc with
    | A.Call ({ desc = A.Name ("range", _); _ }, _, []) when builtin_name fs "range" ->
      let v = A.mk (A.Name (Hidden.elt, A.Made)) l in
      Some (a_call (own_builtin fs "iter") [ A.mk (A.Comp (`List, [ v ], [ { A.target = v; iter = a; ifs = [] } ])) l ] l)
    | _ ->
      match (try Some (Syntax.Diag.quietly (fun () -> check_expr fs a)).ty with Syntax.Diag.Error _ -> None) with
      | Some TStr | Some (TDictView _) -> Some (a_call (own_builtin fs "iter") [ a ] l)
      | Some (TDict _) -> Some (a_call (own_builtin fs "iter") [ A.mk (A.Call (A.mk (A.Attribute (a, "keys")) l, [], [])) l ] l)
      | _ -> None in
  let given p (a : A.expr) = match List.assoc_opt p made.params with
    | Some "Iterable" -> Option.map (fun x -> (p, x)) (iterator a)
    | _ -> None in
  match takes args kws with
  | Some d -> made_of args kws d
  | None ->
    let changed = ref [] in
    let change p a = match p with
      | Some p -> (match given p a with Some (p, x) -> changed := p :: !changed; x | None -> a)
      | None -> a in
    let args' = List.mapi (fun i a -> change (List.nth_opt names i) a) args in
    let kws' = List.map (fun (k : A.keyword) -> { k with value = change k.arg k.value }) kws in
    let found = if !changed = [] then None else takes args' kws' in
    (match found, List.find_opt (fun p -> not (List.mem p made.once)) !changed with
     | Some _, Some p ->
       error loc "%s reads %s more than once, or gives it on: only a list, a tuple or an iterator can be given here yet: make a list of it, list(...)" name p
     | Some d, None -> made_of args' kws' d
     | None, _ ->
       (* a def that takes them, whose body does not check for their types *)
       match List.find_opt (fun (at, d) -> Hashtbl.mem read_failed at && quiet (fun () -> call d args kws)) all with
       | Some (at, _) ->
         let (l : A.loc), why = Hashtbl.find read_failed at in
         error loc "%s does not take this: with a parameter of this type its line %d is an error: %s" name l.line why
       | None ->
         (* (the list's def says it, of the type written) *)
         match call (List.hd defs) args kws with
         | x -> x
         | exception Syntax.Diag.Error (l, why) ->
           let kind = match List.sort_uniq compare (List.map snd made.params) with [ k ] -> k | _ -> "" in
           let had = if kind = "Mapping" then "expected dict[" else "expected list[" in
           if kind = "" || not (String.starts_with ~prefix:had why) then raise (Syntax.Diag.Error (l, why))
           else
             let n = String.length had in
             error l "expected %s[%s" kind (String.sub why n (String.length why - n)))

(* Whether [f], just checked, is a def that a call gave no arguments yet, and that has an error: it is left out *)
let read_alternative : 'a. string -> string -> A.loc -> (unit -> 'a) -> 'a option = fun md name loc check ->
  if not (String.starts_with ~prefix:"$ov" name && Hashtbl.mem Syntax.Read_params.of_def (md, loc)) then Some (check ())
  else begin
    let closures = mctx.closures and method_closures = mctx.method_closures in
    try Some (check ()) with
    | Syntax.Diag.Error (l, why) when not (Hashtbl.mem read_called (md, loc)) ->
      mctx.closures <- closures; mctx.method_closures <- method_closures;
      Hashtbl.replace read_failed (md, loc) (l, why);
      None
  end

(* The function of bisect or heapq that takes `less`, where [fn] is called on a list of objects
   ordered by a method of their class, which its T: Ordered does not admit: _heappush_objects *)
let rec objects_path (e : A.expr) = match e.desc with
  | A.Name _ -> true
  | A.Attribute (b, _) -> objects_path b
  | A.Subscript (b, i) -> objects_path b && (objects_path i || Dunders.is_constant i)
  | _ -> false
let objects_function fs (fn : func) (args : A.expr list) =
  match args with
  | a :: _ when (fn.fmod = "bisect" || fn.fmod = "heapq") && !cur_mod <> fn.fmod && objects_path a -> (
    match (Option.bind (Hashtbl.find_opt pctx.module_globals fn.fmod) (fun g -> Hashtbl.find_opt g (objects_variant fn.name)), (check_expr fs a).ty) with
    | Some (GFunc by), TList t when object_order t -> Some by
    | _ -> None)
  | _ -> None

(* A function of a standard module that typed code has of floats, where CPython's result takes the types of
   its data (statistics.mean([1, 2, 3]) is 2): dynamic code's own (stdlib/_dyn_*.py), so a module with the marker is not typed *)
let result_by_values fs loc (fn : func) (args : A.expr list) =
  (* (of floats alone each of them gives floats, as CPython's does; but for harmonic_mean(), whose 0 is an int) *)
  let floats () = args <> [] && fn.name <> "harmonic_mean" && List.for_all (fun (a : A.expr) -> match a.desc with
      | A.Name _ | A.Attribute _ -> (match (check_expr fs a).ty with TList TFloat | TTupleOf TFloat -> true | _ -> false)
      | A.List xs | A.Tuple xs -> xs <> [] && List.for_all (fun (x : A.expr) -> match x.desc with A.Constant (A.Float _) -> true | _ -> false) xs
      | _ -> false) args in
  let by_values = match fn.fmod with
    | "statistics" | "colorsys" -> List.mem fn.name (Option.value (List.assoc_opt fn.fmod Syntax.Twins.names) ~default:[])
    | "random" -> fn.name = "triangular"
    | _ -> false in
  if by_values && Stdmods.is_std_module fn.fmod && not (Stdmods.in_std_module ()) && not (floats ()) then begin
    let what = Printf.sprintf "the type of what %s.%s() gives" fn.fmod fn.name in
    (* (nor is one with a name or two that are Anys, whose imports are typed code's: all of it is dynamic code then) *)
    if known_when_run loc what && not (Hashtbl.mem dynamic_mods !cur_mod && not (Hashtbl.mem mixed_mods !cur_mod)) then error loc "%s is known only when it runs" what
  end

let range_parts fs (args : A.expr list) = match args with
  | { desc = A.Call ({ desc = A.Name ("range", _); _ }, parts, []); loc } :: rest
    when builtin_name fs "range" && not (List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) parts) ->
    let int n = a_int n loc in
    (match parts with
     | [ stop ] -> Some ([ int 0; stop; int 1 ] @ rest) | [ start; stop ] -> Some ([ start; stop; int 1 ] @ rest) | [ _; _; _ ] -> Some (parts @ rest) | _ -> None)
  | _ -> None

(* The type arguments of a call of a generic function or method ([tps], its parameters and
   result): inferred from the arguments in source order, so that a lambda argument knows its
   parameter types from earlier arguments; then the arguments in parameter order (defaults
   filled in), their evaluation order and the result's type. *)
let infer_generic fs ?home ?(method_ = false) ?(ctor = false) loc name (tps : A.type_param list) (params : param list) (fret : ty) (args : A.expr list) (kws : A.keyword list) =
  let args = spread_literals args in
  let n = List.length params in
  let npos = List.length (List.filter (fun p -> p.pkind = Positional || p.pkind = PosOnly) params) in
  let vararg = List.find_index (fun p -> p.pkind = VarArgs) params in
  if vararg = None && List.length args > npos then error loc "%s takes %d argument(s), not %d" name npos (List.length args);
  (* each argument with its parameter, in source order: a value for it, one item of *args
     (`Item) or a list or tuple spread into *args (`Spread) *)
  let positional : (int * A.expr * [ `Item | `One | `Spread ]) list = List.mapi (fun j (a : A.expr) ->
      match a.desc with
      | A.Starred s when j >= npos && vararg <> None -> (Option.get vararg, s, `Spread)
      | A.Starred s -> error s.loc "a * argument filling parameters by position in a call of the generic function %s is not supported yet" name
      | _ when j < npos -> (j, a, `One)
      | _ -> (Option.get vararg, a, `Item)) args in
  let given = positional @ List.map (fun (k : A.keyword) ->
      match k.arg with
      | None -> error k.kloc "** arguments are not supported"
      | Some kn -> (
        match List.find_index (fun p -> p.pname = kn && p.pkind <> VarArgs) params with
        | Some i ->
          if (List.nth params i).pkind = PosOnly then error k.kloc "%s is a positional-only parameter: pass it by position" kn;
          (i, k.value, `One)
        | None -> error k.kloc "unexpected keyword argument %s" kn)) kws in
  List.iteri (fun j (i, (a : A.expr), how) ->
      if how = `One && List.exists (fun (i', _, _) -> i' = i) (List.filteri (fun j' _ -> j' < j) given) then
        error a.loc "argument %s given twice" (List.nth params i).pname) given;
  pctx.generic_count <- pctx.generic_count + 1;
  (* fresh names, which cannot meet the caller's own type parameters *)
  let names = List.map (fun (t : A.type_param) -> t.tname) tps in
  let fresh = List.map (fun n -> (n, n ^ "'" ^ string_of_int pctx.generic_count)) names in
  let rec rename = function
    | TVar n -> TVar (match List.assoc_opt n fresh with Some m -> m | None -> n)
    (* a generic class's constructor: the class itself in its parameters (Node[T] | None in
       Node's own __init__) is its instance at the fresh names, which the arguments bind *)
    | TClass g when g.origin = None && g.tparams == tps -> TClass (instantiate g (List.map (fun (_, m) -> TVar m) fresh))
    | t -> map_ty rename t in
  let bound : (string * ty) list ref = ref [] in
  let bounds = type_param_bounds ?home (home_env fs home) tps in
  (* a constrained type parameter given a bool and an int (or an int and a float) takes their
     join where it meets the constraints, as mypy solves it: and_(True, 1) is an int *)
  let tower = function TBool -> Some 0 | TInt -> Some 1 | TFloat -> Some 2 | _ -> None in
  let tower_param m = match List.find_opt (fun (_, m') -> m' = m) fresh with
    | Some (orig, _) -> (match List.assoc_opt orig bounds with Some (TConstraints _) -> true | _ -> false)
    | None -> false in
  let open_ t = List.exists (fun (_, m) -> mentions_var m t) fresh in
  let rec subst = function
    | TVar n as t when List.exists (fun (_, m) -> m = n) fresh -> (match List.assoc_opt n !bound with Some b -> b | None -> t)
    (* T | None with T bound to a union (int | str, int | None): one union of all the members,
       as Python's union is flat (a nested one would be a variant of a variant) *)
    | TUnion ts ->
      let ts' = List.map subst ts in
      (* a member substituted: the union written anew (Node | None is a null pointer) *)
      if not (List.for_all2 (==) ts ts') && not (List.exists open_ ts') then Types.union_ty loc (List.map (fun t -> (loc, t)) ts')
      else TUnion ts'
    | t -> map_ty subst t in
  (* C[T] | None given a C[int] (not an optional or None): T from the C[int] *)
  let rec unify (a : A.expr) p t =
    let p = match p with TMaybe p when open_ p -> or_none p | p -> p in
    match (p, t) with
    | TOptional p, t when open_ p && (match t with TOptional _ | TNone -> false | _ -> true) -> unify a p t
    | TOptional p, TNone when open_ p -> ()   (* None: tells nothing of T *)
    (* the same through a union with None (T | None, list[T] | None): the argument binds the
       member that is not None; None binds nothing; a union with None, its other members *)
    | TUnion ps, t when open_ p && List.mem TNone ps -> (
      match List.filter (fun q -> q <> TNone) ps, t with
      | [ _ ], TNone -> ()
      | [ q ], TUnion us when List.mem TNone us -> (
        match List.filter (fun u -> u <> TNone) us with
        | [ u ] -> unify a q u
        | [] -> unify_ a p t
        | us -> unify a q (Types.union_ty a.loc (List.map (fun u -> (a.loc, u)) us)))   (* int | str | None: T = int | str *)
      | [ q ], (TOptional u) -> unify a q u
      | [ q ], t -> unify a q t
      | qs, t -> unify_members a p qs t)
    | TTupleOf p, TTuple (_ :: _ as us) when open_ p -> List.iter (unify a p) us   (* (1, 2) for a tuple[T, ...] *)
    | TUnion ps, t when open_ p -> unify_members a p ps t
    | _ -> unify_ a p t
  (* `S | Pattern[S]`: each member of the argument's type against the member of its shape, else
     against the type parameter *)
  and unify_members (a : A.expr) p ps t =
    let us = match t with TUnion us -> us | TOptional u -> [ u; TNone ] | t -> [ t ] in
    let shaped q u = match (q, u) with
      | TClass { origin = Some g; _ }, TClass j -> generic_of j == g
      | TFunc (qs, _), TFunc (us, _) -> List.length qs = List.length us
      | (TList _, TList _ | TDict _, TDict _ | TSet _, TSet _ | TTuple _, TTuple _) -> true
      | TVar _, _ -> false
      | q, u -> not (open_ q) && assignable ~target:q u in
    List.iter (fun u ->
        if u <> TNone then
          match List.find_opt (fun q -> shaped q u) ps, List.find_opt (function TVar _ as q -> open_ q | _ -> false) ps with
          | Some q, _ -> unify a q u
          | None, Some q -> unify a q u
          | None, None -> unify_ a p t) us
  and unify_ (a : A.expr) =
    Types.unify ~unknown:(fun n -> List.exists (fun (_, m) -> m = n) fresh)
      ~bind:(fun n t ->
          match List.assoc_opt n !bound with
          | None -> if t = TNone then error a.loc "None cannot tell the type of %s" (ty_name (TVar n)); bound := (n, t) :: !bound
          | Some b when equal_ty b t -> ()
          (* (a container that nothing is in yet, `h = []`: another argument tells what it holds) *)
          | Some b when Implicit.is_placeholder b -> bound := (n, t) :: List.remove_assoc n !bound
          | Some _ when Implicit.is_placeholder t -> ()
          | Some b when tower_param n && tower b <> None && tower t <> None ->
            if compare (tower t) (tower b) > 0 then bound := (n, t) :: List.remove_assoc n !bound
          | Some b -> error a.loc "expected %s, got %s" (ty_name b) (ty_name t))
      ~leaf:(fun p t ->
          (* a list or a dict of no known type in dynamic code: its items are Anys *)
          let items = match p with TList (TVar n) | TDict (TStr, TVar n) when t = TAny && dynamic_now () && not (tower_param n) && open_ p -> Some n | _ -> None in
          if Option.is_some items then
            let n = Option.get items in
            (if not (List.mem_assoc n !bound) then bound := (n, TAny) :: !bound)
          else if not (open_ p) && not (assignable ~target:p t) then error a.loc "expected %s, got %s" (ty_name p) (ty_name t)
          else if open_ p then error a.loc "expected %s, got %s" (ty_name (subst p)) (ty_name t)) in
  let item_ty = function TTupleOf t -> t | t -> t in
  (* a value of dynamic code for an Iterable parameter of a standard module: iter() of it, as CPython's function calls it. (Not a list
     of its items: something else may hold the iterator, and go on where the function stopped; or it has no end.) *)
  let any_items loc x = dyn "iter" (TIter TAny) loc [ x ] in
  (* a lambda whose parameter types are still open, or a generic function given as a value, is
     checked after the other arguments, which may fix them (takewhile(lambda x: x < 5, xs)); the
     arguments keep their order otherwise *)
  let pt_of i (how : [ `Item | `One | `Spread ]) =
    let p = List.nth params i in
    match rename (if how = `One then p.pty else item_ty p.pty) with
    | TVar m when (match List.assoc_opt m !bound with Some b -> Implicit.is_placeholder b | None -> false) -> TVar m
    | TVar m when tower_param m -> TVar m   (* stays open: a later argument may widen it *)
    | t -> subst t in
  let generic_fn n = match lookup_local fs n, global_of fs n with
    | None, Some (GFunc { fast = { type_params = _ :: _; _ }; _ }) -> true | _ -> false in
  (* a class for a Callable parameter (defaultdict(int, ...)): what it makes, where that is known *)
  let class_fn n pt = match pt with
    | (TFunc (ps, r) | TOptional (TFunc (ps, r))) when class_as_callable fs n ->
      let made = match n with
        | "int" -> Some TInt | "float" -> Some TFloat | "str" -> Some TStr | "bool" -> Some TBool
        | _ -> (match global_of fs n with Some (GClass c) when c.tparams = [] -> Some (TClass c) | _ -> None) in
      (match made with Some t when open_ r && not (List.exists open_ ps) -> Some (TFunc (ps, t)) | _ -> Some pt)
    | _ -> None in
  let later (_, (i, (a : A.expr), how)) = (match a.desc with
      | A.Name (n, _) when class_fn n (pt_of i how) <> None -> open_ (pt_of i how)
      | A.Lambda _ -> open_ (pt_of i how)
      | A.Name (n, _) when generic_fn n -> open_ (pt_of i how)   (* a generic function as a value: reduce(operator.add, xs) *)
      | A.Name _ | A.Attribute _ -> !Implicit.active && open_ (pt_of i how) && inferred_function fs a
      | _ -> false) in
  let numbered = List.mapi (fun j g -> (j, g)) given in
  let first, rest = List.partition (fun g -> not (later g)) numbered in
  let checked = List.map (fun (j, (i, (a : A.expr), how)) -> (j, (
      let pt = pt_of i how in
      let a = match pt with
        | (TIter _ | TOptional (TIter _)) when how <> `Spread && Option.fold ~none:false ~some:Stdmods.is_std_module home -> enum_as_list fs a
        | TList _ when how = `One && Option.fold ~none:false ~some:(fun m -> Dynamic.chooses m name) home -> W.of_sequence a
        | _ -> a in
      (* an open type guides only a lambda (its parameter types); other values give theirs *)
      let x = match (a.desc, how) with
        (* (and a standard module's function given a range or a tuple display: random.sample(range(100), 5)) *)
        | _ when (ctor || method_ || (match a.desc with A.Call ({ desc = A.Name ("range", _); _ }, _, []) -> builtin_name fs "range" | A.Tuple _ -> true | _ -> false))
                 && how = `One && Dunders.iterable_param pt <> None && Option.fold ~none:false ~some:Stdmods.is_std_module home
                 (* (a list of ints for an Iterable[float]: converted below) *)
                 && not (Dunders.iterable_param pt = Some TFloat && match a.desc with A.List _ -> not ctor | _ -> false) ->
          let t = Option.get (Dunders.iterable_param pt) in
          iterable_arg fs ~whole:ctor ~open_:(open_ t) t a
        | A.Lambda _, _ -> check_expr fs ~expected:pt a
        | A.Name (n, _), `One when class_fn n pt <> None -> check_expr fs ?expected:(class_fn n pt) a
        | A.Name (n, _), `One when generic_fn n && not (open_ pt) -> check_expr fs ~expected:pt a
        | _, `Spread -> check_expr fs a
        | _ -> if open_ pt then callable_wanted fs ~expected:pt (check_expr fs a) else check_expr fs ~expected:pt a in
      (* a `T | Any` (Hir.TMaybe): that type for a type parameter that may be any; a T where the
         parameter's bound or constraints, or its form, have no place for None *)
      let x = match pt with
        (* (what has its None by Wider_hints, given to a class for a T: of the type without it, and the class's own hint is read with the None) *)
        | TVar _ when ctor && how = `One && open_ pt && Wider_hints.any () && may_be_none x && Option.fold ~none:false ~some:Wider_hints.is_known (place_hint x)
                      && Hashtbl.mem var_hints (List.nth params i).pvar.vid ->
          widen_hint (Hashtbl.find var_hints (List.nth params i).pvar.vid);
          settle (Raises (none_where (Option.get (but_none x.ty)))) x
        | TVar m when maybe_none x && open_ pt
                      && not (List.exists (fun (orig, fresh) -> fresh = m && List.mem_assoc orig bounds) fresh) -> unwiden x
        | _ when maybe_none x && open_ pt && not (takes_none pt) ->
          settle (Raises (Printf.sprintf "expected %s, got NoneType" (match x.e with Widen { ty = TMaybe t; _ } -> ty_name t | _ -> ty_name pt))) x
        | _ -> x in
      (* an Iterable[T] parameter of a standard module: a list's, a tuple's or a str's iterator *)
      let x = match (pt, x.ty) with
        | TIter TAny, (TList t | TTupleOf t) when dynamic_now () && how <> `Spread && t <> TAny -> any_items a.loc (to_any a.loc x)
        | TIter TAny, (TTuple _ | TStr) when dynamic_now () && how <> `Spread -> any_items a.loc (to_any a.loc x)
        | TOptional (TIter TFloat), TList (TInt | TBool) when how <> `Spread && Option.fold ~none:false ~some:Stdmods.is_std_module home ->
          (* (random.choices' weights given as ints: a copy of them as floats; but deque(ints) of floats, by its hint, would keep them) *)
          if has_type_var (List.nth params i).pty then warn_int_as_float x.loc ~hint:"give it [float(x) for x in ...]";
          fst (iter_source fs (call_rt (runtime ~allocates:(Some "allocates a list") ~escape:ArgsPrinted (CFunc "snakehead::list_as_floats")) (TList TFloat) x.loc [ x ]))
        | (TIter _ | TOptional (TIter _)), (TList _ | TTupleOf _ | TStr) when how <> `Spread && Option.fold ~none:false ~some:Stdmods.is_std_module home ->
          fst (iter_source fs x)
        (* (wait() and as_completed() of a dict's keys or a set: CPython makes a set of them itself) *)
        | TIter _, (TDict _ | TSet _) when how <> `Spread && Option.bind home (Hashtbl.find_opt mod_pynames) = Some "concurrent.futures._base" ->
          fst (iter_source fs (dict_keys_list x))
        | TIter _, TClass _ when how <> `Spread && Dunders.find x.ty "__iter__" <> None && Option.fold ~none:false ~some:Stdmods.is_std_module home ->
          fst (iter_source fs x)
        | TIter _, TAny when dynamic_now () && how <> `Spread && Option.fold ~none:false ~some:Stdmods.is_std_module home ->
          any_items a.loc x
        | _ -> x in
      (* an i32 for a T: T is i32, where T may be one (not of a list of types without it, such as (int, float)) *)
      let x = match rename (List.nth params i).pty, x.e with
        | TVar m, Widen { ty = TFixed _ as t; _ } when how = `One
            && (match Option.bind (List.find_opt (fun (_, m') -> m' = m) fresh) (fun (orig, _) -> List.assoc_opt orig bounds) with
                | None | Some TOrdered -> true
                | Some (TConstraints cs) -> List.exists (equal_ty t) cs
                | Some (TBound _) -> false) -> unwiden x
        | _ -> x in
      (* a Thread's target (stdlib/threading.py's _call1 and the others, Syntax.Threads): what it
         returns is dropped, as CPython drops it *)
      let x = match x.ty with
        | TFunc (ps, _) when i = 0 && home = Some "threading" && String.starts_with ~prefix:"_call" name -> { x with ty = TFunc (ps, TNone) }
        (* a thread pool's, whose Future is then a Future[Any] that gives None (None is no type argument yet) *)
        | TFunc (ps, TNone) when i = 1 && !cur_mod <> Option.value home ~default:!cur_mod && Option.bind home (Hashtbl.find_opt mod_pynames) = Some pool_module ->
          Type_args.note ps;   (* as a call of the program's does *)
          let given = mk (Call ((match pool_function a.loc (Option.get home) "_none" (List.length ps) with
              | { fast = { type_params = []; _ }; _ } as f -> Func f | f -> Generic (f, ps)), [ x ], [ 0 ])) (TFunc (ps, TAny)) a.loc in
          given
        | _ -> x in
      (match how with
       | `Spread -> (
         match x.ty with
         | TList u | TTupleOf u -> if open_ pt then unify a pt u
         | TTuple us -> if open_ pt then List.iter (unify a pt) us
         | t -> error a.loc "*%s: only a list or a tuple can be spread into arguments" (ty_name t))
       | _ -> if open_ pt then unify a pt x.ty);
      (i, (a, x, how))))) (first @ rest) in
  let checked = List.map snd (List.sort (fun (j, _) (k, _) -> compare j k) checked) in
  let tys = List.map (fun (_, m) ->
      match List.assoc_opt m !bound with
      | Some t -> t
      | None when dynamic_now () -> TAny   (* (queue.Queue()) *)
      (* an object with nothing in it yet (deque(), defaultdict(int)): partial, as an empty list is, settled by its first use *)
      | None when ctor && !Implicit.active && not (runs_on ()) && bounds = [] ->
        Implicit.empties := !Implicit.empties + 1;
        partial_part fs loc (own_place loc) (List.assoc m (List.map (fun (a, b) -> (b, a)) fresh))
      | None -> error loc "the type of %s could not be inferred from the arguments" (List.assoc m (List.map (fun (a, b) -> (b, a)) fresh))) fresh in
  (* bounds and constraints: what a call binds a type parameter to must meet them *)
  List.iter2 (fun (orig, _) t ->
      match List.assoc_opt orig bounds with
      | Some (TBound (TClass p)) when is_protocol p && t = TAny ->
        error loc "an Any value where %s is expected: an Any cannot become a Protocol (isinstance() with one is not supported); narrow it to a class first" p.cname
      | Some (TBound (TClass p)) when is_protocol p && not (satisfies t (TBound (TClass p))) ->
        error loc "%s does not conform to the Protocol %s: %s" (ty_name t) p.cname
          (match class_of_value t with
           | Some c -> Option.value (conform_error c p) ~default:"its members differ"
           | None -> "it is not a class")
      | Some b when not (satisfies t b) ->
        error loc "%s would be %s, which does not meet its %s" orig (ty_name t)
          (match b with
           | TBound b -> "bound " ^ ty_name b
           | TConstraints cs when Types.is_numeric cs -> "bound Numeric (int, float, the fixed-width ints i8 ... u64, decimal.Decimal and fractions.Fraction)"
           | TConstraints cs -> "constraints (" ^ String.concat ", " (List.map ty_name cs) ^ ")"
           | TOrdered -> "bound Ordered (int, float, str, bool, fixed-width numbers, tuples of int, float, str and bool, and classes with __lt__, __le__, __gt__ and __ge__)")
      | _ -> ()) fresh tys;
  Type_args.note tys;
  Type_args.give (Option.value home ~default:!cur_mod) tps tys;
  let slots = Array.make n None in
  let pack = ref [] in
  List.iter (fun (i, ((a : A.expr), (x : expr), how)) ->
      let pt = subst (rename (List.nth params i).pty) in
      match how with
      | `One ->
        (* a standard function's constrained parameter joined to int or float: a bool or an int
           argument is converted as a standard module's argument is (std_float) *)
        let x = match (rename (List.nth params i).pty, pt) with
          | TVar m, (TInt | TFloat) when tower_param m && Option.fold ~none:false ~some:Stdmods.is_std_module home -> std_float fs pt x
          (* a user function's: the bool is converted too (an int is, for a float, by expect_ty),
             with the warning of an int where a float is expected (SPEC.md 8.1 item 14): CPython keeps the bool *)
          | TVar m, (TInt | TFloat) when tower_param m && x.ty = TBool ->
            Syntax.Diag.warn Syntax.Diag.Diff x.loc ~hint:"write int(x) where the bool becomes a number"
              "a bool given to a constrained type parameter that also takes a number is converted to one, which prints as 1 or 0 (CPython keeps the bool)";
            std_float fs pt x
          | _ -> x in
        let p = List.nth params i in
        slots.(i) <- Some (into ?who:(param p.pvar) ?hint:(var_hint p.pvar pt) (hinted_var p.pvar && not (has_type_var p.pty)) (fun () -> expect_ty a.loc ~target:pt x))
      | `Item -> pack := (expect_ty a.loc ~target:(item_ty pt) x, false) :: !pack
      | `Spread ->
        let t = item_ty pt in
        (match x.ty with
         | TList u | TTupleOf u when spreads_as t u -> ()
         | TTuple us when List.for_all (spreads_as t) us -> ()
         | _ -> error a.loc "a %s spread into *args, whose items are of type %s" (ty_name x.ty) (ty_name t));
        pack := (x, true) :: !pack) checked;
  (* the order of evaluation: *args where its first item is *)
  let order = ref [] in
  List.iter (fun (i, (_, _, how)) -> if how = `One || not (List.mem i !order) then order := i :: !order) checked;
  (match vararg with
   | Some vi -> slots.(vi) <- Some (pack_args (subst (rename (List.nth params vi).pty)) loc (List.rev !pack))
   | None -> ());
  let xs = List.mapi (fun i p ->
      match slots.(i) with
      | Some x -> (if not (List.mem i !order) then order := i :: !order); x
      | None -> (
        match p.pdefault with
        | Some ({ e = (None_ | ToUnion (_, { e = None_; _ })); _ } as d) when has_type_var p.pty ->
          (* None for a `T | None` parameter: of the type this call gives it *)
          order := i :: !order;
          expect_ty loc ~target:(subst (rename p.pty)) (mk None_ TNone d.loc)
        | Some d ->
          order := i :: !order;
          (* a constrained parameter's default, of the type this call gives it (Decl.signature) *)
          let t = subst (rename p.pty) in
          if has_type_var p.pty && not (has_type_var t) && not (equal_ty d.ty t) then
            (* (of a standard module, whose text says so: no warning at the caller's file) *)
            if t = TFloat && d.ty = TInt && Option.fold ~none:false ~some:Stdmods.is_std_module home then mk (ToFloat d) TFloat d.loc
            else expect_ty loc ~target:t d
          else d
        | None -> error loc "missing %sargument %s" (if p.pkind = KwOnly then "keyword-only " else "") p.pname)) params in
  let ret = subst (rename fret) in
  (* a type parameter used as a dict key or set element must be hashable where it is called *)
  List.iter (fun (p : param) -> check_keys loc (subst (rename p.pty))) params;
  (tys, xs, List.rev !order, ret)

(* itertools.product() and zip_longest() of iterables whose items are of several types, and groupby() whose key gives another
   type than theirs: the function of stdlib/itertools.py for that, and its arguments (typeshed's overloads) *)
let mixed_variant fs (fn : func) (args : A.expr list) (kws : A.keyword list) : (func * A.expr list) option =
  let find suffix = match Option.bind (Hashtbl.find_opt pctx.module_globals fn.fmod) (fun g -> Hashtbl.find_opt g ("_snk_" ^ fn.name ^ "_mixed" ^ suffix)) with
    | Some (GFunc g) -> Some g
    | _ -> None in
  let typed f = match Anys.tried f with t -> Some t | exception Syntax.Diag.Error _ -> None in
  (* (of a type this can tell: any other iterable is left to the function itself) *)
  let item (a : A.expr) = match a.desc with
    | A.Call ({ desc = A.Name ("range", _); _ }, _, _) when builtin_name fs "range" -> Some TInt
    | A.Starred _ | A.Comp (`Gen, _, _) -> None
    | _ -> Option.bind (typed (fun () -> (as_bound (check_expr fs a)).ty)) (function
        | TList t | TTupleOf t | TSet t | TFrozenSet t | TDict (t, _) | TIter t | TGen (t, _, _) -> Some t
        | TTuple (t :: ts) when List.for_all (equal_ty t) ts -> Some t
        | TStr -> Some TStr
        | _ -> None) in
  if not (fn.fmod = "itertools" && !cur_mod <> "itertools" && Stdmods.is_std_module "itertools") || dynamic_now () then None
  else match fn.name, args, kws with
    | ("product" | "zip_longest"), _ :: _ :: _, [] when List.length args <= 4 -> (
      let items = List.map item args in
      match items with
      (* (one of no type yet, an empty list's, takes that of the others) *)
      | Some t :: _ when List.for_all (function Some t -> not (Implicit.mentions_placeholder t) | None -> false) items && List.exists (fun u -> not (equal_ty t (Option.get u))) items ->
        Option.map (fun g -> (g, args)) (find (if fn.name = "product" then "_" ^ string_of_int (List.length args) else ""))
      | _ -> None)
    | "groupby", [ xs; key ], [] | "groupby", [ xs ], [ { arg = Some "key"; value = key; _ } ] -> (
      match item xs with
      | Some t when key.desc <> A.Constant A.None_ && not (Implicit.mentions_placeholder t) -> (
        match typed (fun () -> callable_wanted fs ~expected:(TFunc ([ t ], TVar "K'")) (check_expr fs ~expected:(TFunc ([ t ], TVar "K'")) key)) with
        | Some { ty = TFunc ([ _ ], r); _ } when not (equal_ty r t || has_type_var r || Implicit.mentions_placeholder r) -> Option.map (fun g -> (g, [ xs; key ])) (find "")
        | _ -> None)
      | _ -> None)
    | _ -> None

(* The standard functions whose optional arguments `*args` counts (functools.reduce:,
   itertools.islice:; no value of the argument type can stand for "not given"). typeshed
   gives them overloads, so mypy rejects a call of the wrong arity: so does the checker, when
   the arity is known (no `*` argument; with one, the stdlib function raises CPython's
   TypeError when it runs, as CPython does and mypy accepts). reduce's `initial=` (CPython 3.14
   takes it by keyword) is passed as the third argument. *)
let std_counted_args loc (fn : func) (args : A.expr list) (kws : A.keyword list) =
  let spread = List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args in
  match (Stdmods.is_std_module fn.fmod, fn.fmod, fn.name) with
  | true, "functools", "reduce" ->
    let initial, kws = List.partition (fun (k : A.keyword) -> k.arg = Some "initial") kws in
    let args = args @ List.map (fun (k : A.keyword) -> k.value) initial in
    let n = List.length args in
    if not spread && n > 3 then
      error loc "reduce() takes at most 3 arguments (%d given): CPython raises this TypeError when the call runs, mypy rejects it (no overload variant of \"reduce\" matches)" n;
    (args, kws)
  | true, "itertools", "islice" ->
    let n = List.length args in
    if not spread && kws = [] && n < 2 then
      error loc "islice expected at least 2 arguments, got %d: CPython raises this TypeError when the call runs, mypy rejects it (no overload variant of \"islice\" matches)" n;
    if not spread && kws = [] && n > 4 then
      error loc "islice expected at most 4 arguments, got %d: CPython raises this TypeError when the call runs, mypy rejects it (no overload variant of \"islice\" matches)" n;
    (args, kws)
  | _ -> (args, kws)

(* A call of a generic function: its type parameters are inferred from the arguments, in
   order, so that a lambda argument knows its parameter types from earlier arguments. *)
let rec generic_call fs loc (fn : func) (args : A.expr list) (kws : A.keyword list) =
  result_by_values fs loc fn args;
  let whole = Option.bind (Hashtbl.find_opt pctx.module_globals fn.fmod) (fun g -> Hashtbl.find_opt g ("_snk_" ^ fn.name ^ "_of_range")) in
  match (if Dynamic.chooses fn.fmod fn.name then range_parts fs args else None), whole with
  | Some args, Some (GFunc g) ->
    (* random.choice(range(n)): no list of its items *)
    let xs, order = bind_args ~floats:true fs loc g.fsig.params args kws in
    mk (Call (Func g, xs, order)) g.fsig.ret loc
  | _ ->
  match args with
  | ({ desc = A.Call _ | A.Subscript _ | A.Attribute _; _ } as a) :: rest
    when (fn.fmod = "bisect" || fn.fmod = "heapq") && !cur_mod <> fn.fmod && not (objects_path a)
         && Option.bind (Hashtbl.find_opt pctx.module_globals fn.fmod) (fun g -> Hashtbl.find_opt g (objects_variant fn.name)) <> None ->
    (* the list first, once, then by its name *)
    bind_first ~always:true fs "heap" loc (check_expr fs a) (fun x ->
        match x.e with
        | Local v -> Hashtbl.replace fs.local_names v.vname (); generic_call fs loc fn (a_name v.vname a.loc :: rest) kws
        | _ -> assert false)
  | _ ->
  match objects_function fs fn args with
  | Some by ->
    let less = { A.arg = Some "less"; value = order_lambda loc A.Lt; kloc = loc } in
    generic_call fs loc by args (kws @ [ less ])
  | None ->
  match mixed_variant fs fn args kws with
  | Some (g, args) -> generic_call fs loc g args []
  | None ->
  let args, kws = std_counted_args loc fn args kws in
  let tys, xs, order, ret = infer_generic fs ~home:fn.fmod loc fn.name fn.fast.type_params fn.fsig.params fn.fsig.ret args kws in
  mk (Call (Generic (fn, tys), xs, order)) ret loc

(* A generic function as a value of the function type Callable[pts, r]: its type parameters
   from the parameter types. *)
let generic_ref fs loc (fn : func) pts r =
  if fn.generator <> None then error loc "a generator as a value is not supported";
  plain_params loc fn.name fn.fsig.params;
  if List.length pts <> List.length fn.fsig.params then
    error loc "%s takes %d argument(s), where a function of %d is expected" fn.name (List.length fn.fsig.params) (List.length pts);
  let names = List.map (fun (t : A.type_param) -> t.tname) fn.fast.type_params in
  let bound = Hashtbl.create 4 in
  let mismatch () =
    error loc "%s, a %s, is not a %s" fn.name
      (ty_name (TFunc (List.map (fun p -> p.pty) fn.fsig.params, fn.fsig.ret))) (ty_name (TFunc (pts, r))) in
  let unify =
    unify ~unknown:(fun n -> List.mem n names)
      ~bind:(fun n t ->
          match Hashtbl.find_opt bound n with
          | None -> Hashtbl.replace bound n t
          | Some b -> if not (equal_ty b t) then mismatch ())
      ~leaf:(fun p t -> if not (equal_ty p t) then mismatch ()) in
  List.iter2 (fun p t -> unify p.pty t) fn.fsig.params pts;
  let tys = List.map (fun n -> match Hashtbl.find_opt bound n with Some t -> t | None -> mismatch ()) names in
  let bounds = type_param_bounds ~home:fn.fmod (home_env fs (Some fn.fmod)) fn.fast.type_params in
  List.iter2 (fun n t ->
      match List.assoc_opt n bounds with
      | Some b when not (satisfies t b) -> error loc "%s would be %s, which does not meet its bound or constraints" n (ty_name t)
      | _ -> ()) names tys;
  let rec subst = function
    | TVar n when List.mem n names -> List.assoc n (List.combine names tys)
    | t -> map_ty subst t in
  let ret = subst fn.fsig.ret in
  if not (equal_ty ret r) then mismatch ();
  Type_args.note tys;   (* as a call does: the effects read which classes a T may be *)
  mk (GenericRef (fn, tys)) (TFunc (pts, ret)) loc
