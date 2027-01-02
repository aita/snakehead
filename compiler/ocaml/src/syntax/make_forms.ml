(* SPDX-License-Identifier: MIT *)
(* snakehead.types.make(T, x) (docs/types.md, "make"), before names are resolved.

   A module that imports it imports what the checker reads a value with whose type is known only as the program runs (Check.snakehead_make):
   the functions of stdlib/_dyn_make.py, by names of their own. Typed code seldom has such a value, and its programs no dynamic code
   otherwise, so there the import comes with the load after the first that met one ([asked]).

   In dynamic code, where an object of a typed generic class is no Any, the forms that make an object are written out:
       make(Box[float], a, n=b)       Box[float](arg(Box[float], 0, a), n=arg(Box[float], "n", b))     arg: the argument as the parameter has it
       make(deque[float], xs)         fixed_deque(deque([]), make(list[float]), make(list[float], xs))    its items are in two lists, which are fixed
       make(deque[float], xs, fixed_type=False)     deque(make(list[float], xs, fixed_type=False)) *)

module A = Ast

let source = "_dyn_make"
let names = [ "items"; "pairs"; "fields"; "whole"; "real"; "number"; "loose"; "arg"; "fixed_deque" ]
let bound n = "_snk_make_" ^ n

let rec imports (s : A.stmt) = match s.s with
  | A.ImportFrom (Some "snakehead.types", names, 0) -> List.exists (fun (a : A.alias) -> a.aname = "make") names
  | A.FunctionDef { body; _ } | A.ClassDef { cbody = body; _ } -> List.exists imports body
  | _ -> List.exists (List.exists imports) (Ast_walk.blocks s)

let containers = [ "list"; "dict"; "set"; "frozenset"; "tuple"; "List"; "Dict"; "Set"; "FrozenSet"; "Tuple"; "Optional"; "Union" ]

let written_out (e : A.expr) = match e.desc with
  | A.Call ({ desc = A.Name "make"; _ } as make, ({ desc = A.Subscript (head, item); _ } as t) :: args, kws) ->
    let mk desc = A.mk desc e.loc in
    let plain = not (List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args) && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws in
    let fixed, others = List.partition (fun (k : A.keyword) -> k.arg = Some "fixed_type") kws in
    let constant = List.for_all (fun (k : A.keyword) -> match k.value.desc with A.Constant (A.Bool _) -> true | _ -> false) fixed in
    let call f args = mk (A.Call (mk (A.Name (bound f)), args, [])) in
    (match head.desc with
     | (A.Name "deque" | A.Attribute (_, "deque")) when plain && constant ->
       let items ?(fixed = fixed) xs = mk (A.Call (make, mk (A.Subscript (mk (A.Name "list"), item)) :: xs, fixed)) in
       let first, rest = match args with x :: rest -> ([ x ], rest) | [] -> ([], []) in
       let loose = List.exists (fun (k : A.keyword) -> k.value.desc = A.Constant (A.Bool false)) fixed in
       if loose then mk (A.Call (head, items first :: rest, others))
       else call "fixed_deque" [ mk (A.Call (head, mk (A.List []) :: rest, others)); items []; items first ]
     | A.Name n when plain && constant && not (List.mem n containers) ->
       let arg at x = call "arg" [ t; mk (A.Constant at); x ] in
       mk (A.Call (t, List.mapi (fun i x -> arg (A.Int (string_of_int i)) x) args,
                   List.map (fun (k : A.keyword) -> { k with value = arg (A.Str (Option.get k.arg)) k.value }) others))
     | _ -> e)
  | _ -> e

(* Lifetime: one program *)
let asked = ref false
exception Load_again
let ask () = asked := true; raise Load_again

let module_ ~dynamic (m : A.module_) : A.module_ =
  if not (List.exists imports m.body) then m
  else
    let body = if dynamic then List.map (Ctxmgr.map_stmt (Ctxmgr.map_expr written_out)) m.body else m.body in
    if not (dynamic || !asked) then m
    else { A.body = List.fold_left (fun body n -> Implicit_import.add ~m:source ~as_:(bound n) n body) body names }
