(* SPDX-License-Identifier: MIT *)
(* __setattr__, __delattr__ and __getattribute__ of dynamic code's classes, which CPython calls for each o.x = v, del o.x and o.x:

       class A:                                  class A:
           def __setattr__(self, n, v):              def _snk_set_attr(self, n, v):
               super().__setattr__(n, v)                 put(self, n, v)          (the runtimes' own store)
           def f(self): self.x = 1                   def f(self): self._snk_set_attr("x", 1)
       a.y = b                                   if sets(a): a._snk_set_attr("y", b)
                                                 else: a.y = b

   (put, sets, gets and the others: stdlib/_dyn_attributes.py). Which classes have them is known by their names, over the program's
   modules: an object of a class with one above it is asked always, one of a class with one below it, or of a class that is not known,
   where it is such an object. A program without these methods is as it is written. A module that defines one after another has read its
   name brings the program to be loaded again (Several_bases.found). *)

module A = Ast
module W = Ast_walk

let own_module = "_dyn_attributes"
let hidden n = "_snk_of_attributes_" ^ n

(* (a __getattr__ below a __getattribute__ is asked where that one has raised AttributeError) *)
let methods = [ ("__setattr__", "_snk_set_attr"); ("__delattr__", "_snk_del_attr"); ("__getattribute__", "_snk_get_attribute") ]
let late = ("__getattr__", "_snk_get_attr")

(* The classes with one of [methods] in their bodies, each with those. Lifetime: one program *)
let known : (string, string) Hashtbl.t = Hashtbl.create 8
(* A class, each base's name. Lifetime: one program *)
let parents : (string, string) Hashtbl.t = Hashtbl.create 16
(* The names that the modules' tops bind to values. Lifetime: one program *)
let values : (string, unit) Hashtbl.t = Hashtbl.create 16
let forget () = Hashtbl.reset known; Hashtbl.reset parents; Hashtbl.reset values

let any m = Hashtbl.fold (fun _ x found -> found || x = m) known false
let above m c =
  let rec up seen c = if List.mem c seen then false else
      List.mem m (Hashtbl.find_all known c) || List.exists (up (c :: seen)) (Hashtbl.find_all parents c) in
  up [] c
let derives d c =
  let rec up seen d = if List.mem d seen then false else d = c || List.exists (up (d :: seen)) (Hashtbl.find_all parents d) in
  up [] d
let below m c = Hashtbl.fold (fun d x found -> found || (x = m && derives d c)) known false

type asked = Always | Maybe | Never

(* (built-in classes, whose methods of these names are object's) *)
let is_builtin (o : A.expr) = match o.desc with
  | A.Name ("object" | "dict" | "list" | "set" | "frozenset" | "tuple" | "int" | "float" | "str" | "bytes" | "Exception" | "BaseException") -> true
  | _ -> false

let is_dunder n = String.starts_with ~prefix:"__" n && String.ends_with ~suffix:"__" n
let is_hidden n = String.starts_with ~prefix:"_snk_" n

let note (m : A.module_) name_of =
  let add t k v = if not (List.mem v (Hashtbl.find_all t k)) then begin
      Hashtbl.add t k v;
      if Hashtbl.length known > 0 then Several_bases.found := true
    end in
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.ClassDef c ->
       if not (Hashtbl.mem parents c.cname) then add parents c.cname "";
       List.iter (fun b -> Option.iter (add parents c.cname) (name_of b)) c.bases;
       List.iter (fun (b : A.stmt) ->
           let binds n = if List.mem_assoc n methods then add known c.cname n in
           match b.s with
           | A.FunctionDef f -> binds f.fname
            | _ -> ()) c.cbody;
       List.iter stmt c.cbody
     | A.FunctionDef f -> List.iter stmt f.body
     | _ -> ());
    List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt m.body;
  Hashtbl.iter (fun n () -> if not (Hashtbl.mem values n) then begin
      Hashtbl.replace values n ();
      if Hashtbl.length known > 0 then Several_bases.found := true
    end) (W.assigned_names m.body)

(* Where a statement is: the class whose method is read, and the name there of its object; the class's own first parameter (cls) *)
type place = { cls : string option; me : string option; its_class : string option }

(* __getattr__ = dict.get in a class's body, and so for the others: a def that calls it *)
let written_out (c : A.classdef) : A.classdef =
  let defs = List.filter_map (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> Some f.fname | _ -> None) c.cbody in
  let inside = W.assigned_names c.cbody in
  let one (s : A.stmt) = match s.s with
    | A.Assign ([ { desc = A.Name h; _ } ], v) when h = fst late || List.mem_assoc h methods ->
      let at i = { s.sloc with A.end_col = s.sloc.end_col; col = s.sloc.col + i } in
      let e d = A.mk d v.loc in
      let params = "self" :: (match h with "__setattr__" -> [ "name"; "value" ] | _ -> [ "name" ]) in
      let given = List.map (fun n -> e (A.Name n)) params in
      let call = match v.desc with
        | A.Name m when List.mem m defs -> Some (e (A.Call (e (A.Attribute (List.hd given, m)), List.tl given, [])))
        | A.Name m when not (Hashtbl.mem inside m) -> Some (e (A.Call (v, given, [])))
        | A.Attribute ({ desc = A.Name _; _ }, _) | A.Lambda _ -> Some (e (A.Call (v, given, [])))
        | _ -> None in
      (match call with
       | None -> Diag.error s.sloc "%s given as a class attribute that is no function's name is not supported yet: write a def" h
       | Some call ->
         { s with s = A.FunctionDef { A.fname = h; decorators = []; returns = None; type_params = []; is_async = false;
             fargs = { posonlyargs = []; args = List.map (fun n -> { A.name = n; annotation = None; aloc = at 1 }) params; vararg = None;
                       kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] };
             body = [ { A.sloc = s.sloc; s = A.Return (Some call) } ] } })
    | _ -> s in
  { c with cbody = List.map one c.cbody }

(* t: T = field(init=False), where the __post_init__ of a frozen dataclass sets it by object.__setattr__(self, "t", v) at every call *)
let set_after (c : A.classdef) : A.classdef =
  let given = List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef ({ fname = "__post_init__"; _ } as f) ->
        List.filter_map (fun (s : A.stmt) -> match s.s with
            | A.Expr { desc = A.Call ({ desc = A.Attribute (o, "__setattr__"); _ }, args, []); _ } ->
              (match o.desc, args with
               | A.Name "object", [ _; { desc = A.Constant (A.Str n); _ }; _ ] | A.Call ({ desc = A.Name "super"; _ }, _, _), [ { desc = A.Constant (A.Str n); _ }; _ ] -> Some n
               | _ -> None)
            | _ -> None) f.body
      | _ -> []) c.cbody in
  if given = [] then c
  else { c with cbody = List.map (fun (s : A.stmt) -> match s.s with
      | A.AnnAssign (({ desc = A.Name n; _ } as t), a, Some ({ desc = A.Call (f, [], kws); loc } as v), simple)
        when List.mem n given && List.exists (fun (k : A.keyword) -> k.arg = Some "init" && k.value.desc = A.Constant (A.Bool false)) kws
          && not (List.exists (fun (k : A.keyword) -> List.mem k.arg [ Some "default"; Some "default_factory" ]) kws) ->
        { s with s = A.AnnAssign (t, { a with desc = A.Name "object" }, Some { v with desc = A.Call (f, [], kws @ [ { A.arg = Some "default"; value = A.mk (A.Constant A.None_) loc; kloc = loc } ]) }, simple) }
      | _ -> s) c.cbody }

(* def __post_init__(self, k), k: InitVar[int] in the class: k has that hint *)
let init_vars (c : A.classdef) : A.classdef =
  let hints = List.filter_map (fun (s : A.stmt) -> match s.s with
      | A.AnnAssign ({ desc = A.Name n; _ }, { desc = A.Subscript ({ desc = A.Name "InitVar" | A.Attribute (_, "InitVar"); _ }, t); _ }, _, _) -> Some (n, t)
      | _ -> None) c.cbody in
  if hints = [] then c
  else { c with cbody = List.map (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef ({ fname = "__post_init__"; fargs = { posonlyargs = []; args = self :: params; _ } as a; _ } as f) when List.length params = List.length hints ->
        let params = List.map2 (fun (p : A.arg) (_, t) -> if p.annotation = None then { p with annotation = Some t } else p) params hints in
        { s with s = A.FunctionDef { f with fargs = { a with args = self :: params } } }
      | _ -> s) c.cbody }

let rec with_defs (s : A.stmt) : A.stmt = match s.s with
  | A.ClassDef c -> let c = init_vars (set_after (written_out c)) in { s with s = A.ClassDef { c with cbody = List.map with_defs c.cbody } }
  | A.FunctionDef f -> { s with s = A.FunctionDef { f with body = List.map with_defs f.body } }
  | _ -> W.map_blocks (List.map with_defs) s

let module_ (m : A.module_) : A.module_ =
  let m = { A.body = List.map with_defs m.body } in
  let imported = Hashtbl.create 8 and modules = Hashtbl.create 8 in
  let rec find (s : A.stmt) =
    (match s.s with
     | A.ImportFrom (_, als, _) -> List.iter (fun (a : A.alias) -> Hashtbl.replace imported (Option.value a.asname ~default:a.aname) a.aname) als
     | A.Import als ->
       List.iter (fun (a : A.alias) -> Hashtbl.replace modules (match a.asname with Some n -> n | None -> List.hd (String.split_on_char '.' a.aname)) ()) als
     | A.FunctionDef f -> List.iter find f.body
     | A.ClassDef c -> List.iter find c.cbody
     | _ -> ());
    List.iter (List.iter find) (W.blocks s) in
  List.iter find m.body;
  let name_of (e : A.expr) = match e.desc with
    | A.Name n -> Some (Option.value (Hashtbl.find_opt imported n) ~default:n)
    | A.Attribute ({ desc = A.Name _; _ }, n) -> Some n
    | A.Subscript ({ desc = A.Name n; _ }, _) -> Some (Option.value (Hashtbl.find_opt imported n) ~default:n)
    | _ -> None in
  note m name_of;
  let called = ref false in   (* object.__setattr__(o, n, v), in a program without a __setattr__ of its own too *)
  let look (e : A.expr) = (match e.desc with A.Attribute (_, h) when List.mem_assoc h methods -> called := true | _ -> ()); e in
  if Hashtbl.length known = 0 then List.iter (fun s -> ignore (Ctxmgr.map_stmt look s)) m.body;
  if Hashtbl.length known = 0 && not !called then m
  else begin
    let sets = any "__setattr__" and dels = any "__delattr__" and gets = any "__getattribute__" in
    let used = Hashtbl.create 4 and k = ref 0 in
    let own at f args = Hashtbl.replace used f (); A.mk (A.Call (A.mk (A.Name (hidden f)) at, args, [])) at in
    let str at x = A.mk (A.Constant (A.Str x)) at in
    let class_named (e : A.expr) = match name_of e with Some n when Hashtbl.mem parents n -> Some n | _ -> None in
    let asked at_ h (o : A.expr) = match o.desc with
      | A.Name n when at_.me = Some n ->
        (match at_.cls with Some c when above h c -> Always | Some c when below h c -> Maybe | _ -> Never)
      | A.Name n when at_.its_class = Some n || n = "cls" || Hashtbl.mem modules n || class_named o <> None -> Never
      (* (what a module has is a value of its own, a class, a function or a module) *)
      | A.Name n when (match Hashtbl.find_opt imported n with Some x -> not (Hashtbl.mem values x) | None -> false) -> Never
      | A.Attribute (_, n) when (match W.dotted_parts o with Some (r :: _) -> Hashtbl.mem modules r | _ -> false) && not (Hashtbl.mem values n) -> Never
      | A.Constant _ | A.JoinedStr _ | A.List _ | A.Tuple _ | A.Dict _ | A.Set _ | A.ListComp _ | A.SetComp _ | A.DictComp _ | A.GeneratorExp _ | A.Lambda _ -> Never
      | A.Call ({ desc = A.Name ("super" | "type"); _ }, _, _) -> Never
      | _ -> Maybe in
    (* what a descriptor's property keeps in the object, whose store the program does not see (Descriptors) *)
    let is_kept x = String.starts_with ~prefix:Descriptors.cached_prefix x in
    let calls_super = Hashtbl.create 4 in
    let rec note_super (s : A.stmt) =
      (match s.s with
       | A.ClassDef c ->
         let look (e : A.expr) = (match e.desc with
             | A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, _, _); _ }, h) when List.mem_assoc h methods -> Hashtbl.replace calls_super c.cname s.sloc
             | _ -> ()); e in
         List.iter (fun s -> ignore (Ctxmgr.map_stmt look s)) c.cbody;
         List.iter note_super c.cbody
       | A.FunctionDef f -> List.iter note_super f.body
       | _ -> ());
      List.iter (List.iter note_super) (W.blocks s) in
    List.iter note_super m.body;
    (* a class beside which another one with the methods stands in the order of a class below both: its super() may be that one's, so
       that they have a base with object's *)
    let beside c =
      let inner d = Hashtbl.fold (fun o _ found -> found || (o <> c && derives d o && not (derives o c) && not (derives c o))) known false in
      Hashtbl.mem calls_super c && Hashtbl.fold (fun d _ found -> found || (d <> c && derives d c && inner d)) parents false in
    let rooted c = beside c && List.for_all (fun b -> b = "" || b = "object") (Hashtbl.find_all parents c) in
    let is_super (e : A.expr) = match e.desc with A.Call ({ desc = A.Name "super"; _ }, _, []) -> true | _ -> false in
    let call_method (e : A.expr) (o : A.expr) h args = { e with desc = A.Call (A.mk (A.Attribute (o, List.assoc h methods)) e.loc, args, []) } in
    let arity = function "__setattr__" -> 2 | _ -> 1 in
    (* what object's own does, of an object *)
    let own_plain h = match h with "__setattr__" -> "put" | "__delattr__" -> "remove_plain" | _ -> "get_plain" in
    let plain (e : A.expr) h args = own e.loc (own_plain h) args in
    let plain_value (e : A.expr) h = Hashtbl.replace used (own_plain h) (); { e with desc = A.Name (hidden (own_plain h)) } in
    let expr at_ (e : A.expr) : A.expr =
      Ctxmgr.map_expr (fun (e : A.expr) -> match e.desc with
          | A.Call ({ desc = A.Attribute (o, h); _ }, args, []) when List.mem_assoc h methods ->
            let n = List.length args in
            let of_class c self_ args = if above h c then call_method e self_ h args else plain e h args in
            if is_super o && n = arity h then
              match at_.cls, at_.me with
              | Some c, Some me ->
                if List.exists (above h) (Hashtbl.find_all parents c) || rooted c then call_method e o h args else plain e h (A.mk (A.Name me) e.loc :: args)
              | _ -> e
            else if n = arity h + 1 then
              (match (), class_named o with
               | _ when is_builtin o -> plain e h args
               | _, Some c -> of_class c o args
               | _ -> e)
            else if n = arity h && not (is_builtin o) then
              (match asked at_ h o with
               | Always -> call_method e o h args
               | _ -> own e.loc (match h with "__setattr__" -> "store" | "__delattr__" -> "remove" | _ -> "get") (o :: args))
            else e
          (* (as a value) *)
          | A.Attribute (o, h) when List.mem_assoc h methods && not (is_super o) ->
            (match (), class_named o with
             | _ when is_builtin o -> plain_value e h
             | _, Some c -> if above h c then { e with desc = A.Attribute (o, List.assoc h methods) } else plain_value e h
             | _ -> e)
          | A.Call ({ desc = A.Name "setattr"; _ }, ([ o; n; v ] as args), []) when sets ->
            (match asked at_ "__setattr__" o with Always -> call_method e o "__setattr__" [ n; v ] | Maybe -> own e.loc "store" args | Never -> e)
          | A.Call ({ desc = A.Name "delattr"; _ }, ([ o; n ] as args), []) when dels ->
            (match asked at_ "__delattr__" o with Always -> call_method e o "__delattr__" [ n ] | Maybe -> own e.loc "remove" args | Never -> e)
          | A.Call ({ desc = A.Name "getattr"; _ }, (o :: _ as args), []) when gets && asked at_ "__getattribute__" o <> Never -> own e.loc "get" args
          | A.Call ({ desc = A.Name "hasattr"; _ }, ([ o; _ ] as args), []) when gets && asked at_ "__getattribute__" o <> Never -> own e.loc "has" args
          | A.Attribute (o, x) when gets && not (is_hidden x) && not (is_super o) ->
            (match asked at_ "__getattribute__" o with
             | Always -> own e.loc "get" [ o; str e.loc x ]
             | Maybe when is_dunder x -> e
             | Maybe -> (match o.desc with
                 | A.Name _ -> { e with desc = A.IfExp (own e.loc "gets" [ o ], own e.loc "get" [ o; str e.loc x ], e) }
                 | _ -> own e.loc "get" [ o; str e.loc x ])
             | Never -> e)
          | _ -> e) e in
    let temp at = incr k; A.mk (A.Name (Printf.sprintf "_snk_kept_%d" !k)) at in
    let st s s' = { s with A.s = s' } in
    let simple (e : A.expr) = match e.desc with A.Name _ | A.Constant _ -> true | _ -> false in
    let keep s (e : A.expr) = if simple e then ([], e) else let t = temp e.loc in ([ st s (A.Assign ([ t ], e)) ], t) in
    (* t = v, t an attribute, v a name or a constant *)
    let store at_ s (t : A.expr) (o : A.expr) x v how =
      let o = expr at_ o in
      let first, o = keep s o in
      let hook = st s (A.Expr (call_method t o "__setattr__" [ str t.loc x; v ])) in
      match how with
      | Always -> first @ [ hook ]
      (* (no field of the class: vars() has them in the order they were set, in an object of the class below too) *)
      | Maybe when (match o.desc with A.Name n -> at_.me = Some n | _ -> false) -> [ st s (A.Expr (own t.loc "store" [ o; str t.loc x; v ])) ]
      | _ -> first @ [ st s (A.If (own t.loc "sets" [ o ], [ hook ], [ st s (A.Assign ([ { t with desc = A.Attribute (o, x) } ], v)) ])) ] in
    (* a target: as it is evaluated, or a name for the value of each attribute that is stored after it *)
    let rec target at_ s (t : A.expr) : A.expr * A.stmt list = match t.desc with
      | A.Attribute (o, x) ->
        let how = if sets && not (is_kept x) then asked at_ "__setattr__" o else Never in
        if how = Never then ({ t with desc = A.Attribute (expr at_ o, x) }, []) else let v = temp t.loc in (v, store at_ s t o x v how)
      | A.Subscript (o, i) -> ({ t with desc = A.Subscript (expr at_ o, expr at_ i) }, [])
      | A.Starred x -> let x, after = target at_ s x in ({ t with desc = A.Starred x }, after)
      | A.Tuple xs -> let xs = List.map (target at_ s) xs in ({ t with desc = A.Tuple (List.map fst xs) }, List.concat_map snd xs)
      | A.List xs -> let xs = List.map (target at_ s) xs in ({ t with desc = A.List (List.map fst xs) }, List.concat_map snd xs)
      | _ -> (t, []) in
    let rec stmt at_ (s : A.stmt) : A.stmt list =
      let x = expr at_ and xo = Option.map (expr at_) and b = List.concat_map (stmt at_) in
      let hooked (t : A.expr) = sets && (match t.desc with A.Attribute (_, x) when is_kept x -> false | A.Attribute (o, _) -> asked at_ "__setattr__" o <> Never | _ -> false) in
      match s.s with
      | A.ClassDef c ->
        let cls = Some c.cname in
        let family h = above h c.cname in
        if family "__setattr__" && List.exists (fun (d : A.expr) ->
            match (match d.desc with A.Call (f, _, _) -> f | _ -> d).desc with A.Name "dataclass" | A.Attribute (_, "dataclass") -> true | _ -> false) c.cdecorators then
          Diag.error s.sloc "a dataclass with a __setattr__ of its own or of a base class is not supported yet: its __init__ would not call it";
        let above_all = List.exists (fun h -> List.exists (above h) (Hashtbl.find_all parents c.cname)) (List.map fst methods) in
        if beside c.cname && not above_all && not (rooted c.cname) then
          Diag.error s.sloc "super().__setattr__() (or __delattr__, __getattribute__) of %s, beside which another class with the method stands, is not supported yet" c.cname;
        let c = if not (rooted c.cname) then c else (Hashtbl.replace used "Root" (); { c with bases = [ A.mk (A.Name (hidden "Root")) s.sloc ] }) in
        let renamed n =
          let n' = if n = fst late && family "__getattribute__" then Some (snd late) else List.assoc_opt n methods in
          Option.iter (fun n' -> Hashtbl.replace Diag.shown_names n' n) n';
          n' in
        let cbody = List.concat_map (fun (s : A.stmt) -> match s.s with
            | A.FunctionDef f ->
              let decorated n = List.exists (fun (d : A.expr) -> d.desc = A.Name n) f.decorators in
              let first = match f.fargs.posonlyargs @ f.fargs.args with (a : A.arg) :: _ -> Some a.name | [] -> None in
              let of_class = decorated "classmethod" || List.mem f.fname [ "__new__"; "__init_subclass__"; "__class_getitem__" ] in
              let place = if decorated "staticmethod" then { cls; me = None; its_class = None }
                else if of_class then { cls; me = None; its_class = first } else { cls; me = first; its_class = None } in
              Option.iter (fun n -> Ctxmgr.name_source n s.sloc.line f.fname) (renamed f.fname);
              [ { s with s = A.FunctionDef (def at_ place { f with fname = Option.value (renamed f.fname) ~default:f.fname }) } ]
            | _ -> stmt { at_ with cls } s) c.cbody in
        [ st s (A.ClassDef { c with cbody; bases = List.map x c.bases; cdecorators = List.map x c.cdecorators }) ]
      | A.FunctionDef f ->
        let mine = List.map (fun (a : A.arg) -> a.name) (f.fargs.posonlyargs @ f.fargs.args @ f.fargs.kwonlyargs @ Option.to_list f.fargs.vararg @ Option.to_list f.fargs.kwarg) in
        let still = function Some n when List.mem n mine -> None | n -> n in
        [ st s (A.FunctionDef (def at_ { at_ with me = still at_.me; its_class = still at_.its_class } f)) ]
      | A.Assign ([ ({ desc = A.Attribute (o, n); _ } as t) ], v) when hooked t ->
        let first, v = keep s (x v) in
        first @ store at_ s t o n v (asked at_ "__setattr__" o)
      | A.Assign (ts, v) ->
        if List.exists hooked ts && List.length ts > 1 then begin
          let first, v = keep s (x v) in
          first @ List.concat_map (fun t -> stmt at_ (st s (A.Assign ([ t ], v)))) ts
        end
        else
          let ts = List.map (target at_ s) ts in
          st s (A.Assign (List.map fst ts, x v)) :: List.concat_map snd ts
      | A.AnnAssign (({ desc = A.Attribute (o, n); _ } as t), _, Some v, _) when hooked t && (asked at_ "__setattr__" o = Always || (match o.desc with A.Name n -> at_.me <> Some n | _ -> true)) ->
        stmt at_ (st s (A.Assign ([ { t with desc = A.Attribute (o, n) } ], v)))
      | A.AnnAssign (({ desc = A.Attribute (o, n); _ } as t), _, Some v, _) when hooked t ->
        let first, v = keep s (x v) in
        first @ store at_ s t o n v Maybe
      | A.AnnAssign (t, a, v, simple) -> [ st s (A.AnnAssign (fst (target { at_ with me = None; its_class = at_.me } s t), a, xo v, simple)) ]
      | A.AugAssign (({ desc = A.Attribute (o, n); _ } as t), op, v) when hooked t || (gets && asked at_ "__getattribute__" o <> Never) ->
        let first, o' = keep s (x o) in
        let was = temp t.loc in
        (* (an object that a name holds has the class that it has by its first name) *)
        let how h = asked at_ h o in
        let read = match (if gets then how "__getattribute__" else Never) with
          | Never -> { t with desc = A.Attribute (o', n) }
          | _ -> own t.loc "get" [ o'; str t.loc n ] in
        first @ [ st s (A.Assign ([ was ], read)); st s (A.AugAssign (was, op, x v)) ]
        @ (match (if sets then how "__setattr__" else Never) with
            | Never -> [ st s (A.Assign ([ { t with desc = A.Attribute (o', n) } ], was)) ]
            | h -> store { at_ with me = None; its_class = None } s t o' n was h)
      | A.AugAssign (t, op, v) -> [ st s (A.AugAssign (fst (target at_ s t), op, x v)) ]
      | A.Delete ts when dels && List.exists (fun (t : A.expr) -> match t.desc with A.Attribute (o, _) -> asked at_ "__delattr__" o <> Never | _ -> false) ts ->
        List.concat_map (fun (t : A.expr) -> match t.desc with
            | A.Attribute (o, n) ->
              let how = asked at_ "__delattr__" o in
              let first, o = keep s (x o) in
              let hook = st s (A.Expr (call_method t o "__delattr__" [ str t.loc n ])) and own_ = st s (A.Delete [ { t with desc = A.Attribute (o, n) } ]) in
              first @ [ (match how with Always -> hook | Never -> own_ | Maybe -> st s (A.If (own t.loc "dels" [ o ], [ hook ], [ own_ ]))) ]
            | _ -> [ st s (A.Delete [ fst (target at_ s t) ]) ]) ts
      | A.Delete ts -> [ st s (A.Delete (List.map (fun (t : A.expr) -> match t.desc with
          | A.Attribute (o, n) -> { t with desc = A.Attribute (x o, n) } | A.Subscript (o, i) -> { t with desc = A.Subscript (x o, x i) } | _ -> t) ts)) ]
      | A.For (t, it, body, o) -> let t, first = target at_ s t in [ st s (A.For (t, x it, first @ b body, b o)) ]
      | A.With (items, body) ->
        let first = ref [] in
        let items = List.map (fun (i : A.withitem) ->
            { A.context_expr = x i.context_expr; optional_vars = Option.map (fun t -> let t, after = target at_ s t in first := !first @ after; t) i.optional_vars }) items in
        [ st s (A.With (items, !first @ b body)) ]
      | A.Expr { desc = A.Call ({ desc = A.Name "setattr"; _ }, [ ({ desc = A.Name _; _ } as o); n; v ], []); _ } when sets && asked at_ "__setattr__" o = Maybe ->
        let n_first, n = keep s (x n) in
        let v_first, v = keep s (x v) in
        let e = match s.s with A.Expr e -> e | _ -> o in
        n_first @ v_first
        @ [ st s (A.If (own e.loc "sets" [ o ], [ st s (A.Expr (call_method e o "__setattr__" [ n; v ])) ],
                        [ st s (A.Expr { e with desc = A.Call (A.mk (A.Name "setattr") e.loc, [ o; n; v ], []) }) ])) ]
      | A.Return v -> [ st s (A.Return (xo v)) ]
      | A.Expr e -> [ st s (A.Expr (x e)) ]
      | A.While (c, x', y) -> [ st s (A.While (x c, b x', b y)) ]
      | A.If (c, x', y) -> [ st s (A.If (x c, b x', b y)) ]
      | A.Raise (p, q) -> [ st s (A.Raise (xo p, xo q)) ]
      | A.Try (p, hs, o, fin) -> [ st s (A.Try (b p, List.map (fun (h : A.handler) -> { h with hbody = b h.hbody }) hs, b o, b fin)) ]
      | A.Assert (p, q) -> [ st s (A.Assert (x p, xo q)) ]
      | A.Match (p, cases) -> [ st s (A.Match (x p, List.map (fun (c : A.match_case) -> { c with guard = xo c.guard; mbody = b c.mbody }) cases)) ]
      | A.Import _ | A.ImportFrom _ | A.Global _ | A.Nonlocal _ | A.Pass | A.Break | A.Continue -> [ s ]
    and def at_ inside (f : A.funcdef) =
      let args = { f.fargs with defaults = List.map (expr at_) f.fargs.defaults; kw_defaults = List.map (Option.map (expr at_)) f.fargs.kw_defaults } in
      { f with fargs = args; decorators = List.map (expr at_) f.decorators; body = List.concat_map (stmt inside) f.body } in
    let body = List.concat_map (stmt { cls = None; me = None; its_class = None }) m.body in
    { A.body = Hashtbl.fold (fun f () body -> Implicit_import.add ~m:own_module ~as_:(hidden f) f body) used body }
  end
