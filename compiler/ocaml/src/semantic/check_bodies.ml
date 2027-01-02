(* SPDX-License-Identifier: MIT *)
(* Checking the body of a function or a method: its scope, and the combinations of constrained type parameters that it
   is checked for. *)

open Hir
open Context
open Types
open Builtins
open Decl
open Check_base
open Check_tools
module A = H1.Tree
module W = H1.Walk
module Lower = H1.Lower

let for_combination f =
  let saved = !in_combination in
  in_combination := true;
  Fun.protect ~finally:(fun () -> in_combination := saved) f

(* The most combinations of constrained type parameters one function or method is checked and
   compiled for (check_combinations). *)
let max_combinations = 64

let make_scope ?(function_scope = false) menv ~self_cls ~ret ~in_init ~gen_elt (params : param list) (body : A.stmt list) =
  let local_names = W.assigned_names body in
  (* (an except clause's `as` name is the whole function's too, unbound outside the clause) *)
  if function_scope then Hashtbl.iter (fun n () -> Hashtbl.replace local_names n ()) (W.handler_names body);
  let vars = Hashtbl.create 16 in
  List.iter (fun p -> Hashtbl.replace local_names p.pname (); Hashtbl.replace vars p.pname p.pvar) params;
  (* `global x`: x is the module's variable, read and assigned where it is *)
  List.iter (fun (n, loc) ->
      if List.exists (fun p -> p.pname = n) params then error loc "name '%s' is parameter and global (CPython's SyntaxError: an error when compiling there too)" n;
      Option.iter (fun msg -> error loc "%s (CPython's SyntaxError: an error when compiling there too)" msg) (W.global_misuse body n loc);
      match Hashtbl.find_opt menv.globals n with
      | Some (GVar v) when v.vglobal = Some !cur_mod ->
        Hashtbl.remove local_names n;
        Hashtbl.replace vars n v;
        Hashtbl.replace rebound_vars (!cur_mod, n) ()
      | Some (GConst _) -> error loc "global %s: %s is a Final constant, which cannot be assigned" n n
      | None when (match !top_scope with Some t -> !Implicit.active && t.menv.globals == menv.globals && Hashtbl.mem t.vars n | None -> false) ->
        (* (typed_by_top) *)
        Hashtbl.remove local_names n;
        Hashtbl.replace vars n (Hashtbl.find (Option.get !top_scope).vars n)
      | Some (GVar _) | None ->
        error loc "global %s: %s is not a variable of this module; give it a value at the module's top (%s: T = ...), so that it has a type" n n n
      | Some _ -> error loc "global %s: %s is a function, class or import of the module, not a variable" n n) (W.global_decls body);
  (* the locals a nested function writes with `nonlocal`: known before the body is checked, so
     that a read before the nested def in source order is checked too *)
  let cells = Hashtbl.create 4 in
  if function_scope then
    List.iter (fun n -> if Hashtbl.mem local_names n then Hashtbl.replace cells n ()) (W.nested_nonlocals body);
  let fs = { menv; self_cls; ret; in_init; gen_elt; local_names; function_scope; cells; vars; scoped = []; unbound = []; narrowed = []; seen = None; loops = 0;
    in_finally = None; handler = [];
    outer = None; captures = []; body_ast = body; param_names = List.map (fun p -> p.pname) params;
    comp_state = None; uses_self = false; nonlocals = []; bound_methods = []; local_funcs = [] } in
  (* a parameter is this scope's: its cell is made at the start (Decls), so it is boxed now (a
     generator's parameter is left to the def, which rejects sharing one: Box) *)
  List.iter (fun p -> if gen_elt = None && Hashtbl.mem cells p.pname then p.pvar.boxed <- true) params;
  fs

(* [k] checked with the type parameters [tps] in scope; the context of the body being
   checked when this one began (ensure_fields checks an __init__ in the middle of another
   body) is restored after it. *)
let with_body_context menv (tps : A.type_param list) k =
  let saved = (fctx.type_vars, fctx.type_bounds, fctx.type_params, fctx.narrowed_reads) in
  fctx.narrowed_reads <- [];   (* each read is converted in its own statement *)
  fctx.type_vars <- List.map (fun (t : A.type_param) -> t.tname) tps;
  fctx.type_bounds <- type_param_bounds menv tps;
  fctx.type_params <- tps;
  Fun.protect k ~finally:(fun () ->
      let tv, tb, tp, nr = saved in
      fctx.type_vars <- tv; fctx.type_bounds <- tb; fctx.type_params <- tp; fctx.narrowed_reads <- nr)

(* At most max_combinations combinations of constrained type parameters per function or method:
   each is a specialisation compiled on its own, and their number is the product of the
   constraints' sizes (ten parameters of two types each would be 1024). *)
let check_combinations loc name (cs : (string * ty list) list) =
  let max_combinations = if List.exists (fun (_, ts) -> Types.is_numeric ts) cs then 3 * max_combinations else max_combinations in
  let n = List.fold_left (fun acc (_, ts) -> if acc > max_combinations then acc else acc * List.length ts) 1 cs in
  if n > max_combinations then
    error loc "%s has %s combinations of its constrained type parameters (%s), more than the %d compiled per function: each is a specialisation of its own; constrain fewer parameters, or give some a bound"
      name (if n > max_combinations * 64 then "too many" else string_of_int n)
      (String.concat ", " (List.map (fun (p, ts) -> Printf.sprintf "%s: %d types" p (List.length ts)) cs)) max_combinations

(* The fields a constrained generic class's __init__ declares, found from its combinations:
   each combination is checked with its own field types (int for Box[int]); a field's
   type for the class is the one that gives each combination's type, a type parameter (T) where
   the types follow it, else the type they share. The bodies checked here are dropped
   (monomorphise_method checks each combination again with the class's fields). *)
let discover_fields menv (c : cls) (m : meth) (bindings : (string * ty) list list) =
  let saved_fields = c.fields in
  let saved_closures = (mctx.closures, mctx.method_closures) in
  let per = List.map (fun binding ->
      c.fields <- saved_fields;
      let rec subst = function TVar n when List.mem_assoc n binding -> List.assoc n binding | t -> map_ty subst t in
      let params = List.map (fun p -> { p with pty = subst p.pty; pvar = same_hint p.pvar (new_var p.pname (subst p.pty)) }) m.msig.params in
      let self_cls = instantiate c (List.map (fun (t : A.type_param) -> subst (TVar t.tname)) c.tparams) in
      let saved = List.map (fun (n, _) -> (n, Hashtbl.find_opt menv.globals n)) binding in
      List.iter (fun (n, t) -> Hashtbl.replace menv.globals n (GAlias t)) binding;
      Fun.protect ~finally:(fun () ->
          List.iter (fun (n, g) -> match g with Some g -> Hashtbl.replace menv.globals n g | None -> Hashtbl.remove menv.globals n) saved)
        (fun () ->
           let fs = make_scope ~function_scope:true menv ~self_cls:(Some self_cls) ~ret:(subst m.msig.ret) ~in_init:true ~gen_elt:None params m.mast.body in
           ignore (with_body_context menv [] (fun () -> for_combination (fun () -> share_targets (check_block fs (init_body m))))));
      let rec drop k l = if k <= 0 then l else match l with [] -> [] | _ :: tl -> drop (k - 1) tl in
      (binding, drop (List.length saved_fields) c.fields)) bindings in
  c.fields <- saved_fields;
  mctx.closures <- fst saved_closures;
  mctx.method_closures <- snd saved_closures;
  let own = List.map (fun (t : A.type_param) -> t.tname) c.tparams in
  (* the type for the class that gives [tys], one per combination *)
  let rec general (tys : (((string * ty) list) * ty) list) : ty option =
    match tys with
    | [] -> None
    | (_, t) :: _ when List.for_all (fun (_, u) -> equal_ty t u) tys -> Some t
    | _ -> (
      match List.find_opt (fun n -> List.for_all (fun (b, u) -> match List.assoc_opt n b with Some a -> equal_ty a u | None -> false) tys) own with
      | Some n -> Some (TVar n)
      | None -> (
        let parts f = List.map (fun (b, u) -> (b, f u)) tys in
        let all p = List.for_all (fun (_, u) -> p u) tys in
        match snd (List.hd tys) with
        | TList _ when all (function TList _ -> true | _ -> false) ->
          Option.map (fun t -> TList t) (general (parts (function TList t -> t | t -> t)))
        | TSet _ when all (function TSet _ -> true | _ -> false) ->
          Option.map (fun t -> TSet t) (general (parts (function TSet t -> t | t -> t)))
        | TOptional _ when all (function TOptional _ -> true | _ -> false) ->
          Option.map (fun t -> TOptional t) (general (parts (function TOptional t -> t | t -> t)))
        | TDict _ when all (function TDict _ -> true | _ -> false) -> (
          match (general (parts (function TDict (k, _) -> k | t -> t)), general (parts (function TDict (_, v) -> v | t -> t))) with
          | Some k, Some v -> Some (TDict (k, v))
          | _ -> None)
        | _ -> None)) in
  let first = match per with (_, fs) :: _ -> fs | [] -> [] in
  let found = List.map (fun (f : field) ->
      let tys = List.map (fun (b, fs) ->
          match List.find_opt (fun (g : field) -> g.fname = f.fname) fs with
          | Some g -> (b, g.fty)
          | None -> error f.floc "field %s of %s is set for some of its type arguments only: set it in every case" f.fname c.cname) per in
      match general tys with
      | Some t -> { f with fty = t }
      | None ->
        let shown = String.concat ", " (List.map (fun (b, t) ->
            Printf.sprintf "%s for %s" (ty_name t) (String.concat ", " (List.map (fun (n, a) -> n ^ "=" ^ ty_name a) b))) tys) in
        error f.floc "field %s of %s gets %s: no one type in terms of %s's type parameters gives each; annotate it (`self.%s: %s = ...`)"
          f.fname c.cname shown c.cname f.fname
          (if List.for_all (fun (_, t) -> t = TInt || t = TFloat) tys then "float" else "...")) first in
  c.fields <- saved_fields @ found

(* The method form of [monomorphise]: a constrained generic method of a non-generic
   class, checked once per combination of its constraints. Each combination is a meth of those
   types (Hir.meth.mmono), which the lowering writes as an explicit specialisation of the
   member template (template <> T C::m<T>(...)); the method's own body is the instances'
   bodies one after the other, as for a function. The class's type parameters are not
   substituted here: a generic class needs the class-template strategy. *)
let monomorphise_method ?(discover = false) ?(keep = []) menv (c : cls) (m : meth) (cs : (string * ty list) list) : stmt list =
  check_combinations m.mloc (c.cname ^ "." ^ m.mname) cs;
  let rec combos = function
    | [] -> [ [] ]
    | (n, ts) :: rest -> List.concat_map (fun t -> List.map (fun c -> (n, t) :: c) (combos rest)) ts in
  let saved_mono = !mono_init in
  mono_init := m.mname = "__init__" && c.tparams <> [];
  Fun.protect ~finally:(fun () -> mono_init := saved_mono) (fun () ->
  if discover then discover_fields menv c m (combos cs);
  let instances = Numeric_args.each cs (OMeth m) (fun binding ->
      (* (the class itself, as its own members name it (Box[T] in Box), is the instance too) *)
      let own_bound = List.exists (fun (t : A.type_param) -> List.mem_assoc t.tname binding) c.tparams in
      let rec subst = function
        | TVar n when List.mem_assoc n binding -> List.assoc n binding
        | TClass k when k == c && own_bound -> TClass (instantiate c (List.map (fun (t : A.type_param) -> subst (TVar t.tname)) c.tparams))
        | t -> map_ty subst t in
      let params = List.map (fun p -> { p with pty = subst p.pty; pvar = same_hint p.pvar (new_var p.pname (subst p.pty)) }) m.msig.params in
      let msig = { params; ret = subst m.msig.ret } in
      (* a generic class's method: self is the instance the combination makes (Box[int]), so
         that a field of a type parameter is read as that combination's type *)
      let self_cls =
        if not (List.exists (fun (t : A.type_param) -> List.mem_assoc t.tname binding) c.tparams) then c
        else instantiate c (List.map (fun (t : A.type_param) -> subst (TVar t.tname)) c.tparams) in
      (* the type parameters the combination leaves as they are: the class's and the
         method's own unconstrained ones *)
      let open_tps = List.filter (fun (t : A.type_param) -> not (List.mem_assoc t.tname binding)) c.tparams @ keep in
      let saved = List.map (fun (n, _) -> (n, Hashtbl.find_opt menv.globals n)) binding in
      List.iter (fun (n, t) -> Hashtbl.replace menv.globals n (GAlias t)) binding;
      let body = Fun.protect ~finally:(fun () ->
          List.iter (fun (n, g) -> match g with Some g -> Hashtbl.replace menv.globals n g | None -> Hashtbl.remove menv.globals n) saved)
          (fun () ->
             let fs = make_scope ~function_scope:true menv ~self_cls:(Some self_cls) ~ret:msig.ret ~in_init:(m.mname = "__init__") ~gen_elt:None params m.mast.body in
             with_body_context menv open_tps (fun () -> for_combination (fun () -> share_targets (check_block fs (init_body m))))) in
      let g = { m with msig; mbody = body; mast = { m.mast with type_params = keep } } in
      (List.map snd binding, g)) in
  Implicit.touch ();
  m.mmono <- instances;
  Numeric_args.meth_body m)

(* The fields [c]'s __init__ declared without a hint (those after [before]) whose type names a
   type parameter: hints inference writes (generic_field_sites). *)
let note_field_hints (c : cls) (before : field list) =
  if !Implicit.active then begin
    let rec drop k l = if k <= 0 then l else match l with [] -> [] | _ :: tl -> drop (k - 1) tl in
    List.iter (fun (f : field) ->
        if has_type_var f.fty then
          match List.find_opt (fun (k, n, _) -> k == c && n = f.fname) !generic_field_sites with
          | Some (_, _, loc) ->
            Implicit.hints := (!cur_mod, loc, "self." ^ f.fname, f.fty, (match Implicit.current () with Some i -> i.key | None -> "")) :: !Implicit.hints
          | None -> ()) (drop (List.length before) c.fields)
  end;
  generic_field_sites := List.filter (fun (k, _, _) -> k != c) !generic_field_sites

let check_method menv (c : cls) (m : meth) : stmt list =
  if Class_consts.is_getter m.mname then m.mbody else   (* (const_getter gave it its body) *)
  let fs = make_scope ~function_scope:true menv ~self_cls:(Some c) ~ret:m.msig.ret ~in_init:(m.mname = "__init__") ~gen_elt:None
      m.msig.params m.mast.body in
  if m.mname = "__init__" then init_shape c m.mast.body;
  let saved_class = fctx.cls in
  fctx.cls <- Some c;
  (* a generic method's type parameters, and its class's *)
  Fun.protect ~finally:(fun () -> fctx.cls <- saved_class) (fun () -> Type_args.within_repr c m.mname @@ fun () ->
      with_method m @@ fun () -> with_binding (method_binding m) @@ fun () ->
      with_self_type (m.mname <> "__init__" && signature_names_self m.msig) @@ fun () ->
      match (Hashtbl.mem Stdmods.abstract (Stdmods.abstract_key c m.mname), W.trivial_abstract_body m.mast.body) with
      | true, Some _ when m.msig.ret = TNone && W.gives_none m.mast.body -> []
      | true, Some msg ->
        (* an abstract method that only says so: NotImplementedError where it runs (super()) *)
        let loc = m.mloc in
        let c = Exceptions.not_implemented in
        let args = if msg = "" then [] else [ to_any loc (mk (Str msg) TStr loc) ] in
        let x = call_rt (runtime ~allocates:(Some "allocates a NotImplementedError") ~level:Heap ~escape:(ArgsStored "stored in the exception's args")
                           (CFunc "snakehead::exception_with<snakehead::NotImplementedError>")) (TClass c) loc args in
        [ mk_stmt (Raise (Some x, None)) loc ]
      | _ ->
        let run ?(soft = false) () =
          let saved_ops = !soft_ops and saved_rel = !soft_relaxed in
          soft_ops := soft;
          if soft then soft_relaxed := false;
          let finish () =
            let rel = !soft_relaxed in
            soft_ops := saved_ops; soft_relaxed := saved_rel; rel in
          let body =
            try with_body_context menv (c.tparams @ m.mast.type_params)
                  (fun () -> share_targets (check_block fs (init_body m)))
            with e -> ignore (finish ()); raise e in
          (body, finish ()) in
        let constrained_of tps =
          let bounds = type_param_bounds menv tps in
          List.filter_map (fun (t : A.type_param) ->
              match List.assoc_opt t.tname bounds with Some (TConstraints ts) -> Some (t.tname, ts) | _ -> None) tps in
        let cconstrained = constrained_of c.tparams in
        let mconstrained = constrained_of m.mast.type_params in
        let inside (l : A.loc) = l.line >= m.mloc.line && l.line <= m.mloc.end_line in
        let restore (cl, mc, inst) =
          mctx.closures <- cl; mctx.method_closures <- mc; pctx.instances <- inst in
        (* the method's own type parameters that are not constrained: template parameters of
           every combination *)
        let mkeep = List.filter (fun (t : A.type_param) -> not (List.mem_assoc t.tname mconstrained)) m.mast.type_params in
        let numeric = List.exists (fun (_, ts) -> Types.is_numeric ts) (cconstrained @ mconstrained) in
        if c.tparams <> [] && numeric && (List.length cconstrained <> List.length c.tparams || (mconstrained <> [] && mkeep <> [])) then
          error m.mloc "a type parameter bound by Numeric beside one that is no list of types, in a generic class, is not supported yet: make it the class's only type parameter";
        if c.tparams <> [] && cconstrained = [] && mconstrained <> [] then begin
          (* a method's own constrained type parameters on a generic class none of whose
             type parameters is constrained: checked once per combination of the method's, the
             class's parameters left as they are (each combination an overload, Lower.decls) *)
          let saved = (mctx.closures, mctx.method_closures, pctx.instances) in
          try fst (Anys.tried (run ?soft:None))
          with Syntax.Diag.Error (l, _) when inside l -> restore saved; monomorphise_method ~keep:mkeep menv c m mconstrained
        end
        else if c.tparams <> [] then begin
          (* a generic class whose own type parameters are all constrained (and a method's
             own ones, if it has any, all constrained or none). The class's fields are
             found with the type parameters as they are (an operator of a constrained one with a
             constant keeps it, soft_ops); a body that needs such an operator is checked once per
             combination of the constrained parameters, each an explicit specialisation of the
             member template (with the method's own unconstrained parameters still template
             parameters). A generic class with only some parameters constrained cannot be
             specialised so (C++ has no partial specialisation of a member), nor a method with
             only some of its own constrained on a constrained class: it stays a template and is
             rejected where it needs a per-type operation. *)
          if List.length cconstrained <> List.length c.tparams
             || (mconstrained <> [] && mkeep <> []) then fst (run ())
          else begin
            let saved = (mctx.closures, mctx.method_closures, pctx.instances) in
            let saved_fields = c.fields in
            let body, relaxed =
              if numeric then (None, true) else
              try let b, rel = Anys.tried (run ~soft:true) in (Some b, rel)
              with Syntax.Diag.Error (l, _) when inside l -> (None, true) in
            let note () = if m.mname = "__init__" then note_field_hints c saved_fields in
            match body with
            | Some b when not relaxed -> note (); b
            | _ ->
              restore saved;
              (* __init__: the fields are found again from the combinations, so that a
                 pass that stopped part way loses none and each field's type is the one every
                 combination gives *)
              let init = m.mname = "__init__" in
              if init then c.fields <- saved_fields;
              let b = monomorphise_method ~discover:init ~keep:mkeep menv c m (cconstrained @ mconstrained) in
              note ();
              b
          end
        end
        else if mconstrained = [] then fst (run ())
        else if List.exists (fun (_, ts) -> Types.is_numeric ts) mconstrained then monomorphise_method ~keep:mkeep menv c m mconstrained
        else begin
          let saved = (mctx.closures, mctx.method_closures, pctx.instances) in
          try fst (Anys.tried (run ?soft:None))
          with Syntax.Diag.Error (l, _) when inside l -> restore saved; monomorphise_method ~keep:mkeep menv c m mconstrained
        end)

(* A generic function whose type parameters are all constrained, checked once per combination
   of the constraints (SPEC.md 3.2, mypy checks it so too):
   each combination is a function of those types (Hir.func.mono), which the lowering writes as
   an explicit specialisation of the function template, so that calls stay as they are. Used
   where the body does not check with the type parameters left as they are: an operator the
   constrained form does not take (`x * 2` on `T: (int, float)`). The function's own body is
   then the instances' bodies one after the other, each starting from the parameters, for the
   passes after the checker (effects, escapes, levels), which see every path. *)
let monomorphise menv (f : func) (cs : (string * ty list) list) (keep : A.type_param list) : stmt list =
  check_combinations f.floc_ f.name cs;
  let instances = Numeric_args.each cs (OFunc f) (fun binding ->
      let rec subst = function TVar n when List.mem_assoc n binding -> List.assoc n binding | t -> map_ty subst t in
      let params = List.map (fun p -> { p with pty = subst p.pty; pvar = same_hint p.pvar (new_var p.pname (subst p.pty)) }) f.fsig.params in
      let fsig = { params; ret = subst f.fsig.ret } in
      (* a generator's element type (and an async def's awaitable) is per combination too *)
      let generator = Option.map subst f.generator in
      (* the type parameters' names read as their types in the body's annotations *)
      let saved = List.map (fun (n, _) -> (n, Hashtbl.find_opt menv.globals n)) binding in
      List.iter (fun (n, t) -> Hashtbl.replace menv.globals n (GAlias t)) binding;
      let body = Fun.protect ~finally:(fun () ->
          List.iter (fun (n, g) -> match g with Some g -> Hashtbl.replace menv.globals n g | None -> Hashtbl.remove menv.globals n) saved)
          (fun () ->
             let fs = make_scope ~function_scope:true menv ~self_cls:None ~ret:fsig.ret ~in_init:false ~gen_elt:generator params f.fast.body in
             with_body_context menv keep (fun () -> for_combination (fun () -> share_targets (check_block fs f.fast.body)))) in
      (* an unconstrained type parameter stays a template parameter of the combination *)
      let g = make_func ?fdoc:f.fdoc ?fcname:f.fcname ?generator ~fmod:f.fmod ~name:f.name ~fsig ~floc:f.floc_ ~body { f.fast with type_params = keep } in
      (List.map snd binding, g)) in
  Implicit.touch ();
  f.mono <- instances;
  Numeric_args.func_body f

(* How a module function's body is bound: a generator class method's has `cls`, the class of its
   first parameter *)
let function_binding (params : param list) =
  match params with
  | { pname; _ } :: _ when pname = Hidden.class_object -> Class (Some pname)
  | _ -> Instance

let check_function menv (f : func) : stmt list =
  with_binding (function_binding f.fsig.params) @@ fun () ->
  (* (a generator method's function: Decl gave its self the type) *)
  let of_class = match f.fsig.params with
    | { pname; pty = TClass ({ cself = true; _ } as s); _ } :: _ when pname = "self" || pname = Hidden.class_object -> Some (generic_of s)
    | _ -> None in
  let saved_cls = fctx.self_of in
  if of_class <> None then fctx.self_of <- of_class;
  Fun.protect ~finally:(fun () -> fctx.self_of <- saved_cls) @@ fun () ->
  with_self_type (of_class <> None) @@ fun () ->
  match Stdmods.extern_of f with
  | Some info ->
    (* a function of the runtime's (Stdmods.externs): as a value, a function that calls it *)
    let loc = f.floc_ in
    let call = call_rt info f.fsig.ret loc (List.map (fun p -> mk (Local p.pvar) p.pty loc) f.fsig.params) in
    [ mk_stmt (if f.fsig.ret = TNone then ExprStmt call else Return (Some call)) loc ]
  | None ->
  let template () =
    let fs = make_scope ~function_scope:true menv ~self_cls:None ~ret:f.fsig.ret ~in_init:false ~gen_elt:f.generator
        f.fsig.params f.fast.body in
    with_body_context menv f.fast.type_params (fun () -> share_targets (check_block fs f.fast.body)) in
  let bounds = type_param_bounds menv f.fast.type_params in
  let constrained = List.filter_map (fun (t : A.type_param) ->
      match List.assoc_opt t.tname bounds with Some (TConstraints ts) -> Some (t.tname, ts) | _ -> None) f.fast.type_params in
  (* the type parameters that are not constrained stay template parameters of every combination:
     C++ has no partial specialisation of a function template, so such a function is
     written as overloads (one per combination of the constrained ones) with these as template
     parameters, and the function template forwards to them (Lower.decls) *)
  let keep = List.filter (fun (t : A.type_param) -> not (List.mem_assoc t.tname constrained)) f.fast.type_params in
  let inside (l : A.loc) = l.line >= f.floc_.line && l.line <= f.floc_.end_line in
  if constrained = [] then template ()
  (* (the text of a body for a fixed width is C++'s own arithmetic, which is not that of its type) *)
  else if List.exists (fun (_, ts) -> Types.is_numeric ts) constrained then monomorphise menv f constrained keep
  else begin
    let saved = (mctx.closures, pctx.instances) in
    try Anys.tried template
    with Syntax.Diag.Error (l, _) when inside l ->
      mctx.closures <- fst saved; pctx.instances <- snd saved;
      monomorphise menv f constrained keep
  end
