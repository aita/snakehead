(* SPDX-License-Identifier: MIT *)
(* Dynamic code (Dynamic): the attributes of classes that are stored as the program runs, and the default values of
   parameters. *)

open Syntax
module A = Ast
open Dynamic_locals
open Dynamic_fields
open Dynamic_enums
open Dynamic_classes

(* field(default_factory=lambda: e) in a class of dynamic code: a function of the module before the class, which a call of the class
   that is known as it runs, T( **d), calls too *)
let named_factories (body : A.stmt list) =
  (* (a list, a dict or a set written out is one of the field's items, not of those that it has) *)
  let of_field (hint : A.expr) (e : A.expr) = match e.desc, (match hint.desc with A.Subscript (b, _) -> b | _ -> hint).desc with
    | (A.List _ | A.ListComp _), A.Name "list" | (A.Dict _ | A.DictComp _), A.Name "dict" | (A.Set _ | A.SetComp _), A.Name "set" -> Some hint
    (* (what a field of any value is given is an Any at once, as a class's table can write it: Dyn_tables) *)
    | _, A.Name ("object" | "Any") -> Some (any_ann e.loc)
    | _ -> None in
  List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.ClassDef c ->
        let made = ref [] in
        let factory n hint (k : A.keyword) = match k.arg, k.value.desc with
          | Some "default_factory", A.Lambda ({ posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kwarg = None; _ } as fargs, e) ->
            let fname = Printf.sprintf "_snk_factory_%s_%s" (word c.cname) n in
            let col = s.sloc.col + 2 + List.length !made in
            let at = { s.sloc with A.col; end_line = s.sloc.line; end_col = col } in   (* (before the class for who asks by line; what is in the class is not in it) *)
            made := { A.sloc = at; s = A.FunctionDef { A.fname; fargs; body = [ { A.sloc = e.loc; s = A.Return (Some e) } ]; decorators = []; returns = of_field hint e;
                                                                type_params = []; is_async = false } } :: !made;
            Ctxmgr.name_source fname at.line "<lambda>";
            { k with value = { k.value with desc = A.Name fname } }
          | _ -> k in
        let cbody = List.map (fun (b : A.stmt) -> match b.s with
            | A.AnnAssign (({ desc = A.Name n; _ } as t), a, Some ({ desc = A.Call (f, args, kws); _ } as v), simple) ->
              { b with s = A.AnnAssign (t, a, Some { v with desc = A.Call (f, args, List.map (factory n a) kws) }, simple) }
            | _ -> b) c.cbody in
        List.rev !made @ [ { s with s = A.ClassDef { c with cbody } } ]
      | _ -> [ s ]) body

let class_attrs (body : A.stmt list) =
  let bound_before n (s : A.stmt) =
    let rec to_s = function x :: rest when x != s -> x :: to_s rest | _ -> [] in
    let rec binds (x : A.stmt) =
      Ast_walk.def_name x = Some n
      || (match x.s with
          | A.FunctionDef _ | A.ClassDef _ -> false
          | A.Import names | A.ImportFrom (_, names, _) ->
            List.exists (fun (a : A.alias) -> a.aname = "*" || Option.value a.asname ~default:a.aname = n) names
          | _ -> List.exists (List.exists binds) (Ast_walk.blocks x)) in
    List.exists binds (to_s body) in
  (* the classes defined inside [c] (Syntax.Nested), each an attribute too: k.B of any k *)
  let inner (l : A.loc) (c : A.classdef) =
    let l = { l with line = l.end_line; col = l.end_col } in   (* (after the class: its place is no other statement's) *)
    List.filter_map (fun (s : A.stmt) -> match s.s with
        | A.ClassDef k when Syntax.Nested.outer k.cname = Some c.cname ->
          Some { A.s = A.Assign ([ A.mk (A.Name (class_attr_global c.cname (Syntax.Nested.own_name k.cname))) l ], A.mk (A.Name k.cname) l); sloc = l }
        | _ -> None) body in
  List.concat_map (fun (s : A.stmt) ->
      match s.s with
      | A.ClassDef c when not (is_enum c) ->
        (fun stmts -> stmts @ inner s.sloc c) @@
        let file = !Syntax.Diag.file in
        Hashtbl.filter_map_inplace (fun (f, k, _) loc -> if f = file && k = c.cname then None else Some loc) attr_places;
        Hashtbl.filter_map_inplace (fun (f, k, _) v -> if f = file && k = c.cname then None else Some v) attr_values;
        let attrs, rest = List.partition_map (fun (b : A.stmt) ->
            match b.s with
            (* (looked up as a method it would not be found, and the operation go on without it) *)
            | A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Constant A.None_; _ })
              when String.length n > 4 && String.starts_with ~prefix:"__" n && String.ends_with ~suffix:"__" n && n <> "__doc__" ->
              Syntax.Diag.error b.sloc "%s = None in a class (the operation taken away) is not supported yet" n
            | A.Assign ([ { desc = A.Name n; _ } ], v) -> Left (n, v, b.sloc)
            | A.AnnAssign ({ desc = A.Name n; _ }, _, Some v, _) when Hashtbl.mem Class_consts.stored_hinted (c.cname, n) && c.cdecorators = [] && Syntax.Nested.kind c = None ->
              Left (n, v, b.sloc)
            | _ -> Right b) c.cbody in
        let rest = match rest with   (* (a docstring stays the body's first statement) *)
          | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as doc) :: rest -> doc :: slots_of c @ rest
          | rest -> slots_of c @ rest in
        let late = List.map (fun n -> (n, A.mk (A.Name unbound_name) s.sloc, { s.sloc with A.line = s.sloc.end_line; col = s.sloc.end_col })) (given_names c.cname) in
        let attrs = attrs @ late in
        List.iter (fun (n, _, (at : A.loc)) ->
            List.iter (fun (b : A.stmt) -> match b.s with
                | A.FunctionDef f when f.fname = n && compare (b.sloc.line, b.sloc.col) (at.line, at.col) < 0 ->
                  Syntax.Diag.error at "%s, a method of the class, given another value in its body is not supported yet" n
                | _ -> ()) rest) attrs;
        if attrs = [] then [ s ]
        else
          let made = List.filter_map (fun (n, _, loc) -> special_def loc n) attrs in
          let rest = rest @ made in
          let cbody = if rest = [] then [ { A.s = A.Pass; sloc = s.sloc } ] else rest in
          (* a value may read the attributes before it (b = a) *)
          let seen = ref [] in
          (* the class's own name in a value (outside a function in it, which runs later) *)
          let rec own (e : A.expr) = match e.desc with
            | A.Lambda _ | A.GeneratorExp _ -> false
            | A.Name x -> x = c.cname && not (List.mem x !seen)
            | _ -> List.exists own (Ast_walk.children e) in
          let attrs = List.map (fun (n, v, sloc) ->
              if own v && not (bound_before c.cname s) then
                Syntax.Diag.error sloc "%s is bound only when its class statement ends: CPython raises NameError here (set %s.%s after the class)" c.cname c.cname n;
              let own = class_scope v in
              let v = Ctxmgr.map_expr (fun (e : A.expr) -> match e.desc with
                  | A.Name x when List.mem x !seen && List.mem e.loc own -> { e with desc = A.Name (class_attr_global c.cname x) }
                  | _ -> e) v in
              seen := n :: !seen;
              Hashtbl.replace attr_places (file, c.cname, n) sloc;
              Hashtbl.replace attr_values (file, c.cname, n) v;
              (n, v, sloc)) attrs in
          let set n v sloc =
            let var = A.mk (A.Name (class_attr_global c.cname n)) sloc in
            { A.s = (if is_given n then A.AnnAssign (var, any_ann sloc, Some v, true) else A.Assign ([ var ], v)); sloc } in
          { s with s = A.ClassDef { c with cbody } }
          :: List.concat_map (fun (n, v, sloc) ->
              set n v sloc
              :: (if special_def sloc n = None then [] else [ set (special_attr n) (A.mk (A.Name (class_attr_global c.cname n)) sloc) sloc ])) attrs
      | _ -> [ s ]) body

(* The names of attributes that dynamic code of the program stores: o.m = v of any o, m = v in a class, setattr(o, "m", v). A
   method of such a name is not known by its object's class alone: a call or a read of it goes by CPython's whole look-up
   (Check_attributes.stored_over), and one of any other name goes to the method itself. [any_stored]: a name made as the program runs is
   stored, which may be any. Lifetime: a build. *)
let stored : (string, unit) Hashtbl.t = Hashtbl.create 64
let any_stored = ref false
let any_own_stored = ref false
(* Whether such a store may give the name [n] to an object of the class, of any class where none is said; the flow of types tells, where it
   knows the program (Flow.stores_so) *)
let stores_so : (?cname:string -> string -> bool) ref = ref (fun ?cname:_ _ -> true)
let may_store ?cname n = (!any_stored || !any_own_stored) && !stores_so ?cname n
(* (at the prompt a later chunk may store any; a standard module's own code calls its own methods all the same) *)
(* (nor the generator that Syntax.Ctxmgr makes of a @contextmanager method: CPython has no attribute of its name) *)
let is_stored n =
  not (String.starts_with ~prefix:"_contextmanager_" n)
  && (may_store n || (!late_names && not (Stdmods.in_std_module ())) || Hashtbl.mem stored n)
(* ... in a class body: what may hide a property, which goes before an object's own attribute *)
let class_stored : (string, unit) Hashtbl.t = Hashtbl.create 64
let is_class_stored n = !late_names || Hashtbl.mem class_stored n || is_given n

(* Which objects a stored name is of. [own_values]: a class of dynamic code gives its objects the name, in its body or as a field
   (self.m = v); [any_own]: so, by a name made as the program runs (setattr(self, n, v)). [loose]: any object is given it (o.m = v).
   Classes go by their names as the modules write them (more than one may have a name): this is asked while a module is checked,
   before the classes of those that import it are declared. *)
let own_values : (string, string) Hashtbl.t = Hashtbl.create 64   (* the attribute, each class *)
let any_own : (string, unit) Hashtbl.t = Hashtbl.create 8         (* the classes *)
let loose : (string, unit) Hashtbl.t = Hashtbl.create 64          (* the attributes *)
let bases : (string, string) Hashtbl.t = Hashtbl.create 64        (* a class, each of its bases; an imported name, what it was *)

(* What the value of a member of [c] is, where the class's body says it *)
let enum_value (c : Hir.cls) : Hir.ty option =
  if not (is_enum_class c) || is_value_enum c || (!any_stored || !any_own_stored) && !stores_so ~cname:(Syntax.Nested.own_name c.cname) "_value_" || Hashtbl.mem loose "_value_" || Hashtbl.mem loose "value" then None
  else Option.map (function `Int -> Hir.TInt | `Float -> TFloat | `Str -> TStr)
      (Option.bind (Hashtbl.find_opt Hir.mod_files c.cmod) (fun file -> Hashtbl.find_opt enum_values (file, c.cname)))

let dynamic_classes : (string, unit) Hashtbl.t = Hashtbl.create 64
let class_values : (string * string, unit) Hashtbl.t = Hashtbl.create 64   (* a class, a name its body assigns *)
(* The names of the program's properties: o.m(f()) of an Any runs the getter before f *)
let getters : (string, unit) Hashtbl.t = Hashtbl.create 64
let note_bases ~dynamic (body : A.stmt list) =
  let rec stmt (s : A.stmt) = match s.s with
    | A.ClassDef c ->
      let own = Syntax.Nested.own_name c.cname in
      if dynamic then Hashtbl.replace dynamic_classes own ();
      let rec base (b : A.expr) = match b.desc with
        | A.Name n | A.Attribute (_, n) -> Hashtbl.add bases own (Syntax.Nested.own_name n)
        | A.Subscript (b, _) -> base b
        | _ -> () in
      List.iter base c.bases;
      List.iter (fun (s : A.stmt) -> match s.s with
          | A.Assign (ts, _) -> List.iter (fun (t : A.expr) -> match t.desc with A.Name n -> Hashtbl.replace class_values (own, n) () | _ -> ()) ts
          | A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) -> Hashtbl.replace class_values (own, n) ()
          | _ -> ()) c.cbody;
      List.iter stmt c.cbody
    | A.FunctionDef f ->
      let getter (d : A.expr) = match d.desc with A.Name n | A.Attribute (_, n) -> String.ends_with ~suffix:"property" n | _ -> false in
      if List.exists getter f.decorators then Hashtbl.replace getters f.fname ();
      List.iter stmt f.body
    | A.ImportFrom (_, names, _) ->
      List.iter (fun (a : A.alias) -> Option.iter (fun n -> if n <> a.aname then Hashtbl.add bases n a.aname) a.asname) names
    | _ -> List.iter (List.iter stmt) (Ast_walk.blocks s) in
  List.iter stmt body

(* Whether the class [d] derives from the class [c] *)
let derives d c =
  let seen = Hashtbl.create 8 in
  let rec up d = List.exists (fun b -> b = c || (not (Hashtbl.mem seen b) && (Hashtbl.replace seen b (); up b))) (Hashtbl.find_all bases d) in
  up d

(* Whether the body of the class [cname], or of one above it, assigns [f] *)
let class_value cname f = Hashtbl.fold (fun (c, n) () found -> found || (n = f && (c = cname || derives cname c))) class_values false

(* Whether an object of the class [cname] may have a value of its own for [n], or one of a class below, over a method of the class. [first]: the
   class or one above it is dynamic code's, so that each of its objects takes attributes; else those of a class of dynamic code below
   it do. [known]: only what the program stores, not what a line of the prompt may store later. *)
let given ~first ~known cname n =
  let cname = Syntax.Nested.own_name cname in
  let of_class d = if first then d = cname || derives d cname || derives cname d else derives d cname in
  (!late_names && not known)
  || (Hashtbl.mem stored n && List.exists of_class (List.sort_uniq compare (Hashtbl.find_all own_values n)))
  || ((Hashtbl.mem loose n || !any_stored && !stores_so ~cname n) && (first || Hashtbl.fold (fun d () found -> found || derives d cname) dynamic_classes false))
  || (Hashtbl.fold (fun d () found -> found || of_class d) any_own false && !stores_so ~cname n)

(* The statements that store a name, the first two, by their places: a module is read again by each load of the program *)
let store_places : (string, string * A.loc option) Hashtbl.t = Hashtbl.create 64

(* The attributes that the program's typed modules give a value, which are read by another way: what a class's body binds, `o.x = v`; "*": any,
   by setattr(). Lifetime: one program *)
let typed_stores : (string, unit) Hashtbl.t = Hashtbl.create 16
let note_typed_stores (m : A.module_) =
  let store n = Hashtbl.replace typed_stores n () in
  let rec target (t : A.expr) = match t.desc with
    | A.Attribute (_, n) -> store n
    | A.Tuple ts | A.List ts -> List.iter target ts
    | A.Starred t -> target t
    | _ -> () in
  let expr (e : A.expr) = (match e.desc with A.Name "setattr" | A.Attribute (_, "__setattr__") -> store "*" | _ -> ()); e in
  let rec stmt ~in_class (s : A.stmt) =
    let bind (t : A.expr) = if in_class then List.iter store (Ast_walk.target_names t); target t in
    match s.s with
    | A.ClassDef c -> if in_class then store c.cname; List.iter (stmt ~in_class:true) c.cbody
    | A.FunctionDef f -> if in_class then store f.fname; List.iter (stmt ~in_class:false) f.body
    | _ ->
      (match s.s with
       | A.Assign (ts, _) -> List.iter bind ts
       | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> bind t
       | A.With (items, _) -> List.iter (fun (i : A.withitem) -> Option.iter bind i.optional_vars) items
       | _ -> ());
      List.iter (List.iter (stmt ~in_class)) (Ast_walk.blocks s) in
  List.iter (stmt ~in_class:false) m.body;
  List.iter (fun s -> ignore (Syntax.Ctxmgr.map_stmt expr s)) m.body

(* Whether one statement of the program alone stores the name [n], in the body of a class *)
let bound_once ~cls n =
  not (Hashtbl.mem typed_stores n || Hashtbl.mem typed_stores "*")
  && not (may_store ~cname:(Syntax.Nested.own_name cls) n || !late_names || Hashtbl.mem loose n)
  && Hashtbl.mem class_stored n && List.compare_length_with (Hashtbl.find_all store_places n) 1 = 0

(* argparse sets its results by computed names, on the object the caller gives it if one is given *)
let own_namespace = ref false
let computed_std = ref false
let gets_any = ref false         (* the program reads attributes by names that it computes *)
let imports_parser = ref false   (* ... and has argparse *)
let forget_stored () = List.iter Hashtbl.reset [ any_own; loose; dynamic_classes; getters ]; Hashtbl.reset bases; Hashtbl.reset class_values; Hashtbl.reset own_values; Hashtbl.reset store_places; Hashtbl.reset stored; Hashtbl.reset class_stored; any_stored := false; any_own_stored := false; own_namespace := false; computed_std := false; gets_any := false; imports_parser := false

(* Whether the module being read has the classes below the program's for those of loaded modules (Driver.Adapters): the attributes that an
   object of theirs is given are none that typed code asks for *)
let adapters = ref false
let note_stores ~std (body : A.stmt list) =
  let at = ref None in
  let store n =
    Hashtbl.replace stored n ();
    let places = Hashtbl.find_all store_places n in
    if List.compare_length_with places 2 < 0 && not (List.mem (!path, !at) places) then Hashtbl.add store_places n (!path, !at) in
  let computed () =
    if std then computed_std := true else any_stored := true;
    if !computed_std && !own_namespace then any_stored := true in
  let fills () = own_namespace := true; if !computed_std then any_stored := true in
  let parses n = List.mem n [ "parse_args"; "parse_known_args"; "parse_intermixed_args"; "parse_known_intermixed_args" ] in
  let own = ref None in      (* the class whose body or method is read *)
  let itself = ref false in  (* whether `self` is an object of it there *)
  let of_self (o : A.expr) = if o.desc = A.Name "self" && !itself then !own else None in
  let give c n = match c with Some c -> Hashtbl.add own_values n c | None -> Hashtbl.replace loose n () in
  (* vars(o) and o.__dict__, which write o's attributes: o. A standard module's are of its own objects *)
  let dict_of (e : A.expr) = match e.desc with
    | A.Attribute (o, "__dict__") | A.Call ({ desc = A.Name "vars"; _ }, [ o ], []) when not std -> Some o
    | A.Call ({ desc = A.Name "getattr"; _ }, o :: { desc = A.Constant (A.Str "__dict__"); _ } :: _, []) when not std -> Some o
    | _ -> None in
  let bound = lazy (bound_names body) in
  let has_json = lazy (Hashtbl.find_opt (Lazy.force bound) "json" = Some 1 && List.exists (fun (s : A.stmt) -> match s.s with
      | A.Import names -> List.exists (fun (a : A.alias) -> a.aname = "json" && (a.asname = None || a.asname = Some "json")) names
      | _ -> false) body) in
  (* vars(o)[name] = v; None: of any name *)
  let through o (name : A.expr option) =
    match Option.map (fun (e : A.expr) -> e.desc) name, of_self o with
    | Some (A.Constant (A.Str n)), c -> store n; give c n
    | _, Some c -> Hashtbl.replace any_own c (); any_own_stored := true
    | _, None -> any_stored := true in
  let rec target (t : A.expr) = match t.desc with
    | A.Attribute (o, n) -> store n; give (of_self o) n
    | A.Subscript (d, k) -> Option.iter (fun o -> through o (Some k)) (dict_of d)
    | A.Tuple ts | A.List ts -> List.iter target ts
    | A.Starred t -> target t
    | _ -> () in
  let rec expr (e : A.expr) = match e.desc with
    (* (what only reads the dict of an object, and what stores the names that it writes out) *)
    | A.Subscript (d, k) when dict_of d <> None -> read d; expr k
    | A.Call ({ desc = A.Attribute (d, ("items" | "keys" | "values" | "get" | "copy" | "__getitem__" | "__contains__" | "__len__" | "__iter__")); _ }, args, kws) when dict_of d <> None ->
      read d; List.iter expr args; List.iter (fun (k : A.keyword) -> expr k.value) kws
    | A.Call ({ desc = A.Attribute (d, ("__setitem__" | "setdefault")); _ }, ((name :: _) as args), []) when dict_of d <> None ->
      through (Option.get (dict_of d)) (Some name); read d; List.iter expr args
    | A.Call ({ desc = A.Attribute (d, "update"); _ }, args, kws) when dict_of d <> None ->
      let o = Option.get (dict_of d) in
      let known : A.expr option list = List.concat_map (fun (a : A.expr) -> match a.desc with
          | A.Dict (ks, _) -> ks
          | _ -> [ None ]) args
        @ List.map (fun (k : A.keyword) -> Option.map (fun n -> A.mk (A.Constant (A.Str n)) k.value.loc) k.arg) kws in
      List.iter (through o) known;
      read d; List.iter expr args; List.iter (fun (k : A.keyword) -> expr k.value) kws
    | A.Call ({ desc = A.Name ("len" | "sorted" | "list" | "dict" | "set" | "tuple" | "str" | "repr" | "bool" | "print" as n); _ }, args, kws) when not (Hashtbl.mem (Lazy.force bound) n) ->
      List.iter read args; List.iter (fun (k : A.keyword) -> read k.value) kws
    (* (json.dumps(vars(o)): it goes over the dict, which comes to no function of the program) *)
    | A.Call ({ desc = A.Attribute ({ desc = A.Name "json"; _ }, ("dumps" | "dump")); _ }, args, kws) when Lazy.force has_json ->
      List.iter read args; List.iter (fun (k : A.keyword) -> expr k.value) kws
    | A.Compare _ | A.FormattedValue _ | A.BinOp _ -> List.iter read (Ast_walk.children e)
    | A.Dict (ks, vs) -> List.iter (Option.iter expr) ks; List.iter2 (fun k v -> if k = None then read v else expr v) ks vs
    | A.Call (f, args, kws) when List.exists (fun (k : A.keyword) -> k.arg = None && dict_of k.value <> None) kws ->
      List.iter expr (f :: args); List.iter (fun (k : A.keyword) -> if k.arg = None then read k.value else expr k.value) kws
    | _ when dict_of e <> None -> through (Option.get (dict_of e)) None; read e
    | A.Name "vars" when not std -> any_stored := true   (* (a value, called elsewhere) *)
    | A.Call ({ desc = A.Name ("setattr" | "_snk_of_attributes_put" | "_snk_of_attributes_store"); _ }, o :: name :: rest, kws) | A.Call ({ desc = A.Attribute (_, "__setattr__"); _ }, ([ o; name; _ ] as rest), kws)
    | A.Call ({ desc = A.Attribute (o, ("__setattr__" | "_snk_set_attr")); _ }, name :: ([ _ ] as rest), kws) ->
      (match name.desc, of_self o with
       | A.Constant (A.Str n), c -> store n; give c n
       | _, Some c when not std -> Hashtbl.replace any_own c (); any_own_stored := true
       | _ -> computed ());
      List.iter expr (name :: rest); List.iter (fun (k : A.keyword) -> expr k.value) kws
    | A.Name "setattr" | A.Attribute (_, "__setattr__") -> computed ()   (* (a value, called elsewhere) *)
    | A.Call ({ desc = A.Attribute (_, ("parse_args" | "parse_known_args" | "parse_intermixed_args" | "parse_known_intermixed_args")); _ }, args, kws)
      when not std && List.length args + List.length kws > 1 ->
      fills ();
      List.iter expr (Ast_walk.children e)
    (* (or a parser's method as a value, by its name or by one that is computed) *)
    | A.Call ({ desc = A.Attribute (o, n); _ }, args, kws) when not std && parses n && not (List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args)
                                                                && List.for_all (fun (k : A.keyword) -> k.arg = Some "args") kws ->
      List.iter expr (o :: args); List.iter (fun (k : A.keyword) -> expr k.value) kws
    | A.Attribute (_, n) | A.Constant (A.Str n) when not std && parses n -> fills (); List.iter expr (Ast_walk.children e)
    | A.Call ({ desc = A.Name "getattr"; _ } as f, ((_ :: { desc = A.Constant _; _ } :: _) as args), kws) -> ignore f; List.iter expr args; List.iter (fun (k : A.keyword) -> expr k.value) kws
    | A.Name "getattr" when not std -> gets_any := true; if !imports_parser then fills ()
    | A.ListComp (_, cs) | A.SetComp (_, cs) | A.GeneratorExp (_, cs) | A.DictComp (_, _, cs) ->
      List.iter (fun (c : A.comprehension) -> target c.target) cs;
      List.iter (fun x -> if List.exists (fun (c : A.comprehension) -> c.iter == x) cs then read x else expr x) (Ast_walk.children e)
    | _ -> List.iter expr (Ast_walk.children e)
  (* ... of an object's dict, where it is only read *)
  and read (e : A.expr) = match dict_of e with Some o -> expr o | None -> expr e in
  let of_parser (s : A.stmt) = match s.s with
    | A.Import names -> List.exists (fun (a : A.alias) -> a.aname = "argparse") names
    | A.ImportFrom (Some "argparse", _, _) -> true
    | _ -> false in
  let rec stmt ~in_class (s : A.stmt) =
    at := Some s.sloc;
    let in_body ?(of_ = !own) n = store n; give of_ n; Hashtbl.replace class_stored n () in
    let bind (t : A.expr) = target t; if in_class then List.iter in_body (Ast_walk.target_names t) in
    (match s.s with
     | A.Import _ | A.ImportFrom _ when not std && of_parser s -> imports_parser := true; if !gets_any then fills ()
     | A.Assign (ts, _) -> List.iter bind ts
     | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> bind t
     | A.AnnAssign (t, _, _, _) -> bind t   (* (without a value too: a dataclass's field) *)
     | A.With (items, _) -> List.iter (fun (i : A.withitem) -> Option.iter bind i.optional_vars) items
     | A.Delete ts -> List.iter bind ts
     | A.ClassDef c ->
       (* (class B: class run: ..., which is of the module by now) *)
       (match Syntax.Nested.outer c.cname with
        | Some o -> in_body ~of_:(Some (Syntax.Nested.own_name o)) (Syntax.Nested.own_name c.cname)
        | None -> if in_class then in_body c.cname);
       let outer = (!own, !itself) in
       own := Some (Syntax.Nested.own_name c.cname);
       itself := false;
       List.iter (stmt ~in_class:true) c.cbody;
       own := fst outer;
       itself := snd outer
     | _ -> ());
    List.iter (match s.s with A.For _ -> read | _ -> expr) (Ast_walk.own_exprs s);
    match s.s with
    | A.ClassDef _ -> ()
    | A.FunctionDef f ->
      let outer = !itself in
      if in_class then itself := own_self f;
      List.iter (stmt ~in_class:false) f.body;
      itself := outer
    | _ -> List.iter (List.iter (stmt ~in_class)) (Ast_walk.blocks s) in
  List.iter (stmt ~in_class:false) body
