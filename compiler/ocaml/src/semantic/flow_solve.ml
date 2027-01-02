(* SPDX-License-Identifier: MIT *)
(* The flow of types (Flow): the fixed point over a program, and which objects are kept apart in it. *)

open Flow_base
open Flow_places
open Flow_names
open Flow_std
open Flow_attributes
open Flow_expr
open Flow_stmt
module A = Syntax.Ast
module W = Syntax.Ast_walk

(* -- the fixed point ----------------------------------------------------------------------- *)

exception Too_much

(* Solving for Hint_conflicts alone (doubted, below): a name that a test speaks of which the solver does not read may be
   anything, wherever it goes. `if type(v) is int: h(v)` keeps the call from running for the values that do not fit; so do
   the flag `ok = type(v) is int` and a try whose handler leaves the function or the round. *)

(* The names of a body, those of the tests in it and those that are assigned together with one, that are not a class *)
let doubt_names (ctx : ctx) (body : A.stmt list) =
  let doubted : (string, unit) Hashtbl.t = Hashtbl.create 16 and together = ref [] in
  let names ?(called = true) e =
    let acc = Hashtbl.create 8 in
    let rec go (e : A.expr) = match e.desc with
      | A.Name n -> Hashtbl.replace acc n ()
      | A.Call ({ desc = A.Name _; _ }, xs, kws) when not called -> List.iter go xs; List.iter (fun (k : A.keyword) -> go k.value) kws
      | _ -> List.iter go (W.children e) in
    go e;
    Hashtbl.fold (fun n () l -> n :: l) acc [] in
  let mark e = List.iter (fun n -> Hashtbl.replace doubted n ()) (names e) in
  let rec test (c : A.expr) = match c.desc with
    | A.UnaryOp (A.Not, x) -> test x
    | A.BoolOp (_, xs) -> List.iter test xs
    | (A.Compare (_, [ (A.Is | A.IsNot) ], [ { desc = A.Constant A.None_; _ } ]) | A.Call ({ desc = A.Name "isinstance"; _ }, _, _)) when (match cond ctx c with [], [] -> false | _ -> true) -> ()
    | _ -> mark c in
  let rec expr (e : A.expr) =
    (match e.desc with
     | A.IfExp (c, _, _) -> test c
     | A.BoolOp (_, xs) -> List.iter test (List.filteri (fun i _ -> i < List.length xs - 1) xs)
     | A.ListComp (_, cs) | A.SetComp (_, cs) | A.GeneratorExp (_, cs) | A.DictComp (_, _, cs) ->
       List.iter (fun (c : A.comprehension) -> List.iter test c.ifs; together := (names ~called:false c.target @ names ~called:false c.iter) :: !together) cs
     | A.NamedExpr (t, v) -> together := (names t @ names ~called:false v) :: !together
     | _ -> ());
    List.iter expr (W.children e) in
  let rec stmt (st : A.stmt) =
    List.iter expr (W.own_exprs st);
    let joined es = together := List.concat_map (names ~called:false) es :: !together in
    (match st.s with
     | A.If (c, _, _) | A.While (c, _, _) | A.Assert (c, _) -> test c
     | A.Match (x, cases) -> mark x; List.iter (fun (c : A.match_case) -> Option.iter mark c.guard; together := (names ~called:false x @ W.pattern_names c.pattern) :: !together) cases
     | A.Try (b, hs, _, _) when List.exists (fun (h : A.handler) -> leaves h.hbody) hs -> List.iter (fun s -> List.iter mark (W.stmt_exprs s)) b
     | A.Assign _ | A.AugAssign _ | A.AnnAssign _ | A.For _ | A.With _ -> joined (W.own_exprs st)
     | _ -> ());
    match st.s with A.FunctionDef _ | A.ClassDef _ -> () | _ -> List.iter (List.iter stmt) (W.blocks st) in
  List.iter stmt body;
  let rec spread () =
    let more = List.concat_map (fun ns -> if List.exists (Hashtbl.mem doubted) ns then List.filter (fun n -> not (Hashtbl.mem doubted n)) ns else []) !together in
    if more <> [] then (List.iter (fun n -> Hashtbl.replace doubted n ()) more; spread ()) in
  spread ();
  Hashtbl.iter (fun n () -> match resolve ctx n with
      | Place k -> (match get1 k with Of x when not (S.is_empty x) && S.for_all (function Cls _ -> true | _ -> false) x -> () | _ -> add k Top)
      | Builtin _ -> ()) doubted

let run_fn id =
  let s = s () in
  let f = s.fns.(id) in
  f.queued <- false;
  s.cur <- id;
  s.steps <- s.steps + 1;
  if s.steps > s.limit then raise Too_much;
  let ctx = { f = id; in_cls = None; comp = []; narrow = []; last = []; loops = []; spreading = false; beside = None } in
  if !doubt && not f.u.std then
    (match f.body with Def { body = b; _ } | Module b -> doubt_names ctx b | Lam (_, e) -> doubt_names ctx [ { A.s = A.Expr e; sloc = e.loc } ]);
  (match f.body with
   | Module b when f.u.std -> std_top ctx b
   | Module b -> stmts ctx b
   | Lam (_, e) -> add (Ret id) (eval ctx e)
   | Def d ->
     if f.gen then begin
       stmts ctx d.body; leave (get (Ret id));
       if f.ret_ann = Unknown || f.opened || f.result_leaves then leave_atom (Iter (given_by f))
     end
     else begin
       stmts ctx d.body;
       if falls d.body then add (Ret id) (one None_);
       if lost f.ret_ann (get (Ret id)) || f.opened then leave (get (Ret id))
     end);
  if f.opened || f.result_leaves then leave (get (Ret id));
  if f.cls <> None && List.mem f.name comparisons then
    add (compared f.name) (match ret id with Top -> Top | Of x -> Of (S.remove Not_impl x));
  s.cur <- -1

let seconds = ref 0.

(* The statements of a module's top that the program reaches *)
let reached_top (u : unit_in) = List.filter (fun (x : A.stmt) -> match x.s with
    | A.FunctionDef { fname = n; _ } | A.ClassDef { cname = n; _ } -> List.mem n u.reachable | _ -> true) u.ast.body

(* Whether the program gives argparse an object to write the values to, or may: a second argument of parse_args, an action
   that it calls itself. What is not one of the plain uses counts as that *)
let gives_namespace (ast : A.module_) =
  let parses n = String.starts_with ~prefix:"parse_" n && String.ends_with ~suffix:"_args" n in
  let calls = Hashtbl.create 8 and found = ref false in
  every_stmt (fun x -> match x.s with
      | A.Expr { desc = A.Call ({ desc = A.Attribute (_, "add_argument"); loc }, _, _); _ } -> Hashtbl.replace calls loc ()
      | A.Assign (ts, _) -> List.iter (fun (t : A.expr) -> match t.desc with A.Attribute (_, "__call__") -> Hashtbl.replace calls t.loc () | _ -> ()) ts
      | _ -> ()) ast.body;
  exprs_in (fun e -> match e.desc with
      | A.Call ({ desc = A.Attribute (_, n); loc }, args, kws) when parses n ->
        if List.length args < 2 && not (List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args)
           && List.for_all (fun (k : A.keyword) -> k.arg = Some "args") kws then Hashtbl.replace calls loc ()
      (* (not `C.__call__ = f`, which calls nothing) *)
      | A.Attribute (_, "__call__") when not (Hashtbl.mem calls e.loc) -> found := true
      (* (by its name as a str: getattr(p, "parse_args")) *)
      | A.Constant (A.Str n) when parses n || n = "add_argument" || n = "__call__" -> found := true
      | _ -> ()) ast.body;
  exprs_in (fun e -> match e.desc with
      | A.Attribute (_, n) when (parses n || n = "add_argument") && not (Hashtbl.mem calls e.loc) -> found := true
      | _ -> ()) ast.body;
  !found

(* Whether the program may name an attribute, a function or a class in a way that is not seen: a name that is
   computed, the names of an object listed (Unreached). Nothing is known of such a program. A computed name of an attribute of an object
   (setattr(o, n, v), vars(o)) is followed: it is of the object's class (store_named, dict_of), or, where only solving tells that the object
   may be a class, Unreached.Open is raised then. *)
let why_open : string option ref = ref None   (* (of the last program asked about) *)
let names_computed (units : unit_in list) =
  Hashtbl.reset by_value;
  let source = !Syntax.Diag.file in
  Fun.protect ~finally:(fun () -> Syntax.Diag.file := source) @@ fun () ->
  try
    why_open := None;
    List.iter (fun (u : unit_in) ->
        Syntax.Diag.file := u.display;
        if u.std && List.mem u.py Types.own_names then ()
        else begin
          (* (snakehead.reflect finds methods and fields by names that may be computed) *)
          let use n = if not u.std && (n = "reflect" || String.starts_with ~prefix:"reflect." n || String.ends_with ~suffix:".reflect" n) then raise (Unreached.Open (Filename.basename u.display ^ ": snakehead.reflect")) in
          (* (getattr(o, n), hasattr(o, n) and setattr(o, n, v) are followed: read_named, store_named. What a standard module does so, it does
             to the objects that it is given: uses_of) *)
          let computed n (_ : A.expr list) l = if not (u.std || List.mem n [ "getattr"; "hasattr"; "setattr"; "delattr" ]) then
              Unreached.open_at (n ^ "() of a name that is computed") l in
          let dicts = Hashtbl.create 8 in
          if not u.std then exprs_in (fun e -> match e.desc with
              | A.Call ({ desc = A.Name "vars"; loc }, [ { desc = (A.Starred _); _ } ], _) -> ignore loc
              | A.Call ({ desc = A.Name ("vars" | "_dyn_vars_of" | "_dyn_vars_to_sort"); loc }, [ _ ], []) -> Hashtbl.replace dicts loc ()
              (* (dir() gives names alone: what is read by one is read by a getattr()) *)
              | A.Call ({ desc = A.Name "dir"; loc }, ([] | [ _ ]), []) | A.Call ({ desc = A.Name "locals"; loc }, [], []) | A.Call ({ desc = A.Name "globals"; loc }, [], []) -> Hashtbl.replace dicts loc ()
              | _ -> ()) u.ast.body;
          let listed n l = if n = "__dict__" || Hashtbl.mem dicts l then () else if not u.std || List.mem n [ "globals"; "locals"; "eval"; "exec"; "find_type" ] then Unreached.open_at (n ^ ", which names what an object or a module has") l in
          Unreached.with_rules ~computed ~listed (fun () ->
              List.iter (Unreached.stmt use (fun _ _ _ -> false) None) (reached_top u));
          (* (setattr as a value is called with who knows what) *)
          if not u.std then begin
            let called = Hashtbl.create 8 in
            exprs_in (fun e -> match e.desc with
                | A.Call ({ desc = A.Name _; loc }, _, _) -> Hashtbl.replace called loc ()
                | A.Call (f, args, kws) when as_built_in f args kws <> None -> Hashtbl.replace called f.loc ()
                | A.Call (f, [ _; n; _ ], []) when stores_by_object f && (match n.desc with A.Starred _ -> false | _ -> true) -> Hashtbl.replace called f.loc ()
                | _ -> ()) u.ast.body;
            exprs_in (fun e -> match e.desc with
                | A.Name ("getattr" | "setattr" | "hasattr") when not (Hashtbl.mem called e.loc) -> Hashtbl.replace by_value (u.cname, e.loc) ()
                | A.Name ("delattr" as n) when not (Hashtbl.mem called e.loc) -> Unreached.open_at (n ^ " as a value") e.loc
                | A.Attribute (_, ("__setattr__" | "__getattribute__" | "__delattr__")) when not (Hashtbl.mem called e.loc) -> Hashtbl.replace by_value (u.cname, e.loc) ()
                | _ -> ()) u.ast.body
          end
        end) units;
    false
  with Unreached.Open what -> why_open := Some what; true

(* The attributes that the code of the standard modules names of what may be an object given to them: not those of a module,
   of `self`, or of a parameter whose hint is a built-in type or a class of the module's own (one that is no Protocol) *)
let uses_of (u : unit_in) : uses =
  let reads = Hashtbl.create 64 and stores = Hashtbl.create 16 and reads_any = ref false and stores_any = ref false and holds = ref false in
      let known = Hashtbl.create 16 in
      let protocol (c : A.classdef) = List.exists (fun (b : A.expr) -> W.exists_expr (fun (e : A.expr) -> match e.desc with
          | A.Name "Protocol" | A.Attribute (_, "Protocol") -> true | _ -> false) b) c.bases in
      let classes = Hashtbl.create 16 in
      every_stmt (fun x -> match x.s with
          | A.Import als -> List.iter (fun (a : A.alias) -> Hashtbl.replace known (match a.asname with Some n -> n | None -> List.hd (String.split_on_char '.' a.aname)) ()) als
          | A.ClassDef c when not (protocol c) -> Hashtbl.replace classes c.cname ()
          | _ -> ()) u.ast.body;
      let rec certain (h : A.expr) = match h.desc with
        | A.Constant A.None_ -> true
        | A.Name n -> Hashtbl.mem classes n || List.mem n [ "int"; "float"; "bool"; "str"; "bytes"; "bytearray"; "list"; "dict"; "set"; "tuple"; "complex" ]
        | A.Subscript ({ desc = A.Name ("list" | "dict" | "set" | "tuple" | "frozenset"); _ }, _) -> true
        | A.BinOp (a, A.BitOr, b) -> certain a && certain b
        | A.Constant (A.Str text) -> (match W.parse_string_annotation h.loc text with
            | { desc = A.Constant (A.Str _); _ } -> false | x -> certain x | exception _ -> false)
        | _ -> false in
      let expr env e = every_expr (fun e -> match e.desc with
          | A.Attribute ({ desc = A.Name n; _ }, _) when Hashtbl.mem known n || List.mem n env -> ()
          | A.Attribute (_, n) -> Hashtbl.replace reads n ()
          | A.Call ({ desc = A.Name ("getattr" | "hasattr" | "delattr"); _ }, _ :: { desc = A.Constant (A.Str n); _ } :: _, _) -> Hashtbl.replace reads n ()
          | A.Call ({ desc = A.Name "setattr"; _ }, _ :: { desc = A.Constant (A.Str n); _ } :: _, _) -> Hashtbl.replace stores n ()
          | _ -> ()) e in
      (* (a store is into the module's own objects, but for a parameter that may be anything) *)
      let target open_ (t : A.expr) = every_expr (fun e -> match e.desc with
          | A.Attribute ({ desc = A.Name n; _ }, x) when List.mem n open_ -> Hashtbl.replace stores x ()
          | _ -> ()) t in
      let rec go ?(open_ = []) env in_cls (b : A.stmt list) = List.iter (fun (x : A.stmt) ->
          List.iter (expr env) (exprs_of x);
          match x.s with
          | A.Assign (ts, _) -> List.iter (target open_) ts
          | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) | A.For (t, _, _, _) -> target open_ t; List.iter (go ~open_ env in_cls) (W.blocks x)
          | A.FunctionDef d ->
            let ps = all_params d.fargs in
            let first = match ps with p :: _ when in_cls && not (List.exists (fun (e : A.expr) -> e.desc = A.Name "staticmethod") d.decorators) -> [ p.name ] | _ -> [] in
            let sure = first @ List.filter_map (fun (p : A.arg) -> match p.annotation with Some h when certain h -> Some p.name | _ -> None) ps in
            (* (a name that the body binds again is not the parameter's any more) *)
            let again = W.assigned_names d.body in
            let own = List.filter (fun n -> List.mem n first || not (Hashtbl.mem again n)) sure in
            let open_ = List.filter_map (fun (p : A.arg) -> if List.mem p.name sure then None else Some p.name) ps @ open_ in
            go ~open_ (own @ List.filter (fun n -> not (List.exists (fun (p : A.arg) -> p.name = n) ps) && not (Hashtbl.mem again n)) env) false d.body
          | A.ClassDef c -> go env true c.cbody
          | _ -> List.iter (go ~open_ env in_cls) (W.blocks x)) b in
      go [] false (reached_top u);
  (* (the special methods run once an object is made: made; an __init__ where a class is called) *)
  Hashtbl.filter_map_inplace (fun n () -> if special n then None else Some ()) reads;
  (* (names that it computes, but for the modules that do so to their own objects) *)
  if not (List.mem u.py Types.own_names) then begin
    let computed n _ _ = if n = "getattr" || n = "hasattr" || n = "attrgetter" || n = "methodcaller" then reads_any := true else (reads_any := true; stores_any := true) in
    Unreached.with_rules ~computed ~listed:(fun _ _ -> reads_any := true; stores_any := true) (fun () ->
        List.iter (Unreached.stmt ignore (fun _ _ _ -> false) None) (reached_top u))
  end;
  (* (whether what it is given may stay with it: a store into a variable of the module, or into a container or an object that one holds) *)
  let tops = binds u.ast.body in
  let rec root (e : A.expr) = match e.desc with A.Name n -> Some n | A.Attribute (x, _) | A.Subscript (x, _) -> root x | _ -> None in
  let of_top own e = match root e with Some n -> Hashtbl.mem tops n && not (Hashtbl.mem own n) | None -> false in
  let rec body own (b : A.stmt list) = List.iter (fun (x : A.stmt) ->
      let target (t : A.expr) = match t.desc with A.Attribute _ | A.Subscript _ -> if of_top own t then holds := true | _ -> () in
      (match x.s with
       | A.Assign (ts, _) -> List.iter target ts
       | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) -> target t
       | _ -> ());
      List.iter (every_expr (fun (e : A.expr) -> match e.desc with
          | A.Call ({ desc = A.Attribute (o, ("append" | "add" | "insert" | "extend" | "update" | "setdefault" | "appendleft" | "register" | "put")); _ }, _ :: _, _) when of_top own o -> holds := true
          | _ -> ())) (exprs_of x);
      match x.s with
      | A.FunctionDef d -> func d
      | A.ClassDef c -> classes c.cbody
      | _ -> List.iter (body own) (W.blocks x)) b
  and func (d : A.funcdef) =
    if W.global_decls d.body <> [] then holds := true;
    let own = binds ~imports:false d.body in
    List.iter (fun (a : A.arg) -> Hashtbl.replace own a.name ()) (all_params d.fargs);
    body own d.body
  and classes (b : A.stmt list) = List.iter (fun (x : A.stmt) -> match x.s with A.FunctionDef d -> func d | A.ClassDef c -> classes c.cbody | _ -> List.iter classes (W.blocks x)) b in
  List.iter (fun (x : A.stmt) -> match x.s with A.FunctionDef d -> func d | A.ClassDef c -> classes c.cbody | _ -> ()) (reached_top u);
  { reads; stores; reads_any = !reads_any; stores_any = !stores_any; holds = !holds }

(* What a class may have to say how it is copied *)
let copy_names = [ "__copy__"; "__deepcopy__"; "__reduce__"; "__reduce_ex__"; "__getstate__"; "__setstate__"; "__getnewargs__"; "__getnewargs_ex__"; "__getinitargs__" ]
let says_copies (u : unit_in) =
  let found = ref false in
  every_stmt (fun x -> match x.s with
      | A.FunctionDef d -> if List.mem d.fname copy_names then found := true
      | A.Import _ | A.ImportFrom _ -> ()
      | _ -> if List.exists (fun n -> List.mem n copy_names) (List.concat_map W.target_names (match x.s with A.Assign (ts, _) -> ts | A.AnnAssign (t, _, _, _) -> [ t ] | _ -> [])) then found := true) u.ast.body;
  exprs_in (fun e -> match e.desc with A.Attribute (_, n) when List.mem n copy_names -> found := true | _ -> ()) u.ast.body;
  !found

let uses_known : (string * int, A.module_ * uses) Hashtbl.t = Hashtbl.create 16
let uses_once (u : unit_in) = match Hashtbl.find_opt uses_known (u.path, List.length u.reachable) with
  | Some (ast, x) when ast == u.ast -> x
  | _ -> let x = uses_of u in Hashtbl.replace uses_known (u.path, List.length u.reachable) (u.ast, x); x

(* The standard modules whose objects may come to each of them: its own; those that import it, which may hand them on; those that it
   imports, and the ones these import, where they keep what they are given (contextlib puts a file into sys.stdout) *)
let feeders (units : unit_in list) uses =
  let std = List.filter (fun u -> u.std) units in
  let out = Hashtbl.create 16 in
  let importers n = List.filter_map (fun u -> if List.mem n u.deps then Some u.py else None) std in
  let imports n = match List.find_opt (fun u -> u.py = n) std with Some u -> List.filter (fun n -> Hashtbl.mem uses n) u.deps | None -> [] in
  let rec closure step seen = function
    | [] -> seen
    | n :: rest -> if List.mem n seen then closure step seen rest else closure step (n :: seen) (step n @ rest) in
  List.iter (fun u ->
      let below = List.filter (fun n -> n = u.py || (Hashtbl.find uses n).holds) (closure imports [] [ u.py ]) in
      Hashtbl.replace out u.py (closure importers [] below)) std;
  out

(* The modules that the compiler itself has the program's code call (_dyn_builtins): which calls do is not seen here *)
let unseen_calls (u : unit_in) = String.starts_with ~prefix:"_" u.py
let imported_by_program py = Hashtbl.fold (fun _ (v : unit_in) any -> any || (not v.std && List.mem py v.deps)) (s ()).units false

(* Whether an object of the standard module [m] may do something with what a method [n] of it is given, or what is stored into it under that
   name: a class of the module, or of one that it imports, has such a method, or its code says the name *)
let taking : (A.module_ * string * (string, unit) Hashtbl.t) list ref = ref []
let takes m n =
  let s = s () in
  special n || match Hashtbl.find_opt s.units m with
  | None -> true
  | Some u ->
    let names = match List.find_opt (fun (ast, p, _) -> ast == u.ast && p = u.path) !taking with
      | Some (_, _, t) -> t
      | None ->
        let t = Hashtbl.create 64 and seen = Hashtbl.create 8 in
        let rec of_module m = if not (Hashtbl.mem seen m) then begin
            Hashtbl.replace seen m ();
            match Hashtbl.find_opt s.units m with
            | None -> ()
            | Some u ->
              every_stmt (fun x -> match x.s with
                  | A.ClassDef c ->
                    List.iter (fun (x : A.stmt) -> match x.s with A.FunctionDef d -> Hashtbl.replace t d.fname () | _ -> ()) c.cbody;
                    Hashtbl.iter (fun n () -> Hashtbl.replace t n ()) (binds c.cbody)
                  | _ -> ()) u.ast.body;
              List.iter of_module u.deps
          end in
        of_module m;
        taking := (u.ast, u.path, t) :: !taking; t in
    let x = Hashtbl.find_opt s.uses m in
    Hashtbl.mem names n || (match x with Some x -> x.reads_any || Hashtbl.mem x.reads n | None -> true)

(* The classes of the program of which an object may come to the code of the standard module [py]: by what the program gives it and the
   modules that share with it, through what the objects and containers among that hold, and what the functions give back. None: any that is in a place that holds anything *)
let reach_of ?(through = false) py : (int, unit) Hashtbl.t option =
  let s = s () in
  let feeders = Option.value (Hashtbl.find_opt s.feeders py) ~default:[ py ] in
  let found = Hashtbl.create 8 and seen = Hashtbl.create 32 and modules = Hashtbl.create 4 in
  let exception Any in
  let anything () = if not through then raise Any in
  let whole a = match whole_atom a with Fn f -> Fn (fn_of f).orig | Bound (c, _, f) -> Bound (c, 0, (fn_of f).orig) | Bound_cls (c, f) -> Bound_cls (c, (fn_of f).orig) | a -> a in
  let all k = match Hashtbl.find_opt s.places k with Some p -> p.v | None -> none in
  let rec value = function Top -> anything () | Of x -> S.iter atom x
  and gone (g : gone) = if g.any then anything (); S.iter atom g.what
  (* (beside what the program's statements put into it: what may come there by another name of it, and from a module that has it too) *)
  and container g ks =
    let g = whole_site g in
    List.iter (fun k -> Option.iter gone (Hashtbl.find_opt s.put k)) ks;
    if Hashtbl.mem s.aliased g then (gone s.to_any; Hashtbl.iter (fun _ x -> gone x) s.to_named);
    Hashtbl.iter (fun m (x : gone) -> if m <> deep_copied && S.exists (function Lst h | St h | Dct h | Tup (h, _) | Tups h -> h = g | _ -> false) x.what then gone x) s.given
  and gives f =
    let f = fn_of f in
    if not f.ext then begin
      List.iter (fun id ->
          value (all (Ret id));
          if (fn_of id).gen then atom (Iter (given_by (fn_of id)))) (f.orig :: Hashtbl.fold (fun (m, _) i l -> if m = f.orig then i :: l else l) s.insts []);
      if s.raised.any then anything ();
      S.iter atom s.raised.what
    end
  and atom a =
    let a = whole a in
    if not (Hashtbl.mem seen a) then begin
      Hashtbl.replace seen a ();
      match a with
      | Obj (c, _) | Cls c ->
        let k = cls_of c in
        Hashtbl.replace found c ();
        if k.opaque then anything ();
        Hashtbl.iter (fun k (p : place) -> match k with Cattr (d, _) when List.mem d (cls_of c).mro -> value p.v | _ -> ()) (Hashtbl.copy s.places);
        (* (what the program's statements put into its fields; what a standard module that it came to did is among what that one is given) *)
        Hashtbl.iter (fun k g -> match k with Field (d, _, _) when d = c -> gone g | _ -> ()) (Hashtbl.copy s.put);
        if any_lib c && (s.lib_store_any || Hashtbl.length s.lib_stores > 0) then anything ();
        List.iter (fun m -> match Hashtbl.find_opt s.uses m with
            | Some x when (x.stores_any || Hashtbl.length x.stores > 0) && not (Hashtbl.mem modules m) -> module_ m
            | _ -> ()) (Option.value (Hashtbl.find_opt s.lib_of c) ~default:[]);
        if k.below_list then atom (Lst (own_items c 0)) else if is_named (Obj (c, 0)) then atom (as_list (Obj (c, 0)));
        List.iter (fun b -> Hashtbl.iter (fun _ m -> gives m) (cls_of b).methods) k.mro
      | Fn f | Bound (_, _, f) | Bound_cls (_, f) -> gives f
      | Lst g | St g | Iter g | Tups g -> container g [ Elem (whole_site g) ]
      | Dct g -> container g [ Dkey (whole_site g); Elem (whole_site g) ]
      | Tup (g, n) -> container g (List.init n (fun i -> Item (whole_site g, i)))
      | Meth (a, _) -> atom a
      | Int | Float | Bool | Str | Bytes | Barr | Arr _ | None_ | Range | Exc _ | Not_impl | Std _ -> ()
    end
  and module_ m =
    Hashtbl.replace modules m ();
    List.iter (fun m ->
        Option.iter gone (Hashtbl.find_opt s.given m);
        if Hashtbl.mem s.outs m then (gone s.to_any; Hashtbl.iter (fun n x -> if takes m n then gone x) s.to_named)) (Option.value (Hashtbl.find_opt s.feeders m) ~default:[ m ]) in
  try
    if List.exists (fun m -> match Hashtbl.find_opt s.units m with Some u -> unseen_calls u && imported_by_program m | None -> false) feeders then anything ();
    module_ py;
    for c = 0 to s.ncls - 1 do
      if List.exists (fun m -> m = "*" || List.mem m feeders) (cls_of c).above_std then begin
        Hashtbl.replace found c ();
        let k = cls_of c in
        if k.action then begin
          Hashtbl.iter (fun key (p : place) -> match key with
              | Field (d, _, n) when d = c && read_of_action n -> value p.v
              | Cattr (d, n) when List.mem d k.mro && read_of_action n -> value p.v
              | _ -> ()) (Hashtbl.copy s.places);
          List.iter (fun b -> Hashtbl.iter (fun n m -> if read_of_action n then gives m) (cls_of b).methods) k.mro
        end
      end
    done;
    Some found
  with Any -> None

(* The standard modules that some object of the program has come to, now: what their code names is asked of such from here on. Whether any is new *)
let note_only_read (units : unit_in list) =
  Hashtbl.reset only_read;
  List.iter (fun (u : unit_in) -> if not u.std then begin
      let reads (e : A.expr) = match e.desc with
        | A.Call ({ desc = A.Name ("vars" | "_dyn_vars_of" | "_dyn_vars_to_sort"); _ }, [ _ ], []) | A.Attribute (_, "__dict__") -> Hashtbl.replace only_read (u.cname, e.loc) ()
        | _ -> () in
      let bound = binds u.ast.body in
      exprs_in (fun e -> match e.desc with
          | A.Call (f, args, kws) ->
            List.iter (fun (k : A.keyword) -> if k.arg = None then reads k.value) kws;
            (match f.desc with
             | A.Name ("sorted" | "len" | "dict" | "print" | "list" | "tuple" | "set" | "str" | "repr" as n) when not (Hashtbl.mem bound n) -> List.iter reads args
             | A.Name ("json.dumps" | "json.dump" | "pprint.pprint") | A.Attribute ({ desc = A.Name ("json" | "pprint"); _ }, _) -> List.iter reads args
             | A.Attribute (d, ("items" | "keys" | "values" | "get" | "copy")) -> reads d
             | _ -> ())
          | A.Compare (_, [ (A.In | A.NotIn) ], [ d ]) -> reads d
          | A.ListComp (_, gs) | A.SetComp (_, gs) | A.GeneratorExp (_, gs) | A.DictComp (_, _, gs) -> List.iter (fun (g : A.comprehension) -> reads g.iter) gs
          | _ -> ()) u.ast.body;
      every_stmt (fun x -> match x.s with A.For (_, i, _, _) -> reads i | _ -> ()) u.ast.body
    end) units

(* Whether the program's text does nothing to argparse that the solver does not follow (adds_argument): `ArgumentParser(argument_default=x)`, a
   method of a parser as a value, one that is replaced or named in a text, a sys.exit() of the program's own, after which a wrong command line goes on *)
let plain_parsers (units : unit_in list) =
  let last n = match String.rindex_opt n '.' with Some i -> String.sub n (i + 1) (String.length n - i - 1) | None -> n in
  List.for_all (fun (u : unit_in) -> u.std || begin
      let ok = ref true and called = Hashtbl.create 8 in
      exprs_in (fun e -> match e.desc with
          | A.Call (f, args, kws) ->
            Hashtbl.replace called f.loc ();
            if List.exists (fun (k : A.keyword) -> k.arg = Some "argument_default" || k.arg = Some "prefix_chars") kws then ok := false;
            let name = match f.desc with A.Name n -> last n | A.Attribute (_, n) -> n | _ -> "" in
            (match args with _ :: { desc = A.Constant (A.Str "exit"); _ } :: _ when name <> "print" -> ok := false | _ -> ());
            if List.mem name [ "ArgumentParser"; "add_parser" ]
               && (List.compare_length_with args 6 > 0 || List.exists (fun (k : A.keyword) -> k.arg = None) kws
                   || List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args) then ok := false
          | A.Constant (A.Str t) ->
            if List.mem t [ "argument_default"; "prefix_chars"; "set_defaults"; "sys.exit" ] || String.starts_with ~prefix:"argparse." t then ok := false
          | _ -> ()) u.ast.body;
      exprs_in (fun e -> match e.desc with A.Attribute (_, "set_defaults") when not (Hashtbl.mem called e.loc) -> ok := false | _ -> ()) u.ast.body;
      every_stmt (fun x -> match x.s with
          | A.Assign (ts, _) -> List.iter (fun (t : A.expr) -> match t.desc with A.Attribute (_, "exit") -> ok := false | A.Name n when n = "sys.exit" -> ok := false | _ -> ()) ts
          | _ -> ()) u.ast.body;
      !ok end) units
let parsers_astray () =
  let s = s () in
  if Hashtbl.mem s.uses "argparse" then begin
    (* (argparse's own code is no function that is followed here: what it fills then is an object that is in a place that holds anything) *)
    let named p = List.exists (fun n -> p n) [ "parse_args"; "parse_known_args"; "parse_intermixed_args"; "parse_known_intermixed_args" ] in
    if s.parse_out || s.parser_out && (named (Hashtbl.mem s.wild_read) || named (fun n -> begins_so n s.any_reads || List.exists (fun (_, p) -> begins_with p n) s.only_reads)
                                       || Hashtbl.fold (fun m (x : uses) any -> any || m <> "argparse" && named (Hashtbl.mem x.reads)) s.uses false) then fills Top;
  end;
  if Hashtbl.mem s.uses "argparse" && empty (place (Parsed "*")).v then begin
    let holds n = match Hashtbl.find_opt s.places (Wild n) with Some p -> not (empty p.v) | None -> false in
    (* what stores into a parser or an action that may be anything, or takes a part of one *)
    if s.parser_out && (Hashtbl.mem s.stars (-1)
                        || List.exists holds [ "default"; "dest"; "type"; "nargs"; "const"; "required"; "option_strings"; "argument_default"; "prefix_chars"; "error"; "exit"; "parse_args"; "parse_known_args"; "_defaults"; "_registries" ]
                        || List.exists (Hashtbl.mem s.wild_read) [ "_defaults"; "_registries"; "_registry_set"; "_get_value"; "_get_values"; "_actions"; "_option_string_actions" ]) then unparsed ();
    if holds "exit" then unparsed ();
    (* a standard module that has a result, and stores into what it is given; one that adds arguments to a parser of the program's *)
    Hashtbl.iter (fun m (x : uses) ->
        if m <> "argparse" then begin
          (* (argparse gives none to another) *)
          let feeders = List.filter (fun f -> f <> "argparse") (Option.value (Hashtbl.find_opt s.feeders m) ~default:[ m ]) in
          let any f = match Hashtbl.find_opt s.given f with Some g -> g.any | None -> false in
          let has = List.exists (fun f -> Hashtbl.mem s.parsed_to f || s.parsed_out && any f || Hashtbl.mem s.outs f && (Hashtbl.mem s.parsed_to "" || s.parsed_out && (s.to_any.any || Hashtbl.fold (fun n (x : gone) any -> any || x.any && takes f n) s.to_named false))) feeders in
          if has then (if x.stores_any then unparsed () else Hashtbl.iter (fun n () -> add (Parsed n) Top) x.stores);
          if s.parser_out && Hashtbl.mem x.reads "add_argument" && List.exists any feeders then unparsed ()
        end) s.uses;
    (* a name that no statement seen gives a value *)
    let none_ = Hashtbl.fold (fun k (p : place) l -> match k with Parsed n when n <> "*" && not (String.starts_with ~prefix:"=" n || String.starts_with ~prefix:"+" n) && empty p.v -> k :: l | _ -> l) s.places [] in
    List.iter (fun k -> add k Top) none_
  end
let wake () =
  let s = s () in
  let classes = ref [] in
  let fresh = Hashtbl.fold (fun m _ l -> if Hashtbl.mem s.active m then l else
                               match reach_of m with
                               | None -> m :: l
                               | Some found ->
                                 (* (what argparse does with its actions is followed by itself: acts, lib_uses) *)
                                 Hashtbl.iter (fun c () ->
                                     let known = Option.value (Hashtbl.find_opt s.lib_of c) ~default:[] in
                                     if not (List.mem m known || m = "argparse" && (cls_of c).action) then begin
                                       if !why then prerr_endline (Printf.sprintf "flow: an object of %s may come to %s" (cls_of c).cdef.cname m);
                                       Hashtbl.replace s.lib_of c (m :: known);
                                       if not (List.mem c !classes) then classes := c :: !classes
                                     end) found;
                                 l) s.uses [] in
  List.iter (fun m ->
      Hashtbl.replace s.active m ();
      let x = Hashtbl.find s.uses m in
      if !why then begin
        let feeders = Option.value (Hashtbl.find_opt s.feeders m) ~default:[ m ] in
        let text (g : gone) = (if g.any then "anything " else "") ^ String.concat "," (List.map (fun a -> !shown_atom a) (S.elements g.what)) in
        prerr_endline (Printf.sprintf "flow: an object of the program may come to %s:%s%s" m
                         (String.concat "" (List.filter_map (fun f -> Option.map (fun g -> if g.any || not (S.is_empty g.what) then Printf.sprintf " %s is given %s;" f (text g) else "") (Hashtbl.find_opt s.given f)) feeders))
                         (match List.filter (Hashtbl.mem s.outs) feeders with [] -> "" | fs -> Printf.sprintf " what may be an object of %s is given %s" (String.concat ", " fs)
                             (text s.to_any ^ String.concat "" (Hashtbl.fold (fun n x l -> if List.exists (fun f -> takes f n) fs then Printf.sprintf " .%s(%s)" n (text x) :: l else l) s.to_named []))))
      end;
      Hashtbl.iter (fun n () -> Hashtbl.replace s.lib_reads n ()) x.reads;
      Hashtbl.iter (fun n () -> Hashtbl.replace s.lib_stores n ()) x.stores;
      if x.reads_any then s.lib_read_any <- true;
      if x.stores_any then s.lib_store_any <- true) fresh;
  if fresh <> [] then
    for c = 0 to s.ncls - 1 do if Hashtbl.mem s.left c || Hashtbl.mem s.strange c || (cls_of c).action then lib_uses c done;
  List.iter lib_uses !classes;
  fresh <> [] || !classes <> []

(* The program's sets: every module's top is run, then what it reaches until nothing changes *)
let solve1 ?(limit = max_int) (units : unit_in list) =
  why := Sys.getenv_opt "SNAKEHEAD_FLOW_WHY" <> None;
  Hashtbl.reset rebound_of; Hashtbl.reset fixed_params; Hashtbl.reset lone_of; find_derived units;
  let uses = Hashtbl.create 16 in
  List.iter (fun (u : unit_in) -> if u.std then Hashtbl.replace uses u.py (uses_once u)) units;
  let lib_reads = Hashtbl.create 64 and lib_stores = Hashtbl.create 16 in
  let s = { uses; feeders = feeders units uses; given = Hashtbl.create 8; outs = Hashtbl.create 8; parsed_out = false; parser_out = false; parsed_to = Hashtbl.create 4; dests = Hashtbl.create 8; parse_out = false; filled = Hashtbl.create 2; act_dests = Hashtbl.create 2; class_stars = Hashtbl.create 2; made_bare = lazy (List.exists (fun (u : unit_in) -> not u.std && begin let found = ref false in exprs_in (fun e -> match e.desc with A.Attribute (_, "__new__") | A.Constant (A.Str "__new__") -> found := true | _ -> ()) u.ast.body; !found end) units); to_any = { what = S.empty; any = false }; to_named = Hashtbl.create 32; raised = { what = S.empty; any = false }; put = Hashtbl.create 64; aliased = Hashtbl.create 16;
            active = Hashtbl.create 8; lib_of = Hashtbl.create 8; lib_read_any = false; lib_store_any = false; inert = Hashtbl.create 32; stars = Hashtbl.create 4; named_reads = Hashtbl.create 4; computed_at = Hashtbl.create 4; any_reads = []; any_dict = Hashtbl.create 4; only_reads = []; only_stores = []; only_dicts = []; globals_out = Hashtbl.create 2; catches = false;
            deep_copies = false; replaces = false; copied = false; lib_reads; lib_stores; copies_plainly = not (List.exists (fun (u : unit_in) -> not u.std && says_copies u) units); units = Hashtbl.create 16; by_cname = Hashtbl.create 16; tops = Hashtbl.create 16; places = Hashtbl.create 1024;
            fns = [||]; nfns = 0; fn_at = Hashtbl.create 256; classes = [||]; ncls = 0; cls_at = Hashtbl.create 64;
            sites = Hashtbl.create 256; nsites = 0; todo = Queue.create (); wild_read = Hashtbl.create 16; wild_stored = Hashtbl.create 16;
            made_as = Hashtbl.create 8; site_orig = Hashtbl.create 64; site_insts = Hashtbl.create 64; ctxs = Hashtbl.create 64; ctx_site = Hashtbl.create 64;
            cls_ctxs = Hashtbl.create 64; per_cls = Hashtbl.create 16; insts = Hashtbl.create 64; makes = Hashtbl.create 64; limit; values = Hashtbl.create 256; targets = Hashtbl.create 16; receivers = Hashtbl.create 256;
            leaky = Hashtbl.create 16; first_bound = Hashtbl.create 64; left = Hashtbl.create 16; any_called = false; all_index = false; any_index = false; gone_through = Hashtbl.create 4; mixed = Hashtbl.create 16; strangers = false; any_given = false; any_types = false; strange = Hashtbl.create 4; spread = Hashtbl.create 8; replaced = Hashtbl.create 4; deleted = Hashtbl.create 4; by_name = Hashtbl.create 4; class_names = Hashtbl.create 64;
            named = Hashtbl.create 64; methods_named = Hashtbl.create 64; sides = Hashtbl.create 16; positioned = Hashtbl.create 16; tags = Hashtbl.create 16; rests = Hashtbl.create 4; lone_given = Hashtbl.create 4; cur = -1; steps = 0 } in
  st := Some s;
  List.iter (fun (u : unit_in) ->
      Hashtbl.replace s.units u.py u; Hashtbl.replace s.by_cname u.cname u;
      let names = binds ~imports:false u.ast.body in
      let rec globals (b : A.stmt list) = List.iter (fun (x : A.stmt) -> match x.s with
          | A.FunctionDef d -> List.iter (fun (n, _) -> Hashtbl.replace names n ()) (W.global_decls d.body); globals d.body
          | A.ClassDef c -> globals c.cbody
          | _ -> List.iter globals (W.blocks x)) b in
      globals u.ast.body;
      List.iter (fun (x : A.stmt) -> match x.s with A.ClassDef c -> Hashtbl.replace s.class_names (u.cname, c.cname) () | _ -> ()) u.ast.body;
      List.iter (fun (x : A.stmt) ->
          let bound n = if not (Hashtbl.mem s.first_bound (u.cname, n)) then Hashtbl.replace s.first_bound (u.cname, n) x.sloc.line in
          match x.s with
          | A.FunctionDef d -> bound d.fname
          | A.ClassDef c -> bound c.cname
          | A.Assign (ts, _) -> List.iter (fun t -> List.iter bound (W.target_names t)) ts
          | A.AnnAssign (t, _, Some _, _) -> List.iter bound (W.target_names t)
          | _ -> ()) u.ast.body;
      Hashtbl.replace s.tops u.cname names) units;
  List.iter (fun (u : unit_in) ->
      let id = new_fn u { A.no_loc with line = -2 } (Module u.ast.body) "<module>" ~parent:None ~cls:None ~kind:Plain in
      reach id) units;
  if Hashtbl.mem uses "argparse" then note_only_read units;
  if Hashtbl.mem uses "argparse" && not (plain_parsers units) then unparsed ();
  let rec go () =
    while not (Queue.is_empty s.todo) do
      run_fn (Queue.pop s.todo)
    done;
    if wake () then go () else (parsers_astray (); if not (Queue.is_empty s.todo) then go ()) in
  go ();
  (* (what is stored into a class by a computed name, the objects of it and of those below have) *)
  if Hashtbl.length s.class_stars > 0 then begin
    for c = 0 to s.ncls - 1 do
      List.iter (fun b -> List.iter (fun p -> star c p (place (Cattr (b, "*" ^ p))).v) (Option.value (Hashtbl.find_opt s.class_stars b) ~default:[])) (cls_of c).mro
    done;
    Queue.clear s.todo;
    Array.iter (fun (f : fn) -> f.queued <- false) (Array.sub s.fns 0 s.nfns);
    Hashtbl.iter (fun k (p : place) -> match k with
        | Cattr (c, n) when n <> "" && n.[0] <> '*' -> (match class_later c n with Of x when S.is_empty x -> () | v -> p.v <- union p.v v)
        | _ -> ()) (Hashtbl.copy s.places)
  end;
  (* (what a store by a computed name may have put into the fields that have a name) *)
  let named = Hashtbl.fold (fun k _ l -> match k with Field (c, _, n) when n <> "" && n.[0] <> '*' -> (k, c, n) :: l | _ -> l) s.places [] in
  List.iter (fun (k, c, n) -> match named_later c n with
      | Of x when S.is_empty x -> ()
      | v -> let p = place k in p.v <- union p.v v) named;
  Hashtbl.iter (fun k _ -> match k with
      | Field (c, _, n) when n <> "" && n.[0] <> '*' && (Hashtbl.mem s.stars c || Hashtbl.mem s.stars (-1) && in_any c || Hashtbl.mem s.named_reads c || asked_by_any () && read_so c n && in_any c) -> Hashtbl.replace s.by_name n ()
      | _ -> ()) s.places;
  Hashtbl.iter (fun k v -> let p = place k in p.v <- union p.v v) s.lone_given

(* -- which objects are kept apart ------------------------------------------------------------ *)

let short n = match String.rindex_opt n '.' with Some i -> String.sub n (i + 1) (String.length n - i - 1) | None -> n
(* (an object of functools.partial is no function: Dynamic.function_makers) *)
let of_partial f = match (fn_of f).body with Lam ({ vararg = Some a; _ }, _) -> a.name = Dynamic.partial_args | _ -> false
let type_name = function
  | Int -> "int" | Float -> "float" | Bool -> "bool" | Str -> "str" | Bytes -> "bytes" | Barr -> "bytearray" | Arr _ -> "array" | None_ -> "NoneType" | Range -> "range"
  | Meth _ -> "builtin_function_or_method"
  | Exc n -> "!" ^ n | Not_impl -> "NotImplementedType" | Std (_, c) -> "~" ^ c   (* (as tests/flow/record.py names it) *)
  | Obj (c, _) -> short (cls_of c).cdef.cname
  | Cls _ -> "type"
  | Fn f when of_partial f -> "~partial"
  | Fn _ -> "function" | Bound _ | Bound_cls _ -> "method"
  | (Lst g | Dct g) when made_as g <> None -> Option.get (made_as g)
  | Lst _ -> "list" | Tup (g, _) when is_rest g -> "list" | Dct _ -> "dict" | St _ -> "set" | Tup _ | Tups _ -> "tuple" | Iter _ -> "<iterator>"

(* After a solving without contexts: the classes a field of which holds values of several types, itself or in
   the list, dict, set or tuple that it holds (a class used as a container, for one), the classes whose methods
   make objects of those, and the functions that make and give back such an object. A class is kept apart only
   where that can tell: contexts are the costly part. *)
let choose () =
  let s = s () in
  Hashtbl.reset split_classes; Hashtbl.reset split_fns; Hashtbl.reset split_passes; Hashtbl.reset passed;
  let rec wide depth v = match v with
    | Top -> true
    | Of x ->
      let x = S.remove None_ x in
      List.length (List.sort_uniq compare (List.map type_name (S.elements x))) > 1
      || (depth < 3 && S.exists (function
          | Lst g | St g | Iter g | Tups g -> wide (depth + 1) (place (Elem g)).v
          | Dct g -> wide (depth + 1) (place (Dkey g)).v || wide (depth + 1) (place (Elem g)).v
          | Tup (g, n) -> List.exists (fun i -> wide (depth + 1) (place (Item (g, i))).v) (List.init n Fun.id)
          | _ -> false) x) in
  let rec has_class (b : A.stmt list) = List.exists (fun (x : A.stmt) -> match x.s with
      | A.ClassDef _ -> true
      | A.FunctionDef d -> has_class d.body
      | _ -> List.exists has_class (W.blocks x)) b in
  let ok c = let k = cls_of c in not (Hashtbl.mem s.any_dict c || k.opaque || k.enum || (k.outside || k.action) || k.cu.std || has_class k.cdef.cbody) in
  let chosen = Hashtbl.create 16 in
  Hashtbl.iter (fun k (p : place) -> match k with Field (c, _, _) when ok c && wide 0 p.v -> Hashtbl.replace chosen c () | _ -> ()) s.places;
  for c = 0 to s.ncls - 1 do
    if ok c && (cls_of c).below_list && wide 0 (place (Elem (own_items c 0))).v then Hashtbl.replace chosen c ()
  done;
  let rec outer id = match (fn_of id).parent with Some p -> outer p | None -> id in
  let first = Hashtbl.copy chosen in
  Hashtbl.iter (fun (f, c) () ->
      if Hashtbl.mem first c then match (fn_of (outer f)).cls with Some d when ok d -> Hashtbl.replace chosen d () | _ -> ()) s.makes;
  (* (a class below one has its methods, which make the same) *)
  let below = List.filter (fun c -> ok c && List.exists (Hashtbl.mem chosen) (cls_of c).mro) (List.init s.ncls Fun.id) in
  List.iter (fun c -> Hashtbl.replace chosen c ()) below;
  Hashtbl.iter (fun c () -> let k = cls_of c in Hashtbl.replace split_classes (k.cu.cname, k.cloc) ()) chosen;
  Hashtbl.iter (fun (f, c) () ->
      let g = fn_of (outer f) in
      if Hashtbl.mem chosen c && g.id = f && (g.cls = None || g.kind = Static || g.kind = Class_method) && not (g.gen || g.ext || g.u.std)
         && (match g.body with Def d -> not (has_class d.body) | _ -> false)
         && (match (place (Ret f)).v with Of x -> S.mem (Obj (c, 0)) x | Top -> false) then
        Hashtbl.replace split_fns (g.u.cname, g.loc) ()) s.makes;
  (* (a function outside a class that is given such an object, or a part of one, and gives one back: `minimum(node)` of a tree's nodes) *)
  for id = 0 to s.nfns - 1 do
    let g = fn_of id in
    let of_chosen v = match v with Of x -> S.exists (function Obj (c, _) -> Hashtbl.mem chosen c | _ -> false) x | Top -> false in
    if g.orig = id && g.reached && g.cls = None && g.parent = None && not (g.gen || g.ext || g.u.std || g.as_value)
       && (match g.body with Def d -> not (has_class d.body) | _ -> false) && of_chosen (place (Ret id)).v
       && List.exists (fun (x : A.arg) -> of_chosen (place (Var (id, x.name))).v) (all_params (args_of g)) && not (Hashtbl.mem split_fns (g.u.cname, g.loc)) then begin
      Hashtbl.replace split_fns (g.u.cname, g.loc) ();
      Hashtbl.replace split_passes (g.u.cname, g.loc) ()
    end
  done

(* The sets of a solving with contexts, by the names of the program: a function's over its copies, a field's over
   the contexts of its class, a list's items over the copies of its place *)
let project () =
  let s = s () in
  let o g = match Hashtbl.find_opt s.site_orig g with Some o -> o | None -> g in
  let fo f = (fn_of f).orig in
  let rec atom = function
    | Meth (a, n) -> Meth (atom a, n)
    | Obj (c, _) -> Obj (c, 0) | Bound (c, _, f) -> Bound (c, 0, fo f) | Fn f -> Fn (fo f) | Bound_cls (c, f) -> Bound_cls (c, fo f)
    | Lst g -> Lst (o g) | Dct g -> Dct (o g) | St g -> St (o g) | Tup (g, n) -> Tup (o g, n) | Tups g -> Tups (o g) | Iter g -> Iter (o g)
    | a -> a in
  let key = function
    | Var (f, n) -> Var (fo f, n) | Ret f -> Ret (fo f) | Default (f, n) -> Default (fo f, n)
    | Field (c, _, n) -> Field (c, 0, n) | Elem g -> Elem (o g) | Dkey g -> Dkey (o g) | Item (g, i) -> Item (o g, i)
    | k -> k in
  let all = Hashtbl.fold (fun k (p : place) acc -> (k, p.v) :: acc) s.places [] in
  Hashtbl.reset s.places; Hashtbl.reset s.named;
  (* (from here on no set is of a context) *)
  Hashtbl.reset s.ctxs;
  List.iter (fun (k, v) -> let p = place (key k) in p.v <- union p.v (match v with Top -> Top | Of x -> Of (S.map atom x))) all;
  for id = 0 to s.nfns - 1 do
    let f = s.fns.(id) in
    if f.orig <> id then begin
      let g = s.fns.(f.orig) in
      g.reached <- g.reached || f.reached; g.opened <- g.opened || f.opened;
      g.as_value <- g.as_value || f.as_value; g.result_leaves <- g.result_leaves || f.result_leaves
    end
  done

let contexts () = Sys.getenv_opt "SNAKEHEAD_FLOW_CONTEXTS" <> Some "off"
let copies = ref 0
(* The sets without contexts, which the hints are of, and those with, which say what an object is where it is used *)
let plain_state : state option ref = ref None
let full_state : state option ref = ref None

(* What asks the sets while they are still apart (Class_copies) *)
let kept_apart : (unit_in list -> unit) ref = ref ignore

let solve (units : unit_in list) =
  let t0 = Sys.time () in
  Hashtbl.reset split_classes; Hashtbl.reset split_fns; Hashtbl.reset split_passes; Hashtbl.reset passed; copies := 0;
  solve1 units;
  plain_state := !st;
  if contexts () then begin
    choose ();
    if Hashtbl.length split_classes > 0 then begin
      let steps = (s ()).steps in
      try
        solve1 ~limit:(steps * 12 + 2000) units;
        copies := Hashtbl.length (s ()).insts;
        !kept_apart units;
        project ()
      with Too_much -> Hashtbl.reset split_classes; Hashtbl.reset split_fns; Hashtbl.reset split_passes; Hashtbl.reset passed; copies := -1; st := !plain_state
    end
  end;
  full_state := !st;
  (* (what is bound there is one of all that the local holds) *)
  Hashtbl.iter (fun at k -> Hashtbl.replace (s ()).values at (place k).v) (s ()).targets;
  seconds := Sys.time () -. t0

(* -- what was found, told ------------------------------------------------------------------- *)

(* The name CPython's type() has for a value *)
let set_text = function
  | Top -> "*"
  | Of s ->
    (* (a function of our library, which may be a class, a built-in or a kept object's method in CPython's: itertools.islice, random.choice) *)
    let shown = function Fn f when (fn_of f).u.std -> "library_function" | a -> type_name a in
    String.concat "," (List.sort_uniq compare (List.map shown (S.elements s)))

(* SNAKEHEAD_FLOW_SHOW=1: every name of the reached functions with its set, a line each, for the tests that
   compare them with what CPython holds there (tests/flow_test.py):
     v FILE LINE FUNCTION NAME <tab> types     a parameter or a local, by the def's file and first line
     r FILE LINE FUNCTION <tab> types          a result
     f CLASS NAME <tab> types                  a field, by the object's class
     g FILE NAME <tab> types                   a module's variable
     u FILE LINE FUNCTION                      a function that nothing reaches
     o CLASS <tab> *                           a class that is not followed
     f CLASS *TEXT <tab> types                 what a field holds whose name is computed and begins with the text
     w NAME <tab> types                        what a field of the name holds too, in whatever class *)
let show () =
  let s = s () in
  let lines = ref [] in
  let out fmt = Printf.ksprintf (fun l -> lines := l :: !lines) fmt in
  let file (u : unit_in) = Filename.basename u.path in
  (* (a copy of a function for a constant that a call gives it, Const_params, by the function's own name; the generator that has
     the body of an `async def` of a module, Coroutines, by the def's: an await may enter it with nothing calling the def) *)
  let own (f : fn) =
    let hidden = Syntax.Coroutines.hidden None "" in
    let n = if f.cls = None && String.starts_with ~prefix:hidden f.name
      then String.sub f.name (String.length hidden) (String.length f.name - String.length hidden) else f.name in
    if String.length n > 3 && String.sub n 0 3 = "$ov" then (match String.index_opt n '_' with Some i -> String.sub n (i + 1) (String.length n - i - 1) | None -> n) else n in
  (* (the line CPython has for a function: its first decorator's) *)
  let line (f : fn) = match f.body with
    | Def d -> List.fold_left (fun l (x : A.expr) -> min l x.loc.line) f.loc.line d.decorators
    | _ -> f.loc.line in
  for id = 0 to s.nfns - 1 do
    let f = s.fns.(id) in
    if f.orig <> id then ()
    else if f.reached && (match f.body with Module _ -> false | _ -> true) then
      Hashtbl.iter (fun n () -> ignore (place (Var (id, n)))) f.locals
    else if not f.reached && not f.ext && f.orig = id then out "u %s %d %s" (file f.u) (line f) f.name
  done;
  Hashtbl.iter (fun k (p : place) ->
      match k with
      | Var (id, n) when not (String.contains n '@') ->
        let f = s.fns.(id) in
        if f.reached && (match f.body with Module _ -> false | _ -> true) then out "v %s %d %s %s\t%s" (file f.u) (line f) (own f) n (set_text p.v)
      | Ret id ->
        let f = s.fns.(id) in
        if f.reached && (match f.body with Module _ -> false | _ -> true) then out "r %s %d %s\t%s" (file f.u) (line f) (own f) (if f.gen then "*" else set_text p.v)
      | Field (c, _, n) when not (empty p.v) -> out "f %s %s\t%s" (short (cls_of c).cdef.cname) n (set_text p.v)
      | Wild n when n.[0] = '*' -> if String.length n > 0 && not (empty p.v) then
          for c = 0 to s.ncls - 1 do if in_any c then out "f %s %s\t%s" (short (cls_of c).cdef.cname) n (set_text p.v) done
      | Wild n when n.[0] <> '<' && not (empty p.v) -> out "w %s\t%s" n (set_text p.v)
      | Glob (m, n) ->
        (match Hashtbl.fold (fun _ (u : unit_in) acc -> if u.cname = m then Some u else acc) s.units None with
         | Some u -> out "g %s %s\t%s" (file u) n (set_text p.v)
         | None -> ())
      | _ -> ()) (Hashtbl.copy s.places);
  for c = 0 to s.ncls - 1 do if s.classes.(c).opaque then out "o %s\t*" (short s.classes.(c).cdef.cname) done;
  (* (`A$2`, the second class A of a module: A) *)
  List.iter print_endline (List.sort compare (List.map Syntax.Redefined.written_name !lines));
  (* (the objects of the attributes and method calls, by what they can be: one class, one or None, up to four, more, anything) *)
  let n = Array.make 5 0 in
  Hashtbl.iter (fun _ v -> match v with
      | Top -> n.(4) <- n.(4) + 1
      | Of x ->
        let names = List.sort_uniq compare (List.map type_name (S.elements (S.remove None_ x))) in
        let i = match List.length names with 0 -> -1 | 1 -> if S.mem None_ x then 1 else 0 | 2 | 3 | 4 -> 2 | _ -> 3 in
        if i >= 0 then n.(i) <- n.(i) + 1) s.receivers;
  prerr_endline (Printf.sprintf "flow: objects of attributes and calls: %d of one type, %d of one or None, %d of two to four, %d of more, %d anything" n.(0) n.(1) n.(2) n.(3) n.(4));
  prerr_endline (Printf.sprintf "flow: %d classes kept apart, %d functions, %d copies of functions" (Hashtbl.length split_classes) (Hashtbl.length split_fns) !copies);
  prerr_endline (Printf.sprintf "flow: %d functions, %d reached, %d classes, %d places, %d runs of a body, %.3f s"
                   s.nfns (Array.fold_left (fun n (f : fn) -> if f.reached then n + 1 else n) 0 (Array.sub s.fns 0 s.nfns)) s.ncls (Hashtbl.length s.places) s.steps !seconds)
