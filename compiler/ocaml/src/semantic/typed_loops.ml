(* SPDX-License-Identifier: MIT *)
(* Inner loops of dynamic code written twice (docs/design/dynamic-speed.md, 5): with locals that have types,
   taken where the values that come into the loop have them, and as they are.

   The pass works on the syntax tree of a function of a dynamic module, so that the copy is ordinary typed code for
   everything after it, on both back ends. For

       while i < n: total += data[i] * k; i += 1

   it writes

       if <is int>(i) and <is int>(n) and <is bytes>(data) and ...:
           i' : int = i; ...
           while i' < n': ...<byte at>(data, i')...
           i = i'; ...
       else:
           the loop

   The kinds are found from what the loop does with its names; a wrong guess costs the copy, never a result. What
   has no kind stays the name it was, an Any, in the copy too. The copy's places are the loop's (Ast.copied). An
   error of the checker in a copy takes the copy away (refuse). *)
open Syntax
module A = Ast
module W = Ast_walk

type kind =
  | Int | Float | Bool
  | Bytes    (** a bytes or a bytearray that the loop only reads *)
  | Buffer   (** a bytearray that it stores into *)
  | Items of kind  (** a list that an Any holds by reference, with a hint's items (expected) *)
  | Text     (** (an item's alone) *)

let is_int = "<is int>" and is_float = "<is float>" and is_bool = "<is bool>" and is_bytes = "<is bytes>" and is_buffer = "<is bytearray>"
let byte_at = "<byte at>"
let holds_list = "<holds list>"   (* whether an Any holds a list by reference whose items are of the kind with this number *)
let item_kinds = [ ("int", Int); ("float", Float); ("bool", Bool); ("str", Text) ]
let number_of k = let rec at i = function (_, x) :: _ when x = k -> i | _ :: rest -> at (i + 1) rest | [] -> 0 in at 1 item_kinds

(* The lists whose hint was dropped, as a loaded module may set the name to one of its own (Dropped_hints): what the hint said of their items, a guess
   that is tested. `self.cells`, by the module's path and the attribute; and a variable. A loop that reads one is written twice whatever its size is. *)
let expected_attrs : (string * string, kind) Hashtbl.t = Hashtbl.create 8
let expected_names : (string * string, kind) Hashtbl.t = Hashtbl.create 8
(* ... the attributes that are numbers by a hint, which are read before the loop too; and the names of properties, whose reads run code. By the program *)
let number_attrs : (string * string, unit) Hashtbl.t = Hashtbl.create 8
let properties : (string, unit) Hashtbl.t = Hashtbl.create 8
let forget_expected () = List.iter Hashtbl.reset [ expected_attrs; expected_names ]; Hashtbl.reset number_attrs; Hashtbl.reset properties
(* What is asked of an Any for an int: a value of int itself, which a bool and an IntEnum's member are not, as they would come out of the
   loop as plain ints (Hir.AnyIs) *)
let just_int = Hir.TLiteral (Hir.TInt, [])
let tests = Hir.[ (is_int, TInt); (is_float, TFloat); (is_bool, TBool); (is_bytes, TBytes); (is_buffer, TByteArray) ]

(* Fewer operations on typed names than this gain less than the tests cost; a larger loop is written once *)
let least_operations = match Sys.getenv_opt "SNAKEHEAD_TYPED_LOOPS" with Some "all" -> 1 | _ -> 6
let most_nodes = 600

(* What the copies of a module may still have, in nodes, of [whole]: a sixth of the module, or a few loops of a small one, so that the
   compiler's time stays under one and a half times what it is without them. A third is kept for loops that are in another *)
let whole = ref 0 and room = ref 0
let start_module nodes = whole := max 600 (nodes / 6); room := !whole
let fits ~nested size = !room - size >= if nested then 0 else !whole / 3

(* (off for what tells of the program and not of its C++: check and annotate) *)
let enabled = ref (Sys.getenv_opt "SNAKEHEAD_TYPED_LOOPS" <> Some "0")

(* The loops written twice in this load of the program, and those that must not be: by the module's path and the lines *)
let made : (string * int * int, unit) Hashtbl.t = Hashtbl.create 16
let refused : (string * int * int, unit) Hashtbl.t = Hashtbl.create 16
let reset () = Hashtbl.reset made; Hashtbl.reset refused

(* An error at [l], in a copy: the loop is not written twice when the program is loaded again. False: not in one *)
let refuse (l : A.loc) =
  A.in_loop_copy l && begin
    let here = Hashtbl.fold (fun ((_, a, b) as k) () acc -> if a <= l.line && l.line <= b then k :: acc else acc) made [] in
    let here = if here = [] then Hashtbl.fold (fun k () acc -> k :: acc) made [] else here in
    let fresh = List.filter (fun k -> not (Hashtbl.mem refused k)) here in
    List.iter (fun k -> Hashtbl.replace refused k ()) fresh;
    fresh <> []
  end

(* A copy that the checker found an error in: the loop itself is checked in its place, and the program loaded again without the copy
   once all of it was looked at *)
let dropped = ref false
let is_refused (loop : A.stmt) = Hashtbl.fold (fun (_, a, b) () any -> any || (a = loop.sloc.line && b = loop.sloc.end_line)) refused false
(* the statement that chooses between a copy and its loop *)
let choice (s : A.stmt) = match s.s with
  | A.If (_, _, [ loop ]) when A.in_loop_copy s.sloc && not (A.in_loop_copy loop.sloc) -> Some loop
  | _ -> None

exception Not_here

let numeric = function Some (Int | Float) -> true | _ -> false

(* The kind of an expression's value, with the names' kinds [env]; None: any value. [plain n]: whether n is Python's own *)
let rec kind_of ~plain env (e : A.expr) : kind option =
  let k = kind_of ~plain env in
  let all_int = List.for_all (fun x -> k x = Some Int) and all_float = List.for_all (fun x -> k x = Some Float) in
  match e.desc with
  | A.Constant (A.Int _) -> Some Int
  | A.Constant (A.Float _) -> Some Float
  | A.Constant (A.Bool _) -> Some Bool
  | A.Name n -> env n
  | A.BinOp (a, op, b) -> (
    match (k a, op, k b) with
    | Some Int, (A.Add | A.Sub | A.Mult | A.FloorDiv | A.Mod | A.LShift | A.RShift | A.BitAnd | A.BitOr | A.BitXor), Some Int -> Some Int
    | x, A.Div, y when numeric x && numeric y -> Some Float
    | x, (A.Add | A.Sub | A.Mult | A.FloorDiv | A.Mod), y when numeric x && numeric y -> Some Float
    | _ -> None)
  | A.UnaryOp (A.Not, a) -> if k a <> None then Some Bool else None
  | A.UnaryOp (A.Invert, a) -> if k a = Some Int then Some Int else None
  | A.UnaryOp ((A.UAdd | A.USub), a) -> (match k a with (Some Int | Some Float) as x -> x | _ -> None)
  | A.Compare (a, ops, cs) ->
    if List.for_all (fun x -> numeric (k x)) (a :: cs) && List.for_all (function A.Eq | A.NotEq | A.Lt | A.LtE | A.Gt | A.GtE -> true | _ -> false) ops
    then Some Bool else None
  | A.BoolOp (_, xs) -> if List.for_all (fun x -> k x = Some Bool) xs then Some Bool else None
  | A.IfExp (_, a, b) -> if k a = k b then k a else None
  | A.Call ({ desc = A.Name n; _ }, _, []) when n = byte_at -> Some Int
  | A.Call ({ desc = A.Name n; _ }, args, []) when plain n -> (
    match (n, args) with
    | "len", [ { desc = A.Name g; _ } ] when (match env g with Some (Items _) -> true | _ -> false) -> Some Int
    | "int", [ x ] when numeric (k x) -> Some Int
    | "float", [ x ] when numeric (k x) -> Some Float
    | "abs", [ x ] when numeric (k x) -> k x
    | ("min" | "max"), _ :: _ :: _ when all_int args -> Some Int
    | ("min" | "max"), _ :: _ :: _ when all_float args -> Some Float
    | _ -> None)
  | A.Subscript ({ desc = A.Name g; _ }, i) -> (
    match env g with
    | Some (Bytes | Buffer) when k i = Some Int -> Some Int
    | Some (Items (Int | Float | Bool as item)) when k i = Some Int -> Some item
    | _ -> None)
  | _ -> None

(* The names that a statement binds, at any depth *)
let rec bound_names t (s : A.stmt) =
  let add n = Hashtbl.replace t n () in
  let arguments (a : A.arguments) =
    List.iter (fun (x : A.arg) -> add x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
  List.iter add (W.import_names s);
  Hashtbl.iter (fun n () -> add n) (W.assigned_names [ s ]);
  (match s.s with
   | A.FunctionDef f -> add f.fname; arguments f.fargs; List.iter (bound_names t) f.body
   | A.ClassDef c -> add c.cname; List.iter (bound_names t) c.cbody
   | A.Try (_, hs, _, _) -> List.iter (fun (h : A.handler) -> Option.iter add h.hname) hs
   | A.Match (_, cases) -> List.iter (fun (c : A.match_case) -> List.iter add (W.pattern_names c.pattern)) cases
   | _ -> ());
  match s.s with A.FunctionDef _ | A.ClassDef _ -> () | _ -> List.iter (List.iter (bound_names t)) (W.blocks s)

let literal (e : A.expr) = match e.desc with
  | A.Constant (A.Int _) | A.UnaryOp (_, { desc = A.Constant (A.Int _); _ }) -> true
  | _ -> false

(* What the statements of a loop are made of; Not_here: one that a copy is not made of *)
let rec check_stmt (s : A.stmt) =
  let e = check_expr and b = List.iter check_stmt in
  match s.s with
  | A.Assign (ts, v) -> List.iter e ts; e v
  | A.AugAssign (t, _, v) -> e t; e v
  | A.If (c, x, y) -> e c; b x; b y
  | A.Expr x -> e x
  | A.Return v -> Option.iter e v
  | A.Raise (x, y) -> Option.iter e x; Option.iter e y
  | A.Assert (x, y) -> e x; Option.iter e y
  | A.Pass | A.Break | A.Continue -> ()
  | _ -> raise Not_here
and check_expr (x : A.expr) =
  match x.desc with
  | A.Lambda _ | A.ListComp _ | A.SetComp _ | A.DictComp _ | A.GeneratorExp _ | A.NamedExpr _ | A.Yield _ | A.YieldFrom _ | A.Await _ -> raise Not_here
  | _ -> List.iter check_expr (W.children x)

let rec stmt_exprs (s : A.stmt) = W.own_exprs s @ List.concat_map (List.concat_map stmt_exprs) (W.blocks s)
let rec all_exprs (e : A.expr) = e :: List.concat_map all_exprs (W.children e)

let names_of es =
  let t = Hashtbl.create 16 in
  List.iter (fun (e : A.expr) -> match e.desc with A.Name n -> Hashtbl.replace t n () | _ -> ()) (List.concat_map all_exprs es);
  t

(* Every name that a statement speaks of, at any depth: in what it deletes, in the functions and classes defined in it *)
let rec all_names t (s : A.stmt) =
  let add n = Hashtbl.replace t n () in
  let e (x : A.expr) = List.iter (fun (y : A.expr) -> match y.desc with
      | A.Name n -> add n
      | A.Lambda (a, _) -> arguments t a
      | _ -> ()) (all_exprs x) in
  List.iter e (W.own_exprs s);
  (match s.s with
   | A.Delete ts -> List.iter e ts
   | A.Global ns | A.Nonlocal ns -> List.iter add ns
   | A.Import _ | A.ImportFrom _ -> List.iter add (W.import_names s)
   | A.FunctionDef f -> add f.fname; arguments t f.fargs; List.iter e f.decorators; List.iter (all_names t) f.body
   | A.ClassDef c ->
     add c.cname; List.iter e (c.bases @ c.cdecorators); List.iter (all_names t) c.cbody
   | A.Try (_, hs, _, _) -> List.iter (fun (h : A.handler) -> Option.iter add h.hname; Option.iter e h.htype) hs
   | A.Match (_, cases) -> List.iter (fun (c : A.match_case) -> List.iter add (W.pattern_names c.pattern)) cases
   | _ -> ());
  match s.s with A.FunctionDef _ | A.ClassDef _ -> () | _ -> List.iter (List.iter (all_names t)) (W.blocks s)
and arguments t (a : A.arguments) =
  List.iter (fun (x : A.arg) -> Hashtbl.replace t x.name ())
    (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg);
  List.iter (fun x -> Hashtbl.iter (fun n () -> Hashtbl.replace t n ()) (names_of [ x ])) (a.defaults @ List.filter_map Fun.id a.kw_defaults)

let rec targets (e : A.expr) = match e.desc with
  | A.Name n -> [ n ]
  | A.Tuple xs | A.List xs -> List.concat_map targets xs
  | A.Starred x -> targets x
  | _ -> []

(* -- one loop -- *)

type fn = {
  path : string;
  any : string -> bool;                  (* a local of the function that is an Any *)
  local : string -> bool;                (* a parameter or a local that nothing else shares *)
  plain : string -> bool;                (* a name that is Python's own *)
  bytes : bool;                          (* the module speaks of bytes: an indexed name may be one *)
  not_bytes : string -> bool;            (* a name that the function gives a list, a dict or a tuple *)
  outside : A.stmt -> string -> bool;    (* whether the function reads the name outside the loop *)
}

(* The names an iteration may read before it gives them a value *)
let live_in ~target (test : A.expr option) (body : A.stmt list) orelse =
  let live = Hashtbl.create 8 in
  let read bound (e : A.expr) = Hashtbl.iter (fun n () -> if not (List.mem n bound) then Hashtbl.replace live n ()) (names_of [ e ]) in
  let rec block bound = List.fold_left stmt bound
  and stmt bound (s : A.stmt) =
    match s.s with
    | A.Assign (ts, v) ->
      read bound v;
      List.iter (fun (t : A.expr) -> if targets t = [] then read bound t else List.iter (fun (x : A.expr) -> match x.desc with
          | A.Name _ | A.Tuple _ | A.List _ | A.Starred _ -> ()
          | _ -> read bound x) (all_exprs t)) ts;
      List.concat_map targets ts @ bound
    | A.AugAssign (t, _, v) -> read bound t; read bound v; bound
    | A.If (c, a, b) ->
      read bound c;
      let a = block bound a and b = block bound b in
      List.filter (fun n -> List.mem n b) a
    | _ -> List.iter (read bound) (W.own_exprs s); bound in
  Option.iter (read []) test;
  ignore (block target body);
  ignore (block [] orelse);
  live

(* The kind of the items of a list that [e] makes: Some None, of any, as there are none; None, it is not known, or it makes none *)
let made_items (e : A.expr) =
  let plain _ = true in
  let rec kind env (x : A.expr) = match x.desc with A.Constant (A.Str _) | A.JoinedStr _ -> Some Text | A.IfExp (_, a, b) when kind env a = kind env b -> kind env a | _ -> kind_of ~plain env x in
  let same env xs = match xs with
    | [] -> Some None
    | x :: rest -> (match kind env x with Some (Int | Float | Bool | Text) as k when List.for_all (fun y -> kind env y = k) rest -> Some k | _ -> None) in
  let none _ = None in
  match e.desc with
  | A.List xs -> same none xs
  | A.BinOp ({ desc = A.List xs; _ }, A.Mult, _) | A.BinOp (_, A.Mult, { desc = A.List xs; _ }) -> same none xs
  | A.Call ({ desc = A.Name "list"; _ }, [], []) -> Some None
  | A.Call ({ desc = A.Name "list"; _ }, [ { desc = A.Call ({ desc = A.Name "range"; _ }, _, _); _ } ], []) -> Some (Some Int)
  | _ -> None
(* Whether it makes a list, which nothing else has *)
let makes_list (e : A.expr) = match e.desc with
  | A.List _ | A.ListComp _ | A.BinOp ({ desc = A.List _; _ }, A.Mult, _) | A.BinOp (_, A.Mult, { desc = A.List _; _ })
  | A.Call ({ desc = A.Name ("list" | "sorted"); _ }, _, _) | A.Subscript (_, { desc = A.Slice _; _ }) -> true
  | _ -> false
let typed_list = "<typed list>"   (* a list that nothing else has: by reference, as one of items of the kind with this number, where all of them are *)

(* [e] with [f] of each of its parts *)
let one_level ?(at = Fun.id) f (e : A.expr) =
  (* (Ctxmgr.map_expr goes to the leaves: one level of it) *)
  let l = List.map f in
  let desc = match e.desc with
    | A.BoolOp (o, xs) -> A.BoolOp (o, l xs)
    | A.BinOp (a, o, b) -> let a = f a in A.BinOp (a, o, f b)
    | A.UnaryOp (o, a) -> A.UnaryOp (o, f a)
    | A.IfExp (a, b, c) -> let a = f a in let b = f b in A.IfExp (a, b, f c)
    | A.Dict (ks, vs) -> A.Dict (List.map (Option.map f) ks, l vs)
    | A.Set xs -> A.Set (l xs)
    | A.Compare (a, os, cs) -> A.Compare (f a, os, l cs)
    | A.Call (g, args, kws) -> A.Call (f g, l args, List.map (fun (k : A.keyword) -> { k with value = f k.value; kloc = at k.kloc }) kws)
    | A.FormattedValue (v, c, s) -> A.FormattedValue (f v, c, Option.map f s)
    | A.JoinedStr xs -> A.JoinedStr (l xs)
    | A.Attribute (a, n) -> A.Attribute (f a, n)
    | A.Subscript (a, b) -> let a = f a in A.Subscript (a, f b)
    | A.Starred a -> A.Starred (f a)
    | A.List xs -> A.List (l xs)
    | A.Tuple xs -> A.Tuple (l xs)
    | A.Slice (a, b, c) -> let o = Option.map f in A.Slice (o a, o b, o c)
    | d -> d in
  { e with desc }

(* An attribute that a hint in the module says is a number or such a list: a field, whose reads and stores run no code *)
let own_attr fn n = not (Hashtbl.mem properties n) && (Hashtbl.mem number_attrs (fn.path, n) || Hashtbl.mem expected_attrs (fn.path, n))

(* A loop that reads `self.cells` and the like: with a name of its own for each, [named], which is given before it. Not_here: there is none, or the loop may
   run code that sets one anew, or has what is not understood *)
let with_lists fn (loop : A.stmt) =
  let named : (string, A.expr) Hashtbl.t = Hashtbl.create 4 and lists = Hashtbl.create 4 in
  let rec blocks (s : A.stmt) = s :: List.concat_map (List.concat_map blocks) (W.blocks s) in
  let all = blocks loop in
  let bound = Hashtbl.create 8 and stored = Hashtbl.create 8 in
  let rec target (t : A.expr) = match t.desc with
    | A.Name n -> Hashtbl.replace bound n ()
    | A.Tuple xs | A.List xs -> List.iter target xs
    | A.Attribute (_, n) -> Hashtbl.replace stored n ()
    | A.Subscript _ -> ()
    | _ -> raise Not_here in
  List.iter (fun (s : A.stmt) -> match s.s with
      | A.Assign (ts, _) -> List.iter target ts
      | A.AugAssign (t, _, _) -> target t
      | A.For (t, _, _, _) -> target t
      | _ -> ()) all;
  let sure = match loop.s with A.For (_, it, _, _) -> [ it ] | A.While (c, _, _) -> [ c ] | _ -> [] in
  (* (and the statements that a loop which runs begins with, up to one that may not run to its end) *)
  let sure = sure @ match loop.s with
    | A.For (_, { desc = A.Call ({ desc = A.Name "range"; _ }, [ { desc = A.Constant (A.Int n); _ } ], []); _ }, body, _) when String.length n > 0 && n <> "0" && n.[0] <> '-' ->
      let rec first = function
        | ({ A.s = A.Assign _ | A.AugAssign _ | A.Expr _; _ } as s) :: rest -> List.filter (fun (e : A.expr) -> not (W.exists_expr (fun x -> match x.desc with A.IfExp _ | A.BoolOp _ -> true | _ -> false) e)) (W.own_exprs s) @ first rest
        | _ -> [] in
      first body
    | _ -> [] in
  let in_sure e = List.exists (W.exists_expr (fun x -> x == e)) sure in
  let free r = not (Hashtbl.mem bound r) in
  let rename (e : A.expr) = match e.desc with
    | A.Attribute ({ desc = A.Name r; _ }, n) when free r && not (Hashtbl.mem stored n || Hashtbl.mem properties n) && (r = "self" && fn.local r || in_sure e) ->
      let list = Hashtbl.find_opt expected_attrs (fn.path, n) in
      if list <> None || (r = "self" && Hashtbl.mem number_attrs (fn.path, n)) then begin
        let own = r ^ "." ^ n in
        Hashtbl.replace named own e;
        Option.iter (fun k -> Hashtbl.replace lists own k) list;
        Some { e with desc = A.Name own }
      end else None
    | A.Name n when free n && fn.local n && Hashtbl.mem expected_names (fn.path, n) -> Hashtbl.replace lists n (Hashtbl.find expected_names (fn.path, n)); None
    | _ -> None in
  let rec ex (e : A.expr) = match rename e with Some e -> e | None -> one_level ex e in
  let rec st (s : A.stmt) =
    let b = List.map st in
    { s with s = (match s.s with
          | A.Assign (ts, v) -> A.Assign (List.map ex ts, ex v)
          | A.AugAssign (t, op, v) -> A.AugAssign (ex t, op, ex v)
          | A.If (c, x, y) -> A.If (ex c, b x, b y)
          | A.For (t, it, x, y) -> A.For (ex t, ex it, b x, b y)
          | A.While (c, x, y) -> A.While (ex c, b x, b y)
          | A.Expr e -> A.Expr (ex e)
          | A.Return v -> A.Return (Option.map ex v)
          | A.Pass | A.Break | A.Continue as d -> d
          | _ -> raise Not_here) } in
  let made = st loop in
  if Hashtbl.length lists = 0 then raise Not_here;
  (* (an attribute read still is an object's own, a call one that runs no code of the program) *)
  let list_of (e : A.expr) = match e.desc with A.Name n -> Hashtbl.mem lists n | _ -> false in
  List.iter (fun (s : A.stmt) -> List.iter (fun e -> List.iter (fun (e : A.expr) -> match e.desc with
      | A.Call ({ desc = A.Name n; _ }, _, []) when fn.plain n && List.mem n [ "len"; "range"; "min"; "max"; "abs"; "int"; "float"; "bool" ] -> ()
      | A.Call ({ desc = A.Attribute (l, "append"); _ }, [ _ ], []) when list_of l -> ()
      | A.Call _ -> raise Not_here
      | A.Attribute (l, "append") when list_of l -> ()
      | A.Attribute ({ desc = A.Name "self"; _ }, n) when fn.local "self" && free "self" && own_attr fn n -> ()
      | A.Attribute _ -> raise Not_here
      | _ -> ()) (all_exprs e)) (W.own_exprs s)) (blocks made);
  (made, named, lists)

let copy fn ~sure ~nested (loop : A.stmt) : A.stmt option =
  let original = loop in
  let loop, named, lists = match with_lists fn loop with
    | x -> x
    | exception Not_here -> (loop, Hashtbl.create 1, Hashtbl.create 1) in
  let fn = if Hashtbl.length named = 0 then fn else
      { fn with local = (fun n -> Hashtbl.mem named n || fn.local n); any = (fun n -> Hashtbl.mem named n || fn.any n); outside = (fun _ -> fn.outside original) } in
  let sure = Hashtbl.fold (fun n _ acc -> n :: acc) named sure in
  let target, iter, body, orelse = match loop.s with
    | A.For (t, it, b, o) -> (Some t, it, b, o)
    | A.While (c, b, o) -> (None, c, b, o)
    | _ -> raise Not_here in
  Option.iter check_expr target; check_expr iter; List.iter check_stmt body; List.iter check_stmt orelse;
  let exprs = List.concat_map all_exprs (Option.to_list target @ [ iter ] @ List.concat_map stmt_exprs (body @ orelse)) in
  let size = List.length exprs in
  if size > most_nodes || not (fits ~nested size) then raise Not_here;
  let bound_by_for = match target with Some t -> targets t | None -> [] in
  let live = live_in ~target:bound_by_for (if target = None then Some iter else None) body orelse in
  (match target with Some _ -> Hashtbl.iter (fun n () -> Hashtbl.replace live n ()) (names_of [ iter ]) | None -> ());
  (* what assigns each name in the loop: a value, or nothing known *)
  let sets : (string, A.expr option) Hashtbl.t = Hashtbl.create 16 in
  let rec note (s : A.stmt) =
    (match s.s with
     | A.Assign (ts, v) -> List.iter (fun (t : A.expr) -> match t.desc with
         | A.Name n -> Hashtbl.add sets n (Some v)
         | A.Tuple xs -> (match v.desc with
             | A.Tuple vs when List.length vs = List.length xs && List.for_all (fun (x : A.expr) -> match x.desc with A.Name _ -> true | _ -> false) xs ->
               List.iter2 (fun t v -> List.iter (fun n -> Hashtbl.add sets n (Some v)) (targets t)) xs vs
             | _ -> List.iter (fun n -> Hashtbl.add sets n None) (targets t))
         | _ -> List.iter (fun n -> Hashtbl.add sets n None) (targets t)) ts
     | A.AugAssign (({ desc = A.Name n; _ } as t), op, v) -> Hashtbl.add sets n (Some { t with desc = A.BinOp (t, op, v) })
     | _ -> ());
    List.iter (List.iter note) (W.blocks s) in
  List.iter note (body @ orelse);
  let range_args = match (target, iter.desc) with
    | Some { desc = A.Name _; _ }, A.Call ({ desc = A.Name "range"; _ }, args, []) when fn.plain "range" && args <> [] -> Some args
    | _ -> None in
  let assigned n = List.mem n bound_by_for || Hashtbl.mem sets n in
  let kinds : (string, kind) Hashtbl.t = Hashtbl.create 16 and barred = Hashtbl.create 16 in
  let may n = fn.local n && not (Hashtbl.mem barred n) && (not (Hashtbl.mem live n) || List.mem n sure) in
  let env n = if may n then Hashtbl.find_opt kinds n else None in
  let kind = kind_of ~plain:fn.plain env in
  let changed = ref true in
  let want n k = if may n && not (Hashtbl.mem kinds n) then (Hashtbl.replace kinds n k; changed := true) in
  let want_e (e : A.expr) k = match e.desc with A.Name n -> want n k | _ -> () in
  (* names that are indexed with a number each time, and used in no other way, may be bytes *)
  let indexed = Hashtbl.create 8 in
  if fn.bytes then begin
    let count = Hashtbl.create 16 and add t n = Hashtbl.replace t n (1 + Option.value (Hashtbl.find_opt t n) ~default:0) in
    let subs = Hashtbl.create 16 and varied = Hashtbl.create 16 and kept = Hashtbl.create 16 in
    let rec stores (s : A.stmt) =
      (match s.s with
       | A.Assign (ts, _) -> List.iter (fun (t : A.expr) -> match t.desc with A.Subscript ({ desc = A.Name n; _ }, _) -> Hashtbl.replace kept n () | _ -> ()) ts
       | A.AugAssign ({ desc = A.Subscript ({ desc = A.Name n; _ }, _); _ }, _, _) -> Hashtbl.replace kept n ()
       | _ -> ());
      List.iter (List.iter stores) (W.blocks s) in
    List.iter stores body;
    List.iter (fun (e : A.expr) ->
        match e.desc with
        | A.Name n -> add count n
        | A.Subscript ({ desc = A.Name n; _ }, i) ->
          (match i.desc with
           | A.Name _ | A.BinOp _ | A.Call _ -> add subs n; Hashtbl.replace varied n ()
           | A.Constant (A.Int _) -> add subs n
           | _ -> ())
        | _ -> ()) exprs;
    Hashtbl.iter (fun n c ->
        if Hashtbl.find_opt count n = Some c && Hashtbl.mem varied n && not (assigned n) && not (fn.not_bytes n) then
          Hashtbl.replace indexed n (if Hashtbl.mem kept n then Buffer else Bytes)) subs
  end;
  Hashtbl.iter want indexed;
  Hashtbl.iter (fun n k -> want n (Items k)) lists;
  (* (x op= y says what x op y does) *)
  let steps = Hashtbl.fold (fun _ v acc -> match v with Some ({ A.desc = A.BinOp _; _ } as e) when not (List.memq e exprs) -> e :: acc | _ -> acc) sets [] in
  (* The evidence, the surest first: what is shifted, masked or an index is an int, and so is what such a name is made of; then what
     meets a float; then what meets an int, or is compared with one; at last what only literals say *)
  let arithmetic = function A.Add | A.Sub | A.Mult | A.FloorDiv | A.Mod -> true | _ -> false in
  let rec ints (e : A.expr) = match e.desc with
    | A.Name n -> want n Int
    | A.BinOp (a, op, b) when arithmetic op -> ints a; ints b
    | A.UnaryOp ((A.USub | A.UAdd), a) -> ints a
    | A.IfExp (_, a, b) -> ints a; ints b
    | _ -> () in
  let all_sets = Hashtbl.fold (fun n v acc -> (n, v) :: acc) sets [] in
  let surest () =
    List.iter (fun (e : A.expr) ->
        match e.desc with
        | A.BinOp (a, (A.LShift | A.RShift | A.BitAnd | A.BitOr | A.BitXor), b) -> ints a; ints b
        | A.UnaryOp (A.Invert, a) -> ints a
        | A.Subscript ({ desc = A.Name g; _ }, i) when (match env g with Some (Bytes | Buffer | Items _) -> true | _ -> false) -> ints i
        | _ -> ()) (steps @ exprs);
    Option.iter (fun args ->
        List.iter ints args;
        if List.for_all (fun a -> kind a = Some Int) args then List.iter (fun n -> want n Int) bound_by_for) range_args;
    (match (target, iter.desc) with
     | Some { desc = A.Name n; _ }, A.Name g when env g = Some Bytes -> want n Int
     | Some { desc = A.Name n; _ }, A.Name g -> (match env g with Some (Items k) when k <> Text || not (Hashtbl.mem live n || Hashtbl.mem sets n) -> want n k | _ -> ())
     | _ -> ());
    List.iter (fun (n, v) -> Option.iter (fun v -> match (kind v, env n) with
        | Some (Int | Float | Bool as k), _ -> if not (literal v) then want n k
        | _, Some Int -> ints v
        | _ -> ()) v) all_sets in
  let meets k ~literals () =
    let sided x y = if kind y = Some k && (literals || not (literal y)) then want_e x k in
    List.iter (fun (e : A.expr) ->
        match e.desc with
        | A.BinOp (a, op, b) when arithmetic op || (op = A.Div && k = Float) -> sided a b; sided b a
        | A.Compare (a, _, cs) when k = Int || literals ->
          let xs = a :: cs in
          if List.exists (fun x -> kind x = Some k && (literals || not (literal x))) xs then List.iter (fun x -> want_e x k) xs
        | _ -> ()) (steps @ exprs) in
  let settle f = changed := true; while !changed do changed := false; f () done in
  settle surest;
  let floats () = surest (); meets Float ~literals:true () in
  settle floats;
  let others () = floats (); meets Int ~literals:false () in
  settle others;
  settle (fun () -> others (); if Hashtbl.length kinds > 0 then meets Int ~literals:true ();
           List.iter (fun (n, v) -> Option.iter (fun v -> match kind v with Some k when literal v -> want n k | _ -> ()) v) all_sets);
  (* every assignment gives the kind, or the name has none; so for the names that need a kind of another *)
  let bar n = Hashtbl.replace barred n (); changed := true in
  let verify () =
    List.iter (fun (n, v) -> match env n with
        | None -> ()
        | Some k -> (match v with
            | None -> bar n
            | Some v when kind v <> Some k -> bar n
            | _ -> ())) (Hashtbl.fold (fun n v acc -> (n, v) :: acc) sets []);
    List.iter (fun n -> match env n with
        | None -> ()
        | Some k ->
          let given = match range_args with
            | Some args when List.for_all (fun a -> kind a = Some Int) args -> Some Int
            | Some _ -> None
            | None -> (match (target, iter.desc) with
                | Some { desc = A.Name _; _ }, A.Name g -> (match env g with Some Bytes -> Some Int | Some (Items k) -> Some k | _ -> None)
                | _ -> None) in
          if given <> Some k then bar n) bound_by_for;
    (* a bytearray takes ints at ints; bytes that are never read at an int are not asked for *)
    let used = Hashtbl.create 8 in
    let rec stored (s : A.stmt) =
      let place (t : A.expr) v = match t.desc with
        | A.Subscript ({ desc = A.Name g; _ }, i) when env g = Some Buffer -> if kind i <> Some Int || kind v <> Some Int then bar g else Hashtbl.replace used g ()
        | _ -> () in
      (match s.s with
       | A.Assign (ts, v) -> List.iter (fun t -> place t v) ts
       | A.AugAssign (t, op, v) -> place t { t with desc = A.BinOp (t, op, v) }
       | _ -> ());
      List.iter (List.iter stored) (W.blocks s) in
    List.iter stored body;
    List.iter (fun (e : A.expr) -> match e.desc with
        | A.Subscript ({ desc = A.Name g; _ }, i) when (env g = Some Buffer || env g = Some Bytes) && kind i = Some Int -> Hashtbl.replace used g ()
        | _ -> ()) exprs;
    (match iter.desc with A.Name g when target <> None -> Hashtbl.replace used g () | _ -> ());
    Hashtbl.iter (fun n k -> if (k = Bytes || k = Buffer) && env n <> None && not (Hashtbl.mem used n) then bar n) (Hashtbl.copy kinds) in
  settle verify;
  (* (with a list: what the loop does runs no code of the program, which could set its name anew, and stores what the hint says) *)
  if Hashtbl.length lists > 0 then begin
    let kind (e : A.expr) =
      let text (x : A.expr) = match x.desc with A.Constant (A.Str _) -> true | _ -> kind x = Some Text in
      match e.desc with
      | A.Constant (A.Str _) -> Some Text
      | A.Compare (a, ops, cs) when List.for_all text (a :: cs) && List.for_all (function A.Eq | A.NotEq | A.Lt | A.LtE | A.Gt | A.GtE -> true | _ -> false) ops -> Some Bool
      | A.Subscript ({ desc = A.Name g; _ }, i) when env g = Some (Items Text) && kind i = Some Int -> Some Text
      | _ -> kind e in
    let has e = match kind e with Some (Int | Float | Bool) -> true | _ -> false in
    let rec value (e : A.expr) = match e.desc with
      | A.Name _ | A.Constant _ -> ()
      | A.Attribute (o, _) -> value o
      | A.BinOp (a, _, b) -> if not (has a && has b) then raise Not_here; value a; value b
      | A.UnaryOp (_, a) -> if not (has a) then raise Not_here; value a
      | A.Compare (a, _, cs) -> if not (has e) then raise Not_here; List.iter value (a :: cs)
      | A.BoolOp (_, xs) -> if not (List.for_all has xs) then raise Not_here; List.iter value xs
      | A.IfExp (c, a, b) -> if not (has c) then raise Not_here; List.iter value [ c; a; b ]
      | A.Subscript (({ desc = A.Name g; _ }), i) when (match env g with Some (Items _ | Bytes | Buffer) -> true | _ -> false) && kind i = Some Int -> value i
      | A.Call ({ desc = A.Attribute ({ desc = A.Name g; _ }, _); _ }, [ x ], []) when (match env g with Some (Items k) -> kind x = Some k | _ -> false) -> value x
      | A.Call ({ desc = A.Name "len"; _ }, [ { desc = A.Name g; _ } ], []) when (match env g with Some (Items _) -> true | _ -> false) -> ()
      | A.Call ({ desc = A.Name _; _ }, xs, []) -> if not (List.for_all has xs) then raise Not_here; List.iter value xs
      | _ -> raise Not_here in
    let store (t : A.expr) v = match t.desc with
      | A.Name _ -> ()
      | A.Attribute ({ desc = A.Name "self"; _ }, n) when own_attr fn n -> ()
      | A.Subscript ({ desc = A.Name g; _ }, i) -> (match env g with Some (Items k) when kind i = Some Int && kind v = Some k -> value i | Some Buffer -> value i | _ -> raise Not_here)
      | _ -> raise Not_here in
    let rec quiet (s : A.stmt) =
      let b = List.iter quiet in
      match s.s with
      | A.Assign (ts, v) -> value v; List.iter (fun t -> store t v) ts
      | A.AugAssign (t, op, v) -> let v = { t with A.desc = A.BinOp (t, op, v) } in value v; store t v
      | A.If (c, x, y) -> if not (has c) then raise Not_here; value c; b x; b y
      | A.Expr e | A.Return (Some e) -> value e
      | A.Return None | A.Pass | A.Break | A.Continue -> ()
      | _ -> raise Not_here in
    List.iter quiet (body @ orelse);
    (match target, iter.desc with
     | Some _, A.Name g when (match env g with Some (Items _) -> true | _ -> false) -> ()
     | Some _, A.Call ({ desc = A.Name "range"; _ }, args, []) -> List.iter (fun a -> if not (has a) then raise Not_here; value a) args
     | None, _ -> if not (has iter) then raise Not_here; value iter
     | _ -> raise Not_here);
    if not (List.exists (fun n -> match env n with Some (Items _) -> true | _ -> false) (Hashtbl.fold (fun n _ acc -> n :: acc) lists [])) then raise Not_here
  end;
  let typed = List.filter (fun n -> env n <> None) (List.sort compare (Hashtbl.fold (fun n _ acc -> n :: acc) kinds [])) in
  let typed_expr e = kind e <> None in
  let operations = List.length (List.filter (fun (e : A.expr) -> match e.desc with
      | A.BinOp (a, _, b) -> typed_expr a && typed_expr b
      | A.Compare (a, _, cs) -> List.for_all typed_expr (a :: cs)
      | A.Subscript _ -> typed_expr e
      | _ -> false) exprs)
    + Hashtbl.fold (fun n v acc -> match v with Some ({ A.desc = A.BinOp _; _ }) when env n <> None -> acc + 1 | _ -> acc) sets 0 in
  if (operations < least_operations && Hashtbl.length lists = 0) || not (List.exists fn.any typed) then None
  else begin
    let at (l : A.loc) = A.copied A.loop_copies l in
    let own n = Names.hidden (Printf.sprintf "v_%s_%d_%d" n loop.sloc.line loop.sloc.col) in
    (* bytes that are only read keep their name *)
    let renamed n = match env n with Some Bytes | None -> false | Some _ -> true in
    let rec ex (e : A.expr) : A.expr =
      match e.desc with
      | A.Subscript (({ desc = A.Name g; _ } as b), i) when env g = Some Bytes && kind i = Some Int ->
        { desc = A.Call (A.mk (A.Name byte_at) (at e.loc), [ { b with loc = at b.loc }; ex i ], []); loc = at e.loc }
      | A.Name n when renamed n -> { desc = A.Name (own n); loc = at e.loc }
      | A.Name n when Hashtbl.mem named n -> let e = Hashtbl.find named n in { e with loc = at e.loc }
      | _ -> one_level ~at ex { e with loc = at e.loc } in
    let name ?(l = at loop.sloc) n = A.mk (A.Name n) l in
    (* a name that the loop is the first to bind, and that is read after it: given its value where it gets one, so
       that it stays unbound where it gets none *)
    let through n = renamed n && not (Hashtbl.mem live n) && fn.outside loop n in
    let give n = { A.s = A.Assign ([ name n ], name (own n)); sloc = at loop.sloc } in
    let coming n = Hashtbl.mem live n in
    (* (each, also one that is read nowhere after the loop: Opt.Bounds may stop the copy before its end, and what is left
       is the loop itself, which goes on from these) *)
    let ends = List.filter_map (fun n -> if renamed n && coming n && assigned n then Some (give n) else None) typed in
    (* ([past]: in the loop's `else`, whose `break` and `continue` are the loop's around it and leave this one for good) *)
    let rec st ~past (s : A.stmt) : A.stmt list =
      let mk s' = { A.s = s'; sloc = at s.sloc } in
      let block b = List.concat_map (st ~past) b in
      match s.s with
      | A.Assign (ts, v) -> let v = ex v in mk (A.Assign (List.map ex ts, v)) :: List.map give (List.filter through (List.concat_map targets ts))
      | A.AugAssign (t, op, v) -> let t = ex t in [ mk (A.AugAssign (t, op, ex v)) ] @ List.map give (List.filter through (match s.s with A.AugAssign (t, _, _) -> targets t | _ -> []))
      | A.If (c, a, b) -> let c = ex c in let a = block a in [ mk (A.If (c, a, block b)) ]
      | A.Expr e -> [ mk (A.Expr (ex e)) ]
      | A.Return v -> [ mk (A.Return (Option.map ex v)) ]
      | A.Raise (a, b) -> [ mk (A.Raise (Option.map ex a, Option.map ex b)) ]
      | A.Assert (a, b) -> [ mk (A.Assert (ex a, Option.map ex b)) ]
      | A.Break | A.Continue when past -> ends @ [ mk s.s ]
      | d -> [ mk d ] in
    let copied_body = List.map give (List.filter through bound_by_for) @ List.concat_map (st ~past:false) body in
    let copied_else = List.concat_map (st ~past:true) orelse in
    let again = { A.s = (match target with
        | Some t -> A.For (ex t, ex iter, copied_body, copied_else)
        | None -> A.While (ex iter, copied_body, copied_else)); sloc = at loop.sloc } in
    let rec hint k = match k with
      | Items k -> A.mk (A.Subscript (name "list", hint k)) (at loop.sloc)
      | k -> name (match k with Int -> "int" | Float -> "float" | Bool -> "bool" | Text -> "str" | _ -> "bytearray") in
    (* (a name that stands for `self.cells` is given that) *)
    let outer n = match Hashtbl.find_opt named n with Some e -> { e with A.loc = at e.loc } | None -> name n in
    let first k = A.mk (A.Constant (match k with Int -> A.Int "0" | Float -> A.Float (0.0, "0.0") | _ -> A.Bool false)) (at loop.sloc) in
    let kind_at n = Option.get (env n) in
    let starts = List.filter_map (fun n ->
        if not (renamed n) || (Hashtbl.length lists > 0 && List.mem n bound_by_for && not (coming n || Hashtbl.mem sets n)) then None   (* (the loop gives it its type) *)
        else Some { A.s = A.AnnAssign (name (own n), hint (kind_at n), Some (if coming n then outer n else first (kind_at n)), true); sloc = at loop.sloc }) typed in
    let tests = List.filter_map (fun n ->
        if not (coming n) then None
        else
          match kind_at n with
          | Items k -> Some (A.mk (A.Call (name holds_list, [ outer n; A.mk (A.Constant (A.Int (string_of_int (number_of k)))) (at loop.sloc) ], [])) (at loop.sloc))
          | k ->
            let t = match k with Int -> is_int | Float -> is_float | Bool -> is_bool | Bytes -> is_bytes | _ -> is_buffer in
            Some (A.mk (A.Call (name t, [ outer n ], [])) (at loop.sloc))) typed in
    match tests with
    | [] -> None
    | t :: rest ->
      let test = if rest = [] then t else A.mk (A.BoolOp (A.And, tests)) (at loop.sloc) in
      Hashtbl.replace made (fn.path, loop.sloc.line, loop.sloc.end_line) ();
      room := !room - size;
      Some { A.s = A.If (test, starts @ [ again ] @ ends, [ original ]); sloc = at loop.sloc }
  end

(* -- a function -- *)

let rec has_loop (body : A.stmt list) =
  List.exists (fun (s : A.stmt) -> match s.s with
      | A.For _ | A.While _ -> true
      | _ -> List.exists has_loop (W.blocks s)) body

(* The function's body with its innermost loops written twice where that may gain. [any]: whether a local is an Any;
   [module_binds]: the names that the module has of its own *)
let body ~path ~any ~module_binds ~bytes ~params (stmts : A.stmt list) : A.stmt list =
  if not (!enabled && has_loop stmts) then stmts
  else begin
    let module_binds = Lazy.force module_binds in
    let locals = Hashtbl.create 16 and shared = Hashtbl.create 16 and lists = Hashtbl.create 16 in
    List.iter (fun n -> Hashtbl.replace locals n ()) params;
    let share n = Hashtbl.replace shared n () in
    let share_all es = Hashtbl.iter (fun n () -> share n) (names_of es) in
    let expr (e : A.expr) = match e.desc with
      | A.Lambda _ | A.GeneratorExp _ -> share_all [ e ]
      | A.NamedExpr (t, _) -> List.iter share (targets t)
      | _ -> () in
    let bind n = Hashtbl.replace locals n () in
    let rec scan (s : A.stmt) =
      (match s.s with
       | A.FunctionDef _ | A.ClassDef _ -> all_names shared s   (* (a closure at any depth; more than those is harmless) *)
       | A.Global ns | A.Nonlocal ns -> List.iter share ns
       | A.Delete ts -> List.iter (fun t -> List.iter share (targets t)) ts
       | A.Import _ | A.ImportFrom _ -> List.iter share (W.import_names s)
       | A.Assign (ts, v) ->
         List.iter (fun t -> List.iter bind (targets t)) ts;
         (match (ts, v.desc) with
          | [ { desc = A.Name n; _ } ], (A.List _ | A.ListComp _ | A.Dict _ | A.DictComp _ | A.Tuple _ | A.Set _ | A.SetComp _ | A.BinOp ({ desc = A.List _; _ }, _, _)
                                        | A.Call ({ desc = A.Name ("list" | "dict" | "tuple" | "set" | "range" | "sorted"); _ }, _, _)) -> Hashtbl.replace lists n ()
          | _ -> ())
       | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> List.iter bind (targets t)
       | A.AnnAssign (t, _, _, _) -> List.iter share (targets t)   (* (its hint is its type) *)
       | A.With (items, _) -> List.iter (fun (i : A.withitem) -> Option.iter (fun t -> List.iter share (targets t)) i.optional_vars) items
       | A.Try (_, hs, _, _) -> List.iter (fun (h : A.handler) -> Option.iter share h.hname) hs
       | A.Match (_, cases) -> List.iter (fun (c : A.match_case) -> List.iter share (W.pattern_names c.pattern)) cases
       | _ -> ());
      List.iter (fun e -> List.iter expr (all_exprs e)) (W.own_exprs s);
      (match s.s with A.FunctionDef _ | A.ClassDef _ -> () | _ -> List.iter (List.iter scan) (W.blocks s)) in
    List.iter scan stmts;
    (* whether a name is read outside [loop]: a loop that is not around this one and gives the name its value in each round does
       not read it *)
    let outside (loop : A.stmt) n =
      let rec around (s : A.stmt) = s == loop || List.exists (List.exists around) (W.blocks s) in
      let rec reads (s : A.stmt) =
        s != loop && (match s.s with
            | A.For (t, it, b, o) ->
              mentions it || List.exists reads o || (targets t = [] && mentions t)
              || ((not (List.mem n (targets t)) || List.exists around b) && List.exists reads b)
            | A.Delete ts -> List.exists mentions ts
            | A.FunctionDef _ | A.ClassDef _ -> let t = Hashtbl.create 16 in all_names t s; Hashtbl.mem t n
            | A.Assign (ts, v) -> mentions v || List.exists (fun (t : A.expr) -> t.desc <> A.Name n && mentions t) ts
            | A.Global ns | A.Nonlocal ns -> List.mem n ns
            | _ -> List.exists mentions (W.own_exprs s) || List.exists (List.exists reads) (W.blocks s))
      and mentions e = Hashtbl.mem (names_of [ e ]) n in
      List.exists reads stmts in
    let fn = { path; any; bytes; outside;
               local = (fun n -> Hashtbl.mem locals n && not (Hashtbl.mem shared n) && not (Names.is_hidden n));
               plain = (fun n -> not (Hashtbl.mem locals n || Hashtbl.mem shared n || Hashtbl.mem module_binds n));
               not_bytes = Hashtbl.mem lists } in
    if List.exists (fun n -> not (fn.plain n)) [ "int"; "float"; "bool"; "bytearray"; "list"; "str" ] then stmts
    else begin
      let leaves (b : A.stmt list) = match List.rev b with
        | { A.s = A.Return _ | A.Raise _ | A.Break | A.Continue; _ } :: _ -> true
        | _ -> false in
      let rec block ~nested sure (b : A.stmt list) =
        let sure, out = List.fold_left (fun (sure, out) s -> let sure, s = stmt ~nested sure s in (sure, s :: out)) (sure, []) b in
        (sure, List.rev out)
      and stmt ~nested sure (s : A.stmt) =
        match s.s with
        | A.Assign (ts, _) -> (List.concat_map targets ts @ sure, s)
        | A.If (c, a, b) ->
          let sa, a' = block ~nested sure a and sb, b' = block ~nested sure b in
          ((if leaves a then sb else if leaves b then sa else List.filter (fun n -> List.mem n sb) sa), { s with s = A.If (c, a', b') })
        | A.For (t, it, b, o) when has_loop b || has_loop o ->
          let _, b = block ~nested:true (targets t @ sure) b in
          (sure, { s with s = A.For (t, it, b, snd (block ~nested sure o)) })
        | A.While (c, b, o) when has_loop b || has_loop o ->
          let _, b = block ~nested:true sure b in
          (sure, { s with s = A.While (c, b, snd (block ~nested sure o)) })
        | A.For _ | A.While _ when Hashtbl.mem refused (path, s.sloc.line, s.sloc.end_line) ->
          room := !room - List.length (List.concat_map all_exprs (stmt_exprs s));   (* (or the next round copies as many others) *)
          (sure, s)
        | A.For _ | A.While _ ->
          (sure, match copy fn ~sure ~nested s with Some x -> x | None -> s | exception Not_here -> s)
        | _ -> (sure, s) in
      snd (block ~nested:false params stmts)
    end
  end
