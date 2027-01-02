(* SPDX-License-Identifier: MIT *)
(* The HIR for the interpreter (Interp): the function that is being translated, its locals, and small pieces of code. *)

(* Every match here is exhaustive with no catch-all over a variant (warnings 4 and 8 are
   errors): a constructor added to the HIR stops the build until this file decides about it.
   A match marked [@warning "-4"] keeps only wildcards inside constructor arguments (any value
   there). *)
[@@@warning "@4@8@11@12"]

open Hir
open Interp_tables
module F = Formal_hir

(* The translation of an expression, any of whose parts may be any other: Interp sets it, to Interp_code.any_expr *)
let translate_expr : (env -> fctx -> pre -> expr -> F.expr) ref = ref (fun _ _ _ _ -> assert false)

(* The expression [x]; what must run before it is put at the end of [pre] *)
let expr env ctx (pre : pre) (x : expr) : F.expr = !translate_expr env ctx pre x

let fresh ctx = let i = ctx.n in ctx.n <- i + 1; i

let local ctx (v : var) =
  match Hashtbl.find_opt ctx.tbl v.vid with
  | Some i -> i
  | None -> let i = fresh ctx in Hashtbl.add ctx.tbl v.vid i; i

let xp op args = F.X (F.XPrim op, args)
let truth e = xp F.PTruth [ e ]
let str s = F.Str (cps s)
let int n = F.Int (zint n)
let raise_ e = F.ExprStmt (F.X (F.XRaise, [ e ]))
let new_exc name args = F.X (F.XExc (xb name), args)

let binop (op : Syntax.Ast.binop) : F.binop =
  match op with
  | Add -> F.Add | Sub -> F.Sub | Mult -> F.Mult | FloorDiv -> F.FloorDiv | Mod -> F.Mod | Pow -> F.Pow
  | LShift -> F.LShift | RShift -> F.RShift | BitAnd -> F.BitAnd | BitOr -> F.BitOr | BitXor -> F.BitXor
  | Div | MatMult -> outside "the operator / or @ here"

let arith op a b = match (op : Syntax.Ast.binop) with Div -> xp F.PTrueDiv [ a; b ] | (Syntax.Ast.Add | Syntax.Ast.Sub | Syntax.Ast.Mult | Syntax.Ast.MatMult | Syntax.Ast.Mod | Syntax.Ast.Pow | Syntax.Ast.LShift | Syntax.Ast.RShift | Syntax.Ast.BitOr | Syntax.Ast.BitXor | Syntax.Ast.BitAnd | Syntax.Ast.FloorDiv) -> xp (F.PBin (binop op)) [ a; b ]

(* A fixed-width integer value kept in its type: the int wrapped modulo the width (two's
   complement for a signed one); f64 is a float, f32 (its rounding) is not modelled. *)
let wrap_fixed (k : fixed) (v : F.expr) =
  let w = match k with I8 | U8 -> 8 | I16 | U16 -> 16 | I32 | U32 -> 32 | I64 | U64 -> 64 | F32 | F64 -> 0 in
  match k with
  | F32 -> outside "the type f32"
  | F64 -> xp F.PToFloat [ v ]
  | I8 | I16 | I32 | I64 ->
    let h = F.Int (Z.shift_left Z.one (w - 1)) and m = F.Int (Z.shift_left Z.one w) in
    xp (F.PBin F.Sub) [ xp (F.PBin F.Mod) [ xp (F.PBin F.Add) [ v; h ]; m ]; h ]
  | U8 | U16 | U32 | U64 -> xp (F.PBin F.Mod) [ v; F.Int (Z.shift_left Z.one w) ]

(* An operation's result of type [t]: wrapped when [t] is a fixed-width integer, or an int of a
   program built with 64-bit ints (bigint=False). *)
let keep_fixed (t : ty) (v : F.expr) =
  match[@warning "-4"] t with TInt when not !Syntax.Int_mode.bigint -> wrap_fixed I64 v | TFixed (F64 | F32) -> v | TFixed k -> wrap_fixed k v | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> v

let cmpop (op : Syntax.Ast.cmpop) : F.cmpop option =
  match op with
  | Eq -> Some F.Eq0 | NotEq -> Some F.NotEq | Lt -> Some F.Lt0 | LtE -> Some F.LtE | Gt -> Some F.Gt0 | GtE -> Some F.GtE
  | Syntax.Ast.Is
  | Syntax.Ast.IsNot
  | Syntax.Ast.In
  | Syntax.Ast.NotIn -> None

(* list.sort(key=f) whose key may add to a list: CPython's ValueError where the list's
   allocation changed while the keys were computed (its allocated size, -1 meanwhile, set by any
   resize), which is where something was added to it, even if taken out again. The list being
   sorted so (a global, None otherwise), and whether it grew meanwhile. *)
let sort_watch = ref false
let sorting_global env = global env { (Semantic.Context.new_var "$sorting" TInt) with vglobal = Some "$" }
let grown_global env = global env { (Semantic.Context.new_var "$grown" TBool) with vglobal = Some "$" }

(* What adding [arg] (pure; None: one item) to the list [target] (pure) notes first: a list or
   tuple added grows it only where not empty; another iterable is not modelled *)
let grow_note env (target : F.expr) (arg : F.expr option) : F.stmt list =
  if not !sort_watch then []
  else
    let set = F.SetGlobal (grown_global env, F.Bool true) in
    let on_it = match arg with
      | None -> [ set ]
      | Some a -> [ F.If (xp (F.PTypeIs 5) [ a ], [ F.If (xp (F.PCmp F.Gt0) [ xp F.PLen [ a ]; int 0 ], [ set ], []) ],
                          [ F.ExprStmt (F.Neg (F.Bool true)) ]) ] in
    [ F.If (xp F.PIs [ target; F.Global (sorting_global env) ], on_it, []) ]

(* [xs] * [n] of a list of [elem]s (both pure): the runtime's fatal error where the list's own
   bytes are past the heap's range and CPython's 8 bytes an item are not past 2**60 (which is the
   MemoryError Prims.rep_error gives). A slot's bytes are a lower bound: a bool's 1, a
   fixed-width integer's its width, an int's, a float's or a reference's 8, any other's 1. *)
let list_repeat_check (elem : ty) (xs : F.expr) (n : F.expr) : F.stmt list =
  let slot = match elem with
    | TBool -> 1
    | TFixed (I8 | U8) -> 1 | TFixed (I16 | U16) -> 2 | TFixed (I32 | U32 | F32) -> 4 | TFixed (I64 | U64 | F64) -> 8
    | TInt | TFloat | TStr | TList _ | TDict _ | TSet _ | TFrozenSet _ | TBytes | TByteArray | TArray _ -> 8
    | TClass c when not c.value -> 8
    | TClass _ | TNone | TTuple _ | TTupleOf _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _
    | TExcType | TTraceback | TEnum _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _ -> 1 in
  let count = xp (F.PBin F.Mult) [ xp F.PLen [ xs ]; n ] in
  let mem_cap = F.Int (Z.shift_left Z.one 60) and own_cap = F.Int (Z.shift_left Z.one 38) in
  [ F.If (F.And (xp (F.PCmp F.Gt0) [ n; int 0 ],
                 F.And (xp F.PNot [ xp (F.PCmp F.Lt0) [ mem_cap; xp (F.PBin F.Mult) [ count; int 8 ] ] ],
                        xp (F.PCmp F.Lt0) [ own_cap; xp (F.PBin F.Mult) [ count; int slot ] ])),
          [ F.ExprStmt (xp F.PFatal [ str "Fatal error: memory exhaustion\nout of memory: a request larger than the heap can ever hold" ]) ], []) ]

(* x op= e of a list, set or dict: the object itself changes ([cur] a pure expression) *)
let in_place ?(note = fun _ _ -> []) ctx (t : ty) op (cur : F.expr) (e : F.expr) : F.stmt list option =
  let redo fill =
    let tmp = fresh ctx in
    Some [ F.Assign (tmp, arith op cur e); F.ExprStmt (xp F.PClear [ cur ]); F.ExprStmt (xp fill [ cur; F.Local tmp ]) ] in
  match (t, (op : Syntax.Ast.binop)) with
  | TList _, Add -> let tmp = fresh ctx in Some ((F.Assign (tmp, e) :: note cur (F.Local tmp)) @ [ F.ExprStmt (xp F.PExtend [ cur; F.Local tmp ]) ])
  | TList elem, Mult ->
    let n = fresh ctx in
    Option.map (fun r -> (F.Assign (n, e) :: list_repeat_check elem cur (F.Local n)) @ r)
      (let tmp = fresh ctx in
       Some [ F.Assign (tmp, arith op cur (F.Local n)); F.ExprStmt (xp F.PClear [ cur ]); F.ExprStmt (xp F.PExtend [ cur; F.Local tmp ]) ])
  | TByteArray, Add -> Some [ F.ExprStmt (xp F.PExtend [ cur; e ]) ]
  | TByteArray, Mult -> redo F.PExtend
  | (TSet _ | TDict _), BitOr -> Some [ F.ExprStmt (xp F.PUpdate [ cur; e ]) ]
  | TSet _, (BitAnd | Sub | BitXor) -> redo F.PUpdate
  | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _), (Syntax.Ast.Add | Syntax.Ast.Sub | Syntax.Ast.Mult | Syntax.Ast.MatMult | Syntax.Ast.Div | Syntax.Ast.Mod | Syntax.Ast.Pow | Syntax.Ast.LShift | Syntax.Ast.RShift | Syntax.Ast.BitOr | Syntax.Ast.BitXor | Syntax.Ast.BitAnd | Syntax.Ast.FloorDiv) -> None

(* A dict view's value is its dict (the view's kind is its type's): read where it is used, as
   the list of its elements then, which keeps it live as CPython's view is *)
let view_list (w : dview) (d : F.expr) =
  match w with VKeys -> xp F.PListOf [ xp F.PKeys [ d ] ] | VValues -> xp F.PValues [ d ] | VItems -> xp F.PItems [ d ]
let view_val (e : expr) (v : F.expr) = match e.ty with TDictView (w, _, _) -> view_list w v | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> v
let rec nested_view (t : ty) =
  match t with
  | TDictView _ -> true
  | TList t | TTupleOf t | TOptional t | TSet t | TFrozenSet t -> nested_view t
  | TTuple ts | TUnion ts -> List.exists nested_view ts
  | TDict (k, v) -> nested_view k || nested_view v
  | TInt
  | TFloat
  | TBool
  | TStr
  | TBytes
  | TByteArray
  | TArray _
  | TNone
  | TClass _
  | TIter _
  | TGen _
  | TCoro _
  | TJob _
  | TExecutor
  | TExcType
  | TTraceback
  | TEnum _
  | TFixed _
  | TFunc _
  | TVar _
  | TAny
  | TType _
  | TLiteral _ | TMaybe _ -> false
(* a frozenset is a set here, whose text only its type tells apart *)
let rec has_frozen (t : ty) =
  match t with
  | TFrozenSet _ -> true
  | TDictView (_, k, v) -> has_frozen k || has_frozen v
  | TList t | TTupleOf t | TOptional t | TSet t -> has_frozen t
  | TTuple ts | TUnion ts -> List.exists has_frozen ts
  | TDict (k, v) -> has_frozen k || has_frozen v
  | TInt
  | TFloat
  | TBool
  | TStr
  | TBytes
  | TByteArray
  | TArray _
  | TNone
  | TClass _
  | TIter _
  | TGen _
  | TCoro _
  | TJob _
  | TExecutor
  | TExcType
  | TTraceback
  | TEnum _
  | TFixed _
  | TFunc _
  | TVar _
  | TAny
  | TType _
  | TLiteral _ | TMaybe _ -> false
let view_text (e : expr) (v : F.expr) =
  match e.ty with
  | TDictView (w, _, _) -> F.Format [ str (dview_name w ^ "("); F.X (F.XShow true, [ view_list w v ]); str ")" ]
  | t when nested_view t -> outside "a dict view shown inside a %s" (ty_name t)
  | TFrozenSet t when (match[@warning "-4"] v with F.Local _ | F.Global _ -> true | _ -> false) && not (has_frozen t) ->
    F.Format [ str "frozenset("; F.IfExp (xp (F.PCmp F.Eq0) [ xp F.PLen [ v ]; F.Int Z.zero ], str "", F.X (F.XShow false, [ v ])); str ")" ]
  | t when has_frozen t -> outside "a frozenset shown inside a %s" (ty_name t)
  | TInt
  | TFloat
  | TBool
  | TStr
  | TBytes
  | TByteArray
  | TArray _
  | TNone
  | TList _
  | TTuple _
  | TTupleOf _
  | TClass _
  | TOptional _
  | TIter _
  | TGen _
  | TCoro _
  | TJob _
  | TExecutor
  | TDict _
  | TSet _
  | TFrozenSet _
  | TExcType
  | TTraceback
  | TEnum _
  | TFixed _
  | TFunc _
  | TVar _
  | TUnion _
  | TAny
  | TType _
  | TLiteral _ | TMaybe _ -> F.X (F.XShow false, [ v ])

let compare op a b =
  match cmpop op with
  | Some o -> xp (F.PCmp o) [ a; b ]
  | None -> (
    match op with
    | Is -> xp F.PIs [ a; b ]
    | IsNot -> xp F.PNot [ xp F.PIs [ a; b ] ]
    | In -> xp F.PContains [ a; b ]
    | NotIn -> xp F.PNot [ xp F.PContains [ a; b ] ]
    | Syntax.Ast.Eq
    | Syntax.Ast.NotEq
    | Syntax.Ast.Lt
    | Syntax.Ast.LtE
    | Syntax.Ast.Gt
    | Syntax.Ast.GtE -> assert false)

(* An expression whose value cannot change while other code runs before it is used. *)
let pure (e : F.expr) = match[@warning "-4"] e with F.Int _ | F.Bool _ | F.None_ | F.Str _ | F.Local _ | F.X (F.XFloat _, []) -> true | (F.Arith _ | F.Neg _ | F.Not _ | F.Compare _ | F.And _ | F.Or _ | F.IfExp _ | F.Call _ | F.Field _ | F.IsNone _ | F.NotNone _ | F.Concat _ | F.StrCompare _ | F.Len _ | F.Format _ | F.ListLit _ | F.Index _ | F.Append _ | F.Global _ | F.X _) -> false

let class_test env (c : cls) v =
  let c = canon c in
  if c.cbuiltin then xp (F.PIsExc [ xb c.cname ]) [ v ] else xp (F.PIsInst [ cls_index env c ]) [ v ]

(* The test of a type on a value, a bool. *)
let rec type_test env (t : ty) (v : F.expr) : F.expr =
  match t with
  | TInt -> xp (F.PTypeIs 0) [ v ]
  | TBool -> xp (F.PTypeIs 1) [ v ]
  | TFloat -> xp (F.PTypeIs 2) [ v ]
  | TStr -> xp (F.PTypeIs 3) [ v ]
  | TNone -> xp (F.PTypeIs 4) [ v ]
  | TList _ -> xp (F.PTypeIs 5) [ v ]
  | TDict _ -> xp (F.PTypeIs 6) [ v ]
  | TSet _ -> xp (F.PTypeIs 7) [ v ]
  | TTuple _ | TTupleOf _ -> xp (F.PTypeIs 8) [ v ]
  | TBytes -> xp (F.PTypeIs 11) [ v ]
  | TByteArray -> xp (F.PTypeIs 12) [ v ]
  | TArray _ -> outside "a test for an array"
  | TFunc _ -> xp (F.PTypeIs 9) [ v ]
  | TClass c -> class_test env c v
  | TEnum e -> xp (F.PIsInst [ enum_index env e ]) [ v ]
  | TOptional t -> if pure v then F.Or (xp (F.PTypeIs 4) [ v ], type_test env t v) else outside "a test of an optional type"
  | TIter _
  | TGen _
  | TCoro _
  | TJob _
  | TExecutor
  | TDictView _
  | TFrozenSet _
  | TExcType
  | TTraceback
  | TFixed _
  | TVar _
  | TUnion _
  | TAny
  | TType _
  | TLiteral _ | TMaybe _ -> outside "a test of the type %s" (ty_name t)

let exc_of_cls env (c : cls) =
  let c = canon c in
  if c.cbuiltin then xb c.cname else F.XUser (cls_index env c)

let push (pre : pre) s = pre := s :: !pre
let stmts_of (pre : pre) = List.rev !pre

(* Generators. A generator object is a list: its resume function, its state (0 not started,
   -1 finished, k suspended at the k-th resumption point), then the resume function's locals
   from 2 on (local i at index i). The resume function takes the generator and the value sent,
   and gives (True, the value yielded) or (False, the value returned). *)
let is_gen (t : ty) = match t with TIter _ | TGen _ -> true | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> false

let resume_mode (g : F.expr) (mode : F.expr) (v : F.expr) = F.X (F.XCallV, [ F.X (F.XPrim F.PGetItem, [ g; F.Int Z.zero ]); g; mode; v ])
let resume g sent = resume_mode g (F.Int Z.zero) sent
let gen_try_states : int list ref = ref []

(* resume functions -> their states inside a try: a generator left there is closed by CPython
   when it is collected (its handlers and finally run), which this run does not do *)
let gen_try_table : (int, int list) Hashtbl.t = Hashtbl.create 8

let has_yield (s : stmt) = exists_stmt (fun (s : stmt) -> match s.s with Yield _ | YieldFrom _ -> true | (Assign _ | SetField _ | SetIndex _ | AugLocal _ | AugField _ | AugIndex _ | Unpack _ | ExprStmt _ | If _ | While _ | ForRange _ | ForList _ | ForIter _ | Return _ | Break | Continue | Pass | Raise _ | Try _ | With _ | Await _ | SuperInit | BaseInit _) -> false) s
let body_yields (b : stmt list) = List.exists has_yield b

(* A body whose call makes a generator of its own: it yields, or it returns a call of a
   generator function (the form of an overridden generator method, or a nested one) *)
let rec fresh_gen_body (b : stmt list) =
  body_yields b
  || (match[@warning "-4"] b with
      | [ { s = Return (Some { e = Call ((Func f | Generic (f, _)), _, _); _ }); _ } ] -> f.generator <> None || fresh_gen_body f.body
      | _ -> false)

(* The locals assigned once, to a local def of a generator function (anywhere in the program,
   its nested functions too): a call of one makes a generator of its own *)
let gen_locals : (int, func option) Hashtbl.t = Hashtbl.create 16

(* A call that makes a generator of its own *)
let fresh_gen_call (x : expr) =
  match[@warning "-4"] x.e with
  | Call ((Func f | Generic (f, _)), _, _) -> f.generator <> None || fresh_gen_body f.body
  | Call ((Method m | GenericMethod (m, _)), _, _) -> List.for_all (fun (m : meth) -> fresh_gen_body m.mbody) (m :: m.moverrides)
  | Call (Super m, _, _) -> fresh_gen_body m.mbody
  | CallValue ({ e = Local f; _ }, _, _) -> (match Hashtbl.find_opt gen_locals f.vid with Some (Some _) -> true | _ -> false)
  | _ -> false

(* The locals that alone hold the generators they are given: assigned only fresh ones, read only
   by a loop over them or next(), send(), close() and throw(), captured by no closure, neither
   a parameter nor shared. CPython closes such a generator as its function returns (its frame's
   last reference goes); left by an exception, the traceback keeps the frame. *)
let owned_gens : (int, bool) Hashtbl.t = Hashtbl.create 16

(* A generator body whose close may run something: a yield inside a try or a with (its own,
   or through the generator function its body returns a call of) *)
let rec closes_visibly (b : stmt list) =
  List.exists (exists_stmt (fun (s : stmt) ->
      match[@warning "-4"] s.s with
      | Try (t, hs, o, f) -> body_yields t || List.exists (fun (h : handler) -> body_yields h.hbody) hs || body_yields o || body_yields f
      | With (_, _, _, _, w) -> body_yields w
      | _ -> false)) b
  || (match[@warning "-4"] b with
      | [ { s = Return (Some { e = Call ((Func f | Generic (f, _)), _, _); _ }); _ } ] -> closes_visibly f.body
      | _ -> false)

let call_closes_visibly (x : expr) =
  match[@warning "-4"] x.e with
  | Call ((Func f | Generic (f, _)), _, _) -> closes_visibly f.body
  | Call ((Method m | GenericMethod (m, _)), _, _) -> List.exists (fun (m : meth) -> closes_visibly m.mbody) (m :: m.moverrides)
  | Call (Super m, _, _) -> closes_visibly m.mbody
  | CallValue ({ e = Local f; _ }, _, _) -> (match Hashtbl.find_opt gen_locals f.vid with Some (Some g) -> closes_visibly g.body | _ -> true)
  | _ -> true

(* the owned locals some generator given to which may run something when closed *)
let visible_gens : (int, unit) Hashtbl.t = Hashtbl.create 16

(* where each local is first mentioned in the source: CPython numbers a function's locals in
   that order (its slots), and clears them the last first as the function returns *)
let first_ref : (int, int * int) Hashtbl.t = Hashtbl.create 16
let note_ref (v : var) (l : loc) =
  let k = (l.line, l.col) in
  match Hashtbl.find_opt first_ref v.vid with
  | Some k0 when Stdlib.compare k0 k <= 0 -> ()
  | _ -> Hashtbl.replace first_ref v.vid k

(* the owned module variables (of the first module, assigned at its top), by where they are
   first assigned: CPython clears the module's dict in that order at the program's end *)
let owned_globals : (var * (int * int)) list ref = ref []

let scan_gen_locals ?(root = "") (funcs : func list) (meths : meth list) =
  Hashtbl.reset gen_locals;
  let seen : func list ref = ref [] in   (* by identity: the records are cyclic *)
  let note (v : var) (f : func option) =
    match Hashtbl.find_opt gen_locals v.vid with
    | None -> Hashtbl.replace gen_locals v.vid f
    | Some _ -> Hashtbl.replace gen_locals v.vid None in
  let rec body (b : stmt list) =
    List.iter (iter_stmt (fun (s : stmt) ->
        match[@warning "-4"] s.s with
        | Assign (v, { e = Closure f; _ }) when f.generator <> None || fresh_gen_body f.body -> note v (Some f)
        | Assign (v, _) -> note v None
        | Unpack (vs, _) -> List.iter (fun v -> note v None) vs
        | _ -> ())) b;
    List.iter (iter_expr (fun (x : expr) ->
        match[@warning "-4"] x.e with
        | Closure f when not (List.memq f !seen) -> seen := f :: !seen; body f.body
        | _ -> ())) (block_exprs b) in
  List.iter (fun (f : func) -> if not (List.memq f !seen) then (seen := f :: !seen; body f.body)) funcs;
  List.iter (fun (m : meth) -> body m.mbody) meths;
  (* then the owned generator locals, over the same bodies *)
  Hashtbl.reset owned_gens;
  Hashtbl.reset visible_gens;
  Hashtbl.reset first_ref;
  let bodies = List.map (fun (f : func) -> (f.name = "$init" && f.fmod = root && root <> "", f.body)) !seen
               @ List.map (fun (m : meth) -> (false, m.mbody)) meths in
  let vars : (int, var) Hashtbl.t = Hashtbl.create 16 and first_assign : (int, int * int) Hashtbl.t = Hashtbl.create 16 in
  let bad (v : var) = Hashtbl.replace owned_gens v.vid false in
  let good (v : var) = if not (Hashtbl.mem owned_gens v.vid) then Hashtbl.replace owned_gens v.vid true in
  let uses : (int, int) Hashtbl.t = Hashtbl.create 16 and allowed : (int, int) Hashtbl.t = Hashtbl.create 16 in
  let bump t (v : var) = Hashtbl.replace t v.vid (1 + Option.value (Hashtbl.find_opt t v.vid) ~default:0) in
  List.iter (fun (top, b) ->
      List.iter (iter_stmt (fun (s : stmt) ->
          match[@warning "-4"] s.s with
          | Assign (v, x) ->
            note_ref v s.sloc;
            Hashtbl.replace vars v.vid v;
            let k = (s.sloc.line, s.sloc.col) in
            (match Hashtbl.find_opt first_assign v.vid with
             | Some k0 when Stdlib.compare k0 k <= 0 -> ()
             | _ -> Hashtbl.replace first_assign v.vid k);
            let place_ok = match v.vglobal with None -> true | Some m -> top && m = root in
            if place_ok && not v.boxed && fresh_gen_call x then begin
              good v; if call_closes_visibly x then Hashtbl.replace visible_gens v.vid ()
            end else bad v
          | Unpack (vs, _) -> List.iter bad vs
          | ForList (_, { e = Local v; _ }, _) | ForIter (_, { e = Local v; _ }, _) -> bump allowed v
          | _ -> ())) b;
      List.iter (iter_expr (fun (x : expr) ->
          match[@warning "-4"] x.e with
          | Local v -> bump uses v; note_ref v x.loc
          | Call (Builtin { bk = GenOp _; _ }, { e = Local v; _ } :: _, _) -> bump allowed v
          | Closure f -> List.iter bad f.captures
          | _ -> ())) (block_exprs b)) bodies;
  Hashtbl.filter_map_inplace (fun vid ok ->
      Some (ok && Hashtbl.find_opt uses vid = Hashtbl.find_opt allowed vid)) owned_gens;
  owned_globals :=
    List.sort (fun (_, a) (_, b) -> Stdlib.compare a b)
      (Hashtbl.fold (fun vid ok acc ->
           match Hashtbl.find_opt vars vid with
           | Some v when ok && v.vglobal <> None && Hashtbl.mem visible_gens vid ->
             (v, Option.value (Hashtbl.find_opt first_assign vid) ~default:(0, 0)) :: acc
           | _ -> acc) owned_gens [])

let gen_store_mark = F.ExprStmt (F.X (F.XPrim F.PTuple, [ F.Str (List.map Char.code [ '\000'; 'g'; 's' ]) ]))
(* where a generator's handler adds the frame's entry to the exception [x] it caught: written
   out once the lines the frame may run are known (gen_body) *)
let tb_mark_text = List.map Char.code [ '\000'; 't'; 'b' ]
let tb_mark (x : F.expr) = F.ExprStmt (F.X (F.XPrim F.PTuple, [ F.Str tb_mark_text; x ]))

let spill ctx pre e = if pure e then e else (let t = fresh ctx in push pre (F.Assign (t, e)); F.Local t)

(* a op b kept in type [t]. A shift of a fixed-width integer by 64 or more shifts everything out,
   whatever the count: by 64, as the runtime takes a count past 64 bits. *)
let fixed_arith ctx pre (t : ty) op a b =
  match[@warning "-4"] t, (op : Syntax.Ast.binop) with
  | TFixed _, (LShift | RShift) ->
    let a = spill ctx pre a in
    let b = spill ctx pre b in
    keep_fixed t (arith op a (F.IfExp (xp (F.PCmp F.Gt0) [ b; int 64 ], int 64, b)))
  | _ -> keep_fixed t (arith op a b)

(* An int whose text is made: past 4300 digits, CPython's ValueError *)
let short_int ctx pre (a : F.expr) =
  match[@warning "-4"] a with
  | F.Int n when Z.numbits n < 14000 -> a
  | _ ->
    let a = spill ctx pre a in
    let limit = F.Int (Z.pow (Z.of_int 10) 4300) in
    push pre (F.If (F.Or (xp (F.PCmp F.GtE) [ a; limit ], xp (F.PCmp F.GtE) [ xp F.PNeg [ a ]; limit ]),
                    [ raise_ (new_exc "ValueError" [ str "Exceeds the limit (4300 digits) for integer string conversion; use sys.set_int_max_str_digits() to increase the limit" ]) ], []));
    a

(* An int as a float: from halfway between the largest float and 2**1024 on, CPython's OverflowError *)
let float_of ctx pre (t : ty) (a : F.expr) =
  match[@warning "-4"] t, a with
  | TInt, F.Int n when Z.numbits n < 1000 -> xp F.PToFloat [ a ]
  | TInt, _ when !Syntax.Int_mode.bigint ->
    let a = spill ctx pre a in
    let limit = F.Int (Z.sub (Z.shift_left Z.one 1024) (Z.shift_left Z.one 970)) in
    push pre (F.If (F.Or (xp (F.PCmp F.GtE) [ a; limit ], xp (F.PCmp F.GtE) [ xp F.PNeg [ a ]; limit ]),
                    [ raise_ (new_exc "OverflowError" [ str "int too large to convert to float" ]) ], []));
    xp F.PToFloat [ a ]
  | _ -> xp F.PToFloat [ a ]

(* The same as spill, a local's value too: what a loop runs over, or a `with`'s manager, stays the object it
   was when the body assigns the local. *)
let hold ctx pre e = let t = fresh ctx in push pre (F.Assign (t, e)); F.Local t

(* A method the compiler generates (a dataclass's __repr__, __eq__, the default __str__...):
   no body of its own. *)
let generated (m : meth) = m.mast.body = [] && m.mhost = None

let unset_mark = xp F.PTuple [ str "\000unset" ]

(* What an __eq__ or a __ne__ that returns NotImplemented gives here *)
let declined = xp F.PTuple [ str "\000declined" ]
let has_declined r = xp (F.PCmp F.Eq0) [ r; declined ]

(* A field's name as CPython stores it (Syntax.Mangle has mangled the private ones, __x) *)
let pub (_ : cls) name = name

(* A store of field [fi] (named [name]) of [o], a pure expression: its name recorded where the
   object records its assignment order. *)
let set_field (c : cls) ci (o : F.expr) fi name (v : F.expr) =
  let name = pub c name in
  F.SetField (o, ci, fi, v)
  :: (if !track_order then
        let order = F.Field (o, ci, order_slot c) in
        [ F.If (xp F.PContains [ str name; order ], [], [ F.ExprStmt (xp F.PAppend [ order; str name ]) ]) ]
      else [])

(* An int constant: a u64 one above 2**63 - 1 is held as its int64 bits. *)
let int_lit (t : ty) (n : int64) =
  match[@warning "-4"] t with TFixed U64 when n < 0L -> Z.add (Z.of_int64 n) (Z.shift_left Z.one 64) | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TList _ | TTuple _ | TTupleOf _ | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TExcType | TTraceback | TEnum _ | TFixed _ | TFunc _ | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _) -> Z.of_int64 n

(* A class default's value: a constant. *)
let rec const_value (x : expr) : F.expr =
  match x.e with
  | Int n -> F.Int (int_lit x.ty n)
  | BigInt n -> F.Int (Z.of_string (Syntax.Bigint.to_string n))
  | Float (f, _) -> F.X (F.XFloat f, [])
  | Bool b -> F.Bool b
  | Str t -> str t
  | None_ -> F.None_
  | Neg a -> xp F.PNeg [ const_value a ]
  | ToUnion (_, a) | WidenUnion a -> const_value a   (* a union's value is its member's *)
  | Local _
  | Const _
  | Self
  | Field _
  | Call _
  | Arith _
  | Not _
  | Compare _
  | Chain _
  | And _
  | Or _
  | IfExp _
  | Index _
  | ListLit _
  | TupleLit _
  | Pack _
  | Format _
  | ToFloat _
  | Widen _
  | UnionCast _
  | UnionGet _
  | IsInstance _
  | InstanceOf _
  | NarrowedAs _
  | TypeOf _
  | TypeRef _
  | Closure _
  | FuncRef _
  | GenericRef _
  | BoundMethod _
  | NotNone _
  | HasField _
  | CallValue _
  | Truth _
  | IsNone _
  | Operator _
  | EnumMember _
  | Comp _
  | Bytes _ -> outside "a class default that is not a constant"

let rec classes_below (k : cls) = canon k :: List.concat_map classes_below (canon k).subclasses

(* A field not set on an object of [k]: its class's default (CPython's class attribute), if any. *)
let default_for (k : cls) (f : field) =
  match class_default_of k f.fname with
  | Some fd -> (match fd.fdefault with Some d -> Some (const_value d) | None -> None)
  | None -> None

(* A read of a field that may not be set: the class attribute CPython then finds (a dataclass's
   default, by the object's own class), or its AttributeError. *)
let checked_field env ctx (pre : pre) (o : F.expr) (c : cls) (f : field) =
  let o = spill ctx pre o in
  let t = fresh ctx in
  push pre (F.Assign (t, F.Field (o, cls_index env c, field_index c f)));
  let err = raise_ (new_exc "AttributeError" [ F.Format [ str "'"; xp F.PTypeName [ o ]; str (Printf.sprintf "' object has no attribute '%s'" (pub c f.fname)) ] ]) in
  let ks = List.filter (fun k -> try ignore (cls_index env k); true with Outside _ -> false) (classes_below c) in
  let ks = List.stable_sort (fun a b -> Int.compare (List.length (user_mro b)) (List.length (user_mro a))) ks in
  let absent =
    if List.for_all (fun k -> default_for k f = None) ks then [ err ]
    else [ List.fold_right (fun k rest ->
        F.If (class_test env k o, (match default_for k f with Some d -> [ F.Assign (t, d) ] | None -> [ err ]), [ rest ])) ks err ] in
  push pre (F.If (xp (F.PCmp F.Eq0) [ F.Local t; unset_mark ], absent, []));
  F.Local t

(* The classes with a field of the name a Protocol's attribute has, the deepest first *)
let protocol_classes env (name : string) =
  let has (k : cls) = k.ckind <> CKProtocol && List.exists (fun (g : field) -> g.fname = name) (layout k) in
  List.stable_sort (fun a b -> Int.compare (List.length (user_mro b)) (List.length (user_mro a))) (List.filter has env.classes)

(* A Protocol's attribute read: by the object's own class, each class with that field tested
   (the deepest first); a class answering it otherwise (a property, a class variable) stops. *)
let protocol_read env ctx (pre : pre) (o : F.expr) (name : string) (call : F.expr -> F.expr option) =
  let o = spill ctx pre o in
  let t = fresh ctx in
  let cases = List.map (fun (k : cls) ->
      let sub = ref [] in
      let v = match (if find_method k name <> None then call o else None) with
        | Some v -> v
        | None ->
          let g = List.find (fun (g : field) -> g.fname = name) (layout k) in
          if may_be_unset k g then checked_field env ctx sub o k g else F.Field (o, cls_index env k, field_index k g) in
      (class_test env k o, stmts_of sub @ [ F.Assign (t, v) ])) (protocol_classes env name) in
  let otherwise = match call o with Some v -> F.Assign (t, v) | None -> F.ExprStmt (F.Neg (F.Bool true)) in
  push pre (List.fold_right (fun (c, body) rest -> F.If (c, body, [ rest ])) cases otherwise);
  F.Local t
let protocol_field env ctx pre o (f : field) = protocol_read env ctx pre o f.fname (fun _ -> None)

(* A Protocol's attribute stored: into the object's own class's field, each class with it tested *)
let protocol_store env ctx (o : F.expr) (f : field) (v : F.expr) : F.stmt list =
  let stuck = F.ExprStmt (F.Neg (F.Bool true)) in
  [ List.fold_right (fun (k : cls) rest ->
        let g = List.find (fun (g : field) -> g.fname = f.fname) (layout k) in
        F.If (class_test env k o, set_field k (cls_index env k) o (field_index k g) g.fname v, [ rest ])) (protocol_classes env f.fname) stuck ]

let store_field env ctx (c : cls) (o : F.expr) (f : field) (v : F.expr) : F.stmt list =
  if (canon c).ckind = CKProtocol then protocol_store env ctx o f v else set_field c (cls_index env c) o (field_index c f) f.fname v

(* A range loop's step: reversed(range(..., -2**63)) counts up by 2**63, which the HIR's int64
   holds as -2**63 again (its start the range's last value) *)
let range_step (start : expr) step =
  match[@warning "-4"] start.e with
  | Call (Builtin { bk = RangeLast; _ }, _, _) when step = Int64.min_int -> Z.neg (Z.of_int64 step)
  | Int _
  | Float _
  | Bool _
  | Str _
  | None_
  | Local _
  | Const _
  | Self
  | Field _
  | Call _
  | Arith _
  | Neg _
  | Not _
  | Compare _
  | Chain _
  | And _
  | Or _
  | IfExp _
  | Index _
  | ListLit _
  | TupleLit _
  | Pack _
  | Format _
  | ToFloat _
  | Widen _
  | ToUnion _
  | WidenUnion _
  | UnionCast _
  | UnionGet _
  | IsInstance _
  | InstanceOf _
  | NarrowedAs _
  | TypeOf _
  | TypeRef _
  | Closure _
  | FuncRef _
  | GenericRef _
  | BoundMethod _
  | NotNone _
  | HasField _
  | CallValue _
  | Truth _
  | IsNone _
  | Operator _
  | EnumMember _
  | Comp _
  | Bytes _ | BigInt _ -> Z.of_int64 step

(* Tracebacks (e.__traceback__, the traceback module, an __exit__'s third argument): kept only
   by a program that reads them. As the runtime (tb_here, SNK_HERE_), each frame of the program's
   own an exception passes adds its entry, outermost first: a statement's line where it raised or
   a call in it did, a compound statement's (its test, its iterable) where its header did; a bare
   raise adds none. An entry is a tuple (function, file, line, source line, next entry or None);
   an exception's traceback is in a global dict, by identity. *)
let tb_watch = ref false
let mod_files : (string, string * string array) Hashtbl.t = Hashtbl.create 8

(* The host replayed (snakehead-formal interp, SNAKEHEAD_INTERP_REPLAY): the events of the trace the compiled
   program wrote (runtime trace.hpp), each (kind, name, its fields as written, its values
   decoded); host code's calls, returns, raises, its calls of script code and its lines are
   taken from them in order, each call checked against the one the program makes. *)
type host_event = { hkind : string; hname : string; hraw : string list }
let host_events : host_event list ref = ref []
let host_funcs_of : func list ref = ref []
let host_classes_of : cls list ref = ref []
let rec host_rooted (c : cls) = c.chost <> None || (match c.base with Some b -> host_rooted (canon b) | None -> false)

let unescape_field (t : string) =
  let b = Buffer.create (String.length t) in
  let n = String.length t in
  let rec go i =
    if i < n then
      if t.[i] = '\\' && i + 1 < n then begin
        Buffer.add_char b (match t.[i + 1] with 'n' -> '\n' | 't' -> '\t' | c -> c);
        go (i + 2)
      end else (Buffer.add_char b t.[i]; go (i + 1)) in
  go 0;
  Buffer.contents b

let parse_host_trace (text : string) : host_event list =
  List.filter_map (fun line ->
      let line = if String.length line > 0 && line.[String.length line - 1] = '\r' then String.sub line 0 (String.length line - 1) else line in
      if line = "" then None
      else match String.split_on_char '\t' line with
        | k :: rest ->
          let rest = List.map unescape_field rest in
          (match k, rest with
           | ("C" | "B"), name :: args -> Some { hkind = k; hname = name; hraw = args }
           | ("R" | "O" | "F" | "X" | "I"), v :: more -> Some { hkind = k; hname = v; hraw = more }
           | "E", [ c; m ] -> Some { hkind = k; hname = c; hraw = [ m ] }
           | "Q", [] -> Some { hkind = k; hname = ""; hraw = [] }
           | _ -> failwith ("an event of the host trace: " ^ line))
        | [] -> None) (String.split_on_char '\n' text)

(* the markers of safe points (safe_marked): no statement of the program has a negative id *)
let safe_id = -1
let block_safe_id = -2
let rec breaks_out (b : stmt list) =
  List.exists (fun (s : stmt) -> match[@warning "-4"] s.s with
      | Break -> true
      | If (_, a, c) -> breaks_out a || breaks_out c
      | Try (a, hs, c, d) -> breaks_out a || List.exists (fun (h : handler) -> breaks_out h.hbody) hs || breaks_out c || breaks_out d
      | With (_, _, _, _, a) -> breaks_out a
      | _ -> false) b
let sp_global env = global env { (Semantic.Context.new_var "$hsp" TInt) with vglobal = Some "$" }   (* safe points since the last event *)

let hglobal env name = global env { (Semantic.Context.new_var name (TList TNone)) with vglobal = Some "$" }
let trace_global env = hglobal env "$htrace"   (* the events: (kind, name, fields, values) *)
let tpos_global env = hglobal env "$htpos"     (* the next event's index *)
let objs_global env = hglobal env "$hobjs"     (* the objects numbered: [object, "h" or "o", n] *)
let count_global env = hglobal env "$hcount"   (* the objects numbered so far *)
let unseen_global env = hglobal env "$hunseen" (* the objects whose type script code cannot see *)
let cbexc_global env = hglobal env "$hcbexc"   (* what the script code host code called raised *)

(* The causes `raise X from Y` gave: a dict from the exception (by identity) to its cause, a
   hidden global the start sets. *)
let causes_global env =
  global env { (Semantic.Context.new_var "$causes" (TDict (TNone, TNone))) with vglobal = Some "$" }
(* e.__traceback__ ([e] pure): None where no frame added an entry; a stand-in where not kept *)
let tb_value (e : F.expr) = if !tb_watch then F.Field (e, 0, tb_slot) else str "<traceback>"

(* a virtual clock, in nanoseconds: each reading moves it on by one, sleep() by the time asked;
   time() counts from a fixed moment (2027-01-15) *)
let clock_global env =
  global env { (Semantic.Context.new_var "$clock" TInt) with vglobal = Some "$" }

let band a b = xp (F.PBin F.BitAnd) [ a; b ]
let bxor a b = xp (F.PBin F.BitXor) [ a; b ]
let shr a k = xp (F.PBin F.RShift) [ a; F.Int (Z.of_int k) ]
let shl a k = xp (F.PBin F.LShift) [ a; F.Int (Z.of_int k) ]
let addi a b = xp (F.PBin F.Add) [ a; b ]
let subi a b = xp (F.PBin F.Sub) [ a; b ]
let muli a b = xp (F.PBin F.Mult) [ a; b ]
let zi s = F.Int (Z.of_string s)

(* each exception's __notes__ (add_note), by identity *)
let notes_global env =
  global env { (Semantic.Context.new_var "$notes" (TDict (TNone, TNone))) with vglobal = Some "$" }

(* The hashes CPython keeps with the keys of a dict or set whose keys have a user __eq__: by the
   container's id, a dict of each key's hash when it went in; None after a key was taken out
   (CPython's table then has dummies, which change the order it meets equal hashes in) *)
let htab_global env =
  global env { (Semantic.Context.new_var "$htab" (TDict (TNone, TNone))) with vglobal = Some "$" }

(* CPython's __context__: the exceptions being handled (a stack, innermost last) and the context
   each exception got, by identity; kept only by a program that reads __context__. *)
let track_context = ref false

(* Jobs (InterpreterPoolExecutor): each run at its submit, as SNAKEHEAD_MAX_WORKERS=0 runs them
   (a job reaches nothing of the caller's, its arguments are immutable: only what it prints
   could come otherwise, on worker threads); the jobs under way on such a pool, a global *)
let uses_jobs = ref false
let jobs_inline () = Sys.getenv_opt "SNAKEHEAD_MAX_WORKERS" = Some "0"
(* The depth of calls, a global: CPython's RecursionError past its limit. *)
let depth_global env = global env { (Semantic.Context.new_var "$depth" TInt) with vglobal = Some "$" }
let injob_global env =
  global env { (Semantic.Context.new_var "$injob" TInt) with vglobal = Some "$" }
let handling_global env =
  global env { (Semantic.Context.new_var "$handling" (TList TNone)) with vglobal = Some "$" }
let contexts_global env =
  global env { (Semantic.Context.new_var "$contexts" (TDict (TNone, TNone))) with vglobal = Some "$" }

(* [x] gets the innermost exception being handled as its context: always ([over], a raise
   statement, as CPython sets it at each raise), or only when it has none (an exception the
   runtime raised, seen as it leaves a handler or is caught). Never itself. *)
let note_context env ctx ~over (x : F.expr) : F.stmt list =
  let st = F.Global (handling_global env) and cs = F.Global (contexts_global env) in
  let top = fresh ctx in
  let n = xp F.PLen [ st ] in
  let fresh_one = if over then F.Bool true else xp F.PNot [ xp F.PContains [ x; cs ] ] in
  [ F.If (F.And (xp (F.PCmp F.Gt0) [ n; F.Int Z.zero ], fresh_one),
          [ F.Assign (top, xp F.PGetItem [ st; F.Int Z.minus_one ]);
            (* None: a generator's finally run with no exception, where nothing was handled *)
            F.If (F.Or (xp F.PIs [ F.Local top; x ], xp F.PIs [ F.Local top; F.None_ ]), [],
                  [ F.ExprStmt (xp F.PSetItem [ cs; x; F.Local top ]) ]) ], []) ]

(* A handler's body (or a finally run for an exception [x]) with [x] being handled: pushed,
   popped however the body ends; an exception leaving it gets [x] as its context. *)
let handling env ctx (x : F.expr) (body : F.stmt list) : F.stmt list =
  let st = F.Global (handling_global env) in
  let y = fresh ctx in
  [ F.ExprStmt (xp F.PAppend [ st; x ]);
    F.Try ([ F.Try (body, [ ([ xb "BaseException" ],
                             F.Assign (y, F.X (F.XCurExc, [])) :: note_context env ctx ~over:false (F.Local y)
                             @ [ raise_ (F.Local y) ]) ], [], []) ],
           [], [], [ F.ExprStmt (xp F.PPop [ st ]) ]) ]

(* The objects whose dataclass __repr__ is under way (reprlib's recursive_repr: "..." for one met
   again inside its own repr), innermost last. *)
let reprs_global env =
  global env { (Semantic.Context.new_var "$reprs" (TList TNone)) with vglobal = Some "$" }

let enum_global env i =
  global env { (Semantic.Context.new_var (Printf.sprintf "$enum%d" i) (TList TNone)) with vglobal = Some "$" }

(* A Flag's values made so far, by value (CPython's _value2member_map_): its members first. *)
let flags_global env i =
  global env { (Semantic.Context.new_var (Printf.sprintf "$flags%d" i) (TDict (TNone, TNone))) with vglobal = Some "$" }

let flag_value (e : enum_) k = match snd (List.nth e.members k) with EInt v -> Z.of_int64 v | EStr _ -> Z.zero
let flag_mask (e : enum_) = List.fold_left (fun acc (_, v) -> match v with EInt k -> Z.logor acc (Z.of_int64 k) | EStr _ -> acc) Z.zero e.members
(* A type as a value: its text, <class 'module.Name'> (a built-in type's without a module), as
   CPython's repr gives it. *)
let class_text (c : cls) =
  if c.chost <> None then outside "a host class as a value";
  let m = py_module_of c in
  "<class '" ^ (if m = "" || m = "builtins" then "" else m ^ ".") ^ c.cname ^ "'>"

let enum_module (e : enum_) = Option.value (Hashtbl.find_opt mod_pynames e.emod) ~default:"__main__"

(* an Enum class's repr, EnumType's *)
let enum_text (e : enum_) =
  match e.ekind with
  | EFlag | EIntFlag -> "<flag '" ^ e.ename ^ "'>"
  | EPlain | EIntEnum | EStrEnum -> "<enum '" ^ e.ename ^ "'>"

let builtin_text name = "<class '" ^ name ^ "'>"

let static_type_text (t : ty) =
  match t with
  | TInt -> Some (builtin_text "int") | TFloat -> Some (builtin_text "float") | TBool -> Some (builtin_text "bool")
  | TStr -> Some (builtin_text "str") | TBytes -> Some (builtin_text "bytes") | TByteArray -> Some (builtin_text "bytearray")
  | TArray _ -> None
  | TNone -> Some (builtin_text "NoneType") | TList _ -> Some (builtin_text "list") | TDict _ -> Some (builtin_text "dict")
  | TSet _ -> Some (builtin_text "set") | TFrozenSet _ -> Some (builtin_text "frozenset")
  | TTuple _ | TTupleOf _ -> Some (builtin_text "tuple")
  | TClass c when (match c.ckind with CKTypedDict _ -> true | CKPlain | CKNamedTuple | CKProtocol | CKErased _ -> false) -> Some (builtin_text "dict")
  | TClass c -> Some (class_text (canon c))
  | TEnum e -> Some (enum_text e)
  | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _ | TExcType | TTraceback | TFixed _ | TFunc _
  | TVar _ | TUnion _ | TAny | TType _ | TLiteral _ | TMaybe _ -> None

let canonical_index (e : enum_) =
  List.filteri (fun _ (_, v) -> match v with EInt k -> k > 0L && Int64.logand k (Int64.sub k 1L) = 0L | EStr _ -> false) e.members
  |> List.map (fun m -> Option.get (index_of ( == ) m e.members))

(* A type's name as the runtime's TypeErrors give it (Lower.Lexpr_calls.py_type_name) *)
let rec py_type_name (t : ty) =
  match[@warning "-4"] t with
  | TInt -> "int" | TFloat -> "float" | TBool -> "bool" | TStr -> "str" | TNone -> "NoneType"
  | TBytes -> "bytes" | TByteArray -> "bytearray" | TArray _ -> "array"
  | TList _ -> "list" | TDict _ -> "dict" | TSet _ -> "set" | TFrozenSet _ -> "frozenset"
  | TTuple _ | TTupleOf _ -> "tuple"
  | TFixed k -> if fixed_is_float k then "float" else "int"
  | TLiteral (b, _) -> py_type_name b
  | TFunc _ -> "function"
  | TClass c -> c.cname
  | TOptional t -> py_type_name t ^ " | NoneType"
  | TEnum en -> en.ename
  | TUnion ts -> String.concat " | " (List.map py_type_name ts)
  | t -> ty_name t

(* A class the reflection on CPython calls a CLASS: a user's, not generic, frozen, a value struct
   or a special kind (the cases where its classification could differ are not run) *)
let plain_class (c : cls) =
  let c = canon c in
  let g = generic_of c in
  not (c.value || g.frozen || c.tparams <> [] || c.origin <> None || c.chost <> None || c.cbuiltin
       || Semantic.Reflect_types.is_runtime_class c)
  && (match c.ckind with CKPlain -> true | CKNamedTuple | CKTypedDict _ | CKProtocol | CKErased _ -> false)

(* Expressions evaluated in order: where a later one needs statements first, the earlier ones'
   values are kept in locals before them. *)
let exprs env ctx (pre : pre) (es : expr list) : F.expr list =
  let done_ = ref [] in
  List.iter (fun e ->
      let sub = ref [] in
      let v = expr env ctx sub e in
      if !sub <> [] then begin
        done_ := List.map (spill ctx pre) (List.rev !done_) |> List.rev;
        pre := !sub @ !pre
      end;
      done_ := v :: !done_) es;
  List.rev !done_

(* replayed: an object host code made whose type script code cannot see, its type read: the
   trace's fatal error (the next event) *)
let unseen_check env ctx pre (a : expr) v =
  if !host_on && (match[@warning "-4"] a.ty with TClass c -> host_rooted (canon c) | _ -> false) then begin
    let e = fresh ctx and k = fresh ctx and src = fresh ctx in
    push pre (F.Assign (k, int 0));
    push pre (F.Assign (src, F.Global (unseen_global env)));
    push pre (F.ListLoop (e, src, k, [ F.If (xp F.PIs [ F.Local e; v ], [ F.ExprStmt (F.Call (F.Func (fidx env (KHostLoop false)), [])) ], []) ]))
  end

(* a host function's or method's call, replayed: checked against the trace, its result the trace's *)
let host_called env (h : extern) (xs : F.expr list) =
  F.Call (F.Func (fidx env KHostCall), [ str h.cpp; F.ListLit (F.TNone, xs) ])

let ordered env ctx pre (mk : F.expr list -> F.expr) (args : expr list) (order : int list) (target : int option) =
  let n = List.length args in
  let rest = List.filter (fun i -> not (List.mem i order)) (List.init n Fun.id) in
  let perm = order @ rest in
  if perm = List.init n Fun.id then mk (exprs env ctx pre args)
  else
    match target with
    | Some f ->
      let xs = exprs env ctx pre (List.map (List.nth args) perm) in
      F.Call (F.Func (fidx env (KPerm (f, perm))), xs)
    | None ->
      (* evaluate in the order given into locals, then call *)
      let xs = exprs env ctx pre (List.map (List.nth args) perm) in
      let ts = List.map (spill ctx pre) xs in
      let by_param = List.init n (fun i -> List.nth ts (Option.get (index_of ( = ) i perm))) in
      mk by_param

(* A dict's iterator, as the runtime's and CPython's walk its entries (forward, or [back] from
   the last): [left] counts the keys still to come (-1: ended by "keys changed"; -2: ended by
   the reverse one's size check, after which CPython raises again where the runtime stops: not
   modelled), [pos] the entry next looked at. A step leaves the key in [key], or runs [stop].
   Where the table may differ from CPython's (dodd) and the keys changed meanwhile, CPython may
   have compacted the entries elsewhere: not modelled. *)
let dict_iter_init (d : F.expr) ~back ~pos ~left ~used0 ~ver0 =
  [ F.Assign (used0, xp F.PLen [ d ]); F.Assign (left, F.Local used0);
    F.Assign (pos, if back then xp (F.PBin F.Sub) [ xp F.PGetItem [ xp F.PDictMeta [ d ]; int 0 ]; int 1 ] else int 0);
    F.Assign (ver0, xp F.PGetItem [ xp F.PDictMeta [ d ]; int 1 ]) ]
