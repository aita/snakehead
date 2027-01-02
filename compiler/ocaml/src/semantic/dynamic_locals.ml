(* SPDX-License-Identifier: MIT *)
(* Dynamic code (Dynamic): the locals that a function of it assigns, declared as Anys. *)

open Syntax
module A = Ast

(* Files that are dynamic code without the marker: the REPL's program (compiler/ocaml/src/cli/repl.ml) *)
let forced : string list ref = ref []

(* SNAKEHEAD_DYNAMIC_WHY=1: why a marked module is taken with its names as Anys, on standard error *)
let why = ref (Sys.getenv_opt "SNAKEHEAD_DYNAMIC_WHY" <> None)
(* =2: and why each expression whose operands all have types is not checked as an ordinary module has it (Check_expr.typed_first) *)
let why_ordinary = Sys.getenv_opt "SNAKEHEAD_DYNAMIC_WHY" = Some "2"

(* The variables such a file has beside those it assigns: the ones the REPL's earlier chunks
   assigned, whose statements are not in the program any more *)
let known : string list ref = ref []

(* Whether a name nothing binds is left to the run in such a file, where reading it raises
   NameError: at the REPL's prompt, where a function is often typed before the ones it calls *)
let late_names = ref false
(* The modules that the prompt imports itself, by Python's names: one that says no mode is taken in the prompt's. And the mode of each that
   the session has, by its file, which it keeps, as the device has its code *)
let at_prompt : string list ref = ref []
let session_modes : (string, Syntax.Dialect.t) Hashtbl.t = Hashtbl.create 8
(* the names so left, since it was emptied *)
let late : string list ref = ref []

(* Whether a function of [body] has a parameter without a hint (self and cls apart) *)
let rec lacks_hints (body : A.stmt list) =
  List.exists (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef f ->
        let a = f.fargs in
        List.exists (fun (x : A.arg) -> x.annotation = None && x.name <> "self" && x.name <> "cls")
          (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg)
      | A.ClassDef c -> lacks_hints c.cbody
      | _ -> false) body

(* `dynamic` in the comment at the file's top *)
let is_dynamic_source src = Options.dialect src = Some Syntax.Dialect.Python

let any_ann loc = A.mk (A.Name "Any") loc
let none loc = A.mk (A.Constant A.None_) loc

(* Which of the names without a hint are Anys: all of them, or the module's exceptions (Anys) *)
let path = ref ""
let is_any k = Anys.is !path k
let local (at : A.loc) n = is_any (Anys.Local (!path, Anys.at at, n))
let global n = is_any (Anys.Global (!path, n)) || String.starts_with ~prefix:"_dyncls_" n
(* a dunder method's parameters: an operation on Anys calls it, with anything *)
let is_dunder n = n <> "__init__" && String.length n > 4 && String.starts_with ~prefix:"__" n && String.ends_with ~suffix:"__" n

(* The names a target binds (x, a.b no, (x, y), [x, *y]). *)
let rec target_names (e : A.expr) =
  match e.desc with
  | A.Name n -> [ n ]
  | A.Tuple xs | A.List xs -> List.concat_map target_names xs
  | A.Starred x -> target_names x
  | _ -> []

(* The names an expression binds with `:=` outside comprehensions' own scopes (a walrus inside a
   comprehension binds in the function, as in Python). *)
let rec walrus_names (e : A.expr) =
  let sub = List.concat_map walrus_names in
  match e.desc with
  | A.NamedExpr (t, v) -> target_names t @ walrus_names v
  | A.Lambda _ -> []
  | A.BoolOp (_, xs) | A.List xs | A.Tuple xs | A.Set xs | A.JoinedStr xs -> sub xs
  | A.BinOp (a, _, b) -> sub [ a; b ]
  | A.UnaryOp (_, a) | A.Starred a | A.Await a | A.YieldFrom a | A.Attribute (a, _) -> walrus_names a
  | A.Yield a -> (match a with Some a -> walrus_names a | None -> [])
  | A.IfExp (a, b, c) -> sub [ a; b; c ]
  | A.Dict (ks, vs) -> sub (List.filter_map Fun.id ks @ vs)
  | A.ListComp (x, cs) | A.SetComp (x, cs) | A.GeneratorExp (x, cs) ->
    walrus_names x @ List.concat_map (fun (c : A.comprehension) -> sub (c.iter :: c.ifs)) cs
  | A.DictComp (k, v, cs) -> sub [ k; v ] @ List.concat_map (fun (c : A.comprehension) -> sub (c.iter :: c.ifs)) cs
  | A.Compare (a, _, bs) -> sub (a :: bs)
  | A.Call (f, args, kws) -> sub (f :: args @ List.map (fun (k : A.keyword) -> k.value) kws)
  | A.FormattedValue (a, _, s) -> walrus_names a @ (match s with Some s -> walrus_names s | None -> [])
  | A.Subscript (a, b) -> sub [ a; b ]
  | A.Slice (a, b, c) -> sub (List.filter_map Fun.id [ a; b; c ])
  | A.Constant _ | A.Name _ -> []

(* What a block assigns, what it annotates, and what it declares global or nonlocal or binds
   otherwise (def, class, import): not entering nested functions or classes. *)
type scan = { mutable assigned : string list; mutable kept : string list }

let rec scan_block (sc : scan) (body : A.stmt list) = List.iter (scan_stmt sc) body

and scan_stmt sc (s : A.stmt) =
  let assign ns = sc.assigned <- sc.assigned @ List.filter (fun n -> not (List.mem n sc.assigned)) ns in
  let keep ns = sc.kept <- ns @ sc.kept in
  let exprs es = List.iter (fun e -> assign (walrus_names e)) es in
  match s.s with
  | A.FunctionDef f -> keep [ f.fname ]
  | A.ClassDef c -> keep [ c.cname ]
  | A.Assign (ts, v) -> List.iter (fun t -> assign (target_names t)) ts; exprs [ v ]
  | A.AugAssign (t, _, v) -> assign (target_names t); exprs [ v ]
  | A.AnnAssign (t, _, v, _) -> keep (target_names t); exprs (Option.to_list v)
  | A.For (t, it, body, orelse) -> assign (target_names t); exprs [ it ]; scan_block sc body; scan_block sc orelse
  | A.While (c, body, orelse) -> exprs [ c ]; scan_block sc body; scan_block sc orelse
  | A.If (c, a, b) -> exprs [ c ]; scan_block sc a; scan_block sc b
  | A.With (items, body) ->
    List.iter (fun (w : A.withitem) ->
        exprs [ w.context_expr ];
        Option.iter (fun t -> assign (target_names t)) w.optional_vars) items;
    scan_block sc body
  | A.Try (body, handlers, orelse, final) ->
    scan_block sc body;
    (* an except clause's `as` name is the clause's own; one the function also assigns elsewhere is
       declared as any other, and unbound where the clause ends (Check_control.check_try); so is one that a
       clause inside this one binds again *)
    List.iter (fun (h : A.handler) ->
        Option.iter (fun n -> if Hashtbl.mem (Syntax.Ast_walk.handler_names h.hbody) n then assign [ n ]) h.hname;
        scan_block sc h.hbody) handlers;
    scan_block sc orelse;
    scan_block sc final
  | A.Import aliases ->
    keep (List.map (fun (a : A.alias) ->
        match a.asname with Some n -> n | None -> List.hd (String.split_on_char '.' a.aname)) aliases)
  | A.ImportFrom (_, aliases, _) -> keep (List.map (fun (a : A.alias) -> Option.value a.asname ~default:a.aname) aliases)
  | A.Global ns | A.Nonlocal ns -> keep ns
  | A.Match (subject, cases) ->
    exprs [ subject ];
    List.iter (fun (c : A.match_case) -> assign (Ast_walk.pattern_names c.pattern); Option.iter (fun g -> exprs [ g ]) c.guard; scan_block sc c.mbody) cases
  | A.Return e -> exprs (Option.to_list e)
  | A.Expr e -> exprs [ e ]
  | A.Raise (a, b) -> exprs (Option.to_list a @ Option.to_list b)
  | A.Assert (a, b) -> exprs (a :: Option.to_list b)
  | A.Delete ts -> List.iter (fun t -> assign (target_names t)) ts
  | A.Pass | A.Break | A.Continue -> ()

(* The variables to declare as Any: assigned, and not kept otherwise. *)
let to_declare ~params body =
  let sc = { assigned = []; kept = params } in
  scan_block sc body;
  List.filter (fun n -> not (List.mem n sc.kept)) sc.assigned

let declaration loc n = { A.s = A.AnnAssign (A.mk (A.Name n) loc, any_ann loc, Some (none loc), true); sloc = loc }

(* A local's: its value "unbound" (a word no Any is), so that a read before an assignment raises
   UnboundLocalError as in CPython: Defassign finds the reads that may come first, and the VM
   checks those *)
let unbound_name = "<unbound>"

(* The prompt's own built-ins (late_names): dir(x), and the names it completes `x.` with, a method's
   with "(" after it *)
let members_name = "<members>"
(* a value of whatever type is expected: the result of a function whose body is left out, since the
   device has it (the REPL's Interface) *)
let stub_name = "<stub>"
(* whether a variable is bound: <bound>(x), the read of x at a line below 0, which is not tested *)
let bound_name = "<bound>"
(* <answer>(s): the text s to the host, apart from what a program prints; <peek>(x, "n"): x.n where that
   runs no property *)
let answer_name = "<answer>"
let peek_name = "<peek>"
let local_declaration loc n =
  { A.s = A.AnnAssign (A.mk (A.Name n) loc, any_ann loc, Some (A.mk (A.Name unbound_name) loc), true); sloc = loc }

(* A for loop's targets through hidden names: `for x in it` is `for _dyn_x_L_C in it: x =
   _dyn_x_L_C; ...`, when x is one of [declared]. *)
let rec loops declared (body : A.stmt list) : A.stmt list = List.map (loop_stmt declared) body

and loop_stmt declared (s : A.stmt) : A.stmt =
  let sub = loops declared in
  match s.s with
  | A.For (t, it, body, orelse) ->
    let names = target_names t in
    let body = sub body and orelse = sub orelse in
    if not (List.exists (fun n -> List.mem n declared) names) then { s with s = A.For (t, it, body, orelse) }
    else begin
      let hidden n = Printf.sprintf "_dyn_%s_%d_%d" n s.sloc.line s.sloc.col in
      let rec rename (e : A.expr) =
        match e.desc with
        | A.Name n when List.mem n declared -> { e with desc = A.Name (hidden n) }
        | A.Tuple xs -> { e with desc = A.Tuple (List.map rename xs) }
        | A.List xs -> { e with desc = A.List (List.map rename xs) }
        | A.Starred x -> { e with desc = A.Starred (rename x) }
        | _ -> e in
      let sets = List.filter_map (fun n ->
          if List.mem n declared then
            Some { A.s = A.Assign ([ A.mk (A.Name n) t.loc ], A.mk (A.Name (hidden n)) t.loc); sloc = t.loc }
          else None) names in
      { s with s = A.For (rename t, it, sets @ body, orelse) }
    end
  | A.While (c, body, orelse) -> { s with s = A.While (c, sub body, sub orelse) }
  | A.If (c, a, b) -> { s with s = A.If (c, sub a, sub b) }
  | A.With (items, body) -> { s with s = A.With (items, sub body) }
  | A.Try (body, handlers, orelse, final) ->
    { s with s = A.Try (sub body, List.map (fun (h : A.handler) -> { h with hbody = sub h.hbody }) handlers, sub orelse, sub final) }
  | A.Match (subject, cases) -> { s with s = A.Match (subject, List.map (fun (c : A.match_case) -> { c with mbody = sub c.mbody }) cases) }
  | _ -> s

let dunder_ret = function
  | "__init__" | "__post_init__" | "__setattr__" | "__delattr__" | "__setitem__" | "__delitem__" -> Some "None"
  | "__str__" | "__repr__" | "__format__" -> Some "str"
  | "__len__" | "__hash__" | "__index__" | "__int__" -> Some "int"
  | "__bool__" | "__eq__" | "__ne__" | "__lt__" | "__le__" | "__gt__" | "__ge__" | "__contains__" -> Some "bool"
  | "__float__" -> Some "float"
  | _ -> None
