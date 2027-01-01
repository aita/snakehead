(* SPDX-License-Identifier: MIT *)
(* functools.singledispatchmethod and functools.partialmethod in a class of dynamic code, as methods:

       @singledispatchmethod                      def _snk_single_show_0(self, x): ...
       def show(self, x): ...                     def _snk_single_show_1(self, x): ...
       @show.register                             _snk_single_show = classes(int)
       def _(self, x: int): ...                   def show(self, /, *args, **kwds):
                                                      n = C._snk_single_show.of("show", args)
                                                      if n == 1: return self._snk_single_show_1( *args, **kwds)
                                                      return self._snk_single_show_0( *args, **kwds)
       ten = partialmethod(base, 10, k=1)         def ten(self, /, *args, **kwds): return self.base(10, *args, **{"k": 1, **kwds})

   (classes: stdlib/_dyn_methods.py.) Another use of the two names is the error that the import is. *)

module A = Ast
module W = Ast_walk

let own_module = "_dyn_methods"
let classes = "_snk_of_methods_classes"
let forms = [ "singledispatchmethod"; "partialmethod" ]

let module_ (m : A.module_) : A.module_ =
  let mentions = ref false in
  let note (e : A.expr) = (match e.desc with A.Attribute ({ desc = A.Name _; _ }, n) when List.mem n forms -> mentions := true | _ -> ()); e in
  let names = Hashtbl.create 2 in
  let rec imports (s : A.stmt) =
    (match s.s with
     | A.ImportFrom (Some "functools", als, 0) ->
       List.iter (fun (a : A.alias) -> if List.mem a.aname forms then Hashtbl.replace names (Option.value a.asname ~default:a.aname) a.aname) als
     | _ -> ());
    List.iter (List.iter imports) (W.blocks s) in
  List.iter imports m.body;
  List.iter (fun s -> ignore (Ctxmgr.map_stmt note s)) m.body;
  if Hashtbl.length names = 0 && not !mentions then m
  else begin
    let used = ref false in
    let form (e : A.expr) = match e.desc with
      | A.Name n -> Hashtbl.find_opt names n
      | A.Attribute ({ desc = A.Name "functools"; _ }, n) when List.mem n forms -> Some n
      | _ -> None in
    let class_ (c : A.classdef) : A.classdef =
      let k = ref 0 in
      let dispatched = Hashtbl.create 2 in   (* a method's name, its implementations so far, the last first: each its class *)
      let methods = List.filter_map W.def_name c.cbody in
      let is_class_method (f : A.funcdef) = List.exists (fun (d : A.expr) -> d.desc = A.Name "classmethod") f.decorators in
      let at (l : A.loc) = incr k; { l with A.line = l.end_line; col = l.end_col + (50 * !k) } in
      let nothing = { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
      let method_ l name first decorators body =
        let arg n = { A.name = n; annotation = None; aloc = l } in
        { A.sloc = l; s = A.FunctionDef { A.fname = name; decorators; returns = None; type_params = []; is_async = false; body;
            fargs = { nothing with posonlyargs = [ arg first ]; vararg = Some (arg "args"); kwarg = Some (arg "kwds") } } } in
      let passed l = ([ A.mk (A.Starred (A.mk (A.Name "args") l)) l ], [ { A.arg = None; value = A.mk (A.Name "kwds") l; kloc = l } ]) in
      let registers (d : A.expr) = match (match d.desc with A.Call (g, _, _) -> g | _ -> d).desc with A.Attribute ({ desc = A.Name n; _ }, "register") -> Hashtbl.mem dispatched n | _ -> false in
      let rec one (s : A.stmt) : A.stmt list = match s.s with
        | A.FunctionDef ({ decorators = d :: rest; _ } as f) when form d = Some "singledispatchmethod" ->
          Hashtbl.replace dispatched f.fname (s.sloc, is_class_method { f with decorators = rest }, ref []);
          [ { s with s = A.FunctionDef { f with fname = "_snk_single_" ^ f.fname ^ "_0"; decorators = rest } } ]
        | A.FunctionDef ({ decorators = d :: rest; _ } as f)
          when (match (match d.desc with A.Call (g, [ _ ], []) -> g | _ -> d).desc with
              | A.Attribute ({ desc = A.Name n; _ }, "register") -> Hashtbl.mem dispatched n | _ -> false) ->
          let n = match (match d.desc with A.Call (g, _, _) -> g | _ -> d).desc with A.Attribute ({ desc = A.Name n; _ }, _) -> n | _ -> "" in
          let _, _, found = Hashtbl.find dispatched n in
          let cls = match d.desc, f.fargs.posonlyargs @ f.fargs.args with
            | A.Call (_, [ cls ], _), _ -> cls
            | _, _ :: { annotation = Some t; _ } :: _ -> t
            | _ -> Diag.error s.sloc "Invalid first argument to `register()`: use either `@register(some_class)` or plain `@register` on an annotated function (CPython raises TypeError)" in
          found := cls :: !found;
          let name = Printf.sprintf "_snk_single_%s_%d" n (List.length !found) in
          if f.fname <> "_" && f.fname <> n && List.length (List.filter (( = ) f.fname) methods) > 1 then
            Diag.error s.sloc "an implementation of a singledispatchmethod with the name of another method is not supported yet";
          let also = if f.fname = "_" then [] else [ { s with s = A.FunctionDef { f with decorators = rest } } ] in
          let own = { s with s = A.FunctionDef { f with fname = name; decorators = rest } } in
          (* (@show.register(list) over @show.register(tuple): one for each) *)
          (match rest with
           | { desc = A.Call ({ desc = A.Attribute ({ desc = A.Name m; _ }, "register"); _ }, [ _ ], []); _ } :: below when m = n ->
             let first = { own with s = A.FunctionDef { f with fname = name; decorators = List.filter (fun d -> not (registers d)) below } } in
             let others = one { s with s = A.FunctionDef { f with decorators = rest } } in
             first :: others
           | _ -> also @ [ own ])
        | A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Call (p, g :: args, kws); loc }) when form p = Some "partialmethod" ->
          let l = { loc with A.col = loc.col } in
          let plain (e : A.expr) = match e.desc with A.Constant _ | A.Name _ -> true | _ -> false in
          if not (List.for_all plain args && List.for_all (fun (k : A.keyword) -> k.arg <> None && plain k.value) kws) then
            Diag.error s.sloc "partialmethod() with an argument that is no constant and no name is not supported yet";
          let mk d = A.mk d l in
          let self = mk (A.Name "self") in
          let target, given = match g.desc with
            | A.Name x when List.mem x methods -> (mk (A.Attribute (self, x)), args)
            | A.Name _ | A.Attribute _ | A.Lambda _ -> (g, self :: args)
            | _ -> Diag.error s.sloc "partialmethod() of what is no function's name is not supported yet" in
          let star, twice = passed l in
          let kws' = if kws = [] then twice else
              [ { A.arg = None; kloc = l; value = mk (A.Dict (List.map (fun (k : A.keyword) -> Option.map (fun n -> mk (A.Constant (A.Str n))) k.arg) kws @ [ None ],
                                                              List.map (fun (k : A.keyword) -> k.value) kws @ [ mk (A.Name "kwds") ])) } ] in
          [ method_ s.sloc n "self" [] [ { s with s = A.Return (Some (mk (A.Call (target, given @ star, kws')))) } ] ]
        | _ -> [ s ] in
      let cbody = List.concat_map one c.cbody in
      let ends = Hashtbl.fold (fun n (l, of_class, found) out ->
          used := true;
          let l = at l in
          let mk d = A.mk d l in
          let st s = { A.sloc = l; s } in
          let self = if of_class then "cls" else "self" in
          let star, twice = passed l in
          let call i = mk (A.Call (mk (A.Attribute (mk (A.Name self), Printf.sprintf "_snk_single_%s_%d" n i)), star, twice)) in
          let held = "_snk_single_" ^ n in
          let which = mk (A.Call (mk (A.Attribute (mk (A.Attribute (mk (A.Name self), held)), "of")), [ mk (A.Constant (A.Str n)); mk (A.Name "args") ], [])) in
          let tests = List.mapi (fun i _ -> st (A.If (mk (A.Compare (mk (A.Name "n"), [ A.Eq ], [ mk (A.Constant (A.Int (string_of_int (i + 1)))) ])),
                                                      [ st (A.Return (Some (call (i + 1)))) ], []))) !found in
          st (A.Assign ([ mk (A.Name held) ], mk (A.Call (mk (A.Name classes), List.rev !found, []))))
          :: method_ l n self (if of_class then [ mk (A.Name "classmethod") ] else [])
            (st (A.Assign ([ mk (A.Name "n") ], which)) :: tests @ [ st (A.Return (Some (call 0))) ])
          :: out) dispatched [] in
      { c with cbody = cbody @ ends } in
    let rec stmt (s : A.stmt) : A.stmt list = match s.s with
      | A.ClassDef c -> let c = class_ c in [ { s with s = A.ClassDef { c with cbody = List.concat_map stmt c.cbody } } ]
      | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with body = List.concat_map stmt f.body } } ]
      | A.ImportFrom (Some "functools", als, 0) ->
        (match List.filter (fun (a : A.alias) -> not (List.mem a.aname forms)) als with
         | [] -> [ { s with s = A.Pass } ]
         | als -> [ { s with s = A.ImportFrom (Some "functools", als, 0) } ])
      | _ -> [ W.map_blocks (List.concat_map stmt) s ] in
    let body = List.concat_map stmt m.body in
    { A.body = (if !used then Implicit_import.add ~m:own_module ~as_:classes "Classes" body else body) }
  end
