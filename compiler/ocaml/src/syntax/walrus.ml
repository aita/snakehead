(* SPDX-License-Identifier: MIT *)
(* Where an assignment expression (`x := e`, PEP 572) may stand. The grammar takes it wherever
   CPython's does; CPython's symbol table then rejects those that rebind a comprehension's
   iteration variable, stand in a comprehension's iterable or in a comprehension of a class body.
   This pass rejects the same ones with CPython's messages, and the places Snakehead does not
   support yet (a class body, a default value and the other expressions of a def's or a class's
   own line). It runs on each module's tree before the checker. *)

module A = Ast
module W = Ast_walk

let syntax_error loc fmt = Printf.ksprintf (fun msg -> Diag.error loc "%s (CPython's SyntaxError)" msg) fmt

(* a comprehension around the expression walked: the names its loops bind, and those a := in it
   bound, so far *)
type comp = { mutable loops : string list; mutable bound : string list }

type ctx = {
  comps : comp list;  (** innermost first *)
  in_iter : bool;  (** inside a comprehension's iterable *)
  in_class : bool;  (** a class body's own expression *)
  refused : string option;  (** a place where Snakehead does not support it yet *)
}

let top = { comps = []; in_iter = false; in_class = false; refused = None }

let rec expr ctx (e : A.expr) =
  match e.desc with
  | A.NamedExpr (t, v) ->
    W.any_walrus := true;
    if ctx.in_iter then syntax_error e.loc "assignment expression cannot be used in a comprehension iterable expression";
    (match t.desc with
     | A.Name "__debug__" -> syntax_error t.loc "cannot assign to __debug__"
     | A.Name n ->
       if List.exists (fun c -> List.mem n c.loops) ctx.comps then
         syntax_error e.loc "assignment expression cannot rebind comprehension iteration variable '%s'" n;
       (match ctx.comps with c :: _ -> c.bound <- n :: c.bound | [] -> ())
     | _ -> ());
    if ctx.in_class && ctx.comps <> [] then
      syntax_error e.loc "assignment expression within a comprehension cannot be used in a class body";
    Option.iter (fun where ->
        Diag.error e.loc "an assignment expression (:=) in %s is not supported yet: assign the name in a statement before it" where) ctx.refused;
    expr ctx v
  | A.Lambda (a, body) ->
    List.iter (expr { ctx with refused = Some "a default value" }) (a.defaults @ List.filter_map Fun.id a.kw_defaults);
    expr { top with in_iter = ctx.in_iter } body
  | A.ListComp (x, gs) | A.SetComp (x, gs) | A.GeneratorExp (x, gs) -> comprehension ctx [ x ] gs
  | A.DictComp (k, v, gs) -> comprehension ctx [ k; v ] gs
  | _ -> List.iter (expr ctx) (W.children e)

(* The first iterable is evaluated in the scope around the comprehension; then, in order, each
   loop's names, its conditions and the next loop's iterable; the element last. *)
and comprehension ctx elts gens =
  let c = { loops = []; bound = [] } in
  let inside = { ctx with comps = c :: ctx.comps } in
  List.iteri (fun i (g : A.comprehension) ->
      expr { (if i = 0 then ctx else inside) with in_iter = true } g.iter;
      List.iter (fun n ->
          if List.mem n c.bound then syntax_error g.target.loc "comprehension inner loop cannot rebind assignment expression target '%s'" n;
          c.loops <- n :: c.loops) (W.target_names g.target);
      List.iter (expr inside) g.ifs) gens;
  List.iter (expr inside) elts

let rec stmt ctx (s : A.stmt) =
  let refused where = { ctx with refused = Some where } in
  let args (a : A.arguments) =
    List.iter (expr (refused "a default value")) (a.defaults @ List.filter_map Fun.id a.kw_defaults) in
  match s.s with
  | A.FunctionDef f ->
    List.iter (expr (refused "a decorator")) f.decorators;
    args f.fargs;
    block top f.body
  | A.ClassDef c ->
    List.iter (expr (refused "a decorator")) c.cdecorators;
    List.iter (expr (refused "a class's bases")) (c.bases @ List.map (fun (k : A.keyword) -> k.value) c.keywords);
    block { top with in_class = true; refused = Some "a class body" } c.cbody
  | _ ->
    List.iter (expr ctx) (W.own_exprs s);
    List.iter (block ctx) (W.blocks s)

and block ctx b = List.iter (stmt ctx) b

let check (m : A.module_) = block top m.body
