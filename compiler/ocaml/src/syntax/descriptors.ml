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
   to be loaded again (Several_bases.found).

   Where the class itself is known (exact), the property's functions ask nothing when they run:

       __get__ and __set__:                      __get__ alone:
           return D._snk_descr_get(self, type(self)) if hasattr(self, "_snk_cached_x"): return self._snk_cached_x
                                                     return D._snk_descr_get(self, type(self))
           D._snk_descr_set(self, v)                 self._snk_cached_x = v      (_snk_cached_x: Any, a field where it may be one)

   D is P._snk_descr_x. Of a class of the module itself it is a variable of its own, a Typed (holder; Dynamic.class_attrs makes it), so
   that the call is one of typed code. That may be, as neither P.x nor a method of the descriptor's class can be given another value later: it is an error, when compiled or
   when it runs. *)

module A = Ast
module W = Ast_walk

let own_module = "_dyn_descriptors"
let hidden n = "_snk_of_descr_" ^ n
let held_prefix = "_snk_descr_"
let held n = held_prefix ^ n
let holder_prefix = "_snk_descr_of_"
let no_frame = "<descriptor>"   (* what the property's functions are called where a traceback would show them, which it does not (Decl.hidden_frame) *)
let cached_prefix = "_snk_cached_"   (* what an object has of its own by the name *)
let written n = let k = String.length held_prefix in String.sub n k (String.length n - k)

let methods = [ ("__get__", "_snk_descr_get"); ("__set__", "_snk_descr_set"); ("__delete__", "_snk_descr_delete"); ("__set_name__", "_snk_descr_name") ]

(* The classes with one of [methods], theirs or a base's, each with those; of several by one name, those of all. Lifetime: one program *)
let known : (string, string list) Hashtbl.t = Hashtbl.create 8

(* What a module (the last part of its name) has by a name: its classes, each with the line, its bases by their names ("" for one that is no name), its own
   methods of [methods], and whether those are all it may have; and what it imports from others. Lifetime: one program *)
type made = { line : int; bases : string list; own : string list; sure : bool }
let classes_of : (string * string, made) Hashtbl.t = Hashtbl.create 32
let imports_of : (string * string, string * string) Hashtbl.t = Hashtbl.create 32
(* ... the modules themselves by their files: two with one last part are not told apart *)
let files : (string, string) Hashtbl.t = Hashtbl.create 16
(* The descriptors that a variable holds: the class and the attribute, and the variable, with the descriptor's class *)
let holders : (string * string, string * string) Hashtbl.t = Hashtbl.create 16

(* Whether the program asks an object for all its attributes, whose order a field does not have (Semantic.Late_fields.asked_whole;
   o.__dict__[k], k in o.__dict__ and o.__dict__.get(k) ask for one), and the attributes that it deletes ("": any), which no field
   can be. Else the value that an object has of its own by a descriptor's name is a field of its class. Lifetime: one program *)
let shown = ref false
let deleted : (string, unit) Hashtbl.t = Hashtbl.create 4
let forget () = shown := false; Hashtbl.reset deleted; Hashtbl.reset holders; Hashtbl.reset known; Hashtbl.reset classes_of; Hashtbl.reset imports_of; Hashtbl.reset files

let last_part m = match String.rindex_opt m '.' with Some i -> String.sub m (i + 1) (String.length m - i - 1) | None -> m
let stem file =
  let stem p = Filename.remove_extension (Filename.basename p) in
  if stem file = "__init__" then Filename.basename (Filename.dirname file) else stem file

(* The methods that an object made by a call of the class [n] of the module [md] has, where that is sure: the name is one class's, which
   nothing makes another (a decorator, a metaclass, a __new__, another binding), and so are those above it *)
let rec exact ?(depth = 0) md n : string list option =
  if depth > 20 || List.length (Hashtbl.find_all files md) > 1 then None
  else match Hashtbl.find_all classes_of (md, n), Hashtbl.find_all imports_of (md, n) with
    | [ c ], [] when c.sure ->
      List.fold_left (fun acc b -> Option.bind acc (fun ks ->
          let above = match b with
            | ("object" | "ABC") as o when Hashtbl.find_all classes_of (md, o) = [] && ((o = "object" && Hashtbl.find_all imports_of (md, o) = []) || Hashtbl.find_all imports_of (md, o) = [ ("abc", o) ]) -> Some []
            | "" -> None
            | b -> exact ~depth:(depth + 1) md b in
          Option.map (fun more -> List.sort_uniq compare (ks @ more)) above)) (Some c.own) c.bases
    | [], [ (m, k) ] -> exact ~depth:(depth + 1) m k
    | _ -> None

(* Whether the class [n] of the module [md] is one of the program's with no other base but one such class: its objects may have fields *)
let rec plain ?(depth = 0) md n =
  depth <= 20 && match Hashtbl.find_all classes_of (md, n), Hashtbl.find_all imports_of (md, n) with
  | [ { bases = []; _ } ], [] -> true
  | [ { bases = [ b ]; _ } ], [] -> (b = "object" && Hashtbl.find_all classes_of (md, b) = []) || (b <> "" && plain ~depth:(depth + 1) md b)
  | [], [ (m, k) ] -> List.length (Hashtbl.find_all files m) <= 1 && plain ~depth:(depth + 1) m k
  | _ -> false

(* What the module that is read asks of whole objects, and what it deletes *)
let note_asked (m : A.module_) =
  let dicts = ref 0 and single = ref 0 and all = ref false in
  let gone n = if not (Hashtbl.mem deleted n) then begin Hashtbl.replace deleted n (); if Hashtbl.length known > 0 then Several_bases.found := true end in
  let is_dict (e : A.expr) = match e.desc with A.Attribute (_, "__dict__") -> true | _ -> false in
  let expr (e : A.expr) =
    (match e.desc with
     | A.Attribute (o, ("get" | "setdefault")) when is_dict o -> incr single
     | A.Attribute (_, "__dict__") -> incr dicts
     | A.Subscript (o, _) when is_dict o -> incr single
     | A.Compare (_, [ (A.In | A.NotIn) ], [ o ]) when is_dict o -> incr single
     | A.Name ("vars" | "__dict__") | A.Constant (A.Str "__dict__") -> all := true
     | A.Name "delattr" | A.Attribute (_, "__delattr__") -> gone ""
     | _ -> ()); e in
  let rec stmt (s : A.stmt) =
    (match s.s with A.Delete ts -> List.iter (fun (t : A.expr) -> match t.desc with A.Attribute (_, n) -> gone n | _ -> ()) ts | _ -> ());
    (match s.s with A.FunctionDef f -> List.iter stmt f.body | A.ClassDef c -> List.iter stmt c.cbody | _ -> ());
    List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt m.body;
  List.iter (fun s -> ignore (Ctxmgr.map_stmt expr s)) m.body;
  if (!all || !dicts > !single) && not !shown then begin shown := true; if Hashtbl.length known > 0 then Several_bases.found := true end

(* What [exact] asks, of the module that is read *)
let note_module (m : A.module_) =
  let md = stem !Diag.file in
  let add t k v = if not (List.mem v (Hashtbl.find_all t k)) then begin Hashtbl.add t k v; if Hashtbl.length known > 0 then Several_bases.found := true end in
  add files md !Diag.file;
  (* (a name that a function or a class's body binds may be read there: it is the class's nowhere) *)
  let bound = Hashtbl.copy (W.assigned_names m.body) in
  let rec inner (s : A.stmt) = match s.s with
    | A.FunctionDef f ->
      let p = f.fargs in
      List.iter (fun (a : A.arg) -> Hashtbl.replace bound a.name ()) (p.posonlyargs @ p.args @ p.kwonlyargs @ Option.to_list p.vararg @ Option.to_list p.kwarg);
      Hashtbl.iter (Hashtbl.replace bound) (W.assigned_names f.body);
      List.iter inner f.body
    | A.ClassDef c ->
      Hashtbl.iter (Hashtbl.replace bound) (W.assigned_names c.cbody);
      List.iter (fun (b : A.stmt) -> Option.iter (fun n -> Hashtbl.replace bound n ()) (W.def_name b)) c.cbody;
      List.iter inner c.cbody
    | _ -> List.iter (List.iter inner) (W.blocks s) in
  List.iter inner m.body;
  List.iter (fun (s : A.stmt) -> Option.iter (fun n -> match s.s with A.FunctionDef _ -> Hashtbl.replace bound n () | _ -> ()) (W.def_name s)) m.body;
  let class_ (s : A.stmt) (c : A.classdef) ~top =
    let own = List.filter_map (fun (b : A.stmt) -> match b.s with A.FunctionDef { decorators = []; fname; _ } when List.mem_assoc fname methods -> Some fname | _ -> None) c.cbody in
    let plain (b : A.stmt) = match b.s with
      | A.FunctionDef { decorators = []; fname; _ } -> fname <> "__new__" && not (String.starts_with ~prefix:"__getattr" fname)
      | A.FunctionDef { fname; _ } -> not (List.mem_assoc fname methods || fname = "__new__")
      | A.Assign _ | A.AnnAssign _ -> not (Hashtbl.fold (fun n () any -> any || List.mem_assoc n methods || n = "__new__") (W.assigned_names [ b ]) false)
      | A.Expr _ | A.Pass -> true
      | _ -> false in
    let sure = top && c.cdecorators = [] && c.keywords = [] && List.for_all plain c.cbody && not (Hashtbl.mem bound c.cname)
               && List.length own = List.length (List.sort_uniq compare own) in
    { line = s.sloc.line; bases = List.map (fun (b : A.expr) -> match b.desc with A.Name n -> n | _ -> "") c.bases; own; sure } in
  let rec walk ~top (s : A.stmt) =
    (match s.s with
     | A.ClassDef c ->
       (* (the prompt's second class on a line takes the first one's place) *)
       let k = (md, c.cname) and made = class_ s c ~top in
       let others = List.filter (fun (o : made) -> o.line <> made.line) (Hashtbl.find_all classes_of k) in
       if not (List.mem made (Hashtbl.find_all classes_of k)) then begin
         while Hashtbl.mem classes_of k do Hashtbl.remove classes_of k done;
         List.iter (Hashtbl.add classes_of k) others;
         add classes_of k made
       end; List.iter (walk ~top:false) c.cbody
     | A.FunctionDef f -> List.iter (walk ~top:false) f.body
     | A.ImportFrom (from, als, _) ->
       (* (`from . import fields`: a module, which has no such class) *)
       List.iter (fun (a : A.alias) ->
           let n = Option.value a.asname ~default:a.aname in
           add imports_of (md, n) (Option.fold ~none:"" ~some:last_part from, a.aname);
           if Hashtbl.mem bound n then add imports_of (md, n) ("", "")) als
     | A.Import als -> List.iter (fun (a : A.alias) -> let n = Option.value a.asname ~default:a.aname in add imports_of (md, n) ("", "")) als
     | _ -> ());
    List.iter (List.iter (walk ~top:false)) (W.blocks s) in
  List.iter (walk ~top:true) m.body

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

(* (the overloads of __get__ and __set__ say types alone) *)
let without_overloads (m : A.module_) : A.module_ =
  let overload (d : A.expr) = match d.desc with A.Name "overload" | A.Attribute ({ desc = A.Name _; _ }, "overload") -> true | _ -> false in
  let rec stmt (s : A.stmt) : A.stmt = match s.s with
    | A.ClassDef c ->
      let form (b : A.stmt) = match b.s with A.FunctionDef f -> List.mem_assoc f.fname methods && List.exists overload f.decorators | _ -> false in
      if List.exists form c.cbody then { s with s = A.ClassDef { c with cbody = List.map stmt (List.filter (fun b -> not (form b)) c.cbody) } }
      else { s with s = A.ClassDef { c with cbody = List.map stmt c.cbody } }
    | _ -> s in
  { A.body = List.map stmt m.body }

let module_ (m : A.module_) : A.module_ =
  let m = without_overloads m in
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
    | A.Attribute ({ desc = A.Name _; _ }, n) -> Some n
    | _ -> None in
  (* ... those that an object made by a call of it has, where that is sure (at the prompt the name may be another class's later, and the
     statements before are compiled again with it) *)
  let surely (e : A.expr) = match e.desc with A.Name n when not !Class_facts.at_prompt -> exact (stem !Diag.file) n | _ -> None in
  let has (e : A.expr) = Option.value (Option.bind (name_of e) (Hashtbl.find_opt known)) ~default:[] in
  let rec note (s : A.stmt) =
    (match s.s with
     | A.ClassDef c ->
       List.iter note c.cbody;
       List.iter (fun (b : A.stmt) -> match b.s with A.FunctionDef f when f.fname = "__set_name__" -> note_stored f | _ -> ()) c.cbody;
       let own = List.filter_map (fun (b : A.stmt) -> match b.s with A.FunctionDef f when List.mem_assoc f.fname methods -> Some f.fname | _ -> None) c.cbody in
       let all = List.sort_uniq compare (own @ List.concat_map has c.bases) in
       (* (of two classes by one name both's: a class may seem to have more than it has, which is asked when it runs) *)
       let all = List.sort_uniq compare (all @ Option.value (Hashtbl.find_opt known c.cname) ~default:[]) in
       if all <> [] && Hashtbl.find_opt known c.cname <> Some all then begin Hashtbl.replace known c.cname all; Several_bases.found := true end
     | A.FunctionDef f -> List.iter note f.body
     | _ -> ());
    List.iter (List.iter note) (W.blocks s) in
  List.iter note m.body;
  note_module m; note_asked m;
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
      let accessors (at : A.loc) sure x =
        incr k;
        let at0 = { at with A.line = at.end_line } in
        let at j = { at with A.col = at.end_col + (20 * !k) + j; line = at.end_line } in
        let e j d = A.mk d (at j) in
        let self = e 2 (A.Name "self") and d = e 4 (match Hashtbl.find_opt holders (c.cname, x) with
            | Some (v, _) when sure <> None -> A.Name v
            | _ -> A.Attribute (e 4 (A.Name c.cname), held x)) and n = e 3 (A.Constant (A.Str x)) in
        let def j decorator params made returned =
          let arg p = { A.name = p; annotation = None; aloc = at (j + 1) } in
          { A.sloc = at j; s = A.FunctionDef { A.fname = x; decorators = [ decorator ]; returns = None; type_params = []; is_async = false;
              fargs = { posonlyargs = []; args = List.map arg params; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] };
              body = [ { A.sloc = at (j + 1); s = (if returned then A.Return (Some made) else A.Expr made) } ] } } in
        let of_ j w = e j (A.Attribute (e j (A.Name x), w)) in
        (* (Context.Hidden.builtin: whatever the program means by the name) *)
        let built_in j f args = e j (A.Call (e j (A.Name ("$builtin_" ^ f)), args, [])) in
        let asks k = match sure with Some ks -> List.mem k ks | None -> false in
        let data = asks "__set__" || asks "__delete__" in
        let of_d j m args = e j (A.Call (e j (A.Attribute (d, List.assoc m methods)), args, [])) in
        let cached_name j = e j (A.Name (cached_prefix ^ x)) in
        let cached j = e j (A.Attribute (self, cached_prefix ^ x)) in
        let get = if asks "__get__" then of_d 2 "__get__" [ self; built_in 2 "type" [ self ] ] else call (at 1) "read" [ self; n; d ] in
        let getter = def 1 (e 1 (A.Name "property")) [ "self" ] get true in
        let getter = match getter.s with
          | A.FunctionDef f when asks "__get__" && not data ->
            let own = { A.sloc = at 2; s = A.If (built_in 2 "hasattr" [ self; e 3 (A.Constant (A.Str (cached_prefix ^ x))) ],
                                                  [ { A.sloc = at 3; s = A.Return (Some (cached 3)) } ], []) } in
            { getter with s = A.FunctionDef { f with body = own :: f.body } }
          | _ -> getter in
        let value = e 7 (A.Name "value") in
        let setter = def 6 (of_ 6 "setter") [ "self"; "value" ]
            (if asks "__set__" then of_d 7 "__set__" [ self; value ] else call (at 6) "write" [ self; n; d; value ]) false in
        let setter = match setter.s with
          | A.FunctionDef f when sure <> None && not data -> { setter with s = A.FunctionDef { f with body = [ { A.sloc = at 7; s = A.Assign ([ cached 7 ], value) } ] } }
          | _ -> setter in
        if sure <> None then List.iter (fun n -> Ctxmgr.name_source n at0.line no_frame) [ x; "$set_" ^ x; "_snk_del_" ^ x ];
        (* (Any: Dynamic.module_ imports it) *)
        let field = { A.sloc = at 0; s = A.AnnAssign (cached_name 0, A.mk (A.Name "Any") (at 0), None, true) } in
        let is_field = sure <> None && not data && asks "__get__" && not !shown && not (Hashtbl.mem deleted x || Hashtbl.mem deleted "")
                       && List.memq s m.body && plain (stem !Diag.file) c.cname
                       && Hashtbl.find_all classes_of (stem !Diag.file, "Any") = [] && List.for_all (( = ) ("typing", "Any")) (Hashtbl.find_all imports_of (stem !Diag.file, "Any")) in
        (if is_field then [ field ] else []) @
        [ getter; setter;
          def 11 (of_ 11 "deleter") [ "self" ] (call (at 11) "delete" [ self; n; d ]) false ] in
      let set_name (at : A.loc) x var =
        let at = { s.sloc with line = s.sloc.end_line; col = s.sloc.end_col + 60 + List.length !after; end_col = at.end_col } in
        let e d = A.mk d at in
        let of_c n = e (A.Attribute (e (A.Name c.cname), n)) in
        after := { A.sloc = at; s = A.Expr (call at "set_name" [ of_c var; e (A.Name c.cname); e (A.Constant (A.Str x)) ]) } :: !after in
      let made (b : A.stmt) x (f : A.expr) hide =
        let ks = has f and sure = surely f in
        if is_descriptor ks then begin
          Hashtbl.remove holders (c.cname, x);
          (match f.desc with
           | A.Name k when sure <> None && List.memq s m.body ->
             Hashtbl.replace holders (c.cname, x) (Printf.sprintf "%s%s_%s" holder_prefix c.cname x, k)
           | _ -> ());
          if c.cdecorators <> [] then Diag.error b.sloc "a descriptor (%s) in a class under a decorator is not supported yet" x;
          if count x > 1 then Diag.error b.sloc "%s, a descriptor, given another value in the class's body is not supported yet" x;
          mine := x :: !mine;
          if List.mem "__set_name__" ks then set_name b.sloc x (held x);
          hide (held x) :: accessors b.sloc sure x
        end
        else begin
          if List.mem "__set_name__" ks then set_name b.sloc x x;
          [ b ]
        end in
      let cbody = List.concat_map (fun (b : A.stmt) -> match b.s with
          | A.Assign ([ ({ desc = A.Name x; _ } as t) ], ({ desc = A.Call (f, _, _); _ })) when has f <> [] ->
            made b x f (fun h -> match b.s with A.Assign (_, v) -> { b with s = A.Assign ([ { t with desc = A.Name h } ], v) } | _ -> b)
          | A.AnnAssign (({ desc = A.Name x; _ } as t), _, Some ({ desc = A.Call (f, _, _); _ } as v), _) when has f <> [] ->
            made b x f (fun h -> { b with s = A.Assign ([ { t with desc = A.Name h } ], v) })
          | A.FunctionDef ({ decorators = d :: _; _ } as f) when has d <> [] && is_descriptor (has d) ->
            made b f.fname d (fun h -> Hashtbl.replace Diag.shown_names h f.fname; { b with s = A.FunctionDef { f with fname = h } })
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
          accessors s.sloc None x) given in
      let above = List.concat_map (fun (b : A.expr) -> match b.desc with A.Name n -> Option.value (Hashtbl.find_opt owners n) ~default:[] | _ -> []) c.bases in
      (* (a base's that the class's body gives another value is no descriptor there) *)
      Hashtbl.replace owners c.cname (!mine @ List.filter (fun x -> count x = 0) above);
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
