(* Effects (specification 7.2, 7.3, 7.4): which user exceptions a function may
   raise, whether it may fault, and whether it is realtime, as fixed points over
   the call graph. The raise set decides where the error lowering checks after a
   call; the fault flag rejects `except Exception` around code that can fault
   (4.1); realtime checks the @realtime claims. *)

open Hir

(* Functions and methods on a cycle of the call graph ("f:name", "m:Class.name"):
   they count their depth (snakehead::recursion_guard) and can fault with RecursionError. *)
let recursive : (string, unit) Hashtbl.t = Hashtbl.create 8

(* a function's key in the call graph: closures may share a name, not a line *)
let func_key (f : func) = Printf.sprintf "f:%s:%d:%d" f.name f.floc_.line f.floc_.col

let is_recursive_func (f : func) = Hashtbl.mem recursive (func_key f)
let is_recursive_meth (m : meth) = Hashtbl.mem recursive ("m:" ^ m.mcls.cname ^ "." ^ m.mname)

let union a b = List.fold_left (fun acc c -> if List.memq c acc then acc else acc @ [ c ]) a b

let rec callee_raises = function
  | Func f | Generic (f, _) -> f.raises
  | Method m -> List.fold_left (fun acc o -> union acc (callee_raises (Method o))) m.mraises m.moverrides
  | Ctor c -> ( match find_method c "__init__" with Some m -> m.mraises | None -> [])
  | Builtin _ -> []

let callee_faults = function
  | Func f | Generic (f, _) -> f.faults || f.extern <> None
  | Method m -> m.mfaults || List.exists (fun o -> o.mfaults) m.moverrides
  | Ctor c -> ( match find_method c "__init__" with Some m -> m.mfaults | None -> false)
  | Builtin (ParseInt | FloatToInt | MathSqrt | Ord | Chr | ParseFloat | DelItem | EnumOf _ | EnumNamed _ | AssertFail) -> true
  | Builtin (BMethod (_, _, faults)) -> faults
  | Builtin (StoreFixed k) -> k <> I64 && k <> F64   (* out of range: OverflowError *)
  | Builtin (RuntimeFn (_, faults, _)) -> faults
  | Builtin _ -> false

let rec expr_raises (e : expr) =
  let sub = List.fold_left (fun acc x -> union acc (expr_raises x)) [] in
  match e.e with
  | Call (c, xs, _) -> union (sub xs) (callee_raises c)
  | Field (x, _, _) | Neg x | Not x | ToFloat x | Widen x | ToUnion (_, x) | UnionGet (x, _) | IsInstance (x, _) | Truth x | IsNone (x, _) -> expr_raises x
  | And xs | Or xs | ListLit xs | TupleLit xs | Chain (xs, _) -> sub xs
  | Arith (_, a, b) | Compare (_, a, b) | Index (a, b) -> sub [ a; b ]
  | Operator (_, _, m, a, b) -> union (sub [ a; b ]) m.mraises
  | IfExp (a, b, c) -> sub [ a; b; c ]
  | Format parts -> sub (List.filter_map (function FLit _ -> None | FValue x | FFixed (x, _) -> Some x) parts)
  | CallValue (c, xs) -> sub (c :: xs)   (* a function value raises no user exception (checked) *)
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
  | Arith ((Syntax.Ast.Div | Mod | FloorDiv), a, b) -> expr_faults a || not (nonzero b)   (* by zero: a fault *)
  | Arith (Syntax.Ast.Pow, _, _) -> true   (* overflow, zero to a negative power *)
  | Neg x -> x.ty = TInt || expr_faults x
  | Field (x, _, _) | Not x | ToFloat x | Widen x | ToUnion (_, x) | UnionGet (x, _) | IsInstance (x, _) | Truth x | IsNone (x, _) -> expr_faults x
  | And xs | Or xs | ListLit xs | TupleLit xs | Chain (xs, _) -> any xs
  | Arith (_, a, b) | Compare (_, a, b) -> any [ a; b ]
  | Operator (_, _, m, a, b) -> m.mfaults || any [ a; b ]
  | IfExp (a, b, c) -> any [ a; b; c ]
  | Format parts -> any (List.filter_map (function FLit _ -> None | FValue x | FFixed (x, _) -> Some x) parts)
  | CallValue _ -> true   (* whatever function it holds may fault *)
  | _ -> false

let exprs_of_stmt (s : stmt) =
  match s.s with
  | Assign (_, x) | AugLocal (_, _, x) | Unpack (_, x) | ExprStmt x | Yield x -> [ x ]
  | SetField (o, _, _, x) | AugField (o, _, _, _, x) -> [ o; x ]
  | SetIndex (l, i, x) | AugIndex (l, i, _, x) -> [ l; i; x ]
  | If (c, _, _) | While (c, _) -> [ c ]
  | ForRange (_, a, b, _, _) -> [ a; b ]
  | ForList (_, x, _) | ForIter (_, x, _) -> [ x ]
  | Return x | Raise (x, _) -> Option.to_list x
  | With (m, _, _, _, _) -> [ m ]
  | BaseInit (_, xs, _) -> xs
  | _ -> []

(* The direct subexpressions of an expression, and the blocks a statement holds. *)
let sub_exprs (x : expr) =
  match x.e with
  | Call (_, xs, _) | And xs | Or xs | ListLit xs | TupleLit xs | Chain (xs, _) -> xs
  | Field (y, _, _) | Neg y | Not y | ToFloat y | Widen y | ToUnion (_, y) | UnionGet (y, _) | IsInstance (y, _) | Truth y | IsNone (y, _) -> [ y ]
  | Arith (_, a, b) | Compare (_, a, b) | Index (a, b) | Operator (_, _, _, a, b) -> [ a; b ]
  | IfExp (a, b, c) -> [ a; b; c ]
  | Format ps -> List.filter_map (function FLit _ -> None | FValue y | FFixed (y, _) -> Some y) ps
  | CallValue (c, xs) -> c :: xs
  | _ -> []

let sub_blocks (s : stmt) =
  match s.s with
  | If (_, a, b) -> [ a; b ]
  | While (_, b) | ForRange (_, _, _, _, b) | ForList (_, _, b) | ForIter (_, _, b) | With (_, _, _, _, b) -> [ b ]
  | Try (b, hs, o, f) -> (b :: List.map (fun h -> h.hbody) hs) @ [ o; f ]
  | _ -> []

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
   | Call ((Func _ | Generic _ | Method _ | Ctor _), _, _) | Operator _ -> true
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
  | While (_, b) | ForRange (_, _, _, _, b) | ForList (_, _, b) | ForIter (_, _, b) -> union own (block_raises b)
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
  | While (_, b) | ForRange (_, _, _, _, b) | ForList (_, _, b) | ForIter (_, _, b) -> block_faults b
  | Try (b, hs, o, f) -> block_faults b || List.exists (fun h -> block_faults h.hbody) hs || block_faults o || block_faults f
  | With (_, _, enter, exit, body) -> enter.mfaults || exit.mfaults || block_faults body
  | BaseInit (m, _, _) -> m.mfaults
  | _ -> false

(* `except Exception` (or BaseException) around a body that can fault: rejected. *)
let rec reject_broad_handlers body =
  List.iter (fun (s : stmt) ->
      match s.s with
      | Try (b, hs, o, f) ->
        List.iter (fun h ->
            if h.htype.cbuiltin && block_faults b then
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

let str_or_list (e : expr) = match e.ty with TStr -> Some "allocates a str" | TList _ -> Some "allocates a list" | _ -> None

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
  | RuntimeFn (_, _, why) -> why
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
      | Method m -> meth_unsafe e.loc m
      | Ctor c when not c.value -> here (Some (Printf.sprintf "allocates a %s object" c.cname))
      | Ctor c -> Option.bind (find_method c "__init__") (meth_unsafe e.loc)))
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
  | FuncRef _ -> here (Some "makes a function value, which allocates")
  | CallValue (c, xs) -> first (subs (c :: xs)) (lazy (here (Some "calls a function value, which may do anything")))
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

(* The @realtime claims: each claimed function (and every override of a claimed
   method, which a call may dispatch to) must have no unsafe site. *)
let check_realtime funcs meths =
  let fail name (claim : loc) (u : unsafe) =
    Syntax.Diag.error u.at "%s is claimed @realtime (line %d), but this %s" name claim.line (describe u)
  in
  List.iter (fun (f : func) ->
      match f.realtime with
      | Some claim when f.generator <> None ->
        Syntax.Diag.error claim "a generator cannot be @realtime: calling it allocates its frame"
      | Some claim -> Option.iter (fail f.name claim) f.unsafe
      | None -> ()) funcs;
  List.iter (fun (m : meth) ->
      match m.mrealtime with
      | Some claim ->
        Option.iter (fail (meth_name m) claim) m.munsafe;
        List.iter (fun (o : meth) ->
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
       | Call (Method m, _, _) -> acc := `M m :: !acc; List.iter (fun o -> acc := `M o :: !acc) m.moverrides
       | Call (Ctor c, _, _) -> (match find_method c "__init__" with Some m -> acc := `M m :: !acc | None -> ())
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
  let key = function `F (f : func) -> func_key f | `M (m : meth) -> "m:" ^ m.mcls.cname ^ "." ^ m.mname in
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
      if Hashtbl.mem seen (key n) then begin
        (match n with
         | `F f when f.generator <> None -> Syntax.Diag.error (loc_of n) "recursion through a generator is not supported yet"
         | _ -> ());
        Hashtbl.replace recursive (key n) ()
      end) nodes;
  let rec_f (f : func) = Hashtbl.mem recursive (func_key f) in
  let rec_m (me : meth) = Hashtbl.mem recursive ("m:" ^ me.mcls.cname ^ "." ^ me.mname) in
  let changed = ref true in
  while !changed do
    changed := false;
    List.iter (fun (f : func) ->
        let r = block_raises f.body and fl = block_faults f.body || rec_f f in
        if List.length r <> List.length f.raises || fl <> f.faults then (f.raises <- r; f.faults <- fl; changed := true)) funcs;
    List.iter (fun (me : meth) ->
        let r = block_raises me.mbody and fl = block_faults me.mbody || rec_m me in
        if List.length r <> List.length me.mraises || fl <> me.mfaults then (me.mraises <- r; me.mfaults <- fl; changed := true)) meths
  done;
  (* realtime: a fixed point too (a site only ever appears) *)
  let changed = ref true in
  while !changed do
    changed := false;
    List.iter (fun (f : func) ->
        if f.unsafe = None && f.extern = None then
          match block_unsafe f.body with Some r -> f.unsafe <- Some r; changed := true | None -> ()) funcs;
    List.iter (fun (me : meth) ->
        if me.munsafe = None then
          match block_unsafe me.mbody with Some r -> me.munsafe <- Some r; changed := true | None -> ()) meths
  done;
  (* The fixed point keeps the site it found first, which may be a later line than a call
     found unsafe only in a later round. With every unsafe callee now known, take the first
     site in source order; a call's cause stays the callee's site from the fixed point, which
     never leads back round a cycle. All are computed before any is stored. *)
  let fs' = List.filter_map (fun (f : func) -> if f.unsafe <> None then Some (f, block_unsafe f.body) else None) funcs in
  let ms' = List.filter_map (fun (me : meth) -> if me.munsafe <> None then Some (me, block_unsafe me.mbody) else None) meths in
  List.iter (fun ((f : func), u) -> f.unsafe <- u) fs';
  List.iter (fun ((me : meth), u) -> me.munsafe <- u) ms';
  check_realtime funcs meths;
  (* an override may not raise what the method it overrides does not (4.2) *)
  List.iter (fun (me : meth) ->
      List.iter (fun (o : meth) ->
          List.iter (fun c ->
              if not (List.exists (fun d -> subclass c d) me.mraises) then
                Syntax.Diag.error o.mloc "%s.%s may raise %s, which %s.%s does not" o.mcls.cname o.mname c.cname me.mcls.cname me.mname)
            o.mraises) me.moverrides) meths;
  (* nor may an override of a host class's virtual function: the host calls it from C++ and
     cannot see a user exception *)
  List.iter (fun (o : meth) ->
      match Option.bind o.mcls.base (fun b -> find_method b o.mname) with
      | Some bm when bm.mcls.chost <> None && o.mname <> "__init__" ->
        List.iter (fun c ->
            if not (List.exists (fun d -> subclass c d) bm.mraises) then
              Syntax.Diag.error o.mloc
                "%s.%s may raise %s, which the host's %s.%s does not: the host calls it from C++ and cannot see the exception (catch it in the override)"
                o.mcls.cname o.mname c.cname bm.mcls.cname bm.mname)
          o.mraises
      | _ -> ()) meths;
  List.iter (fun (f : func) -> reject_broad_handlers f.body) funcs;
  (* a function value may not raise: its callers cannot know what it raises *)
  let no_raises loc (f : func) =
    match f.raises with
    | [] -> ()
    | c :: _ -> Syntax.Diag.error loc "this function value may raise %s: function values that raise are not supported yet" c.cname in
  List.iter (fun ((c : func), _) -> no_raises c.floc_ c) m.closures;
  List.iter (fun ((c : func), _) -> no_raises c.floc_ c) m.method_closures;
  let rec refs (x : expr) = (match x.e with FuncRef f -> no_raises x.loc f | _ -> ()); List.iter refs (sub_exprs x) in
  let rec refs_in (s : stmt) = List.iter refs (exprs_of_stmt s); List.iter (List.iter refs_in) (sub_blocks s) in
  List.iter (fun (f : func) -> List.iter refs_in f.body) funcs;
  List.iter (fun (me : meth) -> List.iter refs_in me.mbody) meths;
  List.iter (fun (me : meth) -> reject_broad_handlers me.mbody) meths;
  (* user operators called from runtime templates may not raise (4.2) *)
  List.iter (fun (me : meth) ->
      if me.mraises <> [] && List.mem me.mname [ "__add__"; "__sub__"; "__mul__"; "__truediv__"; "__eq__"; "__lt__"; "__repr__" ]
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
