(* SPDX-License-Identifier: MIT *)
(* Narrowing: what a test tells of a local or a field where it holds and where it does not
   (`x is not None`, isinstance(x, T) of a union), how a narrowed value is read, and what an
   assignment or a block that may assign undoes. *)

open Hir
open Context
module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast
module SW = Syntax.Ast_walk
module Lower = H1.Lower

(* Narrowings of fields (`if self.target is not None`, `isinstance(p.value, int)`,
   `self.cfg.mode == Mode.FAST`) are kept with those of locals, under negative ids: one per base
   and field name, for the whole program (as variable ids are). A base is a local's id, 0 for
   self, or the negative id of a field path itself (`self.mid.leaf`: leaf of self.mid). *)
let path_ids : (int * string, int) Hashtbl.t = Hashtbl.create 16

let path_info : (int, int * string) Hashtbl.t = Hashtbl.create 16

(* the last negative id given out (by path_id or lit_key) *)
let last_neg = ref 0

let fresh_neg () = decr last_neg; !last_neg

let path_id base f =
  match Hashtbl.find_opt path_ids (base, f) with
  | Some id -> id
  | None ->
    let id = fresh_neg () in
    Hashtbl.replace path_ids (base, f) id;
    Hashtbl.replace path_info id (base, f);
    id

(* The statement that ends an assignment expression's Comp (its assignment to the name, last), by
   its id, with the name's variable (Check.check_walrus). *)
let walrus_ends : (int, stmt * var) Hashtbl.t = Hashtbl.create 16

let walrus_var (x : expr) =
  match x.e with
  | Comp ((_ :: _ as b), _) ->
    let last = List.nth b (List.length b - 1) in
    Option.bind (Hashtbl.find_opt walrus_ends last.id) (fun (s, v) -> if s == last then Some v else None)
  | _ -> None

(* The reads of the unit being checked that a later `:=` in it overtakes (Ast_walk.overtaken;
   Check.check_stmt sets it): each is taken into a temporary where it stands (held_read), whatever
   the checker makes of the expression around it. The Comp's statement is in [held_reads], by its
   id, with the variable read. *)
let overtaken : (A.loc * string) list ref = ref []

let is_overtaken loc (n : string) = !overtaken <> [] && List.mem (loc, n) !overtaken

let held_reads : (int, stmt * var) Hashtbl.t = Hashtbl.create 16

let held_var (x : expr) =
  match x.e with
  | Comp ([ s ], _) -> Option.bind (Hashtbl.find_opt held_reads s.id) (fun (s', v) -> if s == s' then Some v else None)
  | _ -> None

let held_read (v : var) (x : expr) =
  if not (is_overtaken x.loc v.vname) then x
  else begin
    let t = new_var (Hidden.held x.loc) x.ty in
    let s = Guards.mk_stmt (Assign (t, x)) x.loc in
    Hashtbl.replace held_reads s.id (s, v);
    { x with e = Comp ([ s ], t) }
  end

(* The narrowing key of a local or of a field path from a local or self: `x.f`, `self.a.b`
   (each object on the way a field read, narrowed or not). *)
let rec narrow_key (x : expr) =
  match x.e with
  | Local v -> Some v.vid
  | Widen ({ ty = TMaybe _; _ } as y) -> narrow_key y
  | Comp _ when held_var x <> None -> Option.map (fun (v : var) -> v.vid) (held_var x)
  | Comp _ when walrus_var x <> None -> Option.map (fun (v : var) -> v.vid) (walrus_var x)   (* (v := e): v, tested *)
  | Field ({ e = Self; _ }, _, f) -> Some (path_id 0 f.fname)
  | Field (b, _, f) -> Option.map (fun k -> path_id k f.fname) (base_key b)
  | Comp _ -> Option.bind (own_attribute_read x) narrow_key
  | NarrowedAs (y, _, None, _) | NotNone (y, _) -> narrow_key y   (* a narrowed field, tested again *)
  | Call (Builtin { info = { bcall = CFunc "snakehead::free_var"; _ }; _ }, y :: _, _) -> narrow_key y   (* a closure's read of a local assigned later, tested (Check.forward_ref) *)
  (* an exception's __cause__ and __context__ (Check.exception_attribute): as fields, which a
     program cannot assign here *)
  | Call (Builtin { info = { bcall = CFunc ("snakehead::exception_cause" | "snakehead::exception_context" as f); _ }; _ }, [ b ], _) ->
    Option.map (fun k -> path_id k (if f = "snakehead::exception_cause" then "__cause__" else "__context__")) (base_key b)
  | _ -> None

(* the key of an object a path goes through: also a union narrowed to one member (`x.f` of an
   `x: A | B` narrowed to A), which is not itself a key (the union's narrowings are its own) *)
and base_key (b : expr) =
  match b.e with
  | UnionGet (({ e = Local _ | Field _; _ } as y), _) -> narrow_key y
  | _ -> narrow_key b

(* The local (or 0 for self) a key starts from, and whether field [f] is on its path. *)
let rec key_root id =
  match Hashtbl.find_opt path_info id with
  | Some (b, _) when b < 0 -> key_root b
  | Some (b, _) -> b
  | None -> id

let rec key_mentions f id =
  match Hashtbl.find_opt path_info id with
  | Some (b, g) -> g = f || (b < 0 && key_mentions f b)
  | None -> false

(* Narrowings without those of a local [vid] and of field paths from it. *)
let drop_var vid narrowed =
  List.filter (fun (id, _) -> id <> vid && (id >= 0 || key_root id <> vid)) narrowed

(* Narrowings without those of field paths through a field named [f], of any object (an
   assignment to one may change another's, through another name; `self.mid = m` changes what
   `self.mid.leaf` is). *)
let drop_field f narrowed =
  List.filter (fun (id, _) -> not (key_mentions f id)) narrowed

(* -- Literal and Enum values of fields -------------------------------------------------
   A field of a Literal or Enum type narrowed by `==` (`if self.mode == Mode.FAST`) is held as
   its value, and nothing reads it again: so the narrowing holds only as long as no code that
   could change the field may have run between the test and the read (the owner's rule for item
   3: no assignment or call between the test and the use). Two rules make sure of it.

   Between units. A unit is a simple statement, or the head of a compound one (an if's or a
   while's test, a with's manager, a for's iterable, a match's subject). The checker meets the
   units in the order they run: a statement's blocks after its head; an else branch from the
   count before the body (check_if); a loop's body without these narrowings, as the next pass
   runs after the body. Once a unit is checked, its whole HIR is searched for what may run code
   of the program's ([runs_code], each constructor named, reached through Hir.children whatever
   wraps it), and [code_ran] counts one if it holds anything; a `with` counts for __enter__
   before its body and for __exit__ after it. A narrowing remembers the count when it is made,
   and a read finds it only while the count is still that.

   Within the read's own unit. The checker does not check a unit in the order it runs (a binary
   operator's right operand first, an assignment's target before its value), so a read is
   narrowed only if nothing in its unit may run code ([ast_runs_code]), except an operation the
   read is an operand of whose own code runs after its operands ([runs_after_operands]: a call
   of a function or method, an operator, an index, one comparison). This looks at the unit's
   source, so the order the checker takes it in does not matter. *)
let code_ran = ref 0

(* such a narrowing's own id (each test gets one, so paths that tested it apart never meet as
   one), to its field path's key and the count when it was made *)
let lit_ids : (int, int * int) Hashtbl.t = Hashtbl.create 16

(* the expressions of the unit being checked (Check.check_stmt sets it) *)
let current_unit : A.expr list ref = ref []

(* The key a Literal narrowing of key [key] is kept under: a local's own, or for a field a new
   id with its path's info (so what drops the path drops it) and the count now. *)
let lit_key key is_field =
  if is_field && key < 0 then begin
    let id = fresh_neg () in
    (match Hashtbl.find_opt path_info key with Some i -> Hashtbl.replace path_info id i | None -> ());
    Hashtbl.replace lit_ids id (key, !code_ran);
    id
  end
  else key

let is_lit_field id = Hashtbl.mem lit_ids id

(* The narrowings of a test, and with those of a field the count now, under ids like those: what the test found holds
   for certain while the count is the same (still_so). *)
let with_count narrowed =
  narrowed @ List.filter_map (fun (key, t) ->
      let shown = match t with TNone | TUnion _ | TLiteral _ -> false | _ -> true in
      match (if key < 0 then Hashtbl.find_opt path_info key else None) with
      | Some info when shown && not (is_lit_field key) ->
        let id = fresh_neg () in
        Hashtbl.replace path_info id info;
        Hashtbl.replace lit_ids id (key, !code_ran);
        Some (id, t)
      | _ -> None) narrowed

(* -- a variable a call may change, read again without a check --

   A test that narrows one (local_expr) narrows it twice: once as it is, each read of it checked
   again, and once under an id of its own ([unchecked]), which is dropped at the start of a loop as
   a Literal field's is: a read by that one is not checked. It holds only while nothing but forms
   known to run no code of the program has been checked since the test: [loud] counts the others,
   and never goes back (an else branch counts the then branch's). Those forms are listed, in the
   HIR for what lies between the units ([silent]) and in the source for the read's own unit
   ([silent_unit]): what is in no list runs code. *)
let shared_vars : (int, unit) Hashtbl.t = Hashtbl.create 16
let loud = ref 0
let unchecked : (int, int * int) Hashtbl.t = Hashtbl.create 16

(* A type whose operators, comparisons and truth are the language's own *)
let basic_ty = function TInt | TFloat | TBool | TStr -> true | _ -> false

(* a field in memory: not a host class's, which may be a property of the host's *)
let plain_field (c : cls) = List.for_all (fun (k : cls) -> k.chost = None && not k.cbuiltin) (generic_of c :: strict_ancestors (generic_of c))

(* the language's own containers: their len() and truth run nothing (their items' ==, text and
   hash may) *)
let container = function TList _ | TTuple _ | TTupleOf _ | TDict _ | TSet _ | TFrozenSet _ | TBytes | TByteArray | TArray _ -> true | _ -> false

(* built-ins that, given int, float, bool and str values, run nothing of the program's *)
let quiet_builtin (b : builtin) =
  match b.bk, b.info.bcall with
  | (Print _ | StrOf | ReprOf | ParseInt | FloatToInt), _ -> true
  | Runtime, CFunc n -> List.exists (fun p -> String.starts_with ~prefix:("snakehead::" ^ p) n) [ "min_of<"; "max_of<"; "abs_"; "format_" ]
  | _ -> false

let rec silent (x : expr) =
  let basic y = silent y && basic_ty y.ty in
  let number y = basic y && y.ty <> TStr in
  match x.e with
  | Int _ | BigInt _ | Float _ | Bool _ | Str _ | Bytes _ | None_ | Local _ | Const _ | Self | EnumMember _ -> true
  | Field (y, c, _) -> silent y && plain_field c
  | Arith (Syntax.Ast.Add, a, b) -> basic a && basic b
  | Arith (_, a, b) -> number a && number b
  | Neg y -> number y
  | Compare (_, a, b) -> basic a && basic b
  | Chain (ys, _) -> List.for_all basic ys
  | And ys | Or ys -> List.for_all basic ys
  | Truth y -> basic y || (silent y && container y.ty)
  | Not y -> basic y
  | IfExp (a, b, c) -> basic a && silent b && silent c
  | ListLit ys | TupleLit ys -> List.for_all silent ys
  | Format ps -> List.for_all (function FLit _ -> true | FValue y | FFixed (y, _) -> basic y) ps
  | Index (y, i) -> silent y && basic i && (match y.ty with TList _ | TTuple _ | TTupleOf _ | TStr | TBytes -> true | _ -> false)
  | Call (Builtin { bk = Len; _ }, [ y ], _) -> silent y && (y.ty = TStr || container y.ty)
  | Call (Builtin { info = { bcall = CFunc "snakehead::int_text"; _ }; _ }, [ y ], _) -> silent y   (* a piece of an f-string *)
  | Call (Builtin { info = { bcall = CFunc n; _ }; _ }, [ y ], _) when String.starts_with ~prefix:"std::get<" n -> silent y   (* t[0] of a tuple *)
  | Call (Builtin b, ys, _) -> quiet_builtin b && List.for_all basic ys
  | IsNone (y, _) | ToFloat y | Widen y | ToUnion (_, y) | WidenUnion y | NotNone (y, _) | UnionGet (y, _) | IsInstance (y, _) | InstanceOf (y, _)
  | NarrowedAs (y, _, _, _) -> silent y
  | _ -> false

let rec silent_stmt (s : stmt) =
  let body = List.for_all silent_stmt in
  let augments t op (x : expr) = basic_ty t && silent x && basic_ty x.ty && (op = Syntax.Ast.Add || (t <> TStr && x.ty <> TStr)) in
  match s.s with
  | Assign (_, x) | ExprStmt x | Return (Some x) -> silent x
  | SetField (o, c, _, x) -> silent o && plain_field c && silent x
  | AugLocal (v, op, x) -> augments v.vty op x
  | AugField (o, c, f, op, x) -> silent o && plain_field c && augments f.fty op x
  | If (c, a, b) -> silent c && basic_ty c.ty && body a && body b
  | While (c, b) -> silent c && basic_ty c.ty && body b
  | ForRange (_, a, b, _, ss) -> silent a && silent b && body ss
  | ForList (_, x, ss) -> silent x && container x.ty && body ss
  | Return None | Pass | Break | Continue -> true
  | _ -> false

let with_unchecked narrowed =
  narrowed @ List.filter_map (fun (id, t) ->
      if id >= 0 && Hashtbl.mem shared_vars id then begin
        let k = fresh_neg () in
        Hashtbl.replace path_info k (id, "");
        Hashtbl.replace unchecked k (id, !loud);
        Some (k, t)
      end
      else None) narrowed

(* Narrowings without those of Literal fields (at the start of a loop: a call in one pass runs
   before the next pass's reads). *)
let drop_lit_fields narrowed = List.filter (fun (id, _) -> not (is_lit_field id || Hashtbl.mem unchecked id)) narrowed

(* Types whose comparisons and hashing run no code of the program's. *)
let rec plain_ty = function
  | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TLiteral _ | TEnum _ | TFixed _ -> true
  | TList t | TSet t | TFrozenSet t | TTupleOf t | TOptional t | TMaybe t -> plain_ty t
  | TDict (k, v) | TDictView (_, k, v) -> plain_ty k && plain_ty v
  | TTuple ts | TUnion ts -> List.for_all plain_ty ts
  | _ -> false

(* Whether an expression's own operation (not its operands') may run code of the program's. *)
let runs_code (x : expr) =
  let obj (y : expr) = not (plain_ty y.ty) in
  match x.e with
  | Call (Builtin b, xs, _) -> b.info.level = Heap || List.exists obj xs
  | Call _ | CallValue _ | Operator _ | Comp _ -> true
  | Compare (_, a, b) | Index (a, b) -> obj a || obj b
  | Chain (xs, _) -> List.exists obj xs
  | Truth y -> obj y
  | Format ps -> List.exists (function FLit _ -> false | FValue y | FFixed (y, _) -> obj y) ps
  | Int _ | BigInt _ | Float _ | Bool _ | Str _ | Bytes _ | None_ | Local _ | Const _ | Self | Field _ | Arith _ | Neg _ | Not _
  | And _ | Or _ | IfExp _ | ListLit _ | TupleLit _ | Pack _ | ToFloat _ | Widen _ | ToUnion _ | WidenUnion _
  | UnionCast _ | UnionGet _ | IsInstance _ | InstanceOf _ | NarrowedAs _ | TypeOf _ | TypeRef _ | Closure _
  | FuncRef _ | GenericRef _ | BoundMethod _ | NotNone _ | HasField _ | IsNone _ | EnumMember _ -> false

(* Whether a statement's own operation (not its expressions', not its blocks') may run code of
   the program's. Each constructor is named. *)
let stmt_own_code (s : stmt) =
  match s.s with
  | Raise _ -> true   (* making the exception may run its __init__; a handler runs next *)
  | With _ -> true   (* __enter__ and __exit__ *)
  | Yield _ | YieldFrom _ | Await _ -> true   (* the caller (or the awaited code) runs meanwhile *)
  | SuperInit | BaseInit _ -> true   (* a base's __init__ (a host's, for SuperInit) *)
  | ForIter _ -> true   (* resuming the generator each pass *)
  | SetIndex (l, _, _) -> not (plain_ty l.ty)   (* a key's __hash__ and __eq__ *)
  | AugIndex (l, _, _, x) -> not (plain_ty l.ty && plain_ty x.ty)   (* and the operator *)
  | AugLocal (v, _, x) -> not (plain_ty v.vty && plain_ty x.ty)   (* v += h: a written __add__ (no Operator node) *)
  | AugField (_, _, f, _, x) -> not (plain_ty f.fty && plain_ty x.ty)
  | Assign _ | SetField _ -> false   (* storing runs nothing: no __setattr__, no descriptors *)
  | Unpack _ -> false   (* of a tuple or a list: no iterator protocol of the program's *)
  | ExprStmt _ | If _ | While _ | ForRange _ | ForList _ | Try _ -> false   (* their expressions and blocks are searched *)
  | Return _ | Break | Continue | Pass -> false   (* jumps: what they reach is counted where it is (see frames) *)

(* Whether a statement (or what it holds, its comprehensions' statements included) may run code
   of the program's. *)
let stmt_runs_code (s : stmt) =
  exists_stmt (fun s -> stmt_own_code s || List.exists (exists_expr runs_code) (stmt_exprs s)) s

(* -- paths: the count along every path, exits to their targets --
   The count only goes up along a path; where paths meet it is the largest of them. An exit
   (raise, return, break, continue, and any code that may raise) goes to its targets, which
   keep the largest count that reached them: each enclosing try's handlers and finally (a
   with's __exit__, which may swallow the exception, likewise), each enclosing loop's exit and
   next pass. A handler starts from the largest of the try body's start, end and what reached
   its handlers; a finally from all that reached it. *)
type frame =
  | FTry of { exc : int ref; fin : int ref }   (* the handlers (and what follows a with); the finally *)
  | FLoop of { brk : int ref; cont : int ref }   (* after the loop; the next pass *)

let frames : frame list ref = ref []

let reach (r : int ref) = if !code_ran > !r then r := !code_ran

(* code that may run: and so may raise, to every enclosing try *)
let bump () =
  incr code_ran; incr loud;
  List.iter (function FTry t -> reach t.exc; reach t.fin | FLoop _ -> ()) !frames

let exit_raise () = List.iter (function FTry t -> reach t.exc; reach t.fin | FLoop _ -> ()) !frames

let exit_return () = List.iter (function FTry t -> reach t.fin | FLoop _ -> ()) !frames

(* break / continue: the finally clauses up to the innermost loop, then that loop's target *)
let exit_loop brk =
  let rec go = function
    | FTry t :: rest -> reach t.fin; go rest
    | FLoop l :: _ -> reach (if brk then l.brk else l.cont)
    | [] -> () in
  go !frames

(* [f ()] inside frame [fr] *)
let within fr f =
  let saved = !frames in
  frames := fr :: saved;
  Fun.protect ~finally:(fun () -> frames := saved) f

let join ns = code_ran := List.fold_left max !code_ran ns

(* Count a unit's code (see above). *)
let count_expr (x : expr) = if exists_expr runs_code x then bump ()

let count_stmts (ss : stmt list) = if List.exists stmt_runs_code ss then bump ()

(* -- within a unit, from its source -- *)

(* a local's type, without recording a closure's capture as lookup_local does *)
let rec peek_local fs name =
  match List.assoc_opt name fs.scoped with
  | Some v -> Some v
  | None -> (
    match Hashtbl.find_opt fs.vars name with
    | Some v -> Some v
    | None when Hashtbl.mem fs.local_names name -> None
    | None -> match fs.outer with Some o -> peek_local o name | None -> None)

(* Whether a name is a local (or self), not a module's constant, class, function or builtin. *)
let rec is_local fs n =
  n = "self" || Hashtbl.mem fs.vars n || Hashtbl.mem fs.local_names n || List.mem_assoc n fs.scoped
  || (match fs.outer with Some o -> is_local o n | None -> false)

(* The type of a name or a field path from one, where it is known: a local's, a field's, a
   module constant's, an Enum member's (Color.RED), a standard module's constant (math.pi). *)
let rec path_ty fs (e : A.expr) =
  match e.desc with
  | A.Name ("self", _) -> Option.map (fun c -> TClass c) fs.self_cls
  | A.Name (n, _) when is_local fs n -> Option.map (fun (v : var) -> v.vty) (peek_local fs n)
  | A.Name (n, _) -> (match Hashtbl.find_opt fs.menv.globals n with Some (GConst k) -> Some k.kty | _ -> None)
  | A.Attribute ({ desc = A.Name (n, _); _ }, _) when not (is_local fs n) -> (
    match Hashtbl.find_opt fs.menv.globals n with
    | Some (GEnum en) -> Some (TEnum en)
    | Some (GModule (MCffi _)) -> None
    | Some (GModule _) -> Some TFloat
    | _ -> None)
  | A.Attribute (b, f) -> (
    match path_ty fs b with
    | Some (TClass c) -> Option.map (fun (fl : field) -> fl.fty) (find_field c f)
    | _ -> None)
  | _ -> None

(* A call of a builtin (a name neither local nor the module's): print(), len(), str() ... *)
let builtin_call fs (e : A.expr) =
  match e.desc with
  | A.Call ({ desc = A.Name (n, _); _ }, _, _) -> not (is_local fs n) && not (Hashtbl.mem fs.menv.globals n)
                                             && not (n = "cls" && (match fctx.binding with Class _ -> true | _ -> false))
  | _ -> false

let call_args (e : A.expr) =
  match e.desc with A.Call (_, args, kws) -> args @ List.map (fun (k : A.keyword) -> k.value) kws | _ -> []

(* Whether an expression's value is of a type whose operations run no code of the program's
   (an int, a str, a Literal, an Enum member, a list of them ...; what a builtin makes of such
   values), as far as the source tells. *)
let rec plain_value fs (e : A.expr) =
  match e.desc with
  | A.Call _ when builtin_call fs e -> List.for_all (plain_value fs) (call_args e)
  | A.Constant _ | A.Compare _ | A.JoinedStr _ -> true   (* a comparison gives a bool *)
  | A.Name _ | A.Attribute _ -> (match path_ty fs e with Some t -> plain_ty t | None -> false)
  | A.BinOp (a, _, b) -> plain_value fs a && plain_value fs b
  | A.UnaryOp (_, a) -> plain_value fs a
  | A.BoolOp (_, xs) | A.Tuple xs | A.List xs -> List.for_all (plain_value fs) xs
  | A.IfExp (_, b, c) -> plain_value fs b && plain_value fs c
  | A.Subscript (v, i) -> plain_value fs v && plain_value fs i
  | _ -> false

(* Whether an expression's own operation may run code of the program's (each constructor
   named, so a new one must be decided here). A builtin given only plain values runs none
   (print("text"), len(xs) of a list of ints); one given an object may (its __str__, __len__,
   __hash__ ...), and so may one given a function (sorted(xs, key=f)). *)
let ast_runs_code fs (e : A.expr) =
  let plain = plain_value fs in
  match e.desc with
  | A.Call ({ desc = A.Name ("isinstance", _); _ }, _, _) when builtin_call fs e -> false   (* (no __instancecheck__: no metaclasses) *)
  | A.Call _ when builtin_call fs e -> not (List.for_all plain (call_args e))
  | A.Call _ | A.Comp _ | A.Yield _ | A.YieldFrom _ | A.Await _
  | A.Lambda _ -> true   (* a lambda's body runs later, when anything may have run *)
  | A.BinOp (a, _, b) -> not (plain a && plain b)
  | A.UnaryOp (_, a) -> not (plain a)
  | A.Compare (a, _, cs) -> not (List.for_all plain (a :: cs))
  | A.BoolOp (_, xs) -> not (List.for_all plain xs)   (* the truth of each operand *)
  | A.IfExp (c, _, _) -> not (plain c)
  | A.Subscript (v, i) -> not (plain v && plain i)
  | A.Dict (ks, _) -> not (List.for_all (function Some k -> plain k | None -> false) ks)   (* hashing the keys *)
  | A.Set xs -> not (List.for_all plain xs)
  | A.FormattedValue (v, _, _) -> not (plain v)
  | A.Attribute (_, f) -> List.exists (fun (c : cls) -> List.exists (fun m -> m.mname = f && is_property m) c.methods) !all_classes   (* a getter *)
  | A.Starred x -> not (plain x)   (* its __iter__ *)
  | A.NamedExpr _ | A.JoinedStr _ | A.Constant _ | A.Name _ | A.List _ | A.Tuple _
  | A.Slice _ -> false

(* Whether an operation the read is an operand of runs its own code only after all its operands
   are evaluated: a call of a function or a method (not a builtin's: print() of an object may
   format it before a later argument is read), an operator, an index, one comparison, a
   display, a formatted value. Not a chained comparison, `and`/`or`, a conditional expression,
   a lambda or a comprehension, whose code may run before the read. *)
let runs_after_operands fs (e : A.expr) =
  match e.desc with
  | A.BinOp _ | A.UnaryOp _ | A.Subscript _ | A.Dict _ | A.Set _ | A.FormattedValue _ | A.NamedExpr _ | A.Attribute _ -> true
  | A.Compare (_, [ _ ], _) -> true
  | A.Call _ -> not (builtin_call fs e)
  | _ -> false

(* Whether nothing in the current unit may run code before the read at [loc] (a field read:
   its attribute expression's place). False where the read is not in the unit. *)
let unit_allows fs (loc : A.loc) =
  let is_read (e : A.expr) = e.loc = loc && (match e.desc with A.Attribute _ -> true | _ -> false) in
  let rec has (e : A.expr) = is_read e || List.exists has (W.children e) in
  let found = ref false in
  let rec ok (e : A.expr) =
    if is_read e then (found := true; true)
    else
      let around = List.exists has (W.children e) in
      (not (ast_runs_code fs e)
       || (around && runs_after_operands fs e)
       (* a builtin around the read, given plain values otherwise: print(label(t.mode)) *)
       || (around && builtin_call fs e && List.for_all (fun a -> has a || plain_value fs a) (call_args e)))
      && List.for_all ok (W.children e) in
  List.for_all ok !current_unit && !found

(* the variables of the loops being looked at (quiet_loop), which have no type yet, with theirs *)
let loop_vars : (string * ty) list ref = ref []

(* -- names an assignment expression binds ---------------------------------------------

   The checker does not check a unit in the order it runs, so what a test before the unit told of
   a name a `:=` in it binds is dropped at the unit's start (drop_rebound), and again before each
   later operand of `and`/`or` and each branch of a conditional expression that binds it: only
   tests inside the unit narrow it then. It is kept where every read of the name is in the
   value of its only `:=` (`node := node.next`). What the unit restores after such an operand
   leaves out the names bound so far ([rebound], [restore]). *)
let rebound : int list ref = ref []

let drop_vars vids narrowed = List.fold_left (fun acc vid -> drop_var vid acc) narrowed vids

(* the names of the statement being checked it dropped something of, for the message *)
let ended : string list ref = ref []

let drop_rebound fs (es : A.expr list) =
  if !W.any_walrus then
    List.iter (fun n ->
        if not (W.reads_before_walrus n es) then
          match peek_local fs n with
          | Some v ->
            let kept = drop_var v.vid fs.narrowed in
            if List.compare_lengths kept fs.narrowed <> 0 then ended := n :: !ended;
            fs.narrowed <- kept
          | None -> ()) (List.concat_map W.walrus_in es)

let restore fs saved = fs.narrowed <- drop_vars !rebound saved

(* The variables the assignment expressions in [x] bind *)
let walrus_ids (x : expr) =
  if not !W.any_walrus then []
  else
    List.concat_map (List.concat_map (fold_stmt (fun acc (s : stmt) ->
        match (s.s, Hashtbl.find_opt walrus_ends s.id) with
        | Assign (v, _), Some (s', _) when s == s' -> v.vid :: acc
        | _ -> acc) [])) (comp_blocks x)

(* The type of a name, or of a plain field of one (path_ty, module variables too) *)
let rec place_ty fs (e : A.expr) =
  match e.desc with
  | A.Name (n, _) when peek_local fs n = None && List.mem_assoc n !loop_vars -> List.assoc_opt n !loop_vars
  | A.Name (n, _) when (not (is_local fs n)) && (match Hashtbl.find_opt fs.menv.globals n with Some (GVar _) -> true | _ -> false) ->
    (match Hashtbl.find_opt fs.menv.globals n with Some (GVar v) -> Some v.vty | _ -> None)
  | A.Attribute (({ desc = A.Name _ | A.Attribute _; _ } as b), f) when (match b.desc with A.Name (n, _) -> is_local fs n || path_ty fs b = None | _ -> true) -> (
    match place_ty fs b with
    | Some (TClass c | TOptional (TClass c)) when plain_field c && not (has_class_value c f) -> Option.map (fun (fl : field) -> fl.fty) (find_field c f)
    | _ -> None)
  | A.Name _ | A.Attribute _ -> path_ty fs e
  | _ -> None

(* [silent]'s forms, by their spelling: an expression that runs nothing, and the type of one that is
   an int, a float, a bool or a str *)
let rec quiet fs (e : A.expr) =
  match e.desc with
  | A.Constant _ | A.Name _ -> true
  | A.Attribute _ -> place_ty fs e <> None
  | A.List xs | A.Tuple xs -> List.for_all (quiet fs) xs
  | A.IfExp (c, a, b) -> basic fs c <> None && quiet fs a && quiet fs b
  | _ -> basic fs e <> None

and basic fs (e : A.expr) =
  let basic = basic fs and quiet = quiet fs in
  let some x = basic x <> None in
  let number x = match basic x with Some t when t <> TStr -> Some t | _ -> None in
  let held (x : A.expr) = match x.desc with A.Name _ | A.Attribute _ -> (match place_ty fs x with Some t -> container t | None -> false) | _ -> false in
  match e.desc with
  | A.Constant (A.Int _) -> Some TInt
  | A.Constant (A.Float _) -> Some TFloat
  | A.Constant (A.Bool _) -> Some TBool
  | A.Constant (A.Str _) -> Some TStr
  | A.Name _ | A.Attribute _ -> (match place_ty fs e with Some t when basic_ty t -> Some t | _ -> None)
  | A.BinOp (a, op, b) -> (
    match basic a, basic b with
    | Some TStr, Some TStr when op = A.Add -> Some TStr
    | Some t, Some u when t <> TStr && u <> TStr -> Some (if t = TFloat || u = TFloat || op = A.Div then TFloat else TInt)
    | _ -> None)
  | A.UnaryOp (A.Not, a) -> if some a || held a then Some TBool else None
  | A.UnaryOp (_, a) -> number a
  | A.Compare (a, [ (A.Is | A.IsNot) ], [ b ]) -> if quiet a && quiet b then Some TBool else None
  | A.Compare (a, ops, bs) -> if List.for_all some (a :: bs) && not (List.exists (fun o -> o = A.Is || o = A.IsNot) ops) then Some TBool else None
  | A.BoolOp (_, xs) -> if List.for_all (fun x -> basic x = Some TBool) xs then Some TBool else None
  | A.IfExp (c, a, b) when some c -> (match basic a, basic b with Some t, Some u when equal_ty t u -> Some t | _ -> None)
  | A.JoinedStr xs -> if List.for_all (fun (x : A.expr) -> match x.desc with
      | A.Constant _ -> true
      | A.FormattedValue (v, _, None) -> some v
      | A.FormattedValue (v, _, Some { desc = A.JoinedStr ys; _ }) -> some v && List.for_all (fun (y : A.expr) -> match y.desc with A.Constant _ -> true | _ -> false) ys
      | _ -> false) xs then Some TStr else None
  | A.Call ({ desc = A.Name (n, _); _ }, args, []) when builtin_call fs e -> (
    match n, args with
    | "len", [ x ] -> if held x || basic x = Some TStr then Some TInt else None
    | "str", [ x ] when some x -> Some TStr
    | "int", [ x ] when some x -> Some TInt
    | "float", [ x ] when number x <> None -> Some TFloat
    | "bool", [ x ] when some x || held x -> Some TBool
    | "abs", [ x ] -> (match number x with Some TBool -> Some TInt | t -> t)
    | ("min" | "max"), x :: _ :: _ -> (match number x with Some t when List.for_all (fun y -> match basic y with Some u -> equal_ty t u | None -> false) args -> Some t | _ -> None)
    | _ -> None)
  | _ -> None

(* A test: its value, or whether a container is empty *)
let quiet_test fs (e : A.expr) = basic fs e <> None || basic fs { e with desc = A.UnaryOp (A.Not, e) } <> None

(* Whether a variable of the module's top being checked is one a function rebinds (Check: it is no
   module variable, vglobal, until the top is checked) *)
let top_rebound : (var -> bool) ref = ref (fun _ -> false)

(* Whether the module's top is being checked (Check.module_init) *)
let in_top = ref false

(* Whether other code may assign [v] while the code being checked runs: a function that shares it, or, for a module
   variable that a function reads, a function checked later, another module, or the top between a generator's steps *)
let shares (v : var) = v.boxed || is_rebound v || !top_rebound v || (v.vglobal <> None && not !in_top)

(* A variable only this function assigns: no narrowing of a shared one ends with its assignment *)
let own_name fs n =
  match peek_local fs n with
  | Some v -> not (Hashtbl.mem shared_vars v.vid || shares v)
  | None -> is_local fs n

let rec quiet_stmt fs (s : A.stmt) =
  let body = List.for_all (quiet_stmt fs) in
  match s.s with
  | A.Assign ([ { desc = A.Name (n, _); _ } ], v) -> own_name fs n && quiet fs v
  | A.Assign ([ ({ desc = A.Attribute _; _ } as t) ], v) -> place_ty fs t <> None && quiet fs v
  | A.AugAssign (t, op, v) ->
    (match t.desc with A.Name (n, _) -> own_name fs n | A.Attribute _ -> true | _ -> false)
    && basic fs { t with desc = A.BinOp (t, op, v) } <> None
  | A.Expr ({ desc = A.Call ({ desc = A.Name ("print", _); _ }, args, []); _ } as e) when builtin_call fs e -> List.for_all (fun a -> basic fs a <> None) args
  | A.Expr { desc = A.Constant _; _ } | A.Pass | A.Break | A.Continue | A.Return None -> true
  | A.Return (Some v) -> quiet fs v
  | A.If (c, a, b) -> quiet_test fs c && body a && body b
  | A.For _ | A.While _ -> quiet_loop fs s
  | _ -> false

(* A loop that runs nothing: what holds before it holds in every pass, and after it *)
and quiet_loop fs (s : A.stmt) =
  match s.s with
  | A.While (c, b, []) -> quiet_test fs c && List.for_all (quiet_stmt fs) b
  | A.For ({ desc = A.Name (n, _); _ }, it, b, []) ->
    let elt = match it.desc with
      | A.Call ({ desc = A.Name ("range", _); _ }, args, []) when builtin_call fs it && List.for_all (fun a -> basic fs a = Some TInt) args -> Some TInt
      | A.Name _ | A.Attribute _ -> (match place_ty fs it with Some (TList t | TTupleOf t) -> Some t | _ -> None)
      | _ -> None in
    (match elt with
     | Some t when own_name fs n ->
       let saved = !loop_vars in
       loop_vars := (n, t) :: saved;
       Fun.protect ~finally:(fun () -> loop_vars := saved) (fun () -> List.for_all (quiet_stmt fs) b)
     | _ -> false)
  | _ -> false

(* the loop about to be checked is one (Check.check_stmt sets it) *)
let loop_is_quiet = ref false

(* The narrowings a loop starts with, and what to do once it has counted its passes *)
let enter_loop narrowed =
  let q = !loop_is_quiet and before = !loud in
  loop_is_quiet := false;
  ((if q then List.filter (fun (id, _) -> not (is_lit_field id)) narrowed else drop_lit_fields narrowed), fun () -> if q then loud := before)

(* Whether the unit's source (see above) runs nothing before the read at [loc] of a variable: beside
   the read stand silent operands only, and what it is an operand of runs after all of them. False
   where the read is not in the unit. *)
let silent_unit fs (loc : A.loc) =
  let is_read (e : A.expr) = e.loc = loc && (match e.desc with A.Attribute _ | A.Name _ -> true | _ -> false) in
  let rec has (e : A.expr) = is_read e || List.exists has (W.children e) in
  let quiet = quiet fs and basic = basic fs in
  (* the operands of [e], one of which holds the read, are evaluated before [e] does anything *)
  let rec ok (e : A.expr) =
    if is_read e then true
    else if not (has e) then quiet e
    else
      let all xs = List.for_all ok xs in
      match e.desc with
      | A.BoolOp (_, xs) -> List.for_all (fun x -> if has x then ok x else basic x <> None) xs
      | A.IfExp (c, a, b) -> (if has c then ok c else quiet_test fs c) && ok a && ok b
      | A.Attribute (x, _) | A.UnaryOp (_, x) | A.FormattedValue (x, _, None) -> ok x
      | A.BinOp (a, _, b) | A.Compare (a, [ _ ], [ b ]) | A.Subscript (a, b) -> ok a && ok b
      | A.List xs | A.Tuple xs -> all xs
      (* (each part's text is made before the next is read) *)
      | A.JoinedStr xs -> List.for_all (fun (x : A.expr) -> match x.desc with
          | A.FormattedValue (v, _, None) when not (has x) -> basic v <> None
          | _ -> has x && ok x || (match x.desc with A.Constant _ -> true | _ -> false)) xs
      (* (print() may write an argument before the next is read) *)
      | A.Call ({ desc = A.Name _; _ }, args, kws) when builtin_call fs e ->
        List.for_all (fun (a : A.expr) -> if has a then ok a else basic a <> None) (args @ List.map (fun (k : A.keyword) -> k.value) kws)
      | A.Call (f, args, kws) -> (match f.desc with A.Name _ -> true | A.Attribute (b, _) -> ok b | _ -> false)
                                 && all (args @ List.map (fun (k : A.keyword) -> k.value) kws)
      | _ -> false in
  List.exists has !current_unit && List.for_all ok !current_unit

(* The place of member [t] among a union's members [ts]. *)
let member_index ts t =
  let rec index i = function [] -> assert false | m :: rest -> if equal_ty m t then i else index (i + 1) rest in
  index 0 ts

(* A union narrowed to [d], a class derived from one of its member classes (isinstance(x, D)):
   that member, read as a D (checked again where it is read, as a field narrowed to a subclass) *)
let subclass_of_member ts (t : ty) =
  match t with
  | TClass d when not (List.exists (equal_ty t) ts) ->
    List.find_map (fun (i, m) -> match m with TClass c when subclass d (generic_of c) -> Some (i, c, d) | _ -> None) (List.mapi (fun i m -> (i, m)) ts)
  | _ -> None

let read_as_subclass (x : expr) (i, c, d) = mk (NarrowedAs (mk (UnionGet (x, i)) (TClass c) x.loc, d, None, Passed)) (TClass d) x.loc

(* An Any narrowed to [t] by isinstance, read as a [t]. *)
let any_get (x : expr) t = Builtin_facts.call_ (AnyGet t) t x.loc [ x ] [ 0 ]

(* Whether only is_type() tells the type, a container with the types of its items or an instance of a generic class: isinstance() names none *)
let asked_by_type = function
  | TList t | TTupleOf t -> t <> TAny
  | TDict (k, v) -> not (k = TStr && v = TAny)
  | TSet _ | TFrozenSet _ | TTuple _ -> true
  | TClass c -> c.targs <> []
  | _ -> false
(* The local that has the value of an Any local as the type that is_type(x, T) found (Check.is_type): what the variable is read as there, one value
   that typed code has as an argument, and not a conversion at each read. By the Any's variable and the type. Lifetime: one program *)
let asked_as : (int * string, var) Hashtbl.t = Hashtbl.create 8

(* A read of local [v]: as what a test narrowed it to. *)
let rec local_expr fs (v : var) loc = held_read v (local_read fs v loc)

and local_read fs (v : var) loc =
  let shared = shares v in
  if shared then Hashtbl.replace shared_vars v.vid ();
  (* (the module's top may assign it while a generator or a coroutine waits between two steps: a call of its next
     step changes it for the code after the yield, as a function that rebinds it does: Hir.may_change) *)
  (match v.vglobal with
   | Some md when fs.gen_elt <> None && not !in_top && List.mem_assoc v.vid fs.narrowed -> Hashtbl.replace rebound_vars (md, v.vname) ()
   | _ -> ());
  (* (another thread may write a module variable at any moment; one that this function writes itself was always read so) *)
  let sure = shared && (v.vglobal = None || not !Syntax.Threads.on || Hashtbl.mem fs.vars v.vname) && List.exists (fun (n, _) ->
      match Hashtbl.find_opt unchecked n with Some (k, n) -> k = v.vid && n = !loud | None -> false) fs.narrowed
                  && silent_unit fs loc in
  match (v.vty, List.assoc_opt v.vid fs.narrowed) with
  | TMaybe _, None -> mk (Local v) v.vty loc
  | _, narrowed ->
  let vty = match v.vty with TMaybe t -> or_none t | t -> t in
  let ty = Option.value narrowed ~default:vty in
  match (vty, ty) with
  | TUnion _, TUnion _ ->
    (* narrowed to some members: still the union, which converts to theirs where expected *)
    let x = mk (Local v) vty loc in
    fctx.narrowed_reads <- (x, ty) :: fctx.narrowed_reads;
    x
  | TUnion ts, _ when subclass_of_member ts ty <> None -> read_as_subclass (mk (Local v) vty loc) (Option.get (subclass_of_member ts ty))
  | TUnion ts, _ ->
    (* narrowed to one member: that member's value *)
    mk (UnionGet (mk (Local v) vty loc, member_index ts ty)) ty loc
  | TAny, t when asked_by_type t -> (
    match Hashtbl.find_opt asked_as (v.vid, ty_name t) with
    | Some a when not shared -> mk (Local a) t loc
    | _ -> Types.dyn_to loc ~target:t (mk (Local v) TAny loc))   (* (it may be another by now) *)
  | TAny, t when t <> TAny -> any_get (mk (Local v) TAny loc) t
  (* a local in a cell that a nested function assigns (nonlocal), or a module variable a function
     rebinds: a call may have changed it, so
     it is read again with a check, as a narrowed field is (SPEC.md 4.3 rows 10, 11) *)
  | (TClass b | TOptional (TClass b)), TClass d when shared && d != b && not d.value ->
    mk (NarrowedAs (mk (Local v) vty loc, d, None, Passed)) ty loc
  | TOptional _, (TOptional _ | TNone) -> mk (Local v) ty loc
  | TOptional _, _ when shared && not sure -> mk (NotNone (mk (Local v) vty loc, Passed)) ty loc
  | _ -> mk (Local v) ty loc

(* A field read where a test narrowed it: as the member left (an `is not None` one checked
   again, a union one's member checked again: a call since the test may have changed it). *)
let narrowed_field fs (x : expr) =
  let lit_narrowed id =
    (* the latest Literal narrowing of the path, while nothing may have changed it since *)
    match List.find_opt (fun (n, _) -> match Hashtbl.find_opt lit_ids n with Some (k, _) -> k = id | None -> false) fs.narrowed with
    | Some (n, t) when snd (Hashtbl.find lit_ids n) = !code_ran && unit_allows fs x.loc -> Some t
    | _ -> None in
  let x =
    match narrow_key x with
    | Some id when id < 0 -> (
    match (x.ty, lit_narrowed id) with
    | (TLiteral _ | TEnum _), Some t -> { x with ty = t }
    | _ ->
    let narrowed = List.assoc_opt id fs.narrowed in
    (* a `T | Any` narrowed: read as the `T | None` it is *)
    let x = match x.ty with TMaybe t when narrowed <> None -> { x with ty = or_none t } | _ -> x in
    match (narrowed, x.ty) with
    | Some (TClass d), (TClass b | TOptional (TClass b)) when d != b && not d.value ->
      (* narrowed to a subclass by isinstance() or `type(x) is C`: checked again where it is read *)
      mk (NarrowedAs (x, d, None, Passed)) (TClass d) x.loc
    | Some t, TOptional _ -> mk (NotNone (x, Passed)) t x.loc
    | Some (TUnion _ as t), TUnion _ -> fctx.narrowed_reads <- (x, t) :: fctx.narrowed_reads; x
    | Some t, TUnion ts when subclass_of_member ts t <> None -> read_as_subclass x (Option.get (subclass_of_member ts t))
    | Some t, TUnion ts ->
      mk (UnionGet (x, member_index ts t)) t x.loc
    | Some t, TAny when asked_by_type t -> Types.dyn_to x.loc ~target:t x
    | Some t, TAny when t <> TAny -> any_get x t   (* checked again: a call may have changed the field *)
    | _ -> x)
    | _ -> x in
  x

(* Whether a read [x] that a test narrowed, checked again as a call may have changed it, needs no check: no code ran
   since the test *)
let still_so fs (x : expr) =
  match x.e with
  | NotNone (y, _) | UnionGet (y, _) | NarrowedAs (y, _, _, _) -> (
    match y.e, narrow_key y with
    | Local v, _ when not (shares v) -> true
    | Local v, _ ->
      (v.vglobal = None || not !Syntax.Threads.on) && List.exists (fun (id, _) -> Hashtbl.find_opt unchecked id = Some (v.vid, !loud)) fs.narrowed && silent_unit fs x.loc
    | _, Some key -> unit_allows fs x.loc && List.exists (fun (id, _) -> Hashtbl.find_opt lit_ids id = Some (key, !code_ran)) fs.narrowed
    | _, None -> true)
  | _ -> true

(* `x == v` of a local x of a Literal type, or of an Enum (whose members are its Literal
   values, as mypy reads it), and a constant v: x's id, its type, the values it may hold and v. *)
let lit_test (a : expr) (b : expr) =
  let side (x : expr) (k : expr) =
    let inner = match x.e with Widen y -> y | _ -> x in
    (* a local's id; a field's path key, and the count when it was read (lit_key) *)
    let key = match inner.e with
      | Local v -> Some (v.vid, false)
      | Field _ -> Option.map (fun id -> (id, true)) (narrow_key inner)
      | _ -> None in
    match (key, inner.ty, Types.lit_of_expr k) with
    | _, TLiteral (_, ls), _ when List.exists is_new_type ls -> None   (* (any value of its base) *)
    | Some (id, ep), TLiteral (base, ls), Some (t, l) when equal_ty t base -> Some ((id, ep), base, ls, l)
    | Some (id, ep), (TEnum en as base), Some (_, (LEnum _ as l)) when not (is_flag en) ->
      Some ((id, ep), base, List.init (List.length en.members) (fun i -> LEnum i), l)
    | _ -> None in
  match side a b with Some r -> Some r | None -> side b a

(* `x == a or x == b` (what `x in (a, b)` is) and `x != a and x != b` (`x not in (a, b)`):
   the narrowings where it holds and where it does not. *)
let lit_group op (xs : expr list) =
  let tests = List.map (fun (x : expr) ->
      match x.e with Compare (o, a, b) when o = op -> lit_test a b | _ -> None) xs in
  match tests with
  | Some (id, base, ps, _) :: _ when List.for_all (function Some (id', _, _, _) -> fst id' = fst id | None -> false) tests ->
    let vs = List.filter_map (Option.map (fun (_, _, _, l) -> l)) tests in
    let inn = List.filter (fun p -> List.mem p vs) ps and out = List.filter (fun p -> not (List.mem p vs)) ps in
    let key, f = id in
    Some ([ (lit_key key f, TLiteral (base, inn)) ], [ (lit_key key f, TLiteral (base, out)) ])
  | _ -> None

(* The narrowing a local's last assignment made (note_assigned), by its id *)
let by_assignment : (int, int * ty) Hashtbl.t = Hashtbl.create 16

(* The local [x] reads, where nothing but its last assignment narrows it and no function shares it *)
let assigned_read fs (x : expr) =
  match x.e with
  | Local v | UnionGet ({ e = Local v; _ }, _) | NarrowedAs ({ e = (Local v | UnionGet ({ e = Local v; _ }, _)); _ }, _, None, _) -> (
    match List.find_opt (fun (id, _) -> id = v.vid) fs.narrowed, Hashtbl.find_opt by_assignment v.vid with
    | Some e, Some e' when e == e' -> Some v
    | _ -> None)
  | _ -> None

(* Among the narrowings of a path: it never runs (`v = 5`, then the body of `if isinstance(v, str)`).
   It is checked with v as declared, and says nothing of what holds after it. *)
let never_id = fresh_neg ()
let never = (never_id, TNone)
let never_runs narrowed = List.mem_assoc never_id narrowed

(* Among the narrowings of a path: the local or field of key [key] has no value left there, every type it may be of
   tested before (assert_never(x) is right there). An id of its own to the key, dropped with what the key's are. It
   says nothing of how x is read, nor of what holds after: x may have changed since where functions share it, and
   assert_never raises then, as CPython's does. *)
let exhausted : (int, int) Hashtbl.t = Hashtbl.create 16
let nothing_left key =
  let id = fresh_neg () in
  Hashtbl.replace path_info id (Option.value (if key < 0 then Hashtbl.find_opt path_info key else None) ~default:(key, ""));
  Hashtbl.replace exhausted id key;
  (id, TNone)
let marked marks fs (x : expr) =
  match base_key x with
  | Some key -> List.exists (fun (id, _) -> Hashtbl.find_opt marks id = Some key) fs.narrowed
  | None -> false
let is_exhausted fs x = marked exhausted fs x

(* Of what a test tells where it does not hold: the key of what has no value left there, if anything has (a field of
   a Literal type or an Enum is known only while no code has run since the tests before) *)
let leaves_nothing narrowed =
  List.find_map (fun (id, t) -> match t with
      | TLiteral (_, []) -> Some (match Hashtbl.find_opt lit_ids id with Some (key, _) -> (key, Defassign.Still) | None -> (id, Defassign.Shared))
      | _ -> Option.map (fun key -> (key, Defassign.Shared)) (Hashtbl.find_opt exhausted id)) narrowed

(* The same of a `T | None` that a test left None of: `is None` leaves nothing else *)
let no_object : (int, int) Hashtbl.t = Hashtbl.create 16
let none_left key = let id, t = nothing_left key in Hashtbl.remove exhausted id; Hashtbl.replace no_object id key; (id, t)
(* What a test told of a bool, by the id among the narrowings: its key, and which it is (of a union: which, if it is a bool) *)
let known_bool : (int, int * bool) Hashtbl.t = Hashtbl.create 16
let bool_known fs key v = List.exists (fun (id, _) -> Hashtbl.find_opt known_bool id = Some (key, v)) fs.narrowed
(* where the bool x is found to be [v]: nothing, where a test before found it to be the other *)
let bool_is fs (x : expr) v =
  let key = Option.get (base_key x) in
  if bool_known fs key (not v) then nothing_left key
  else begin
    let id, t = nothing_left key in
    Hashtbl.remove exhausted id;
    Hashtbl.replace known_bool id (key, v);
    (id, t)
  end
(* Whether every object of class [c] is one isinstance(x, d) takes *)
let all_of (c : cls) (d : cls) = List.exists (fun k -> generic_of k == d) (c :: strict_ancestors c)

(* The tests isinstance() folds to True (Check.isinstance_one), with the key of what they test *)
let always_so : (expr * int) list ref = ref []
let always (c : expr) (x : expr) = Option.iter (fun key -> always_so := (c, key) :: !always_so) (base_key x); c

(* The calls that a test of their argument's type follows (Check.told), with the test: what it narrows, they do *)
let told_by : (expr * expr) list ref = ref []
(* The arguments of those calls, whose classes stay objects (Value_classes): a value has no type to test, and where the test stands for the
   call the program checked no longer shows the parameter the argument was given to *)
let told_of : expr list ref = ref []

(* What a condition narrows, where it holds and where it does not: `x is not None` of an
   optional local; isinstance(x, T) and `x is None` of a union local, to the one member left. *)
let rec narrowings_of fs (c : expr) =
  (* a union local narrows to the members it may still hold: one is read as that member; more
     (or None alone) are kept as a TUnion of them, which only later tests read *)
  let to_members id = function
    | [] -> []
    | [ t ] when t <> TNone -> [ (id, t) ]
    | ts -> [ (id, TUnion ts) ] in
  let possible id ts = match List.assoc_opt id fs.narrowed with
    | Some (TUnion us) -> us
    | Some t when List.exists (equal_ty t) ts -> [ t ]   (* narrowed to one member, tested again *)
    | _ -> ts in
  (* (what a local that functions share is known to be may have changed) *)
  let sure (x : expr) = match x.e with Local v -> not (shares v) | _ -> false in
  let split_in x id ts ms =
    let ps = possible id ts in
    let inn p = List.exists (equal_ty p) ms in
    (* a side that leaves nothing never runs: there x is what the test says, of what it is declared *)
    let side keep =
      match List.filter keep ps with
      | [] when sure x -> never :: nothing_left id :: to_members id (List.filter keep ts)
      | [] when not (List.mem TNone ms) && List.exists keep ms -> to_members id ms
      | [] -> [ nothing_left id ]
      | left -> to_members id left in
    (side inn, side (fun p -> not (inn p))) in
  let split x id ts m = split_in x id ts [ m ] in
  match c.e with
  | Comp _ when List.mem_assq c !told_by -> narrowings_of fs (List.assq c !told_by)
  | Bool true when List.mem_assq c !always_so -> ([], [ nothing_left (List.assq c !always_so) ])
  | IsNone (({ ty = TClass _; _ } as x), false) when base_key x <> None -> ([], [ nothing_left (Option.get (base_key x)) ])
  | IsNone (({ ty = TOptional t; _ } as x), is) when narrow_key x <> None ->
    let id = Option.get (narrow_key x) in
    let none = match List.assoc_opt id fs.narrowed with
      | Some (TOptional _ | TNone) | None -> [ none_left id ]
      | Some _ -> nothing_left id :: (if sure x then [ never ] else []) in
    let some = (id, t) :: (if marked no_object fs x then [ nothing_left id ] else []) in
    if is then (none, some) else (some, none)
  | IsNone (({ ty = TUnion ts; _ } as x), is) when narrow_key x <> None ->
    let none, other = split x (Option.get (narrow_key x)) ts TNone in
    if is then (none, other) else (other, none)
  (* `if x:` of a `T | None`: a T where it holds (where it does not, an object may be false too) *)
  | Truth ({ ty = TOptional t; _ } as x) when narrow_key x <> None -> ([ (Option.get (narrow_key x), t) ], [])
  | IsInstance (({ ty = TUnion ts; _ } as x), k) when narrow_key x <> None -> split x (Option.get (narrow_key x)) ts (List.nth ts k)
  (* isinstance(x, D) of a union with a member class D derives from (Check.isinstance): a D where
     it holds; where it does not, x may still be that member *)
  | And [ { e = IsInstance (({ ty = TUnion _; _ } as x), k); _ }; { e = InstanceOf ({ e = UnionGet (_, k'); _ }, d); _ } ]
    when k = k' && narrow_key x <> None ->
    ([ (Option.get (narrow_key x), TClass d) ], [])
  | Or (({ e = IsInstance (({ ty = TUnion ts; _ } as x), _); _ } :: _) as xs)
    when narrow_key x <> None
         && List.for_all (fun (y : expr) -> match y.e with IsInstance (z, _) -> narrow_key z = narrow_key x | _ -> false) xs ->
    (* isinstance(x, (A, B)) *)
    let ms = List.map (fun (y : expr) -> match y.e with IsInstance (_, k) -> List.nth ts k | _ -> assert false) xs in
    split_in x (Option.get (narrow_key x)) ts ms
  (* isinstance(x, T) of an Any: a T where it holds; nothing where it does not (still an Any) *)
  (* (dynamic code's dict has keys of any type: it stays an Any, which takes them) *)
  | Call (Builtin { bk = AnyIs (TDict _ | TList _); _ }, _, _) when Types.dynamic_now () -> ([], [])
  | Call (Builtin { bk = IsType _; _ }, _, _) when Types.dynamic_now () -> ([], [])
  | Call (Builtin { bk = AnyIs t | IsType t; _ }, [ x ], _) when narrow_key x <> None ->
    let t = match t with TLiteral (t, []) -> t | t -> t in
    ([ (Option.get (narrow_key x), t) ], [])
  | InstanceOf (({ ty = TClass c; _ } as x), d) when d.tparams <> [] && base_key x <> None && all_of c d ->
    ([], [ nothing_left (Option.get (base_key x)) ])
  | InstanceOf (({ ty = TOptional (TClass c); _ } as x), d) when narrow_key x <> None && all_of c d ->
    let id = Option.get (narrow_key x) in
    ((if d.tparams = [] then [ (id, TClass d) ] else []), [ none_left id ])
  | InstanceOf (({ ty = TOptional (TClass c); _ } as x), d) when d.tparams <> [] && narrow_key x <> None -> ([ (Option.get (narrow_key x), TClass c) ], [])
  | InstanceOf (_, d) when d.tparams <> [] -> ([], [])   (* a generic class: which instance, nothing says *)
  | InstanceOf (x, d) when narrow_key x <> None -> ([ (Option.get (narrow_key x), TClass d) ], [])
  | Or (({ e = InstanceOf (x, _); _ } :: _) as xs)
    when narrow_key x <> None
         && List.for_all (fun (y : expr) -> match y.e with InstanceOf (z, _) -> narrow_key z = narrow_key x | _ -> false) xs -> (
    (* isinstance(x, (C, D)): to the nearest class both derive from, when it is below x's own *)
    let ds = List.map (fun (y : expr) -> match y.e with InstanceOf (_, d) -> d | _ -> assert false) xs in
    let common a b = match List.find_opt (fun k -> subclass b k) (a :: strict_ancestors a) with Some k -> k | None -> a in
    let j = List.fold_left common (List.hd ds) (List.tl ds) in
    match x.ty with
    | TOptional (TClass c) when List.exists (fun (d : cls) -> d.tparams <> []) ds -> ([ (Option.get (narrow_key x), TClass c) ], [])
    | _ when List.exists (fun (d : cls) -> d.tparams <> []) ds -> ([], [])
    | TClass c | TOptional (TClass c) when j != unself c && subclass j (unself c) -> ([ (Option.get (narrow_key x), TClass j) ], [])
    | _ -> ([], []))
  | Compare (((Syntax.Ast.Eq | NotEq) as op), a, b) when type_test a b <> None ->
    (* type(x) is C: x is a C, exactly *)
    let id, d = Option.get (type_test a b) in
    if op = Syntax.Ast.Eq then ([ (id, TClass d) ], []) else ([], [ (id, TClass d) ])
  | Compare ((A.Eq | A.NotEq) as op, a, b) when lit_test a b <> None ->
    (* a Literal's (an Enum's) value compared with one of them *)
    let (key, f), base, ps, l = Option.get (lit_test a b) in
    let yes = [ (lit_key key f, TLiteral (base, List.filter (( = ) l) ps)) ]
    and no = [ (lit_key key f, TLiteral (base, List.filter (( <> ) l) ps)) ] in
    if op = A.Eq then (yes, no) else (no, yes)
  | Or xs when lit_group A.Eq xs <> None -> Option.get (lit_group A.Eq xs)
  | And xs when lit_group A.NotEq xs <> None ->
    (* `not in` narrows only where it does not hold, as mypy does *)
    let a, _ = Option.get (lit_group A.NotEq xs) in ([], a)
  | Not x -> let a, b = narrowings_of fs x in (b, a)
  | _ when c.ty = TBool && base_key c <> None -> ([ bool_is fs c true ], [ bool_is fs c false ])
  | Compare ((A.Eq | A.NotEq) as op, ({ ty = TBool; _ } as x), { e = Bool v; _ }) when base_key x <> None ->
    let v = if op = A.Eq then v else not v in
    ([ bool_is fs x v ], [ bool_is fs x (not v) ])
  (* (isinstance() of what the tests before left, folded to True) *)
  | And [ { e = Bool true; _ }; y ] when (match y.e with Not z -> z.ty = TBool && base_key z <> None | _ -> y.ty = TBool && base_key y <> None) ->
    narrowings_of fs y
  (* `case True:` of a union with bool: where it does not hold, a bool is the other *)
  | And [ { e = IsInstance (({ ty = TUnion ts; _ } as x), k); _ }; y ] as c'
    when List.nth ts k = TBool && narrow_key x <> None && (match y.e with Not z -> base_key z = narrow_key x | _ -> base_key y = narrow_key x) ->
    let v = match y.e with Not _ -> false | _ -> true in
    let key = Option.get (narrow_key x) in
    let no = if bool_known fs key v then snd (split x key ts TBool) else [ bool_is fs (match y.e with Not z -> z | _ -> y) (not v) ] in
    (in_turn fs fst (match c' with And xs -> xs | _ -> []), no)
  (* each operand under what the earlier ones narrow (as it was checked), its narrowings first *)
  | And xs -> (in_turn fs fst xs, [])
  | Or xs ->
    (* where it holds, one operand held (each where the earlier ones did not): what every
       operand narrows alike (`K(p, "s") | K(p, "t")`: the subject is a K) *)
    let saved = fs.narrowed in
    let rec common acc yes = function
      | [] -> yes
      | x :: later ->
        fs.narrowed <- acc @ saved;
        let a, b = narrowings_of fs x in
        let yes = match yes with
          | Some y when never_runs a -> y
          | None -> a
          | Some y when never_runs y -> a
          | Some y -> List.filter (fun (id, t) -> List.exists (fun (id', t') -> id = id' && equal_ty t t') a) y in
        common (b @ acc) (Some yes) later in
    let yes = Option.value (common [] None xs) ~default:[] in
    fs.narrowed <- saved;
    (yes, in_turn fs snd xs)
  | _ -> ([], [])

(* `type(x) is C` (either way round) of an object x a narrowing key names, C a class below x's
   own (or x's own, of an optional x): x's key and C. *)
and type_test (a : expr) (b : expr) =
  let one (t : expr) (r : expr) =
    match (t.e, r.e) with
    | TypeOf x, TypeRef (TClass d) when narrow_key x <> None && not d.value -> (
      match x.ty with
      | TClass c when d != unself c && subclass d (unself c) -> Some (Option.get (narrow_key x), d)
      | TOptional (TClass c) when subclass d (unself c) -> Some (Option.get (narrow_key x), d)
      | _ -> None)
    | _ -> None in
  match one a b with Some r -> Some r | None -> one b a

and in_turn fs side xs =
  let saved = fs.narrowed in
  let rec go acc = function
    | [] -> acc
    | x :: later ->
      fs.narrowed <- acc @ saved;
      let n = side (narrowings_of fs x) in
      let acc = drop_vars (walrus_ids x) acc in   (* a name this operand binds is another value now *)
      (* a Literal field's narrowing does not hold past a later operand that may run code *)
      let n = if List.exists (exists_expr runs_code) later then drop_lit_fields n else n in
      go (n @ acc) later in
  let all = go [] xs in
  fs.narrowed <- saved;
  all

(* The locals that hold a match statement's subject, a field path (`match x.e:`): what a case tells
   of one it tells of the path, as `isinstance(x.e, A)` would. Each with the path's id and an id of
   its own, in fs.narrowed until something ends the path's narrowings: from then on the two may
   differ. *)
let subjects : (int, int * int) Hashtbl.t = Hashtbl.create 8

let note_subject fs (v : var) key =
  let mark = fresh_neg () in
  Option.iter (Hashtbl.replace path_info mark) (Hashtbl.find_opt path_info key);
  Hashtbl.replace subjects v.vid (key, mark);
  fs.narrowed <- (mark, TNone) :: fs.narrowed

let with_subjects fs narrowed =
  if Hashtbl.length subjects = 0 then narrowed
  else
    List.concat_map (fun (id, t) ->
        let left = Hashtbl.find_opt exhausted id in
        match Hashtbl.find_opt subjects (Option.value left ~default:id) with
        | Some (key, mark) when List.mem_assoc mark fs.narrowed -> [ (id, t); (if left = None then (key, t) else nothing_left key) ]
        | _ -> [ (id, t) ]) narrowed

(* The narrowings of a test, the unchecked ones too (with_unchecked) where the test itself runs no
   code of the program's *)
let narrowings fs c =
  let a, b = narrowings_of fs c in
  let a = with_subjects fs a and b = with_subjects fs b in
  let a = with_count a and b = with_count b in
  if not (silent c) then (a, b) else (with_unchecked a, with_unchecked b)

(* A block that never runs on past its end: it ends in return, raise, break, continue or sys.exit(). *)
let rec exits ?(is_exit = fun (_ : A.stmt) -> false) (body : A.stmt list) =
  match List.rev body with
  | { A.s = A.Return _ | A.Raise _ | A.Break | A.Continue; _ } :: _ -> true
  | { A.s = A.Expr { desc = A.Call ({ desc = A.Name ("assert_never", _); _ }, _, _); _ }; _ } :: _ -> true
  | s :: _ when is_exit s -> true   (* sys.exit() (Check.is_sys_exit) *)
  | { A.s = A.If (_, b, o); _ } :: _ -> exits ~is_exit b && exits ~is_exit o
  | _ -> false

(* Narrowings that survive a block: those of variables the block does not assign. (peek_local: a name
   the block binds for itself, a comprehension's, is no capture of the closure being checked.) *)
let kill_assigned fs narrowed (body : A.stmt list) =
  let names = W.assigned_names body in
  let narrowed = List.filter (fun (id, _) ->
      not (Hashtbl.fold (fun n () acc -> acc || (match peek_local fs n with Some v -> v.vid = id | None -> false)) names false))
      narrowed in
  (* fields of those locals, and fields of the names assigned there *)
  let narrowed = Hashtbl.fold (fun n () acc -> match peek_local fs n with Some v -> drop_var v.vid acc | None -> acc) names narrowed in
  List.fold_left (fun acc f -> drop_field f acc) narrowed (W.assigned_fields body)

(* What holds where paths meet, from what holds at the end of each path that runs on ([ends]):
   the narrowings all of them have, to the same type. *)
let meet ends =
  match ends with
  | [] -> []
  | first :: rest ->
    List.filter (fun (id, t) ->
        List.for_all (fun e -> match List.assoc_opt id e with Some u -> equal_ty t u | None -> false) rest) first

(* The id under which the last assignment of a variable that functions share is kept where the value
   was of a narrower type than the variable: no read is narrowed by it (a call may have assigned
   the variable since: a read checked again would raise where CPython goes on with the new value),
   but where paths meet it stands for a test (`if x is None: x = N()`, then x is an N). *)
let assigned_ids : (int, int) Hashtbl.t = Hashtbl.create 16
let assigned_id vid =
  match Hashtbl.find_opt assigned_ids vid with
  | Some k -> k
  | None ->
    let k = fresh_neg () in
    Hashtbl.replace assigned_ids vid k;
    Hashtbl.replace path_info k (vid, "");
    k

let meet ends =
  let ends = match List.filter (fun e -> not (never_runs e)) ends with [] -> ends | run -> run in
  let known = List.sort_uniq compare (List.concat_map (fun e -> List.filter_map (fun (id, _) -> if id >= 0 then Some id else None) e) ends) in
  meet (List.map (fun e ->
      e @ List.filter_map (fun vid ->
          if List.mem_assoc vid e then None
          else Option.map (fun t -> (vid, t)) (Option.bind (Hashtbl.find_opt assigned_ids vid) (fun k -> List.assoc_opt k e))) known) ends)

(* [narrowed] and, after it, those of [more] for ids it has not *)
let add_missing narrowed more =
  narrowed @ List.filter (fun (id, _) -> not (List.mem_assoc id narrowed)) more

(* What an assignment of a value of type [given] (its type before it becomes the field's) to a
   field of type [fty] narrows the field to, as mypy does: the optional's value, or the union's
   member it is. None for a value that may be None or is no one member. *)
let assigned_narrowing fty given =
  match ((match fty with TMaybe t -> or_none t | t -> t), given) with
  | _, (TNone | TOptional _ | TUnion _ | TAny) -> None
  | TOptional t, _ -> Some t
  | TUnion ts, _ when List.exists (equal_ty given) ts -> Some given
  | _ -> None

(* The same of a variable [v], just assigned a value of type [given]. The entry is remembered:
   a match statement asks the variable for every type it may have (forget_assigned). *)
let note_assigned fs (v : var) given =
  let shared = shares v in
  let t = match (v.vty, given) with
    | _ when shared -> assigned_narrowing v.vty given
    (* what nothing else can change: an object of a subclass read as one (local_read), a union's
       member that the value is converted to (an int where a float is, an object of a subclass) *)
    | TOptional (TClass b), TClass d when d != b && subclass d b && not d.value && d.tparams = [] && not (is_protocol b) -> Some given
    | TUnion ts, TInt when List.mem TFloat ts && not (List.mem TInt ts) -> Some TFloat
    | TUnion ts, TClass _ when not (List.exists (equal_ty given) ts) -> List.find_opt (fun m -> Types.assignable ~target:m given) ts
    | _ -> assigned_narrowing v.vty given in
  Option.iter (fun t ->
      if shared then fs.narrowed <- (assigned_id v.vid, t) :: fs.narrowed
      else begin
        let entry = (v.vid, t) in
        Hashtbl.replace by_assignment v.vid entry;
        fs.narrowed <- entry :: List.filter (fun (id, _) -> id <> v.vid) fs.narrowed
      end) t

(* [v] as it is declared, where only its last assignment narrows it *)
let forget_assigned fs (v : var) =
  match List.find_opt (fun (id, _) -> id = v.vid) fs.narrowed, Hashtbl.find_opt by_assignment v.vid with
  | Some e, Some e' when e == e' -> fs.narrowed <- List.filter (fun (id, _) -> id <> v.vid) fs.narrowed
  | _ -> ()
