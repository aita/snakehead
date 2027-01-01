(* SPDX-License-Identifier: MIT *)
(* __new__ in a class of dynamic code. An object is made and given its fields in one step here, so a class with a __new__, and every
   class above and below it, has the steps apart, as methods:

       class C(B):                                class C(B):
           def __new__(cls, x):                       @classmethod
               o = super().__new__(cls)               def _snk_new_C(cls, x):
               return o                                   o = cls._snk_blank()
                                                          return o
           def __init__(self, x):                     def _snk_init_C(self, x):
               super().__init__()                         self._snk_init_B()
                                                      @classmethod
                                                      def _snk_new(cls, *a, **k): return cls._snk_new_C( *a, **k)
                                                      def _snk_init(self, *a, **k): self._snk_init_C( *a, **k)
                                                      @classmethod
                                                      def _snk_blank(cls, *a, **k): return blank(cls)   # (an error with a or k)
                                                      @classmethod
                                                      def _snk_make(cls, *a, **k):
                                                          o = cls._snk_new( *a, **k)
                                                          if isinstance(o, C): o._snk_init( *a, **k)
                                                          return o

   A call of the class, by its name or as a value, is a call of _snk_make (Check, and the runtimes' call of a type object); the
   methods with the class's name are of that class alone (the parameters of one below it may be others), and the
   classes have no __init__ any more. blank() is the one of pickle's: an object without a field set.

   Below a built-in type whose values never change (class C(int)) _snk_blank takes what int.__new__ does, and gives the object its
   value of it (stdlib/_dyn_values.py's _snk_start).

   Not where a class of the family is one the compiler reads itself (a dataclass, an Enum, a class below another built-in or another
   module's). *)

module A = Ast
module W = Ast_walk

let make = "_snk_make" and new_ = "_snk_new" and init = "_snk_init" and blank = "_snk_blank" and no_args = "_snk_no_args"

let blank_object = "_snk_blank_object"

let args_of (a : A.arguments) = a.posonlyargs @ a.args

let held_kinds = [ "int"; "float"; "str"; "bytes"; "tuple"; "frozenset" ]

let module_ (m : A.module_) : A.module_ =
  let classes = List.filter_map (fun (s : A.stmt) -> match s.s with A.ClassDef c -> Some (c.cname, c) | _ -> None) m.body in
  let method_ (c : A.classdef) n = List.find_map (fun (s : A.stmt) -> match s.s with A.FunctionDef f when f.fname = n -> Some f | _ -> None) c.cbody in
  if not (List.exists (fun (_, c) -> method_ c "__new__" <> None) classes) then m
  else begin
    let base (c : A.classdef) = List.find_map (fun (b : A.expr) -> match b.desc with A.Name "object" -> None | _ -> Some b) c.bases in
    let above (c : A.classdef) = match base c with
      | None -> `Top
      | Some { desc = A.Name b; _ } when List.mem_assoc b classes -> `Class (List.assoc b classes)
      | Some { desc = A.Name b | A.Subscript ({ desc = A.Name b; _ }, _); _ } when List.mem b held_kinds && not (Implicit_import.binds b m.body) -> `Held b
      | Some _ -> `Other in
    let rec root (c : A.classdef) = match above c with `Class b when b.cname <> c.cname -> root b | `Top | `Held _ -> Some c.cname | _ -> None in
    let rec held (c : A.classdef) = match above c with `Class b when b.cname <> c.cname -> held b | `Held b -> Some b | _ -> None in
    let roots = Hashtbl.create 4 in
    List.iter (fun (_, c) -> if method_ c "__new__" <> None then Option.iter (fun r -> Hashtbl.replace roots r ()) (root c)) classes;
    (* (a family of plain classes alone) *)
    let member (c : A.classdef) = match root c with Some r -> Hashtbl.mem roots r | None -> false in
    List.iter (fun (_, (c : A.classdef)) ->
        if member c && (c.cdecorators <> [] || c.keywords <> [] || List.length c.bases > 1
                        || (match method_ c "__new__" with
                            | Some { decorators = []; fargs; _ } -> args_of fargs = []
                            | Some _ -> true
                            | None -> false)) then
          Option.iter (Hashtbl.remove roots) (root c)) classes;
    if Hashtbl.length roots = 0 then m
    else begin
      let family_init c = match root c with
        | Some r -> List.exists (fun (_, k) -> root k = Some r && method_ k "__init__" <> None) classes
        | None -> false in
      (* the class whose __new__ or __init__ an object of [c] has *)
      let rec owner n (c : A.classdef) = if method_ c n <> None then Some c else match above c with `Class b -> owner n b | _ -> None in
      let named prefix (c : A.classdef) = prefix ^ "_" ^ String.map (fun ch -> if ch = '.' || ch = '<' || ch = '>' || ch = '$' then '_' else ch) c.cname in
      let mk (e : A.expr) d = { e with A.desc = d } in
      let rewrite (c : A.classdef) ~first (e : A.expr) = match e.desc with
        (* cls(x), type(self)(x) *)
        | A.Call (({ desc = A.Name "cls"; _ } as f), args, kws) when first = Some "cls" -> mk e (A.Call (mk f (A.Attribute (f, make)), args, kws))
        | A.Call (({ desc = A.Call ({ desc = A.Name "type"; _ }, [ ({ desc = A.Name o; _ } as self) ], []) | A.Attribute (({ desc = A.Name o; _ } as self), "__class__"); _ } as f), args, kws)
          when first = Some o -> mk e (A.Call (mk f (A.Attribute (self, make)), args, kws))
        | A.Call ({ desc = A.Attribute (o, "__new__"); _ } as f, { desc = A.Name k; _ } :: args, kws) when Some k = first ->
          let up = match o.desc with
            | A.Name "object" -> Some None
            | A.Name b when held c = Some b -> Some None
            | A.Call ({ desc = A.Name "super"; _ }, _, _) -> Some (match above c with `Class b -> owner "__new__" b | _ -> None)
            | A.Name b when List.mem_assoc b classes -> Some (owner "__new__" (List.assoc b classes))
            | _ -> None in
          (match up with
           | Some (Some b) -> mk e (A.Call (mk f (A.Attribute (mk o (A.Name k), named new_ b)), args, kws))
           | Some None -> mk e (A.Call (mk f (A.Attribute (mk o (A.Name k), blank)), args, kws))
           | None -> e)
        | A.Call ({ desc = A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, _, _); _ } as o, "__init__"); _ } as f, args, kws) ->
          (match (match above c with `Class b -> owner "__init__" b | _ -> None), first with
           | Some b, Some self -> mk e (A.Call (mk f (A.Attribute (mk o (A.Name self), named init b)), args, kws))
           | _ -> mk e (A.Constant A.None_))
        | _ -> e in
      (* B.__init__(self, x), anywhere in the module *)
      let unbound (e : A.expr) = match e.desc with
        | A.Call ({ desc = A.Attribute ({ desc = A.Name b; _ } as o, "__init__"); _ } as f, args, kws)
          when (match List.assoc_opt b classes with Some k -> member k && owner "__init__" k <> None | None -> false) ->
          mk e (A.Call (mk f (A.Attribute (o, named init (Option.get (owner "__init__" (List.assoc b classes))))), args, kws))
        | _ -> e in
      let stmt (s : A.stmt) = match s.s with
        | A.ClassDef c when member c ->
          let at = { s.sloc with end_line = s.sloc.line; end_col = s.sloc.col } in
          let e k d = A.mk d { at with col = at.col + k; end_col = at.end_col + k } in
          let arg n = { A.name = n; annotation = None; aloc = at } in
          (* (what object's own say of arguments that they are given) *)
          let refused k first text =
            let text = e (k + 1) (A.JoinedStr (List.map (fun x -> e (k + 1) (A.FormattedValue (x, -1, None))) first @ [ e (k + 1) (A.Constant (A.Str text)) ])) in
            [ { A.sloc = { at with col = at.col + k };
                s = A.If (e k (A.BoolOp (A.Or, [ e k (A.Name "a"); e (k + 1) (A.Name "k") ])),
                          [ { A.sloc = { at with col = at.col + k + 1 }; s = A.Raise (Some (e (k + 1) (A.Call (e (k + 1) (A.Name "TypeError"), [ text ], []))), None) } ], []) } ] in
          let plain = { A.posonlyargs = []; args = [ arg "cls" ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
          let class_method k name fargs body =
            { A.sloc = { at with col = at.col + k };
              s = A.FunctionDef { A.fname = name; fargs; body; decorators = [ e k (A.Name "classmethod") ]; returns = None; type_params = []; is_async = false } } in
          let call k o name = e k (A.Call (e k (A.Attribute (e k (A.Name o), name)), [ e k (A.Starred (e k (A.Name "a"))) ], [ { A.arg = None; value = e k (A.Name "k"); kloc = at } ])) in
          let st k d = { A.s = d; sloc = { at with col = at.col + k } } in
          let body = List.map (fun (b : A.stmt) -> match b.s with
              | A.FunctionDef f ->
                let first = match args_of f.fargs with a :: _ -> Some a.name | [] -> None in
                let b = Ctxmgr.map_stmt (rewrite c ~first) b in
                (match b.s with
                 | A.FunctionDef g when f.fname = "__new__" ->
                   (* (a class method's first parameter is cls) *)
                   let was = Option.get first in
                   let g = if was = "cls" then g else
                       let body = List.map (Ctxmgr.map_stmt (fun (x : A.expr) -> match x.desc with A.Name n when n = was -> mk x (A.Name "cls") | _ -> x)) g.body in
                       let rename (a : A.arg) = if a.name = was then { a with name = "cls" } else a in
                       { g with body; fargs = { g.fargs with posonlyargs = List.map rename g.fargs.posonlyargs; args = List.map rename g.fargs.args } } in
                   Ctxmgr.name_source (named new_ c) b.sloc.line "__new__";
                   { b with s = A.FunctionDef { g with fname = named new_ c; decorators = [ A.mk (A.Name "classmethod") at ] } }
                 | A.FunctionDef g when f.fname = "__init__" ->
                   Ctxmgr.name_source (named init c) b.sloc.line "__init__";
                   { b with s = A.FunctionDef { g with fname = named init c } }
                 | _ -> b)
              | _ -> b) c.cbody in
          let packed first = { plain with args = [ arg first ]; vararg = Some (arg "a"); kwarg = Some (arg "k") } in
          let holds = held c <> None in
          let top = match above c with `Top | `Held _ -> true | _ -> false in
          let made =
            (if method_ c "__new__" <> None then [ class_method 1 new_ (packed "cls") [ st 1 (A.Return (Some (call 1 "cls" (named new_ c)))) ] ]
             else if top && holds then [ class_method 1 new_ (packed "cls") [ st 1 (A.Return (Some (call 1 "cls" blank))) ] ]
             else if top then [ class_method 1 new_ (packed "cls") [ st 11 (A.Expr (call 11 "cls" no_args)); st 1 (A.Return (Some (e 1 (A.Call (e 1 (A.Attribute (e 1 (A.Name "cls"), blank)), [], []))))) ] ]
             else [])
            @ (if top || (method_ c "__init__" <> None && (match above c with `Class b -> owner "__init__" b = None | _ -> false)) then
                 [ class_method 12 no_args (packed "cls") (if holds || method_ c "__init__" <> None then [ st 12 A.Pass ] else refused 12 [ e 13 (A.Attribute (e 13 (A.Name "cls"), "__name__")) ] "() takes no arguments") ]
               else [])
            @ (if family_init c && (top || method_ c "__init__" <> None) then
                 [ { A.sloc = { at with col = at.col + 2 };
                     s = A.FunctionDef { A.fname = init; decorators = []; returns = None; type_params = []; is_async = false; fargs = packed "self";
                                         body = [ st 2 (if method_ c "__init__" <> None then A.Expr (call 2 "self" (named init c)) else A.Pass) ] } } ]
               else [])
            @ (if not top then [] else
                 [ class_method 3 blank (packed "cls") (if holds then
                       [ st 3 (A.Assign ([ e 3 (A.Name "o") ], e 15 (A.Call (e 15 (A.Name blank_object), [ e 15 (A.Name "cls") ], []))));
                         st 16 (A.Expr (call 16 "o" "_snk_start")); st 17 (A.Return (Some (e 17 (A.Name "o")))) ]
                     else refused 15 [] "object.__new__() takes exactly one argument (the type to instantiate)" @ [ st 3 (A.Return (Some (e 3 (A.Call (e 3 (A.Name blank_object), [ e 3 (A.Name "cls") ], []))))) ]);
                   class_method 4 make (packed "cls")
                     ([ st 4 (A.Assign ([ e 4 (A.Name "o") ], call 5 "cls" new_)) ]
                      @ (if family_init c then
                           [ st 6 (A.If (e 6 (A.Call (e 6 (A.Name Dyn_protocols.instance), [ e 7 (A.Name "o"); e 8 (A.Name "cls") ], [])), [ st 9 (A.Expr (call 9 "o" init)) ], [])) ]
                         else [])
                      @ [ st 10 (A.Return (Some (e 10 (A.Name "o")))) ]) ]) in
          { s with s = A.ClassDef { c with cbody = body @ made } }
        | _ -> s in
      { A.body = Implicit_import.add ~m:"_snakehead_pickle" ~as_:blank_object "blank" (List.map (fun s -> Ctxmgr.map_stmt unbound (stmt s)) m.body) }
    end
  end
