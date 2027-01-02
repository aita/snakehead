(* SPDX-License-Identifier: MIT *)
(* Dynamic code (Dynamic): what CPython does as a class is made (hooks, decorated methods, __slots__, bases that are
   built in), the names that a program gives one more meaning, and `except` clauses whose class is computed. *)

open Syntax
module A = Ast
open Dynamic_locals
open Dynamic_fields
open Dynamic_enums

(* `max = max` at a module's top, where nothing else binds the name: the built-in, as without the statement *)
let own_built_ins (body : A.stmt list) =
  let named = [ "abs"; "all"; "any"; "ascii"; "bin"; "bool"; "bytearray"; "bytes"; "callable"; "chr"; "dict"; "dir"; "divmod"; "enumerate"; "filter";
                "float"; "format"; "frozenset"; "getattr"; "hasattr"; "hash"; "hex"; "id"; "input"; "int"; "isinstance"; "issubclass"; "iter"; "len";
                "list"; "map"; "max"; "min"; "next"; "object"; "oct"; "open"; "ord"; "pow"; "print"; "range"; "repr"; "reversed"; "round"; "set";
                "setattr"; "slice"; "sorted"; "str"; "sum"; "tuple"; "type"; "vars"; "zip" ] in
  let own (s : A.stmt) = match s.s with
    | A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Name m; _ }) when n = m && List.mem n named -> Some n
    | _ -> None in
  if List.for_all (fun s -> own s = None) body then body
  else
    let assigned = Ast_walk.assigned_names (List.filter (fun s -> own s = None) body) in
    let bound n = Hashtbl.mem assigned n || List.exists (fun s -> own s = None && Ast_walk.def_name s = Some n) body in
    List.map (fun s -> match own s with Some n when not (bound n) -> { s with A.s = A.Pass } | _ -> s) body

(* A special method given as a class attribute (__eq__ = same, __len__ = lambda self: self.n): the value is held under a second
   name, and the method is a def that calls it as the object's own (so that a function gets the object, and a built-in does not):

       __eq__ = same    -->    _snk_special___eq__ = same
                               def __eq__(self, a): return self._snk_special___eq__(a)

   [None]: a name that is no special method, a plain attribute. *)
let special_attr n = "_snk_special_" ^ n
let special_def loc n =
  if n = "__init__" then Syntax.Diag.error loc "%s given as a class attribute is not supported yet: write a def" n;
  let binary = [ "add"; "sub"; "mul"; "matmul"; "truediv"; "floordiv"; "mod"; "pow"; "lshift"; "rshift"; "and"; "or"; "xor" ] in
  let given = match if is_dunder n then String.sub n 2 (String.length n - 4) else "" with
    | "str" | "repr" | "len" | "hash" | "bool" | "iter" | "next" | "enter" | "neg" | "pos" | "invert" | "abs" | "int" | "float" | "index" | "reversed"
    | "trunc" | "floor" | "ceil" | "bytes" | "fspath" -> Some 0
    | "eq" | "ne" | "lt" | "le" | "gt" | "ge" | "contains" | "getitem" | "delitem" | "format" | "divmod" | "rdivmod" -> Some 1
    | "setitem" -> Some 2
    | "exit" -> Some 3
    | "call" -> Some (-1)
    | "new" | "post_init" | "getattr" | "getattribute" | "setattr" | "delattr" | "del" | "init_subclass" | "set_name" | "class_getitem" | "get"
    | "set" | "delete" | "round" | "missing" | "copy" | "deepcopy" ->
      Syntax.Diag.error loc "%s given as a class attribute is not supported yet: write a def" n
    | "" -> None
    | m ->
      let after p = String.starts_with ~prefix:p m && List.mem (String.sub m 1 (String.length m - 1)) binary in
      if List.mem m binary || after "r" || after "i" then Some 1 else None in
  Option.map (fun k ->
      let mk d = A.mk d loc in
      let arg name = { A.name; annotation = None; aloc = loc } in
      let names = List.init (max k 0) (Printf.sprintf "a%d") in
      let any = k < 0 in
      let fargs = { A.posonlyargs = []; args = List.map arg ("self" :: names); vararg = (if any then Some (arg "a") else None); kwonlyargs = [];
                    kw_defaults = []; kwarg = (if any then Some (arg "k") else None); defaults = [] } in
      let value = mk (A.Attribute (mk (A.Name "self"), special_attr n)) in
      let call = if any then A.Call (value, [ mk (A.Starred (mk (A.Name "a"))) ], [ { A.arg = None; value = mk (A.Name "k"); kloc = loc } ])
        else A.Call (value, List.map (fun x -> mk (A.Name x)) names, []) in
      { A.s = A.FunctionDef { A.fname = n; fargs; body = [ { A.s = (if n = "__setitem__" || n = "__delitem__" then A.Expr (mk call) else A.Return (Some (mk call))); sloc = loc } ]; decorators = []; returns = None;
                              type_params = []; is_async = false }; sloc = loc }) given

(* functools.cached_property: a property that computes its value at the first read and keeps it in an attribute of its own,
   which vars() shows by the property's name (stdlib/_dyn_vars.py):

       @cached_property              def _snk_compute_total(self): ...
       def total(self): ...    -->   @property
                                     def total(self):
                                         if not hasattr(self, "_snk_cached_total"): self._snk_cached_total = self._snk_compute_total()
                                         return self._snk_cached_total
                                     @total.setter
                                     def total(self, value): self._snk_cached_total = value *)
let cached_properties (body : A.stmt list) =
  let named = ref [] and modules = ref [] in
  let rec imports (s : A.stmt) =
    match s.s with
    | A.Import als -> List.iter (fun (a : A.alias) -> if a.aname = "functools" then modules := Option.value a.asname ~default:a.aname :: !modules) als; [ s ]
    | A.ImportFrom (Some ("functools" as m), als, 0) ->
      let ours, rest = List.partition (fun (a : A.alias) -> a.aname = "cached_property") als in
      List.iter (fun (a : A.alias) -> named := Option.value a.asname ~default:a.aname :: !named) ours;
      if ours = [] then [ s ] else [ { s with s = (if rest = [] then A.Pass else A.ImportFrom (Some m, rest, 0)) } ]
    | _ -> [ Ast_walk.map_blocks (List.concat_map imports) s ] in
  let body = List.concat_map imports body in
  let is_cached (d : A.expr) = match d.desc with
    | A.Name n -> List.mem n !named
    | A.Attribute ({ desc = A.Name m; _ }, "cached_property") -> List.mem m !modules
    | _ -> false in
  let rec stmt ~in_class (s : A.stmt) =
    match s.s with
    | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = List.concat_map (stmt ~in_class:true) c.cbody } } ]
    | A.FunctionDef ({ decorators = [ d ]; fargs = { args = [ self ]; _ }; _ } as f) when in_class && is_cached d ->
      let e k desc = A.mk desc { d.loc with col = d.loc.col + k } and at k = { d.loc with A.col = d.loc.col + k } in
      let me k = e k (A.Name self.name) in
      let kept k = e k (A.Attribute (me k, "_snk_cached_" ^ f.fname)) in
      let compute = { s with s = A.FunctionDef { f with fname = "_snk_compute_" ^ f.fname; decorators = [] } } in
      let get = { A.sloc = at 0; s = A.FunctionDef { f with decorators = [ e 0 (A.Name "property") ]; body = [
          { A.sloc = at 1; s = A.If (e 1 (A.UnaryOp (A.Not, e 1 (A.Call (e 1 (A.Name (Context.Hidden.builtin "hasattr")), [ me 1; e 1 (A.Constant (A.Str ("_snk_cached_" ^ f.fname))) ], [])))),
                                      [ { A.sloc = at 2; s = A.Assign ([ kept 2 ], e 2 (A.Call (e 2 (A.Attribute (me 2, "_snk_compute_" ^ f.fname)), [], []))) } ], []) };
          { A.sloc = at 3; s = A.Return (Some (kept 3)) } ] } } in
      let value = { self with name = "value" } in
      let set = { A.sloc = at 4; s = A.FunctionDef { f with decorators = [ e 4 (A.Attribute (e 4 (A.Name f.fname), "setter")) ]; returns = None;
                                                            fargs = { f.fargs with args = [ self; value ] };
                                                            body = [ { A.sloc = at 5; s = A.Assign ([ kept 5 ], e 5 (A.Name "value")) } ] } } in
      [ compute; get; set ]
    | _ -> [ Ast_walk.map_blocks (List.concat_map (stmt ~in_class:false)) s ] in
  if !named = [] && !modules = [] then body else List.concat_map (stmt ~in_class:false) body

(* A class's or a module's name as a part of one that the compiler makes *)

(* The __init_subclass__ of a class, as a class method under a name of its own, which a statement after the def of each class below calls:

       class Plugin:                              class Plugin:
           def __init_subclass__(cls, **k):           @classmethod
               super().__init_subclass__( **k)         def _snk_init_subclass_Plugin(cls, **k): (an error if k is not empty)
       class A(Plugin, name="a"): ...             class A(Plugin): ...
                                                  A._snk_init_subclass_Plugin(name="a")

   The classes are known by their names and their modules' (the last part of a module's name), in every module of the program (the load
   after the one that finds them): Decl refuses a class that is below one without its name saying so. Lifetime of [hooked]: one program. *)
let hooked : (string * string, (string * string) option) Hashtbl.t = Hashtbl.create 4   (* a class: its base, None for its own hook *)
let hooks_found = ref false   (* whether this load found one: the module of a class below it may have been read before *)
let is_hooked cname = Hashtbl.fold (fun (_, n) _ any -> any || n = cname) hooked false
let module_stem p =
  let stem p = Filename.remove_extension (Filename.basename p) in
  if stem p = "__init__" then Filename.basename (Filename.dirname p) else stem p
(* a class with a hook of its own: whether that stores an attribute of the class it is given, and the class above *)
let hook_facts : (string * string, bool * (string * string) option) Hashtbl.t = Hashtbl.create 4
let hook_prefix = "_snk_init_subclass_"
let hook_name (m, c) = hook_prefix ^ word m ^ "_of_" ^ word c
let subclass_hooks ~std (body : A.stmt list) =
  let last m = match String.rindex_opt m '.' with Some i -> String.sub m (i + 1) (String.length m - i - 1) | None -> m in
  let here = module_stem !path in
  (* what the module's imports name, its star imports and its own classes *)
  let imported = Hashtbl.create 8 and modules = Hashtbl.create 4 and stars = ref [] and local = Hashtbl.create 8 in
  let rec names (s : A.stmt) = match s.s with
    | A.ImportFrom (m, als, _) ->
      List.iter (fun (a : A.alias) ->
          if a.aname = "*" then Option.iter (fun m -> stars := last m :: !stars) m
          else begin
            let n = Option.value a.asname ~default:a.aname in
            Option.iter (fun m -> Hashtbl.replace imported n (last m, a.aname)) m;
            Hashtbl.replace modules n a.aname
          end) als
    | A.Import als -> List.iter (fun (a : A.alias) -> Option.iter (fun n -> Hashtbl.replace modules n (last a.aname)) a.asname) als
    | A.ClassDef c -> Hashtbl.replace local c.cname (); List.iter names c.cbody
    | _ -> List.iter (List.iter names) (Ast_walk.blocks s) in
  List.iter names body;
  let is_hook (s : A.stmt) = match s.s with A.FunctionDef { fname = "__init_subclass__"; _ } -> true | _ -> false in
  (* the class that a base of the class [of_] is *)
  let base_name of_ (e : A.expr) = match e.desc with
    | A.Name n when n <> of_ && Hashtbl.mem local n -> Some (here, n)
    | A.Name n when Hashtbl.mem imported n -> Some (Hashtbl.find imported n)
    | A.Name n -> List.find_opt (Hashtbl.mem hooked) (List.map (fun m -> (m, n)) !stars)
    | A.Attribute ({ desc = A.Name m | A.Attribute (_, m); _ }, n) -> Some (Option.value (Hashtbl.find_opt modules m) ~default:m, n)
    | _ -> None in
  (* the hook that classes below [k] run *)
  let rec hook k = match Hashtbl.find_opt hooked k with
    | Some None -> Some k
    | Some (Some b) -> hook b
    | None -> None in
  let note n v =
    let k = (here, n) in
    if v <> Some k && not (Hashtbl.mem hooked k) then (Hashtbl.replace hooked k v; found_more := true; hooks_found := true) in
  let rec find (s : A.stmt) = match s.s with
    | A.ClassDef c ->
      if List.exists is_hook c.cbody then begin
        note c.cname None;
        let stores (b : A.stmt) = match b.s with
          | A.FunctionDef { fname = "__init_subclass__"; fargs; body; _ } ->
            let cls = match fargs.posonlyargs @ fargs.args with a :: _ -> a.name | [] -> "" in
            let rec target (t : A.expr) = match t.desc with
              | A.Attribute ({ desc = A.Name n; _ }, _) -> n = cls
              | A.Tuple xs | A.List xs -> List.exists target xs
              | A.Starred x -> target x
              | _ -> false in
            let sets (e : A.expr) = match e.desc with A.Call ({ desc = A.Name ("setattr" | "delattr"); _ }, { desc = A.Name n; _ } :: _, _) -> n = cls | _ -> false in
            let rec stmt (s : A.stmt) =
              (match s.s with
               | A.Assign (ts, _) | A.Delete ts -> List.exists target ts
               | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) | A.For (t, _, _, _) -> target t
               | _ -> false)
              || List.exists (Ast_walk.exists_expr sets) (Ast_walk.own_exprs s) || List.exists (List.exists stmt) (Ast_walk.blocks s) in
            List.exists stmt body
          | _ -> false in
        Hashtbl.replace hook_facts (here, c.cname) (List.exists stores c.cbody, List.find_map (base_name c.cname) c.bases)
      end
      else Option.iter (fun b -> note c.cname (Some b)) (List.find_opt (fun b -> hook b <> None) (List.filter_map (base_name c.cname) c.bases));
      List.iter find c.cbody
    (* (what another module may import from this one) *)
    | A.ImportFrom (_, als, _) ->
      List.iter (fun (a : A.alias) ->
          let n = Option.value a.asname ~default:a.aname in
          match Hashtbl.find_opt imported n with
          | Some k when hook k <> None && not (Hashtbl.mem local n) -> note n (Some k)
          | _ -> if a.aname = "*" then
              List.iter (fun ((m, n) as k) -> if List.mem m !stars && hook k <> None && not (Hashtbl.mem local n) then note n (Some k))
                (List.of_seq (Hashtbl.to_seq_keys hooked))) als
    | _ -> List.iter (List.iter find) (Ast_walk.blocks s) in
  if not std then List.iter find body;
  if std then body
  else if Hashtbl.length hooked = 0 then (Syntax.Local_classes.without_hooks { A.body = body }).body
  else
    let classes = Hashtbl.create 8 in
    let rec see (s : A.stmt) = match s.s with
      | A.ClassDef c -> Hashtbl.replace classes c.cname c; List.iter see c.cbody
      | _ -> List.iter (List.iter see) (Ast_walk.blocks s) in
    List.iter see body;
    let above (c : A.classdef) = List.find_map hook (List.filter_map (base_name c.cname) c.bases) in
    let super_call up (s : A.stmt) = match s.s with
      | A.Expr ({ desc = A.Call ({ desc = A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, [], []); _ }, "__init_subclass__"); _ }, args, kws); _ } as e) ->
        let at desc = A.mk desc e.loc in
        (match up with
         | Some b -> { s with s = A.Expr (at (A.Call (at (A.Attribute (at (A.Call (at (A.Name "super"), [], [])), hook_name b)), args, kws))) }
         | None when args = [] && kws = [] -> { s with s = A.Pass }
         | None ->
           let given = at (A.Dict (List.map (fun (k : A.keyword) -> Option.map (fun n -> { k.value with desc = A.Constant (A.Str n) }) k.arg) kws, List.map (fun (k : A.keyword) -> k.value) kws)) in
           let text = at (A.BinOp (at (A.Attribute (at (A.Name "cls"), "__name__")), A.Add, at (A.Constant (A.Str ".__init_subclass__() takes no keyword arguments")))) in
           { s with s = A.If (given, [ { s with s = A.Raise (Some (at (A.Call (at (A.Name (Context.Hidden.builtin "TypeError")), [ text ], []))), None) } ], []) })
      | _ -> s in
    (* (a class that the compiler made of one of several bases is no class of the program: Syntax.Several_bases) *)
    let copies = List.filter_map (fun (s : A.stmt) -> match s.s with
        | A.Expr { desc = A.Call ({ desc = A.Name n; _ }, [ _; { desc = A.Name copy; _ } ], []); _ } when n = Names.copied -> Some copy
        | _ -> None) body in
    let rec stmt (s : A.stmt) = match s.s with
      | A.ClassDef c ->
        let up = above c in
        (* (it is one class of the module, whose attributes each call of the function would set; the hook is called where the statement was: Local_classes.hook) *)
        let in_function = Syntax.Nested.in_function c.cname <> c.cname in
        let rec stores k = match Hashtbl.find_opt hook_facts k with
          | Some (own, above) -> own || (match Option.bind above hook with Some k -> stores k | None -> false)
          | None -> false in
        if in_function && not (Syntax.Local_classes.runs_once s.sloc) && Option.fold ~none:false ~some:stores up then
          Syntax.Diag.error s.sloc "class %s, defined in a function, below a class whose __init_subclass__ gives it an attribute is not supported yet (define it in the module)" (Syntax.Nested.own_name c.cname);
        let method_ (b : A.stmt) = match b.s with
          | A.FunctionDef f when is_hook b ->
            let ds = List.filter (fun (d : A.expr) -> d.desc <> A.Name "classmethod") f.decorators in
            Ctxmgr.name_source (hook_name (here, c.cname)) b.sloc.line f.fname;
            let rec deep b = List.map (fun s -> super_call up (Ast_walk.map_blocks deep s)) b in
            { b with s = A.FunctionDef { f with fname = hook_name (here, c.cname); decorators = A.mk (A.Name "classmethod") b.sloc :: ds; body = deep f.body } }
          | _ -> b in
        let keywords = if up = None then c.keywords else List.filter (fun (k : A.keyword) -> k.arg = Some "metaclass") c.keywords in
        let after = { s.sloc with col = s.sloc.col + 1 } in   (* (the class statement's line, as CPython's traceback has it; no other statement's place) *)
        let e desc = A.mk desc after in
        { s with s = A.ClassDef { c with keywords; cbody = List.concat_map stmt (List.map method_ c.cbody) } }
        :: (match up with
            | Some b when not in_function && not (List.mem c.cname copies) -> [ { A.sloc = after; s = A.Expr (e (A.Call (e (A.Attribute (e (A.Name c.cname), hook_name b)), [], c.keywords))) } ]
            | _ -> [])
      | _ -> [ Ast_walk.map_blocks (List.concat_map stmt) s ] in
    Syntax.Local_classes.replace_hooks (fun s n kws -> match Option.bind (Hashtbl.find_opt classes n) above with
        | Some b ->
          let e desc = A.mk desc s.A.sloc in
          [ { s with s = A.Expr (e (A.Call (e (A.Attribute (e (A.Name n), hook_name b)), [], kws))) } ]
        | None -> []) (List.concat_map stmt body)

(* A method under a decorator of the program's, or of a module: an attribute of the class, the decorator's result, and the method under
   a name of its own that the function given to the decorator calls, of that class (one below it may decorate its go too):

       @log                                def _snk_function_m_C_snk_as_go():
       def go(self, x): ...    -->             def go(self, *a, **k): return C._snk_plain_m_C_snk_as_go(self, *a, **k)
                                               return go
                                           class C:
                                               def _snk_plain_m_C_snk_as_go(self, x): ...
                                               go = log(_snk_function_m_C_snk_as_go())

   (m: the module's file.)

   Not a property, a class or static method, nor what the compiler knows (Decl.declare_method). *)
let plain_method = "_snk_plain_"
let decorated_methods (body : A.stmt list) =
  (* what the compiler knows, by the names the module has for it: `from functools import cached_property as cp` *)
  let imported = Hashtbl.create 8 and modules = Hashtbl.create 8 in
  let rec imports (s : A.stmt) =
    (match s.s with
     | A.ImportFrom (_, als, _) -> List.iter (fun (a : A.alias) -> Hashtbl.replace imported (Option.value a.asname ~default:a.aname) a.aname) als
     | A.Import als -> List.iter (fun (a : A.alias) -> Hashtbl.replace modules (match a.asname with Some n -> n | None -> List.hd (String.split_on_char '.' a.aname)) ()) als
     | _ -> ());
    List.iter (List.iter imports) (Ast_walk.blocks s) in
  List.iter imports body;
  let own n = List.exists (fun s -> Ast_walk.def_name s = Some n) body || Hashtbl.mem (Ast_walk.assigned_names body) n in
  let known (d : A.expr) =
    let name = match (match d.desc with A.Call (f, _, _) -> f | _ -> d).desc with
      | A.Name n -> (match Hashtbl.find_opt imported n with Some m -> m | None -> if own n then "" else n)
      | A.Attribute ({ desc = A.Name m; _ }, n) when Hashtbl.mem modules m -> n
      | A.Attribute (_, ("setter" | "getter" | "deleter" as n)) -> n
      | _ -> "" in
    List.mem name [ "property"; "staticmethod"; "classmethod"; "abstractmethod"; "abstractproperty"; "setter"; "getter"; "deleter"; "override"; "final"; "overload";
                    "cache"; "lru_cache"; "cached_property"; "contextmanager"; "asynccontextmanager"; "no_type_check"; "noraise"; "noalloc"; "tag" ] in
  let file = word (Filename.remove_extension (Filename.basename !path)) in
  let rec stmt (s : A.stmt) = match s.s with
    | A.ClassDef c ->
      let made = ref [] and named = Hashtbl.create 4 in
      let cbody = List.concat_map (fun (b : A.stmt) -> match b.s with
          | A.FunctionDef ({ decorators = _ :: _ as ds; fargs; is_async = false; _ } as f)
            when not (List.exists known ds) && f.fname <> "__init__" && fargs.posonlyargs @ fargs.args <> [] ->
            let l = (List.hd ds).loc in
            let e k desc = A.mk desc { l with col = l.col + k } and st k s = { A.s; sloc = { l with A.col = l.col + k } } in
            (* (a name defined again: another method) *)
            let nth = List.length (Hashtbl.find_all named f.fname) in
            Hashtbl.add named f.fname ();
            let written = if String.starts_with ~prefix:Syntax.Descriptors.held_prefix f.fname then Syntax.Descriptors.written f.fname else f.fname in
            let whose = Printf.sprintf "%s_%s%s_snk_as_%s" file (word c.cname) (if nth = 0 then "" else string_of_int nth) written in
            let plain = plain_method ^ whose and make = "_snk_function_" ^ whose in
            Ctxmgr.name_source plain b.sloc.line written;
            Ctxmgr.name_source make l.line (Syntax.Made.of_class ^ Syntax.Nested.own_name c.cname);
            let arg name = { A.name; annotation = None; aloc = l } in
            let none = { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
            let call = e 1 (A.Call (e 1 (A.Attribute (e 1 (A.Name c.cname), plain)), [ e 1 (A.Name "self"); e 2 (A.Starred (e 2 (A.Name "a"))) ],
                                    [ { A.arg = None; value = e 3 (A.Name "k"); kloc = l } ])) in
            let doc = match f.body with { A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as d :: _ -> [ d ] | _ -> [] in
            let def ?(args = none) fname body = A.FunctionDef { f with fname; fargs = args; body; decorators = []; returns = None; type_params = [] } in
            made := !made @ [ st 0 (def make [ st 1 (def ~args:{ none with args = [ arg "self" ]; vararg = Some (arg "a"); kwarg = Some (arg "k") } written
                                                      (doc @ [ st 2 (A.Return (Some call)) ]));
                                               st 3 (A.Return (Some (e 3 (A.Name written)))) ]) ];
            let value = List.fold_right (fun (d : A.expr) x -> A.mk (A.Call (d, [ x ], [])) d.loc) ds (e 0 (A.Call (e 0 (A.Name make), [], []))) in
            [ { b with s = A.FunctionDef { f with fname = plain; decorators = [] } }; st 4 (A.Assign ([ e 4 (A.Name f.fname) ], value)) ]
          | _ -> [ b ]) c.cbody in
      !made @ [ { s with s = A.ClassDef { c with cbody } } ]
    | A.FunctionDef _ -> [ s ]
    | _ -> [ Ast_walk.map_blocks (List.concat_map stmt) s ] in
  List.concat_map stmt body

(* A class's __slots__, which is an attribute, as a statement of its own too (Decl.declare_slots): without the names that
   say nothing of a store, and none at all where one is a __dict__. A slot that no method of the class sets is a field that is
   not set yet. *)
let slots_of (c : A.classdef) =
  let any loc = A.mk (A.Name "Any") loc in
  let set = List.concat_map (fun (b : A.stmt) -> match b.s with A.FunctionDef f -> assigned_fields ~surely:false f.body
      | A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) -> [ n ]   (* a field that the body declares *)
      | _ -> []) c.cbody in
  List.concat_map (fun (b : A.stmt) -> match b.s with
      | A.Assign ([ ({ desc = A.Name "__slots__"; _ } as t) ], v) | A.AnnAssign (({ desc = A.Name "__slots__"; _ } as t), _, Some v, _) ->
        let names = match v.desc with A.Tuple xs | A.List xs | A.Set xs -> xs | _ -> [ v ] in
        let is n (x : A.expr) = x.desc = A.Constant (A.Str n) in
        if List.exists (is "__dict__") names then []
        else
          let names = List.filter (fun x -> not (is "__weakref__" x)) names in
          { b with s = A.Assign ([ t ], A.mk (A.Tuple names) v.loc) }
          :: List.filter_map (fun (x : A.expr) -> match x.desc with
              | A.Constant (A.Str n) when not (List.mem n set) && not (String.starts_with ~prefix:"__" n) ->
                Some { b with s = A.AnnAssign (A.mk (A.Name n) x.loc, any x.loc, None, true) }
              | _ -> None) names
      | _ -> []) c.cbody

(* Attributes that a class is given as the program runs: cls.n = v in a class method, type(self).n = v and self.__class__.n = v in a
   method of C, which are of C or of any class below it ([given_below]), and C.n = v of a name that C's body does not bind
   ([given_own]). Each such class has a variable for the name, <unbound> until it is given a value, which the look-up passes over
   (class_attr_place in runtime/vm/dynamic.inc, find_member in runtime/src/dynamic.cpp): so that A.n = v leaves the n of A's base
   and of its other classes. The classes go by their names, in every module (the load after the one that finds them). Not of a
   special name (C.__eq__ = f), which the operators do not look for there, nor of one of the class's __slots__, whose place in the
   class is the slot's: such a statement is an error where it runs. Lifetime: one program. *)
let given_below : (string, string) Hashtbl.t = Hashtbl.create 8   (* a class, the attribute *)
let given_own : (string, string) Hashtbl.t = Hashtbl.create 8
(* What a function stores in its first parameter, one inside it too: as a class's decorator, in the class *)
let given_first : (string, string) Hashtbl.t = Hashtbl.create 8
let parents : (string, string) Hashtbl.t = Hashtbl.create 16
let bound_in : (string, string) Hashtbl.t = Hashtbl.create 64     (* a class, each name its body binds *)
let slots : (string, string) Hashtbl.t = Hashtbl.create 16        (* a class, each name of its __slots__ *)
let below d c =
  let seen = Hashtbl.create 8 in
  let rec up d = List.exists (fun b -> b = c || (not (Hashtbl.mem seen b) && (Hashtbl.replace seen b (); up b))) (Hashtbl.find_all parents d) in
  up d
let binds_name c n = List.mem n (Hashtbl.find_all bound_in c)
let has_slot c n = Hashtbl.fold (fun d m any -> any || (m = n && (d = c || below c d))) slots false
(* Whether C's attribute n is one of those: with no class below C, a name its body binds is C's variable *)
let given_as_it_runs c n = not (has_slot c n) && (not (binds_name c n) || Hashtbl.fold (fun d _ any -> any || below d c) parents false)
(* ... and the attributes that the statements of a class's body may leave without a value (Before_dynamic): a base may have it *)
let maybe_unbound : (string, unit) Hashtbl.t = Hashtbl.create 4
let is_given n =
  Hashtbl.mem maybe_unbound n
  || Hashtbl.fold (fun c m any -> any || (m = n && given_as_it_runs c n)) given_below false
  || Hashtbl.fold (fun c m any -> any || (m = n && not (binds_name c n || has_slot c n))) given_own false
let given_names c =
  let c = Syntax.Nested.own_name c in
  List.sort_uniq compare
    (Hashtbl.fold (fun k n l -> if (k = c || below c k) && given_as_it_runs k n && not (binds_name c n) then n :: l else l) given_below
       (List.filter (fun n -> not (binds_name c n || has_slot c n)) (Hashtbl.find_all given_own c)))
let note_given (body : A.stmt list) =
  let add t k v =
    if not (List.mem v (Hashtbl.find_all t k)) then begin
      Hashtbl.add t k v;
      if Hashtbl.length given_below + Hashtbl.length given_own > 0 then found_more := true
    end in
  (* (from m import C as D: C's own name) *)
  let brought = Hashtbl.create 4 in
  let rec imports (s : A.stmt) = match s.s with
    | A.ImportFrom (_, als, _) -> List.iter (fun (a : A.alias) -> Option.iter (fun n -> Hashtbl.replace brought n a.aname) a.asname) als
    | A.FunctionDef f -> List.iter imports f.body
    | _ -> List.iter (List.iter imports) (Ast_walk.blocks s) in
  List.iter imports body;
  let own_name k = Syntax.Nested.own_name (Option.value (Hashtbl.find_opt brought k) ~default:k) in
  let rec firsts outer (s : A.stmt) = match s.s with
    | A.FunctionDef f ->
      let names = f.fname :: outer in
      (match f.fargs.posonlyargs @ f.fargs.args with
       | (p : A.arg) :: _ ->
         let rec stmt (s : A.stmt) =
           let rec target (t : A.expr) = match t.desc with
             | A.Attribute ({ desc = A.Name n; _ }, x) when n = p.name && not (String.starts_with ~prefix:"__" x && String.ends_with ~suffix:"__" x) ->
               List.iter (fun f -> if not (List.mem x (Hashtbl.find_all given_first f)) then Hashtbl.add given_first f x) names
             | A.Tuple xs | A.List xs -> List.iter target xs
             | _ -> () in
           (match s.s with A.Assign (ts, _) -> List.iter target ts | A.AugAssign (t, _, _) -> target t | _ -> ());
           List.iter (List.iter stmt) (Ast_walk.blocks s) in
         List.iter stmt f.body
       | [] -> ());
      List.iter (firsts names) f.body
    | A.ClassDef _ -> ()
    | _ -> List.iter (List.iter (firsts outer)) (Ast_walk.blocks s) in
  List.iter (firsts []) body;
  let rec classes (s : A.stmt) = match s.s with
    | A.ClassDef c ->
      let own = Syntax.Nested.own_name c.cname in
      let rec base (b : A.expr) = match b.desc with
        | A.Name n | A.Attribute (_, n) -> add parents own (Syntax.Nested.own_name n)
        | A.Subscript (b, _) -> base b
        | _ -> () in
      List.iter base c.bases;
      List.iter (fun (b : A.stmt) ->
          Option.iter (add bound_in own) (Ast_walk.def_name b);
          (match b.s with
           | A.Assign ([ { desc = A.Name "__slots__"; _ } ], v) | A.AnnAssign ({ desc = A.Name "__slots__"; _ }, _, Some v, _) ->
             let names = match v.desc with A.Tuple xs | A.List xs | A.Set xs -> xs | A.Dict (ks, _) -> List.filter_map Fun.id ks | _ -> [ v ] in
             List.iter (fun (x : A.expr) -> match x.desc with A.Constant (A.Str n) -> add slots own n | _ -> ()) names
           | _ -> ());
          match b.s with
          | A.Assign (ts, _) -> List.iter (fun t -> List.iter (add bound_in own) (Ast_walk.target_names t)) ts
          | A.AnnAssign (t, _, _, _) -> List.iter (add bound_in own) (Ast_walk.target_names t)
          | _ -> ()) c.cbody;
      if c.cbody <> [] && Hashtbl.find_all bound_in own = [] then add bound_in own "";
      List.iter classes c.cbody
    | _ -> List.iter (List.iter classes) (Ast_walk.blocks s) in
  List.iter classes body;
  (* [own]: the class whose method is read; [cls], [self]: its first parameter's name, a class method's or another's *)
  let rec stmt own cls self (s : A.stmt) =
    let is x (e : A.expr) = match e.desc with A.Name n -> x = Some n | _ -> false in
    let give (o : A.expr) n = match own, o.desc with
      | _ when String.starts_with ~prefix:"__" n && String.ends_with ~suffix:"__" n -> ()
      | Some c, _ when is cls o -> add given_below c n
      | Some c, (A.Call ({ desc = A.Name "type"; _ }, [ x ], []) | A.Attribute (x, "__class__")) when is self x -> add given_below c n
      (* (by its own name, as all of them: a class of another or of a function too) *)
      | _, (A.Name k | A.Attribute (_, k)) when Hashtbl.mem bound_in (own_name k) -> add given_own (own_name k) n
      | _ -> () in
    let rec target (t : A.expr) = match t.desc with
      | A.Attribute (o, n) -> give o n
      | A.Tuple ts | A.List ts -> List.iter target ts
      | A.Starred t -> target t
      | _ -> () in
    let rec expr (e : A.expr) =
      (match e.desc with
       | A.Call ({ desc = A.Name "setattr"; _ }, [ o; { desc = A.Constant (A.Str n); _ }; _ ], []) -> give o n
       (* (a class's decorator is a call of it by now: Syntax.Decorate) *)
       | A.Call (f, [ { desc = A.Name k; _ } ], []) when Hashtbl.length given_first > 0 && Hashtbl.mem bound_in (own_name k) ->
         (match (match f.desc with A.Call (g, _, _) -> g | _ -> f).desc with
          | A.Name f | A.Attribute (_, f) -> List.iter (add given_own (own_name k)) (Hashtbl.find_all given_first f)
          | _ -> ())
       (* (a __set_name__, which is given the class: Syntax.Descriptors) *)
       | A.Call ({ desc = A.Name "_snk_of_descr_set_name"; _ }, [ _; { desc = A.Name k; _ }; _ ], []) ->
         Hashtbl.iter (fun n () -> add given_own (Syntax.Nested.own_name k) n) Syntax.Descriptors.stored
       | _ -> ());
      List.iter expr (Ast_walk.children e) in
    List.iter expr (Ast_walk.own_exprs s);
    match s.s with
    | A.ClassDef c -> List.iter (method_ (Syntax.Nested.own_name c.cname)) c.cbody
    | A.FunctionDef f -> List.iter (stmt own cls self) f.body
    | A.Assign (ts, _) -> List.iter target ts
    | A.AugAssign (t, _, _) -> target t
    | _ -> List.iter (List.iter (stmt own cls self)) (Ast_walk.blocks s)
  and method_ own (s : A.stmt) = match s.s with
    | A.FunctionDef f ->
      let first = match f.fargs.posonlyargs @ f.fargs.args with (a : A.arg) :: _ -> Some a.name | [] -> None in
      let decorated n = List.exists (fun (d : A.expr) -> d.desc = A.Name n) f.decorators in
      let of_class = decorated "classmethod" || List.mem f.fname [ "__init_subclass__"; "__new__"; "__class_getitem__" ] in
      let cls, self = if decorated "staticmethod" then (None, None) else if of_class then (first, None) else (None, first) in
      List.iter (stmt (Some own) cls self) f.body
    | _ -> stmt None None None s in
  List.iter (stmt None None None) body

(* What a module's name is, over all the program's modules, by which a class is known to be below dict or list: a class's bases,
   what `from m import n as k` brings, and what k = n gives. A member: a module's Python name, the name in it. Lifetime: one
   program. *)
type meant = Kind of string | Member of string * string
let meanings : (string * string, meant) Hashtbl.t = Hashtbl.create 64
let stars : (string, string) Hashtbl.t = Hashtbl.create 8                    (* from m import * *)
let modules : (string * string, string) Hashtbl.t = Hashtbl.create 64        (* import m as k *)
let some_kind = ref false
let forget_given () =
  Hashtbl.reset maybe_unbound; List.iter Hashtbl.reset [ given_below; given_own; given_first; parents; bound_in; slots; stars ];
  Hashtbl.reset meanings; Hashtbl.reset modules; some_kind := false

(* (its class, the name that a module has for it) *)
let builtin_kinds = [ ("dict", ("DictObject", "_snk_dict_base")); ("list", ("ListObject", "_snk_list_base"));
                      ("set", ("SetObject", "_snk_set_base")); ("frozenset", ("FrozenSetObject", "_snk_frozenset_base"));
                      ("int", ("IntObject", "_snk_int_base")); ("float", ("FloatObject", "_snk_float_base")); ("str", ("StrObject", "_snk_str_base"));
                      ("bytes", ("BytesObject", "_snk_bytes_base")); ("tuple", ("TupleObject", "_snk_tuple_base")) ]
(* ... of stdlib/_dyn_values.py, the others of _dyn_bases.py *)
let value_kinds = [ "int"; "float"; "str"; "bytes"; "tuple" ]
(* ... those whose value __new__ makes of the class's argument, for good: an __init__ of the class's own does not *)
let made_whole = "frozenset" :: value_kinds

(* The bases of a class but, of several, those that are a value's type *)
let is_value_base (b : A.expr) = match b.desc with A.Name n -> List.mem n value_kinds | A.Subscript ({ desc = A.Name "tuple"; _ }, _) -> true | _ -> false
let one_value_base (bases : A.expr list) = if List.length bases = 1 then bases else List.filter (fun b -> not (is_value_base b)) bases

let note_meanings ~md ~package (body : A.stmt list) =
  let kinds = List.filter (fun n -> not (Syntax.Implicit_import.binds n body)) (List.map fst builtin_kinds) in
  let add t k v = if not (List.mem v (Hashtbl.find_all t k)) then (Hashtbl.add t k v; if !some_kind then found_more := true) in
  let rec path (e : A.expr) = match e.desc with
    | A.Name n -> Some [ n ]
    | A.Attribute (o, n) -> Option.map (fun p -> p @ [ n ]) (path o)
    | _ -> None in
  let rec mean n (e : A.expr) = match e.desc with
    | A.Subscript (e, _) -> mean n e
    | A.Name k when List.mem k kinds -> some_kind := true; add meanings (md, n) (Kind k)
    | _ -> Option.iter (fun p -> add meanings (md, n) (Member (md, String.concat "." p))) (path e) in
  let rec stmt (s : A.stmt) = match s.s with
    (* (class C(str, Enum) is an Enum) *)
    | A.ClassDef c -> List.iter (mean c.cname) (one_value_base c.bases); List.iter stmt c.cbody
    | A.Assign ([ { desc = A.Name n; _ } ], ({ desc = A.Name _ | A.Attribute _; _ } as v)) -> mean n v
    | A.Import names ->
      List.iter (fun (a : A.alias) -> match a.asname with
          | Some k -> add modules (md, k) a.aname
          | None ->
            (* (import a.b: both a and a.b are names there) *)
            ignore (List.fold_left (fun above part -> let m = if above = "" then part else above ^ "." ^ part in add modules (md, m) m; m)
                      "" (String.split_on_char '.' a.aname))) names
    | A.ImportFrom (m, names, level) ->
      let from =
        if level = 0 then m
        else
          let parts = String.split_on_char '.' (Option.value package ~default:"") in
          let above = List.filteri (fun i _ -> i < List.length parts - level + 1) parts in
          Some (String.concat "." (above @ Option.to_list m)) in
      Option.iter (fun from ->
          List.iter (fun (a : A.alias) ->
              if a.aname = "*" then add stars md from
              else add meanings (md, Option.value a.asname ~default:a.aname) (Member (from, a.aname))) names) from
    | _ -> List.iter (List.iter stmt) (Ast_walk.blocks s) in
  List.iter stmt body

(* "dict" and "list", whichever the class [n] of the module [md] is below *)
let kinds_above ~md n =
  let seen = Hashtbl.create 8 in
  let cut n = Option.map (fun i -> (String.sub n 0 i, String.sub n (i + 1) (String.length n - i - 1))) (String.rindex_opt n '.') in
  (* the modules that the name [n] of the module [m] may be: a.b too, b of the module a *)
  let rec modules_of past (m, n) =
    if List.mem (m, n) past then []
    else
      let past = (m, n) :: past in
      Hashtbl.find_all modules (m, n)
      @ List.concat_map (function
          | Member (m, k) -> (if m = "" then k else m ^ "." ^ k) :: modules_of past (m, k)
          | Kind _ -> []) (Hashtbl.find_all meanings (m, n))
      @ List.concat_map (fun from -> modules_of past (from, n)) (Hashtbl.find_all stars m)
      @ (match cut n with
          | Some (o, x) -> List.concat_map (fun m -> (m ^ "." ^ x) :: modules_of past (m, x)) (modules_of past (m, o))
          | None -> []) in
  let rec up (m, n) =
    if Hashtbl.mem seen (m, n) then []
    else begin
      Hashtbl.replace seen (m, n) ();
      match Hashtbl.find_all meanings (m, n) with
      | _ :: _ as found -> List.concat_map (function Kind k -> [ k ] | Member (m, n) -> up (m, n)) found
      | [] ->
        let of_module = match cut n with
          | Some (o, x) ->
            (* o.x, o a module, or a class of another module *)
            List.concat_map (fun m -> up (m, x)) (modules_of [] (m, o))
            @ List.concat_map (function Member (m, k) -> up (m, k ^ "." ^ x) | Kind _ -> []) (Hashtbl.find_all meanings (m, o))
          | None -> [] in
        of_module @ List.concat_map (fun from -> up (from, n)) (Hashtbl.find_all stars m)
    end in
  List.sort_uniq compare (up (md, n))

(* Whether `self` is an object of the class in all of the method [f]: its first parameter, not of a static or class method (or one
   under a decorator that may give it another object), which nothing in it, an inner function, lambda or comprehension, binds again *)
let own_self (f : A.funcdef) =
  let plain (d : A.expr) = match d.desc with
    | A.Name n | A.Attribute (_, n) -> List.mem n [ "property"; "cached_property"; "setter"; "getter"; "deleter"; "override"; "final"; "abstractmethod" ]
    | _ -> false in
  let named (a : A.arg) = a.name = "self" in
  let takes (a : A.arguments) = List.exists named (a.posonlyargs @ a.args @ Option.to_list a.vararg @ a.kwonlyargs @ Option.to_list a.kwarg) in
  let binds (e : A.expr) = match e.desc with
    | A.Lambda (a, _) -> takes a
    | A.ListComp (_, cs) | A.SetComp (_, cs) | A.GeneratorExp (_, cs) | A.DictComp (_, _, cs) ->
      List.exists (fun (c : A.comprehension) -> List.mem "self" (Ast_walk.target_names c.target)) cs
    | A.NamedExpr (t, _) -> t.desc = A.Name "self"
    | _ -> false in
  let rec rebinds (body : A.stmt list) =
    Hashtbl.mem (Ast_walk.assigned_names body) "self" || Hashtbl.mem (Ast_walk.handler_names body) "self" || List.exists inner body
  and inner (s : A.stmt) =
    List.exists (Ast_walk.exists_expr binds) (Ast_walk.own_exprs s)
    || (match s.s with
        | A.FunctionDef { fargs; body; _ } -> takes fargs || rebinds body
        | A.ClassDef c -> rebinds c.cbody
        | A.Delete ts -> List.exists (fun (t : A.expr) -> t.desc = A.Name "self") ts
        | _ -> List.exists (List.exists inner) (Ast_walk.blocks s)) in
  List.for_all plain f.decorators
  && (match f.fargs.posonlyargs @ f.fargs.args with a :: _ -> named a | [] -> false)
  && not (rebinds f.body)

(* A class below dict or list derives from a class of stdlib/_dyn_bases.py that holds one:

       class D(dict):                                class D(_snk_dict_base):
           def __init__(self, n):          -->           def __init__(self, n):
               dict.__init__(self)                           self._snk_start()
                                                             _snk_dict_base.__init__(self)

   (_snk_start: the empty dict that dict.__new__ makes, for an __init__ that does not call the base's. dict.m(x) of another x
   finds the base's own method as it runs) *)
let builtin_bases ~md (body : A.stmt list) =
  let kinds = List.filter (fun (n, _) -> not (Syntax.Implicit_import.binds n body)) builtin_kinds in
  let used = ref [] in
  let rec base (b : A.expr) = match b.desc with
    | A.Name n when List.mem_assoc n kinds ->
      if not (List.mem n !used) then used := n :: !used;
      { b with desc = A.Name (snd (List.assoc n kinds)) }
    | A.Subscript ({ desc = A.Name n; _ } as b, _) when List.mem_assoc n kinds -> base b
    | _ -> b in
  let rec stmt (s : A.stmt) = match s.s with
    | A.ClassDef c ->
      let mine = kinds_above ~md c.cname in
      if mine = [] then { s with s = A.ClassDef { c with cbody = List.map stmt c.cbody } }
      else
        let held (e : A.expr) = match e.desc with
          | A.Call ({ desc = A.Attribute (({ desc = A.Name n; _ } as b), m); _ } as f, ({ desc = A.Name "self"; _ } :: _ as args), kws)
            when m <> "fromkeys" && List.mem n mine && List.mem_assoc n kinds ->
            { e with desc = A.Call ({ f with desc = A.Attribute (base b, m) }, args, kws) }
          | _ -> e in
        let method_ (b : A.stmt) = match b.s with
          | A.FunctionDef f ->
            let started = match f.fargs.posonlyargs @ f.fargs.args with
              | self :: _ when f.fname = "__init__" ->
                let e desc = A.mk desc b.sloc in
                let given = if not (List.exists (fun k -> List.mem k made_whole) mine) then [] else
                    match f.fargs with
                    | { vararg = None; kwarg = None; kwonlyargs = []; _ } when List.length (f.fargs.posonlyargs @ f.fargs.args) <= 2 ->
                      List.map (fun (a : A.arg) -> e (A.Name a.name)) (List.tl (f.fargs.posonlyargs @ f.fargs.args))
                    | _ ->
                      Syntax.Diag.error b.sloc "%s.__init__ takes more than the value of the %s, which CPython's %s.__new__ refuses unless the class has a __new__ of its own: not supported yet"
                        c.cname (List.hd mine) (List.hd mine) in
                let start = { b with s = A.Expr (e (A.Call (e (A.Attribute (e (A.Name self.name), "_snk_start")), given, []))) } in
                { b with s = A.FunctionDef { f with body = start :: f.body } }
              | _ -> b in
            if own_self f then Ctxmgr.map_stmt held started else started
          | _ -> b in
        (* (CPython's own C code reads past an __iter__ in some places and asks it in others) *)
        List.iter (fun (b : A.stmt) -> if Ast_walk.def_name b = Some "__iter__" then
                      Syntax.Diag.error b.sloc "a class below %s with an __iter__ of its own is not supported yet" (List.hd mine)) c.cbody;
        let bases = List.map (fun b -> if List.length c.bases > 1 && is_value_base b then b else base b) c.bases in
        { s with s = A.ClassDef { c with bases; cbody = List.map (fun b -> stmt (method_ b)) c.cbody } }
    | _ -> Ast_walk.map_blocks (List.map stmt) s in
  let body = List.map stmt body in
  List.fold_left (fun body n -> let cls, as_ = List.assoc n kinds in Syntax.Implicit_import.add ~m:(if List.mem n value_kinds then "_dyn_values" else "_dyn_bases") ~as_ cls body) body !used

(* case Node(a, b) of a class of the module with a __match_args__ = ("op", "args") of its own, or its base's: Node(op=a, args=b) *)
let own_match_args (body : A.stmt list) =
  let classes = Hashtbl.create 8 in
  let rec note (s : A.stmt) = match s.s with
    | A.ClassDef c ->
      let base = match c.bases with { A.desc = A.Name b; _ } :: _ -> Some b | _ -> None in
      let names = List.find_map (fun (b : A.stmt) -> match b.s with
          | A.Assign ([ { desc = A.Name "__match_args__"; _ } ], { desc = A.Tuple xs; _ }) | A.AnnAssign ({ desc = A.Name "__match_args__"; _ }, _, Some { desc = A.Tuple xs; _ }, _) ->
            let text (x : A.expr) = match x.desc with A.Constant (A.Str n) -> Some n | _ -> None in
            if List.for_all (fun x -> text x <> None) xs then Some (List.filter_map text xs) else None
          | _ -> None) c.cbody in
      (* (a dataclass's are its fields, which the checker knows) *)
      let of_fields = names = None && List.exists (fun (d : A.expr) ->
          let is f = match f with A.Name "dataclass" | A.Attribute (_, "dataclass") -> true | _ -> false in
          is d.desc || (match d.desc with
              | A.Call (f, _, kws) -> is f.desc && not (List.exists (fun (k : A.keyword) -> k.arg = Some "match_args" && k.value.desc = A.Constant (A.Bool false)) kws)
              | _ -> false)) c.cdecorators in
      Hashtbl.replace classes c.cname (names, base, of_fields)
    | _ -> List.iter (List.iter note) (Ast_walk.blocks s) in
  List.iter note body;
  let rec names_of ?(seen = []) n = match Hashtbl.find_opt classes n with
    | Some (Some names, _, _) -> Some names
    | Some (None, Some b, false) when not (List.mem b (n :: seen)) -> names_of ~seen:(n :: seen) b
    | _ -> None in
  (* (what the class has as a value would be the base's) *)
  let read (e : A.expr) =
    (match e.desc with
     | A.Attribute ({ desc = A.Name n; _ }, "__match_args__") ->
       let rec fields ?(seen = []) n = match Hashtbl.find_opt classes n with
         | Some (_, Some b, true) -> own ~seen:(n :: seen) b
         | Some (None, Some b, false) when not (List.mem b (n :: seen)) -> fields ~seen:(n :: seen) b
         | _ -> false
       and own ?(seen = []) n = match Hashtbl.find_opt classes n with
         | Some (Some _, _, _) -> true
         | Some (None, Some b, _) when not (List.mem b (n :: seen)) -> own ~seen:(n :: seen) b
         | _ -> false in
       if fields n then Syntax.Diag.error e.loc "%s.__match_args__ of a dataclass below a class with one of its own is not supported yet" n
     | _ -> ());
    e in
  List.iter (fun s -> ignore (Ctxmgr.map_stmt read s)) body;
  if not (Hashtbl.fold (fun _ (names, _, _) any -> any || names <> None) classes false) then body
  else begin
    let rec pattern (p : A.pattern) = { p with p = (match p.p with
        | A.MatchSequence ps -> A.MatchSequence (List.map pattern ps)
        | A.MatchMapping (ks, ps, rest) -> A.MatchMapping (ks, List.map pattern ps, rest)
        | A.MatchAs (q, n) -> A.MatchAs (Option.map pattern q, n)
        | A.MatchOr ps -> A.MatchOr (List.map pattern ps)
        | A.MatchClass (c, ps, ks, qs) ->
          let ps = List.map pattern ps and qs = List.map pattern qs in
          (match (match c.desc with A.Name n -> names_of n | _ -> None) with
           | Some names when List.length ps <= List.length names -> A.MatchClass (c, [], List.filteri (fun i _ -> i < List.length ps) names @ ks, ps @ qs)
           | _ -> A.MatchClass (c, ps, ks, qs))
        | q -> q) } in
    let rec stmt (s : A.stmt) = match s.s with
      | A.FunctionDef f -> { s with s = A.FunctionDef { f with body = List.map stmt f.body } }
      | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map stmt c.cbody } }
      | A.Match (e, cases) -> { s with s = A.Match (e, List.map (fun (c : A.match_case) -> { c with pattern = pattern c.pattern; mbody = List.map stmt c.mbody }) cases) }
      | _ -> Ast_walk.map_blocks (List.map stmt) s in
    List.map stmt body
  end

(* The body of a clause whose exception is [own]: [n] is given it first, and unbound as the clause ends *)
let clause_name ~top n own at (body : A.stmt list) =
  let set v = { A.sloc = at; s = A.Assign ([ A.mk (A.Name n) at ], A.mk (A.Name v) at) } in
  set own :: (if top && !late_names then body else [ { A.sloc = at; s = A.Try (body, [], [], [ set unbound_name ]) } ])

(* The names a module binds anywhere, a parameter's among them: how many times each *)
let bound_names (body : A.stmt list) =
  let bound = Hashtbl.create 16 in
  let bind n = Hashtbl.replace bound n (1 + Option.value (Hashtbl.find_opt bound n) ~default:0) in
  let args (a : A.arguments) =
    List.iter (fun (x : A.arg) -> bind x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
  let rec expr (e : A.expr) =
    (match e.desc with
     | A.Lambda (a, _) -> args a
     | A.NamedExpr (t, _) -> List.iter bind (target_names t)
     | A.ListComp (_, gs) | A.SetComp (_, gs) | A.GeneratorExp (_, gs) | A.DictComp (_, _, gs) ->
       List.iter (fun (g : A.comprehension) -> List.iter bind (target_names g.target)) gs
     | _ -> ());
    List.iter expr (Ast_walk.children e) in
  let rec stmt (s : A.stmt) =
    List.iter expr (Ast_walk.stmt_exprs s);
    (match s.s with
     | A.FunctionDef f -> bind f.fname; args f.fargs; List.iter stmt f.body
     | A.ClassDef c -> bind c.cname; List.iter stmt c.cbody
     | A.Import _ | A.ImportFrom _ -> List.iter bind (Ast_walk.import_names s)
     | A.Assign (ts, _) -> List.iter (fun t -> List.iter bind (target_names t)) ts
     | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> List.iter bind (target_names t)
     | A.With (items, _) -> List.iter (fun (i : A.withitem) -> Option.iter (fun t -> List.iter bind (target_names t)) i.optional_vars) items
     | A.Try (_, hs, _, _) -> List.iter (fun (h : A.handler) -> Option.iter bind h.hname) hs
     | A.Match (_, cases) -> List.iter (fun (c : A.match_case) -> List.iter bind (Ast_walk.pattern_names c.pattern)) cases
     | _ -> ());
    List.iter (List.iter stmt) (Ast_walk.blocks s) in
  List.iter stmt body;
  bound

(* except E as e, where E is a value that only the run knows (a parameter, a variable, self.errors): such a clause and those after it
   in one that tests the exception:

       except KeyError: a        -->   except KeyError: a
       except errors as e: b           except BaseException as x:
       except OSError: c                   if isinstance(x, errors): e = x; b
                                           elif isinstance(x, OSError): c
                                           else: raise                                   *)
let computed_handlers (body : A.stmt list) =
  (* (a definition of the program's own hides neither name) *)
  let bound = bound_names body in
  let builtin n = if Hashtbl.mem bound n then Context.Hidden.builtin n else n in
  let rec scope ~top vars (body : A.stmt list) =
    let vars = Hashtbl.fold (fun n () acc -> n :: acc) (Ast_walk.assigned_names body) vars in
    let rec computed (e : A.expr) = match e.desc with
      | A.Name n -> List.mem n vars
      | A.Attribute (b, _) -> computed b
      | A.Tuple xs -> List.exists computed xs
      | A.Starred _ | A.Call _ | A.Subscript _ | A.BinOp _ -> true
      | _ -> false in
    let rec stmt (s : A.stmt) = match s.s with
      | A.FunctionDef f ->
        let a = f.fargs in
        let params = List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
        { s with s = A.FunctionDef { f with body = scope ~top:false (params @ vars) f.body } }
      | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map stmt c.cbody } }
      | A.Try (b, hs, o, f) ->
        let rec split before = function
          | ({ A.htype = Some t; _ } as h) :: rest when computed t -> (List.rev before, h :: rest)
          | h :: rest -> split (h :: before) rest
          | [] -> (List.rev before, []) in
        let known, asked = split [] (List.map (fun (h : A.handler) -> { h with hbody = List.map stmt h.hbody }) hs) in
        let hs = match asked with
          | [] -> known
          | first :: _ ->
            let own = Printf.sprintf "_snk_caught_%d_%d" first.hloc.line first.hloc.col in
            let test = List.fold_right (fun (h : A.handler) (orelse : A.stmt list) ->
                let at = match h.hbody with s :: _ -> { s.sloc with A.end_line = s.sloc.line; end_col = s.sloc.col } | [] -> h.hloc in
                let body = match h.hname with Some n -> clause_name ~top n own at h.hbody | None -> h.hbody in
                match h.htype with
                | None -> body
                | Some t ->
                  let e desc = A.mk desc t.loc in
                  [ { A.sloc = h.hloc; s = A.If (e (A.Call (e (A.Name (builtin "isinstance")), [ e (A.Name own); t ], [])), body, orelse) } ])
                asked [ { A.sloc = first.hloc; s = A.Raise (None, None) } ] in
            known @ [ { first with htype = Some (A.mk (A.Name (builtin "BaseException")) first.hloc); hname = Some own; hbody = test } ] in
        { s with s = A.Try (List.map stmt b, hs, List.map stmt o, List.map stmt f) }
      | _ -> Ast_walk.map_blocks (List.map stmt) s in
    List.map stmt body in
  scope ~top:true [] body

(* getattr(x, "__dict__") and getattr(x, "__class__"): the attribute, which the compiler gives; with a value for where there is
   none, object_dict_or of stdlib/_dyn_vars.py. And x.__class__(...), which no object has as a method: type(x)(...) *)
let special_getattrs (body : A.stmt list) =
  let class_called (e : A.expr) = match e.desc with
    | A.Call (({ desc = A.Attribute (x, "__class__"); _ } as f), args, kws) ->
      { e with desc = A.Call ({ f with desc = A.Call ({ f with desc = A.Name (Context.Hidden.builtin "type") }, [ x ], []) }, args, kws) }
    | _ -> e in
  if List.exists (fun s -> Ast_walk.def_name s = Some "getattr") body || Hashtbl.mem (Ast_walk.assigned_names body) "getattr" then List.map (Ctxmgr.map_stmt class_called) body
  else begin
    let used = ref false and dict_or = "_snk_object_dict_or" in
    let body = List.map (Ctxmgr.map_stmt (fun (e : A.expr) -> class_called (match e.desc with
        | A.Call ({ desc = A.Name "getattr"; _ }, [ x; { desc = A.Constant (A.Str ("__dict__" | "__class__" as n)); _ } ], []) -> { e with desc = A.Attribute (x, n) }
        | A.Call ({ desc = A.Name "getattr"; _ }, [ x; { desc = A.Constant (A.Str "__class__"); _ }; { desc = A.Constant _; _ } ], []) -> { e with desc = A.Attribute (x, "__class__") }
        | A.Call (({ desc = A.Name "getattr"; _ } as f), [ x; { desc = A.Constant (A.Str "__dict__"); _ }; d ], []) ->
          used := true;
          { e with desc = A.Call ({ f with desc = A.Name dict_or }, [ x; d ], []) }
        | _ -> e))) body in
    if !used then Syntax.Implicit_import.add ~m:"_dyn_vars" ~as_:dict_or "object_dict_or" body else body
  end

(* except X as e, where the function (or the module's top) binds e elsewhere too: the clause has a name of its own, which e is
   given first and which unbinds e as it ends:

       except X as e: ...   -->   except X as own:
                                      e = own
                                      try: ...
                                      finally: e = <unbound>

   (but not at the prompt's top, where what was typed before was compiled for an e that is bound) *)
let except_names (body : A.stmt list) =
  let rec scope ?(top = false) params (body : A.stmt list) =
    let bound = Hashtbl.create 8 in   (* each name, by the first line that binds it *)
    List.iter (fun n -> Hashtbl.replace bound n 0) params;
    let rec binds (s : A.stmt) =
      (match s.s with
       | A.Assign (ts, _) -> List.iter (target s.sloc.line) ts
       | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) | A.For (t, _, _, _) -> target s.sloc.line t
       | A.With (items, _) -> List.iter (fun (i : A.withitem) -> Option.iter (target s.sloc.line) i.optional_vars) items
       | _ -> ());
      List.iter (List.iter binds) (Ast_walk.blocks s)
    and target line t = List.iter (fun n -> if not (Hashtbl.mem bound n) then Hashtbl.replace bound n line) (Ast_walk.target_names t) in
    List.iter binds body;
    (* ([inside]: the names of the clauses around it that are given so) *)
    let rec stmt ?(inside = []) (s : A.stmt) = match s.s with
      | A.FunctionDef f -> { s with s = A.FunctionDef { f with body = scope (params_of f.fargs) f.body } }
      | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map (fun s -> stmt s) c.cbody } }
      | A.Try (b, hs, o, f) ->
        let blocks ?(inside = inside) b = List.map (stmt ~inside) b in
        let handler (h : A.handler) = match h.hname with
          (* (in a function, the checker does the same for a name bound before the clause, and not again in it, by a clause there neither) *)
          | Some n when Hashtbl.mem bound n && (top || Hashtbl.find bound n > h.hloc.line || Hashtbl.mem (Ast_walk.assigned_names h.hbody) n
                                                || Hashtbl.mem (Ast_walk.handler_names h.hbody) n || List.mem n inside) ->
            let own = Printf.sprintf "_snk_except_%d_%d" h.hloc.line h.hloc.col in
            let at = match h.hbody with s :: _ -> { s.sloc with A.end_line = s.sloc.line; end_col = s.sloc.col } | [] -> h.hloc in
            { h with hname = Some own; hbody = clause_name ~top n own at (blocks ~inside:(n :: inside) h.hbody) }
          | _ -> { h with hbody = blocks h.hbody } in
        { s with s = A.Try (blocks b, List.map handler hs, blocks o, blocks f) }
      | _ -> Ast_walk.map_blocks (List.map (stmt ~inside)) s in
    List.map (fun s -> stmt s) body
  and params_of (a : A.arguments) =
    List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
  scope ~top:true [] body

(* A lambda with *args, **kwargs or parameters by keyword alone: a def before the statement it is in,

       bus.on("x", lambda who, **k: who)   -->   def _snk_lambda_3_12(who, **k): return who
                                                 bus.on("x", _snk_lambda_3_12)

   but in a comprehension or another lambda, whose names it may read, and in a class body: those stay errors, and so does one with a
   default that is evaluated where the statement evaluates something else before it, or may not come to it, or comes to it again. *)
let starred_lambdas (body : A.stmt list) =
  let starred (a : A.arguments) = a.vararg <> None || a.kwarg <> None || a.kwonlyargs <> [] in
  let rec constant (e : A.expr) = match e.desc with
    | A.Constant _ -> true
    | A.UnaryOp (_, x) -> constant x
    | A.Tuple xs -> List.for_all constant xs
    | _ -> false in
  let defaults (a : A.arguments) = a.defaults @ List.filter_map Fun.id a.kw_defaults in
  let first = Hashtbl.create 2 in   (* (those that the statement comes to before it runs anything, by their places) *)
  let evaluated (e : A.expr) =
    let quiet = ref true in
    let rec ev (e : A.expr) = match e.desc with
      | A.Constant _ | A.Name _ -> ()
      | A.Lambda (a, _) ->
        if !quiet then Hashtbl.replace first e.loc ();
        if not (List.for_all constant (defaults a)) then quiet := false
      | A.Attribute (x, _) | A.Starred x -> ev x
      | A.List xs | A.Tuple xs -> List.iter ev xs
      | A.Call (f, args, kws) -> ev f; List.iter ev args; List.iter (fun (k : A.keyword) -> ev k.value) kws; quiet := false
      | _ -> quiet := false in
    ev e in
  let evaluated_first (s : A.stmt) = match s.s with
    | A.Expr e | A.Return (Some e) | A.Assign (_, e) | A.AnnAssign (_, _, Some e, _) | A.If (e, _, _) | A.For (_, e, _, _) -> evaluated e
    | _ -> () in
  let hoisted (e : A.expr) a = starred a && (Hashtbl.mem first e.loc || List.for_all constant (defaults a)) in
  let kept = Hashtbl.create 2 in   (* (those in a comprehension, a lambda or a class body, by their places) *)
  let rec look within (e : A.expr) =
    let within = within || (match e.desc with A.ListComp _ | A.SetComp _ | A.DictComp _ | A.GeneratorExp _ -> true | _ -> false) in
    (match e.desc with A.Lambda _ when within -> Hashtbl.replace kept e.loc () | _ -> ());
    List.iter (look (within || (match e.desc with A.Lambda _ -> true | _ -> false))) (Ast_walk.children e) in
  let rec stmt ~in_class (s : A.stmt) : A.stmt list =
    let made = ref [] in
    let expr (e : A.expr) : A.expr = match e.desc with
      | A.Lambda (fargs, value) when hoisted e fargs && not (Hashtbl.mem kept e.loc) ->
        let fname = Printf.sprintf "_snk_lambda_%d_%d" e.loc.line e.loc.col in
        let at = { s.sloc with A.col = s.sloc.col + 3 + List.length !made } in
        Ctxmgr.name_source fname at.line "<lambda>";
        made := { A.sloc = at; s = A.FunctionDef { A.fname; fargs; body = [ { A.sloc = value.loc; s = A.Return (Some value) } ]; decorators = []; returns = None;
                                                   type_params = []; is_async = false } } :: !made;
        { e with desc = A.Name fname }
      | _ -> e in
    (* the statements in it first: what is left of theirs is kept *)
    let s, own = match s.s with
      | A.FunctionDef f ->
        ({ s with s = A.FunctionDef { f with body = List.concat_map (stmt ~in_class:false) f.body } },
         f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults)
      | A.ClassDef c -> ({ s with s = A.ClassDef { c with cbody = List.concat_map (stmt ~in_class:true) c.cbody } }, c.cdecorators)
      | _ -> (Ast_walk.map_blocks (List.concat_map (stmt ~in_class)) s, Ast_walk.own_exprs s) in
    List.iter (look in_class) own;
    evaluated_first s;
    let s = if in_class then s else Ctxmgr.map_stmt expr s in
    List.rev !made @ [ s ] in
  List.concat_map (stmt ~in_class:false) body
