(* SPDX-License-Identifier: MIT *)
(* The exception groups, which are classes of stdlib/snakehead_groups.py: a module that names one of them, or has an except*, imports
   what it needs of it.

       ExceptionGroup             the class; so is ExceptionGroup[T]
       BaseExceptionGroup(m, xs)  _snk_make_group(m, xs), as the class gives an ExceptionGroup where it can
       except* T as e             an except clause of the whole try, which asks a Star (stdlib) what each clause takes:

       try: ...                   try: ...
       except* T as e:            except BaseException:
           BODY                       _snk_star_1 = _snk_Star()
       except* U:                     if _snk_star_1.takes(T):      # that part is the exception being handled now
           ...                            try:
                                              try: raise
                                              except BaseExceptionGroup as e:
                                                  BODY
                                          except BaseException as _snk_left_1: _snk_star_1.failed(_snk_left_1)
                                      if _snk_star_1.takes(U): ...
                                      if _snk_star_1.ends(): raise  # what no clause took, and what they raised

   A bare raise changes neither the traceback nor the context of what it raises, which in a clause without a name is the
   exception being handled. In typed code, where a class is no value,
   [takes] is asked with a test, [takes_those(lambda x: isinstance(x, T))]. *)

module A = Ast
module W = Ast_walk

let module_name = "snakehead_groups"
let maker = "_snk_make_group"
let star = "_snk_Star"
let base_group = "_snk_BaseExceptionGroup"
let group = "_snk_ExceptionGroup"

let names = [ "BaseExceptionGroup"; "ExceptionGroup" ]

(* break, continue and return that would leave the clause *)
let rec leaves ~loop (s : A.stmt) =
  match s.s with
  | A.Return _ -> Diag.error s.sloc "'break', 'continue' and 'return' cannot appear in an except* block"
  | A.Break | A.Continue when not loop -> Diag.error s.sloc "'break', 'continue' and 'return' cannot appear in an except* block"
  | A.FunctionDef _ | A.ClassDef _ -> ()
  | A.For (_, _, b, o) | A.While (_, b, o) -> List.iter (leaves ~loop:true) b; List.iter (leaves ~loop) o
  | _ -> List.iter (List.iter (leaves ~loop)) (W.blocks s)

(* The classes of the module's top, each with its first base *)
let classes_of (body : A.stmt list) =
  let bases = Hashtbl.create 8 in
  List.iter (fun (s : A.stmt) -> match s.s with
      | A.ClassDef { cname; bases = { desc = A.Name b; _ } :: _; _ } -> Hashtbl.replace bases cname b
      | _ -> ()) body;
  bases

let named (t : A.expr) = match t.desc with
  | A.Tuple ts -> List.map (fun (t : A.expr) -> match t.desc with A.Name n -> Some n | _ -> None) ts
  | A.Name n -> [ Some n ]
  | _ -> [ None ]

(* Whether the class [n] is a group, or derives from one here *)
let rec is_group bases seen n =
  (not (List.mem n seen)) && (match Hashtbl.find_opt bases n with Some b -> is_group bases (n :: seen) b | None -> List.mem n names)

(* Whether each exception of the types [t] is an Exception, as far as the module shows: what an except* takes is an ExceptionGroup
   then, to typed code *)
let only_exceptions (body : A.stmt list) (t : A.expr) =
  let bases = classes_of body in
  let rec one seen n =
    (not (List.mem n seen))
    && (match Hashtbl.find_opt bases n with
        | Some b -> one (n :: seen) b
        | None ->
          let ends x = String.ends_with ~suffix:x n in
          n = "Exception" || n = "StopIteration" || n = "StopAsyncIteration" || ((ends "Error" || ends "Warning") && not (Implicit_import.binds n body))) in
  let ns = named t in
  ns <> [] && List.for_all (function Some n -> one [] n | None -> false) ns

let module_ ~dynamic (m : A.module_) : A.module_ =
  let count = ref 0 and bases = classes_of m.body in
  let clauses (body : A.stmt list) (hs : A.handler list) =
    incr count;
    let k = !count in
    let hidden n = Printf.sprintf "_snk_%s_%d" n k in
    let mine = hidden "star" and left = hidden "left" in
    let at0 = (List.hd hs).hloc in
    let name at n = A.mk (A.Name n) at in
    let ask at n args = A.mk (A.Call (A.mk (A.Attribute (name at mine, n)) at, args, [])) at in
    let st at s = { A.s; sloc = at } in
    let clause (h : A.handler) =
      let t = Option.get (A.star_type h) in
      let at = h.hloc in
      List.iter (leaves ~loop:false) h.hbody;
      if (not dynamic) && List.exists (function Some n -> is_group bases [] n | None -> false) (named t) then
        Diag.error t.loc "catching ExceptionGroup with except* is not allowed. Use except instead.";
      let takes = if dynamic then ask at "takes" [ t ] else
          let x = hidden "x" in
          let arg = { A.name = x; annotation = None; aloc = t.loc } in
          let none = { A.posonlyargs = []; args = [ arg ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
          ask at "takes_those" [ A.mk (A.Lambda (none, A.mk (A.Call (name t.loc "isinstance", [ name t.loc x; t ], [])) t.loc)) t.loc ] in
      let taken = if (not dynamic) && only_exceptions body t then group else base_group in
      let handler ?name:n t body = { A.htype = Some (name at t); hname = n; hbody = body; hloc = at } in
      let inner = st at (A.Try ([ st at (A.Raise (None, None)) ], [ handler ?name:h.hname taken h.hbody ], [], [])) in
      let outer = st at (A.Try ([ inner ], [ handler ~name:left "BaseException" [ st at (A.Expr (ask at "failed" [ name at left ])) ] ], [], [])) in
      (* (typed code's except says whether they are classes of exceptions) *)
      (if dynamic then [] else [ st at (A.Try ([ st at A.Pass ], [ { h with htype = Some t; hname = None; hbody = [ st at A.Pass ] } ], [], [])) ])
      @ [ st at (A.If (takes, [ outer ], [])) ] in
    let made = A.mk (A.Call (name at0 star, [], [])) at0 in
    [ { A.htype = Some (name at0 "BaseException"); hname = None; hloc = at0;
        hbody = st at0 (A.Assign ([ name at0 mine ], made)) :: List.concat_map clause hs @ [ st at0 (A.If (ask at0 "ends" [], [ st at0 (A.Raise (None, None)) ], [])) ] } ] in
  let rec stmt (s : A.stmt) =
    let s = W.map_blocks (List.map stmt) s in
    match s.s with
    | A.FunctionDef f -> { s with s = A.FunctionDef { f with body = List.map stmt f.body } }
    | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map stmt c.cbody } }
    | A.Try (b, (h :: _ as hs), o, f) when A.is_star h -> { s with s = A.Try (b, clauses m.body hs, o, f) }
    | _ -> s in
  let body = List.map stmt m.body in
  let own = List.filter (fun n -> Implicit_import.binds n m.body) names in
  let is_ours n = List.mem n names && not (List.mem n own) in
  let made = ref false in
  let expr (e : A.expr) = match e.desc with
    | A.Subscript (({ desc = A.Name n; _ } as c), _) when is_ours n -> c
    | A.Call (({ desc = A.Name "BaseExceptionGroup"; _ } as f), args, kws) when is_ours "BaseExceptionGroup" ->
      made := true;
      { e with desc = A.Call ({ f with desc = A.Name maker }, args, kws) }
    | _ -> e in
  let used = List.exists (fun n -> is_ours n && Implicit_import.(reads n body || annotates n body)) names in
  let body = if used then List.map (Ctxmgr.map_stmt expr) body else body in
  let add used ?as_ n body = if used then Implicit_import.add ~m:module_name ?as_ n body else body in
  let imported = List.fold_left (fun body n -> add (is_ours n && Implicit_import.(reads n body || annotates n body)) n body) body names in
  let stars = !count > 0 in
  { A.body = add !made ~as_:maker "make_group" (add stars ~as_:star "Star" (add stars ~as_:base_group "BaseExceptionGroup" (add stars ~as_:group "ExceptionGroup" imported))) }
