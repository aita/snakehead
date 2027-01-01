(* SPDX-License-Identifier: MIT *)
(* What dynamic code asks of classes as objects, which stdlib/_dyn_classes.py answers:

       C.__mro__, C.mro(), C.__bases__, C.__base__, C.__subclasses__()      class_mro(C), ...
       x.__dict__, vars(x), where x may be a class                          any_dict(x)
       dir(x)                                                               any_dir(x)

   Where a module of the program asks one of the first, or dir() or a class's __dict__, each module says of its classes what is written
   there: after `class D(B, C): ...`

       noted(D, (B, C), {"f": "function", ...}, 3, ("x", ...))

   and after `D.x = 1` the new name: given(D, "x"). A module is made ready before what it imports is loaded, so the program is loaded
   again when a module asks and others are there already (Several_bases.found). Run while the bases are as the program wrote them. *)

module A = Ast
module W = Ast_walk

let own_module = "_dyn_classes"
let hidden n = "_snk_of_class_" ^ n

(* Whether a module of the program asks. Lifetime: one program *)
let asked = ref false
(* Whether the module is the prompt's, whose dir() and vars() the engine answers: a line has not all the classes of those before it *)
let at_prompt = ref false

let attributes = [ ("__mro__", "class_mro"); ("__bases__", "class_bases"); ("__base__", "class_base") ]
let methods = [ ("mro", "class_mro_list"); ("__subclasses__", "class_subclasses") ]

(* What gives a base's name, and no class of dynamic code: it is noted by its name *)
let no_values = [ ("abc", "ABC"); ("typing", "Generic"); ("typing", "Protocol"); ("typing", "NamedTuple"); ("typing", "TypedDict"); ("enum", "IntEnum"); ("enum", "StrEnum"); ("enum", "IntFlag");
                  ("collections", "namedtuple") ]

let module_ (m : A.module_) : A.module_ =
  let tops = W.assigned_names m.body in
  let imported = Hashtbl.create 8 and modules = Hashtbl.create 8 and defined = Hashtbl.create 8 in
  let rec find (s : A.stmt) =
    (match s.s with
     | A.ImportFrom (Some md, als, 0) -> List.iter (fun (a : A.alias) -> Hashtbl.replace imported (Option.value a.asname ~default:a.aname) (md, a.aname)) als
     | A.Import als -> List.iter (fun (a : A.alias) -> Hashtbl.replace modules (Option.value a.asname ~default:a.aname) a.aname) als
     | A.FunctionDef f -> Hashtbl.replace defined f.fname (); List.iter find f.body
     | A.ClassDef c -> Hashtbl.replace defined c.cname (); List.iter find c.cbody
     | _ -> ());
    List.iter (List.iter find) (W.blocks s) in
  List.iter find m.body;
  let free n = not (Hashtbl.mem tops n || Hashtbl.mem defined n || Hashtbl.mem imported n) in
  let classes = List.filter_map (fun (s : A.stmt) -> match s.s with A.ClassDef c -> Some c.cname | _ -> None) m.body in
  (* an expression that is a class by its form *)
  let of_class (e : A.expr) = match e.desc with
    | A.Name n -> n = "cls" || List.mem n classes
    | A.Attribute (_, "__class__") -> true
    | A.Call ({ desc = A.Name "type"; _ }, [ _ ], []) -> true
    | _ -> false in
  let asks = ref false and dicts = ref false in
  let read (e : A.expr) =
    (match e.desc with
     | A.Attribute (_, n) when List.mem_assoc n attributes -> asks := true
     | A.Call ({ desc = A.Attribute (_, n); _ }, [], []) when List.mem_assoc n methods && not (Hashtbl.mem defined n) -> asks := true
     | A.Attribute (x, "__dict__") when of_class x -> dicts := true
     | A.Call ({ desc = A.Name "vars"; _ }, [ x ], []) when free "vars" && of_class x -> dicts := true
     | A.Call ({ desc = A.Name "dir"; _ }, [ _ ], []) when free "dir" -> asks := true
     | _ -> ());
    e in
  List.iter (fun s -> ignore (Ctxmgr.map_stmt read s)) m.body;
  if (!asks || !dicts) && not !asked then begin asked := true; Several_bases.found := true end;
  (* (x.__dict__ there is vars(x)) *)
  let m = if not !at_prompt || Hashtbl.mem tops "vars" then m else
      let expr (e : A.expr) = match e.desc with
        | A.Attribute (x, "__dict__") when not (of_class x) -> { e with desc = A.Call (A.mk (A.Name "vars") e.loc, [ x ], []) } | _ -> e in
      { A.body = List.map (Ctxmgr.map_stmt expr) m.body } in
  if not !asked then m
  else begin
    let used = Hashtbl.create 8 in
    let call at f args = Hashtbl.replace used f (); A.mk (A.Call (A.mk (A.Name (hidden f)) at, args, [])) at in
    let here = !asks || !dicts in
    let ask (e : A.expr) = if not here then e else match e.desc with
        | A.Attribute (x, n) when List.mem_assoc n attributes -> call e.loc (List.assoc n attributes) [ x ]
        | A.Call ({ desc = A.Attribute (x, n); _ }, [], []) when List.mem_assoc n methods && not (Hashtbl.mem defined n) -> call e.loc (List.assoc n methods) [ x ]
        | A.Attribute (x, "__dict__") -> call e.loc "any_dict" [ x ]
        | A.Call ({ desc = A.Name "vars"; _ }, [ x ], []) when free "vars" && not !at_prompt -> call e.loc "any_dict" [ x ]
        | A.Call ({ desc = A.Name "dir"; _ }, [ x ], []) when free "dir" && not !at_prompt -> call e.loc "any_dir" [ x ]
        | _ -> e in
    let kind (f : A.funcdef) =
      let is n = List.exists (fun (d : A.expr) -> match d.desc with A.Name k | A.Attribute (_, k) -> k = n | _ -> false) f.decorators in
      if is "staticmethod" || f.fname = "__new__" then "static"
      else if is "classmethod" || List.mem f.fname [ "__init_subclass__"; "__class_getitem__" ] then "class"
      else if List.exists is [ "property"; "cached_property"; "setter"; "getter"; "deleter" ] then "property" else "function" in
    (* what the class's methods store in their first parameter *)
    let stored (c : A.classdef) =
      let out = Hashtbl.create 4 in
      let rec stmt self (s : A.stmt) =
        let rec target (t : A.expr) = match t.desc with
          | A.Attribute ({ desc = A.Name n; _ }, x) when n = self -> Hashtbl.replace out x ()
          | A.Tuple xs | A.List xs -> List.iter target xs
          | A.Starred x -> target x
          | _ -> () in
        (match s.s with
         | A.Assign (ts, _) -> List.iter target ts
         | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> target t
         | A.With (items, _) -> List.iter (fun (i : A.withitem) -> Option.iter target i.optional_vars) items
         | A.FunctionDef f -> List.iter (stmt self) f.body
         | _ -> ());
        List.iter (List.iter (stmt self)) (W.blocks s) in
      List.iter (fun (s : A.stmt) -> match s.s with
          | A.FunctionDef f -> (match f.fargs.posonlyargs @ f.fargs.args with a :: _ -> List.iter (stmt a.name) f.body | [] -> ())
          | _ -> ()) c.cbody;
      List.sort compare (Hashtbl.fold (fun n () l -> n :: l) out []) in
    let rec stmts (body : A.stmt list) = List.concat_map stmt body
    and stmt (s : A.stmt) : A.stmt list =
      let at = { s.sloc with A.line = s.sloc.end_line; col = s.sloc.end_col } in
      let mk k d = A.mk d { at with col = at.col + k } in
      let str k x = mk k (A.Constant (A.Str x)) in
      let note k f args = { A.s = A.Expr (call { at with col = at.col + k } f args); sloc = { at with col = at.col + k } } in
      let gives k (t : A.expr) = match t.desc with
        | A.Attribute (x, n) when of_class x && (match x.desc with A.Name _ -> true | A.Attribute ({ desc = A.Name _; _ }, _) -> true | A.Call (_, [ { desc = A.Name _; _ } ], _) -> true | _ -> false) ->
          Some (note k "given" [ x; str k n ])
        | _ -> None in
      match s.s with
      | A.ClassDef c ->
        let names = ref [] in
        let add n k = if not (List.mem_assoc n !names) then names := (n, k) :: !names in
        let slots = List.exists (fun (b : A.stmt) -> match b.s with A.Assign ([ { desc = A.Name "__slots__"; _ } ], _) -> true | _ -> false) c.cbody in
        let annotated = List.exists (fun (b : A.stmt) -> match b.s with A.AnnAssign _ -> true | _ -> false) c.cbody in
        add "__module__" "value"; add "__firstlineno__" "facts";
        (match c.cbody with { s = A.Expr { desc = A.Constant (A.Str doc); _ }; _ } :: _ -> add "__doc__" ("=" ^ Docs.cleaned doc) | _ -> ());
        List.iter (fun (b : A.stmt) -> match b.s with
            | A.FunctionDef f -> add f.fname (kind f)
            | A.ClassDef k -> add (Nested.own_name k.cname) "value"
            | A.Assign (ts, _) -> List.iter (fun t -> List.iter (fun n -> add n "value") (W.target_names t)) ts
            (* (a dataclass takes away what field() gave no value) *)
            | A.AnnAssign ({ desc = A.Name _; _ }, _, Some { desc = A.Call ({ desc = A.Name "field" | A.Attribute (_, "field"); _ }, [], kws); _ }, _)
              when c.cdecorators <> [] && not (List.exists (fun (k : A.keyword) -> k.arg = Some "default") kws) -> ()
            | A.AnnAssign ({ desc = A.Name n; _ }, _, Some _, _) -> add n "value"
            | A.AnnAssign _ -> ()
            | _ -> Hashtbl.iter (fun n _ -> add n "value") (W.assigned_names [ b ])) c.cbody;
        List.iter (fun k -> match Nested.outer k with Some o when o = c.cname -> add (Nested.own_name k) "value" | _ -> ()) classes;
        if annotated then add "__annotate_func__" "facts";
        add "__static_attributes__" "facts";
        List.iter (fun (b : A.stmt) -> match b.s with
            | A.Assign ([ { desc = A.Name "__slots__"; _ } ], v) ->
              List.iter (fun (x : A.expr) -> match x.desc with A.Constant (A.Str n) -> add n "slot" | _ -> ()) (match v.desc with A.Tuple xs | A.List xs -> xs | _ -> [ v ])
            | _ -> ()) c.cbody;
        if not slots then (if c.bases = [] then add "__dict__" "slot"; if c.bases = [] then add "__weakref__" "slot");
        add "__doc__" "none";
        let dataclass = List.find_opt (fun (d : A.expr) -> match (match d.desc with A.Call (f, _, _) -> f | _ -> d).desc with A.Name "dataclass" | A.Attribute (_, "dataclass") -> true | _ -> false) c.cdecorators in
        (match dataclass with
         | None -> ()
         | Some d ->
           let given = match d.desc with A.Call (_, _, kws) -> kws | _ -> [] in
           let on n default = match List.find_opt (fun (k : A.keyword) -> k.arg = Some n) given with Some { value = { desc = A.Constant (A.Bool b); _ }; _ } -> b | _ -> default in
           let more = [ ("__dataclass_params__", true); ("__annotations_cache__", true); ("__dataclass_fields__", true); ("__replace__", true); ("__hash__", on "eq" true); ("__init__", on "init" true);
                        ("__repr__", on "repr" true); ("__eq__", on "eq" true); ("__lt__", on "order" false); ("__le__", on "order" false); ("__gt__", on "order" false); ("__ge__", on "order" false);
                        ("__setattr__", on "frozen" false); ("__delattr__", on "frozen" false); ("__match_args__", on "match_args" true) ] in
           List.iter (fun (n, yes) -> if yes then add n "facts") more);
        let base (b : A.expr) =
          let b = match b.desc with A.Subscript (b, _) -> b | _ -> b in
          let named = match b.desc with
            | A.Name n -> Hashtbl.find_opt imported n
            | A.Attribute ({ desc = A.Name md; _ }, n) -> Option.map (fun md -> (md, n)) (Hashtbl.find_opt modules md)
            | A.Call ({ desc = A.Name n; _ }, _, _) -> (match Hashtbl.find_opt imported n with Some k -> Some k | None -> Some ("", n))
            | _ -> None in
          match named with
          | Some (md, n) when md = "" || List.mem (md, n) no_values -> A.mk (A.Constant (A.Str (if md = "" then n ^ "()" else md ^ "." ^ n))) b.loc
          | _ -> b in
        let bases = List.filter (fun (b : A.expr) -> b.desc <> A.Name "object") c.bases in
        let names = List.rev !names in
        [ { s with s = A.ClassDef { c with cbody = stmts c.cbody } };
          note 1 "noted" [ mk 2 (A.Name c.cname); mk 2 (A.Tuple (List.map base bases)); mk 3 (A.Dict (List.map (fun (n, _) -> Some (str 3 n)) names, List.map (fun (_, k) -> str 4 k) names));
                           mk 5 (A.Constant (A.Int (string_of_int s.sloc.line))); mk 5 (A.Tuple (List.map (str 6) (stored c))) ] ]
      | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with body = stmts f.body } } ]
      | A.Assign (ts, _) -> s :: List.filteri (fun i _ -> i < 50) (List.filter_map Fun.id (List.mapi (fun i t -> gives (i + 1) t) ts))
      | A.Expr { desc = A.Call ({ desc = A.Name "setattr"; _ }, [ ({ desc = A.Name _; _ } as x); ({ desc = A.Name _ | A.Constant _; _ } as n); _ ], []); _ } when free "setattr" -> [ s; note 1 "given" [ x; n ] ]
      | _ -> [ W.map_blocks stmts s ] in
    (* (a class inside a class has its statement noted by its own: Nested has them at the top) *)
    let body = List.map (Ctxmgr.map_stmt ask) (stmts m.body) in
    { A.body = Hashtbl.fold (fun f () body -> Implicit_import.add ~m:own_module ~as_:(hidden f) f body) used body }
  end
