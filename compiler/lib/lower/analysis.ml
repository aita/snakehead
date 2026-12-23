(* SPDX-License-Identifier: MIT *)
(* Analyses the lowering needs: side-effect levels (for evaluation order),
   stable expressions, where each local is declared, range()-proven counters,
   and whether a statement always returns. *)

open Hir

(* -- side effects ----------------------------------------------------------------- *)

(* The levels, computed for the whole program by Passes.analyse *)
include Semantic.Levels

(* Stable expressions and calls that can raise: Semantic.Cpp_shape, which the restrictions
   read too. *)
let stable = Semantic.Cpp_shape.stable

let callee_raises = Semantic.Effects.callee_raises

let has_raising_call = Semantic.Cpp_shape.has_raising_call

(* -- always returns --------------------------------------------------------------- *)

let rec always_returns (body : stmt list) = List.exists stmt_returns body

and stmt_returns (s : stmt) =
  match s.s with
  | Return _ | Raise _ -> true
  | If (_, a, b) -> always_returns a && always_returns b
  | Try (b, hs, o, _) -> (always_returns b || always_returns o) && List.for_all (fun h -> always_returns h.hbody) hs
  | With (_, _, _, exit, b) -> exit.msig.ret <> TBool && always_returns b   (* a True __exit__ may swallow *)
  | _ -> false

(* -- statements: children, variable occurrences, where locals are declared ----------

   Semantic.Cpp_shape: whether a with target can be the guard's parameter is a restriction
   too. *)

let blocks_of = Semantic.Cpp_shape.blocks_of
let own_vars = Semantic.Cpp_shape.own_vars

type decision = Semantic.Cpp_shape.decision =
  | Init of int  (** declared by the assignment with this id *)
  | Before of int  (** declared, without a value, before the statement with this id *)
  | Header of int  (** declared by the loop with this id *)
  | Param of int  (** the value parameter of the with statement with this id *)

type placement = Semantic.Cpp_shape.placement = { decisions : (int, decision) Hashtbl.t; raw_loops : (int, unit) Hashtbl.t; ranges : Semantic.Ranges.result Lazy.t }

let place = Semantic.Cpp_shape.place

(* -- loops: is len(xs) unchanged by the body? -------------------------------------- *)

(* No appends and no calls that could append (through an alias) in the body: None, or what may
   change a length, with its line (for `snakehead check --checks`). A comprehension's statements are
   blocks of the statement holding it (blocks_of). *)
let first_length_change (body : stmt list) : string option =
  let exception Found of string in
  let found line fmt = Printf.ksprintf (fun w -> raise (Found (Printf.sprintf "line %d %s" line w))) fmt in
  let callee_text = function
    | Func f | Generic (f, _) -> f.name
    | Method m | GenericMethod (m, _) | Super m -> m.mcls.cname ^ "." ^ m.mname
    | Ctor (c, _) -> c.cname
    | Builtin { info = { bcall = CFunc n; _ }; _ } ->
      if String.starts_with ~prefix:"snakehead::" n then String.sub n 11 (String.length n - 11) else n
    | Builtin { info = { bcall = CMethod n; _ }; _ } -> n
    | Builtin _ -> "a built-in"
  in
  (* values whose printing, formatting, comparing, hashing or truth runs no code of the program's
     (an object's __str__, __repr__, __eq__, __hash__ or __bool__ might append), whatever they
     hold *)
  let rec plain (t : ty) =
    match t with
    | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TNone | TFixed _ -> true
    | TEnum en -> en.estr = None && en.erepr = None && not (List.mem_assoc "__format__" en.emethods)
    | TLiteral (t, _) | TList t | TSet t | TFrozenSet t | TTupleOf t -> plain t
    | TTuple ts | TUnion ts -> List.for_all plain ts
    | TDict (k, v) | TDictView (_, k, v) -> plain k && plain v
    | _ -> false
  in
  (* a type whose augmented assignment may change a list's length *)
  let resizable (t : ty) = match t with TList _ | TByteArray | TAny | TVar _ | TUnion _ | TOptional _ | TClass _ -> true | _ -> false in
  let plain_args line what (xs : expr list) =
    if not (List.for_all (fun (y : expr) -> plain y.ty) xs) then found line "%s a value that may run the program's code" what
  in
  let rec e (x : expr) =
    match x.e with
    (* the list a comprehension builds (Hidden.comp): an append only lengthens a list, which
       breaks no proof, and this one is new besides *)
    | Call (Builtin { bk = Append; _ }, ({ e = Local r; _ } :: _ as xs), _)
      when Semantic.Context.Hidden.is_comp r.vname -> List.iter e xs
    | Call (Builtin { bk = Len; _ }, xs, _) ->
      (* len of a container runs nothing of the program's; of an object, its __len__ *)
      if not (List.for_all (fun (y : expr) -> match y.ty with
          | TList _ | TStr | TBytes | TByteArray | TTuple _ | TTupleOf _ | TDict _ | TDictView _ | TSet _ | TFrozenSet _ -> true | _ -> false) xs)
      then found x.loc.line "takes the len() of an object";
      List.iter e xs
    | Call (Builtin { bk = Print _; _ }, xs, _) -> plain_args x.loc.line "prints" xs; List.iter e xs
    | Call (Builtin { bk = ParseInt | ParseIntBase | FloatToInt | Abs | RandomRandom | RandomSeed | RangeLast; _ }, xs, _) ->
      plain_args x.loc.line "passes" xs;
      List.iter e xs
    (* a call of the runtime's of Pure or Ordered level that allocates nothing, writes nothing
       and keeps its arguments only to print them: a standard module's function of the
       runtime's (Stdmods.externs: math's, the clocks) and the checker's own small runtime calls
       (std::get of a tuple item); it runs nothing of the program's but what its arguments may *)
    | Call (Builtin { bk = Runtime; info = { level = Pure | Ordered; balloc = None; writes_receiver = false; args_escape = ArgsPrinted; _ } }, xs, _) ->
      plain_args x.loc.line "passes" xs;
      List.iter e xs
    | Call ((Ctor (c, _) as k), xs, _) when c.value && callee_level k = Pure -> List.iter e xs
    | Call (Method m, xs, _) when m.mcls.value && callee_level (Method m) = Pure -> List.iter e xs
    | Call (Builtin { bk = Append; _ }, { e = Local r; _ } :: _, _) -> found x.loc.line "appends to `%s`" r.vname
    | Call (c, _, _) -> found x.loc.line "calls %s" (callee_text c)
    (* a function value may be anything, a closure that appends among them *)
    | CallValue _ -> found x.loc.line "calls a function value"
    | Operator (_, _, m, a, b) ->
      if m.mcls.value && callee_level (Method m) = Pure then (e a; e b)
      else found x.loc.line "calls %s.%s" m.mcls.cname m.mname
    | Format ps ->
      plain_args x.loc.line "formats" (List.filter_map (function FLit _ -> None | FValue y | FFixed (y, _) -> Some y) ps);
      List.iter e (children x)
    | Compare ((Syntax.Ast.Is | IsNot), _, _) -> List.iter e (children x)
    | Compare (_, a, b) -> plain_args x.loc.line "compares" [ a; b ]; List.iter e (children x)
    | Chain (ys, _) -> plain_args x.loc.line "compares" ys; List.iter e (children x)
    | Truth y | Not y | Neg y -> plain_args x.loc.line "tests or negates" [ y ]; List.iter e (children x)
    | And ys | Or ys -> plain_args x.loc.line "tests" ys; List.iter e (children x)
    | Index (l, _) -> key_of x.loc.line l; List.iter e (children x)
    | _ -> List.iter e (children x)
  (* a dict's key is hashed and compared: plain keys only *)
  and key_of line (l : expr) =
    match l.ty with
    | TList _ | TStr | TBytes | TByteArray | TTuple _ | TTupleOf _ -> ()
    | TDict (k, _) when plain k -> ()
    | _ -> found line "indexes a value that may run the program's code"
  in
  let rec block (b : stmt list) =
    List.iter (fun (s : stmt) ->
        (* a yield lets the consumer run, and it may append *)
        (match s.s with
         | Try _ -> found s.sloc.line "is a try statement"
         | With _ -> found s.sloc.line "is a with statement"
         | ForIter _ -> found s.sloc.line "iterates over an iterator"
         | Yield _ | YieldFrom _ -> found s.sloc.line "yields"
         | Await _ -> found s.sloc.line "awaits"
         | BaseInit _ | SuperInit -> found s.sloc.line "runs a base class's __init__"
         | SetIndex (l, _, _) -> key_of s.sloc.line l
         (* xs += ys and xs *= n change the list itself, through whatever name holds it *)
         | AugLocal (v, _, _) when resizable v.vty -> found s.sloc.line "changes the list `%s` in place" v.vname
         | AugField (_, _, f, _, _) when resizable f.fty -> found s.sloc.line "changes the list in the field `%s` in place" f.fname
         | AugIndex (l, _, _, _) ->
           key_of s.sloc.line l;
           let elt = match l.ty with TList t | TDict (_, t) -> Some t | _ -> None in
           if Option.fold ~none:true ~some:resizable elt then found s.sloc.line "changes a list held in a container in place"
         | _ -> ());
        List.iter e (Hir.stmt_exprs s);
        List.iter block (blocks_of s)) b
  in
  try block body; None with Found w -> Some w

let body_keeps_lengths (body : stmt list) = first_length_change body = None

let rec assigns_var (body : stmt list) (v : var) =
  List.exists (fun (s : stmt) ->
      (match s.s with
       | Assign (x, _) | AugLocal (x, _, _) | ForRange (x, _, _, _, _) | ForList (x, _, _) | ForIter (x, _, _) -> x.vid = v.vid
       | Yield (_, Some x) | YieldFrom (_, Some x) | Await (_, Some x) -> x.vid = v.vid
       | Unpack (xs, _) -> List.exists (fun (x : var) -> x.vid = v.vid) xs
       | _ -> false)
      || List.exists (fun b -> assigns_var b v) (blocks_of s)) body

(* The stop of a range() can stay inline when the body cannot change it. *)
let rec stop_is_stable (e : expr) (body : stmt list) =
  match e.e with
  | Int _ | Const _ -> true
  | Local v -> not (assigns_var body v)
  | Call (Builtin { bk = Len; _ }, [ { e = Local v; _ } ], _) -> not (assigns_var body v) && body_keeps_lengths body
  | Arith (_, a, b) -> stop_is_stable a body && stop_is_stable b body
  | ToFloat a | Widen a | ToUnion (_, a) | WidenUnion a | UnionCast a | UnionGet (a, _) | IsInstance (a, _) | Neg a -> stop_is_stable a body
  | _ -> false

(* -- indexes that need no bounds check ----------------------------------------------

   Relations (docs/design/relations.md) proves them before the effects are found, since an index
   that cannot raise is part of what a function may raise; the lowering reads the answer. *)

(* Whether the lowering may write xs.unchecked(i) for xs[i]: 0 <= i < len(xs) is proven, and the
   container has the entry. *)
let unchecked (l : expr) =
  (match l.ty with TList _ | TStr | TBytes | TByteArray -> true | _ -> false) && Semantic.Relations.index l = Semantic.Relations.Inside

(* The indexes of a function's body with their answers, (list, index, answer), in the order met *)
let answered_indexes (body : stmt list) =
  let met = ref [] in
  let add l i = met := (l, i, Semantic.Relations.index l) :: !met in
  let rec expr (x : expr) =
    (match x.e with Index (l, i) -> add l i | Comp (b, _) -> List.iter stmt b | _ -> ());
    List.iter expr (children x)
  and stmt (s : stmt) =
    (match s.s with SetIndex (l, i, _) | AugIndex (l, i, _, _) -> add l i | _ -> ());
    List.iter expr (stmt_exprs s);
    List.iter (List.iter stmt) (stmt_blocks s) in
  List.iter stmt body;
  List.rev !met

(* `snakehead check --checks`: each list index of a module that keeps its bounds check, with why,
   in source order, then how many keep it. *)
let checks_report (m : module_) : string list =
  let lines = Array.of_list (String.split_on_char '\n' m.source) in
  (* the index as written: from the list's start to the index's end, then the bracket *)
  let text (l : expr) (i : expr) =
    let fallback () = "an index" in
    if l.loc.line <> i.loc.end_line || l.loc.line < 1 || l.loc.line > Array.length lines then fallback ()
    else
      let s = lines.(l.loc.line - 1) in
      if l.loc.col < 0 || i.loc.end_col > String.length s || l.loc.col >= i.loc.end_col then fallback ()
      else
        (* to the bracket that ends it: the index's own location may be that of an operand (int(y)) *)
        let n = String.length s in
        let rec close k depth quote =
          if k >= n then None
          else match (quote, s.[k]) with
            | Some _, '\\' -> close (k + 2) depth quote
            | Some q, c -> close (k + 1) depth (if c = q then None else quote)
            | None, (('"' | '\'') as c) -> close (k + 1) depth (Some c)
            | None, ('[' | '(' | '{') -> close (k + 1) (depth + 1) None
            | None, (']' | ')' | '}') -> if depth = 0 then Some k else close (k + 1) (depth - 1) None
            | None, _ -> close (k + 1) depth None in
        let rec skip k depth = match close k depth None with
          | Some k when s.[k] = ')' -> skip (k + 1) 0
          | r -> r in
        match skip i.loc.end_col 0 with
        | Some k when s.[k] = ']' -> String.sub s l.loc.col (k + 1 - l.loc.col)
        | _ -> String.sub s l.loc.col (i.loc.end_col - l.loc.col) ^ "]"
  in
  let of_func name (f : func) = (name, f.body) in
  let funcs =
    List.concat_map (function
        | IFunc f -> [ of_func f.name f ]
        | IClass c -> List.map (fun (me : meth) -> (c.cname ^ "." ^ me.mname, me.mbody)) c.methods
        | IConst _ | IEnum _ -> []) m.items
    @ List.map (fun ((c : func), _) -> of_func (Printf.sprintf "%s (line %d)" c.name c.floc_.line) c) m.closures
    @ List.map (fun ((c : func), _) -> of_func (Printf.sprintf "%s (line %d)" c.name c.floc_.line) c) m.method_closures
    @ (match m.main with
        | Some f when not (List.exists (function IFunc g -> g == f | _ -> false) m.items) -> [ of_func f.name f ]
        | _ -> [])
  in
  let found =
    List.concat_map (fun (name, body) ->
        List.filter_map (fun ((l : expr), i, v) ->
            match l.ty with
            | TList _ -> Some (l.loc, name, text l i, v)
            | _ -> None) (answered_indexes body)) funcs
  in
  let at (loc : Syntax.Ast.loc) = (loc.line, loc.col) in
  let found = List.stable_sort (fun (a, _, _, _) (b, _, _, _) -> compare (at a) (at b)) found in
  let kept = List.filter_map (fun ((loc : Syntax.Ast.loc), name, t, v) ->
      match v with
      | Semantic.Relations.Inside -> None
      | Safe -> Some (Printf.sprintf "line %d, in %s: %s: it may count from the end, which the check adds; it cannot raise" loc.line name t)
      | Kept why -> Some (Printf.sprintf "line %d, in %s: %s: %s" loc.line name t why)) found in
  kept @ [ Printf.sprintf "%d of %d list indexes keep their bounds check" (List.length kept) (List.length found) ]
