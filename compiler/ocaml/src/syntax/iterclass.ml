(* SPDX-License-Identifier: MIT *)
(* Iterator classes. Compiled code's loops, comprehensions and iterator arguments walk a generator
   (Hir.TIter), so a class with a __next__ gets one more method on the tree, a generator that gives
   what __next__ gives until it raises StopIteration:

     def <iterate_name>(self) -> Iterator[T]:
         while True:
             try:
                 value = self.__next__()
             except StopIteration:
                 return
             yield value

   The checker calls it where an object of the class is iterated (Check_dunders.dunder_iter, Types.expect_ty
   where an Iterator[T] is expected); next(o) calls __next__ itself. The method has no name a program
   may write and no frame in a traceback, as CPython's loop has none. *)

module A = Ast

(* (starts with the _snk of the compiler's own names, Names) *)
let iterate_name = "_snk_iterate"

(* The annotation's name, which the module imports (under its own name, as Ctxmgr's Generator) *)
let iterator_name = "Iterator"

let method_of (fd : A.funcdef) (loc : A.loc) : A.stmt option =
  match fd.fargs.posonlyargs @ fd.fargs.args with
  | [ self ] when not fd.is_async && fd.decorators = [] ->
    (* (inference tells functions apart by their places: a __next__ without a hint and this one) *)
    let loc = if fd.returns = None then { loc with col = loc.col + 1 } else loc in
    let e d = A.mk d loc and s d = { A.s = d; sloc = loc } in
    let returns = Option.map (fun (r : A.expr) ->
        { r with desc = A.Subscript (A.mk (A.Name iterator_name) r.loc, r) }) fd.returns in
    let call = e (A.Call (e (A.Attribute (e (A.Name self.name), "__next__")), [], [])) in
    let value = "_snk_value" in
    let body =
      [ s (A.While (e (A.Constant (A.Bool true)),
                    [ s (A.Try ([ s (A.Assign ([ e (A.Name value) ], call)) ],
                                [ { A.htype = Some (e (A.Name "StopIteration")); hname = None; hbody = [ s (A.Return None) ]; hloc = loc } ], [], []));
                      s (A.Expr (e (A.Yield (Some (e (A.Name value)))))) ], [])) ] in
    Some (s (A.FunctionDef { fd with fname = iterate_name; body; returns }))
  | _ -> None

let module_ (m : A.module_) : A.module_ =
  let used = ref false in
  let rec block (b : A.stmt list) = List.map stmt b
  and stmt (st : A.stmt) =
    match st.s with
    | A.ClassDef c ->
      let more = List.filter_map (fun (x : A.stmt) -> match x.s with
          | A.FunctionDef fd when fd.fname = "__next__" -> method_of fd x.sloc
          | _ -> None) c.cbody in
      if more <> [] then used := true;
      { st with s = A.ClassDef { c with cbody = block c.cbody @ more } }
    | A.FunctionDef fd -> { st with s = A.FunctionDef { fd with body = block fd.body } }
    | A.If (c, x, o) -> { st with s = A.If (c, block x, block o) }
    | _ -> st in
  let body = block m.body in
  if not !used then m
  else begin
    let at = match body with s :: _ -> { s.sloc with end_line = s.sloc.line; end_col = s.sloc.col } | [] -> A.no_loc in
    let import = { A.s = A.ImportFrom (Some "collections.abc", [ { A.aname = iterator_name; asname = None; alias_loc = at } ], 0); sloc = at } in
    match body with
    | ({ s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as doc) :: rest -> { A.body = doc :: import :: rest }
    | _ -> { A.body = import :: body }
  end
