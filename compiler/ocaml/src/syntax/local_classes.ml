(* SPDX-License-Identifier: MIT *)
(* A class defined in the body of a function (def f(): class C: ...): it becomes a class of the module, right before what holds the
   function, by its qualified name:

       def f():                        class f.<locals>.C:
           class C:                        ...
               ...                     def f():
           return C()                      return f.<locals>.C()

   No name of a program has a dot, and "f.<locals>.C" is what CPython calls the class (__qualname__), as with a class of a class
   (Syntax.Nested). CPython makes a new class each time the statement runs; here it is one class, so that a class of which a program
   could tell the two apart is refused: one that reads a variable of the function around it, whose body computes values, or whose own
   attributes are stored. What is left to see is `is` of the classes of two calls (docs/differences.md).

   Run on each module before Nested. *)

module A = Ast
module W = Ast_walk

let error = Diag.error

(* In a module that may be dynamic code ([marks]) a statement C.$hook( **keywords) is left where a class with a base was: each time the
   function runs it calls the __init_subclass__ of a class above, where one has it (Dynamic.subclass_hooks); else it is dropped *)
let marks = ref false
let hook = "$hook"
let hooked (s : A.stmt) = match s.s with
  | A.Expr { desc = A.Call ({ desc = A.Attribute ({ desc = A.Name n; _ }, h); _ }, [], kws); _ } when h = hook -> Some (n, kws)
  | _ -> None
let rec replace_hooks f (body : A.stmt list) =
  List.concat_map (fun (s : A.stmt) -> match hooked s with
      | Some (n, kws) -> f s n kws
      | None -> [ match s.s with
          | A.FunctionDef d -> { s with s = A.FunctionDef { d with body = filled s (replace_hooks f d.body) } }
          | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = filled s (replace_hooks f c.cbody) } }
          | _ -> W.map_blocks (fun b -> if b = [] then b else filled s (replace_hooks f b)) s ]) body
and filled (s : A.stmt) body = if body = [] then [ { s with s = A.Pass } ] else body
let without_hooks (m : A.module_) : A.module_ = { A.body = replace_hooks (fun _ _ _ -> []) m.body }

let is_class (s : A.stmt) = match s.s with A.ClassDef _ -> true | _ -> false

(* The names that [e] reads, those a lambda or a comprehension inside binds left out *)
let reads (e : A.expr) =
  let found = ref [] in
  ignore (W.replace_names (fun n _ -> found := n :: !found; None) e);
  !found

let args (a : A.arguments) = a.posonlyargs @ a.args @ Option.to_list a.vararg @ a.kwonlyargs @ Option.to_list a.kwarg

(* The parameters alone, without hints and default values *)
let no_hints (a : A.arguments) =
  let arg (a : A.arg) = { a with annotation = None } in
  { A.posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg; kwonlyargs = List.map arg a.kwonlyargs;
    kwarg = Option.map arg a.kwarg; defaults = []; kw_defaults = List.map (fun _ -> None) a.kw_defaults }

(* The names that a definition reads of the scopes around it *)
let rec free (s : A.stmt) : string list =
  let all = List.concat_map in
  match s.s with
  | A.FunctionDef f ->
    let bound = W.own_names f in
    all reads (f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults @ Option.to_list f.returns
               @ List.filter_map (fun (a : A.arg) -> a.annotation) (args f.fargs))
    @ List.filter (fun n -> not (Hashtbl.mem bound n)) (all free f.body)
  | A.ClassDef c ->
    (* (a name that the class's body binds is not the function's there, but it is in the class's methods) *)
    let bound = W.assigned_names c.cbody in
    let own = List.filter (fun n -> not (Hashtbl.mem bound n)) in
    all reads (c.bases @ c.cdecorators @ List.map (fun (k : A.keyword) -> k.value) c.keywords)
    @ all (fun (b : A.stmt) -> match b.s with
        | A.FunctionDef f -> own (free { b with s = A.FunctionDef { f with body = [] } }) @ free { b with s = A.FunctionDef { f with decorators = []; returns = None; fargs = no_hints f.fargs } }
        | A.ClassDef _ -> free b
        | _ -> own (free b)) c.cbody
  | A.Nonlocal ns -> ns
  | _ -> all reads (W.own_exprs s) @ all (all free) (W.blocks s)

let mentions n (s : A.stmt) =
  let names = Hashtbl.create 16 in
  W.names_in_stmt names s;
  Hashtbl.mem names n

(* [s] with the class's name in full, in its hints too *)
let rec renamed names (s : A.stmt) : A.stmt =
  let one (e : A.expr) = match e.desc with
    | A.Name n -> (match List.assoc_opt n names with Some full -> { e with desc = A.Name full } | None -> e)
    | _ -> e in
  hinted names (Ctxmgr.map_stmt one s)

and hinted names (s : A.stmt) : A.stmt =
  let h = Option.map (Nested.hint names) in
  let arg (a : A.arg) = { a with annotation = h a.annotation } in
  match s.s with
  | A.FunctionDef f ->
    let a = f.fargs in
    let fargs = { a with A.posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                         kwonlyargs = List.map arg a.kwonlyargs; kwarg = Option.map arg a.kwarg } in
    { s with s = A.FunctionDef { f with fargs; returns = h f.returns; body = List.map (hinted names) f.body } }
  | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map (hinted names) c.cbody } }
  | A.AnnAssign (t, a, v, simple) -> { s with s = A.AnnAssign (t, Nested.hint names a, v, simple) }
  | _ -> W.map_blocks (List.map (hinted names)) s

let rec constant (e : A.expr) = match e.desc with
  | A.Constant _ -> true
  | A.UnaryOp (_, x) -> constant x
  | A.Tuple xs -> List.for_all constant xs
  | A.Call (f, xs, kws) ->   (* (a dataclass's field(), whose values are made with each object) *)
    (match f.desc with A.Name "field" | A.Attribute (_, "field") -> true | _ -> false)
    && List.for_all constant xs && List.for_all (fun (k : A.keyword) -> k.arg = Some "default_factory" || constant k.value) kws
  | _ -> false

(* ... and what is the same in each run of a class statement of dynamic code: a property of the class's
   functions, a lambda, and what an Enum's body has. [names]: those of the body that are such *)
let omitted = "$omitted"   (* the default value of a parameter that its function gives one (Semantic.Dynamic.defaults): an object
                              no program can name, so that a NotImplemented given is the argument *)
let rec static ~kind ~names (e : A.expr) = constant e || (match e.desc with
    | A.Name n -> n = omitted || kind <> None && List.mem n names
    | A.UnaryOp (_, x) -> static ~kind ~names x
    | A.BinOp (a, _, b) -> kind <> None && static ~kind ~names a && static ~kind ~names b
    | A.Tuple xs -> List.for_all (static ~kind ~names) xs
    | A.Lambda (a, _) -> List.for_all (static ~kind ~names) (a.defaults @ List.filter_map Fun.id a.kw_defaults)
    | A.Call ({ desc = A.Name "property"; _ }, xs, kws) ->
      List.for_all (fun (x : A.expr) -> static ~kind ~names x || (match x.desc with A.Name n -> List.mem n names | _ -> false)) (xs @ List.map (fun (k : A.keyword) -> k.value) kws)
    | A.Call ({ desc = A.Name "auto" | A.Attribute ({ desc = A.Name _; _ }, "auto"); _ }, [], []) -> kind <> None
    | _ -> false)

(* The names of decorators that give a class no more than what it says itself, where the module has them by an import alone *)
let plain_decorators = [ ("dataclasses", "dataclass"); ("functools", "total_ordering"); ("typing", "final"); ("typing", "runtime_checkable"); ("enum", "unique") ]
let known_decorator (known : string -> [ `Known | `Other ]) (d : A.expr) = match (match d.desc with A.Call (f, _, _) -> f | _ -> d).desc with
  | A.Name n -> known n = `Known
  | A.Attribute ({ desc = A.Name m; _ }, a) -> List.exists (fun (_, n) -> n = a) plain_decorators && known m = `Known
  | _ -> false

(* The class statements that Class_scopes took out of their places, by file and place, each with whether a second run is an error. Lifetime: a build. *)
let placed : (string * A.loc, bool) Hashtbl.t = Hashtbl.create 8
(* The places of what the module has of a function, before it: its classes, and their variables. Lifetime: a build. *)
let lifted_at : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 8
let lifts l = Hashtbl.replace lifted_at (!Diag.file, l) ()
let is_lifted l = Hashtbl.mem lifted_at (!Diag.file, l)
let runs_once l = Hashtbl.find_opt placed (!Diag.file, l) = Some true
let is_placed (s : A.stmt) = Hashtbl.mem placed (!Diag.file, s.sloc)

(* Whether a statement stores an attribute of the class: of its name, or of a class method's cls *)
let stores_in n (s : A.stmt) =
  let rec target (e : A.expr) = match e.desc with
    | A.Attribute ({ desc = A.Name m; _ }, _) -> m = n || m = "cls"
    | A.Attribute ({ desc = A.Attribute (_, "__class__"); _ }, _) -> true
    | A.Attribute ({ desc = A.Call ({ desc = A.Name "type"; _ }, [ _ ], []); _ }, _) -> !marks
    | A.Tuple xs | A.List xs -> List.exists target xs
    | A.Starred x -> target x
    | _ -> false in
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.Assign (ts, _) | A.Delete ts -> List.exists target ts
     | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) | A.For (t, _, _, _) -> target t
     | A.FunctionDef f -> List.exists stmt f.body
     | A.ClassDef c -> List.exists stmt c.cbody
     | _ -> false)
    || List.exists (List.exists stmt) (W.blocks s) in
  stmt s

(* What makes the class [c] of the statement [s] another one in each call, or what the module cannot hold *)
let check ~(known : string -> [ `Known | `Other ]) ~around ~above ~siblings (s : A.stmt) (c : A.classdef) =
  let refuse loc fmt = Printf.ksprintf (fun why -> error loc "the class %s, defined in a function, %s: not supported yet (define it in the module)" (Made.written_name c.cname) why) fmt in
  let kind = Nested.kind c in
  if not !marks then Option.iter (fun k -> refuse s.sloc "is a kind of %s" k) kind;
  if c.ctype_params <> [] then refuse s.sloc "has type parameters";
  (* (CPython calls a decorator each time the statement runs: only those that do nothing more than give the class methods) *)
  List.iter (fun (d : A.expr) ->
      if not (known_decorator known d) then refuse d.loc "has a decorator, which would run once and not in each call of the function") c.cdecorators;
  List.iter (fun n -> if n <> c.cname && Hashtbl.mem around n && not (!marks && List.mem n siblings) then refuse s.sloc "reads %s, a variable of the function" n)
    (free { s with s = A.ClassDef { c with keywords = [] } });   (* (the keywords are for the call where the statement is) *)
  List.iter (fun (b : A.expr) ->
      List.iter (fun n -> match above n with
          | `Above -> ()
          | `Below -> refuse b.loc "has the base %s, which the module defines after the function" n) (reads b)) c.bases;
  let rec inside (k : A.classdef) =
    let kind = Nested.kind k and names = ref [] in
    let constant v = if !marks then static ~kind ~names:!names v else constant v in
    List.iter (fun (st : A.stmt) ->
        (match st.s with
         | A.Pass | A.Expr { desc = A.Constant _; _ } | A.AnnAssign (_, _, None, _) -> ()
         | A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Name m; _ }) when !marks && List.mem m !names && String.starts_with ~prefix:"__" n && String.ends_with ~suffix:"__" n -> ()
         | A.Assign (_, v) | A.AnnAssign (_, _, Some v, _) -> if not (constant v) then refuse v.loc "computes a value in its body"
         | A.FunctionDef f ->
           List.iter (fun v -> if not (constant v) then refuse v.A.loc "computes a default of %s()" f.fname) (f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults)
         | A.ClassDef k -> if !marks then inside k else refuse st.sloc "has a class inside it"
         | _ -> refuse st.sloc "has a statement in its body that is no assignment and no method");
        Option.iter (fun n -> names := n :: !names) (W.def_name st)) k.cbody in
  inside c

(* Whether a function or a comprehension inside the statements has a variable [n] of its own *)
let shadowed n (body : A.stmt list) =
  let shadowed = ref false in
  let rec look (t : A.stmt) =
    (match t.s with
     | A.FunctionDef g -> if Hashtbl.mem (W.own_names g) n then shadowed := true; List.iter look g.body
     | A.ClassDef d -> List.iter look d.cbody
     | _ -> ());
    List.iter (List.iter look) (W.blocks t);
    List.iter (fun e -> ignore (W.exists_expr (fun (x : A.expr) -> match x.desc with
        | A.Lambda (a, _) -> if List.exists (fun (a : A.arg) -> a.name = n) (args a) then shadowed := true; false
        | A.ListComp (_, gs) | A.SetComp (_, gs) | A.GeneratorExp (_, gs) | A.DictComp (_, _, gs) ->
          if List.exists (fun (g : A.comprehension) -> List.mem n (W.target_names g.target)) gs then shadowed := true; false
        | _ -> false) e)) (W.own_exprs t) in
  List.iter look body;
  !shadowed

(* Whether the statement reads the class [n] when it runs, and not only in a method of another class *)
let read_now n (s : A.stmt) = match s.s with
  | A.ClassDef c when !marks -> List.exists (fun e -> List.mem n (reads e)) (c.bases @ c.cdecorators)
  | _ -> mentions n s

(* The function [f] as the classes to put before what holds it, and itself. [around]: the names of the functions around it *)
let rec func ~known ~path ~around ~above (f : A.funcdef) : A.stmt list * A.funcdef =
  let path = path ^ f.fname ^ ".<locals>." in
  let around = Hashtbl.copy around in
  Hashtbl.iter (fun n () -> Hashtbl.replace around n ()) (W.own_names f);
  let classes = List.filter_map (fun (s : A.stmt) -> match s.s with A.ClassDef c -> Some (s, c) | _ -> None) f.body in
  let lifted = ref [] in
  let body = List.fold_left (fun body ((s : A.stmt), _) ->
      (* (as it is by now: with the names of the classes before it in full) *)
      let s = List.find (fun (t : A.stmt) -> is_class t && t.sloc = s.sloc) body in
      let c = match s.s with A.ClassDef c -> c | _ -> assert false in
      let n = c.cname and full = path ^ c.cname in
      if f.type_params <> [] then error s.sloc "a class defined inside a generic function is not supported yet: define it in the module";
      if Hashtbl.mem (W.assigned_names f.body) n || List.length (List.filter (fun (_, (d : A.classdef)) -> d.cname = n) classes) > 1 || List.exists (fun (a : A.arg) -> a.name = n) (args f.fargs)
         || List.exists (fun (g, _) -> g = n) (W.global_decls f.body) || List.mem n (W.nonlocal_names f.body) then
        error s.sloc "%s names the class defined here and something else in %s: not supported (rename one)" n f.fname;
      check ~known ~around ~above:(fun m -> if List.exists (fun (_, (d : A.classdef)) -> d.cname = m) classes then `Above else above m) ~siblings:(List.map (fun (_, (d : A.classdef)) -> d.cname) classes) s c;
      List.iter (fun (t : A.stmt) -> if not (is_placed s) && stores_in n t then
                    error s.sloc "the class %s, defined in a function, has an attribute of its own stored: not supported yet (define it in the module)" n) f.body;
      let rec before = function
        | (t : A.stmt) :: rest when t.sloc <> s.sloc ->
          if read_now n t then error t.sloc "%s is read before the class is defined in %s: not supported (rename one)" n f.fname;
          before rest
        | _ -> () in
      before f.body;
      if shadowed n f.body then error s.sloc "%s names the class defined here and a variable of a function inside %s: not supported (rename one)" n f.fname;
      lifts s.sloc;
      let names = [ (n, full) ] in
      let calls = !marks && c.bases <> [] && Nested.kind c = None && not (is_placed s) in
      lifted := List.map (renamed names) !lifted @ (match (renamed names s).s with
          | A.ClassDef c -> [ { s with s = A.ClassDef { c with cname = full; keywords = c.keywords } } ]
          | _ -> []);
      let call () =
        let e desc = A.mk desc s.sloc in
        { s with s = A.Expr (e (A.Call (e (A.Attribute (e (A.Name full), hook)), [], c.keywords))) } in
      List.filter_map (fun (t : A.stmt) -> if t.sloc = s.sloc && is_class t then (if calls then Some (renamed names (call ())) else None) else Some (renamed names t)) body) f.body classes in
  let body = if body = [] then [ { A.s = A.Pass; sloc = (List.hd f.body).sloc } ] else body in
  let inner, body = block ~known ~path ~around ~above body in
  (* (the classes in the methods of those: after them, for they may be their bases) *)
  let lifted = List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.ClassDef c ->
        let below, cbody = block ~known ~path:(c.cname ^ ".") ~around ~above c.cbody in
        { s with s = A.ClassDef { c with cbody } } :: below
      | _ -> [ s ]) !lifted in
  (lifted @ inner, { f with body })

(* The functions in a block *)
and block ~known ~path ~around ~above (body : A.stmt list) =
  let before = ref [] in
  let rec stmt (s : A.stmt) = match s.s with
    | A.FunctionDef f ->
      let above', f = func ~known ~path ~around ~above f in
      before := !before @ above';
      { s with s = A.FunctionDef f }
    | A.ClassDef c ->
      let above', cbody = block ~known ~path:(path ^ c.cname ^ ".") ~around ~above c.cbody in
      before := !before @ above';
      { s with s = A.ClassDef { c with cbody } }
    | _ -> W.map_blocks (List.map stmt) s in
  let body = List.map stmt body in
  (!before, body)

let rec has_local ~inside (s : A.stmt) = match s.s with
  | A.FunctionDef f -> List.exists (has_local ~inside:true) f.body
  | A.ClassDef c -> inside || List.exists (has_local ~inside:false) c.cbody
  | _ -> List.exists (List.exists (has_local ~inside)) (W.blocks s)

let bound (s : A.stmt) = Option.to_list (W.def_name s) @ W.import_names s @ List.of_seq (Hashtbl.to_seq_keys (W.assigned_names [ s ]))

(* The plain decorators and their modules, where the module has those names by an import alone *)
let known_names (body : A.stmt list) =
  let decorators = List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.Import als -> List.filter_map (fun (a : A.alias) -> if List.mem_assoc a.aname plain_decorators then Some (Option.value a.asname ~default:a.aname) else None) als
      | A.ImportFrom (Some m, als, 0) ->
        List.filter_map (fun (a : A.alias) -> if List.mem (m, a.aname) plain_decorators then Some (Option.value a.asname ~default:a.aname) else None) als
      | _ -> []) body in
  (* (`def_name` and assigned_names both give an assignment's name) *)
  let once n = List.length (List.filter (fun s -> List.mem n (bound s)) body) = 1 in
  fun n -> if List.mem n decorators && once n then `Known else `Other

let module_ (m : A.module_) : A.module_ =
  if not (List.exists (has_local ~inside:false) m.body) then m
  else begin
    (* what the module's statements have bound so far, and all they bind *)
    let all = Hashtbl.create 64 and so_far = Hashtbl.create 64 and made = Hashtbl.create 8 in
    let note t s = List.iter (fun n -> Hashtbl.replace t n ()) (bound s) in
    List.iter (note all) m.body;
    let known = known_names m.body in
    let above n = if Hashtbl.mem so_far n || not (Hashtbl.mem all n) then `Above else `Below in
    { A.body = List.concat_map (fun (s : A.stmt) ->
          let before, body = block ~known ~path:"" ~around:(Hashtbl.create 1) ~above [ s ] in
          List.iter (fun (c : A.stmt) -> match c.s with
              | A.ClassDef k ->
                if Hashtbl.mem made k.cname then error c.sloc "two classes defined here would both be %s: not supported (rename one)" k.cname;
                Hashtbl.replace made k.cname ()
              | _ -> ()) before;
          note so_far s;
          before @ body) m.body }
  end
