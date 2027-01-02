(* SPDX-License-Identifier: MIT *)
(* Effects (specification 4.1, 4.2, 7.2, 7.3, 7.4): which exceptions a function may raise, by class (those of its
   raise statements and those of the runtime's operations it performs: an IndexError of xs[i], a KeyError of d[k],
   ...), and whether it may allocate, as fixed points over the call graph. The raise set decides where the error
   lowering checks after a call and after a guard; the claims @noalloc and @noraise (SPEC.md 4.5) are checked against
   both. The fail flag (an operation's error: one of the raise set's classes, or an int's overflow, which no except
   clause catches until C9) is kept for the lowering's evaluation order and lines.

   It is made of the files below, each of which uses only those before it; what may allocate, the claims, and where a
   thread may stop are found here. *)

open Hir
include Effects_stack
include Effects_raises
include Effects_noalloc
include Effects_noraise
include Effects_graph

(* A next(g) or g.send(v) of a generator's own body (not of a closure in it) where no try around
   it catches StopIteration (an except clause naming it or a base of it) and no with around it
   may suppress it (an __exit__ that returns a bool): where it is, if any. *)
let shown_stop_escape (body : stmt list) =
  let found = ref None in
  let catches (h : handler) = List.exists (fun d -> subclass Exceptions.stop_iteration d) h.hclasses in
  let rec block ~guarded b = List.iter (stmt ~guarded) b
  and stmt ~guarded (s : stmt) =
    if not guarded then
      List.iter (iter_expr (fun (x : expr) ->
          match x.e with
          | Call (Builtin { bk = GenOp ("next" | "send"); _ }, _, _) when !found = None -> found := Some x.loc
          | _ -> ())) (stmt_exprs s);
    match s.s with
    | Try (b, hs, o, f) ->
      block ~guarded:(guarded || List.exists catches hs) b;
      List.iter (fun h -> block ~guarded h.hbody) hs;
      block ~guarded o;
      block ~guarded f
    | With (_, _, _, ex, b) -> block ~guarded:(guarded || exit_returns_truth ex) b
    | _ -> List.iter (block ~guarded) (sub_blocks s)
  in
  block ~guarded:false body;
  !found

(* The program's own exception classes among [cs] (not the built-in ones, whose instances the
   runtime's errors are). *)
let user_classes (cs : cls list) = List.filter (fun (c : cls) -> not c.cbuiltin) cs

(* Which functions and methods may allocate, and the rules on effects: the claims @noalloc and
   @noraise, what the methods the runtime and the host call and generators may raise. After the
   escape analysis: an object in its function's frame is not an allocation. *)
let with_tparams tps k =
  let saved = !cur_tparams in
  cur_tparams := tps;
  Fun.protect ~finally:(fun () -> cur_tparams := saved) k

let func_unsafe (f : func) = with_tparams f.fast.type_params @@ fun () -> with_ranges f.fsig.params f.body (fun () -> block_unsafe f.body)
let meth_body_unsafe (me : meth) = with_tparams (me.mast.type_params @ (generic_of me.mcls).tparams) @@ fun () -> with_ranges me.msig.params me.mbody (fun () -> block_unsafe me.mbody)

(* -- the text of an int (SPEC.md 4.3 row for conversions past 4300 digits) -------------------- *)

(* str(n), f"{n}", print(n) and repr of an int past 4300 digits raise CPython's ValueError
   (too_long). A @noraise claim refuses it here, unless the int is known to fit in 64 bits: of a fixed
   width, or in a range the rules of Ranges prove. *)

(* The first conversion in [body] that may meet one, not inside a try that catches a ValueError. *)
let int_text_site ~(params : param list) (body : stmt list) =
  (* what each local that only assignments and unpackings of tuples written out set is given
     (enumerate()'s index is one); None: it is set otherwise too *)
  let given : (int, expr list option) Hashtbl.t = Hashtbl.create 8 in
  let give (v : var) x = Hashtbl.replace given v.vid (match x, Hashtbl.find_opt given v.vid with
      | Some x, None -> Some [ x ]
      | Some x, Some (Some xs) -> Some (x :: xs)
      | _ -> None) in
  List.iter (iter_stmt (fun (s : stmt) ->
      match s.s with
      | Assign (v, x) -> give v (Some x)
      | Unpack (vs, { e = TupleLit xs; _ }) when List.length vs = List.length xs -> List.iter2 (fun v x -> give v (Some x)) vs xs
      | Unpack (vs, _) -> List.iter (fun v -> give v None) vs
      | AugLocal (v, _, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) | With (_, Some v, _, _, _) -> give v None
      | _ -> ())) body;
  List.iter (fun (p : param) -> give p.pvar None) params;
  let rec fits (x : expr) =
    match x.e with
    | Call (Builtin { bk = Hash _ | Ord; _ }, _, _) -> true
    | Call (Builtin { info = { bcall = CMethod ("count" | "index" | "find" | "rfind" | "rindex"); _ }; _ }, _, _) -> true   (* a length's *)
    | Arith ((Syntax.Ast.Add | Sub), a, b) -> (fits a && fits b) || in_range x   (* a digit more at most *)
    | Local v when v.vglobal = None && not v.boxed && (match Hashtbl.find_opt given v.vid with Some (Some _) -> true | _ -> false) ->
      let xs = Option.join (Hashtbl.find_opt given v.vid) in
      Hashtbl.replace given v.vid None;   (* (one given itself: not known) *)
      let r = List.for_all fits (Option.get xs) || in_range x in
      Hashtbl.replace given v.vid xs;
      r
    | Call (Builtin { info = { bcall = CFunc "snakehead::int_text"; _ }; _ }, [ y ], _) -> fits y
    | Int _ | Widen { ty = TFixed _; _ } | Call (Builtin { bk = EnumValue | Len; _ }, _, _) -> true
    | _ -> in_range x
  and in_range x =
    is_int_result x.ty
    && (match !cur_ranges with
        | Some r -> Ranges.width (Ranges.of_expr (Lazy.force r) x) = Ranges.H64
        | None -> false) in
  (* a format in base 2, 8 or 16 has no limit *)
  let unlimited (spec : expr list) = match spec with
    | [ { e = Str t; _ } ] when t <> "" -> String.contains "bBoOxX" t.[String.length t - 1]
    | _ -> false in
  let big (x : expr) = int_in_text x.ty && not (fits x) in
  let found (e : expr) what =
    Some (site e.loc (Printf.sprintf "makes the text of %s, which raises ValueError past 4300 digits: test its range before (`if -2**63 <= n < 2**63:`), or use an i64" what)) in
  let own (e : expr) =
    let of_ xs = match List.find_opt big xs with
      | Some x -> found (if x.loc.line > 0 then x else e) (if is_int_result x.ty then "an int of any size" else "a " ^ ty_name x.ty ^ ", which may hold an int of any size")
      | None -> None in
    match e.e with
    | Call (Builtin { bk = Print _ | StrOf | ReprOf; _ }, xs, _) -> of_ xs
    | Call (Builtin { info = { bcall = CFunc "snakehead::format_int"; _ }; _ }, x :: spec, _) when not (unlimited spec) -> of_ [ x ]
    | Call (Method m, x :: _, _) when is_default_text m -> of_ [ x ]   (* print(x) of a dataclass *)
    | Format ps -> of_ (List.filter_map (function FValue y -> Some y | _ -> None) ps)
    | _ -> None in
  let rec expr (e : expr) =
    match e.e with
    | Comp (b, _) -> block b
    | _ -> first (first_of expr (children e)) (lazy (own e))
  and block b = first_of stmt b
  and stmt (s : stmt) =
    match s.s with
    | Try (_, hs, o, f) when List.exists (fun h -> handles h Exceptions.value_error) hs ->
      first_of block (List.map (fun h -> h.hbody) hs @ [ o; f ])
    | _ -> first (first_of expr (stmt_exprs s)) (lazy (first_of block (stmt_blocks s))) in
  block body

(* The claims: a claimed function, or one it calls, that makes such a text. *)
let check_noraise_texts funcs meths =
  if !Syntax.Int_mode.bigint then begin
    let values = lazy (
      let out = ref [] in
      let rec e (x : expr) =
        (match x.e with
         | Closure f | FuncRef f | GenericRef (f, _) -> out := (x.ty, Callgraph.F f) :: !out
         | BoundMethod (_, m) -> out := (x.ty, Callgraph.V m) :: !out
         | Comp (b, _) -> List.iter st b
         | _ -> ());
        List.iter e (children x)
      and st (s : stmt) = List.iter e (stmt_exprs s); List.iter (List.iter st) (sub_blocks s) in
      List.iter (fun (f : func) -> List.iter st f.body) funcs;
      List.iter (fun (m : meth) -> List.iter st m.mbody) meths;
      !out) in
    (* [b] without the bodies of the tries that catch it *)
    let rec uncaught b = List.map (fun (s : stmt) ->
        match s.s with
        | Try (b, hs, o, f) ->
          let b = if List.exists (fun h -> handles h Exceptions.value_error) hs then [] else uncaught b in
          { s with s = Try (b, List.map (fun h -> { h with hbody = uncaught h.hbody }) hs, uncaught o, uncaught f) }
        | If (c, a, b) -> { s with s = If (c, uncaught a, uncaught b) }
        | While (c, a) -> { s with s = While (c, uncaught a) }
        | ForRange (v, a, b, c, d) -> { s with s = ForRange (v, a, b, c, uncaught d) }
        | ForList (v, l, a) -> { s with s = ForList (v, l, uncaught a) }
        | ForIter (v, l, a) -> { s with s = ForIter (v, l, uncaught a) }
        | With (m, v, a, x, b) -> { s with s = With (m, v, a, x, uncaught b) }
        | _ -> s) b in
    let search start =
      let seen = Hashtbl.create 16 in
      let visit key name md tparams params body path =
        if Hashtbl.mem seen key then None
        else begin
          Hashtbl.replace seen key ();
          enter_mod md;
          let found = with_tparams tparams @@ fun () -> with_ranges params body (fun () -> int_text_site ~params body) in
          Some (found, name, path, body)
        end in
      (* breadth first: the nearest one, with the calls that lead to it *)
      let rec go = function
        | [] -> None
        | (node, path) :: rest -> (
          let reached = match node with
            | Callgraph.F (f : func) when f.extern = None ->
              visit (func_key f) f.name f.fmod f.fast.type_params f.fsig.params f.body path
            | Callgraph.M (m : meth) when m.mhost = None ->
              visit (meth_key m) (meth_name m) m.mcls.cmod (m.mast.type_params @ (generic_of m.mcls).tparams) m.msig.params m.mbody path
            | _ -> None in
          match reached with
          | None -> (
            match node with
            | Callgraph.V m -> go (((Callgraph.M m, path) :: List.map (fun o -> (Callgraph.M o, path)) (all_overrides m)) @ rest)
            | _ -> go rest)
          | Some (Some u, _, path, _) -> Some (u, path)
          | Some (None, _, path, body) ->
            let types = ref [] in
            let value t = types := t :: !types; Callgraph.S first_value in
            (* (what a __repr__ raises in a log call stays in the record) *)
            let callees = List.rev (calls_of ~logged:false ~value (uncaught body)) in
            let called = List.filter_map (fun (t, n) -> if List.exists (fun u -> ty_match t u) !types then Some n else None)
                (if !types = [] then [] else Lazy.force values) in
            let generators = if List.mem (Callgraph.S resumed_by_call) callees || List.mem (Callgraph.S resumed_by_loop) callees
              then List.filter_map (fun (f : func) -> if f.generator <> None then Some (Callgraph.F f) else None) funcs else [] in
            let name = function
              | Callgraph.F (f : func) -> f.name | M m | V m -> meth_name m | S _ -> "" in
            go (rest @ List.map (fun n -> (n, path @ [ name n ])) (callees @ called @ generators))) in
      go [ (start, []) ] in
    let check what (claim : loc) md node =
      match search node with
      | None -> ()
      | Some (u, []) -> enter_mod md; Syntax.Diag.error u.at "%s (line %d), but this %s" what claim.line (describe u)
      | Some (u, path) ->
        (* at the place in the function that makes the text, with the calls that lead there *)
        Syntax.Diag.error u.at "%s (line %d), and calls %s, but this %s" what claim.line (String.concat ", which calls " path) (describe u) in
    List.iter (fun (f : func) ->
        Option.iter (fun claim -> check (f.name ^ " is claimed @noraise") claim f.fmod (Callgraph.F f)) f.noraise) funcs;
    List.iter (fun (m : meth) ->
        Option.iter (fun claim -> check (meth_name m ^ " is claimed @noraise") claim m.mcls.cmod (Callgraph.V m)) m.mnoraise;
        if m.mname <> "__init__" then
          let rec host_claim (c : cls option) = match c with
            | None -> None
            | Some c -> (
              match List.find_opt (fun (o : meth) -> o.mname = m.mname) c.methods with
              | Some { mhost = Some _; mnoraise = Some claim; _ } -> Some (c, claim)
              | _ -> host_claim c.base) in
          match host_claim m.mcls.base with
          | Some (c, claim) when m.mhost = None ->
            check (Printf.sprintf "%s overrides the host's %s.%s, which its stub claims @noraise" (meth_name m) c.cname m.mname) claim m.mcls.cmod (Callgraph.M m)
          | _ -> ()) meths
  end

let virtual_steps m =
  let r = List.exists meth_steps (m :: all_overrides m) in   (* a stop of the thread too (may_stop_meth) *)
  Facts.note "virtual-steps" (meth_key m) (fun () -> fact_bool r); r

let callee_steps (c : callee) =
  match c with
  | Func { extern = Some x; _ } -> x.reenters
  | Func f | Generic (f, _) -> f.generator = None && func_steps f
  | Method { mhost = Some _; mvirtual = true; _ } -> true   (* maybe a script's override *)
  | Method m | GenericMethod (m, _) | Super m -> virtual_steps m
  | Ctor (c, _) -> dc_ctor_unsafe Syntax.Ast.no_loc c <> None || Option.fold ~none:false ~some:virtual_steps (ctor_meth c)
  | Builtin { bk = GenOp _ | JobOp _ | JobSubmit | Dyn _; _ } -> true
  (* these run a key function under a frame of slots, not an unrooted one *)
  | Builtin { info = { bcall = CFunc ("snakehead::sorted_by" | "snakehead::list_min_by" | "snakehead::list_max_by" | "snakehead::min_by" | "snakehead::max_by")
                             | CMethod "sort_by"; _ }; _ } -> true
  (* the collector's work itself *)
  | Builtin { info = { bcall = CFunc ("snakehead::collect_for" | "snakehead::heap::collect" | "snakehead::heap::freeze"); _ }; _ } -> true
  | Builtin _ -> false   (* what the runtime runs of the program's counts as unrooted there *)

(* Whether a collection may run while a function's body does (the shadow stack, docs/memory.md):
   it reaches a safe point of its own or of what it calls. A body has safe points of its own when
   it allocates something other than an int, or has a loop that allocates anything; int arithmetic
   outside a loop has none, as it makes a bounded number of big ints and nearly always none. What
   resumes a generator or runs a with statement counts as reaching one, and so does a call whose
   callee is not known. [unsafe] is known for every function before (claims_and_rules). *)
let rec calls_step (e : expr) =
  (* the expression's own operation; no `_`: a new form must be judged here. One that runs the
     program's code calls it by a callee known here, or is one of the runtime's, which counts as
     unrooted while it does *)
  (match e.e with
   | Call (c, _, _) -> callee_steps c
   | Operator (_, _, m, _, _) -> virtual_steps m
   | CallValue _ -> true
   | Comp (b, v) when taken_in v -> List.exists stmt_calls_step b
   | Comp _ -> true   (* a loop, and what it builds *)
   | Int _ | BigInt _ | Float _ | Bool _ | Str _ | Bytes _ | None_ | EnumMember _ | TypeRef _ | TypeOf _
   | Local _ | Const _ | Self | Field _ | HasField _ | Index _
   | Arith _ | Neg _ | Not _ | Compare _ | Chain _ | And _ | Or _ | IfExp _ | Truth _ | IsNone _
   | ListLit _ | TupleLit _ | Pack _ | Format _ | ToFloat _ | Widen _
   | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | IsInstance _ | InstanceOf _ | NarrowedAs _ | NotNone _
   | Closure _ | FuncRef _ | GenericRef _ | BoundMethod _   (* made, not called *) -> false)
  || List.exists calls_step (children e)

and stmt_calls_step (s : stmt) =
  (* the statement's own call, which is in no expression of it; no `_`, as above *)
  (match s.s with
   | BaseInit (m, _, _) -> Option.fold ~none:false ~some:virtual_steps (base_init_runs m)
   | ForIter _ | With _ | YieldFrom _ | Yield _ | Await _ -> true
   (* what a raise makes is garbage once an except clause has it: the sites count none of it *)
   | Try (_, _ :: _, _, _) -> true
   | Assign _ | SetField _ | SetIndex _ | AugLocal _ | AugField _ | AugIndex _ | Unpack _ | ExprStmt _ | If _ | While _
   | ForRange _ | ForList _ | Return _ | Break | Continue | Pass | Raise _ | Try _ | SuperInit -> false)
  || List.exists calls_step (stmt_exprs s) || List.exists (List.exists stmt_calls_step) (stmt_blocks s)

(* Whether a statement's own operation, not the statements in it, may allocate something other than an int
   (which the lowering marks itself): what the shadow stack's pass asks of a loop's step. *)
let stmt_makes ranges (s : stmt) =
  let saved_ranges = !cur_ranges in
  cur_ranges := Some ranges;
  Fun.protect ~finally:(fun () -> cur_ranges := saved_ranges) @@ fun () ->
  let own () = first_of expr_unsafe (stmt_exprs s) <> None in
  let saved = !for_steps in
  for_steps := true;
  Fun.protect ~finally:(fun () -> for_steps := saved) (fun () ->
      match s.s with
      | If _ | While _ | ForRange _ | ForList _ | ForIter _ -> own ()
      | Raise _ | Try _ | With _ | Yield _ | YieldFrom _ | Await _ | SuperInit | BaseInit _ -> true
      | Assign _ | SetField _ | SetIndex _ | AugLocal _ | AugField _ | AugIndex _ | Unpack _ | ExprStmt _ | Return _ -> stmt_unsafe s <> None
      | Break | Continue | Pass -> false)

(* Whether a call may allocate, an int too: what the lowering reads of a callee beside the steps *)
let func_allocates (f : func) =
  let r = f.unsafe <> None || func_steps f in
  Facts.note "allocates" (fact_func_key f) (fun () -> fact_bool r); r
let virtual_allocates (m : meth) =
  let r = meth_unsafe Syntax.Ast.no_loc m <> None || virtual_steps m in
  Facts.note "allocates" (meth_key m) (fun () -> fact_bool r); r

(* (a loop over a range in it too) *)
let rec loop_makes (s : stmt) = range_makes s || List.exists (List.exists loop_makes) (stmt_blocks s)

let rec stmt_reaches_step (s : stmt) =
  stmt_calls_step s
  || match s.s with
  | While _ | ForRange _ | ForList _ | ForIter _ ->
    for_steps := false;
    Fun.protect ~finally:(fun () -> for_steps := true) (fun () -> stmt_unsafe s <> None || loop_makes s)
  | Assign _ | SetField _ | SetIndex _ | AugLocal _ | AugField _ | AugIndex _ | Unpack _ | ExprStmt _ | If _ | Return _ | Break | Continue
  | Pass | Raise _ | Try _ | With _ | Yield _ | YieldFrom _ | Await _ | SuperInit | BaseInit _ ->
    stmt_unsafe s <> None || List.exists (List.exists stmt_reaches_step) (stmt_blocks s)

(* [recursive]: a recursion is a loop: where one allocates anything, an int too, it has a safe
   point on its cycle *)
let body_reaches_step ~recursive ~(unsafe : unsafe option) params body =
  (recursive && unsafe <> None)
  || with_ranges params body (fun () ->
      for_steps := true;
      Fun.protect ~finally:(fun () -> for_steps := false) (fun () -> List.exists stmt_reaches_step body))

(* Why each function may allocate, and the functions that a collection may run in *)
let allocations funcs meths =
  (* allocation: a fixed point too (a site only ever appears), evaluating again only the
     functions that read one that changed, as rounds over every function would
     (reads_of looks at no method's overrides: with_overrides, and its cache, are for
     raises_and_fails) *)
  let roots = List.map (fun f -> Callgraph.F f) funcs @ List.map (fun m -> Callgraph.M m) meths in
  let read = groups runtime_dunder in
  let deps = Callgraph.dispatch ~group:read.group roots (fun _ n -> fst (reads_of read (body_of n))) in
  let readers = Callgraph.readers deps in
  let w = Callgraph.Worklist.create deps.roots in
  let found i = readers i (Callgraph.Worklist.dirty w) in
  Callgraph.Worklist.run w ~round:ignore ~eval:(fun i ->
      match deps.nodes.(i) with
      | F f ->
        enter_mod f.fmod;
        if f.unsafe = None && f.extern = None then
          (match func_unsafe f with Some r -> f.unsafe <- Some r; found i | None -> ())
      | M me ->
        enter_mod me.mcls.cmod;
        if me.munsafe = None then
          (match meth_body_unsafe me with Some r -> me.munsafe <- Some r; found i | None -> ())
      | V _ | S _ -> ());
  (* The fixed point keeps the site it found first, which may be a later line than a call
     found unsafe only in a later round. With every unsafe callee now known, take the first
     site in source order; a call's cause stays the callee's site from the fixed point, which
     never leads back round a cycle. All are computed before any is stored. *)
  let fs' = List.filter_map (fun (f : func) -> enter_mod f.fmod; if f.unsafe <> None then Some (f, func_unsafe f) else None) funcs in
  let ms' = List.filter_map (fun (me : meth) -> enter_mod me.mcls.cmod; if me.munsafe <> None then Some (me, meth_body_unsafe me) else None) meths in
  List.iter (fun ((f : func), u) -> f.unsafe <- u) fs';
  List.iter (fun ((me : meth), u) -> me.munsafe <- u) ms';
  (* the functions a collection may run in: a fixed point again, on what is known to allocate *)
  Hashtbl.reset step_keys;
  Hashtbl.reset stopping;
  let w = Callgraph.Worklist.create deps.roots in
  let found i key = Hashtbl.replace step_keys key (); readers i (Callgraph.Worklist.dirty w) in
  Callgraph.Worklist.run w ~round:ignore ~eval:(fun i ->
      match deps.nodes.(i) with
      | F f ->
        enter_mod f.fmod;
        if f.extern = None && not (func_steps f) && (f.generator <> None || with_tparams f.fast.type_params @@ fun () -> body_reaches_step ~recursive:(is_recursive_func f) ~unsafe:f.unsafe f.fsig.params f.body) then
          found i (func_key f)
      | M me ->
        enter_mod me.mcls.cmod;
        if not (meth_steps me) && with_tparams (me.mast.type_params @ (generic_of me.mcls).tparams) (fun () -> body_reaches_step ~recursive:(is_recursive_meth me) ~unsafe:me.munsafe me.msig.params me.mbody) then found i (meth_key me)
      | V _ | S _ -> ())

let claims_and_rules (p : program) =
  whole := None;
  By_body.Table.reset ranges_cache;
  Hashtbl.reset mod_texts;
  List.iter (fun (m : module_) -> Hashtbl.replace mod_texts m.mod_name (Ranges.source_text m.source)) p.modules;
  let funcs = program_funcs p and meths = program_meths p in
  Hashtbl.reset raise_sites;
  Hashtbl.reset raise_busy;
  allocations funcs meths;
  check_noalloc funcs meths;
  check_noraise funcs meths;
  check_noraise_texts funcs meths;
  (* (an override may raise what the method it overrides does not, 4.2: a call of the method
     tests for what any override raises, callee_raises) *)
  (* the objects whose text the runtime makes: their __str__ may not raise an exception of the
     program's classes, and a __format__ of their own (or a subclass's) is not called there. The
     runtime's own errors in them (a built-in class) still jump past the runtime's frames, until
     the runtime's text calls test (E3, Q1) *)
  List.iter (fun ((c : cls), formatted, loc, md) -> enter_mod md;
      (match str_method c with
       | Some m when user_classes (callee_raises (Method m)) <> [] ->
         Syntax.Diag.error loc "a union or a `T | None` holding a %s is printed by the runtime, which cannot see the exception %s.__str__ may raise: not supported yet (narrow it first)"
           c.cname c.cname
       | _ -> ());
      if formatted then
        match format_method c with
        | Some m when (not (is_default_text m)) || List.exists (fun (o : meth) -> subclass o.mcls c) m.moverrides ->
          Syntax.Diag.error loc "a union or a `T | None` holding a %s is formatted by the runtime, which does not call __format__: not supported yet (narrow it first)" c.cname
        | _ -> ()) (List.rev !runtime_text);
  (* an override of a host class's virtual method may raise (SPEC.md 5.2 B5, H1): the
     exception comes back to the host, which hands it on or reports it; unless the host's stub
     claims the method @noraise, which every override then keeps, as for a script method's claim
     (check_noraise; the host's classes are not among the program's, so their overrides are
     found here, through any script classes between) *)
  List.iter (fun (o : meth) -> enter_mod o.mcls.cmod;
      let rec host_claim (c : cls option) =
        match c with
        | None -> None
        | Some c -> (
          match List.find_opt (fun (m : meth) -> m.mname = o.mname) c.methods with
          | Some ({ mhost = Some _; mnoraise = Some claim; _ } as bm) -> Some (bm, claim)
          | _ -> host_claim c.base) in
      if o.mname <> "__init__" then
        match host_claim o.mcls.base with
        | Some (bm, (claim : loc)) -> (
          match broken_claim o.mloc o.msig.params o.mraises o.mbody with
          | None -> ()
          | Some u ->
            let stub = match Option.bind bm.mcls.chost (Hashtbl.find_opt host_pymods) with Some m -> m ^ ".pyi" | None -> "its stub" in
            Syntax.Diag.error u.at "%s overrides the host's %s, which its stub claims @noraise (%s, line %d), but this %s"
              (meth_name o) (meth_name bm) stub claim.line (describe u))
        | None -> ()) meths;
  (* PEP 479: a StopIteration leaving a generator becomes a RuntimeError, at run time
     (snakehead::suspending); where the generator's own body shows the escape, a next() or
     send() of its own outside any try that catches StopIteration, it is a compile error
     (SPEC.md 4.2) *)
  List.iter (fun (f : func) -> enter_mod f.fmod;
      if f.generator <> None then
        match shown_stop_escape f.body with
        | Some loc ->
          Syntax.Diag.error loc
            "generator %s may let StopIteration out from this next() or send(), which CPython turns into a RuntimeError: catch it inside, or use next(g, default)"
            f.name
        | None -> ()) funcs;
  (* OverflowError itself from here on (converted) *)
  List.iter (fun (f : func) -> f.raises <- settled f.raises) funcs;
  List.iter (fun (m : meth) -> m.mraises <- settled m.mraises) meths;
  any_generator_raises := settled !any_generator_raises;
  job_raises := settled !job_raises;
  fn_raises := List.map (fun (t, rs) -> (t, settled rs)) !fn_raises;
  converting := false

(* The effects report (snakehead check --report=effects): one line per function and method, with what
   the two claims (SPEC.md 4.5) would find: "noraise" or what it may raise, "noalloc" or the first
   site that allocates. It leaves RecursionError and KeyboardInterrupt out, as @noraise does:
   every call of the program's code may raise them (4.3, 4.6, counts_func). *)
let report (m : module_) =
  let line name raises _fails unsafe =
    let raises = claimed_raises raises in
    let parts =
      [ (if raises = [] then "noraise" else "may raise " ^ class_names raises);
        (match unsafe with
         | None -> "noalloc"
         | Some u -> Printf.sprintf "may allocate: line %d %s" u.at.line (describe u)) ]
    in
    Printf.sprintf "%s: %s" name (String.concat "; " parts)
  in
  List.concat_map (function
      | IFunc f -> [ line f.name f.raises f.fails (match f.generator with
          | Some _ -> Some (site f.floc_ "is a generator, whose call allocates its frame")
          | None -> f.unsafe) ]
      | IClass c -> List.map (fun (me : meth) -> line (meth_name me) me.mraises me.mfails me.munsafe) c.methods
      | IConst _ | IEnum _ -> []) m.items
  @ List.map (fun ((c : func), _) -> line (Printf.sprintf "%s (line %d)" c.name c.floc_.line) c.raises c.fails c.unsafe) m.closures
  @ List.map (fun ((c : func), _) -> line (Printf.sprintf "%s (line %d)" c.name c.floc_.line) c.raises c.fails c.unsafe) m.method_closures

(* -- where a thread may stop (SPEC.md 5.3 T5) -------------------------------------------------

   In a program with threads the collector of the shared heap stops every thread: at a safe point
   of a function that may allocate, at a loop's interrupt check, or in a wait of the runtime's (a
   Lock's, a join's, a sleep, a job's result). A function that may stop, itself or in a call, keeps
   its references in a frame as one that may allocate does (Lower.Shadow). Not at a function's
   entry check: the caller's arguments may be in no slot there. An import is such a wait. Computed beside the @noalloc sites
   and apart from them: a @noalloc function may stop. A function of the runtime's that may wait says so (bwaits:
   @cpp's waits=True, Builtin_facts); the stress mode ends a program that waits under a function said not to. *)
let find_stops funcs meths =
  Hashtbl.reset stopping;
  if !Syntax.Threads.on then begin
    (* an import waits for a thread that is initialising the module (snakehead::threading::Import) *)
    Hashtbl.iter (fun _ (f : func) -> Hashtbl.replace stopping (func_key f) ()) Context.mod_inits;
    let func (f : func) = (match f.extern with Some x -> Ffi.waits x.cpp | None -> false) || (if f.extern = None && f.generator = None then func_steps f else f.unsafe <> None) || Hashtbl.mem stopping (func_key f) in
    let meth (m : meth) = List.exists (fun (m : meth) -> if m.mhost = None then meth_steps m else m.munsafe <> None) (m :: all_overrides m) in
    let expr (x : expr) = match x.e with
      | Call (c, _, _) -> (
        match c with
        | Func f | Generic (f, _) -> func f
        | Method m | GenericMethod (m, _) | Super m -> meth m
        | Ctor (c, _) -> (match ctor_meth c with Some m -> meth m | None -> false)
        | Builtin { bk = GenOp _; _ } -> true
        | Builtin b -> b.info.bwaits)
      | Comp (_, v) when taken_in v -> false   (* (its statements are asked themselves) *)
      | CallValue _ | Comp _ -> true
      | Operator (_, _, m, _, _) -> meth m
      | _ -> false in
    let stmt (s : stmt) =
      Hashtbl.mem polling_loops s.id
      || (match s.s with
          | ForIter _ | Yield _ | YieldFrom _ | Await _ -> true
          | With (_, _, enter, exit, _) -> meth enter || meth exit
          | BaseInit (m, _, _) -> meth m
          | _ -> false)
      || List.exists (exists_expr expr) (stmt_exprs s) in
    (* what an operator, a built-in or the runtime calls of the program's too (a comparison's __ne__, a key's
       __hash__, a str's __str__) *)
    let read = groups runtime_dunder in
    let calls_one = function Callgraph.F f -> func f | Callgraph.V m -> meth m | Callgraph.M m -> meth m | Callgraph.S _ -> false in
    let rec calls = function Callgraph.S k -> List.exists calls (read.group k) | n -> calls_one n in
    let body b callees = List.exists (exists_stmt stmt) b || List.exists calls callees in
    let funcs = List.filter_map (fun (f : func) -> if f.extern = None then Some (f, fst (reads_of read f.body)) else None) funcs
    and meths = List.map (fun (m : meth) -> (m, fst (reads_of read m.mbody))) meths in
    let again = ref true in
    while !again do
      again := false;
      List.iter (fun ((f : func), callees) ->
          if not (Hashtbl.mem stopping (func_key f)) && body f.body callees then (Hashtbl.replace stopping (func_key f) (); again := true)) funcs;
      List.iter (fun ((m : meth), callees) ->
          if not (Hashtbl.mem stopping (meth_key m)) && body m.mbody callees then (Hashtbl.replace stopping (meth_key m) (); again := true)) meths
    done
  end

(* The allocations again, with what is known over the whole program: an int that no function alone shows to be small may be
   (`n - 1` of a parameter that is given small ints), and one that makes none, nor calls what does, needs no frame of roots and no
   safe point. For the lowering alone: the claims and the messages are judged without, so that they do not turn on a program's
   other modules. After Field_ranges, on the bodies that are lowered; a site only ever goes. *)
let allocations_again (w : whole) (p : program) =
  let funcs = program_funcs p and meths = program_meths p in
  whole := Some w;
  By_body.Table.reset ranges_cache;
  List.iter (fun (f : func) -> if f.extern = None && f.body <> [] then f.unsafe <- None) funcs;
  List.iter (fun (m : meth) -> if m.mhost = None && m.mbody <> [] then m.munsafe <- None) meths;
  allocations funcs meths;
  find_stops funcs meths
