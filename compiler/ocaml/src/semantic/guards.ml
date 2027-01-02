(* SPDX-License-Identifier: MIT *)
(* The run-time checks of reads of a module still initialising (PR 4c): the HIR they are
   made of. Front_cycles.cycle_guards decides which reads need one; this module writes them.

   - Each module of an import cycle whose names such a read may find unbound keeps a progress
     mark, its hidden module variable `at` (D5): 0 until its top starts, the line of the
     top-level statement its top is running, `finished` once the top has run (a raise leaves it
     where it was). A name its top binds at line L by a top-level statement (a def, a class, a
     constant, an import, an assignment) is bound once the mark is past L: the statement binding
     it has run. A variable assigned only inside a compound statement of the top has a flag,
     set where it is assigned (Check.set_flags), as .
   - A guard tests the mark (or the flag) and raises CPython's error: NameError for a bare name,
     AttributeError for `m.x`, ImportError for `from m import x` (D2: catchable exceptions). *)

open Hir
open Context

let mk_stmt s (loc : Syntax.Ast.loc) =
  let id = fresh_id () in
  Hashtbl.replace pctx.stmt_ids id loc;
  { s; id; sloc = loc }

(* The mark of a top that has run: past every line. *)
let finished = 2147483647L

(* What says that a name is bound: the line of the top-level statement binding it, the flag of a
   variable assigned inside a compound statement, or the whole top run; [Never]: a name nothing
   binds when the program runs (one only an `if TYPE_CHECKING:` block imports). *)
type bound = Line of int | Flag of var | Finished | Never

(* `raise E(message)` of a built-in exception class. *)
let raise_stmt cls_name (loc : Syntax.Ast.loc) message =
  let c = Exceptions.find cls_name in
  let x =
    Builtin_facts.call_rt
      (Builtin_facts.runtime ~allocates:(Some ("allocates a " ^ cls_name)) ~level:Heap ~escape:(ArgsStored "stored in the exception's args")
         (CFunc (Printf.sprintf "snakehead::exception_with<snakehead::%s>" cls_name)))
      (TClass c) loc [ Types.to_any loc (mk (Str message) TStr loc) ] in
  mk_stmt (Raise (Some x, None)) loc

(* Each module's progress mark, made when a guard first needs it. *)
let marks : (string, var) Hashtbl.t = Hashtbl.create 8

let mark_of md =
  match Hashtbl.find_opt marks md with
  | Some v -> v
  | None ->
    let v = new_var (Names.hidden "at") TInt in
    v.vglobal <- Some md;
    v.raw <- true;
    Hashtbl.replace marks md v;
    v

let reset () = Hashtbl.reset marks

(* The test that the name is not bound yet. *)
let unbound md (b : bound) (loc : Syntax.Ast.loc) =
  let at () = mk (Local (mark_of md)) TInt loc in
  match b with
  | Line l -> mk (Compare (Syntax.Ast.LtE, at (), mk (Int (Int64.of_int l)) TInt loc)) TBool loc
  | Finished -> mk (Compare (Syntax.Ast.Lt, at (), mk (Int finished) TInt loc)) TBool loc
  | Flag f -> mk (Not (mk (Local f) TBool loc)) TBool loc
  | Never -> mk (Bool true) TBool loc

(* The guard of one read: its error raised where the name is not bound. *)
type read = { md : string; bound : bound; err : string; message : string }

let guard (r : read) (loc : Syntax.Ast.loc) = mk_stmt (If (unbound r.md r.bound loc, [ raise_stmt r.err loc r.message ], [])) loc

(* -- reads inside expressions ------------------------------------------------------ *)

(* An expression with its operands replaced by [f]'s (comprehensions' statements by [b]'s). *)
let map_children (f : expr -> expr) (b : stmt list -> stmt list) (x : expr) : expr =
  let e = match x.e with
    | Int _ | BigInt _ | Float _ | Bool _ | Str _ | Bytes _ | None_ | Local _ | Const _ | Self | EnumMember _ | TypeRef _
    | Closure _ | FuncRef _ | GenericRef _ -> x.e
    | Comp (body, v) -> Comp (b body, v)
    | Call (c, xs, o) -> Call (c, List.map f xs, o)
    | And xs -> And (List.map f xs)
    | Or xs -> Or (List.map f xs)
    | ListLit xs -> ListLit (List.map f xs)
    | TupleLit xs -> TupleLit (List.map f xs)
    | Chain (xs, ops) -> Chain (List.map f xs, ops)
    | Field (y, c, fl) -> Field (f y, c, fl)
    | Neg y -> Neg (f y)
    | Not y -> Not (f y)
    | ToFloat y -> ToFloat (f y)
    | Widen y -> Widen (f y)
    | ToUnion (i, y) -> ToUnion (i, f y)
    | WidenUnion y -> WidenUnion (f y)
    | UnionCast y -> UnionCast (f y)
    | UnionGet (y, i) -> UnionGet (f y, i)
    | IsInstance (y, i) -> IsInstance (f y, i)
    | Truth y -> Truth (f y)
    | IsNone (y, n) -> IsNone (f y, n)
    | BoundMethod (y, m) -> BoundMethod (f y, m)
    | NotNone (y, a) -> NotNone (f y, a)
    | InstanceOf (y, c) -> InstanceOf (f y, c)
    | NarrowedAs (y, c, a, u) -> NarrowedAs (f y, c, a, u)
    | TypeOf y -> TypeOf (f y)
    | HasField (y, fl, n) -> HasField (f y, fl, n)
    | Arith (op, a, c) -> Arith (op, f a, f c)
    | Compare (op, a, c) -> Compare (op, f a, f c)
    | Index (a, c) -> Index (f a, f c)
    | Operator (s, c, m, a, d) -> Operator (s, c, m, f a, f d)
    | IfExp (a, c, d) -> IfExp (f a, f c, f d)
    | Format ps -> Format (List.map (function FLit _ as p -> p | FValue y -> FValue (f y) | FFixed (y, k) -> FFixed (f y, k)) ps)
    | CallValue (c, xs, o) -> CallValue (f c, List.map f xs, o)
    | Pack xs -> Pack (List.map (fun (y, s) -> (f y, s)) xs)
  in
  { x with e }

(* A statement with its own expressions replaced by [f]'s and its blocks by [b]'s. *)
let map_stmt (f : expr -> expr) (b : stmt list -> stmt list) (s : stmt) : stmt =
  let sdesc = match s.s with
    | Assign (v, x) -> Assign (v, f x)
    | SetField (o, c, fl, x) -> let o = f o in SetField (o, c, fl, f x)
    | SetIndex (l, i, x) -> let l = f l in let i = f i in SetIndex (l, i, f x)
    | AugLocal (v, op, x) -> AugLocal (v, op, f x)
    | AugField (o, c, fl, op, x) -> let o = f o in AugField (o, c, fl, op, f x)
    | AugIndex (l, i, op, x) -> let l = f l in let i = f i in AugIndex (l, i, op, f x)
    | Unpack (vs, x) -> Unpack (vs, f x)
    | ExprStmt x -> ExprStmt (f x)
    | If (c, x, y) -> let c = f c in let x = b x in If (c, x, b y)
    | While (c, x) -> let c = f c in While (c, b x)
    | ForRange (v, lo, hi, step, x) -> let lo = f lo in let hi = f hi in ForRange (v, lo, hi, step, b x)
    | ForList (v, l, x) -> let l = f l in ForList (v, l, b x)
    | ForIter (v, g, x) -> let g = f g in ForIter (v, g, b x)
    | Return x -> Return (Option.map f x)
    | Raise (x, v) -> Raise (Option.map f x, v)
    | Try (x, hs, o, fin) ->
      let x = b x in
      let hs = List.map (fun h -> { h with hbody = b h.hbody }) hs in
      let o = b o in
      Try (x, hs, o, b fin)
    | With (m, v, enter, exit, x) -> let m = f m in With (m, v, enter, exit, b x)
    | Yield (x, v) -> Yield (f x, v)
    | YieldFrom (x, v) -> YieldFrom (f x, v)
    | Await (x, v) -> Await (f x, v)
    | BaseInit (m, xs, order) -> BaseInit (m, List.map f xs, order)
    | Break | Continue | Pass | SuperInit -> s.s
  in
  { s with s = sdesc }

(* The body with fresh ids, in the order of the source: the placement of the declarations takes the
   smallest id of a block's statements as the first. [places]: the module's table of them. *)
let renumber (places : (int, loc) Hashtbl.t) (body : stmt list) =
  let rec stmt (s : stmt) =
    let id = fresh_id () in
    Hashtbl.replace places id s.sloc;
    { (map_stmt expr block s) with id }
  and block b = List.map stmt b
  and expr x = map_children expr block x in
  block body

(* Whether a read of this type can be taken into a temporary where it is (its guard then runs
   where CPython evaluates it): not a value struct, whose copy a field store or a method would
   change instead of it, nor None, nor a generator, a coroutine or a type. *)
let rec copyable (t : ty) =
  match t with
  | TClass c -> not c.value
  | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TList _ | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TTupleOf _ | TFunc _
  | TEnum _ | TFixed _ | TAny | TLiteral _ -> true
  | TTuple ts -> List.for_all copyable ts
  | TOptional t | TMaybe t -> copyable t
  | TUnion ts -> List.for_all (fun t -> t = TNone || copyable t) ts
  | _ -> false

let temps = ref 0

(* [x] taken into a temporary after the guards of its reads: CPython's order, the read where it
   is evaluated. *)
let guarded (rs : read list) (x : expr) =
  incr temps;
  let t = new_var (Names.hidden (Printf.sprintf "read%d_%d_%d" x.loc.line x.loc.col !temps)) x.ty in
  mk (Comp (List.map (fun r -> guard r x.loc) rs @ [ mk_stmt (Assign (t, x)) x.loc ], t)) x.ty x.loc

(* The statements [b] with the reads [need] names guarded: each read in a temporary after its
   guard, where it is copyable (guarded); otherwise its guard before the statement holding it (a
   call returning None, a value struct, a class named as a value). The object of a field store
   keeps its own place: its guard comes before the statement. Returns the statements and how
   many reads were guarded. [change]: what each expression becomes first. *)
let guard_block ?(change = fun (x : expr) -> x) ~(need : expr -> read list) (b : stmt list) : stmt list * int =
  let count = ref 0 in
  let rec block (b : stmt list) = List.concat_map stmt b
  and stmt (s : stmt) : stmt list =
    let before = ref [] in
    let rec ex ?(keep = false) (x : expr) : expr =
      let x = change (map_children (fun y -> ex y) block x) in
      match need x with
      | [] -> x
      | rs ->
        count := !count + List.length rs;
        if (not keep) && copyable x.ty then guarded rs x
        else begin
          before := !before @ List.map (fun r -> guard r x.loc) rs;
          x
        end in
    let opt = Option.map (fun y -> ex y) in
    let sd = match s.s with
      | Assign (v, x) -> Assign (v, ex x)
      | SetField (o, c, f, x) -> let x = ex x in SetField (ex ~keep:true o, c, f, x)
      | SetIndex (l, i, x) -> let l = ex l in let i = ex i in SetIndex (l, i, ex x)
      | AugLocal (v, op, x) -> AugLocal (v, op, ex x)
      | AugField (o, c, f, op, x) -> let o = ex ~keep:true o in AugField (o, c, f, op, ex x)
      | AugIndex (l, i, op, x) -> let l = ex l in let i = ex i in AugIndex (l, i, op, ex x)
      | Unpack (vs, x) -> Unpack (vs, ex x)
      | ExprStmt x -> ExprStmt (ex ~keep:true x)
      | If (c, a, o) -> let c = ex c in If (c, block a, block o)
      | While (c, body) -> let c = ex c in While (c, block body)
      | ForRange (v, a, z, st, body) -> let a = ex a in let z = ex z in ForRange (v, a, z, st, block body)
      | ForList (v, x, body) -> let x = ex x in ForList (v, x, block body)
      | ForIter (v, x, body) -> let x = ex ~keep:true x in ForIter (v, x, block body)
      | Return x -> Return (opt x)
      | Raise (x, v) -> Raise (opt x, v)
      | Try (body, hs, o, f) -> Try (block body, List.map (fun (h : handler) -> { h with hbody = block h.hbody }) hs, block o, block f)
      | With (m, v, en, exi, body) -> let m = ex ~keep:true m in With (m, v, en, exi, block body)
      | Yield (x, v) -> Yield (ex x, v)
      | YieldFrom (x, v) -> YieldFrom (ex ~keep:true x, v)
      | Await (x, v) -> Await (ex ~keep:true x, v)
      | BaseInit (m, xs, o) -> BaseInit (m, List.map (fun y -> ex y) xs, o)
      | (Break | Continue | Pass | SuperInit) as d -> d in
    !before @ [ { s with s = sd } ] in
  let b = block b in
  (b, !count)

(* -- the top --------------------------------------------------------------------------- *)

(* The top-level statements of a top, by line: [holding spans line] is the first and last lines
   of the one holding [line] ([spans]: theirs, in order). *)
let holding (spans : (int * int) list) =
  let a = Array.of_list spans in
  fun line ->
    let rec search lo hi =
      if lo > hi then None
      else
        let mid = (lo + hi) / 2 in
        let x, z = a.(mid) in
        if line < x then search lo (mid - 1) else if line > z then search (mid + 1) hi else Some (x, z) in
    search 0 (Array.length a - 1)

(* [b] with the checks [take line] gives placed after the markers of the imports on that line
   (recursively, in the blocks too): `from m import x` tests x once m's top has run there (or was
   found running). [take] gives a line's checks once. *)
let after_markers ~is_marker ~(take : int -> stmt list option) (b : stmt list) =
  let rec block (b : stmt list) =
    match b with
    | [] -> []
    | s :: rest ->
      let s = if stmt_blocks s = [] then s else descend s in
      let more = match rest with x :: _ -> is_marker x && x.sloc.line = s.sloc.line | [] -> false in
      if is_marker s && not more then
        match take s.sloc.line with Some gs -> (s :: gs) @ block rest | None -> s :: block rest
      else s :: block rest
  and descend (s : stmt) =
    { s with s = (match s.s with
        | If (c, a, o) -> let a = block a in If (c, a, block o)
        | While (c, body) -> While (c, block body)
        | ForRange (v, a, z, st, body) -> ForRange (v, a, z, st, block body)
        | ForList (v, x, body) -> ForList (v, x, block body)
        | ForIter (v, x, body) -> ForIter (v, x, block body)
        | With (m, v, en, exi, body) -> With (m, v, en, exi, block body)
        | Try (body, hs, o, f) ->
          let body = block body in
          let hs = List.map (fun (h : handler) -> { h with hbody = block h.hbody }) hs in
          let o = block o in
          Try (body, hs, o, block f)
        | d -> d) } in
  block b

(* [b] (a top's statements) with each of [items] (a line and its checks, by line) placed before
   the first statement at or after its line, or at the end. *)
let before_lines (items : (int * stmt list) list) (b : stmt list) =
  let rec go items (b : stmt list) =
    match (items, b) with
    | [], _ -> b
    | _, [] -> List.concat_map snd items
    | (l, gs) :: more, s :: rest -> if s.sloc.line >= l then gs @ go more b else s :: go items rest in
  go (List.stable_sort (fun (a, _) (b, _) -> compare a b) items) b

(* The initialisation's statements [b] with the module's progress mark stored before each
   top-level statement of its top ([spans]: their first and last lines, in order), once the line
   grows, and `finished` at the end. *)
let mark_progress md (spans : (int * int) list) (b : stmt list) =
  let at = mark_of md in
  let holding = holding spans in
  let store v (loc : Syntax.Ast.loc) = mk_stmt (Assign (at, mk (Int v) TInt loc)) loc in
  let last = ref 0 in
  let body = List.concat_map (fun (s : stmt) ->
      match holding s.sloc.line with
      | Some (a, _) when a > !last -> last := a; [ store (Int64.of_int a) s.sloc; s ]
      | _ -> [ s ]) b in
  let end_loc = match List.rev b with s :: _ -> s.sloc | [] -> Syntax.Ast.no_loc in
  body @ [ store finished end_loc ]
