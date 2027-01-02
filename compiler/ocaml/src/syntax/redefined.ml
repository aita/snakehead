(* SPDX-License-Identifier: MIT *)
(* A function or a class that dynamic code defines more than once in a scope (`def f` twice, a `class A` in a block over the
   module's, an `if` and its `else` with functions of other parameters). CPython binds the name each time the statement runs;
   here a definition is one of the module, so each gets a name of its own and the name is a variable:

       def f(): return 1            def f$1(): return 1
       g = f                        f = f$1
       def f(x): return x           g = f
                                    def f$2(x): return x
                                    f = f$2

   What a program sees of the definition is its written name (written_name), as of the REPL's earlier definitions, which have
   the same form. What has to be known when compiling, a class's bases and the hints, reads the definition that the name has at
   that place, where one is certain; a hint that has none is left out.

   Of two methods of one name in a class's body, where nothing between them reads it, the later one is the class's. *)

module A = Ast
module W = Ast_walk

let written_name = Made.written_name

(* (`_`, as singledispatch's implementations are named, is a name that nothing reads) *)
let defines (s : A.stmt) = match s.s with
  | A.FunctionDef { fname = "_"; _ } -> None
  | A.FunctionDef f when not (List.exists Overloads.is_overload f.decorators) -> Some f.fname
  | A.ClassDef c -> Some c.cname
  | _ -> None

(* Two functions of one name and the same parameters, each with its hint, and the same result, without more *)
let same_signature (a : A.stmt) (b : A.stmt) = match a.s, b.s with
  | A.FunctionDef f, A.FunctionDef g ->
    let plain (f : A.funcdef) =
      let a = f.fargs in
      f.decorators = [] && not f.is_async && f.type_params = [] && f.returns <> None && a.posonlyargs = [] && a.kwonlyargs = [] && a.vararg = None && a.kwarg = None && a.defaults = []
      && List.for_all (fun (x : A.arg) -> x.annotation <> None) a.args && not (W.contains_yield f.body) in
    let hint h = Option.map (Ctxmgr.map_expr (fun (e : A.expr) -> { e with loc = A.no_loc })) h in
    f.fname = g.fname && defines a <> None && plain f && plain g && hint f.returns = hint g.returns
    && List.compare_lengths f.fargs.args g.fargs.args = 0
    && List.for_all2 (fun (x : A.arg) (y : A.arg) -> x.name = y.name && hint x.annotation = hint y.annotation) f.fargs.args g.fargs.args
  | _ -> false

(* The names a scope's own statements define more than once, or define and delete *)
let twice (body : A.stmt list) =
  let seen = Hashtbl.create 16 and found = Hashtbl.create 4 in
  let rec stmt (s : A.stmt) =
    Option.iter (fun n -> if Hashtbl.mem seen n then Hashtbl.replace found n () else Hashtbl.replace seen n ()) (defines s);
    match s.s with
    | A.FunctionDef _ | A.ClassDef _ -> ()
    (* (hasattr() of a module says when compiling which of the two is there: Front_load.module_test) *)
    | A.If (t, x, y) when W.exists_expr (fun (e : A.expr) -> match e.desc with A.Call ({ desc = A.Name "hasattr"; _ }, _, _) -> true | _ -> false) t ->
      let before = Hashtbl.copy seen in
      List.iter stmt x;
      let one = Hashtbl.copy seen in
      Hashtbl.reset seen; Hashtbl.iter (Hashtbl.replace seen) before;
      List.iter stmt y;
      Hashtbl.iter (Hashtbl.replace seen) one
    (* (an `if` and its `else` with one function each of the name, of one signature that is written: one function of two bodies to an
       ordinary module too) *)
    | A.If (_, x, (_ :: _ as y)) ->
      let same (s : A.stmt) = List.exists (fun o -> same_signature o s) x
                              && List.length (List.filter (fun o -> defines o = defines s) y) = 1 && List.length (List.filter (fun o -> defines o = defines s) x) = 1 in
      List.iter stmt x;
      List.iter (fun s -> if not (same s) then stmt s) y
    | _ -> List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt body;
  (* (a definition that a `del` takes away is a variable too) *)
  let rec gone (s : A.stmt) = match s.s with
    | A.Delete ts -> List.iter (fun n -> if Hashtbl.mem seen n then Hashtbl.replace found n ()) (List.concat_map W.target_names ts)
    | A.FunctionDef _ | A.ClassDef _ -> ()
    | _ -> List.iter (List.iter gone) (W.blocks s) in
  List.iter gone body;
  (* (as one that another statement of the scope binds: f = cached(f), an import, `except E as f`; or a function, by `global f`) *)
  let bound = Hashtbl.create 16 in
  let rec bind (s : A.stmt) = match s.s with
    | A.FunctionDef _ | A.ClassDef _ -> ()
    | _ ->
      Hashtbl.iter (fun n () -> Hashtbl.replace bound n ()) (W.assigned_names [ { s with s = (W.map_blocks (fun _ -> []) s).s } ]);
      List.iter (fun n -> Hashtbl.replace bound n ()) (W.import_names s);
      (match s.s with
       | A.Try (_, hs, _, _) -> List.iter (fun (h : A.handler) -> Option.iter (fun n -> Hashtbl.replace bound n ()) h.hname) hs
       | _ -> ());
      List.iter (List.iter bind) (W.blocks s) in
  List.iter bind body;
  List.iter (fun n -> Hashtbl.replace bound n ()) (W.rebound_globals body);
  Hashtbl.iter (fun n () -> if Hashtbl.mem bound n then Hashtbl.replace found n ()) seen;
  found

let any loc = A.mk (A.Name Decorate.any_name) loc

(* An expression that is read when compiling, by the definitions at hand: a base; and a hint, None where it names one that is not certain *)
let known now (e : A.expr) =
  let sure = ref true in
  let e = W.replace_names (fun n loc -> match Hashtbl.find_opt now n with
      | Some (Some full) -> Some (A.mk (A.Name full) loc)
      | Some None -> sure := false; None
      | None -> None) e in
  (e, !sure)

let hint now (h : A.expr) =
  let rec quoted (e : A.expr) = (match e.desc with
      | A.Constant (A.Str s) -> Hashtbl.fold (fun n _ any -> any || s = n || String.exists (fun c -> c = '[' || c = '.' || c = '|') s) now false
      | _ -> false) || List.exists quoted (W.children e) in
  match known now h with
  | e, true when not (quoted h) -> Some e
  | _ -> None

let rec scope (body : A.stmt list) : A.stmt list =
  let names = twice body in
  let now = Hashtbl.create 4 and count = Hashtbl.create 4 in
  Hashtbl.iter (fun n () -> Hashtbl.replace now n None) names;
  let hinted (f : A.funcdef) =
    let arg (a : A.arg) = { a with annotation = Option.bind a.annotation (hint now) } in
    let a = f.fargs in
    { f with fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                              kwonlyargs = List.map arg a.kwonlyargs; kwarg = Option.map arg a.kwarg };
             returns = Option.bind f.returns (hint now) } in
  let rec inside (s : A.stmt) : A.stmt = match s.s with   (* (what a function or a class holds) *)
    | A.FunctionDef f -> { s with s = A.FunctionDef { (hinted f) with body = scope f.body } }
    | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = methods (List.map inside c.cbody) } }
    | A.AnnAssign (t, h, v, simple) ->
      (match hint now h with
       | Some h -> { s with s = A.AnnAssign (t, h, v, simple) }
       | None -> { s with s = A.AnnAssign (t, any h.loc, v, simple) })
    | _ -> W.map_blocks (List.map inside) s in
  let fresh n =
    let k = 1 + Option.value (Hashtbl.find_opt count n) ~default:0 in
    Hashtbl.replace count n k;
    let full = Printf.sprintf "%s$%d" n k in
    Hashtbl.replace Diag.shown_names full n;
    full in
  let bind (s : A.stmt) n full =
    let at = { s.sloc with A.line = s.sloc.end_line; col = s.sloc.end_col } in   (* (a place of its own: much is known by a statement's) *)
    let name x = A.mk (A.Name x) at in
    { A.sloc = at; s = A.Assign ([ name n ], name full) } in
  (* [sure]: the statements run once, one after the other *)
  let rec stmt ~sure (s : A.stmt) : A.stmt list =
    match defines s with
    | Some n when Hashtbl.mem names n ->
      let full = fresh n in
      let s' = match (inside s).s with
        | A.FunctionDef f -> A.FunctionDef { f with fname = full }
        | A.ClassDef c -> A.ClassDef { c with cname = full; bases = List.map (fun b -> fst (known now b)) c.bases }
        | x -> x in
      Hashtbl.replace now n (if sure then Some full else None);
      [ { s with s = s' }; bind s n full ]
    | Some _ ->
      (match (inside s).s with
       | A.ClassDef c -> [ { s with s = A.ClassDef { c with bases = List.map (fun b -> fst (known now b)) c.bases } } ]
       | x -> [ { s with s = x } ])
    | None ->
      let bound = W.assigned_names [ s ] in
      Hashtbl.iter (fun n () -> if Hashtbl.mem bound n then Hashtbl.replace now n None) names;
      let s = match s.s with A.AnnAssign _ -> inside s | _ -> W.map_blocks (List.concat_map (stmt ~sure:false)) s in
      [ s ] in
  if Hashtbl.length names = 0 then List.map (fun s -> inside s) body else List.concat_map (stmt ~sure:true) body

and methods (body : A.stmt list) =
  let plain (s : A.stmt) = match s.s with
    | A.FunctionDef f when f.decorators = [] || List.for_all (fun (d : A.expr) -> match d.desc with
        | A.Name ("staticmethod" | "classmethod") -> true | _ -> false) f.decorators -> Some f.fname
    | _ -> None in
  let reads n (s : A.stmt) = match s.s with
    | A.FunctionDef f ->
      List.exists (W.exists_expr (fun (e : A.expr) -> e.desc = A.Name n)) (f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults)
    | _ -> let names = Hashtbl.create 8 in W.names_in_stmt names s; Hashtbl.mem names n || W.blocks s <> [] in
  let rec go = function
    | [] -> []
    | s :: rest ->
      (match plain s with
       | Some n ->
         let rec later = function
           | [] -> false
           | t :: _ when plain t = Some n -> true
           | t :: more -> not (reads n t) && later more in
         if later rest then go rest else s :: go rest
       | None -> s :: go rest) in
  go body

let module_ (m : A.module_) : A.module_ = { A.body = scope m.body }
