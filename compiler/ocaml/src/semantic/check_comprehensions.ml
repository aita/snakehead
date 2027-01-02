(* SPDX-License-Identifier: MIT *)
(* Checking comprehensions and generator expressions, as the loops that they are, and any() and all() of one. *)

open Hir
open Context
open Types
open Builtins
open Check_base
open Check_tools
module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast
module Lower = H1.Lower

(* What the consumer of a generator expression does with an element ([make]'s statements), the
   generator suspended: a StopIteration of its own is not the generator's *)
let consumer fs (cs : comp_state) loc make =
  match cs.cs_running with
  | None -> make ()
  | Some running ->
    let v = match !running with
      | Some v -> v
      | None ->
        let v = new_var (Hidden.part "running" cs.cs_loc) TBool in
        running := Some v;
        v in
    let set b = mk_stmt (Assign (v, mk (Bool b) TBool loc)) loc in
    let off = set false in
    let does = make () in
    (off :: does) @ [ set true ]

(* (an element that waits on a recursive call was left out: so is what the comprehension is in) *)
let no_element : 'a. A.loc -> 'a = fun loc ->
  match Implicit.current () with
  | Some i when !Implicit.active && i.skipped -> raise (Implicit.Pending i.key)
  | _ -> error loc "this comprehension has no element"

(* After an inner loop of any() or all(): the outer one breaks too once the answer is known *)
let comp_done (cs : comp_state) loc =
  let one s = [ mk_stmt s loc ] in
  (* (none: the items of the inner loop have no type yet, and its body was not checked) *)
  let res = match !(cs.cs_result) with Some r -> r | None -> no_element loc in
  if cs.cs_kind = `First then
    one (If (mk (Compare (A.Gt, call_builtin Len TInt loc [ mk (Local res) res.vty loc ], mk (Int 0L) TInt loc)) TBool loc, [ mk_stmt Break loc ], []))
  else
  let v = mk (Local res) TBool loc in
  one (If ((if cs.cs_kind = `Any then v else mk (Not v) TBool loc), [ mk_stmt Break loc ], []))

(* [elt for t in it if c ...]: the loops, written as for statements whose variables are the
   comprehension's own, appending to a hidden list; it is made empty first. Gives the
   statements and the list's name. *)
let desugar_comp fs ~expected (loc : A.loc) kind (elts : A.expr list) (gens : A.comprehension list) =
  (* (list([k.v for k in ks][0]): the one inside begins where this one does, with a list of its own) *)
  let same = W.exists_expr (fun (e : A.expr) -> match e.desc with
      | A.Comp _ -> (e.loc.line, e.loc.col) = (loc.line, loc.col) | _ -> false) in
  let name = Hidden.comp loc ^ (match gens with g :: _ when same g.iter -> "_of" | _ -> "") in
  if dynamic_now () then
    List.iter (fun (g : A.comprehension) ->
        match g.iter.desc with A.Comp (`Gen, _, _) -> Hashtbl.replace used_up (!cur_mod, g.iter.loc) () | _ -> ()) gens;
  let result = ref None in
  let running, gens = match gens with
    | ({ ifs = m :: ifs; _ } as g) :: rest when m == genexp_mark -> (Some (ref None), { g with ifs } :: rest)
    | _ -> (None, gens) in
  (* the markers of comp_state: statements of their own, found by identity *)
  let append = { A.s = A.Pass; sloc = loc } in
  (* any() and all() leave every loop at their answer: after an inner loop, the outer one
     breaks too *)
  let done_ = { A.s = A.Pass; sloc = loc } in
  let shortcut = (match kind with `Any | `All | `First -> true | _ -> false) in
  let rec build = function
    | [] -> [ append ]
    | (g : A.comprehension) :: rest ->
      let inner = build rest in
      let inner = if rest <> [] && shortcut then inner @ [ done_ ] else inner in
      let guarded = List.fold_right (fun c b -> [ { A.s = A.If (c, b, []); sloc = loc } ]) g.ifs inner in
      [ { A.s = A.For (g.target, g.iter, guarded, []); sloc = loc } ] in
  let body = build gens in
  let saved_state = fs.comp_state and saved_scoped = fs.scoped in
  let elt_ty, val_ty = match (kind, expected) with
    (* (anything may be put in it later; where types are inferred, a list like a display's, of its items' type) *)
    | (`List | `First), (None | Some TAny) when dynamic_now () && not (mixed_now () && expected = None) -> (Some TAny, None)
    | (`List | `First), Some (TList t) | `Set, Some (TSet t) -> (Some t, None)
    | `Dict, Some (TDict (k, v)) -> (Some k, Some v)
    | (`Set | `Dict), Some TAny -> (Some TAny, Some TAny)
    | _ -> (None, None) in
  (* the list is made before the loops: its statement id comes first (placement goes by ids) *)
  let init_id = fresh_id () in
  let running_id = fresh_id () in
  List.iter (fun id -> Hashtbl.replace pctx.stmt_ids id loc) [ init_id; running_id ];
  fs.comp_state <- Some { cs_result = result; cs_kind = kind; cs_elt = elt_ty; cs_val = val_ty; cs_hinted = expected <> None && !into_hinted = Hinted; cs_name = name; cs_loc = loc;
                          cs_elts = elts; cs_append = append; cs_done = done_; cs_running = running;
                          cs_any = (match (kind, expected) with (`Set | `Dict), Some TAny -> true | _ -> false) };
  let stmts = Fun.protect ~finally:(fun () -> fs.comp_state <- saved_state; fs.scoped <- saved_scoped)
      (fun () ->
         let stmts = unsaid (fun () -> check_block fs body) in
         match running with
         | Some running -> genexp_body fs loc ~running ~running_id stmts
         | None -> stmts) in
  let res = match !result with Some r -> r | None -> no_element loc in
  Hashtbl.replace fs.vars name res;
  let empty = match res.vty with
    | TBool -> mk (Bool (kind = `All)) TBool loc
    | TAny -> dyn (if kind = `Set then "builtin:set" else "builtin:dict") TAny loc []
    | TSet _ -> call_builtin_ SetLit res.vty loc [] []
    | TDict _ -> call_builtin_ DictLit res.vty loc [] []
    | _ -> mk (ListLit []) res.vty loc in
  ({ s = Assign (res, empty); id = init_id; sloc = loc } :: stmts, name)

(* The append of a comprehension's element to the hidden local it builds *)
let comp_append fs (cs : comp_state) loc =
  let one s = [ mk_stmt s loc ] in
  (* the append of a comprehension's element *)
  let elts = cs.cs_elts in
  (* an element that is itself a comprehension: its loops first (not where a dict's key, which is
     evaluated before it, has to come before them: [hoist]) *)
  let element ?(hoist = true) (e : A.expr) expected =
    let pre, e = match comp_form_stmt e with
      | Some (kind, inner, gens) when hoist ->
        let pre, name = desugar_comp fs ~expected e.loc kind inner gens in
        (pre, A.mk (A.Name (name, A.Made)) e.loc)
      | _ -> ([], e) in
    let x = match expected with
      | Some t when not (has_type_var t) -> expect_ty e.loc ~target:t (check_expr fs ~expected:t e)
      | _ -> unwiden (check_expr fs e) in
    (* None where an object or None is expected keeps its own type: the elements' is the one expected *)
    let x = match expected with Some (TOptional _ as t) when x.ty = TNone && not (has_type_var t) -> { x with ty = t } | _ -> x in
    if x.ty = TNone then error e.loc "None as a comprehension's element is not supported";
    (* dynamic code's list holds Anys, a tuple among them, so that anything may be put in it later *)
    let x = if dynamic_now () && expected = Some TAny && x.ty <> TAny && dyn_boxable [ x ] then to_any e.loc x else x in
    (pre, x) in
  (* (a name a test narrowed to some of the Literal's values is held as the Literal expected) *)
  let held (x : expr) expected = match (expected, x.ty) with
    | Some (TLiteral _ as t), TLiteral _ when assignable ~target:t x.ty -> t
    | _ -> x.ty in
  let res_ty_of xs = match (cs.cs_kind, xs) with
    | (`List | `First), [ (x : expr) ] ->
      TList (match (cs.cs_elt, x.ty) with Some (TClass a as t), TClass b when subclass b a -> t | _ -> held x cs.cs_elt)
    | (`Set | `Dict), _ when cs.cs_any -> TAny
    | `Set, [ x ] -> require_hashable `Elt x.loc x.ty; TSet (held x cs.cs_elt)
    | `Dict, [ k; v ] -> require_hashable `Key k.loc k.ty; TDict (held k cs.cs_elt, held v cs.cs_val)
    | _ -> assert false in
  let pre_and_xs = match (cs.cs_kind, elts) with
    | `Dict, [ k; v ] ->
      let settled = match k.desc with
        | A.Constant _ -> true
        | A.Name (n, _) -> (match lookup_local fs n with Some v -> not v.boxed && v.vglobal = None | None -> false)
        | _ -> false in
      let k = element k cs.cs_elt in
      [ k; element ~hoist:settled v cs.cs_val ]
    | _, [ e ] -> [ element e cs.cs_elt ]
    | _ -> assert false in
  let pre = List.concat_map fst pre_and_xs and xs = List.map snd pre_and_xs in
  let res = match !(cs.cs_result) with
    | Some r -> r
    | None ->
      let r = new_var cs.cs_name (res_ty_of xs) in
      cs.cs_result := Some r;
      r in
  let target = mk (Local res) res.vty loc in
  (* a set's __hash__ and __eq__ of an element: its consumer's work, once the element is made *)
  let runs_code = cs.cs_running <> None && (cs.cs_kind = `Set || cs.cs_any) && (cs.cs_any || List.exists (fun (x : expr) -> classes_in_ty [] x.ty <> []) xs) in
  let held, xs = if not runs_code then ([], xs)
    else List.split (List.map (fun (x : expr) ->
        let v, s = hold_hidden fs loc "element" x.loc x in (s, mk (Local v) x.ty x.loc)) xs) in
  let stmt = match (res.vty, xs) with
    | TAny, [ x ] -> ExprStmt (dyn "callmethod:add" TAny loc [ target; as_bound x ])
    | TAny, [ k; v ] -> ExprStmt (dyn_ordered "setitem" TNone loc [ target; as_bound k; as_bound v ] [ 1; 2; 0 ])
    | TList t, [ x ] -> ExprStmt (call_builtin Append TNone loc [ target; expect_ty x.loc ~target:t x ])
    | TSet t, [ x ] -> ExprStmt (call_rt_ (container_method_info res.vty "add" ~nargs:1 ~ret:TNone ~writes:true ~fails:false) TNone loc [ target; expect_ty x.loc ~target:t x ] [ 0; 1 ])
    | TDict (kt, vt), [ k; v ] ->
      (* the key, then the value, as CPython evaluates them *)
      ExprStmt (call_builtin_ DictSet TNone loc [ target; expect_ty k.loc ~target:kt k; expect_ty v.loc ~target:vt v ] [ 0; 1; 2 ])
    | _ -> assert false in
  pre @ (if runs_code then held @ consumer fs cs loc (fun () -> one stmt) else one stmt) @ (if cs.cs_kind = `First then one Break else [])

let comp_of fs ?expected loc kind (elts : A.expr list) (gens : A.comprehension list) =
  let pre, name = desugar_comp fs ~expected loc kind elts gens in
  let res = Hashtbl.find fs.vars name in
  mk (Comp (pre, res)) res.vty loc

(* A generator expression of dynamic code as a value: a hidden nested generator, made and called
   where the expression is. Its first iterable is taken there, as CPython takes it. A local it reads
   is read as it runs, as CPython does: where the function may assign it again it is passed a lambda
   that reads it (the variable's cell), and otherwise its value. A comprehension's variable has no
   cell: its value is passed where the generator is used up at once ([used_up]) *)
let mark_used_up (f : A.expr) (args : A.expr list) =
  if (match f.desc with
      | A.Name (("tuple" | "list" | "set" | "frozenset" | "dict" | "sum" | "min" | "max" | "any" | "all" | "sorted" | "bytes"), _)
      | A.Attribute (_, ("join" | "extend" | "update")) -> true
      | _ -> false) then
    List.iter (fun (a : A.expr) -> match a.desc with A.Comp (`Gen, _, _) -> Hashtbl.replace used_up (!cur_mod, a.loc) () | _ -> ()) args

let dyn_genexp fs (loc : A.loc) (x : A.expr) (gens : A.comprehension list) =
  let name n = A.mk (A.Name (n, A.Made)) loc in
  let any = Dynamic.any_ann loc in
  let held n = if n = "self" then "_gen_self" else n in
  let used = Hashtbl.create 16 in
  let rest = List.mapi (fun i (g : A.comprehension) -> if i = 0 then { g with iter = name "_gen_iter" } else g) gens in
  W.names_in_expr used { x with desc = A.Comp (`Gen, [ x ], rest) };
  let bound = List.concat_map (fun (g : A.comprehension) -> W.target_names g.target) gens in
  let captured = Hashtbl.fold (fun n () acc -> n :: acc) used [] |> List.sort_uniq compare
                 |> List.filter (fun n -> not (List.mem n bound) && n <> "_gen_iter"
                                          && (match lookup_local fs n with
                                              | Some v -> v.vglobal = None   (* (a module variable is read where it is) *)
                                              | None -> n = "self" && fs.self_cls <> None)) in
  let read n = "_gen_read_" ^ n in
  let shared = List.filter (fun n ->
      match lookup_local fs n with
      | None -> false
      | Some v ->
        let rec owner s =
          if (match Hashtbl.find_opt s.vars n with Some w -> w == v | None -> false)
          || List.exists (function Some w -> w == v | None -> false) s.handler then Some s
          else match s.outer with Some o -> owner o | None -> None in
        match owner fs with
        | None ->
          if not (Hashtbl.mem used_up (!cur_mod, loc)) then
            error loc "a generator expression that reads %s, a comprehension's variable, is supported in dynamic code only where it is used up at once (tuple(...), sum(...), a for clause): CPython reads %s as the generator runs" n n;
          false
        | Some s ->
          v.boxed || Hashtbl.mem s.cells n
          || W.assignments s.body_ast n + (if List.mem n s.param_names then 1 else 0) > 1) captured in
  let rename e =
    Lower.of_syntax (Syntax.Mangle.expr held (A.to_syntax e))
    |> W.replace_names (fun n l -> if List.mem n shared then Some (A.mk (A.Call (A.mk (A.Name (read n, A.Made)) l, [], [])) l) else None) in
  let rec nest = function
    | [] -> [ { A.s = A.Expr (A.mk (A.Yield (Some (rename x))) loc); sloc = loc } ]
    | (g : A.comprehension) :: more ->
      let inner = List.fold_right (fun c body -> [ { A.s = A.If (rename c, body, []); sloc = loc } ]) g.ifs (nest more) in
      [ { A.s = A.For (g.target, rename g.iter, inner, []); sloc = loc } ] in
  let arg n = { A.name = n; annotation = Some any; aloc = loc } in
  let reader = S.mk (S.Subscript (S.mk (S.Name "Callable") loc, S.mk (S.Tuple [ S.mk (S.List []) loc; any ]) loc)) loc in
  let param n = if List.mem n shared then { (arg (read n)) with annotation = Some reader } else arg (held n) in
  let given n =
    if List.mem n shared then
      A.mk (A.Lambda ({ A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] }, name n)) loc
    else name n in
  let fname = Printf.sprintf "_genexpr_%d_%d" loc.line loc.col in
  Syntax.Ctxmgr.name_source fname loc.line "<genexpr>";
  let f = { A.fname;
            fargs = { A.posonlyargs = []; args = arg "_gen_iter" :: List.map param captured; vararg = None; kwonlyargs = [];
                      kw_defaults = []; kwarg = None; defaults = [] };
            body = nest rest; decorators = []; returns = Some (S.mk (S.Subscript (S.mk (S.Name "Iterator") loc, any)) loc); type_params = []; is_async = false } in
  let made = check_stmt fs { A.s = A.FunctionDef f; sloc = loc } in
  let first = A.mk (A.Call (name "iter", [ (List.hd gens).iter ], [])) loc in
  let call = to_any loc (check_expr fs (A.mk (A.Call (name fname, first :: List.map given captured, [])) loc)) in
  let res = new_var Hidden.genexpr TAny in
  res.cname_ <- Names.cpp (Printf.sprintf "genexpr_%d_%d" loc.line loc.col);
  let last = mk_stmt (Assign (res, call)) loc in
  mk (Comp (made @ [ last ], res)) TAny loc

(* super() in a generator expression, outside its first iterable: CPython runs it in the
   generator's own function, which has no __class__ cell (TypeError); a comprehension is
   inlined (PEP 709) and may use it *)
let no_super_in_genexp (e : A.expr) =
  let rec scan (x : A.expr) =
    match x.desc with
    | A.Call ({ desc = A.Name ("super", _); _ }, _, _) ->
      error x.loc "super() inside a generator expression is not supported (CPython raises TypeError: the generator is a function of its own); use a list comprehension"
    | _ -> List.iter scan (W.children x) in
  match e.desc with
  | A.Comp (`Gen, [ x ], gens) ->
    scan x;
    List.iteri (fun i (g : A.comprehension) -> scan g.target; if i > 0 then scan g.iter; List.iter scan g.ifs) gens
  | _ -> ()

(* A generator expression passed to a builtin that takes all its elements before doing
   anything else (sum, min, max, sorted, list, str.join): the list comprehension it gives. *)
let genexp_as_list (e : A.expr) =
  no_super_in_genexp e;
  match e.desc with A.Comp (`Gen, [ x ], gens) -> { e with desc = A.Comp (`List, [ x ], as_genexp gens) } | _ -> e

(* The class of the object a name holds: self, a local's or a module variable's *)
let class_of_name fs n =
  if n = "self" && lookup_local fs n = None then fs.self_cls
  else match lookup_local fs n with
    | Some { vty = TClass c; _ } -> Some c
    | Some _ -> None
    | None -> (match global_of fs n with Some (GVar { vty = TClass c; _ }) -> Some c | _ -> None)

(* An expression giving an iterator, seen without checking it: a call of iter(), reversed(),
   map(), filter() or a generator function, or a local holding an iterator; and a range(...),
   whose values the comprehension takes as a loop over it does *)
let iterator_arg fs (e : A.expr) =
  (match e.desc with A.Call ({ desc = A.Name (n, _); _ }, _, _) -> n = Hidden.builtin "iter and len" | _ -> false) ||
  (Dunders.may_iterate ~builtin:(builtin_name fs) e
   && (match (check_expr fs e).ty with
       | TIter _ | TGen _ -> true
       | t -> Dunders.find t "__iter__" <> None || Dunders.host_container t <> None)) ||
  match e.desc with
  | A.Call ({ desc = A.Name (n, _); _ }, _, _) when builtin_name fs n -> List.mem n [ "map"; "filter"; "iter"; "reversed"; "zip"; "enumerate"; "range" ]
  | A.Call ({ desc = A.Name (g, _); _ }, _, _) when lookup_local fs g = None -> (
    (* a generator function, or a function giving an iterator (itertools.islice(...), which the
       front end names by its module's key) *)
    match global_of fs g with
    | Some (GFunc { generator = Some _; _ }) -> true
    | Some (GFunc { fsig = { ret = TIter _ | TGen _; _ }; _ }) -> true
    | _ -> false)
  | A.Name (n, _) -> (match lookup_local fs n with Some { vty = TIter _ | TGen _; _ } -> true | _ -> false)
  | A.Attribute ({ desc = A.Name (n, _); _ }, f) -> (
    (* a field holding an iterator, of self or of a local *)
    match Option.bind (class_of_name fs n) (fun c -> Option.map (fun fld -> member_ty c fld.fty) (find_field c f)) with
    | Some (TIter _ | TGen _) -> true
    | _ -> false)
  | A.Call ({ desc = A.Attribute ({ desc = A.Name (n, _); _ }, m); _ }, _, _) -> (
    (* a generator method's call, on self, a local or a module variable: list(obj.gen()) *)
    match Option.bind (class_of_name fs n) (fun c -> Option.map (fun me -> member_ty c me.msig.ret) (find_method c m)) with
    | Some (TIter _ | TGen _) -> true
    | _ -> false)
  | _ -> false

(* The argument of a builtin that takes all the elements first: a generator expression as
   its list comprehension (genexp_as_list), an iterator (map(), a generator...) as the list
   comprehension taking its elements, anything else as it is. *)
let as_list_arg fs (e : A.expr) =
  let e = enum_as_list fs e in
  match e.desc with
  | A.Comp (`Gen, _, _) -> genexp_as_list e
  | _ when iterator_arg fs e ->
    let v = A.mk (A.Name (Hidden.elt, A.Made)) e.loc in
    { e with desc = A.Comp (`List, [ v ], [ { A.target = v; iter = e; ifs = [] } ]) }
  | _ -> e

(* The elements of a builtin's argument [e] that it takes at once (as_list_arg), where [others],
   its other arguments, are evaluated before it takes them, as CPython evaluates a call's
   arguments first: max(gen(), default=f()). Gives [build] the argument and its position in the
   order of evaluation's; the iterable is made first, held where making it may have an effect. *)
let taken_after fs loc (e : A.expr) (others : A.expr list) (build : A.expr -> expr) : expr =
  (* a source whose value and length no other argument can change *)
  let rec fixed (x : A.expr) = match x.desc with
    | A.Constant _ | A.UnaryOp (_, { desc = A.Constant _; _ }) -> true
    | A.Tuple xs | A.List xs | A.Set xs -> List.for_all fixed xs
    | A.Call ({ desc = A.Name ("range", _); _ }, xs, []) -> builtin_name fs "range" && List.for_all fixed xs
    | _ -> false in
  let constant (x : A.expr) = match x.desc with A.Constant _ | A.Lambda _ | A.UnaryOp (_, { desc = A.Constant _; _ }) -> true | _ -> false in
  let taken = match e.desc with A.Comp (`Gen, _, _) -> true | _ -> iterator_arg fs e in
  if (not taken) || List.for_all constant others then build (as_list_arg fs e)
  else begin
    let last (c : expr) = match c.e with
      | Call (f, args, order) -> { c with e = Call (f, args, List.filter (fun i -> i <> 0) order @ [ 0 ]) }
      | _ -> c in
    let source = match e.desc with A.Comp (`Gen, _, g :: _) -> g.A.iter | _ -> e in
    if fixed source then last (build (as_list_arg fs e))
    else begin
      let hold (x : A.expr) =
        let v = check_expr fs x in
        let name = Hidden.taken x.loc in
        Hashtbl.replace fs.local_names name ();
        let var = new_var name v.ty in
        Hashtbl.replace fs.vars name var;
        (mk_stmt (Assign (var, v)) loc, a_name name x.loc) in
      let call_of f args = A.mk (A.Call (a_name f source.loc, args, [])) source.loc in
      (* (made first: a statement's id is in the program's order) *)
      let first, held = match source.desc with
        | A.Call ({ desc = A.Name ("range", _); _ }, args, []) when builtin_name fs "range" ->   (* its bounds *)
          let holds = List.fold_left (fun hs x -> hs @ [ hold x ]) [] args in
          (List.map fst holds, call_of "range" (List.map snd holds))
        | _ ->
          (* a dict's iterator is made now: it compares the dict's size with the one here *)
          let source = match (check_expr fs source).ty with
            | TDict _ when builtin_name fs "iter" -> call_of "iter" [ A.mk (A.Call (A.mk (A.Attribute (source, "keys")) source.loc, [], [])) source.loc ]
            | TDictView _ when builtin_name fs "iter" -> call_of "iter" [ source ]
            | _ -> source in
          let st, held = hold source in
          ([ st ], held) in
      let e = match e.desc with
        | A.Comp (`Gen, [ v ], g :: gs) -> { e with desc = A.Comp (`Gen, [ v ], { g with iter = held } :: gs) }
        | _ -> held in
      let call = last (build (as_list_arg fs e)) in
      let res = new_var (Hidden.taken_items loc) call.ty in
      Hashtbl.replace fs.vars (Hidden.taken_items loc) res;
      { call with e = Comp (first @ [ mk_stmt (Assign (res, call)) loc ], res) }
    end
  end

(* A tuple display whose items a builtin takes at once, list((a, b)), as the list display *)
let display_as_list (e : A.expr) =
  match e.desc with
  | A.Tuple ((_ :: _) as xs) when not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) xs) ->
    { e with desc = A.List xs }
  | _ -> e

(* The list of the items of [x], an iterable that is not a list (list(), tuple() and set() take
   them all at once): an iterator's, by the comprehension that takes them; a str's code points; a
   tuple's, as a list display of them (their one type, or what the display joins them to). *)
let items_taken fs (x : expr) : expr =
  let loc = x.loc in
  match x.ty with
  | TStr -> call_rt_ (method_fact ~allocates:(Some "allocates a list") ~writes:false ~fails:false "chars") (TList TStr) loc [ x ] [ 0 ]
  | _ ->
    let name = Hidden.taken loc in
    Hashtbl.replace fs.local_names name ();
    let var = new_var name x.ty in
    Hashtbl.replace fs.vars name var;
    let held = mk_stmt (Assign (var, x)) loc in
    let items = match x.ty with
      | TTuple ts ->
        check_expr fs (A.mk (A.List (List.mapi (fun k _ -> A.mk (A.Subscript (a_name name loc, a_int k loc)) loc) ts)) loc)
      | _ ->
        let v = a_name Hidden.elt loc in
        comp_of fs loc `List [ v ] [ { A.target = v; iter = a_name name loc; ifs = [] } ] in
    match items.e with
    | Comp (pre, res) -> { items with e = Comp (held :: pre, res) }
    | _ ->
      let res = new_var (Hidden.taken_items loc) items.ty in
      Hashtbl.replace fs.vars (Hidden.taken_items loc) res;
      { items with e = Comp ([ held; mk_stmt (Assign (res, items)) loc ], res) }

(* any(it) and all(it): a loop that stops at the first true (false) element, as CPython
   stops taking elements; over a list or another iterable through a hidden variable. *)
let any_all fs loc which (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "%s() takes no keyword arguments" which;
  let kind = if which = "any" then `Any else `All in
  match args with
  | [ ({ desc = A.Comp (`Gen, [ x ], gens); _ } as g) ] -> no_super_in_genexp g; comp_of fs loc kind [ x ] (as_genexp gens)
  | [ it ] ->
    let v = A.mk (A.Name (Hidden.elt, A.Made)) it.loc in
    comp_of fs loc kind [ v ] [ { A.target = v; iter = it; ifs = [] } ]
  | _ -> error loc "%s() takes one argument" which
