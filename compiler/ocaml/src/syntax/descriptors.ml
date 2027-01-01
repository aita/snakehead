(* SPDX-License-Identifier: MIT *)
(* Descriptors in dynamic code: an object in a class's body whose class says what a read of the attribute gives.

       class Typed:                              class Typed:
           def __set_name__(self, c, n): ...         def _snk_descr_name(self, c, n): ...
           def __get__(self, o, c=None): ...         def _snk_descr_get(self, o, c=None): ...
           def __set__(self, o, v): ...              def _snk_descr_set(self, o, v): ...
       class P:                                  class P:
           x = Typed(int)                            _snk_descr_x = Typed(int)
                                                     @property
                                                     def x(self): return read(self, "x", P._snk_descr_x)
                                                     @x.setter
                                                     def x(self, value): write(self, "x", P._snk_descr_x, value)
                                                     @x.deleter ...
       P.x                                       set_name(P._snk_descr_x, P, "x")
                                                 of_class(P._snk_descr_x, P)

   (stdlib/_dyn_descriptors.py), and so of a method under a decorator that is such a class (@Lazy def v(self)). Which classes these are is
   known by their names, over the program's modules; a module that defines one after another has read its name brings the program
   to be loaded again (Several_bases.found). A function that returns an object of such a class, made right there, counts as the class does
   (def typed(): return Typed(int), then x = typed()); what comes by any other way (a parameter, an item of a dict) is a plain value of the
   class (docs/differences.md). *)

module A = Ast
module W = Ast_walk

let own_module = "_dyn_descriptors"
let hidden n = "_snk_of_descr_" ^ n
let held_prefix = "_snk_descr_"
let held n = held_prefix ^ n
let written n = let k = String.length held_prefix in String.sub n k (String.length n - k)

let methods = [ ("__get__", "_snk_descr_get"); ("__set__", "_snk_descr_set"); ("__delete__", "_snk_descr_delete"); ("__set_name__", "_snk_descr_name") ]

(* The classes with one of [methods], theirs or a base's, each with those. Lifetime: one program *)
let known : (string, string list) Hashtbl.t = Hashtbl.create 8

(* The functions that give an object of one of those, each with its class's methods. Lifetime: one program *)
let makers : (string, string list) Hashtbl.t = Hashtbl.create 8

(* What a __set_name__ stores in the class it is given: owner.x = v. Lifetime: one program *)
let stored : (string, unit) Hashtbl.t = Hashtbl.create 4

(* (a class of a function, by the name that Syntax.Local_classes gives it: what its body computes is assigned after it) *)
let in_function c = String.contains c '>' || String.contains c '$'

let note_stored (f : A.funcdef) = match f.fargs.posonlyargs @ f.fargs.args with
  | _ :: owner :: _ ->
    let rec stmt (s : A.stmt) =
      let rec target (t : A.expr) = match t.desc with
        | A.Attribute ({ desc = A.Name n; _ }, x) when n = owner.name -> if not (Hashtbl.mem stored x) then begin Hashtbl.replace stored x (); Several_bases.found := true end
        | A.Tuple xs | A.List xs -> List.iter target xs
        | _ -> () in
      (match s.s with A.Assign (ts, _) -> List.iter target ts | A.AugAssign (t, _, _) -> target t | _ -> ());
      List.iter (List.iter stmt) (W.blocks s) in
    List.iter stmt f.body
  | _ -> ()

let module_ (m : A.module_) : A.module_ =
  let imported = Hashtbl.create 8 in
  let rec find (s : A.stmt) =
    (match s.s with
     | A.ImportFrom (_, als, _) -> List.iter (fun (a : A.alias) -> Hashtbl.replace imported (Option.value a.asname ~default:a.aname) a.aname) als
     | A.FunctionDef f -> List.iter find f.body
     | A.ClassDef c -> List.iter find c.cbody
     | _ -> ());
    List.iter (List.iter find) (W.blocks s) in
  List.iter find m.body;
  let name_of (e : A.expr) = match e.desc with
    | A.Name n -> Some (Option.value (Hashtbl.find_opt imported n) ~default:n)
    (* (a class of a class of a function: Syntax.Nested has it by that name) *)
    | A.Attribute ({ desc = A.Name o; _ }, n) -> Some (if Hashtbl.mem known (o ^ "." ^ n) then o ^ "." ^ n else n)
    | _ -> None in
  let of_class (e : A.expr) = Option.value (Option.bind (name_of e) (Hashtbl.find_opt known)) ~default:[] in
  let has (e : A.expr) = match of_class e with
    | [] -> Option.value (Option.bind (name_of e) (Hashtbl.find_opt makers)) ~default:[] | ks -> ks in
  (* what [f] gives, and what a lambda does *)
  let note_maker name (returns : A.expr list) ~held =
    let rec given (e : A.expr) = match e.desc with
      | A.Call (c, _, _) -> has c
      | A.IfExp (_, a, b) -> given a @ given b
      | A.Name n -> held n
      | _ -> [] in
    let all = List.sort_uniq compare (List.concat_map given returns) in
    if all <> [] && not (Hashtbl.mem known name) && Hashtbl.find_opt makers name <> Some all then begin Hashtbl.replace makers name all; Several_bases.found := true end in
  let note_function (f : A.funcdef) =
    let returns = ref [] and locals = Hashtbl.create 4 in
    let rec stmt (s : A.stmt) = match s.s with
      | A.FunctionDef _ | A.ClassDef _ -> ()
      | A.Return (Some e) -> returns := e :: !returns
      | A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Call (c, _, _); _ }) -> Hashtbl.add locals n (has c)
      | _ -> List.iter (List.iter stmt) (W.blocks s) in
    List.iter stmt f.body;
    if f.decorators = [] && not f.is_async then note_maker f.fname !returns ~held:(fun n -> List.concat (Hashtbl.find_all locals n)) in
  let rec note (s : A.stmt) =
    (match s.s with
     | A.ClassDef c ->
       List.iter note c.cbody;
       List.iter (fun (b : A.stmt) -> match b.s with A.FunctionDef f when f.fname = "__set_name__" -> note_stored f | _ -> ()) c.cbody;
       let own = List.filter_map (fun (b : A.stmt) -> match b.s with A.FunctionDef f when List.mem_assoc f.fname methods -> Some f.fname | _ -> None) c.cbody in
       let all = List.sort_uniq compare (own @ List.concat_map of_class c.bases) in
       if all <> [] && Hashtbl.find_opt known c.cname <> Some all then begin Hashtbl.replace known c.cname all; Several_bases.found := true end
     | A.FunctionDef f -> note_function f; List.iter note f.body
     | A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Lambda (_, e); _ }) -> note_maker n [ e ] ~held:(fun _ -> [])
     | _ -> ());
    List.iter (List.iter note) (W.blocks s) in
  List.iter note m.body;
  if Hashtbl.length known = 0 then m
  else begin
    let used = Hashtbl.create 4 in
    let call at f args = Hashtbl.replace used f (); A.mk (A.Call (A.mk (A.Name (hidden f)) at, args, [])) at in
    (* the module's classes, each with its descriptors *)
    let classes = Hashtbl.create 8 in
    let owners : (string, string list) Hashtbl.t = Hashtbl.create 8 in
    (* C.x = Typed(int) after C's class statement, as those of a class in a function are too (Syntax.Local_classes): C, x, the descriptor's
       methods *)
    let later : (string, string * string list) Hashtbl.t = Hashtbl.create 4 in
    let is_descriptor ks = List.exists (fun k -> List.mem k ks) [ "__get__"; "__set__"; "__delete__" ] in
    let class_ (s : A.stmt) (c : A.classdef) : A.stmt list =
      let given = List.sort_uniq compare (List.map fst (List.filter (fun (_, ks) -> is_descriptor ks) (Hashtbl.find_all later c.cname))) in
      (* (x = None there: the place that Syntax.Class_scopes left) *)
      let c = if not (in_function c.cname) then c else { c with cbody = List.filter (fun (b : A.stmt) -> match b.s with
          | A.Assign ([ { desc = A.Name x; _ } ], { desc = A.Constant A.None_; _ }) -> not (List.mem x given) | _ -> true) c.cbody } in
      let after = ref [] and mine = ref [] and k = ref 0 in
      let count n = List.length (List.filter (fun b -> Hashtbl.mem (W.assigned_names [ b ]) n || W.def_name b = Some n) c.cbody) in
      let accessors (at : A.loc) x =
        incr k;
        let at j = { at with A.col = at.end_col + (20 * !k) + j; line = at.end_line } in
        let e j d = A.mk d (at j) in
        let self = e 2 (A.Name "self") and d = e 4 (A.Attribute (e 4 (A.Name c.cname), held x)) and n = e 3 (A.Constant (A.Str x)) in
        let def j decorator params made returned =
          let arg p = { A.name = p; annotation = None; aloc = at (j + 1) } in
          { A.sloc = at j; s = A.FunctionDef { A.fname = x; decorators = [ decorator ]; returns = None; type_params = []; is_async = false;
              fargs = { posonlyargs = []; args = List.map arg params; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] };
              body = [ { A.sloc = at (j + 1); s = (if returned then A.Return (Some made) else A.Expr made) } ] } } in
        let of_ j w = e j (A.Attribute (e j (A.Name x), w)) in
        [ def 1 (e 1 (A.Name "property")) [ "self" ] (call (at 1) "read" [ self; n; d ]) true;
          def 6 (of_ 6 "setter") [ "self"; "value" ] (call (at 6) "write" [ self; n; d; e 7 (A.Name "value") ]) false;
          def 11 (of_ 11 "deleter") [ "self" ] (call (at 11) "delete" [ self; n; d ]) false ] in
      let set_name (at : A.loc) x var =
        let at = { s.sloc with line = s.sloc.end_line; col = s.sloc.end_col + 60 + List.length !after; end_col = at.end_col } in
        let e d = A.mk d at in
        let of_c n = e (A.Attribute (e (A.Name c.cname), n)) in
        after := { A.sloc = at; s = A.Expr (call at "set_name" [ of_c var; e (A.Name c.cname); e (A.Constant (A.Str x)) ]) } :: !after in
      let made (b : A.stmt) x ks hide =
        if is_descriptor ks then begin
          if c.cdecorators <> [] then Diag.error b.sloc "a descriptor (%s) in a class under a decorator is not supported yet" x;
          if count x > 1 then Diag.error b.sloc "%s, a descriptor, given another value in the class's body is not supported yet" x;
          mine := x :: !mine;
          if List.mem "__set_name__" ks then set_name b.sloc x (held x);
          hide (held x) :: accessors b.sloc x
        end
        else begin
          if List.mem "__set_name__" ks then set_name b.sloc x x;
          [ b ]
        end in
      let cbody = List.concat_map (fun (b : A.stmt) -> match b.s with
          | A.Assign ([ ({ desc = A.Name x; _ } as t) ], ({ desc = A.Call (f, _, _); _ })) when has f <> [] ->
            made b x (has f) (fun h -> match b.s with A.Assign (_, v) -> { b with s = A.Assign ([ { t with desc = A.Name h } ], v) } | _ -> b)
          | A.AnnAssign (({ desc = A.Name x; _ } as t), _, Some ({ desc = A.Call (f, _, _); _ } as v), _) when has f <> [] ->
            made b x (has f) (fun h -> { b with s = A.Assign ([ { t with desc = A.Name h } ], v) })
          | A.FunctionDef ({ decorators = d :: _; _ } as f) when has d <> [] && is_descriptor (has d) ->
            made b f.fname (has d) (fun h -> Hashtbl.replace Diag.shown_names h f.fname; { b with s = A.FunctionDef { f with fname = h } })
          | A.FunctionDef ({ decorators = []; _ } as f) when List.mem_assoc f.fname methods ->
            let n = List.assoc f.fname methods in
            Hashtbl.replace Diag.shown_names n f.fname;
            Ctxmgr.name_source n b.sloc.line f.fname;
            [ { b with s = A.FunctionDef { f with fname = n } } ]
          | _ -> [ b ]) c.cbody in
      let cbody = cbody @ List.concat_map (fun x ->
          if c.cdecorators <> [] then Diag.error s.sloc "a descriptor (%s) in a class under a decorator is not supported yet" x;
          if count x > 0 then Diag.error s.sloc "%s, a descriptor, given another value in the class's body is not supported yet" x;
          mine := x :: !mine;
          accessors s.sloc x) given in
      let above = List.concat_map (fun (b : A.expr) -> match b.desc with A.Name n -> Option.value (Hashtbl.find_opt owners n) ~default:[] | _ -> []) c.bases in
      Hashtbl.replace owners c.cname (!mine @ above);
      { s with s = A.ClassDef { c with cbody } } :: List.rev !after in
    let rec stmt (s : A.stmt) : A.stmt list = match s.s with
      | A.Assign ([ ({ desc = A.Attribute (({ desc = A.Name c; _ } as o), x); _ } as t) ], ({ desc = A.Call (f, _, _); _ } as v)) when has f <> [] && Hashtbl.mem classes c ->
        let ks = has f in
        let var = if is_descriptor ks then held x else x in
        let at d = { d with A.loc = t.loc } in
        { s with s = A.Assign ([ { t with desc = A.Attribute (o, var) } ], v) }
        :: (if List.mem "__set_name__" ks && in_function c then
              [ { s with s = A.Expr (call t.loc "set_name" [ at (A.mk (A.Attribute (o, var)) t.loc); o; at (A.mk (A.Constant (A.Str x)) t.loc) ]) } ]
            else [])
      | A.Assign (ts, { desc = A.Call (f, _, _); _ }) when has f <> [] && is_descriptor (has f)
          && List.exists (fun (t : A.expr) -> match t.desc with A.Attribute ({ desc = A.Name c; _ }, _) -> c = "cls" || Hashtbl.mem classes c | _ -> false) ts ->
        Diag.error s.sloc "a descriptor that a class is given after its class statement is not supported yet: write it in the class's body"
      | A.ClassDef c -> class_ s { c with cbody = List.concat_map stmt c.cbody }
      | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with body = List.concat_map stmt f.body } } ]
      | _ -> [ W.map_blocks (List.concat_map stmt) s ] in
    let rec scan (s : A.stmt) =
      (match s.s with
       | A.ClassDef c -> Hashtbl.replace classes c.cname (); List.iter scan c.cbody
       | A.FunctionDef f -> List.iter scan f.body
       | A.Assign ([ { desc = A.Attribute ({ desc = A.Name c; _ }, x); _ } ], { desc = A.Call (f, _, _); _ }) when has f <> [] -> Hashtbl.add later c (x, has f)
       | _ -> ());
      List.iter (List.iter scan) (W.blocks s) in
    List.iter scan m.body;
    let body = List.concat_map stmt m.body in
    let expr (e : A.expr) = match e.desc with
      | A.Call (({ desc = A.Attribute (({ desc = A.Call ({ desc = A.Name "super"; _ }, _, _); _ } as o), n); _ } as f), args, kws) when List.mem_assoc n methods ->
        { e with desc = A.Call ({ f with desc = A.Attribute (o, List.assoc n methods) }, args, kws) }
      | A.Call ({ desc = A.Attribute (o, "__get__"); _ }, args, []) when args <> [] -> call e.loc "bind" (o :: args)
      | A.Call (({ desc = A.Attribute (o, n); _ } as f), args, kws) when List.mem_assoc n methods -> { e with desc = A.Call ({ f with desc = A.Attribute (o, List.assoc n methods) }, args, kws) }
      | A.Attribute (({ desc = A.Name c; _ } as o), x) when (match Hashtbl.find_opt owners c with Some xs -> List.mem x xs | None -> false) ->
        call e.loc "of_class" [ { e with desc = A.Attribute (o, held x) }; o ]
      | _ -> e in
    let body = List.map (Ctxmgr.map_stmt expr) body in
    { A.body = Hashtbl.fold (fun f () body -> Implicit_import.add ~m:own_module ~as_:(hidden f) f body) used body }
  end
