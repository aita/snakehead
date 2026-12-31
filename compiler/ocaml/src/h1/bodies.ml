(* SPDX-License-Identifier: MIT *)
(* What the inference asks of a function of H1 that the loading asks of the syntax tree too, in the words of its twin there. *)

module S = Syntax.Ast
module A = Tree
module W = Walk

(* Anys.yields *)
let rec yields (body : A.stmt list) =
  List.exists (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef _ | A.ClassDef _ -> false
      | _ ->
        List.exists (W.exists_expr (fun (e : A.expr) -> match e.desc with A.Yield _ | A.YieldFrom _ -> true | _ -> false)) (W.own_exprs s)
        || List.exists yields (W.blocks s)) body

(* Bare_hints.falls *)
let rec falls (body : A.stmt list) =
  match List.rev body with
  | [] -> true
  | (s : A.stmt) :: _ -> (match s.s with
      | A.Return _ | A.Raise _ -> false
      | A.If (_, a, b) -> falls a || falls b
      | A.While ({ desc = A.Constant (A.Bool true); _ }, b, _) -> W.breaks b
      | A.While ({ desc = A.Constant (A.Int n); _ }, b, _) when int_of_string_opt n <> Some 0 -> W.breaks b
      | A.Try (b, hs, o, f) -> falls f && (falls (b @ o) || List.exists (fun (h : A.handler) -> falls h.hbody) hs)
      | _ -> true)

(* Dynamic.returns_value *)
let rec returns_value ?(only_yield = false) (body : A.stmt list) = List.exists (stmt_returns ~only_yield) body

and stmt_returns ~only_yield (s : A.stmt) =
  let returns_value = returns_value ~only_yield in
  let rec yields (e : A.expr) =
    match e.desc with
    | A.Yield _ | A.YieldFrom _ | A.Await _ -> true
    | A.Lambda _ | A.Comp _ -> false
    | A.BinOp (a, _, b) -> yields a || yields b
    | A.Call (f, args, kws) -> List.exists yields (f :: args @ List.map (fun (k : A.keyword) -> k.value) kws)
    | A.NamedExpr (_, v) | A.UnaryOp (_, v) | A.Attribute (v, _) | A.Starred v -> yields v
    | A.Tuple xs | A.List xs | A.BoolOp (_, xs) -> List.exists yields xs
    | A.Compare (a, _, bs) -> List.exists yields (a :: bs)
    | A.IfExp (a, b, c) -> List.exists yields [ a; b; c ]
    | A.Subscript (a, b) -> yields a || yields b
    | _ -> false in
  match s.s with
  | A.Return (Some _) -> not only_yield
  | A.Expr e | A.Assign (_, e) | A.AugAssign (_, _, e) -> yields e
  | A.AnnAssign (_, _, Some e, _) -> yields e
  | A.For (_, it, a, b) -> yields it || returns_value a || returns_value b
  | A.While (c, a, b) -> yields c || returns_value a || returns_value b
  | A.If (c, a, b) -> yields c || returns_value a || returns_value b
  | A.With (_, a) -> returns_value a
  | A.Try (a, hs, b, c) -> returns_value a || List.exists (fun (h : A.handler) -> returns_value h.hbody) hs || returns_value b || returns_value c
  | A.Match (_, cases) -> List.exists (fun (c : A.match_case) -> returns_value c.mbody) cases
  | _ -> false

(* Dynamic.returns_none *)
let returns_none (last : A.stmt) = { A.s = A.Return (Some (A.mk (A.Constant A.None_) last.sloc)); sloc = last.sloc }

(* Exit_args.original (what it reads and changes are parameters with their hints) *)
let original (a : A.arguments) : A.arguments =
  let o = Syntax.Exit_args.original { S.posonlyargs = a.posonlyargs; args = a.args; vararg = a.vararg; kwonlyargs = a.kwonlyargs; kwarg = a.kwarg;
                                      kw_defaults = []; defaults = [] } in
  { a with args = o.args; vararg = o.vararg }

(* Memo.all_params *)
let all_params (f : A.funcdef) = f.fargs.posonlyargs @ f.fargs.args @ f.fargs.kwonlyargs

(* Ast_walk.empty_holder *)
let empty_holder (v : A.expr) =
  match v.desc with
  | A.List [] | A.Dict ([], []) | A.Call ({ desc = A.Name (("list" | "dict" | "set"), _); _ }, [], []) -> true
  | A.Call (f, _, _) -> (
    match W.dotted_name f with
    | Some n -> List.mem (List.hd (List.rev (String.split_on_char '.' n))) [ "defaultdict"; "deque"; "Counter"; "OrderedDict"; "Queue"; "LifoQueue"; "PriorityQueue"; "SimpleQueue" ]
    | None -> false)
  | _ -> false

(* Ast_walk.empty_or_none *)
let empty_or_none (v : A.expr) = v.desc = A.Constant A.None_ || empty_holder v
