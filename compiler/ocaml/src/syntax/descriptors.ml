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
   known by their modules and names; a module that defines one after another has read its name brings the program
   to be loaded again (Several_bases.found). A function that returns an object of such a class, made right there, counts as the class does
   (def typed(): return Typed(int), then x = typed()), and so does another name of the class (Int = Typed).

   a = b = Typed(1) is two assignments, and a, b = Typed(1), Typed(2) too. In an if of the body, each of whose branches gives x a value, they
   are x's hidden name's. What the text does not tell of (x = table["k"]) is asked when the class is there, in a program with such classes:
   checked(P.x, "x") is an error for an object with one of these methods, as the runtimes' own stores into a class are. *)

module A = Ast
module W = Ast_walk

let own_module = "_dyn_descriptors"
let hidden n = "_snk_of_descr_" ^ n
let held_prefix = "_snk_descr_"
let held n = held_prefix ^ n
let written n = let k = String.length held_prefix in String.sub n k (String.length n - k)

let methods = [ ("__get__", "_snk_descr_get"); ("__set__", "_snk_descr_set"); ("__delete__", "_snk_descr_delete"); ("__set_name__", "_snk_descr_name") ]

(* The classes with one of [methods], theirs or a base's, by their files and names, each with those. Lifetime: one program *)
let known : (string * string, string list) Hashtbl.t = Hashtbl.create 8

(* The functions that give an object of one of those, each with its class's methods. Lifetime: one program *)
let makers : (string * string, string list) Hashtbl.t = Hashtbl.create 8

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
  let here = !Diag.file in
  (* the names that the module imports: from which module, and what they are there; "" a module itself. Those that it defines; whether it has all of
     another's *)
  let imported = Hashtbl.create 8 and defined = Hashtbl.create 32 and star = ref false in
  let rec find (s : A.stmt) =
    (match s.s with
     | A.ImportFrom (src, als, _) -> List.iter (fun (a : A.alias) ->
         if a.aname = "*" then star := true
         else Hashtbl.replace imported (Option.value a.asname ~default:a.aname) (Option.value src ~default:"", a.aname)) als
     | A.Import als -> List.iter (fun (a : A.alias) -> Hashtbl.replace imported (Option.value a.asname ~default:a.aname) (a.aname, "")) als
     | A.FunctionDef f -> Hashtbl.replace defined f.fname (); List.iter find f.body
     | A.ClassDef c -> Hashtbl.replace defined c.cname (); List.iter find c.cbody
     | A.Assign ([ { desc = A.Name n; _ } ], _) -> Hashtbl.replace defined n ()
     | _ -> ());
    List.iter (List.iter find) (W.blocks s) in
  List.iter find m.body;
  let tail n = List.hd (List.rev (String.split_on_char '.' n)) in
  let of_module src file =
    let b = Filename.remove_extension (Filename.basename file) in
    (if b = "__init__" then Filename.basename (Filename.dirname file) else b) = tail src in
  (* (the module that the import names, or another that it has the name from) *)
  let from loc table src n =
    let all = Hashtbl.fold (fun (file, k) ks l -> if k = n then (file, ks) :: l else l) table [] in
    let those = match List.filter (fun (file, _) -> src <> "" && of_module src file) all with [] -> all | l -> l in
    match List.sort_uniq compare (List.map snd those) with
    | [] -> [] | [ ks ] -> ks
    | _ -> Diag.error loc "%s: descriptors' classes of that name are in several modules of the program, which is not supported yet where the import does not say which: import it from its own module" n in
  let rec dotted (e : A.expr) = match e.desc with
    | A.Name n -> Some n
    | A.Attribute (o, n) -> Option.map (fun o -> o ^ "." ^ n) (dotted o)
    | _ -> None in
  let look table (e : A.expr) = match e.desc with
    | A.Name n when Hashtbl.mem imported n && not (Hashtbl.mem defined n) -> let src, name = Hashtbl.find imported n in if name = "" then [] else from e.loc table src name
    | A.Name n -> (match Hashtbl.find_opt table (here, n) with Some ks -> ks | None -> if !star && not (Hashtbl.mem defined n) then from e.loc table "" n else [])
    | A.Attribute (o, n) -> (
      match dotted o with
      (* (a class of a class of a function: Syntax.Nested has it by that name) *)
      | Some o when Hashtbl.mem table (here, o ^ "." ^ n) -> Hashtbl.find table (here, o ^ "." ^ n)
      | Some o when Hashtbl.mem imported o -> let src, name = Hashtbl.find imported o in from e.loc table (if name = "" then src else name) n
      | _ -> [])
    | _ -> [] in
  let of_class = look known in
  let has (e : A.expr) = match of_class e with [] -> look makers e | ks -> ks in
  let note_known n all = if all <> [] && Hashtbl.find_opt known (here, n) <> Some all then begin Hashtbl.replace known (here, n) all; Several_bases.found := true end in
  (* what [f] gives, and what a lambda does *)
  let note_maker name (returns : A.expr list) ~held =
    let rec given (e : A.expr) = match e.desc with
      | A.Call (c, _, _) -> has c
      | A.IfExp (_, a, b) -> given a @ given b
      | A.Name n -> held n
      | _ -> [] in
    let all = List.sort_uniq compare (List.concat_map given returns) in
    if all <> [] && not (Hashtbl.mem known (here, name)) && Hashtbl.find_opt makers (here, name) <> Some all then begin
      Hashtbl.replace makers (here, name) all; Several_bases.found := true end in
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
       note_known c.cname all
     | A.FunctionDef f -> note_function f; List.iter note f.body
     | A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Lambda (_, e); _ }) -> note_maker n [ e ] ~held:(fun _ -> [])
     | A.Assign ([ { desc = A.Name n; _ } ], ({ desc = A.Name _ | A.Attribute _; _ } as v)) when of_class v <> [] -> note_known n (of_class v)
     | _ -> ());
    List.iter (List.iter note) (W.blocks s) in
  List.iter note m.body;
  if Hashtbl.length known = 0 then m
  else begin
    let used = Hashtbl.create 4 in
    (* setattr(C, "x", Typed(int)) as C.x = Typed(int); a = b = Typed(1) and a, b = Typed(1), Typed(2) as an assignment each *)
    (* (C.x: what a class in a function has, Syntax.Local_classes) *)
    let plain_target (t : A.expr) = match t.desc with A.Name _ -> true | A.Attribute ({ desc = A.Name c; _ }, _) -> in_function c | _ -> false in
    let rec apart (s : A.stmt) : A.stmt list = match s.s with
      | A.Expr { desc = A.Call ({ desc = A.Name "setattr"; _ }, [ ({ desc = A.Name _; _ } as o); { desc = A.Constant (A.Str x); loc }; ({ desc = A.Call (f, _, _); _ } as v) ], []); _ }
        when has f <> [] && not (Hashtbl.mem defined "setattr") -> [ { s with s = A.Assign ([ A.mk (A.Attribute (o, x)) loc ], v) } ]
      | A.Assign ((t :: (_ :: _ as more) as ts), ({ desc = A.Call (f, _, _); _ } as v)) when has f <> [] && List.for_all plain_target ts ->
        { s with s = A.Assign ([ t ], v) } :: List.map (fun (u : A.expr) -> { s with s = A.Assign ([ u ], { t with loc = { t.loc with col = u.loc.col + 1 } }) }) more
      | A.Assign ([ { desc = A.Tuple ts | A.List ts; _ } ], { desc = A.Tuple vs | A.List vs; _ })
        when List.length ts = List.length vs && List.exists (fun (v : A.expr) -> match v.desc with A.Call (f, _, _) -> has f <> [] | _ -> false) vs
             && List.for_all plain_target ts
             && not (List.exists (fun (v : A.expr) -> match v.desc with A.Starred _ -> true | _ -> false) vs)
             && (let names = List.filter_map dotted ts in
                 not (List.exists (W.exists_expr (fun e -> match dotted e with Some n -> List.mem n names | _ -> false)) vs)) ->
        List.map2 (fun t v -> { s with s = A.Assign ([ t ], v) }) ts vs
      | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = List.concat_map apart c.cbody } } ]
      | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with body = List.concat_map apart f.body } } ]
      | _ -> [ W.map_blocks (List.concat_map apart) s ] in
    let m = { A.body = List.concat_map apart m.body } in
    let call at f args = Hashtbl.replace used f (); A.mk (A.Call (A.mk (A.Name (hidden f)) at, args, [])) at in
    (* the functions of the program that give what is not seen, and the names of parameters and of variables that are given one *)
    let functions = Hashtbl.create 16 and params_or_values = Hashtbl.create 16 in
    let rec names (s : A.stmt) =
      (match s.s with
       | A.FunctionDef f ->
         if List.exists (fun (s : A.stmt) -> match s.s with A.Pass -> false | _ -> true) f.body && look makers (A.mk (A.Name f.fname) s.sloc) = [] then Hashtbl.replace functions f.fname ();
         let a = f.fargs in
         List.iter (fun (x : A.arg) -> Hashtbl.replace params_or_values x.name ()) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg)
       | A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Call (f, _, _); _ }) when (match f.desc with A.Name g -> has f <> [] || Hashtbl.mem functions g | _ -> has f <> []) -> Hashtbl.replace params_or_values n ()
       | A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Subscript _ | A.Name _; _ }) -> Hashtbl.replace params_or_values n ()
       | A.For (t, _, _, _) -> List.iter (fun n -> Hashtbl.replace params_or_values n ()) (W.target_names t)
       | _ -> ());
      (match s.s with A.FunctionDef f -> List.iter names f.body | A.ClassDef c -> List.iter names (List.filter (fun (b : A.stmt) -> match b.s with A.FunctionDef _ | A.ClassDef _ -> true | _ -> false) c.cbody) | _ -> ());
      List.iter (List.iter names) (W.blocks s) in
    List.iter names m.body;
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
      (* (what the body itself reads by the name of one is the object) *)
      let objects = Hashtbl.create 4 in
      let reading (e : A.expr) =
        if Hashtbl.length objects = 0 || W.exists_expr (fun e -> match e.desc with A.Lambda _ | A.ListComp _ | A.SetComp _ | A.DictComp _ | A.GeneratorExp _ -> true | _ -> false) e then e
        else W.replace_names (fun n l -> if Hashtbl.mem objects n then Some (A.mk (A.Name (held n)) l) else None) e in
      let rec read_in (b : A.stmt) : A.stmt = match b.s with
        | A.If (t, a, o) -> { b with s = A.If (reading t, List.map read_in a, List.map read_in o) }
        | A.Assign (ts, v) -> { b with s = A.Assign (ts, reading v) }
        | A.AnnAssign (t, h, Some v, k) -> { b with s = A.AnnAssign (t, h, Some (reading v), k) }
        | A.Expr e -> { b with s = A.Expr (reading e) }
        | _ -> b in
      let object_of (v : A.expr) = match v.desc with
        | A.Call (f, _, _) -> has f
        | A.Name n -> Hashtbl.fold (fun x ks found -> if n = held x then ks else found) objects []
        | _ -> [] in
      let made b x ks hide = (if is_descriptor ks then Hashtbl.replace objects x ks); made b x ks hide in
      (* the names that a statement with blocks gives a descriptor somewhere in it, each with the methods *)
      let rec inside (b : A.stmt) = List.concat_map (List.concat_map (fun (b : A.stmt) -> match b.s with
          | A.Assign ([ { desc = A.Name x; _ } ], v) | A.AnnAssign ({ desc = A.Name x; _ }, _, Some v, _) when is_descriptor (object_of v) -> [ (x, object_of v) ]
          | A.FunctionDef { decorators = d :: _; fname; _ } when is_descriptor (has d) -> [ (fname, has d) ]
          | A.FunctionDef _ | A.ClassDef _ -> []
          | _ -> inside b)) (W.blocks b) in
      let gives x (b : A.stmt) = match b.s with A.Assign ([ { desc = A.Name n; _ } ], _) -> n = x | _ -> false in
      let rec always x (b : A.stmt) = gives x b || (match b.s with A.If (_, a, (_ :: _ as o)) -> List.exists (always x) a && List.exists (always x) o | _ -> false) in
      let rec simple (b : A.stmt) = match b.s with
        | A.Assign ([ { desc = A.Name _; _ } ], _) | A.Pass | A.Expr _ -> true | A.If (_, a, o) -> List.for_all simple (a @ o) | _ -> false in
      let rec renamed names (b : A.stmt) : A.stmt = match b.s with
        | A.Assign ([ ({ desc = A.Name n; _ } as t) ], v) when List.mem n names -> { b with s = A.Assign ([ { t with desc = A.Name (held n) } ], v) }
        | _ -> W.map_blocks (List.map (renamed names)) b in
      let names_of_enum = List.exists (fun (b : A.expr) -> List.mem (Option.fold ~none:"" ~some:tail (dotted b)) [ "Enum"; "IntEnum"; "StrEnum"; "Flag"; "IntFlag"; "ReprEnum"; "NamedTuple"; "TypedDict"; "Protocol" ]) c.bases in
      (* a value that may be a descriptor, and whose text does not tell *)
      let unsure (v : A.expr) = match v.desc with
        | A.Name n -> Hashtbl.mem params_or_values n
        | A.Subscript ({ desc = A.Name n; _ }, _) -> Hashtbl.mem defined n || Hashtbl.mem params_or_values n
        | A.Attribute ({ desc = A.Name n; _ }, _) -> Hashtbl.mem params_or_values n
        | A.Call ({ desc = A.Name n; _ }, _, _) -> Hashtbl.mem functions n
        | _ -> false in
      let asked = ref [] in
      let cbody = List.concat_map (fun (b : A.stmt) -> let b = read_in b in match b.s with
          | A.Assign ([ ({ desc = A.Name x; _ } as t) ], ({ desc = A.Name _; _ } as v)) when object_of v <> [] ->
            made b x (object_of v) (fun h -> { b with s = A.Assign ([ { t with desc = A.Name h } ], v) })
          | (A.If _ | A.For _ | A.While _ | A.With _ | A.Try _ | A.Match _) when inside b <> [] ->
            let xs = List.sort_uniq compare (List.map fst (inside b)) in
            List.iter (fun x -> if not (simple b && always x b) then
                          Diag.error b.sloc "%s, a descriptor that the class's body makes in an if, a loop, a with or a try, is not supported yet but where both branches of an if give %s a value" x x) xs;
            renamed xs b :: List.concat_map (fun x ->
                match made { b with sloc = { b.sloc with end_col = b.sloc.end_col + 30 } } x (List.sort_uniq compare (List.concat_map (fun (n, ks) -> if n = x then ks else []) (inside b))) (fun _ -> b) with
                | _ :: rest -> rest | [] -> []) xs
          | (A.Assign ([ { desc = A.Name x; _ } ], v) | A.AnnAssign ({ desc = A.Name x; _ }, _, Some v, _)) when unsure v && not names_of_enum && not (String.starts_with ~prefix:"_snk_" x) ->
            if not (List.mem x !asked) then asked := x :: !asked;
            [ b ]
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
      List.iter (fun x -> if not (List.mem x !mine) then
                    let at = { s.sloc with line = s.sloc.end_line; col = s.sloc.end_col + 60 + List.length !after; end_col = s.sloc.end_col } in
                    let e d = A.mk d at in
                    after := { A.sloc = at; s = A.Expr (call at "checked" [ e (A.Attribute (e (A.Name c.cname), x)); e (A.Constant (A.Str x)) ]) } :: !after) (List.rev !asked);
      { s with s = A.ClassDef { c with cbody } } :: List.rev !after in
    (* whether C.x = v is from the body of C, a class in a function: __set_name__ is for those alone *)
    let of_body c (s : A.stmt) = in_function c && (match Hashtbl.find_opt classes c with Some (at : A.loc) -> s.sloc.line >= at.line && s.sloc.line <= at.end_line | None -> false) in
    (* cls, type(x) and x.__class__; what does nothing when it is read again; a value that is no descriptor by its text *)
    let of_a_class (o : A.expr) = match o.desc with
      | A.Name "cls" | A.Call ({ desc = A.Name "type"; _ }, [ _ ], []) | A.Attribute (_, "__class__") -> true | _ -> false in
    let rec quiet (e : A.expr) = match e.desc with
      | A.Name _ | A.Constant _ -> true
      | A.Attribute (o, _) | A.Call ({ desc = A.Name "type"; _ }, [ o ], []) -> quiet o
      | _ -> false in
    let rec told (v : A.expr) = match v.desc with
      | A.Constant _ | A.JoinedStr _ | A.Lambda _ | A.List _ | A.Dict _ | A.Set _ | A.Tuple _ | A.ListComp _ | A.SetComp _ | A.DictComp _ | A.GeneratorExp _ | A.Compare _ -> true
      | A.UnaryOp (_, a) -> told a
      | A.BinOp (a, _, b) -> told a || told b
      | _ -> false in
    let rec stmt (s : A.stmt) : A.stmt list = match s.s with
      | A.Assign ([ ({ desc = A.Attribute (({ desc = A.Name c; _ } as o), x); _ } as t) ], ({ desc = A.Call (f, _, _); _ } as v)) when has f <> [] && Hashtbl.mem classes c ->
        let ks = has f in
        let var = if is_descriptor ks then held x else x in
        let at d = { d with A.loc = t.loc } in
        { s with s = A.Assign ([ { t with desc = A.Attribute (o, var) } ], v) }
        :: (if List.mem "__set_name__" ks && of_body c s then
              [ { s with s = A.Expr (call t.loc "set_name" [ at (A.mk (A.Attribute (o, var)) t.loc); o; at (A.mk (A.Constant (A.Str x)) t.loc) ]) } ]
            else [])
      (* (what the body of a class in a function gives there: another name of a descriptor, another value of an if, a value made of one) *)
      | A.Assign ([ ({ desc = A.Attribute (({ desc = A.Name c; _ } as o), x); _ } as t) ], v) when in_function c && Hashtbl.mem later c ->
        let mine = Hashtbl.find_all later c in
        let held_in (v : A.expr) = match v.desc with
          | A.Attribute ({ desc = A.Name k; _ } as o, y) when k = c && List.exists (fun (n, ks) -> n = y && is_descriptor ks) mine -> { v with desc = A.Attribute (o, held y) } | _ -> v in
        let v = match v.desc with A.Attribute (b, n) -> held_in { v with desc = A.Attribute (held_in b, n) } | _ -> held_in v in
        (match List.find_opt (fun (n, ks) -> n = x && is_descriptor ks) mine with
         | None -> [ { s with s = A.Assign ([ t ], v) } ]
         | Some (_, ks) ->
           let at d = { d with A.loc = t.loc } in
           { s with s = A.Assign ([ { t with desc = A.Attribute (o, held x) } ], v) }
           :: (if List.mem "__set_name__" ks && of_body c s then
                 [ { s with s = A.Expr (call t.loc "set_name" [ at (A.mk (A.Attribute (o, held x)) t.loc); o; at (A.mk (A.Constant (A.Str x)) t.loc) ]) } ] else []))
      | A.Assign (ts, { desc = A.Call (f, _, _); _ }) when has f <> [] && is_descriptor (has f)
          && List.exists (fun (t : A.expr) -> match t.desc with A.Attribute ({ desc = A.Name c; _ }, _) -> c = "cls" || Hashtbl.mem classes c | _ -> false) ts ->
        Diag.error s.sloc "a descriptor that a class is given after its class statement is not supported yet: write it in the class's body"
      | A.Assign ([ ({ desc = A.Attribute ({ desc = A.Name c; _ }, x); _ } as t) ], ({ desc = A.Name n; _ } | { desc = A.Call ({ desc = A.Name n; _ }, _, _); _ } | { desc = A.Subscript ({ desc = A.Name n; _ }, _); _ }))
        when Hashtbl.mem classes c && (Hashtbl.mem params_or_values n || Hashtbl.mem functions n || (Hashtbl.mem defined n && match s.s with A.Assign (_, { desc = A.Subscript _; _ }) -> true | _ -> false)) && not (String.starts_with ~prefix:"_snk_" x) ->
        let at = { t.loc with col = t.loc.end_col + 1 } in
        [ s; { s with s = A.Expr (call at "checked" [ { t with loc = at }; A.mk (A.Constant (A.Str x)) at ]) } ]
      (* cls.x = f() is cls.x = given(f(), "x") *)
      | A.Assign ([ ({ desc = A.Attribute (o, x); _ } as t) ], v) when of_a_class o && not (told v) ->
        [ { s with s = A.Assign ([ t ], call { v.loc with col = v.loc.end_col + 1 } "given" [ v; A.mk (A.Constant (A.Str x)) v.loc ]) } ]
      | A.ClassDef c -> class_ s { c with cbody = List.concat_map stmt c.cbody }
      | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with body = List.concat_map stmt f.body } } ]
      | _ -> [ W.map_blocks (List.concat_map stmt) s ] in
    let rec scan (s : A.stmt) =
      (match s.s with
       | A.ClassDef c -> Hashtbl.replace classes c.cname s.sloc; List.iter scan c.cbody
       | A.FunctionDef f -> List.iter scan f.body
       | A.Assign ([ { desc = A.Attribute ({ desc = A.Name c; _ }, x); _ } ], { desc = A.Call (f, _, _); _ }) when has f <> [] -> Hashtbl.add later c (x, has f)
       | A.Assign ([ { desc = A.Attribute ({ desc = A.Name c; _ }, x); _ } ], { desc = A.Attribute ({ desc = A.Name k; _ }, y); _ }) when c = k && in_function c && List.mem_assoc y (Hashtbl.find_all later c) ->
         Hashtbl.add later c (x, List.assoc y (Hashtbl.find_all later c))
       | _ -> ());
      List.iter (List.iter scan) (W.blocks s) in
    List.iter scan m.body;
    let body = List.concat_map stmt m.body in
    let expr (e : A.expr) = match e.desc with
      (* setattr(o, n, v) is setattr(o, n, given_store(o, v, n)), o and n read twice where that does nothing *)
      | A.Call (({ desc = A.Name "setattr"; _ } as f), [ o; n; v ], []) when not (Hashtbl.mem defined "setattr") && quiet o && quiet n && not (told v) ->
        let at = { e.loc with A.col = e.loc.end_col + 1 } in
        let again (e : A.expr) = { e with A.loc = at } in
        { e with desc = A.Call (f, [ o; n; call at "given_store" [ again o; v; again n ] ], []) }
      (* ... and of another o or n it is setattr(t := o, u := n, given_store(t, v, u)) *)
      | A.Call (({ desc = A.Name "setattr"; _ } as f), [ o; n; v ], []) when not (Hashtbl.mem defined "setattr") && not (told v)
          && not (List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) [ o; n; v ]) ->
        let at = { e.loc with A.col = e.loc.end_col + 1 } in
        let once what (x : A.expr) =
          if quiet x then (x, { x with A.loc = at })
          else
            let t = A.Name (Printf.sprintf "_snk_%s_%d_%d" what e.loc.line e.loc.col) in
            (A.mk (A.NamedExpr (A.mk t x.loc, x)) x.loc, A.mk t at) in
        let o, o' = once "given_to" o and n, n' = once "given_as" n in
        { e with desc = A.Call (f, [ o; n; call at "given_store" [ o'; v; n' ] ], []) }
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
