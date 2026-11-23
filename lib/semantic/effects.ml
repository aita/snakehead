(* Effects (specification 7.2, 7.3, 7.4): which user exceptions a function may
   raise, whether it may fault, and whether it is realtime, as fixed points over
   the call graph. The raise set decides where the error lowering checks after a
   call; the fault flag rejects `except Exception` around code that can fault
   (4.1); realtime checks the @realtime claims. *)

open Hir

(* Functions and methods on a cycle of the call graph ("f:name", "m:Class.name"):
   they count their depth (snakehead::recursion_guard) and can fault with RecursionError. *)
let recursive : (string, unit) Hashtbl.t = Hashtbl.create 8


let is_recursive_func (f : func) = Hashtbl.mem recursive (func_key f)
let is_recursive_meth (m : meth) = Hashtbl.mem recursive (meth_key m)

let union a b = List.fold_left (fun acc c -> if List.memq c acc then acc else acc @ [ c ]) a b

(* What resuming a generator or coroutine known only by its type may raise: what any
   generator of the program raises (their union, kept by the fixed point of [run]). *)
let any_generator_raises : cls list ref = ref []

(* The built-in exceptions the checker defines (set by it): StopIteration, TaskFailed and
   TaskCancelled. *)
let builtin_exc : (string -> cls) ref = ref (fun _ -> assert false)

(* What resuming the generator (or coroutine) an expression gives may raise. *)
let resumed_raises (g : expr) =
  match g.e with
  | Call ((Func ({ generator = Some _; _ } as f) | Generic (({ generator = Some _; _ } as f), _)), _, _) -> f.raises
  | _ -> !any_generator_raises

(* What a call of a function value may raise flows through its type: each function type the
   program makes values of (closures, functions, bound methods) with the user exceptions those
   values may raise, a fixed point with the rest. A call of a value of type t may raise what
   any value of t may: the type is all the call knows of the value. Type parameters match any
   type (a generic function calls whatever it is passed). *)
let fn_raises : (ty * cls list) list ref = ref []

let rec ty_match a b =
  match (a, b) with
  | TVar _, _ | _, TVar _ -> true
  | TList x, TList y | TOptional x, TOptional y | TIter x, TIter y | TSet x, TSet y -> ty_match x y
  | TDict (a, b), TDict (c, d) -> ty_match a c && ty_match b d
  | TTuple xs, TTuple ys | TUnion xs, TUnion ys -> List.length xs = List.length ys && List.for_all2 ty_match xs ys
  | TFunc (xs, r), TFunc (ys, s) -> List.length xs = List.length ys && List.for_all2 ty_match xs ys && ty_match r s
  | TClass c, TClass d -> generic_of c == generic_of d && (c.targs = [] || d.targs = [] || List.for_all2 ty_match c.targs d.targs)
  | _ -> equal_ty a b

let value_raises (t : ty) = List.fold_left (fun acc (t', rs) -> if ty_match t t' then union acc rs else acc) [] !fn_raises

let rec callee_raises = function
  | Func { generator = Some _; _ } | Generic ({ generator = Some _; _ }, _) -> []   (* making it runs nothing *)
  | Func f | Generic (f, _) -> f.raises
  | Method m -> List.fold_left (fun acc o -> union acc (callee_raises (Method o))) m.mraises m.moverrides
  | GenericMethod (m, _) -> m.mraises   (* never virtual *)
  | Ctor c -> ( match ctor_meth c with Some m -> m.mraises | None -> [])
  | Builtin (GenOp ("next" | "send" | "throw")) -> union !any_generator_raises [ !builtin_exc "StopIteration" ]
  | Builtin (GenOp _) -> !any_generator_raises
  | Builtin _ -> []

let callee_faults = function
  | Builtin (GenOp _) -> true   (* the generator may fault *)
  | Func f | Generic (f, _) -> f.faults || f.extern <> None
  | Method m -> m.mfaults || List.exists (fun o -> o.mfaults) m.moverrides
  | GenericMethod (m, _) -> m.mfaults
  | Ctor c -> ( match ctor_meth c with Some m -> m.mfaults | None -> false)
  | Builtin (ParseInt | FloatToInt | MathSqrt | Ord | Chr | ParseFloat | DelItem | EnumOf _ | EnumNamed _ | AssertFail) -> true
  | Builtin (BMethod (_, _, faults)) -> faults
  | Builtin (StoreFixed k) -> k <> I64 && k <> F64   (* out of range: OverflowError *)
  | Builtin (RuntimeFn (_, faults, _)) -> faults
  | Builtin _ -> false

(* The block analyses, for a comprehension inside an expression (set below). *)
let block_raises_ref : (stmt list -> cls list) ref = ref (fun _ -> [])
let block_faults_ref : (stmt list -> bool) ref = ref (fun _ -> false)
let block_unsafe_ref : (stmt list -> unsafe option) ref = ref (fun _ -> None)

let rec expr_raises (e : expr) =
  let sub = List.fold_left (fun acc x -> union acc (expr_raises x)) [] in
  match e.e with
  | Call (Builtin (GenOp "throw"), ([ _; { ty = TClass c; _ } ] as xs), _) ->   (* the exception thrown may come back *)
    union (sub xs) (union (callee_raises (Builtin (GenOp "throw"))) [ c ])
  | Call (c, xs, _) -> union (sub xs) (callee_raises c)
  | Field (x, _, _) | Neg x | Not x | ToFloat x | Widen x | ToUnion (_, x) | UnionGet (x, _) | IsInstance (x, _) | Truth x | IsNone (x, _) -> expr_raises x
  | And xs | Or xs | ListLit xs | TupleLit xs | Chain (xs, _) -> sub xs
  | Arith (_, a, b) | Compare (_, a, b) | Index (a, b) -> sub [ a; b ]
  | Operator (_, _, m, a, b) -> union (sub [ a; b ]) m.mraises
  | IfExp (a, b, c) -> sub [ a; b; c ]
  | Format parts -> sub (List.filter_map (function FLit _ -> None | FValue x | FFixed (x, _) -> Some x) parts)
  | CallValue (c, xs) -> union (sub (c :: xs)) (value_raises c.ty)
  | BoundMethod (x, _) | NotNone x -> expr_raises x
  | Comp (b, _) -> !block_raises_ref b
  | _ -> []

(* A divisor known not to be zero (a constant). *)
let rec nonzero (e : expr) =
  match e.e with
  | Float (f, _) -> f <> 0.0
  | Int n -> n <> 0L
  | Const { kvalue; _ } -> nonzero kvalue
  | Neg x | ToFloat x | Widen x -> nonzero x
  | _ -> false

let rec expr_faults (e : expr) =
  let any = List.exists expr_faults in
  match e.e with
  | Call (c, xs, _) -> callee_faults c || any xs
  | Index _ -> true
  | Arith ((Syntax.Ast.Add | Sub | Mult | FloorDiv | Mod | Pow | LShift | RShift), a, _) when a.ty = TInt -> true
  | Arith (_, { ty = TVar _; _ }, _) -> true   (* a constrained type parameter's: as an int, it can overflow *)
  | Arith ((Syntax.Ast.Div | Mod | FloorDiv), a, b) -> expr_faults a || not (nonzero b)   (* by zero: a fault *)
  | Arith (Syntax.Ast.Pow, _, _) -> true   (* overflow, zero to a negative power *)
  | Neg x -> x.ty = TInt || expr_faults x
  | UnionGet ({ e = Field _; _ }, _) -> true   (* a field holding another member again: TypeError *)
  | Widen { ty = TFixed U64; _ } -> true   (* above 2**63 - 1: OverflowError *)
  | Field (x, _, _) | Not x | ToFloat x | Widen x | ToUnion (_, x) | UnionGet (x, _) | IsInstance (x, _) | Truth x | IsNone (x, _) -> expr_faults x
  | And xs | Or xs | ListLit xs | TupleLit xs | Chain (xs, _) -> any xs
  | Arith (_, a, b) | Compare (_, a, b) -> any [ a; b ]
  | Operator (_, _, m, a, b) -> m.mfaults || any [ a; b ]
  | IfExp (a, b, c) -> any [ a; b; c ]
  | Format parts -> any (List.filter_map (function FLit _ -> None | FValue x | FFixed (x, _) -> Some x) parts)
  | CallValue _ -> true   (* whatever function it holds may fault *)
  | BoundMethod (x, _) -> expr_faults x
  | NotNone _ -> true   (* None again: AttributeError *)
  | Comp (b, _) -> !block_faults_ref b
  | _ -> false

(* Iterating a dict faults (RuntimeError) when the dict gains or loses a key meanwhile. The
   loop body may do that when it writes a dict or calls user code, which may write one. *)
let iterates_dict (x : expr) =
  match (x.ty, x.e) with
  | TDict _, _ -> true
  | _, Call (Builtin (BMethod (("keys" | "values" | "items"), false, _)), [ { ty = TDict _; _ } ], _) -> true
  | _ -> false

let rec writes_dict_expr (x : expr) =
  (match x.e with
   | Call (Builtin (DictSet | DelItem), _, _) -> true
   | Call (Builtin (BMethod (_, true, _)), { ty = TDict _; _ } :: _, _) -> true
   | Call ((Func _ | Generic _ | Method _ | GenericMethod _ | Ctor _), _, _) | Operator _ -> true
   | _ -> false)
  || List.exists writes_dict_expr (sub_exprs x)

let rec may_write_dict body =
  List.exists (fun (s : stmt) ->
      List.exists writes_dict_expr (exprs_of_stmt s)
      || (match s.s with With _ -> true | _ -> false)
      || List.exists may_write_dict (sub_blocks s)) body

let rec block_raises body = List.fold_left (fun acc s -> union acc (stmt_raises s)) [] body

and stmt_raises (s : stmt) =
  let own = List.fold_left (fun acc x -> union acc (expr_raises x)) [] (exprs_of_stmt s) in
  match s.s with
  | Raise (Some { ty = TClass c; _ }, _) -> union own [ c ]
  | Raise (None, Some { vty = TClass c; _ }) -> [ c ]
  | If (_, b, o) -> union own (union (block_raises b) (block_raises o))
  | ForIter (_, g, b) -> union own (union (resumed_raises g) (block_raises b))
  | YieldFrom (g, _) -> union own (resumed_raises g)
  | Await (w, _) -> (
    match w.ty with
    | TCoro _ -> union own (resumed_raises w)
    (* a host awaitable: the error of the wait, which is what the task waited on raised, or
       TaskFailed, or TaskCancelled *)
    | _ -> union own (union !any_generator_raises [ !builtin_exc "TaskFailed"; !builtin_exc "TaskCancelled" ]))
  | While (_, b) | ForRange (_, _, _, _, b) | ForList (_, _, b) -> union own (block_raises b)
  | Try (b, hs, o, f) ->
    let escaping = List.filter (fun c -> not (List.exists (fun h -> subclass c h.htype) hs)) (block_raises b) in
    List.fold_left union escaping (List.map (fun h -> block_raises h.hbody) hs @ [ block_raises o; block_raises f ])
  | With (_, _, enter, exit, body) -> union own (union enter.mraises (union exit.mraises (block_raises body)))
  | BaseInit (m, _, _) -> union own m.mraises
  | _ -> own

let rec block_faults body = List.exists stmt_faults body

and stmt_faults (s : stmt) =
  List.exists expr_faults (exprs_of_stmt s)
  ||
  match s.s with
  | If (_, b, o) -> block_faults b || block_faults o
  | ForList (_, x, b) when iterates_dict x -> block_faults b || may_write_dict b
  | While (_, b) | ForRange (_, _, _, _, b) | ForList (_, _, b) -> block_faults b
  | ForIter (_, g, b) -> block_faults b || (match g.e with Call (Func f, _, _) -> f.faults | _ -> true)
  | YieldFrom (g, _) | Await (g, _) -> (match g.e with Call (Func f, _, _) -> f.faults | _ -> true)
  | Try (b, hs, o, f) -> block_faults b || List.exists (fun h -> block_faults h.hbody) hs || block_faults o || block_faults f
  | With (_, _, enter, exit, body) -> enter.mfaults || exit.mfaults || block_faults body
  | BaseInit (m, _, _) -> m.mfaults
  | _ -> false

let () = block_raises_ref := block_raises; block_faults_ref := block_faults

(* `except Exception` (or BaseException) around a body that can fault: rejected. *)
let rec reject_broad_handlers body =
  List.iter (fun (s : stmt) ->
      match s.s with
      | Try (b, hs, o, f) ->
        List.iter (fun h ->
            if h.htype.cbuiltin && List.mem h.htype.cname [ "BaseException"; "Exception" ] && block_faults b then
              Syntax.Diag.error h.hloc
                "except %s around code that can fault: faults cannot be caught, so name the user exception instead"
                h.htype.cname) hs;
        reject_broad_handlers b;
        List.iter (fun h -> reject_broad_handlers h.hbody) hs;
        reject_broad_handlers o;
        reject_broad_handlers f
      | If (_, b, o) -> reject_broad_handlers b; reject_broad_handlers o
      | While (_, b) | ForRange (_, _, _, _, b) | ForList (_, _, b) | ForIter (_, _, b) | With (_, _, _, _, b) ->
        reject_broad_handlers b
      | _ -> ()) body

(* -- realtime (specification 4.3, 5, 7.2) ------------------------------------------- *)

(* Realtime code does not allocate (so it triggers no collector work), raises no
   user exception (that allocates the exception) and calls no host function that
   can re-enter script code. Faulting is allowed: a fault does not unwind. Each
   function's first site that breaks this, in source order, with what it does. *)

let first a b = match a with Some _ -> a | None -> Lazy.force b

let rec first_of f = function [] -> None | x :: xs -> first (f x) (lazy (first_of f xs))

let meth_name (m : meth) = m.mcls.cname ^ "." ^ m.mname

(* what an unsafe site does, as a phrase after "this" *)
let describe (u : unsafe) =
  match u.path with
  | [] -> u.root
  | names -> Printf.sprintf "calls %s, which %s (line %d)" (String.concat ", which calls " names) u.root u.root_at.line

(* a call at [at] to [name], which is unsafe for [u] *)
let via at name (u : unsafe) = { u with at; path = name :: u.path }

let site at root = { at; path = []; root_at = at; root }

let meth_unsafe at (m : meth) =
  first (Option.map (via at (meth_name m)) m.munsafe)
    (lazy (first_of (fun (o : meth) -> Option.map (via at (meth_name o)) o.munsafe) m.moverrides))

let str_or_list (e : expr) =
  match e.ty with TStr | TTuple _ -> Some "allocates a str" | TList _ -> Some "allocates a list" | _ -> None

let builtin_unsafe b (e : expr) (xs : expr list) =
  match b with
  | Append -> Some "appends to a list, which can allocate"
  | DictLit -> Some "allocates a dict"
  | SetLit -> Some "allocates a set"
  | DictSet -> Some "stores into a dict, which can allocate"
  | Sorted -> Some "allocates a list"
  | EnumValue when e.ty = TStr -> Some "allocates a str"
  | StrOf | ReprOf | Chr | StrSlice | EnumName -> Some "allocates a str"
  | BMethod (("keys" | "values" | "items"), _, _) -> None   (* views *)
  | BMethod ("setdefault", _, _) -> Some "can insert into a dict, which can allocate"
  | BMethod ("add", _, _) -> Some "adds to a set, which can allocate"
  | BMethod (("insert" | "extend"), _, _) -> Some "grows a list, which can allocate"
  | BMethod ("copy", _, _) -> Some "allocates a list"
  | BMethod ("sort", _, _) -> Some "sorts a list, which can allocate (a stable sort's buffer)"
  | BMethod ("sort_by", _, _) -> Some "sorts a list by a key, which allocates the keys"
  | BMethod ("set_slice", _, _) -> Some "replaces part of a list, which can allocate"
  | RuntimeFn (_, _, why) -> why
  | GenOp _ -> Some "resumes a generator, which may do anything"
  | BMethod (_, _, _) -> ( match xs with { ty = TStr; _ } :: _ -> str_or_list e | _ -> None)
  | _ -> None

let rec expr_unsafe (e : expr) : unsafe option =
  let here why = Option.map (site e.loc) why in
  let subs xs = first_of expr_unsafe xs in
  match e.e with
  | Call (c, xs, _) ->
    first (subs xs) (lazy (
      match c with
      | Builtin b -> here (builtin_unsafe b e xs)
      | Func { generator = Some _; _ } -> here (Some "creates a generator, which allocates its frame")
      | Func { extern = Some { reenters = true; _ }; name; _ } ->
        here (Some (Printf.sprintf "calls the host function %s, which can re-enter script code" name))
      | Func { extern = Some { allocates = true; _ }; name; _ } ->
        here (Some (Printf.sprintf "calls the host function %s, which allocates (@allocates)" name))
      | Func { extern = Some _; fsig = { ret = TStr; _ }; name; _ } ->
        here (Some (Printf.sprintf "calls the host function %s, whose str result is copied into a new str" name))
      | Func f | Generic (f, _) -> Option.map (via e.loc f.name) f.unsafe
      | Method m | GenericMethod (m, _) -> meth_unsafe e.loc m
      | Ctor c when not c.value && not (Escape.is_frame e.loc) ->
        here (Some (match Escape.heap_reason e.loc with
            | Some why -> Printf.sprintf "allocates a %s object (%s)" c.cname why
            | None -> Printf.sprintf "allocates a %s object" c.cname))
      | Ctor c -> Option.bind (ctor_meth c) (meth_unsafe e.loc)))
  | ListLit xs -> first (subs xs) (lazy (here (Some "allocates a list")))
  | Format parts ->
    first (subs (List.filter_map (function FLit _ -> None | FValue x | FFixed (x, _) -> Some x) parts))
      (lazy (here (Some "allocates a str")))
  | Arith (_, a, b) ->
    first (subs [ a; b ]) (lazy (here (
      match e.ty with TStr -> Some "allocates a str" | TSet _ -> Some "allocates a set" | TList _ -> Some "allocates a list" | _ -> None)))
  | Index (a, b) -> first (subs [ a; b ]) (lazy (here (if a.ty = TStr then Some "allocates a str" else None)))
  | Operator (_, _, m, a, b) -> first (subs [ a; b ]) (lazy (meth_unsafe e.loc m))
  | Field (x, _, _) | Neg x | Not x | ToFloat x | Widen x | ToUnion (_, x) | UnionGet (x, _) | IsInstance (x, _) | Truth x | IsNone (x, _) -> expr_unsafe x
  | And xs | Or xs | TupleLit xs | Chain (xs, _) -> subs xs
  | Compare (_, a, b) -> subs [ a; b ]
  | IfExp (a, b, c) -> subs [ a; b; c ]
  | Closure _ -> here (Some "makes a function value, which allocates")
  | FuncRef _ | GenericRef _ -> here (Some "makes a function value, which allocates")
  | BoundMethod (x, _) -> first (expr_unsafe x) (lazy (here (Some "makes a function value, which allocates")))
  | NotNone x -> expr_unsafe x
  | CallValue (c, xs) -> first (subs (c :: xs)) (lazy (here (Some "calls a function value, which may do anything")))
  | Comp (b, _) -> !block_unsafe_ref b
  | _ -> None

(* x op= y on a str or a set makes a new one *)
let aug_unsafe loc ty =
  match ty with TStr -> Some (site loc "allocates a str") | TSet _ -> Some (site loc "allocates a set") | _ -> None

let rec block_unsafe body = first_of stmt_unsafe body

and stmt_unsafe (s : stmt) =
  match s.s with
  | Raise (Some x, _) ->
    let name = match x.ty with TClass c -> c.cname | _ -> "an exception" in
    Some (site s.sloc (Printf.sprintf "raises %s, which allocates the exception" name))
  | _ ->
    first (first_of expr_unsafe (exprs_of_stmt s)) (lazy (
      match s.s with
      | AugLocal (v, _, _) -> aug_unsafe s.sloc v.vty
      | AugField (_, _, f, _, _) -> aug_unsafe s.sloc f.fty
      | AugIndex (l, _, _, _) -> ( match l.ty with TList t | TDict (_, t) -> aug_unsafe s.sloc t | _ -> None)
      | If (_, b, o) -> first (block_unsafe b) (lazy (block_unsafe o))
      | While (_, b) | ForRange (_, _, _, _, b) | ForList (_, _, b) | ForIter (_, _, b) -> block_unsafe b
      | Try (b, hs, o, f) -> first_of block_unsafe ((b :: List.map (fun h -> h.hbody) hs) @ [ o; f ])
      | With (_, _, enter, exit, body) ->
        first (first (meth_unsafe s.sloc enter) (lazy (meth_unsafe s.sloc exit))) (lazy (block_unsafe body))
      | BaseInit (m, _, _) -> meth_unsafe s.sloc m
      | _ -> None))

let () = block_unsafe_ref := block_unsafe

(* The @realtime claims: each claimed function (and every override of a claimed
   method, which a call may dispatch to) must have no unsafe site. *)
let check_realtime funcs meths =
  let fail name (claim : loc) (u : unsafe) =
    Syntax.Diag.error u.at "%s is claimed @realtime (line %d), but this %s" name claim.line (describe u)
  in
  List.iter (fun (f : func) -> enter_mod f.fmod;
      match f.realtime with
      | Some claim when f.generator <> None ->
        Syntax.Diag.error claim "a generator cannot be @realtime: calling it allocates its frame"
      | Some claim -> Option.iter (fail f.name claim) f.unsafe
      | None -> ()) funcs;
  List.iter (fun (m : meth) -> enter_mod m.mcls.cmod;
      match m.mrealtime with
      | Some claim ->
        Option.iter (fail (meth_name m) claim) m.munsafe;
        List.iter (fun (o : meth) -> enter_mod o.mcls.cmod;
            Option.iter (fun (u : unsafe) ->
                Syntax.Diag.error u.at "%s overrides %s, which is claimed @realtime (line %d), but this %s"
                  (meth_name o) (meth_name m) claim.line (describe u)) o.munsafe) m.moverrides
      | None -> ()) meths

let run (m : module_) =
  let funcs = List.filter_map (function IFunc f -> Some f | _ -> None) m.items @ List.map fst m.closures
              @ List.map fst m.method_closures in
  let meths = List.concat_map (function IClass c -> c.methods | _ -> []) m.items in
  (* functions on a cycle of the call graph count their depth (4.3) *)
  let callees_of body =
    let acc = ref [] in
    let rec e (x : expr) =
      (match x.e with
       | Call ((Func f | Generic (f, _)), _, _) when f.extern = None -> acc := `F f :: !acc
       | Call ((Method m | GenericMethod (m, _)), _, _) -> acc := `M m :: !acc; List.iter (fun o -> acc := `M o :: !acc) m.moverrides
       | Call (Ctor c, _, _) -> (match ctor_meth c with Some m -> acc := `M m :: !acc | None -> ())
       | Operator (_, _, m, _, _) -> acc := `M m :: !acc
       | _ -> ());
      List.iter e (sub_exprs x)
    in
    let rec st (s : stmt) =
      (match s.s with BaseInit (m, _, _) -> acc := `M m :: !acc | _ -> ());
      List.iter e (exprs_of_stmt s);
      List.iter (List.iter st) (sub_blocks s)
    in
    List.iter st body;
    !acc
  in
  let key = function `F (f : func) -> func_key f | `M (m : meth) -> meth_key m in
  let body_of = function `F (f : func) -> f.body | `M (m : meth) -> m.mbody in
  let loc_of = function `F (f : func) -> f.floc_ | `M (m : meth) -> m.mloc in
  let nodes = List.map (fun f -> `F f) funcs @ List.map (fun m -> `M m) meths in
  Hashtbl.reset recursive;
  List.iter (fun n ->
      (* n is on a cycle when it is reachable from its own callees *)
      let seen = Hashtbl.create 16 in
      let rec reach x = if not (Hashtbl.mem seen (key x)) then begin
          Hashtbl.replace seen (key x) ();
          List.iter reach (callees_of (body_of x))
        end in
      List.iter reach (callees_of (body_of n));
      if Hashtbl.mem seen (key n) then Hashtbl.replace recursive (key n) ()) nodes;
  let rec_f (f : func) = Hashtbl.mem recursive (func_key f) in
  let rec_m (me : meth) = Hashtbl.mem recursive (meth_key me) in
  (* the function values the program makes: their types, and what they may raise *)
  let value_sites = ref [] in
  let rec sites_e (x : expr) =
    (match x.e with
     | Closure f | FuncRef f | GenericRef (f, _) -> value_sites := (x.ty, fun () -> f.raises) :: !value_sites
     | BoundMethod (_, m) -> value_sites := (x.ty, fun () -> callee_raises (Method m)) :: !value_sites
     | Comp (b, _) -> List.iter sites_s b   (* a comprehension's loops *)
     | _ -> ());
    List.iter sites_e (sub_exprs x)
  and sites_s (s : stmt) = List.iter sites_e (exprs_of_stmt s); List.iter (List.iter sites_s) (sub_blocks s) in
  List.iter (fun (f : func) -> List.iter sites_s f.body) funcs;
  List.iter (fun (me : meth) -> List.iter sites_s me.mbody) meths;
  let update_values () =
    fn_raises := List.fold_left (fun acc (t, rs) ->
        let rs = rs () in
        if rs = [] then acc
        else match List.find_opt (fun (t', _) -> equal_ty t t') acc with
          | Some (_, old) -> (t, union old rs) :: List.filter (fun (t', _) -> not (equal_ty t t')) acc
          | None -> (t, rs) :: acc) [] !value_sites in
  fn_raises := [];
  let changed = ref true in
  any_generator_raises := [];
  while !changed do
    changed := false;
    let gr = List.fold_left (fun acc (f : func) -> if f.generator <> None then union acc f.raises else acc) [] funcs in
    if List.length gr <> List.length !any_generator_raises then (any_generator_raises := gr; changed := true);
    let before = List.map (fun (_, rs) -> List.length rs) !fn_raises in
    update_values ();
    if List.map (fun (_, rs) -> List.length rs) !fn_raises <> before then changed := true;
    List.iter (fun (f : func) -> enter_mod f.fmod;
        let r = block_raises f.body and fl = block_faults f.body || rec_f f in
        if List.length r <> List.length f.raises || fl <> f.faults then (f.raises <- r; f.faults <- fl; changed := true)) funcs;
    List.iter (fun (me : meth) -> enter_mod me.mcls.cmod;
        let r = block_raises me.mbody and fl = block_faults me.mbody || rec_m me in
        if List.length r <> List.length me.mraises || fl <> me.mfaults then (me.mraises <- r; me.mfaults <- fl; changed := true)) meths
  done;
  (* two-phase construction (4.2): a class whose __init__ (or __post_init__) may raise, or whose
     subclass calls its __init__ with arguments that may raise; and the base of a two-phase class
     with an __init__, whose init_ the subclass's calls *)
  let classes = List.filter_map (function IClass c -> Some c | _ -> None) m.items in
  List.iter (fun c ->
      match ctor_meth c with
      | Some me when me.mcls == c && me.mraises <> [] -> c.two_phase <- true
      | _ -> ()) classes;
  List.iter (fun c ->
      match find_method c "__init__" with
      | Some me when me.mcls == c ->
        List.iter (fun (s : stmt) ->
            match s.s with
            | BaseInit (bm, xs, _) when List.exists (fun x -> expr_raises x <> []) xs -> bm.mcls.two_phase <- true
            | _ -> ()) me.mbody
      | _ -> ()) classes;
  let changed = ref true in
  while !changed do
    changed := false;
    List.iter (fun c ->
        if c.two_phase then
          match Option.bind c.base (fun b -> find_method b "__init__") with
          | Some bm when bm.mcls.chost = None && not bm.mcls.cbuiltin && not bm.mcls.two_phase ->
            bm.mcls.two_phase <- true; changed := true
          | Some bm when bm.mcls.chost <> None ->
            Syntax.Diag.error c.cloc "%s is made in two phases (its __init__ may raise), which a host base class does not support yet" c.cname
          | _ -> ()) classes
  done;
  (* which objects live in their function's frame: realtime needs it *)
  Escape.run m ~is_recursive:(function `F f -> rec_f f | `M me -> rec_m me);
  (* realtime: a fixed point too (a site only ever appears) *)
  let changed = ref true in
  while !changed do
    changed := false;
    List.iter (fun (f : func) -> enter_mod f.fmod;
        if f.unsafe = None && f.extern = None then
          match block_unsafe f.body with Some r -> f.unsafe <- Some r; changed := true | None -> ()) funcs;
    List.iter (fun (me : meth) -> enter_mod me.mcls.cmod;
        if me.munsafe = None then
          match block_unsafe me.mbody with Some r -> me.munsafe <- Some r; changed := true | None -> ()) meths
  done;
  (* The fixed point keeps the site it found first, which may be a later line than a call
     found unsafe only in a later round. With every unsafe callee now known, take the first
     site in source order; a call's cause stays the callee's site from the fixed point, which
     never leads back round a cycle. All are computed before any is stored. *)
  let fs' = List.filter_map (fun (f : func) -> enter_mod f.fmod; if f.unsafe <> None then Some (f, block_unsafe f.body) else None) funcs in
  let ms' = List.filter_map (fun (me : meth) -> enter_mod me.mcls.cmod; if me.munsafe <> None then Some (me, block_unsafe me.mbody) else None) meths in
  List.iter (fun ((f : func), u) -> f.unsafe <- u) fs';
  List.iter (fun ((me : meth), u) -> me.munsafe <- u) ms';
  check_realtime funcs meths;
  (* an override may not raise what the method it overrides does not (4.2) *)
  List.iter (fun (me : meth) -> enter_mod me.mcls.cmod;
      List.iter (fun (o : meth) -> enter_mod o.mcls.cmod;
          List.iter (fun c ->
              if not (List.exists (fun d -> subclass c d) me.mraises) then
                Syntax.Diag.error o.mloc "%s.%s may raise %s, which %s.%s does not" o.mcls.cname o.mname c.cname me.mcls.cname me.mname)
            o.mraises) me.moverrides) meths;
  (* nor may an override of a host class's virtual function: the host calls it from C++ and
     cannot see a user exception *)
  List.iter (fun (o : meth) -> enter_mod o.mcls.cmod;
      match Option.bind o.mcls.base (fun b -> find_method b o.mname) with
      | Some bm when bm.mcls.chost <> None && o.mname <> "__init__" ->
        List.iter (fun c ->
            if not (List.exists (fun d -> subclass c d) bm.mraises) then
              Syntax.Diag.error o.mloc
                "%s.%s may raise %s, which the host's %s.%s does not: the host calls it from C++ and cannot see the exception (catch it in the override)"
                o.mcls.cname o.mname c.cname bm.mcls.cname bm.mname)
          o.mraises
      | _ -> ()) meths;
  List.iter (fun (f : func) -> enter_mod f.fmod; reject_broad_handlers f.body) funcs;
  (* PEP 479: a StopIteration leaving a generator becomes a RuntimeError in CPython *)
  List.iter (fun (f : func) -> enter_mod f.fmod;
      if f.generator <> None && List.exists (fun (c : cls) -> c.cname = "StopIteration" && c.cbuiltin) f.raises then
        Syntax.Diag.error f.floc_
          "%s may let StopIteration out (from next() or send()), which CPython turns into a RuntimeError: catch it inside, or use next(g, default)"
          f.name) funcs;
  List.iter (fun (me : meth) -> enter_mod me.mcls.cmod; reject_broad_handlers me.mbody) meths;
  (* user operators called from runtime templates may not raise (4.2) *)
  List.iter (fun (me : meth) -> enter_mod me.mcls.cmod;
      if me.mraises <> [] && List.mem me.mname [ "__add__"; "__sub__"; "__mul__"; "__truediv__"; "__eq__"; "__hash__"; "__lt__"; "__repr__" ]
      then Syntax.Diag.error me.mloc "%s may not raise user exceptions" me.mname) meths

(* The effects report (snakehead check --effects): one line per function and method. *)
let report (m : module_) =
  let line name raises faults unsafe =
    let parts =
      (if raises = [] then [] else [ "may raise " ^ String.concat ", " (List.map (fun c -> c.cname) raises) ])
      @ (if faults then [ "may fault" ] else [])
      @ [ (match unsafe with
          | None -> "realtime"
          | Some u -> Printf.sprintf "not realtime: line %d %s" u.at.line (describe u)) ]
    in
    Printf.sprintf "%s: %s" name (String.concat "; " parts)
  in
  List.concat_map (function
      | IFunc f -> [ line f.name f.raises f.faults (match f.generator with
          | Some _ -> Some (site f.floc_ "is a generator, whose call allocates its frame")
          | None -> f.unsafe) ]
      | IClass c -> List.map (fun (me : meth) -> line (meth_name me) me.mraises me.mfaults me.munsafe) c.methods
      | IConst _ | IEnum _ -> []) m.items
  @ List.map (fun ((c : func), _) -> line (Printf.sprintf "%s (line %d)" c.name c.floc_.line) c.raises c.faults c.unsafe) m.closures
  @ List.map (fun ((c : func), _) -> line (Printf.sprintf "%s (line %d)" c.name c.floc_.line) c.raises c.faults c.unsafe) m.method_closures
