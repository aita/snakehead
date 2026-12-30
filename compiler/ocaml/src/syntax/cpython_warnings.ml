(* SPDX-License-Identifier: MIT *)
(* What CPython 3.14's compiler reports as a SyntaxWarning, which Snakehead always rejects
    (SPEC.md 7.1). The lexer rejects the lexical ones (an
   invalid escape sequence, an invalid octal escape, a number followed at once by a keyword:
   SW1 to SW3). This pass rejects the rest, which CPython finds on the tree (Python/codegen.c,
   Python/ast_preprocess.c): `is` with a literal (SW4), an assert of a non-empty tuple (SW5),
   `return`, `break` and `continue` leaving a `finally` (PEP 765, SW6 and SW7), a call of
   a literal (SW8), and a literal subscripted, or indexed by a literal of another type, where it
   cannot be (SW9, SW10). (A `return` in a loop inside a `finally`, of which CPython does not warn,
   is the checker's error.) Each error is CPython's own message, the "perhaps you missed a comma?"
   included; it runs on each module's tree before the checker, so the error is the same whatever
   the checker would have said of the expression.

   SyntaxErrors that CPython gives once it has the tree are found here too: a parameter's name
   given twice, a bare except clause before another one, `__debug__` bound, `return` in no function,
   a yield in an annotation, and a `global` or `nonlocal` of a parameter or after a use. *)

module A = Ast

let warning loc fmt = Printf.ksprintf (fun msg -> Diag.error loc "%s (a SyntaxWarning in CPython)" msg) fmt

(* CPython's infer_type: the type of a literal, by the name CPython prints; None for an
   expression that is not one. *)
let literal_type (e : A.expr) =
  match e.desc with
  | A.Tuple _ -> Some "tuple"
  | A.List _ | A.ListComp _ -> Some "list"
  | A.Dict _ | A.DictComp _ -> Some "dict"
  | A.Set _ | A.SetComp _ -> Some "set"
  | A.GeneratorExp _ -> Some "generator"
  | A.Lambda _ -> Some "function"
  | A.JoinedStr _ | A.FormattedValue _ -> Some "str"
  | A.Constant c ->
    Some (match c with
        | A.Int _ -> "int" | A.Float _ -> "float" | A.Imag _ -> "complex" | A.Str _ -> "str"
        | A.Bytes _ -> "bytes" | A.Bool _ -> "bool" | A.None_ -> "NoneType" | A.Ellipsis -> "ellipsis")
  | _ -> None

(* CPython's check_is_arg: false for a constant other than None, True, False and ..., and for a
   tuple of constants. *)
let is_arg (e : A.expr) =
  match e.desc with
  | A.Tuple xs -> not (List.for_all (fun (x : A.expr) -> match x.desc with A.Constant _ -> true | _ -> false) xs)
  | A.Constant (A.None_ | A.Bool _ | A.Ellipsis) -> true
  | A.Constant _ -> false
  | _ -> true

(* SW4: codegen_check_compare *)
let check_compare (e : A.expr) (left : A.expr) ops comparators =
  (* each operator's operands, as CPython goes along the chain *)
  let rec go (left : A.expr) ops cs =
    match (ops, cs) with
    | op :: ops, (right : A.expr) :: cs ->
      let left_ok = is_arg left and right_ok = is_arg right in
      (match op with
       | (A.Is | A.IsNot) when not (left_ok && right_ok) ->
         let literal = if not left_ok then left else right in
         let ty = Option.value (literal_type literal) ~default:"object" in
         if op = A.Is then warning e.loc "\"is\" with '%s' literal. Did you mean \"==\"?" ty
         else warning e.loc "\"is not\" with '%s' literal. Did you mean \"!=\"?" ty
       | _ -> ());
      go right ops cs
    | _ -> () in
  go left ops comparators

(* SW8: check_caller *)
let check_caller (f : A.expr) =
  match f.desc with
  | A.Constant _ | A.Tuple _ | A.List _ | A.ListComp _ | A.Dict _ | A.DictComp _ | A.Set _ | A.SetComp _
  | A.GeneratorExp _ | A.JoinedStr _ | A.FormattedValue _ ->
    warning f.loc "'%s' object is not callable; perhaps you missed a comma?" (Option.get (literal_type f))
  | _ -> ()

(* SW9: check_subscripter *)
let check_subscripter (v : A.expr) =
  match v.desc with
  | A.Constant (A.None_ | A.Ellipsis | A.Int _ | A.Bool _ | A.Float _ | A.Imag _)
  | A.Set _ | A.SetComp _ | A.GeneratorExp _ | A.Lambda _ ->
    warning v.loc "'%s' object is not subscriptable; perhaps you missed a comma?" (Option.get (literal_type v))
  | _ -> ()

(* SW10: check_index; an int (a bool is one) or a slice is a good index, and so is what has no
   literal type *)
let check_index (v : A.expr) (s : A.expr) =
  match s.desc, literal_type s with
  | A.Slice _, _ | _, None | _, Some ("int" | "bool") -> ()
  | _, Some index ->
    (match v.desc with
     | A.Constant (A.Str _ | A.Bytes _) | A.Tuple _ | A.List _ | A.ListComp _ | A.JoinedStr _ | A.FormattedValue _ ->
       warning v.loc "%s indices must be integers or slices, not %s; perhaps you missed a comma?"
         (Option.get (literal_type v)) index
     | _ -> ())

(* CPython's symbol table: a function's (a lambda's) parameters have different names *)
let bound (loc : A.loc) n = if n = "__debug__" then Diag.error loc "cannot assign to __debug__ (CPython's SyntaxError)"

let distinct_parameters (a : A.arguments) =
  List.iter (fun (x : A.arg) -> bound x.aloc x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg);
  ignore (List.fold_left (fun seen (x : A.arg) ->
      if List.mem x.name seen then Diag.error x.aloc "duplicate argument '%s' in function definition" x.name;
      x.name :: seen) []
      (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg))

(* An expression; [store]: an assignment's or a loop's target, or a del's, where CPython does not
   check a subscript (its parts are read, and checked). *)
let rec expr ?(store = false) (e : A.expr) =
  (match e.desc with
   | A.Compare (l, ops, cs) -> check_compare e l ops cs
   | A.Call (f, _, kws) -> check_caller f; List.iter (fun (k : A.keyword) -> Option.iter (bound k.kloc) k.arg) kws
   | A.Name n | A.Attribute (_, n) when store -> bound e.loc n
   | A.Lambda (a, _) -> distinct_parameters a
   | A.Subscript (v, s) when not store -> check_subscripter v; check_index v s
   | _ -> ());
  match e.desc with
  | A.Tuple xs | A.List xs when store -> List.iter (expr ~store) xs
  | A.Starred x when store -> expr ~store x
  | A.NamedExpr (t, v) -> expr ~store:true t; expr v
  | A.ListComp (x, gs) | A.SetComp (x, gs) | A.GeneratorExp (x, gs) -> comprehensions gs; expr x
  | A.DictComp (k, v, gs) -> comprehensions gs; expr k; expr v
  | _ -> List.iter (fun x -> expr x) (Ast_walk.children e)

and comprehensions gs =
  List.iter (fun (g : A.comprehension) -> expr g.iter; expr ~store:true g.target; List.iter (fun x -> expr x) g.ifs) gs

let annotation (x : A.expr) =
  if Ast_walk.exists_expr (fun (y : A.expr) -> match y.desc with A.Yield _ | A.YieldFrom _ -> true | _ -> false) x then
    Diag.error x.loc "yield expression cannot be used within an annotation (CPython's SyntaxError)";
  expr x

let arguments (a : A.arguments) =
  distinct_parameters a;
  let arg (x : A.arg) = Option.iter annotation x.annotation in
  List.iter arg (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg);
  List.iter (fun x -> expr x) a.defaults;
  List.iter (Option.iter (fun x -> expr x)) a.kw_defaults

(* The names a function declares global or nonlocal: no parameters, and declared before they are used *)
let declared_names (f : A.funcdef) =
  let a = f.fargs in
  let params = List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
  let rec stmt (s : A.stmt) =
    let names kind = List.iter (fun n ->
        if List.mem n params then Diag.error s.sloc "name '%s' is parameter and %s (CPython's SyntaxError: an error when compiling there too)" n kind;
        Option.iter (fun msg -> Diag.error s.sloc "%s (CPython's SyntaxError: an error when compiling there too)" msg)
          (Ast_walk.global_misuse ~kind f.body n s.sloc)) in
    match s.s with
    | A.Global ns -> names "global" ns
    | A.Nonlocal ns -> names "nonlocal" ns
    | _ -> List.iter (List.iter stmt) (Ast_walk.blocks s) in
  List.iter stmt f.body

(* whether the statement is in a function's own body *)
let in_function = ref false
let within v run = let was = !in_function in in_function := v; Fun.protect ~finally:(fun () -> in_function := was) run

(* [final]: the statement is in a finally clause, and in no function or loop inside that clause *)
let rec stmt ~final (s : A.stmt) =
  let e x = expr x and t x = expr ~store:true x and body = List.iter (stmt ~final) and inner = List.iter (stmt ~final:false) in
  let type_params = List.iter (fun (p : A.type_param) -> bound p.tloc p.tname; Option.iter e p.tbound) in
  let leaves what = if final then warning s.sloc "'%s' in a 'finally' block" what in
  match s.s with
  | A.FunctionDef f ->
    bound s.sloc f.fname;
    List.iter e f.decorators; arguments f.fargs; Option.iter annotation f.returns; type_params f.type_params;
    declared_names f;
    within true (fun () -> inner f.body)
  | A.ClassDef c ->
    bound s.sloc c.cname;
    List.iter e c.cdecorators; List.iter e c.bases; List.iter (fun (k : A.keyword) -> e k.value) c.keywords; type_params c.ctype_params;
    within false (fun () -> body c.cbody)
  | A.Return _ when not !in_function -> Diag.error s.sloc "'return' outside function (CPython's SyntaxError)"
  | A.Return v -> leaves "return"; Option.iter e v
  | A.Import als | A.ImportFrom (_, als, _) -> List.iter (fun (a : A.alias) -> bound s.sloc (Option.value a.asname ~default:a.aname)) als
  | A.Break -> leaves "break"
  | A.Continue -> leaves "continue"
  | A.Delete ts -> List.iter t ts
  | A.Assign (ts, v) -> e v; List.iter t ts
  | A.AugAssign (x, _, v) -> t x; e v
  | A.AnnAssign (x, a, v, _) -> e a; Option.iter e v; t x
  | A.For (x, it, b, o) -> e it; t x; inner b; body o
  | A.While (c, b, o) -> e c; inner b; body o
  | A.If (c, b, o) -> e c; body b; body o
  | A.With (items, b) ->
    List.iter (fun (it : A.withitem) -> e it.context_expr; Option.iter t it.optional_vars) items; body b
  | A.Raise (x, y) -> Option.iter e x; Option.iter e y
  | A.Try (b, hs, o, f) ->
    let rec last_bare (hs : A.handler list) = match hs with
      | { htype = None; hloc; _ } :: _ :: _ -> Diag.error hloc "default 'except:' must be last"
      | _ :: rest -> last_bare rest
      | [] -> () in
    last_bare hs;
    body b; List.iter (fun (h : A.handler) -> Option.iter e h.htype; Option.iter (bound h.hloc) h.hname; body h.hbody) hs; body o; List.iter (stmt ~final:true) f
  | A.Assert (x, m) ->
    (* SW5: codegen_assert *)
    (match x.desc with
     | A.Tuple (_ :: _) -> warning s.sloc "assertion is always true, perhaps remove parentheses?"
     | _ -> ());
    e x; Option.iter e m
  | A.Expr x -> e x
  | A.Match (x, cases) ->
    e x;
    List.iter (fun (c : A.match_case) ->
        List.iter e (Ast_walk.pattern_exprs c.pattern); Option.iter e c.guard; body c.mbody) cases
  | _ -> ()

(* Every statement of a module's tree, in source order: the first such construct is the error. *)
let check (m : A.module_) = within false (fun () -> List.iter (stmt ~final:false) m.body)
