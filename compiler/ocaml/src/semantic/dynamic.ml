(* SPDX-License-Identifier: MIT *)
(* Dynamic code (docs/design/microcontroller.md, 9.8). A module that says `# snakehead: mode=python`
   on a line of its own near its top, or the REPL's program, is rewritten before it is checked so
   that every name it leaves unannotated is an Any; the checker then lets an Any of such a module
   be used without narrowing, each use a dynamic operation (Hir.Dyn) that only the register VM
   runs. Annotated names keep their types and stay as checked as in any module.

   The rewrite:
   - a parameter without an annotation: `: Any` (a method's self excepted); a function without a
     return annotation: `-> Any`, or `-> None` for __init__ and the protocol's type for the
     dunders whose result Snakehead types (__str__, __repr__: str; __len__, __hash__: int;
     __bool__ and the comparisons: bool);
   - each local a function assigns (not a parameter, a global, a nonlocal, a name it annotates,
     a function, a class or an import): `x: Any = None` first thing in its body;
   - each global the module's top level assigns without an annotation: `x: Any = None` before the
     module's first statement that is not a docstring or an import;
   - a for loop's targets: a hidden name each, the variables assigned from them first thing in
     the body, so that a typed iterable (a range) still runs typed;
   - in a class's __init__, `self.x = v`, the first for each x the class does not annotate:
     `self.x: Any = v` (fields).
   A local read before it is assigned raises UnboundLocalError, as in CPython (local_declaration);
   a module variable read before it is assigned holds None, where CPython raises NameError. *)
open Syntax
module A = Ast

(* Files that are dynamic code without the marker: the REPL's program (compiler/ocaml/src/cli/repl.ml) *)
let forced : string list ref = ref []

(* SNAKEHEAD_DYNAMIC_WHY=1: why a marked module is taken with its names as Anys, on standard error *)
let why = ref (Sys.getenv_opt "SNAKEHEAD_DYNAMIC_WHY" <> None)
(* =2: and why each expression whose operands all have types is not checked as an ordinary module has it (Check.typed_first) *)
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
       declared as any other, and unbound where the clause ends (Check.check_try); so is one that a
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

(* The fields of self a target assigns (self.x, (self.x, y)). *)
let rec self_targets (t : A.expr) =
  match t.desc with
  | A.Attribute ({ desc = A.Name "self"; _ }, x) -> [ x ]
  | A.Tuple xs | A.List xs -> List.concat_map self_targets xs
  | A.Starred x -> self_targets x
  | _ -> []

(* The fields of self a block assigns, in order; with [~surely], only those every path through it
   assigns. *)
let rec assigned_fields ~surely (body : A.stmt list) =
  let block = assigned_fields ~surely in
  let both a b = if surely then List.filter (fun x -> List.mem x b) a else a @ b in
  List.concat_map (fun (s : A.stmt) ->
      match s.s with
      | A.Assign (ts, _) -> List.concat_map self_targets ts
      | A.If (_, a, b) -> both (block a) (block b)
      | A.With (items, a) -> List.concat_map (fun (w : A.withitem) -> List.concat_map self_targets (Option.to_list w.optional_vars)) items @ block a
      | A.For (t, _, a, b) -> if surely then block b else self_targets t @ block a @ block b
      | A.While (_, a, b) -> if surely then block b else block a @ block b
      | A.Try (a, hs, b, c) ->
        List.fold_left (fun acc (h : A.handler) -> both acc (block h.hbody)) (block a @ block b) hs @ block c
      | A.Match (_, cases) -> if surely then [] else List.concat_map (fun (c : A.match_case) -> block c.mbody) cases
      | _ -> []) body

(* The orders in which the paths through a block may first assign the fields of self. [above]: and where they call the __init__ of a class above, which
   assigns that one's, by this name among them *)
let above_init = "<__init__>"
let rec field_orders ?(above = false) (body : A.stmt list) =
  let field_orders = field_orders ~above in
  let add seen x = if List.mem x seen then seen else seen @ [ x ] in
  let distinct xs = List.sort_uniq compare xs in
  let after a b = distinct (List.concat_map (fun x -> List.map (List.fold_left add x) b) a) in
  List.fold_left (fun acc (s : A.stmt) ->
      if List.length acc > 16 then acc else
      after acc (match s.s with
        | A.Assign (ts, _) -> [ List.concat_map self_targets ts ]
        | A.If (_, a, b) -> field_orders a @ field_orders b
        | A.With (items, a) -> after [ List.concat_map (fun (w : A.withitem) -> List.concat_map self_targets (Option.to_list w.optional_vars)) items ] (field_orders a)
        | A.For (t, _, a, b) -> after ([] :: after [ self_targets t ] (field_orders a)) (field_orders b)
        | A.While (_, a, b) -> after ([] :: field_orders a) (field_orders b)
        | A.Try (a, hs, b, c) ->
          let body = field_orders a in
          (* (a handler runs after any part of the body) *)
          let raised = [] :: List.concat_map (fun (h : A.handler) -> let h = field_orders h.hbody in h @ after body h) hs in
          after (after body (field_orders b) @ raised) (field_orders c)
        | A.Match (_, cases) -> [] :: List.concat_map (fun (c : A.match_case) -> field_orders c.mbody) cases
        | A.Expr { desc = A.Call ({ desc = A.Attribute (_, "__init__"); _ }, _, _); _ } when above -> [ [ above_init ] ]
        | _ -> [ [] ])) [ [] ] body

(* The classes vars() refuses an object of, as the order in which its attributes were first set is not known: by
   name those whose __init__ has paths that set them in different orders; as "+C" those that give some objects an
   attribute, which comes before those of a class below. With each, the attributes it is for: those that an exception holds
   itself are none of vars()'s (Check.dyn_vars). Lifetime: one program (Front.load_program). *)
let unordered : (string, string list) Hashtbl.t = Hashtbl.create 4
let asks_vars = ref false   (* (whether the module at hand asks for the dict of an object's attributes) *)
let not_in_order_now : (string * string list) list ref = ref []   (* those of the module being loaded, the last first (Library_store) *)
let not_in_order n xs =
  not_in_order_now := (n, xs) :: !not_in_order_now;
  Hashtbl.replace unordered n (xs @ Option.value (Hashtbl.find_opt unordered n) ~default:[])

(* The fields __init__ sets, declared Any (those of [annotated] excepted): the first `self.x = v` of
   its own statements is `self.x: Any = v`; one that a statement's every path sets (an if's two
   branches), or that is set again later, is declared None before it; one set on some paths only is
   an attribute the object may not have, as in CPython (setattr(self, "x", v)), but an exception's
   ([may_lack] false), which is None there. One with the name of a method of the class ([methods]) is such an attribute too: a
   class has no field and method of one name. *)
let fields ~cname ~may_lack ~methods annotated (body : A.stmt list) =
  let seen = ref (methods @ annotated) in
  let self_attr loc x = A.mk (A.Attribute (A.mk (A.Name "self") loc, x)) loc in
  let declare loc x = seen := x :: !seen; { A.s = A.AnnAssign (self_attr loc x, any_ann loc, Some (none loc), false); sloc = loc } in
  let rec set_attrs lacked (s : A.stmt) =
    let block = List.concat_map (set_attrs lacked) in
    let lacks (t : A.expr) = match t.desc with A.Attribute ({ desc = A.Name "self"; _ }, x) -> List.mem x lacked | _ -> false in
    let one (s : A.stmt) = [ s ] in
    match s.s with
    (* self.x, y = v: a name for the value of self.x, which is set after it *)
    | A.Assign (ts, v) when (match ts with [ t ] -> not (lacks t) | _ -> true) && List.exists (fun x -> List.mem x lacked) (List.concat_map self_targets ts) ->
      let held = ref [] in
      let rec target (t : A.expr) = match t.desc with
        | _ when lacks t ->
          let n = Names.hidden (Printf.sprintf "attribute%d" (List.length !held)) in
          held := (t, n) :: !held;
          { t with desc = A.Name n }
        | A.Tuple xs -> { t with desc = A.Tuple (List.map target xs) }
        | A.List xs -> { t with desc = A.List (List.map target xs) }
        | A.Starred x -> { t with desc = A.Starred (target x) }
        | _ -> t in
      let ts = List.map target ts in
      { s with s = A.Assign (ts, v) }
      :: List.concat_map (fun ((t : A.expr), n) -> set_attrs lacked { s with s = A.Assign ([ t ], A.mk (A.Name n) t.loc) }) (List.rev !held)
    | _ -> one @@
    match s.s with
    | A.Assign ([ { desc = A.Attribute ({ desc = A.Name "self"; _ } as o, x); loc } ], v) when List.mem x lacked ->
      { s with s = A.Expr (A.mk (A.Call (A.mk (A.Name "setattr") loc, [ o; A.mk (A.Constant (A.Str x)) loc; v ], [])) loc) }
    | A.If (c, a, b) -> { s with s = A.If (c, block a, block b) }
    | A.For (t, it, a, b) -> { s with s = A.For (t, it, block a, block b) }
    | A.While (c, a, b) -> { s with s = A.While (c, block a, block b) }
    | A.With (items, a) -> { s with s = A.With (items, block a) }
    | A.Try (a, hs, b, c) -> { s with s = A.Try (block a, List.map (fun (h : A.handler) -> { h with hbody = block h.hbody }) hs, block b, block c) }
    | A.Match (e, cases) -> { s with s = A.Match (e, List.map (fun (c : A.match_case) -> { c with mbody = block c.mbody }) cases) }
    | _ -> s in
  let unseen xs = List.sort_uniq compare (List.filter (fun x -> not (List.mem x !seen)) xs) in
  let rec go = function
    | [] -> []
    | ({ A.s = A.Assign ([ ({ desc = A.Attribute ({ desc = A.Name "self"; _ }, x); _ } as t) ], v); _ } as s) :: rest when not (List.mem x !seen) ->
      seen := x :: !seen;
      let s = { s with A.s = A.AnnAssign (t, any_ann t.loc, Some v, false) } in
      s :: go rest
    | s :: rest ->
      let sure = unseen (assigned_fields ~surely:true [ s ]) in
      let later = assigned_fields ~surely:true rest in
      let some = List.filter (fun x -> not (List.mem x sure)) (unseen (assigned_fields ~surely:false [ s ])) in
      let again, lacked = List.partition (fun x -> not may_lack || List.mem x later) some in
      (* (those that one path assigns before the __init__ above runs and another after it: where the module asks for vars(), attributes too, which the
         object has in the order that it gets them; else a program that asks elsewhere is refused them) *)
      let moved =
        let rec before = function x :: rest when x <> above_init -> x :: before rest | _ -> [] in
        let firsts = List.map before (List.filter (List.mem above_init) (field_orders ~above:true [ s ])) in
        List.filter (fun x -> List.exists (List.mem x) firsts && not (List.for_all (List.mem x) firsts)) sure in
      if moved <> [] && not (may_lack && !asks_vars) then not_in_order cname moved;
      let sure, lacked = if may_lack && !asks_vars then (List.filter (fun x -> not (List.mem x moved)) sure, lacked @ moved) else (sure, lacked) in
      let sure = match List.sort_uniq compare (List.filter_map (fun order ->
          let mine = List.filter (fun x -> List.mem x sure || List.mem x lacked) order in
          if List.for_all (fun x -> List.mem x mine) sure then Some mine else None) (field_orders [ s ])) with
        | [ order ] -> List.filter (fun x -> List.mem x sure) order
        | orders ->
          let own = List.sort_uniq compare (List.map (List.filter (fun x -> List.mem x sure)) orders) in
          let rec late = function x :: rest -> if List.mem x lacked then List.exists (fun y -> List.mem y sure) rest || late rest else late rest | [] -> false in
          if List.length own <> 1 || List.exists late orders then not_in_order cname (sure @ lacked);
          (match own with [ order ] -> order | _ -> sure) in
      if again <> [] then not_in_order cname again;
      if lacked <> [] then not_in_order ("+" ^ cname) lacked;
      let decls = List.map (declare s.sloc) (sure @ again) in
      let s = if lacked = [] then [ s ] else set_attrs lacked s in
      decls @ s @ go rest in
  (if not may_lack then
     match List.find_opt (fun x -> List.mem x methods) (assigned_fields ~surely:false body) with
     | Some x -> Syntax.Diag.error (List.hd body).A.sloc "self.%s of an exception whose class has a method %s is not supported yet" x x
     | None -> ());
  go (if methods = [] then body else List.concat_map (set_attrs methods) body)

(* Whether a body returns a value or yields (not looking into nested functions and classes);
   with [~only_yield], whether it yields *)
let rec returns_value ?(only_yield = false) (body : A.stmt list) = List.exists (stmt_returns ~only_yield) body

and stmt_returns ~only_yield (s : A.stmt) =
  let returns_value = returns_value ~only_yield in
  let rec yields (e : A.expr) =
    match e.desc with
    | A.Yield _ | A.YieldFrom _ | A.Await _ -> true
    | A.Lambda _ | A.ListComp _ | A.SetComp _ | A.DictComp _ | A.GeneratorExp _ -> false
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

(* The methods that give None alone and that another class's overrides with one that gives a value (Decl.overrides
   finds them): by the module's path and the def's place. Their result is an Any, for what calls one may get the
   other's. [found]: whether this load found more, for which the program is loaded again. Lifetime: one program
   (Front.load_program). *)
let gives_more : (string * (int * int), unit) Hashtbl.t = Hashtbl.create 4
let found_more = ref false
let may_give_more path (at : A.loc) =
  let key = (path, Anys.at at) in
  if Hashtbl.mem gives_more key then false else (Hashtbl.replace gives_more key (); found_more := true; true)

(* The hidden parameter of a `*args` or `**kwargs` *)
let packed_name n = "_dyn_" ^ n

(* What the module binds at any depth, an enclosing function's names too, and whether it speaks of bytes at all (Typed_loops) *)
let module_binds : (string, unit) Hashtbl.t Lazy.t ref = ref (lazy (Hashtbl.create 1))
let speaks_of_bytes = ref false
let note_module (m : A.module_) =
  module_binds := lazy (
    let t = Hashtbl.create 64 in
    List.iter (Typed_loops.bound_names t) m.body;
    t);
  let found = ref false and nodes = ref 0 in
  let look (e : A.expr) = incr nodes; (match e.desc with
      | A.Name ("bytes" | "bytearray") | A.Constant (A.Bytes _) -> found := true
      | _ -> ()); e in
  if !Typed_loops.enabled then List.iter (fun s -> ignore (Ctxmgr.map_stmt look s)) m.body;
  Typed_loops.start_module !nodes;
  speaks_of_bytes := !found

let returns_none (last : A.stmt) = { A.s = A.Return (Some (none last.sloc)); sloc = last.sloc }

let rec func ~at ~is_method ?(cname = "") ?(looked_up = true) ?(may_lack = true) ?(methods = []) ~class_fields (f : A.funcdef) : A.funcdef =
  (* (a special method is called with whatever a dynamic operation meets; an operator's own, and an index's, keeps the type that the solver has for
     what it meets, which such a call converts to) *)
  let any n = local at n || (is_method && is_dunder f.fname && not (!Anys.flow_operand (Anys.Local (!path, Anys.at at, n)) f.fname)) in
  let ann (x : A.arg) = match x.annotation with
    | Some _ -> x
    | None when not (any x.name) && not (String.starts_with ~prefix:(packed_name "") x.name) -> x
    | None when is_method && f.fname = "__format__" -> { x with annotation = Some (A.mk (A.Name "str") x.aloc) }
    | None -> { x with annotation = Some (any_ann x.aloc) } in
  let a = f.fargs in
  let posonly, args =
    match (is_method, a.posonlyargs, a.args) with
    | true, self :: rest, args -> (self :: List.map ann rest, List.map ann args)
    | true, [], [ self; spec ] when f.fname = "__format__" && spec.annotation = None ->
      ([], [ self; { spec with annotation = Some (A.mk (A.Name "str") spec.aloc) } ])
    | true, [], self :: rest -> ([], self :: List.map ann rest)
    | _ -> (List.map ann a.posonlyargs, List.map ann a.args) in
  (* *args and **kwargs without annotations: Anys in the body, set from hidden parameters (a
     tuple[Any, ...] and a dict[str, Any]) *)
  let packed = List.filter (fun (x : A.arg) -> x.annotation = None && any x.name) (Option.to_list a.vararg @ Option.to_list a.kwarg) in
  let hide (x : A.arg) = if List.memq x packed then { x with name = packed_name x.name } else x in
  let fargs = { a with posonlyargs = posonly; args; vararg = Option.map (fun x -> ann (hide x)) a.vararg;
                       kwonlyargs = List.map ann a.kwonlyargs; kwarg = Option.map (fun x -> ann (hide x)) a.kwarg } in
  let falls = ref [] in
  (* (at the REPL's prompt a later chunk's class may override any: a call looks a plain method up by its
     name, and the others give an Any for it) *)
  let more = (Hashtbl.mem gives_more (!path, Anys.at at) || (!Class_consts.open_ended && not looked_up && not (returns_value f.body)))
             && (match f.returns with None | Some { desc = A.Constant A.None_; _ } -> true | _ -> false) in
  let setter = is_method && List.exists (fun (d : A.expr) -> match d.desc with A.Attribute (_, "setter") -> true | _ -> false) f.decorators in
  let returns = match f.returns with
    | Some r when not more -> Some r
    | None when setter && not (returns_value f.body) -> Some (none { A.no_loc with line = 0 })   (* (Decl.declare_setter) *)
    | None when not more && not (is_any (Anys.Result (!path, Anys.at at)) || (is_method && dunder_ret f.fname <> None)) -> None
    | _ ->
      let loc = { A.no_loc with line = 0 } in
      (* (a generic function's hints are gone, those of its overloads too, whose bodies say nothing of the result) *)
      let of_overload = List.exists (fun (d : A.expr) -> match d.desc with A.Name "overload" | A.Attribute (_, "overload") -> true | _ -> false) f.decorators in
      let t = match (if is_method then dunder_ret f.fname else None) with
        | Some t -> t
        | None -> if more then "Any" else if returns_value ~only_yield:true f.body then "Generator" (* (any may be sent to, and delegated to) *) else if returns_value f.body || of_overload then "Any" else "None" in
      (* a path past the end of a function that returns values elsewhere returns None *)
      (match List.rev f.body with
       | [] | { A.s = A.Return _ | A.Raise _; _ } :: _ -> ()
       | last :: _ -> if t = "Any" then falls := [ returns_none last ]);
      Some (match t with
          | "None" -> none loc
          | "Iterator" -> A.mk (A.Subscript (A.mk (A.Name "Iterator") loc, any_ann loc)) loc   (* a generator *)
          | "Generator" -> A.mk (A.Subscript (A.mk (A.Name "Generator") loc, A.mk (A.Tuple [ any_ann loc; any_ann loc; any_ann loc ]) loc)) loc
          | t -> A.mk (A.Name t) loc) in
  (match List.rev f.body with
   (* (not one whose result has a type of its own, __str__'s: that it may reach its end is the error) *)
   | last :: _ when !falls = [] && f.returns = None && not (is_method && dunder_ret f.fname <> None) && Hashtbl.mem Anys.names (Anys.Ends (!path, Anys.at at)) -> falls := [ returns_none last ]
   | _ -> ());
  let params = List.map (fun (x : A.arg) -> x.name) (fargs.posonlyargs @ fargs.args @ fargs.kwonlyargs)
               @ List.map (fun (x : A.arg) -> x.name) (Option.to_list fargs.vararg @ Option.to_list fargs.kwarg) in
  let params = List.map (fun (x : A.arg) -> x.name) packed @ params in
  let f = { f with body = Typed_loops.body ~path:!path ~any:(fun n -> local at n || !Anys.flow_untyped (Anys.Local (!path, Anys.at at, n))) ~module_binds:!module_binds ~bytes:!speaks_of_bytes ~params f.body } in
  let early = List.filter (local at) (Syntax.Early_names.S.elements (Syntax.Early_names.of_function f)) in
  let declared = List.filter (local at) (to_declare ~params f.body) in
  let declared = declared @ List.filter (fun n -> not (List.mem n declared)) early in
  let body = loops (List.map (fun (x : A.arg) -> x.name) packed @ declared) (nested f.body) in
  let body = if is_method && f.fname = "__init__" then fields ~cname ~may_lack ~methods (class_fields @ typed_fields body) body else body in
  let decls = List.map (fun n ->
      let loc = match f.body with s :: _ -> s.sloc | [] -> A.no_loc in
      local_declaration loc n) declared in
  let unpacked = List.map (fun (x : A.arg) ->
      { A.s = A.AnnAssign (A.mk (A.Name x.name) x.aloc, any_ann x.aloc, Some (A.mk (A.Name (packed_name x.name)) x.aloc), true); sloc = x.aloc }) packed in
  (* (a body of `...` gives None, as one of pass) *)
  let body = if not more then body else
      List.map (fun (s : A.stmt) -> match s.s with A.Expr { desc = A.Constant A.Ellipsis; _ } -> { s with s = A.Pass } | _ -> s) body in
  { f with fargs; returns; body = unpacked @ decls @ body @ !falls }

(* the fields whose types are inferred *)
and typed_fields body = List.filter (fun x -> not (is_any (Anys.Field x))) (assigned_fields ~surely:false body)

(* the functions and classes inside a block *)
and nested (body : A.stmt list) = List.map nested_stmt body

and nested_stmt (s : A.stmt) =
  match s.s with
  | A.FunctionDef f -> { s with s = A.FunctionDef (func ~at:s.sloc ~is_method:false ~class_fields:[] f) }
  | A.ClassDef c -> { s with s = A.ClassDef (cls c) }
  | A.If (c, a, b) -> { s with s = A.If (c, nested a, nested b) }
  | A.For (t, it, a, b) -> { s with s = A.For (t, it, nested a, nested b) }
  | A.While (c, a, b) -> { s with s = A.While (c, nested a, nested b) }
  | A.With (items, a) -> { s with s = A.With (items, nested a) }
  | A.Try (a, hs, b, c) -> { s with s = A.Try (nested a, List.map (fun (h : A.handler) -> { h with hbody = nested h.hbody }) hs, nested b, nested c) }
  | _ -> s

and cls (c : A.classdef) : A.classdef =
  (* class C(object): object is every class's base *)
  let c = { c with bases = List.filter (fun (b : A.expr) -> b.desc <> A.Name "object") c.bases } in
  let annotated = List.concat_map (fun (s : A.stmt) ->
      match s.s with A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) -> [ n ] | _ -> []) c.cbody in
  let may_lack = not (List.exists (fun (b : A.expr) -> match b.desc with
      | A.Name n | A.Attribute (_, n) ->
        List.exists (fun suffix -> String.ends_with ~suffix n) [ "Error"; "Exception"; "Warning"; "Exit"; "Interrupt"; "Iteration" ]
      | _ -> false) c.bases) in
  let methods = List.filter_map (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef { fname; decorators; _ }
        when not (List.exists (fun (d : A.expr) -> match d.desc with A.Name ("property" | "cached_property") | A.Attribute _ -> true | _ -> false) decorators) ->
        Some fname
      | _ -> None) c.cbody in
  let cbody = List.map (fun (s : A.stmt) ->
      match s.s with
      | A.FunctionDef f ->
        let static = List.exists (fun (d : A.expr) -> match d.desc with A.Name "staticmethod" -> true | _ -> false) f.decorators in
        let looked_up = is_dunder f.fname || not (List.exists (fun (d : A.expr) -> match d.desc with
            | A.Name ("property" | "staticmethod" | "classmethod") -> true | _ -> false) f.decorators) in
        { s with s = A.FunctionDef (func ~at:s.sloc ~methods ~is_method:(not static) ~cname:c.cname ~looked_up ~may_lack ~class_fields:annotated f) }
      | A.ClassDef k -> { s with s = A.ClassDef (cls k) }
      | _ -> s) c.cbody in
  { c with cbody }

(* Whether the module imports [name] from [modname] already. *)
let imports ~modname name (body : A.stmt list) =
  List.exists (fun (s : A.stmt) ->
      match s.s with
      | A.ImportFrom (Some m, aliases, 0) when m = modname -> List.exists (fun (a : A.alias) -> a.aname = name && a.asname = None) aliases
      | _ -> false) body

(* Whether a function of the module (a method, a nested one) is a generator the rewrite
   annotates -> Iterator[Any] *)
let rec has_generator (body : A.stmt list) =
  List.exists (fun (s : A.stmt) ->
      match s.s with
      | A.FunctionDef f -> (f.returns = None && returns_value ~only_yield:true f.body) || has_generator f.body
      | A.ClassDef c -> has_generator c.cbody
      | A.If (_, a, b) | A.While (_, a, b) | A.For (_, _, a, b) -> has_generator a || has_generator b
      | A.Try (a, hs, b, c) -> has_generator a || List.exists (fun (h : A.handler) -> has_generator h.hbody) hs || has_generator b || has_generator c
      | A.With (_, a) -> has_generator a
      | _ -> false) body

(* Whether a generator expression is anywhere in the module (Check.dyn_genexp annotates its generator
   -> Iterator[Any] too) *)
let has_genexp (m : A.module_) =
  let rec e (x : A.expr) = (match x.desc with A.GeneratorExp _ -> true | _ -> false) || List.exists e (Ast_walk.children x) in
  let rec s (x : A.stmt) =
    List.exists e (Ast_walk.stmt_exprs x)
    || (match x.s with
        | A.FunctionDef f -> List.exists s f.body
        | A.ClassDef c -> List.exists s c.cbody
        | _ -> List.exists (List.exists s) (Ast_walk.blocks x)) in
  List.exists s m.body

(* Where a class of dynamic code gives an attribute its value, which is a variable of the module by then: by the file, the class and
   the name (Decl.private_clashes) *)
let attr_places : (string * string * string, A.loc) Hashtbl.t = Hashtbl.create 16
(* ... and the value the body gives it, the attributes before it by the names of their variables *)
let attr_values : (string * string * string, A.expr) Hashtbl.t = Hashtbl.create 16

(* The class attributes of a module's classes (class C: x = 1): module variables
   _dyncls_C$_x, assigned after the class, which the VM finds by the object's class and its bases
   (dynamic.inc, class_attr), so that a subclass's own value is read. *)
(* The places of the names that a value in a class body reads in the class's own scope: not those in a function, nor in a
   comprehension but in what its first `for` goes over, which see the module's *)
let rec class_scope (e : A.expr) : A.loc list = match e.desc with
  | A.Name _ -> [ e.loc ]
  | A.Lambda (a, _) -> List.concat_map class_scope (a.defaults @ List.filter_map Fun.id a.kw_defaults)
  | A.ListComp (_, gs) | A.SetComp (_, gs) | A.GeneratorExp (_, gs) | A.DictComp (_, _, gs) -> (match gs with g :: _ -> class_scope g.iter | [] -> [])
  | _ -> List.concat_map class_scope (Ast_walk.children e)

let class_attr_global cls n = Syntax.Made.name Syntax.Made.class_attr [ cls; n ]

(* The kinds stdlib/_enum.py has *)
let enum_kinds = [ "Enum"; "IntEnum"; "StrEnum"; "Flag"; "IntFlag" ]
(* Those that are of dynamic code in the module being read: a standard module's IntEnum (calendar.Day) is
   an int to typed code, which imports it more often *)
let own_kinds = ref enum_kinds

(* An Enum class whose members are values of the compiler's own (Hir.TEnum), which an Any does not
   hold: those whose values combine, and a standard module's IntEnums *)
let is_enum (c : A.classdef) =
  List.exists (fun (b : A.expr) -> match b.desc with
      | A.Name n | A.Attribute (_, n) -> List.mem n [ "IntEnum"; "StrEnum"; "Flag"; "IntFlag" ] && not (List.mem n !own_kinds)
      | _ -> false) c.bases

(* An Enum of dynamic code is a class like any other, derived from stdlib/_enum.py's Enum, and its
   members are objects of it, held as class attributes, so that a variable, a list or an attribute
   holds one, `is` finds it the same and its methods are the class's:

       class Color(Enum):          class Color(Enum):
           RED = 1                     def low(self): ...
           BLUE = auto()    -->    Color.__members__ = {}
           def low(self): ...      Color.RED = Color._add_(Color.__members__, <member>(Color, "RED", 1))
                                   Color.BLUE = Color._add_(Color.__members__, <member>(Color, "BLUE", Color._auto_(Color.__members__, "BLUE", 1)))

   (each Color.x its module variable, as every class attribute's). <member>(C, ...) makes the
   object, where C(...) looks a member up by its value; so do the runtime's operations on the class
   as a value (for m in C, C["RED"], m in C, len(C)), which read its __members__. An __init__ of the
   class's takes the name and the value before its own parameters. *)
let member_call = "<member>"
let members = "__members__"
let enum_module = "_enum"

(* Whether [c] is an Enum of dynamic code *)
let rec is_enum_class (c : Hir.cls) =
  match c.base with Some b -> is_enum_base b | None -> false
and is_enum_base (b : Hir.cls) = (b.cname = "Enum" && b.cmod = enum_module) || is_enum_class b

(* Whether [c] is one whose members are ints or strs too *)
let rec is_value_enum (c : Hir.cls) =
  match c.base with
  | Some b -> (b.cmod = enum_module && (b.cname = "IntEnum" || b.cname = "StrEnum")) || (b.cmod = "_flags" && b.cname = "IntFlag") || is_value_enum b
  | None -> false

(* Whether [c] is one of dynamic code below [kind], IntEnum or StrEnum *)
let rec is_enum_of kind (c : Hir.cls) =
  match c.base with
  | Some b -> (b.cmod = enum_module && b.cname = kind) || is_enum_of kind b
  | None -> false

(* The names Enum has in a module, and the module with its imports of Enum made stdlib/_enum.py's;
   `import enum` and enum.Enum as well *)
(* class P(enum.Flag): a class below the Flag that `from enum import Flag` gives, which is typed code's *)
(* ... and class S(str, Enum), class N(int, Enum): StrEnum's and IntEnum's, whose text is Enum's *)
let of_flags = [ "Flag"; "IntFlag"; "FlagBoundary"; "STRICT"; "CONFORM"; "EJECT"; "KEEP"; "EnumCheck"; "CONTINUOUS"; "NAMED_FLAGS"; "UNIQUE"; "verify"; "show_flag_values" ]   (* stdlib/_flags.py's *)
let mixed_enums : (string, string) Hashtbl.t = Hashtbl.create 4   (* the latter, each with its type. Lifetime: a module's pass *)
let flags_by_name (body : A.stmt list) =
  Hashtbl.reset mixed_enums;
  let enums = List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.ImportFrom (Some "enum", als, 0) -> List.filter_map (fun (a : A.alias) -> if a.aname = "Enum" then Some (Option.value a.asname ~default:"Enum") else None) als
      | _ -> []) body in
  let modules = List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.Import als -> List.filter_map (fun (a : A.alias) -> if a.aname = "enum" then Some (Option.value a.asname ~default:"enum") else None) als
      | _ -> []) body in
  let used = ref [] in
  let hidden k = "_snk_" ^ k in
  let class_ (s : A.stmt) = match s.s with
    | A.ClassDef c ->
      let base (b : A.expr) = match b.desc with
        | A.Attribute ({ desc = A.Name m; _ }, ("Flag" | "IntFlag" as k)) when List.mem m modules ->
          if not (List.mem k !used) then used := k :: !used;
          { b with desc = A.Name (hidden k) }
        | _ -> b in
      let is_enum (b : A.expr) = match b.desc with
        | A.Name n -> List.mem n enums
        | A.Attribute ({ desc = A.Name m; _ }, "Enum") -> List.mem m modules
        | _ -> false in
      (match c.bases with
       | [ { desc = A.Name ("str" | "int" as t); loc }; e ] when is_enum e && not (List.exists (fun s -> Ast_walk.def_name s = Some t) body) ->
         let k = if t = "str" then "StrEnum" else "IntEnum" in
         Hashtbl.replace mixed_enums c.cname t;
         if not (List.mem k !used) then used := k :: !used;
         let at desc = A.mk desc s.sloc in
         let has n = List.exists (fun (b : A.stmt) -> Ast_walk.def_name b = Some n) c.cbody in
         let self = at (A.Name "self") in
         let arg name = { A.name; annotation = None; aloc = s.sloc } in
         let def fname args value = { s with s = A.FunctionDef { A.fname; body = [ { s with s = A.Return (Some value) } ]; decorators = []; returns = None; type_params = []; is_async = false;
             fargs = { A.posonlyargs = []; args = List.map arg args; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } } } in
         let text = at (A.BinOp (at (A.Attribute (at (A.Attribute (self, "__class__")), "__name__")), A.Add, at (A.BinOp (at (A.Constant (A.Str ".")), A.Add, at (A.Attribute (self, "_name_")))))) in
         let more = (if has "__str__" then [] else [ def "__str__" [ "self" ] text ])
                    @ (if has "__format__" then [] else [ def "__format__" [ "self"; "spec" ] (at (A.Call (at (A.Name (Context.Hidden.builtin "format")), [ at (A.Call (at (A.Name (Context.Hidden.builtin "str")), [ self ], [])); at (A.Name "spec") ], []))) ]) in
         { s with s = A.ClassDef { c with bases = [ A.mk (A.Name ("_snk_" ^ k)) loc ]; cbody = c.cbody @ more } }
       | _ -> { s with s = A.ClassDef { c with bases = List.map base c.bases } })
    | _ -> s in
  let body = if modules = [] && enums = [] then body else List.map class_ body in
  let named (e : A.expr) = match e.desc with
    | A.Attribute ({ desc = A.Name m; _ }, k) when List.mem m modules && List.mem k of_flags && !own_kinds == enum_kinds ->
      if not (List.mem k !used) then used := k :: !used;
      { e with desc = A.Name (hidden k) }
    | _ -> e in
  let body = if modules = [] then body else List.map (Ctxmgr.map_stmt named) body in
  List.fold_left (fun body k -> Syntax.Implicit_import.add ~m:"enum" ~as_:(hidden k) k body) body !used

let enum_imports (body : A.stmt list) =
  let body = flags_by_name body in
  let names = ref [] and modules = ref [] in
  let body = List.concat_map (fun (s : A.stmt) ->
      match s.s with
      | A.ImportFrom (Some "enum", aliases, 0) ->
        List.iter (fun (a : A.alias) -> names := (Option.value a.asname ~default:a.aname, a.aname) :: !names) aliases;
        let whole = !own_kinds == enum_kinds in
        let from m (a : A.alias) =
          if List.mem a.aname of_flags then m = "_flags" && whole
          else if List.mem a.aname !own_kinds || (whole && a.aname = "unique") then m = enum_module
          else if whole && List.mem a.aname [ "member"; "nonmember"; "property" ] then m = ""   (* (read here: enum_class) *)
          else m = "enum" in
        List.filter_map (fun m -> match List.filter (from m) aliases with
            | [] -> None
            | als -> Some { s with s = A.ImportFrom (Some m, als, 0) }) [ "enum"; enum_module; "_flags" ]
      | A.Import aliases when List.exists (fun (a : A.alias) -> a.aname = "enum") aliases ->
        let ours, rest = List.partition (fun (a : A.alias) -> a.aname = "enum") aliases in
        List.iter (fun (a : A.alias) -> modules := Option.value a.asname ~default:"enum" :: !modules) ours;
        (if rest = [] then [] else [ { s with s = A.Import rest } ])
        @ List.map (fun (a : A.alias) -> { s with s = A.Import [ { a with aname = enum_module; asname = Some (Option.value a.asname ~default:"enum") } ] }) ours
      | _ -> [ s ]) body in
  (!names, !modules, body)

(* A NamedTuple of dynamic code is an object as any of its classes', which the runtimes know for a tuple. What
   its class has beside them in CPython is written into it here:

       class P(NamedTuple):             class P(NamedTuple):
           x: int                 -->       x: int
           y: list = []                     y: list = []
                                            _fields = ("x", "y")
                                            @classmethod
                                            def _make(cls, iterable): ...    # cls( *iterable )
                                            def __repr__(self): return type(self).__name__ + f"(x={self.x!r}, y={self.y!r})"

   (the __repr__ where a field may be anything, whose text the generated one has not), and what
   `P = namedtuple("P", "x y")` binds is such a class statement ([made_tuple]) in its place. *)
let made_base = "<namedtuple>"   (* its base, until [named_tuples] *)

let keywords = String.split_on_char ' '
    "False None True and as assert async await break class continue def del elif else except finally for from global if import in is lambda nonlocal not or pass raise return try while with yield"

(* The class statement for P = namedtuple("P", fields), where [callee] is that function *)
let made_tuple callee (s : A.stmt) : A.stmt option =
  match s.s with
  | A.Assign ([ { desc = A.Name target; loc } ], { desc = A.Call (f, args, kws); _ }) when callee f -> (
    let bad l = Syntax.Diag.error l "namedtuple() takes the name it is assigned to and its fields' names, both written here, and defaults=" in
    match args with
    | { desc = A.Constant (A.Str n); loc = nl } :: fields :: [] ->
      if n <> target then Syntax.Diag.error nl "namedtuple(%S, ...) assigned to %s: another name than its own is not supported yet" n target;
      let str (e : A.expr) = match e.desc with A.Constant (A.Str s) -> s | _ -> bad e.loc in
      let names = match fields.desc with
        | A.Constant (A.Str s) -> String.split_on_char ' ' (String.map (function ',' | '\t' | '\n' -> ' ' | c -> c) s) |> List.filter (( <> ) "")
        | A.List xs | A.Tuple xs -> List.map str xs
        | _ -> bad fields.loc in
      let defaults = match kws with
        | [] -> []
        | [ { arg = Some "defaults"; value = { desc = A.List xs | A.Tuple xs; _ }; _ } ] -> xs
        | k :: _ -> bad k.kloc in
      let skip = List.length names - List.length defaults in
      List.iteri (fun i n ->
          if List.exists (( = ) n) (List.filteri (fun j _ -> j < i) names) then
            Syntax.Diag.error fields.loc "Encountered duplicate field name: '%s' (CPython raises ValueError)" n;
          if List.mem n keywords then Syntax.Diag.error fields.loc "Type names and field names cannot be a keyword: '%s' (CPython raises ValueError)" n) names;
      if skip < 0 then Syntax.Diag.error loc "Got more default values than field names (CPython raises TypeError)";
      let body = List.mapi (fun i n ->
          { s with A.s = A.AnnAssign (A.mk (A.Name n) loc, any_ann loc, (if i >= skip then Some (List.nth defaults (i - skip)) else None), true) }) names in
      Some { s with s = A.ClassDef { A.cname = target; bases = [ A.mk (A.Name made_base) loc ]; keywords = []; cdecorators = []; ctype_params = [];
                                     cbody = if body = [] then [ { s with s = A.Pass } ] else body } }
    | _ -> bad loc)
  | _ -> None

let is_namedtuple_call ?(names = [ "namedtuple" ]) (f : A.expr) = match f.desc with
  | A.Name n -> List.mem n names
  | A.Attribute ({ desc = A.Name ("collections" | "_dyn_collections"); _ }, "namedtuple") -> true
  | _ -> false

(* What [named_tuples] adds to the class [c] of these fields, each with its hint *)
let tuple_members (c : A.classdef) (fields : (string * A.expr) list) loc : A.stmt list =
  let mk d = A.mk d loc and st d = { A.s = d; sloc = loc } in
  let name n = mk (A.Name n) and str s = mk (A.Constant (A.Str s)) in
  let arg n = { A.name = n; annotation = None; aloc = loc } in
  let def fname args body decorators =
    st (A.FunctionDef { A.fname; decorators; returns = None; type_params = []; is_async = false; body;
                        fargs = { A.posonlyargs = []; args = List.map arg args; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } }) in
  let plain (a : A.expr) = match a.desc with A.Name ("int" | "float" | "str" | "bool" | "bytes") -> true | _ -> false in
  let written = List.exists (fun (b : A.stmt) -> match b.s with A.FunctionDef { fname = "__repr__"; _ } -> true | _ -> false) c.cbody in
  let repr () =
    let field i (n, _) =
      let text = str ((if i = 0 then "(" else ", ") ^ n ^ "=") in
      [ text; mk (A.Call (name "repr", [ mk (A.Attribute (name "self", n)) ], [])) ] in
    let parts = List.concat (List.mapi field fields) @ [ str (if fields = [] then "()" else ")") ] in
    let cls = mk (A.Attribute (mk (A.Call (name "type", [ name "self" ], [])), "__name__")) in
    def "__repr__" [ "self" ] [ st (A.Return (Some (List.fold_left (fun a b -> mk (A.BinOp (a, A.Add, b))) cls parts))) ] [] in
  st (A.Assign ([ name "_fields" ], mk (A.Tuple (List.map (fun (n, _) -> str n) fields))))
  :: def "_make" [ "cls"; "iterable" ]
       [ st (A.Assign ([ name "made" ], name "cls")); st (A.Return (Some (mk (A.Call (name "made", [ mk (A.Starred (name "iterable")) ], []))))) ] [ name "classmethod" ]
  :: (if written || List.for_all (fun (_, a) -> plain a) fields then [] else [ repr () ])

(* The type that the flow of types has for a field of the namedtuple() whose statement is at a place of a module, by its path (Flow) *)
let field_type : (string -> A.loc -> string -> string option) ref = ref (fun _ _ _ -> None)

(* The module with its NamedTuples so, and whether a namedtuple() call is among them. [alone]: the fields and no more, for the solver, which knows
   what a NamedTuple has beside them *)
let named_tuples ?(alone = false) (body : A.stmt list) =
  let makers = ref [] and any = ref false and bases = ref [] in
  let body = List.map (fun (s : A.stmt) ->
      match s.s with
      | A.ImportFrom (Some "typing", aliases, 0) ->
        if List.exists (fun (a : A.alias) -> a.aname = "NamedTuple") aliases then bases := [ "NamedTuple" ];
        s
      | A.ImportFrom (Some "collections", aliases, 0) when List.exists (fun (a : A.alias) -> a.aname = "namedtuple") aliases ->
        let ours, rest = List.partition (fun (a : A.alias) -> a.aname = "namedtuple") aliases in
        List.iter (fun (a : A.alias) -> makers := Option.value a.asname ~default:a.aname :: !makers) ours;
        { s with s = (if rest = [] then A.Pass else A.ImportFrom (Some "collections", rest, 0)) }
      | _ -> s) body in
  let body = List.map (fun s ->
      let callee = is_namedtuple_call ~names:!makers in
      let s = match s.A.s with
        (* class P(namedtuple("P", "x y")): the fields and its own body in one class *)
        | A.ClassDef ({ bases = [ { desc = A.Call (f, _ :: args, kws); loc } ]; _ } as c) when callee f ->
          let call = A.mk (A.Call (f, A.mk (A.Constant (A.Str c.cname)) loc :: args, kws)) loc in
          (match made_tuple callee { s with s = A.Assign ([ A.mk (A.Name c.cname) loc ], call) } with
           | Some { s = A.ClassDef made; _ } ->
             let no_slots (b : A.stmt) = match b.s with
               | A.Assign ([ { desc = A.Name "__slots__"; _ } ], { desc = A.Tuple [] | A.List []; _ }) | A.Pass -> false | _ -> true in
             let fields = List.mapi (fun i (b : A.stmt) -> { b with sloc = { b.sloc with col = b.sloc.col + i + 1 } }) (List.filter no_slots made.cbody) in
             { s with s = A.ClassDef { c with bases = made.bases; cbody = (match List.filter no_slots c.cbody with
                 | [] when fields = [] -> made.cbody
                 | ({ s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as doc) :: body -> doc :: fields @ body
                 | body -> fields @ body) } }
           | _ -> s)
        | _ -> Option.value (made_tuple callee s) ~default:s in
      match s.A.s with
      | A.ClassDef ({ bases = [ ({ desc = A.Name n; loc } as b) ]; _ } as c) when n = made_base || List.mem n !bases ->
        if n = made_base then any := true;
        let c = if n <> made_base || alone then c else { c with cbody = List.map (fun (b : A.stmt) -> match b.s with
            | A.AnnAssign (({ desc = A.Name f; _ } as t), ({ desc = A.Name "Any"; _ } as a), v, simple) ->
              (match !field_type !path s.sloc f with
               | Some hint -> { b with s = A.AnnAssign (t, Ast_walk.parse_string_annotation a.loc hint, v, simple) }
               | None -> b)
            | _ -> b) c.cbody } in
        let fields = List.filter_map (fun (b : A.stmt) -> match b.s with
            | A.AnnAssign ({ desc = A.Name n; loc }, a, _, _) ->
              if n.[0] = '_' then Syntax.Diag.error loc "Field names cannot start with an underscore: '%s' (CPython raises ValueError)" n;
              Some (n, a)
            | _ -> None) c.cbody in
        { s with s = A.ClassDef { c with bases = [ { b with desc = A.Name "NamedTuple" } ]; cbody = (if alone then c.cbody else c.cbody @ tuple_members c fields loc) } }
      | _ -> s) body in
  (body, !any)

(* What a class derived from an Enum may not define, which would change how its members are made *)
let enum_hooks = [ "__init_subclass__"; "__set_name__" ]

(* the classes [enums] has rewritten, by their file: another whose base is an Enum has it from
   another module, where [enums] does not see what it is *)
let flag_enums : (string * string, unit) Hashtbl.t = Hashtbl.create 8   (* those that are Flags *)
let enum_values : (string * string, [ `Int | `Float | `Str ]) Hashtbl.t = Hashtbl.create 8   (* what their members' values are (Enum_twins.value_kind) *)
let own_enums : (string * string, (string * string) list) Hashtbl.t = Hashtbl.create 8   (* with their members' names, each with the one it is an alias of (or its own) *)

(* The same by module and class, where the program was read from a HIR (Hirjson.Read): no pass of this module ran then *)
let read_enums : (string * string, (string * string) list) Hashtbl.t = Hashtbl.create 8

(* The members' names of [c], an Enum of dynamic code *)
let enum_members (c : Hir.cls) =
  if not (is_enum_class c) then None
  else if Hashtbl.mem read_enums (c.cmod, c.cname) then Hashtbl.find_opt read_enums (c.cmod, c.cname)
  else Option.bind (Hashtbl.find_opt Hir.mod_files c.cmod) (fun file -> Hashtbl.find_opt own_enums (file, c.cname))

(* Whether [c] is a Flag of dynamic code: a value of it may be no member's *)
let rec is_flag_class (c : Hir.cls) =
  match c.base with Some b -> (b.cmod = "_flags" && (b.cname = "Flag" || b.cname = "IntFlag")) || is_flag_class b | None -> false

(* Whether an Enum of dynamic code has a __new__ or an __init__ of the program's ([enum_class]) *)
let rec has_new (c : Hir.cls) =
  List.exists (fun (m : Hir.meth) -> (String.starts_with ~prefix:"_new_" m.mname || String.starts_with ~prefix:"_init_" m.mname) && not (String.ends_with ~suffix:"_" m.mname)) c.methods
  || (match c.base with Some b -> has_new b | None -> false)

(* Each member with the first of the same value, which it is another name of; a value that is no
   constant is taken for one of its own *)
let canonical (members : (string * A.expr) list) =
  let seen = ref [] in
  let rec value (v : A.expr) = match v.desc with
    | A.Name n -> List.assoc_opt n !seen
    | A.Constant (A.Bool b) -> Some (if b then "1" else "0")
    | A.Constant (A.Int s) -> Some s
    | A.Constant (A.Str s) -> Some ("s" ^ s)
    | A.Tuple xs ->
      let vs = List.map value xs in
      if List.mem None vs then None else Some (Printf.sprintf "(%s)" (String.concat "," (List.map (fun v -> String.escaped (Printf.sprintf "%S" (Option.get v))) vs)))
    | _ -> None in
  List.fold_left (fun acc (n, v) ->
      let v = Option.value (value v) ~default:("own " ^ n) in
      let first = Option.value (List.find_map (fun (m, w) -> if w = v then Some m else None) (List.rev !seen)) ~default:n in
      seen := (n, v) :: !seen;
      (n, first) :: acc) [] members |> List.rev

(* The class statement for E = Enum("E", names), where [base] says whether the function called is an Enum without
   members: names a str of them, a list or a tuple of them, of (name, value) pairs, or a dict. A name without a value has
   what auto() gives, the first `start`: made_auto(start). *)
let made_auto = "<auto>"
let made_enum base (s : A.stmt) : A.stmt =
  match s.s with
  | A.Assign ([ { desc = A.Name target; loc } ], { desc = A.Call (f, (({ desc = A.Constant (A.Str n); loc = nl } :: more) as args), kws); _ })
    when (List.length args > 1 || kws <> []) && base f ->
    let bad l = Syntax.Diag.error l "an Enum made by a call takes the name it is assigned to and its members' names, both written here, and start=" in
    if n <> target then Syntax.Diag.error nl "Enum(%S, ...) assigned to %s: another name than its own is not supported yet" n target;
    let start = ref (A.mk (A.Constant (A.Int "1")) loc) and named = ref None in
    List.iter (fun (k : A.keyword) -> match k.arg, k.value.desc with
        | Some "start", A.Constant (A.Int _) -> start := k.value
        | Some "names", _ when more = [] -> named := Some k.value
        | _ -> bad k.kloc) kws;
    let names = match more, !named with
      | [ x ], None | [], Some x -> x
      | _ -> bad loc in
    let str (e : A.expr) = match e.desc with A.Constant (A.Str s) -> (s, e.loc) | _ -> bad e.loc in
    let auto l = A.mk (A.Call (A.mk (A.Name made_auto) l, [ !start ], [])) l in
    (* (read in the module, where the class body's names are its members: so a literal) *)
    let rec literal (v : A.expr) = match v.desc with
      | A.Constant _ -> true
      | A.UnaryOp (_, x) -> literal x
      | A.Tuple xs | A.List xs -> List.for_all literal xs
      | _ -> false in
    let given (k, (v : A.expr)) = if literal v then (str k, v) else bad v.loc in
    let alone e = let n, l = str e in ((n, l), auto l) in
    let members = match names.desc with
      | A.Constant (A.Str s) ->
        String.map (function ',' | '\t' | '\n' -> ' ' | c -> c) s |> String.split_on_char ' ' |> List.filter (( <> ) "")
        |> List.map (fun n -> ((n, names.loc), auto names.loc))
      | A.List (({ desc = A.List _ | A.Tuple _; _ } :: _) as xs) | A.Tuple (({ desc = A.List _ | A.Tuple _; _ } :: _) as xs) ->
        List.map (fun (x : A.expr) -> match x.desc with A.List [ k; v ] | A.Tuple [ k; v ] -> given (k, v) | _ -> bad x.loc) xs
      | A.List xs | A.Tuple xs -> List.map alone xs
      | A.Dict (ks, vs) when List.for_all Option.is_some ks -> List.map2 (fun k v -> given (Option.get k, v)) ks vs
      | _ -> bad names.loc in
    let is_name n =
      n <> "" && n <> "mro" && not (n.[0] >= '0' && n.[0] <= '9') && not (String.starts_with ~prefix:"__" n) && not (n.[0] = '_' && n.[String.length n - 1] = '_')
      && String.for_all (function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | c -> Char.code c >= 128) n in
    let body = List.map (fun ((n, l), v) ->
        if not (is_name n) then Syntax.Diag.error l "%S as an Enum's member is not supported" n;
        { A.s = A.Assign ([ A.mk (A.Name n) l ], v); sloc = l }) members in
    { s with s = A.ClassDef { A.cname = target; bases = [ f ]; keywords = []; cdecorators = []; ctype_params = [];
                              cbody = if body = [] then [ { s with s = A.Pass } ] else body } }
  | _ -> s

let word s = String.map (fun c -> match c with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' -> c | _ -> '_') s

(* What is known of an Enum class that the module has made so far, for those below it: its root's name in stdlib/_enum.py or
   stdlib/_flags.py; the type that class C(str, Enum) names; the class above that has the __new__, and the __init__, as a method of another name; whether its
   auto() is a _generate_next_value_ of the program's *)
type enum_info = { root : string; mixed : string option; new_of : string option; init_of : string option; next : bool }

let is_flags root = root = "Flag" || root = "IntFlag"

(* The statements of an Enum's class, [i] what the ones above it say. A member is made of the value v written for it so:

       C.RED = C._add_(C.__members__, <member>(C, "RED", v))              the plain one
       C.RED = C._add_(..., C._made_("RED", v, C._new_C, C._init_C))      one with a __new__, a class method then, or an __init__

   and of a Flag with _add_flag_, which has C._flags_ too. The values as they are written stand in C._raw_, where auto() or
   another member's value reads them; _as_ gives an int's or a str's member the value of that type. *)
let enum_class ~info_of ~functions ~of_enum (s : A.stmt) (c : A.classdef) (i : enum_info) : enum_info * A.stmt list =
  let error = Syntax.Diag.error in
  let mk d l = A.mk d l in
  let str l x = mk (A.Constant (A.Str x)) l and int l n = mk (A.Constant (A.Int (string_of_int n))) l in
  let var n l = mk (A.Name (class_attr_global c.cname n)) l in
  let assign n l v = { A.s = A.Assign ([ var n l ], v); sloc = l } in
  let hook n l args = mk (A.Call (mk (A.Attribute (mk (A.Name c.cname) l, n)) l, args, [])) l in
  let boundary = List.find_map (fun (k : A.keyword) -> if k.arg = Some "boundary" then Some k.value else None) c.keywords in
  if boundary <> None && not (is_flags i.root) then error s.sloc "boundary= of an Enum that is no Flag is not supported";
  let keywords = List.filter (fun (k : A.keyword) -> k.arg <> Some "boundary") c.keywords in
  (* (a decorated method's: decorated_methods) *)
  let rec is_method (v : A.expr) = match v.desc with
    | A.Lambda _ -> true
    | A.Name n -> List.mem n functions
    | A.Call ({ desc = A.Name n; _ }, [], []) -> String.starts_with ~prefix:"_snk_function_" n
    | A.Call ({ desc = A.Name ("property" | "staticmethod" | "classmethod"); _ }, _, _) -> true
    | A.Call (f, [ x ], []) when of_enum f <> Some "member" && of_enum f <> Some "nonmember" -> (match f.desc with A.Name _ | A.Attribute _ | A.Call _ -> is_made x | _ -> false)
    | _ -> false
  and is_made (v : A.expr) = match v.desc with
    | A.Call ({ desc = A.Name n; _ }, [], []) -> String.starts_with ~prefix:"_snk_function_" n
    | A.Call (_, [ x ], []) -> is_made x
    | _ -> false in
  (* (not _sunder_, __dunder__ and what the class makes private: `__x`) *)
  let is_member n =
    let l = String.length n in
    not ((l > 2 && n.[0] = '_' && n.[l - 1] = '_') || String.starts_with ~prefix:"__" n || String.starts_with ~prefix:("_" ^ c.cname ^ "__") n) in
  let ignored = List.concat_map (fun (b : A.stmt) -> match b.s with
      | A.Assign ([ { desc = A.Name "_ignore_"; _ } ], v) -> (match v.desc with
          | A.Constant (A.Str x) -> List.filter (( <> ) "") (String.split_on_char ' ' (String.map (fun ch -> if ch = ',' then ' ' else ch) x))
          | A.List xs | A.Tuple xs -> List.map (fun (x : A.expr) -> match x.desc with A.Constant (A.Str x) -> x | _ -> error x.loc "_ignore_ takes the names, written out") xs
          | _ -> error v.loc "_ignore_ takes the names, written out")
      | _ -> []) c.cbody in
  let new_name = "_new_" ^ word c.cname and init_name = "_init_" ^ word c.cname in
  let has n = List.exists (fun (b : A.stmt) -> Ast_walk.def_name b = Some n) c.cbody in
  (* the class's body in its order: a member, an attribute that is none, what stays in the class *)
  let made = ref [] and order = ref None and stays = ref [] in   (* made: `Member (n, v, l) | `Attr (n, v, l), the last first *)
  let member n v l =
    if List.mem n ignored then made := `Ignored (n, v, l) :: !made
    else match (v : A.expr).desc with
      | A.Call (f, [ x ], []) when of_enum f = Some "nonmember" -> made := `Attr (n, x, l) :: !made
      | A.Call (f, [ x ], []) when of_enum f = Some "member" ->
        if is_made x then error l "a method as an Enum's member (%s) is not supported yet" n;
        made := `Member (n, x, l) :: !made
      (* (a function is a method, as CPython sees by its __get__) *)
      | A.Name x when not (List.exists (function `Member (m, _, _) | `Attr (m, _, _) | `Ignored (m, _, _) -> m = x) !made) -> made := `Member (n, hook "_checked_" l [ v ], l) :: !made
      | A.Attribute _ -> made := `Member (n, hook "_checked_" l [ v ], l) :: !made
      | _ -> made := `Member (n, v, l) :: !made in
  let is_known n = List.exists (function `Member (m, _, _) | `Attr (m, _, _) | `Ignored (m, _, _) -> m = n) !made in
  let reads (v : A.expr) =
    let own = class_scope v in
    Ast_walk.exists_expr (fun (e : A.expr) -> match e.desc with A.Name x -> List.mem e.loc own && is_known x | _ -> false) v in
  let stay b = stays := b :: !stays in
  let several = ref 0 in
  List.iter (fun (b : A.stmt) ->
      match b.s with
      | A.Assign ([ { desc = A.Name "_ignore_"; _ } ], _) -> ()
      | (A.Assign ([ { desc = A.Name n; _ } ], v) | A.AnnAssign ({ desc = A.Name n; _ }, _, Some v, _)) when is_member n && not (is_method v) -> member n v b.sloc
      | A.Assign ([ { desc = A.Name "_order_"; _ } ], v) -> order := Some v
      | A.Assign ([ { desc = A.Name n; _ } ], _) when String.starts_with ~prefix:"_" n && String.ends_with ~suffix:"_" n && not (String.starts_with ~prefix:"__" n) ->
        error b.sloc "%s in an Enum is not supported yet" n
      | A.Assign ([ { desc = A.Name n; _ } ], v) when reads v -> made := `Attr (n, v, b.sloc) :: !made
      (* A = B = 1; A, B = 1, 2; A, B = range(2) *)
      | A.Assign (ts, v) when List.length ts > 1 || (match ts with [ { desc = A.Name _; _ } ] -> false | _ -> true) ->
        let first = ref None in
        List.iteri (fun k (t : A.expr) ->
            let at n = { b.sloc with A.col = b.sloc.col + k + n } in
            let v = match !first with Some n -> mk (A.Name n) (at 0) | None -> v in
            let name (t : A.expr) = match t.desc with
              | A.Name n when is_member n -> n
              | _ -> error t.loc "an Enum's member is given its value as NAME = value" in
            match t.desc with
            | A.Name _ ->
              let n = name t in
              if !first = None then first := Some n;
              member n v (at 0)
            | A.Tuple ts | A.List ts ->
              let names = List.map name ts in
              (match v.desc with
               | A.Tuple vs | A.List vs when List.length vs = List.length ts && not (List.exists (fun (v : A.expr) -> match v.desc with A.Starred _ -> true | _ -> false) vs)
                                             && List.length (List.filter (fun t -> match t.A.desc with A.Tuple _ | A.List _ -> true | _ -> false) ts) = 0 && !first = None ->
                 List.iteri (fun j (n, v) -> member n v (at j)) (List.combine names vs)
               | _ ->
                 incr several;
                 let whole = Printf.sprintf "_snk_several%d" !several in
                 made := `Ignored (whole, hook "_items_" (at 0) [ v; int (at 0) (List.length names) ], at 0) :: !made;
                 List.iteri (fun j n -> member n (mk (A.Subscript (mk (A.Name whole) (at j), int (at j) j)) (at j)) (at j)) names)
            | _ -> ignore (name t)) ts
      | A.FunctionDef f when List.mem f.fname enum_hooks -> error b.sloc "%s in an Enum is not supported yet" f.fname
      | A.FunctionDef ({ fname = "_generate_next_value_"; _ } as f) ->
        if List.exists (function `Member _ -> true | _ -> false) !made then error b.sloc "_generate_next_value_ must be defined before members (CPython raises TypeError)";
        stay { b with s = A.FunctionDef { f with decorators = (if f.decorators = [] then [ mk (A.Name "staticmethod") { b.sloc with end_line = b.sloc.line; end_col = b.sloc.col } ] else f.decorators) } }
      | A.FunctionDef ({ fname = "__new__"; fargs; _ } as f) ->
        let cls = match fargs.posonlyargs @ fargs.args with a :: _ -> a.name | [] -> error b.sloc "__new__ takes cls" in
        let blank (e : A.expr) = match e.desc with
          | A.Call (({ desc = A.Attribute (o, "__new__"); _ } as g), { desc = A.Name k; _ } :: args, kws) when k = cls ->
            let as_ n = { e with desc = A.Call ({ g with desc = A.Attribute ({ o with desc = A.Name cls }, n) }, args, kws) } in
            (match o.desc with
             | A.Call ({ desc = A.Name "super"; _ }, _, _) -> (match i.new_of with
                | Some b -> as_ ("_new_" ^ word b)
                | None -> error e.loc "super().__new__() is Enum's own, which looks a member up (CPython raises an error here): make the object with %s.__new__(cls%s)"
                            (match i.root with "StrEnum" -> "str" | "IntEnum" | "IntFlag" -> "int" | _ -> "object") (match i.root with "Enum" | "Flag" -> "" | _ -> ", value"))
             | A.Name b when (match info_of b with Some { new_of = Some _; _ } -> true | _ -> false) ->
               as_ ("_new_" ^ word (Option.get (Option.get (info_of b)).new_of))
             | A.Name ("object" | "int" | "str") -> as_ "_blank_"
             | _ -> e)
          | _ -> e in
        let b = Ctxmgr.map_stmt blank b in
        Ctxmgr.name_source new_name b.sloc.line "__new__";
        let f = match b.s with A.FunctionDef f -> f | _ -> f in
        let deco = mk (A.Name "classmethod") { b.sloc with end_line = b.sloc.line; end_col = b.sloc.col } in
        stay { b with s = A.FunctionDef { f with fname = new_name; decorators = [ deco ] } }
      | A.FunctionDef { fname = "__init__"; fargs; _ } ->
        let self = match fargs.posonlyargs @ fargs.args with a :: _ -> a.name | [] -> error b.sloc "__init__ takes self" in
        let up (e : A.expr) = match e.desc with
          | A.Call (({ desc = A.Attribute (({ desc = A.Call ({ desc = A.Name "super"; _ }, _, _); _ } as o), "__init__"); _ } as g), args, kws) ->
            (match i.init_of with
             | Some b -> { e with desc = A.Call ({ g with desc = A.Attribute ({ o with desc = A.Name self }, "_init_" ^ word b) }, args, kws) }
             | None -> { e with desc = A.Constant A.None_ })   (* (Enum's own does nothing) *)
          | A.Call (({ desc = A.Attribute (({ desc = A.Name k; _ } as o), "__init__"); _ } as g), args, kws) ->
            (match info_of k with
             | Some { init_of = Some b; _ } -> { e with desc = A.Call ({ g with desc = A.Attribute (o, "_init_" ^ word b) }, args, kws) }
             | _ -> e)
          | _ -> e in
        let b = Ctxmgr.map_stmt up b in
        Ctxmgr.name_source init_name b.sloc.line "__init__";
        stay (match b.s with A.FunctionDef f -> { b with s = A.FunctionDef { f with fname = init_name } } | _ -> b)
      | A.FunctionDef f ->
        (* (enum.property: what it does beside the built-in one is for a member of its name) *)
        stay { b with s = A.FunctionDef { f with decorators = List.map (fun d -> if of_enum d = Some "property" then { d with A.desc = A.Name "property" } else d) f.decorators } }
      | _ -> stay b) c.cbody;
  let i = { i with new_of = (if has "__new__" then Some c.cname else i.new_of);
                   init_of = (if has "__init__" then Some c.cname else i.init_of);
                   next = i.next || has "_generate_next_value_" } in
  let made = List.rev !made and rest = List.rev !stays in
  let members_ = List.filter_map (function `Member m -> Some m | _ -> None) made in
  (* the value that the type makes of [v], where that needs no call *)
  let typed (v : A.expr) = match i.mixed, v.desc with
    | Some "str", A.Constant (A.Int n) -> (match int_of_string_opt n with Some n -> Some { v with desc = A.Constant (A.Str (string_of_int n)) } | None -> None)
    | Some "str", A.Constant (A.Bool b) -> Some { v with desc = A.Constant (A.Str (if b then "True" else "False")) }
    | _, A.Constant (A.Str _) when i.root = "StrEnum" -> Some v
    | _, A.Constant (A.Int _) when i.root = "IntEnum" || is_flags i.root -> Some v
    | _, A.UnaryOp (A.USub, { desc = A.Constant (A.Int _); _ }) when i.root = "IntEnum" || is_flags i.root -> Some v
    | _ when i.root = "Enum" || i.root = "Flag" -> Some v
    | _ -> None in
  Hashtbl.replace own_enums (!Syntax.Diag.file, c.cname) (canonical (List.map (fun (n, v, _) -> (n, Option.value (typed v) ~default:v)) members_));
  if is_flags i.root then Hashtbl.replace flag_enums (!Syntax.Diag.file, c.cname) ();
  let is_auto (e : A.expr) = match e.desc with
    | A.Call (f, [], []) -> of_enum f = Some "auto"
    | A.Call ({ desc = A.Name m; _ }, [ _ ], []) -> m = made_auto
    | _ -> false in
  let names = List.map (fun (n, _, _) -> n) members_ in
  let uses_raw = List.exists (function
      | `Member (_, v, _) | `Attr (_, v, _) | `Ignored (_, v, _) ->
        let own = class_scope v in
        Ast_walk.exists_expr (fun (e : A.expr) -> is_auto e || (match e.desc with A.Name x -> List.mem x names && List.mem e.loc own | _ -> false)) v) made in
  let attrs = List.filter_map (fun (b : A.stmt) -> match b.s with A.Assign ([ { desc = A.Name n; _ } ], _) | A.AnnAssign ({ desc = A.Name n; _ }, _, Some _, _) -> Some n | _ -> None) rest in
  let given = ref [] and count = ref 0 in   (* the names so far, each with what reads its value *)
  let one x =
    let n, v, l = match x with `Member m | `Attr m | `Ignored m -> m in
    let raw k at = mk (A.Subscript (var "_raw_" at, int at k)) at in
    let own = class_scope v in
    let v = Ctxmgr.map_expr (fun (e : A.expr) -> match e.desc with
        | A.Name x when List.mem e.loc own && List.mem_assoc x !given -> (List.assoc x !given) e.loc
        | A.Name x when List.mem e.loc own && List.mem x attrs -> var x e.loc
        | _ when is_auto e ->
          let start = match e.desc with A.Call (_, [ start ], []) -> start | _ -> int e.loc 1 in
          if i.next then hook "_generate_next_value_" e.loc [ str e.loc n; start; int e.loc !count; mk (A.Call (mk (A.Name (Context.Hidden.builtin "list")) e.loc, [ var "_raw_" e.loc ], [])) e.loc ]
          else hook (if i.mixed <> None then "_count_" else "_auto_") e.loc [ var "_raw_" e.loc; str e.loc n; start ]
        | _ -> e) v in
    match x with
    | `Attr _ -> given := (n, var n) :: !given; [ assign n l v ]
    | `Ignored _ -> let n' = "_snk_ignored_" ^ n in given := (n, var n') :: !given; [ assign n' l v ]
    | `Member _ ->
      if n = "mro" then error l "invalid enum member name(s) 'mro' (CPython raises ValueError)";
      if n = "name" || n = "value" then error l "an Enum's member called %s is not supported in dynamic code yet" n;
      if List.mem_assoc n !given then error l "'%s' already defined as a member of %s (CPython raises TypeError)" n c.cname;
      let k = !count in
      incr count;
      given := (n, raw k) :: !given;
      (* (the member is an object of the class, which nothing else gives the variable: _add_ gives an Any) *)
      let to_member v = if uses_raw || i.new_of <> None || i.init_of <> None then assign n l v
        else { A.s = A.AnnAssign (var n l, mk (A.Name c.cname) l, Some v, true); sloc = l } in
      let add made = to_member (hook (if is_flags i.root then "_add_flag_" else "_add_") l ([ var members l ] @ (if is_flags i.root then [ var "_flags_" l ] else []) @ [ made ])) in
      let own = i.new_of <> None || i.init_of <> None in
      let held = if uses_raw then var n l else v in
      let first = if not uses_raw then [] else
          [ assign n l v; { A.s = A.Expr (mk (A.Call (mk (A.Attribute (var "_raw_" l, "append")) l, [ held ], [])) l); sloc = l } ] in
      let of_type () = match typed v with
        | None -> hook (if i.mixed <> None then "_as_any_" else "_as_") l [ held ]
        | Some _ when uses_raw && (i.root = "Enum" || i.root = "Flag") -> held
        | Some v -> v in
      let method_ prefix cls = mk (A.Attribute (mk (A.Name c.cname) l, prefix ^ (match cls with Some b -> word b | None -> "plain_"))) l in
      first
      @ [ add (if own then hook "_made_" l [ str l n; held; method_ "_new_" i.new_of; method_ "_init_" i.init_of ]
               else mk (A.Call (mk (A.Name member_call) l, [ mk (A.Name c.cname) l; str l n; of_type () ], [])) l) ] in
  let checks, decorators = List.partition (fun (d : A.expr) -> match of_enum (match d.desc with A.Call (f, _, _) -> f | _ -> d) with Some ("unique" | "verify") -> true | _ -> false) c.cdecorators in
  let after = List.concat_map one made in
  let ended = { s.sloc with A.line = s.sloc.end_line; col = s.sloc.end_col } in
  let order_at = { s.sloc with A.col = s.sloc.col + 1 } in   (* (reported at the class statement, as CPython does) *)
  let last (d : A.expr) = { d.loc with A.line = s.sloc.end_line; col = s.sloc.end_col + 1 } in   (* (where the class has its name) *)
  (i,
   { s with s = A.ClassDef { c with keywords; cdecorators = decorators; cbody = (if rest = [] then [ { A.s = A.Pass; sloc = s.sloc } ] else rest) } }
   :: assign members s.sloc (mk (A.Dict ([], [])) s.sloc)
   :: (if uses_raw then [ assign "_raw_" s.sloc (mk (A.List []) s.sloc) ] else [])
   @ (if is_flags i.root then
        [ assign "_flags_" ended (hook "_new_flags_" ended
                                     [ (match boundary, c.bases with
                                          | Some b, _ -> b
                                          | None, [ { desc = A.Name b; _ } ] when info_of b <> None ->
                                            mk (A.Attribute (mk (A.Name (class_attr_global b "_flags_")) ended, "boundary")) ended
                                          | _ -> mk (A.Constant A.None_) ended) ]) ]
      else [])
   @ after
   @ (if is_flags i.root && members_ <> [] then [ { A.s = A.Expr (hook "_all_made_" ended [ var members ended; var "_flags_" ended ]); sloc = ended } ] else [])
   @ (match !order with
       | None -> []
       | Some v -> [ { A.s = A.Expr (hook "_in_order_" order_at [ var members order_at; v ]); sloc = order_at } ])
   @ List.rev_map (fun d -> { A.s = A.Expr (mk (A.Call (d, [ mk (A.Name c.cname) (last d) ], [])) d.loc); sloc = last d }) checks)

let enums (body : A.stmt list) =
  let names, modules, body = enum_imports body in
  if names = [] && modules = [] then body
  else begin
    let known : (string, enum_info) Hashtbl.t = Hashtbl.create 4 in   (* the Enum classes so far *)
    let has_members = Hashtbl.create 4 in
    let root k = { root = k; mixed = None; new_of = None; init_of = None; next = false } in
    let of_enum (e : A.expr) = match e.desc with
      | A.Name n -> List.assoc_opt n names
      | A.Attribute ({ desc = A.Name m; _ }, k) when List.mem m modules -> Some k
      | _ -> None in
    let base (b : A.expr) = match b.desc with
      | A.Name n when Hashtbl.mem known n -> Hashtbl.find_opt known n
      | _ -> (match of_enum b with Some k when List.mem k !own_kinds -> Some (root k) | _ -> None) in
    let memberless (f : A.expr) = base f <> None && (match f.desc with A.Name n -> not (Hashtbl.mem has_members n) | _ -> true) in
    let functions = List.filter_map (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> Some f.fname | _ -> None) body in
    List.concat_map (fun (s : A.stmt) ->
        let s = made_enum memberless s in
        match s.s with
        | A.ClassDef c when List.exists (fun b -> base b <> None) c.bases ->
          List.iter (fun (b : A.expr) -> match b.desc with
              | A.Name n when Hashtbl.mem has_members n ->
                Syntax.Diag.error b.loc "<enum '%s'> cannot extend <enum '%s'> (CPython raises TypeError)" c.cname n
              | _ -> ()) c.bases;
          if List.length c.bases > 1 then Syntax.Diag.error s.sloc "an Enum with another base class is not supported yet";
          let above = Option.get (base (List.hd c.bases)) in
          let above = match Hashtbl.find_opt mixed_enums c.cname with Some t -> { above with mixed = Some t } | None -> above in
          let i, made = enum_class ~info_of:(Hashtbl.find_opt known) ~functions ~of_enum s c above in
          Hashtbl.replace known c.cname i;
          (match Enum_twins.value_kind c with
           | Some k when Hashtbl.find own_enums (!Syntax.Diag.file, c.cname) <> [] && above.mixed = None -> Hashtbl.replace enum_values (!Syntax.Diag.file, c.cname) k
           | _ -> Hashtbl.remove enum_values (!Syntax.Diag.file, c.cname));
          if Hashtbl.find own_enums (!Syntax.Diag.file, c.cname) <> [] then Hashtbl.replace has_members c.cname ();
          made
        | _ -> [ s ]) body
  end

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

(* field(default_factory=lambda: e) in a class of dynamic code: a function of the module before the class, which a call of the class
   that is known as it runs, T( **d), calls too *)
let named_factories (body : A.stmt list) =
  (* (a list, a dict or a set written out is one of the field's items, not of those that it has) *)
  let of_field (hint : A.expr) (e : A.expr) = match e.desc, (match hint.desc with A.Subscript (b, _) -> b | _ -> hint).desc with
    | (A.List _ | A.ListComp _), A.Name "list" | (A.Dict _ | A.DictComp _), A.Name "dict" | (A.Set _ | A.SetComp _), A.Name "set" -> Some hint
    (* (what a field of any value is given is an Any at once, as a class's table can write it: Dyn_tables) *)
    | _, A.Name ("object" | "Any") -> Some (any_ann e.loc)
    | _ -> None in
  List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.ClassDef c ->
        let made = ref [] in
        let factory n hint (k : A.keyword) = match k.arg, k.value.desc with
          | Some "default_factory", A.Lambda ({ posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kwarg = None; _ } as fargs, e) ->
            let fname = Printf.sprintf "_snk_factory_%s_%s" (word c.cname) n in
            let col = s.sloc.col + 2 + List.length !made in
            let at = { s.sloc with A.col; end_line = s.sloc.line; end_col = col } in   (* (before the class for who asks by line; what is in the class is not in it) *)
            made := { A.sloc = at; s = A.FunctionDef { A.fname; fargs; body = [ { A.sloc = e.loc; s = A.Return (Some e) } ]; decorators = []; returns = of_field hint e;
                                                                type_params = []; is_async = false } } :: !made;
            Ctxmgr.name_source fname at.line "<lambda>";
            { k with value = { k.value with desc = A.Name fname } }
          | _ -> k in
        let cbody = List.map (fun (b : A.stmt) -> match b.s with
            | A.AnnAssign (({ desc = A.Name n; _ } as t), a, Some ({ desc = A.Call (f, args, kws); _ } as v), simple) ->
              { b with s = A.AnnAssign (t, a, Some { v with desc = A.Call (f, args, List.map (factory n a) kws) }, simple) }
            | _ -> b) c.cbody in
        List.rev !made @ [ { s with s = A.ClassDef { c with cbody } } ]
      | _ -> [ s ]) body

let class_attrs (body : A.stmt list) =
  let bound_before n (s : A.stmt) =
    let rec to_s = function x :: rest when x != s -> x :: to_s rest | _ -> [] in
    let rec binds (x : A.stmt) =
      Ast_walk.def_name x = Some n
      || (match x.s with
          | A.FunctionDef _ | A.ClassDef _ -> false
          | A.Import names | A.ImportFrom (_, names, _) ->
            List.exists (fun (a : A.alias) -> a.aname = "*" || Option.value a.asname ~default:a.aname = n) names
          | _ -> List.exists (List.exists binds) (Ast_walk.blocks x)) in
    List.exists binds (to_s body) in
  (* the classes defined inside [c] (Syntax.Nested), each an attribute too: k.B of any k *)
  let inner (l : A.loc) (c : A.classdef) =
    let l = { l with line = l.end_line; col = l.end_col } in   (* (after the class: its place is no other statement's) *)
    List.filter_map (fun (s : A.stmt) -> match s.s with
        | A.ClassDef k when Syntax.Nested.outer k.cname = Some c.cname ->
          Some { A.s = A.Assign ([ A.mk (A.Name (class_attr_global c.cname (Syntax.Nested.own_name k.cname))) l ], A.mk (A.Name k.cname) l); sloc = l }
        | _ -> None) body in
  List.concat_map (fun (s : A.stmt) ->
      match s.s with
      | A.ClassDef c when not (is_enum c) ->
        (fun stmts -> stmts @ inner s.sloc c) @@
        let file = !Syntax.Diag.file in
        Hashtbl.filter_map_inplace (fun (f, k, _) loc -> if f = file && k = c.cname then None else Some loc) attr_places;
        Hashtbl.filter_map_inplace (fun (f, k, _) v -> if f = file && k = c.cname then None else Some v) attr_values;
        let attrs, rest = List.partition_map (fun (b : A.stmt) ->
            match b.s with
            (* (looked up as a method it would not be found, and the operation go on without it) *)
            | A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Constant A.None_; _ })
              when String.length n > 4 && String.starts_with ~prefix:"__" n && String.ends_with ~suffix:"__" n && n <> "__doc__" ->
              Syntax.Diag.error b.sloc "%s = None in a class (the operation taken away) is not supported yet" n
            | A.Assign ([ { desc = A.Name n; _ } ], v) -> Left (n, v, b.sloc)
            | A.AnnAssign ({ desc = A.Name n; _ }, _, Some v, _) when Hashtbl.mem Class_consts.stored_hinted (c.cname, n) && c.cdecorators = [] && Syntax.Nested.kind c = None ->
              Left (n, v, b.sloc)
            | _ -> Right b) c.cbody in
        let rest = match rest with   (* (a docstring stays the body's first statement) *)
          | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as doc) :: rest -> doc :: slots_of c @ rest
          | rest -> slots_of c @ rest in
        let late = List.map (fun n -> (n, A.mk (A.Name unbound_name) s.sloc, { s.sloc with A.line = s.sloc.end_line; col = s.sloc.end_col })) (given_names c.cname) in
        let attrs = attrs @ late in
        List.iter (fun (n, _, (at : A.loc)) ->
            List.iter (fun (b : A.stmt) -> match b.s with
                | A.FunctionDef f when f.fname = n && compare (b.sloc.line, b.sloc.col) (at.line, at.col) < 0 ->
                  Syntax.Diag.error at "%s, a method of the class, given another value in its body is not supported yet" n
                | _ -> ()) rest) attrs;
        if attrs = [] then [ s ]
        else
          let made = List.filter_map (fun (n, _, loc) -> special_def loc n) attrs in
          let rest = rest @ made in
          let cbody = if rest = [] then [ { A.s = A.Pass; sloc = s.sloc } ] else rest in
          (* a value may read the attributes before it (b = a) *)
          let seen = ref [] in
          (* the class's own name in a value (outside a function in it, which runs later) *)
          let rec own (e : A.expr) = match e.desc with
            | A.Lambda _ | A.GeneratorExp _ -> false
            | A.Name x -> x = c.cname && not (List.mem x !seen)
            | _ -> List.exists own (Ast_walk.children e) in
          let attrs = List.map (fun (n, v, sloc) ->
              if own v && not (bound_before c.cname s) then
                Syntax.Diag.error sloc "%s is bound only when its class statement ends: CPython raises NameError here (set %s.%s after the class)" c.cname c.cname n;
              let own = class_scope v in
              let v = Ctxmgr.map_expr (fun (e : A.expr) -> match e.desc with
                  | A.Name x when List.mem x !seen && List.mem e.loc own -> { e with desc = A.Name (class_attr_global c.cname x) }
                  | _ -> e) v in
              seen := n :: !seen;
              Hashtbl.replace attr_places (file, c.cname, n) sloc;
              Hashtbl.replace attr_values (file, c.cname, n) v;
              (n, v, sloc)) attrs in
          let set n v sloc =
            let var = A.mk (A.Name (class_attr_global c.cname n)) sloc in
            { A.s = (if is_given n then A.AnnAssign (var, any_ann sloc, Some v, true) else A.Assign ([ var ], v)); sloc } in
          { s with s = A.ClassDef { c with cbody } }
          :: List.concat_map (fun (n, v, sloc) ->
              set n v sloc
              :: (if special_def sloc n = None then [] else [ set (special_attr n) (A.mk (A.Name (class_attr_global c.cname n)) sloc) sloc ])) attrs
      | _ -> [ s ]) body

(* The names of attributes that dynamic code of the program stores: o.m = v of any o, m = v in a class, setattr(o, "m", v). A
   method of such a name is not known by its object's class alone: a call or a read of it goes by CPython's whole look-up
   (Check.stored_over), and one of any other name goes to the method itself. [any_stored]: a name made as the program runs is
   stored, which may be any. Lifetime: a build. *)
let stored : (string, unit) Hashtbl.t = Hashtbl.create 64
let any_stored = ref false
let any_own_stored = ref false
(* Whether such a store may give the name [n] to an object of the class, of any class where none is said; the flow of types tells, where it
   knows the program (Flow.stores_so) *)
let stores_so : (?cname:string -> string -> bool) ref = ref (fun ?cname:_ _ -> true)
let may_store ?cname n = (!any_stored || !any_own_stored) && !stores_so ?cname n
(* (at the prompt a later chunk may store any; a standard module's own code calls its own methods all the same) *)
(* (nor the generator that Syntax.Ctxmgr makes of a @contextmanager method: CPython has no attribute of its name) *)
let is_stored n =
  not (String.starts_with ~prefix:"_contextmanager_" n)
  && (may_store n || (!late_names && not (Stdmods.in_std_module ())) || Hashtbl.mem stored n)
(* ... in a class body: what may hide a property, which goes before an object's own attribute *)
let class_stored : (string, unit) Hashtbl.t = Hashtbl.create 64
let is_class_stored n = !late_names || Hashtbl.mem class_stored n || is_given n

(* Which objects a stored name is of. [own_values]: a class of dynamic code gives its objects the name, in its body or as a field
   (self.m = v); [any_own]: so, by a name made as the program runs (setattr(self, n, v)). [loose]: any object is given it (o.m = v).
   Classes go by their names as the modules write them (more than one may have a name): this is asked while a module is checked,
   before the classes of those that import it are declared. *)
let own_values : (string, string) Hashtbl.t = Hashtbl.create 64   (* the attribute, each class *)
let any_own : (string, unit) Hashtbl.t = Hashtbl.create 8         (* the classes *)
let loose : (string, unit) Hashtbl.t = Hashtbl.create 64          (* the attributes *)
let bases : (string, string) Hashtbl.t = Hashtbl.create 64        (* a class, each of its bases; an imported name, what it was *)

(* What the value of a member of [c] is, where the class's body says it *)
let enum_value (c : Hir.cls) : Hir.ty option =
  if not (is_enum_class c) || is_value_enum c || (!any_stored || !any_own_stored) && !stores_so ~cname:(Syntax.Nested.own_name c.cname) "_value_" || Hashtbl.mem loose "_value_" || Hashtbl.mem loose "value" then None
  else Option.map (function `Int -> Hir.TInt | `Float -> TFloat | `Str -> TStr)
      (Option.bind (Hashtbl.find_opt Hir.mod_files c.cmod) (fun file -> Hashtbl.find_opt enum_values (file, c.cname)))

let dynamic_classes : (string, unit) Hashtbl.t = Hashtbl.create 64
let class_values : (string * string, unit) Hashtbl.t = Hashtbl.create 64   (* a class, a name its body assigns *)
(* The names of the program's properties: o.m(f()) of an Any runs the getter before f *)
let getters : (string, unit) Hashtbl.t = Hashtbl.create 64
let note_bases ~dynamic (body : A.stmt list) =
  let rec stmt (s : A.stmt) = match s.s with
    | A.ClassDef c ->
      let own = Syntax.Nested.own_name c.cname in
      if dynamic then Hashtbl.replace dynamic_classes own ();
      let rec base (b : A.expr) = match b.desc with
        | A.Name n | A.Attribute (_, n) -> Hashtbl.add bases own (Syntax.Nested.own_name n)
        | A.Subscript (b, _) -> base b
        | _ -> () in
      List.iter base c.bases;
      List.iter (fun (s : A.stmt) -> match s.s with
          | A.Assign (ts, _) -> List.iter (fun (t : A.expr) -> match t.desc with A.Name n -> Hashtbl.replace class_values (own, n) () | _ -> ()) ts
          | A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) -> Hashtbl.replace class_values (own, n) ()
          | _ -> ()) c.cbody;
      List.iter stmt c.cbody
    | A.FunctionDef f ->
      let getter (d : A.expr) = match d.desc with A.Name n | A.Attribute (_, n) -> String.ends_with ~suffix:"property" n | _ -> false in
      if List.exists getter f.decorators then Hashtbl.replace getters f.fname ();
      List.iter stmt f.body
    | A.ImportFrom (_, names, _) ->
      List.iter (fun (a : A.alias) -> Option.iter (fun n -> if n <> a.aname then Hashtbl.add bases n a.aname) a.asname) names
    | _ -> List.iter (List.iter stmt) (Ast_walk.blocks s) in
  List.iter stmt body

(* Whether the class [d] derives from the class [c] *)
let derives d c =
  let seen = Hashtbl.create 8 in
  let rec up d = List.exists (fun b -> b = c || (not (Hashtbl.mem seen b) && (Hashtbl.replace seen b (); up b))) (Hashtbl.find_all bases d) in
  up d

(* Whether the body of the class [cname], or of one above it, assigns [f] *)
let class_value cname f = Hashtbl.fold (fun (c, n) () found -> found || (n = f && (c = cname || derives cname c))) class_values false

(* Whether an object of the class [cname] may have a value of its own for [n], or one of a class below, over a method of the class. [first]: the
   class or one above it is dynamic code's, so that each of its objects takes attributes; else those of a class of dynamic code below
   it do. [known]: only what the program stores, not what a line of the prompt may store later. *)
let given ~first ~known cname n =
  let cname = Syntax.Nested.own_name cname in
  let of_class d = if first then d = cname || derives d cname || derives cname d else derives d cname in
  (!late_names && not known)
  || (Hashtbl.mem stored n && List.exists of_class (List.sort_uniq compare (Hashtbl.find_all own_values n)))
  || ((Hashtbl.mem loose n || !any_stored && !stores_so ~cname n) && (first || Hashtbl.fold (fun d () found -> found || derives d cname) dynamic_classes false))
  || (Hashtbl.fold (fun d () found -> found || of_class d) any_own false && !stores_so ~cname n)

(* The statements that store a name, the first two, by their places: a module is read again by each load of the program *)
let store_places : (string, string * A.loc option) Hashtbl.t = Hashtbl.create 64

(* The attributes that the program's typed modules give a value, which are read by another way: what a class's body binds, `o.x = v`; "*": any,
   by setattr(). Lifetime: one program *)
let typed_stores : (string, unit) Hashtbl.t = Hashtbl.create 16
let note_typed_stores (m : A.module_) =
  let store n = Hashtbl.replace typed_stores n () in
  let rec target (t : A.expr) = match t.desc with
    | A.Attribute (_, n) -> store n
    | A.Tuple ts | A.List ts -> List.iter target ts
    | A.Starred t -> target t
    | _ -> () in
  let expr (e : A.expr) = (match e.desc with A.Name "setattr" | A.Attribute (_, "__setattr__") -> store "*" | _ -> ()); e in
  let rec stmt ~in_class (s : A.stmt) =
    let bind (t : A.expr) = if in_class then List.iter store (Ast_walk.target_names t); target t in
    match s.s with
    | A.ClassDef c -> if in_class then store c.cname; List.iter (stmt ~in_class:true) c.cbody
    | A.FunctionDef f -> if in_class then store f.fname; List.iter (stmt ~in_class:false) f.body
    | _ ->
      (match s.s with
       | A.Assign (ts, _) -> List.iter bind ts
       | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> bind t
       | A.With (items, _) -> List.iter (fun (i : A.withitem) -> Option.iter bind i.optional_vars) items
       | _ -> ());
      List.iter (List.iter (stmt ~in_class)) (Ast_walk.blocks s) in
  List.iter (stmt ~in_class:false) m.body;
  List.iter (fun s -> ignore (Syntax.Ctxmgr.map_stmt expr s)) m.body

(* Whether one statement of the program alone stores the name [n], in the body of a class *)
let bound_once ~cls n =
  not (Hashtbl.mem typed_stores n || Hashtbl.mem typed_stores "*")
  && not (may_store ~cname:(Syntax.Nested.own_name cls) n || !late_names || Hashtbl.mem loose n)
  && Hashtbl.mem class_stored n && List.compare_length_with (Hashtbl.find_all store_places n) 1 = 0

(* argparse sets its results by computed names, on the object the caller gives it if one is given *)
let own_namespace = ref false
let computed_std = ref false
let gets_any = ref false         (* the program reads attributes by names that it computes *)
let imports_parser = ref false   (* ... and has argparse *)
let forget_stored () = List.iter Hashtbl.reset [ any_own; loose; dynamic_classes; getters ]; Hashtbl.reset bases; Hashtbl.reset class_values; Hashtbl.reset own_values; Hashtbl.reset store_places; Hashtbl.reset stored; Hashtbl.reset class_stored; any_stored := false; any_own_stored := false; own_namespace := false; computed_std := false; gets_any := false; imports_parser := false

(* Whether the module being read has the classes below the program's for those of loaded modules (Driver.Adapters): the attributes that an
   object of theirs is given are none that typed code asks for *)
let adapters = ref false
let note_stores ~std (body : A.stmt list) =
  let at = ref None in
  let store n =
    Hashtbl.replace stored n ();
    let places = Hashtbl.find_all store_places n in
    if List.compare_length_with places 2 < 0 && not (List.mem (!path, !at) places) then Hashtbl.add store_places n (!path, !at) in
  let computed () =
    if std then computed_std := true else any_stored := true;
    if !computed_std && !own_namespace then any_stored := true in
  let fills () = own_namespace := true; if !computed_std then any_stored := true in
  let parses n = List.mem n [ "parse_args"; "parse_known_args"; "parse_intermixed_args"; "parse_known_intermixed_args" ] in
  let own = ref None in      (* the class whose body or method is read *)
  let itself = ref false in  (* whether `self` is an object of it there *)
  let of_self (o : A.expr) = if o.desc = A.Name "self" && !itself then !own else None in
  let give c n = match c with Some c -> Hashtbl.add own_values n c | None -> Hashtbl.replace loose n () in
  (* vars(o) and o.__dict__, which write o's attributes: o. A standard module's are of its own objects *)
  let dict_of (e : A.expr) = match e.desc with
    | A.Attribute (o, "__dict__") | A.Call ({ desc = A.Name "vars"; _ }, [ o ], []) when not std -> Some o
    | A.Call ({ desc = A.Name "getattr"; _ }, o :: { desc = A.Constant (A.Str "__dict__"); _ } :: _, []) when not std -> Some o
    | _ -> None in
  let bound = lazy (bound_names body) in
  let has_json = lazy (Hashtbl.find_opt (Lazy.force bound) "json" = Some 1 && List.exists (fun (s : A.stmt) -> match s.s with
      | A.Import names -> List.exists (fun (a : A.alias) -> a.aname = "json" && (a.asname = None || a.asname = Some "json")) names
      | _ -> false) body) in
  (* vars(o)[name] = v; None: of any name *)
  let through o (name : A.expr option) =
    match Option.map (fun (e : A.expr) -> e.desc) name, of_self o with
    | Some (A.Constant (A.Str n)), c -> store n; give c n
    | _, Some c -> Hashtbl.replace any_own c (); any_own_stored := true
    | _, None -> any_stored := true in
  let rec target (t : A.expr) = match t.desc with
    | A.Attribute (o, n) -> store n; give (of_self o) n
    | A.Subscript (d, k) -> Option.iter (fun o -> through o (Some k)) (dict_of d)
    | A.Tuple ts | A.List ts -> List.iter target ts
    | A.Starred t -> target t
    | _ -> () in
  let rec expr (e : A.expr) = match e.desc with
    (* (what only reads the dict of an object, and what stores the names that it writes out) *)
    | A.Subscript (d, k) when dict_of d <> None -> read d; expr k
    | A.Call ({ desc = A.Attribute (d, ("items" | "keys" | "values" | "get" | "copy" | "__getitem__" | "__contains__" | "__len__" | "__iter__")); _ }, args, kws) when dict_of d <> None ->
      read d; List.iter expr args; List.iter (fun (k : A.keyword) -> expr k.value) kws
    | A.Call ({ desc = A.Attribute (d, ("__setitem__" | "setdefault")); _ }, ((name :: _) as args), []) when dict_of d <> None ->
      through (Option.get (dict_of d)) (Some name); read d; List.iter expr args
    | A.Call ({ desc = A.Attribute (d, "update"); _ }, args, kws) when dict_of d <> None ->
      let o = Option.get (dict_of d) in
      let known : A.expr option list = List.concat_map (fun (a : A.expr) -> match a.desc with
          | A.Dict (ks, _) -> ks
          | _ -> [ None ]) args
        @ List.map (fun (k : A.keyword) -> Option.map (fun n -> A.mk (A.Constant (A.Str n)) k.value.loc) k.arg) kws in
      List.iter (through o) known;
      read d; List.iter expr args; List.iter (fun (k : A.keyword) -> expr k.value) kws
    | A.Call ({ desc = A.Name ("len" | "sorted" | "list" | "dict" | "set" | "tuple" | "str" | "repr" | "bool" | "print" as n); _ }, args, kws) when not (Hashtbl.mem (Lazy.force bound) n) ->
      List.iter read args; List.iter (fun (k : A.keyword) -> read k.value) kws
    (* (json.dumps(vars(o)): it goes over the dict, which comes to no function of the program) *)
    | A.Call ({ desc = A.Attribute ({ desc = A.Name "json"; _ }, ("dumps" | "dump")); _ }, args, kws) when Lazy.force has_json ->
      List.iter read args; List.iter (fun (k : A.keyword) -> expr k.value) kws
    | A.Compare _ | A.FormattedValue _ | A.BinOp _ -> List.iter read (Ast_walk.children e)
    | A.Dict (ks, vs) -> List.iter (Option.iter expr) ks; List.iter2 (fun k v -> if k = None then read v else expr v) ks vs
    | A.Call (f, args, kws) when List.exists (fun (k : A.keyword) -> k.arg = None && dict_of k.value <> None) kws ->
      List.iter expr (f :: args); List.iter (fun (k : A.keyword) -> if k.arg = None then read k.value else expr k.value) kws
    | _ when dict_of e <> None -> through (Option.get (dict_of e)) None; read e
    | A.Name "vars" when not std -> any_stored := true   (* (a value, called elsewhere) *)
    | A.Call ({ desc = A.Name ("setattr" | "_snk_of_attributes_put" | "_snk_of_attributes_store"); _ }, o :: name :: rest, kws) | A.Call ({ desc = A.Attribute (_, "__setattr__"); _ }, ([ o; name; _ ] as rest), kws)
    | A.Call ({ desc = A.Attribute (o, ("__setattr__" | "_snk_set_attr")); _ }, name :: ([ _ ] as rest), kws) ->
      (match name.desc, of_self o with
       | A.Constant (A.Str n), c -> store n; give c n
       | _, Some c when not std -> Hashtbl.replace any_own c (); any_own_stored := true
       | _ -> computed ());
      List.iter expr (name :: rest); List.iter (fun (k : A.keyword) -> expr k.value) kws
    | A.Name "setattr" | A.Attribute (_, "__setattr__") -> computed ()   (* (a value, called elsewhere) *)
    | A.Call ({ desc = A.Attribute (_, ("parse_args" | "parse_known_args" | "parse_intermixed_args" | "parse_known_intermixed_args")); _ }, args, kws)
      when not std && List.length args + List.length kws > 1 ->
      fills ();
      List.iter expr (Ast_walk.children e)
    (* (or a parser's method as a value, by its name or by one that is computed) *)
    | A.Call ({ desc = A.Attribute (o, n); _ }, args, kws) when not std && parses n && not (List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args)
                                                                && List.for_all (fun (k : A.keyword) -> k.arg = Some "args") kws ->
      List.iter expr (o :: args); List.iter (fun (k : A.keyword) -> expr k.value) kws
    | A.Attribute (_, n) | A.Constant (A.Str n) when not std && parses n -> fills (); List.iter expr (Ast_walk.children e)
    | A.Call ({ desc = A.Name "getattr"; _ } as f, ((_ :: { desc = A.Constant _; _ } :: _) as args), kws) -> ignore f; List.iter expr args; List.iter (fun (k : A.keyword) -> expr k.value) kws
    | A.Name "getattr" when not std -> gets_any := true; if !imports_parser then fills ()
    | A.ListComp (_, cs) | A.SetComp (_, cs) | A.GeneratorExp (_, cs) | A.DictComp (_, _, cs) ->
      List.iter (fun (c : A.comprehension) -> target c.target) cs;
      List.iter (fun x -> if List.exists (fun (c : A.comprehension) -> c.iter == x) cs then read x else expr x) (Ast_walk.children e)
    | _ -> List.iter expr (Ast_walk.children e)
  (* ... of an object's dict, where it is only read *)
  and read (e : A.expr) = match dict_of e with Some o -> expr o | None -> expr e in
  let of_parser (s : A.stmt) = match s.s with
    | A.Import names -> List.exists (fun (a : A.alias) -> a.aname = "argparse") names
    | A.ImportFrom (Some "argparse", _, _) -> true
    | _ -> false in
  let rec stmt ~in_class (s : A.stmt) =
    at := Some s.sloc;
    let in_body ?(of_ = !own) n = store n; give of_ n; Hashtbl.replace class_stored n () in
    let bind (t : A.expr) = target t; if in_class then List.iter in_body (Ast_walk.target_names t) in
    (match s.s with
     | A.Import _ | A.ImportFrom _ when not std && of_parser s -> imports_parser := true; if !gets_any then fills ()
     | A.Assign (ts, _) -> List.iter bind ts
     | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> bind t
     | A.AnnAssign (t, _, _, _) -> bind t   (* (without a value too: a dataclass's field) *)
     | A.With (items, _) -> List.iter (fun (i : A.withitem) -> Option.iter bind i.optional_vars) items
     | A.Delete ts -> List.iter bind ts
     | A.ClassDef c ->
       (* (class B: class run: ..., which is of the module by now) *)
       (match Syntax.Nested.outer c.cname with
        | Some o -> in_body ~of_:(Some (Syntax.Nested.own_name o)) (Syntax.Nested.own_name c.cname)
        | None -> if in_class then in_body c.cname);
       let outer = (!own, !itself) in
       own := Some (Syntax.Nested.own_name c.cname);
       itself := false;
       List.iter (stmt ~in_class:true) c.cbody;
       own := fst outer;
       itself := snd outer
     | _ -> ());
    List.iter (match s.s with A.For _ -> read | _ -> expr) (Ast_walk.own_exprs s);
    match s.s with
    | A.ClassDef _ -> ()
    | A.FunctionDef f ->
      let outer = !itself in
      if in_class then itself := own_self f;
      List.iter (stmt ~in_class:false) f.body;
      itself := outer
    | _ -> List.iter (List.iter (stmt ~in_class)) (Ast_walk.blocks s) in
  List.iter (stmt ~in_class:false) body

(* A parameter's default that is no constant (def f(x=[]), def f(x=n * 2)) is one value, made when the
   def runs, which every call without that argument gets:

       def f(x=n * 2): ...    -->    _dyndef_f$_x = n * 2
                                     def f(x=$omitted):
                                         if x is $omitted: x = _dyndef_f$_x

   the variable beside the function, a method's (_dyndef_C$_m$_x) beside its class. In a loop each function made has a value of
   its own, the parameter of a function that makes it:

       for i in r:                    for i in r:
           def f(x=i): ...    -->         def _dyneach_f(_dyndef_f$_x):
                                              def f(x=$omitted): ...
                                              return f
                                          f = _dyneach_f(i)

   not where its body reads its own name, which is the last one made in CPython, nor of a generator, whose def in a function has no
   defaults yet, or a method of a class in the loop; nor is there
   one where the parameter has a hint: those stay errors. *)
let default_var path f x = Syntax.Made.name Syntax.Made.dyn_default (List.rev_append path [ f; x ])

(* What stands for such a default in the def: an object no program can name, so that a NotImplemented given
   is the argument *)
let omitted = Syntax.Local_classes.omitted

let constant_default (d : A.expr) = Def_defaults.literal d || (match d.desc with A.Name n -> n = omitted || Def_defaults.is_hidden n | _ -> false)

(* Whether [defaults] has written a dataclasses.field(), which the module may not import *)
let needs_field = ref false

(* What says that a dataclass's computed default value is of a class without a hash, as dataclasses does (stdlib/_dyn_cell.py) *)
let field_value = "_snk_field_value"

let is_dataclass_mark (d : A.expr) = match d.desc with
  | A.Name "dataclass" | A.Attribute (_, "dataclass") | A.Call ({ desc = A.Name "dataclass" | A.Attribute (_, "dataclass"); _ }, _, _) -> true
  | _ -> false

let is_dataclass (c : A.classdef) = List.exists is_dataclass_mark c.cdecorators

(* [path]: the functions and the class around, the innermost first, whose names the variables' have *)
let rec defaults ?(path = []) ~loop (body : A.stmt list) : A.stmt list =
  let block ?(loop = loop) b = defaults ~path ~loop b in
  (* f with the variables its defaults are held in, [class_names]: those a method's class body binds,
     which a default would read there *)
  let func ?(path = path) ?(loop = loop) ?(class_names = []) (f : A.funcdef) =
    let made = ref [] in
    let one (x : A.arg) (d : A.expr) =
      let reads (e : A.expr) = match e.desc with A.Name n -> List.mem n class_names | _ -> false in
      if x.annotation <> None || constant_default d || loop || Ast_walk.exists_expr reads d then d
      else begin
        made := (x, default_var path f.fname x.name, d) :: !made;
        A.mk (A.Name omitted) d.loc
      end in
    let a = f.fargs in
    let positional = a.posonlyargs @ a.args in
    let skip = List.length positional - List.length a.defaults in
    let ds = List.mapi (fun i d -> one (List.nth positional (skip + i)) d) a.defaults in
    let kds = List.map2 (fun x d -> Option.map (one x) d) a.kwonlyargs a.kw_defaults in
    let made = List.rev !made in
    let assign n v (l : A.loc) = { A.s = A.Assign ([ A.mk (A.Name n) l ], v); sloc = l } in
    let fill ((x : A.arg), n, (d : A.expr)) =
      let name n = A.mk (A.Name n) d.loc in
      { A.s = A.If (A.mk (A.Compare (name x.name, [ A.Is ], [ name omitted ])) d.loc, [ assign x.name (name n) d.loc ], []); sloc = d.loc } in
    (* (the docstring stays first) *)
    let doc, rest = match f.body with
      | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as d) :: rest -> ([ d ], rest)
      | b -> ([], b) in
    (List.map (fun (_, n, (d : A.expr)) -> assign n d d.loc) made,
     { f with fargs = { a with defaults = ds; kw_defaults = kds }; body = doc @ List.map fill made @ defaults ~path:(f.fname :: path) ~loop:false rest }) in
  List.concat_map (fun (s : A.stmt) ->
      match s.s with
      | A.FunctionDef f when loop && not (f.is_async || Ast_walk.contains_yield f.body) && not (let used = Hashtbl.create 16 in List.iter (Ast_walk.names_in_stmt used) f.body; Hashtbl.mem used f.fname) ->
        let before, made = func ~loop:false f in
        let def = { s with s = A.FunctionDef made } in
        if before = [] then [ def ]
        else begin
          let at = s.sloc in
          let name n = A.mk (A.Name n) at in
          let held = List.map (fun (b : A.stmt) -> match b.s with A.Assign ([ { desc = A.Name n; _ } ], v) -> (n, v) | _ -> assert false) before in
          let maker = Printf.sprintf "%s%s_%d_%d" Syntax.Made.in_loop f.fname at.line at.col in
          let fargs = { A.posonlyargs = []; args = List.map (fun (n, _) -> { A.name = n; annotation = None; aloc = at }) held; vararg = None; kwonlyargs = [];
                        kw_defaults = []; kwarg = None; defaults = [] } in
          [ { s with s = A.FunctionDef { A.fname = maker; fargs; body = [ def; { A.s = A.Return (Some (name f.fname)); sloc = at } ]; decorators = []; returns = None;
                                         type_params = []; is_async = false } };
            { s with s = A.Assign ([ name f.fname ], A.mk (A.Call (name maker, List.map snd held, [])) at) } ]
        end
      | A.FunctionDef f -> let before, f = func f in before @ [ { s with s = A.FunctionDef f } ]
      | A.ClassDef c ->
        let class_names = List.concat_map (fun (b : A.stmt) -> match b.s with
            | A.Assign (ts, _) -> List.concat_map target_names ts
            | A.AnnAssign (t, _, _, _) -> target_names t
            | A.FunctionDef f -> [ f.fname ]
            | _ -> []) c.cbody in
        let before = ref [] and checks = ref [] in
        let cbody = List.map (fun (b : A.stmt) -> match b.s with
            | A.FunctionDef f ->
              let made, f = func ~path:(c.cname :: path) ~class_names f in
              before := !before @ made;
              { b with s = A.FunctionDef f }
            (* a dataclass's field with such a default, one value for every object: a factory gives it
               (a list, dict or set there is CPython's ValueError, the checker's) *)
            | A.AnnAssign (({ desc = A.Name x; _ } as t), ann, Some d, simple)
              when is_dataclass c && not loop && not (constant_default d)
                   && (match d.desc with A.List _ | A.Dict _ | A.Set _ | A.Call ({ desc = A.Name "field" | A.Attribute (_, "field"); _ }, _, _) -> false | _ -> true)
                   && (match ann.desc with A.Subscript ({ desc = A.Name "ClassVar"; _ }, _) -> false | _ -> true) ->
              needs_field := true;
              let var = default_var path c.cname x in
              let name n = A.mk (A.Name n) d.loc in
              (* (of the field's type, so that every object gets one value, made once) *)
              before := !before @ [ { A.s = (if c.ctype_params = [] then A.AnnAssign (name var, ann, Some d, true) else A.Assign ([ name var ], d)); sloc = d.loc } ];
              (* (dataclasses looks at it when the decorator runs) *)
              let at = (List.find is_dataclass_mark c.cdecorators).loc in
              checks := !checks @ [ { A.s = A.Expr (A.mk (A.Call (A.mk (A.Name field_value) at, [ A.mk (A.Constant (A.Str x)) at; A.mk (A.Name var) at ], [])) at); sloc = at } ];
              let factory = A.mk (A.Lambda ({ A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] }, name var)) d.loc in
              { b with s = A.AnnAssign (t, ann, Some (A.mk (A.Call (name "field", [], [ { A.arg = Some "default_factory"; value = factory; kloc = d.loc } ])) d.loc), simple) }
            | _ -> b) c.cbody in
        !before @ !checks @ [ { s with s = A.ClassDef { c with cbody } } ]
      | A.If (c, a, b) -> [ { s with s = A.If (c, block a, block b) } ]
      | A.For (t, i, a, b) -> [ { s with s = A.For (t, i, block ~loop:true a, block b) } ]
      | A.While (c, a, b) -> [ { s with s = A.While (c, block ~loop:true a, block b) } ]
      | A.With (i, a) -> [ { s with s = A.With (i, block a) } ]
      | A.Try (a, hs, b, c) ->
        [ { s with s = A.Try (block a, List.map (fun (h : A.handler) -> { h with hbody = block h.hbody }) hs, block b, block c) } ]
      | _ -> [ s ]) body

(* -- hints at the prompt ----------------------------------------------------------------

   A hint of dynamic code's is checked, and what is given is converted to its type: for a list that
   is a copy, so that `def add(xs: list[int]): xs.append(1)` would change another list than its
   caller's. In a module that is said and may be meant; at the prompt, where CPython only keeps a hint,
   those of containers and functions are dropped, and with them the type parameters, which nothing
   there would give a type: `class Box[T]` is Box, its T anything, and Box[int] is Box. A number's, a
   str's, a class's hint is checked as ever. *)

(* What the session's class statements and TypeVar()s have made of a name *)
let generics : (string, unit) Hashtbl.t = Hashtbl.create 8
let type_vars : (string, unit) Hashtbl.t = Hashtbl.create 8

(* typing's names a hint alone uses, which the checker does not know *)
let hint_names = [ "List"; "Dict"; "Set"; "FrozenSet"; "Tuple"; "Type"; "Iterable"; "Sequence"; "Mapping"; "MutableMapping"; "MutableSequence";
                   "MutableSet"; "AbstractSet"; "Collection"; "Container"; "Hashable"; "Sized"; "Reversible"; "Generic"; "NoReturn"; "Never"; "LiteralString";
                   "Awaitable"; "AsyncIterator"; "AsyncIterable"; "AsyncGenerator"; "DefaultDict"; "Deque"; "Text"; "AnyStr"; "TypeGuard"; "TypeIs"; "Unpack";
                   "ParamSpec"; "Concatenate"; "SupportsInt"; "SupportsFloat"; "SupportsIndex"; "SupportsAbs"; "SupportsRound"; "KeysView"; "ValuesView";
                   "ItemsView"; "Pattern"; "Match"; "IO"; "TextIO"; "BinaryIO"; "Buffer" ]

let bare_containers = [ "list"; "dict"; "set"; "frozenset"; "tuple"; "type"; "Callable"; "Iterator"; "Generator"; "Coroutine"; "Optional"; "Union"; "Any" ]

(* [a] as the prompt keeps it, or None; [vars]: whether a name is a variable of the session's *)
let rec kept_hint ~vars tvars (a : A.expr) : A.expr option =
  let kept = kept_hint ~vars tvars in
  match a.desc with
  | A.Constant A.None_ -> Some a
  | A.Constant (A.Str s) ->
    if s <> "" && String.for_all (function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false) s then kept { a with desc = A.Name s } else None
  | A.Name n ->
    if List.mem n tvars || Hashtbl.mem type_vars n || List.mem n bare_containers || List.mem n hint_names || vars n then None else Some a
  | A.Attribute ({ desc = A.Name ("typing" | "collections"); _ }, _) -> None
  | A.Attribute ({ desc = A.Name _; _ }, _) -> Some a
  | A.BinOp (x, A.BitOr, y) -> (match (kept x, kept y) with Some x, Some y -> Some { a with desc = A.BinOp (x, A.BitOr, y) } | _ -> None)
  | A.Subscript ({ desc = A.Name n; _ } as c, _) when Hashtbl.mem generics n -> Some c
  | A.Subscript ({ desc = A.Name ("Literal" | "Final"); _ }, _) -> Some a
  | _ -> None

let erase_hints ~vars (stmts : A.stmt list) : A.stmt list =
  let is_generic (b : A.expr) = match b.desc with
    | A.Name "Generic" | A.Subscript ({ desc = A.Name "Generic"; _ }, _) | A.Attribute (_, "Generic") | A.Subscript ({ desc = A.Attribute (_, "Generic"); _ }, _) -> true
    | _ -> false in
  let expr (e : A.expr) = match e.desc with
    | A.Subscript (({ desc = A.Name n; _ } as c), _) when Hashtbl.mem generics n -> { c with loc = e.loc }
    | _ -> e in
  (* (a hint that a None is written for says nothing, as in a program: Wider_hints. Here it is left out at once, since what earlier lines
     defined keeps its code) *)
  let none (v : A.expr option) = match v with Some { desc = A.Constant A.None_; _ } -> true | _ -> false in
  let given v (h : A.expr option) = match h with Some h when none v && not (Wider_hints.says_none h) -> None | h -> h in
  let rec returns_none (s : A.stmt) = match s.s with
    | A.Return (None | Some { desc = A.Constant A.None_; _ }) -> true
    | A.FunctionDef _ | A.ClassDef _ -> false
    | _ -> List.exists (List.exists returns_none) (Ast_walk.blocks s) in
  let rec stmt ~cls tvars (s : A.stmt) : A.stmt list =
    let hint = kept_hint ~vars tvars in
    let block ?(cls = cls) ?(tvars = tvars) b = match List.concat_map (stmt ~cls tvars) b with [] when b <> [] -> [ { s with s = A.Pass } ] | b -> b in
    let own ps = List.map (fun (p : A.type_param) -> p.tname) ps @ tvars in
    match s.s with
    | A.ImportFrom (Some ("typing" | "collections.abc"), aliases, 0) ->
      let kept = List.filter (fun (a : A.alias) -> not (List.mem a.aname hint_names)) aliases in
      if kept = [] then [ { s with s = A.Pass } ] else if List.length kept = List.length aliases then [ s ]
      else (match s.s with A.ImportFrom (m, _, l) -> [ { s with s = A.ImportFrom (m, kept, l) } ] | _ -> [ s ])
    | A.Assign ([ _ ], _) when (match made_tuple (fun f -> is_namedtuple_call f && (match f.desc with A.Name n -> not (vars n) | _ -> true)) s with Some _ -> true | None -> false) ->
      Option.to_list (made_tuple is_namedtuple_call s)
    | A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Call ({ desc = A.Name "TypeVar" | A.Attribute (_, "TypeVar"); _ }, _, _); _ }) ->
      Hashtbl.replace type_vars n (); [ s ]
    | A.FunctionDef f ->
      let tvars = own f.type_params in
      let hint = kept_hint ~vars tvars in
      let arg (a : A.arg) = { a with annotation = Option.bind a.annotation hint } in
      let a = f.fargs in
      let a =
        let first ps = List.length ps - List.length a.defaults in
        let own k (x : A.arg) = let i = k - first (a.posonlyargs @ a.args) in
          if i < 0 then x else { x with A.annotation = given (Some (List.nth a.defaults i)) x.annotation } in
        let n = List.length a.posonlyargs in
        { a with posonlyargs = List.mapi own a.posonlyargs; args = List.mapi (fun i x -> own (n + i) x) a.args;
                 kwonlyargs = List.map2 (fun (x : A.arg) d -> { x with A.annotation = given d x.annotation }) a.kwonlyargs a.kw_defaults } in
      let returns = match f.returns with
        (* (what a generator gives is typed as it is written: nothing is copied) *)
        | Some ({ desc = A.Subscript ({ desc = A.Name ("Iterator" | "Generator"); _ }, r); _ } as g)
          when (match r.desc with A.Tuple rs -> List.for_all (fun r -> hint r <> None) rs | _ -> hint r <> None) -> Some g
        | Some h when not (Wider_hints.says_none h) && List.exists returns_none f.body -> None
        | r -> Option.bind r hint in
      [ { s with s = A.FunctionDef { f with type_params = []; returns; body = block ~cls:`No ~tvars f.body;
                                            fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                                                             kwonlyargs = List.map arg a.kwonlyargs; kwarg = Option.map arg a.kwarg } } } ]
    | A.ClassDef c ->
      if c.ctype_params <> [] || List.exists is_generic c.bases then Hashtbl.replace generics c.cname () else Hashtbl.remove generics c.cname;
      let named = List.exists (fun (d : A.expr) -> match d.desc with
          | A.Name "dataclass" | A.Attribute (_, "dataclass") | A.Call ({ desc = A.Name "dataclass" | A.Attribute (_, "dataclass"); _ }, _, _) -> true | _ -> false) c.cdecorators
                  || List.exists (fun (b : A.expr) -> match b.desc with A.Name ("NamedTuple" | "TypedDict" | "Protocol") | A.Attribute (_, ("NamedTuple" | "TypedDict" | "Protocol")) -> true | _ -> false) c.bases in
      [ { s with s = A.ClassDef { c with ctype_params = []; bases = List.filter (fun b -> not (is_generic b)) c.bases;
                                         cbody = block ~cls:(if named then `Fields else `Plain) ~tvars:(own c.ctype_params) c.cbody } } ]
    | A.AnnAssign (({ desc = A.Name _; _ } as t), a, v, simple) when cls = `Fields -> (
      match a.desc with
      | A.Subscript ({ desc = A.Name "ClassVar"; _ }, _) | A.Name "ClassVar" -> (match v with Some v -> [ { s with s = A.Assign ([ t ], v) } ] | None -> [])
      | A.Subscript (({ desc = A.Name "InitVar"; _ } as i), x) ->
        [ { s with s = A.AnnAssign (t, { a with desc = A.Subscript (i, Option.value (hint x) ~default:(any_ann a.loc)) }, v, simple) } ]
      | _ -> [ { s with s = A.AnnAssign (t, Option.value (given v (hint a)) ~default:(any_ann a.loc), v, simple) } ])
    | A.AnnAssign (t, a, v, simple) -> (
      match (v, if cls = `Plain then None else given v (hint a)) with
      | None, _ -> []   (* (a hint alone binds nothing) *)
      | Some v, None -> [ { s with s = A.Assign ([ t ], v) } ]
      | Some _, Some a -> [ { s with s = A.AnnAssign (t, a, v, simple) } ])
    | A.If (c, a, b) -> [ { s with s = A.If (c, block a, block b) } ]
    | A.For (t, i, a, b) -> [ { s with s = A.For (t, i, block a, block b) } ]
    | A.While (c, a, b) -> [ { s with s = A.While (c, block a, block b) } ]
    | A.With (i, a) -> [ { s with s = A.With (i, block a) } ]
    | A.Try (a, hs, b, c) ->
      [ { s with s = A.Try (block a, List.map (fun (h : A.handler) -> { h with hbody = block h.hbody }) hs, block b, block c) } ]
    | _ -> [ s ] in
  List.map (Ctxmgr.map_stmt expr)
    (List.concat_map (fun s -> match stmt ~cls:`No [] s with [] -> [ { s with A.s = A.Pass } ] | l -> l) stmts)

(* Base.__init__(self, ...) in __init__ as super().__init__(...), where Base is the one base: before
   built_in_values, which gives a super() call with *args or **kw what binds them *)
let base_init base body =
  let rec stmt (s : A.stmt) =
    let block = List.map stmt in
    match s.s with
    | A.Expr ({ desc = A.Call ({ desc = A.Attribute ({ desc = A.Name b; _ } as n, "__init__"); _ } as at, { desc = A.Name "self"; _ } :: args, kws); _ } as e)
      when b = base ->
      let super = { n with desc = A.Call ({ n with desc = A.Name "super" }, [], []) } in
      { s with s = A.Expr { e with desc = A.Call ({ at with desc = A.Attribute (super, "__init__") }, args, kws) } }
    | A.If (t, a, b) -> { s with s = A.If (t, block a, block b) }
    | _ -> s in
  List.map stmt body

let rec base_inits (body : A.stmt list) : A.stmt list =
  List.map (fun (s : A.stmt) ->
      match s.s with
      | A.FunctionDef f -> { s with s = A.FunctionDef { f with body = base_inits f.body } }
      | A.ClassDef c ->
        let cbody = base_inits c.cbody in
        let cbody = match List.filter (fun (b : A.expr) -> b.desc <> A.Name "object") c.bases with
          | [ { desc = A.Name base; _ } ] ->
            List.map (fun (s : A.stmt) -> match s.s with
                | A.FunctionDef f when f.fname = "__init__" -> { s with s = A.FunctionDef { f with body = base_init base f.body } }
                | _ -> s) cbody
          | _ -> cbody in
        { s with s = A.ClassDef { c with cbody } }
      | _ -> Ast_walk.map_blocks base_inits s) body

(* The built-in functions read as values (f = max, key=len, [min, max]): stdlib/_dyn_builtins.py's
   max_, a function like any other. Not where one is called, nor a name the module binds anywhere, a
   parameter's or an earlier chunk's among them ([known]); a type (int, list) is its type object. *)
let built_ins = [ "abs"; "all"; "any"; "bin"; "callable"; "chr"; "divmod"; "getattr"; "hasattr"; "hash"; "hex"; "id"; "isinstance"; "iter"; "len"; "max"; "min"; "next"; "oct"; "ord"; "pow"; "print"; "repr"; "round"; "setattr"; "sorted"; "sum" ]

let built_ins_module = Hir.built_ins_module

(* A built-in as a value, where the module's top has a variable of its name, which begins with it (Syntax.Early_names) *)
let type_displays = [ ("tuple", A.Tuple []); ("list", A.List []); ("dict", A.Dict ([], [])); ("str", A.Constant (A.Str "")); ("int", A.Constant (A.Int "0"));
                      ("float", A.Constant (A.Float (0.0, "0.0"))); ("bool", A.Constant (A.Bool false)) ]
let has_first_value n = List.mem n built_ins || List.mem_assoc n type_displays
let () = Anys.first_values := has_first_value
let first_value loc n =
  let mk d = A.mk d loc in
  match List.assoc_opt n type_displays with
  | Some d -> mk (A.Call (mk (A.Name "type"), [ mk d ], []))
  | None -> mk (A.Attribute (mk (A.Name built_ins_module), n ^ "_"))

let bind_name = "_dyn_bind"   (* its bind_, as a module that uses it imports it *)
let bind_keyword = "<bind>"
let delegate_name = "_dyn_delegate"   (* its delegate_, for a `yield from` (Check.delegate_any) *)
let vars_name = "_dyn_vars_of"   (* vars(x) and x.__dict__: stdlib/_dyn_vars.py's object_dict *)
let vars_sorted_name = "_dyn_vars_to_sort"

(* What sorted() is given alone, where it goes over the names of an object's attributes, or tuples that begin with them: their
   order does not show, as no two are equal *)
let vars_to_sort (a : A.expr) =
  let named (x : A.expr) = match x.desc with
    | A.Call (({ desc = A.Name n; _ } as f), xs, []) when n = vars_name -> Some { x with desc = A.Call ({ f with desc = A.Name vars_sorted_name }, xs, []) }
    | _ -> None in
  let over (x : A.expr) = match x.desc with
    | A.Call (({ desc = A.Attribute (o, ("keys" | "items")); _ } as f), [], []) ->
      Option.map (fun o -> { x with desc = A.Call ({ f with desc = (match f.desc with A.Attribute (_, n) -> A.Attribute (o, n) | d -> d) }, [], []) }) (named o)
    | _ -> named x in
  (* (no more: what an item runs, it runs in their order) *)
  let rec quiet (e : A.expr) = match e.desc with A.Name _ | A.Constant _ -> true | A.Tuple xs -> List.for_all quiet xs | _ -> false in
  let flat (t : A.expr) = List.for_all (fun (x : A.expr) -> match x.desc with A.Name _ -> true | _ -> false) (match t.desc with A.Tuple xs -> xs | _ -> [ t ]) in
  let rec first (e : A.expr) = match e.desc with A.Name k -> Some k | A.Tuple (x :: _) -> first x | _ -> None in
  let one x (g : A.comprehension) = first x <> None && first x = first g.target && quiet x && flat g.target && g.ifs = [] in
  match a.desc with
  | A.GeneratorExp (x, [ g ]) when one x g -> Option.map (fun iter -> { a with desc = A.GeneratorExp (x, [ { g with iter } ]) }) (over g.iter)
  | A.ListComp (x, [ g ]) when one x g -> Option.map (fun iter -> { a with desc = A.ListComp (x, [ { g with iter } ]) }) (over g.iter)
  | _ -> over a
let from_name = "<yield from>"
let iterator_name = "<delegated>"
let delegates_name = "<delegates>"
let as_generator_name = "<as_generator>"

(* The standard modules that are functions and classes alone, many of them generic, which are no values *)
let of_functions = [ "bisect"; "collections"; "copy"; "functools"; "heapq"; "itertools"; "operator"; "random"; "statistics" ]

(* A module's `islice = itertools.islice`, a name bound once: `from itertools import islice as islice`, the same name for it. *)
let library_names (body : A.stmt list) =
  let bound = lazy (bound_names body) in
  let once n = Hashtbl.find_opt (Lazy.force bound) n = Some 1 in
  let modules = Hashtbl.create 4 in
  let stores = lazy (
    let found = Hashtbl.create 4 in
    let rec stmt (s : A.stmt) =
      (match s.s with
       | A.Assign (ts, _) | A.Delete ts -> List.iter (fun (t : A.expr) -> match t.desc with A.Attribute (_, n) -> Hashtbl.replace found n () | _ -> ()) ts
       | A.FunctionDef f -> List.iter stmt f.body
       | A.ClassDef c -> List.iter stmt c.cbody
       | _ -> ());
      List.iter (List.iter stmt) (Ast_walk.blocks s) in
    List.iter stmt body; found) in
  List.map (fun (s : A.stmt) -> match s.s with
      | A.Import als ->
        List.iter (fun (a : A.alias) -> if List.mem a.aname of_functions then Hashtbl.replace modules (Option.value a.asname ~default:a.aname) a.aname) als; s
      | A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Attribute ({ desc = A.Name m; _ }, x); _ })
        when Hashtbl.mem modules m && once m && once n && not (Hashtbl.mem (Lazy.force stores) x) ->
        { s with s = A.ImportFrom (Some (Hashtbl.find modules m), [ { A.aname = x; asname = Some n; alias_loc = s.sloc } ], 0) }
      | _ -> s) body

(* A module's `T = int | str` (or Union[int, str], Optional[A]), bound once, is the alias it is meant as: isinstance(x, T) asks
   for its members, and where no other expression reads T the assignment is `T: TypeAlias = int | str`, a hint's too.
   (Dynamic code has no value of a union: read elsewhere, it is a TypeError as it runs.) *)
let union_aliases (body : A.stmt list) =
  let bound = lazy (bound_names body) in
  let once n = Hashtbl.find_opt (Lazy.force bound) n = Some 1 in
  let classes = List.filter_map (fun (s : A.stmt) -> match s.s with A.ClassDef c when once c.cname -> Some c.cname | _ -> None) body in
  let aliases = Hashtbl.create 4 in
  let typing (e : A.expr) n = match e.desc with A.Name m | A.Attribute ({ desc = A.Name "typing"; _ }, m) -> m = n | _ -> false in
  (* the union [e] is, its typing forms and aliases written out; None where a member may be no type *)
  let rec union (e : A.expr) = match e.desc with
    | A.BinOp (a, A.BitOr, b) -> (
      match member a, member b with
      | Some a, Some b -> Some { e with desc = A.BinOp (a, A.BitOr, b) }
      | _ -> None)
    | A.Subscript (u, { desc = A.Tuple (x :: xs); _ }) when typing u "Union" ->
      List.fold_left (fun acc x -> match acc, member x with
          | Some a, Some b -> Some { e with A.desc = A.BinOp (a, A.BitOr, b) }
          | _ -> None) (member x) xs
    | A.Subscript (o, x) when typing o "Optional" ->
      Option.map (fun a -> { e with A.desc = A.BinOp (a, A.BitOr, { x with desc = A.Constant A.None_ }) }) (member x)
    | _ -> None
  and member (e : A.expr) = match e.desc with
    | A.Constant A.None_ -> Some e
    | A.Name n when Hashtbl.mem aliases n -> Hashtbl.find_opt aliases n
    | A.Name n when List.mem n classes || (List.mem n [ "int"; "str"; "float"; "bool"; "bytes"; "bytearray"; "list"; "dict"; "tuple"; "set"; "frozenset"; "range" ]
                                           && not (Hashtbl.mem (Lazy.force bound) n)) -> Some e
    | _ -> union e in
  List.iter (fun (s : A.stmt) -> match s.s with
      | A.Assign ([ { desc = A.Name n; _ } ], ({ desc = A.BinOp (_, A.BitOr, _) | A.Subscript _; _ } as v)) ->
        Option.iter (fun u -> if once n then Hashtbl.replace aliases n u) (union v)
      | _ -> ()) body;
  if Hashtbl.length aliases = 0 then body
  else begin
    let rec types (t : A.expr) = match t.desc with
      | A.Name n when Hashtbl.mem aliases n -> { (Hashtbl.find aliases n) with loc = t.loc }
      | A.Tuple xs -> { t with desc = A.Tuple (List.map types xs) }
      | A.BinOp (a, A.BitOr, b) -> { t with desc = A.BinOp (types a, A.BitOr, types b) }
      | _ -> t in
    let one (e : A.expr) = match e.desc with
      | A.Call (({ desc = A.Name ("isinstance" | "issubclass"); _ } as f), [ x; t ], []) -> { e with desc = A.Call (f, [ x; types t ], []) }
      | _ -> e in
    let body = List.map (Ctxmgr.map_stmt one) body in
    (* (the expressions, not the hints: map_stmt leaves those) *)
    let read = Hashtbl.create 4 in
    let is_alias (s : A.stmt) = match s.s with A.Assign ([ { desc = A.Name n; _ } ], _) -> Hashtbl.mem aliases n | _ -> false in
    let see (e : A.expr) = (match e.desc with A.Name n when Hashtbl.mem aliases n -> Hashtbl.replace read n () | _ -> ()); e in
    List.iter (fun s -> if not (is_alias s) then ignore (Ctxmgr.map_stmt see s)) body;
    List.map (fun (s : A.stmt) -> match s.s with
        | A.Assign ([ ({ desc = A.Name n; _ } as t) ], _) when is_alias s && not (Hashtbl.mem read n) ->
          { s with s = A.AnnAssign (t, A.mk (A.Name "TypeAlias") A.no_loc, Some (Hashtbl.find aliases n), true) }
        | _ -> s) body
  end

let built_in_values ~std ~known (body : A.stmt list) =
  let bound = bound_names body in
  List.iter (fun n -> Hashtbl.replace bound n 1) known;
  let used = ref 0 and binds = ref false and delegates = ref false and vars = ref false and sorts = ref false in
  let starred = List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) in
  let one (e : A.expr) = match e.desc with
    | A.Name n when List.mem n built_ins && not (Hashtbl.mem bound n) -> { e with desc = A.Attribute (A.mk (A.Name built_ins_module) e.loc, n ^ "_") } |> fun e -> incr used; e
    (* (an expression's parts come first: a callee goes back to what it was) *)
    | A.Call (({ desc = A.Attribute (({ desc = A.Name m; _ } as b), "print_"); _ } as f), a, k) when m = built_ins_module && (List.exists (fun (k : A.keyword) -> k.arg = None) k || starred a) ->
      (* (sys.stdout and sys.stderr are no values here) *)
      let std, others = List.partition (fun (k : A.keyword) -> k.arg = Some "file" && (match k.value.desc with
          | A.Attribute ({ desc = A.Name "sys"; _ }, ("stdout" | "stderr")) -> true | _ -> false)) k in
      (match std with
       | [ { value = { desc = A.Attribute (_, "stderr"); _ }; _ } ] -> { e with desc = A.Call ({ f with desc = A.Attribute (b, "print_err_") }, a, others) }
       | [ _ ] -> { e with desc = A.Call (f, a, others) }
       | _ -> e)   (* (print( *a, **k), print( *a): the function) *)
    | A.Call (({ desc = A.Attribute ({ desc = A.Name m; _ }, n); _ } as f), a, k) when m = built_ins_module ->
      decr used;
      let a = match n, a, k with
        | "sorted_", [ x ], [] -> (match vars_to_sort x with Some x -> sorts := true; [ x ] | None -> a)
        | _ -> a in
      { e with desc = A.Call ({ f with desc = A.Name (String.sub n 0 (String.length n - 1)) }, a, k) }
    (* super().m( *args) binds its arguments with the module's bind_ (Check.bound_super), which the call
       names in a keyword of its own *)
    | A.Call (({ desc = A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, _, _); _ }, _); _ } as f), a, k)
      when List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) a || List.exists (fun (k : A.keyword) -> k.arg = None) k ->
      binds := true;
      { e with desc = A.Call (f, a, k @ [ { A.arg = Some bind_keyword; value = A.mk (A.Name bind_name) e.loc; kloc = e.loc } ]) }
    | A.Attribute (x, "__dict__") when not std ->
      vars := true;
      { e with desc = A.Call (A.mk (A.Name vars_name) e.loc, [ x ], []) }
    | A.Call (({ desc = A.Name "vars"; _ } as f), [ ({ desc; _ } as x) ], []) when not std && not (Hashtbl.mem bound "vars") && (match desc with A.Starred _ -> false | _ -> true) ->
      vars := true;
      { e with desc = A.Call ({ f with desc = A.Name vars_name }, [ x ], []) }
    (* `yield from g`: with the module's delegate_ beside g, a name the loader reads as any other *)
    | A.YieldFrom g ->
      delegates := true;
      { e with desc = A.YieldFrom (A.mk (A.Call (A.mk (A.Name from_name) g.loc, [ g; A.mk (A.Name delegate_name) g.loc ], [])) g.loc) }
    | _ -> e in
  let body = List.map (Ctxmgr.map_stmt one) body in
  let import d = { A.s = d; sloc = { A.no_loc with line = 0 } } in
  let alias aname asname = { A.aname; asname; alias_loc = A.no_loc } in
  (body,
   (if !used > 0 then [ import (A.Import [ alias built_ins_module None ]) ] else [])
   @ (if !binds then [ import (A.ImportFrom (Some built_ins_module, [ alias "bind_" (Some bind_name) ], 0)) ] else [])
   @ (if !vars then [ import (A.ImportFrom (Some "_dyn_vars", alias "object_dict" (Some vars_name) :: (if !sorts then [ alias "attributes_to_sort" (Some vars_sorted_name) ] else []), 0)) ] else [])
   @ (if !delegates then [ import (A.ImportFrom (Some built_ins_module, [ alias "delegate_" (Some delegate_name) ], 0)) ] else []))

(* [note] is given the tree with the rewrites above made, whose names may still be typed (Anys.trees) *)
(* The trees that the passes which only tell something read in the last module_: note_stores, and note_module *)
let told_of : (A.module_ * A.module_) ref = ref (A.{ body = [] }, A.{ body = [] })
(* What the rewriting of a standard module told, told again: for a load that takes its tree from the one before (Front.take_kept) *)
let tell_again ~path:p (stores, named) =
  path := p;
  note_stores ~std:true stores.A.body;
  note_module named

let module_ ~path:p ?(md = "") ?package ?(known = []) ?(note = fun (_ : A.module_) -> ()) (m : A.module_) : A.module_ =
  path := p;
  asks_vars := (let found = ref false in
                List.iter (fun s -> ignore (Ctxmgr.map_stmt (fun (e : A.expr) -> (match e.desc with
                    | A.Name "vars" | A.Attribute (_, "__dict__") | A.Constant (A.Str "__dict__") -> found := true | _ -> ()); e) s)) m.body;
                !found);
  let m = { A.body = decorated_methods m.body } in   (* (first: such a method is an attribute that the class is given) *)
  if not !adapters then note_stores ~std:(Stdmods.in_dir p) m.body;
  let stores = m in
  if not (Stdmods.in_dir p) then (note_given m.body; note_meanings ~md ~package m.body);
  let body, tuples = named_tuples m.body in
  let body, built_in = built_in_values ~std:(Stdmods.in_dir p || !late_names) ~known (base_inits (enums (own_built_ins (union_aliases (cached_properties ((subclass_hooks ~std:(Stdmods.in_dir p) (if Stdmods.in_dir p then body else builtin_bases ~md (starred_lambdas (named_factories (except_names (computed_handlers (own_match_args (special_getattrs body)))))))))))))) in
  needs_field := false;
  let m = { A.body = defaults ~loop:false body } in
  note m;
  note_module m;
  told_of := (stores, m);
  let m = { A.body = class_attrs m.body } in
  let declared = List.filter global (to_declare ~params:[] m.body) in
  let declared = known @ List.filter (fun n -> not (List.mem n known)) declared in
  let first = if !late_names || Stdmods.in_dir p then [] else List.filter (fun n -> List.mem n declared) (Syntax.Early_names.built_ins_first ~known:has_first_value m.body) in
  let built_in = built_in
                 @ (if List.exists (fun n -> List.mem n built_ins) first
                       && not (List.exists (fun (s : A.stmt) -> match s.s with A.Import [ a ] -> a.aname = built_ins_module | _ -> false) built_in)
                    then [ { A.s = A.Import [ { A.aname = built_ins_module; asname = None; alias_loc = A.no_loc } ]; sloc = { A.no_loc with line = 0 } } ] else []) in
  let body = loops declared (nested m.body) in
  (* the declarations after the docstring and the imports at the top *)
  let rec split acc = function
    | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as s) :: rest when acc = [] -> split [ s ] rest
    | ({ A.s = A.Import _ | A.ImportFrom _; _ } as s) :: rest -> split (acc @ [ s ]) rest
    | rest -> (acc, rest) in
  let head, rest = split [] body in
  (* at line 0: the REPL compiles a chunk's lines only, and must not set a global again *)
  let loc = { (match rest with s :: _ -> s.sloc | [] -> A.no_loc) with line = 0; end_line = 0 } in
  let import modname name =
    if imports ~modname name m.body then [] else [ { A.s = A.ImportFrom (Some modname, [ { A.aname = name; asname = None; alias_loc = loc } ], 0); sloc = loc } ] in
  let import = import "typing" "Any" @ (if has_generator m.body || has_genexp m then import "collections.abc" "Iterator" @ import "collections.abc" "Generator" else [])
               @ (if has_genexp m then import "collections.abc" "Callable" else [])
               @ (if !needs_field then import "dataclasses" "field" @ [ { A.s = A.ImportFrom (Some "_dyn_cell", [ { A.aname = "field_value"; asname = Some field_value; alias_loc = loc } ], 0); sloc = loc } ] else [])
               @ built_in
               @ (if tuples then import "typing" "NamedTuple" else []) in
  asks_vars := false;
  { A.body = head @ import @ List.map (fun n ->
        if List.mem n first then { A.s = A.AnnAssign (A.mk (A.Name n) loc, any_ann loc, Some (first_value loc n), true); sloc = loc }
        else (if !late_names then declaration else local_declaration) loc n) declared @ rest }

(* functools.wraps and functools.partial for the solver, which has no objects of them: what they give is told by a function of the program's own.

       wraps(f)(g)            <wraps>(f, g)          g, which has f as its __wrapped__
       partial(f, x, k=y)     (lambda _f, _0, _k: <partial>(lambda *a, **b: _f(_0, *a, k=_k, **b), _f, _0, _k))(f, x, y)

   The solver takes the two names as they are meant where nothing looks into such an object (Flow.looked_into). Another use is a standard module's, as
   it was. *)
let wraps_mark = "<wraps>"
let partial_mark = "<partial>"
let partial_args = "_snk_partial_args"
let function_makers (body : A.stmt list) =
  let named = Hashtbl.create 4 and bound = Ast_walk.assigned_names body in
  let home m = m = "functools" || m = "_dyn_functools" in
  let rec imports (s : A.stmt) =
    (match s.s with
     | A.ImportFrom (Some m, als, 0) when home m ->
       List.iter (fun (a : A.alias) -> let n = Option.value a.asname ~default:a.aname in
                   if (a.aname = "wraps" || a.aname = "partial") && not (Hashtbl.mem bound n) then Hashtbl.replace named n a.aname) als
     | _ -> ());
    List.iter (List.iter imports) (Ast_walk.blocks s) in
  List.iter imports body;
  let is which (e : A.expr) = match e.desc with
    | A.Name n -> Hashtbl.find_opt named n = Some which
    | A.Attribute ({ desc = A.Name m; _ }, x) -> home m && x = which && not (Hashtbl.mem bound m)
    | _ -> false in
  let plain (x : A.expr) = match x.desc with A.Starred _ -> false | _ -> true in
  List.map (Ctxmgr.map_stmt (fun (e : A.expr) -> match e.desc with
      | A.Call ({ desc = A.Call (w, [ f ], []); _ }, [ g ], []) when is "wraps" w && plain f && plain g ->
        { e with desc = A.Call (A.mk (A.Name wraps_mark) w.loc, [ f; g ], []) }
      | A.Call (p, (_ :: _ as args), kws) when is "partial" p && List.for_all plain args && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws ->
        let mk d = A.mk d p.loc in
        let name n = mk (A.Name n) and arg n = { A.name = n; annotation = None; aloc = p.loc } in
        let none = { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
        let ps = List.mapi (fun i _ -> Printf.sprintf "_snk_partial_%d" i) args and ks = List.map (fun (k : A.keyword) -> "_snk_partial_k_" ^ Option.get k.arg) kws in
        let spread = { A.arg = None; value = name "_snk_partial_keywords"; kloc = p.loc } in
        let call = mk (A.Call (name (List.hd ps), List.map name (List.tl ps) @ [ mk (A.Starred (name partial_args)) ],
                               List.map2 (fun (k : A.keyword) n -> { k with value = name n }) kws ks @ [ spread ])) in
        let inner = mk (A.Lambda ({ none with vararg = Some (arg partial_args); kwarg = Some (arg "_snk_partial_keywords") }, call)) in
        let made = A.mk (A.Call (name partial_mark, inner :: List.map name (ps @ ks), [])) p.loc in
        { e with desc = A.Call (A.mk (A.Lambda ({ none with args = List.map arg (ps @ ks) }, made)) e.loc, args @ List.map (fun (k : A.keyword) -> k.value) kws, []) }
      | _ -> e)) body

(* A module as the solver of the flow of types reads it (Flow.own_load): as it is written, but for the namedtuples, which are classes, the
   cached properties, and the methods with decorators of the program's, whose calls it then sees. A `del` of what an import binds says nothing of a type, and would be a read of a module as a value *)
let for_solver ~path:p ~md ~package (m : A.module_) : A.module_ =
  path := p;
  note_meanings ~md ~package m.body;
  let rec imported (s : A.stmt) = Ast_walk.import_names s @ List.concat_map (List.concat_map imported) (Ast_walk.blocks s) in
  let imports = List.concat_map imported m.body in
  let rec kept (s : A.stmt) = match s.s with
    | A.FunctionDef _ | A.ClassDef _ -> s
    | A.Delete ts ->
      (match List.filter (fun (t : A.expr) -> match t.desc with A.Name n -> not (List.mem n imports) | _ -> true) ts with
       | [] -> { s with s = A.Pass }
       | ts -> { s with s = A.Delete ts })
    | _ -> Ast_walk.map_blocks (List.map kept) s in
  let body, tuples = named_tuples ~alone:true (function_makers (cached_properties (decorated_methods (List.map kept m.body)))) in
  if tuples then { A.body = Syntax.Implicit_import.add ~m:"typing" "NamedTuple" body } else { A.body }

(* The dynamic operations (Hir.Dyn), numbered as snakehead::dyn::Op
   (runtime/include/snakehead/dynamic.hpp): keep the two in the same order. *)
let ops =
  List.mapi (fun i n -> (n, i))
    [ "add"; "sub"; "mul"; "matmul"; "truediv"; "floordiv"; "mod"; "pow"; "lshift"; "rshift"; "and"; "or"; "xor";
      "eq"; "ne"; "lt"; "le"; "gt"; "ge"; "contains"; "notcontains"; "is"; "isnot";
      "neg"; "pos"; "invert"; "abs"; "truth"; "len"; "str"; "repr"; "int"; "float";
      "format"; "getattr"; "setattr"; "callmethod"; "call"; "getitem"; "setitem"; "aslist"; "boxlist"; "next"; "iter"; "getslice"; "setslice"; "delitem"; "delslice"; "unpack"; "builtin";
      "iadd"; "isub"; "imul"; "imatmul"; "itruediv"; "ifloordiv"; "imod"; "ipow"; "ilshift"; "irshift"; "iand"; "ior"; "ixor" ]

(* An augmented assignment's operation as a call in the syntax tree, <isub>(x, v), which the
   checker makes of `x[k] -= v` *)
(* an Any where an int or a float is expected (Check.overload_by_kind) *)
let to_int_name = "<int>"
let to_float_name = "<float>"
let to_real_name = "<real>"
(* an Any's items, as a list of Anys, of floats, ... (Decl.dynamic_instances) *)
let items_names = [ (Hir.TAny, "<items>"); (TFloat, "<items float>"); (TInt, "<items int>"); (TStr, "<items str>") ]
let items_name t = Option.map snd (List.find_opt (fun (u, _) -> Hir.equal_ty t u) items_names)

(* random.choice() and choices(), a function or a method of Random, whose first argument is any value with an item at each index *)
let chooses home name = (name = "choice" || name = "choices") && home = "random" && Stdmods.is_std_module home
let of_sequence (a : A.expr) = A.mk (A.Call (A.mk (A.Name "<sequence>") a.loc, [ a ], [])) a.loc


let inplace_name op = "<i" ^ op ^ ">"
let inplace_op n =
  if String.length n > 3 && String.starts_with ~prefix:"<i" n then Some (String.sub n 1 (String.length n - 2)) else None
