(* SPDX-License-Identifier: MIT *)
(* The shadow stack (SPEC.md 10, Snakehead 0.2; runtime/include/snakehead/gc/shadow.hpp): the
   frames of typed slots in which compiled functions keep the references they hold across a
   call, so that the collector traces them as roots while compiled code runs. On by default
   (Snakehead 0.2); the compiler's environment may set SNAKEHEAD_SHADOW_STACK to another mode:

   - "live" (the default; also "ctx", its name while it was measured): a frame in each function that may
     allocate (Semantic.Effects: the function's unsafe site, as @noalloc reads it), with a
     slot for each local that holds a reference and may be used after a call made while it
     holds its value (Live below), and for each object in the function's frame; no frame
     without a slot; the frame pushed at the first statement of the body that needs it;
   - "alloc": as "live", but a slot for every local of a type that is not a number, and the
     frame pushed at the function's start (measured: docs/memory.md);
   - "all": as "alloc", in every function, allocating or not (measured);
   - "off": no frames and no safe points (Snakehead 0.1's code: a stand-alone program then
     collects only at its idle points, which it has none of; for measuring and for bisecting).

   A slot has the local's C++ type, or snakehead::shadow::Erased where the lowering did not
   spell it (auto). The local is stored into its slot where it is declared or assigned. The
   frame's head is in the thread's runtime context, reached through the function's
   snakehead::activation where it counts its depth (SNK_ROOTS). *)

module C = Cppgen.Cpp

type mode = Off | Alloc | Live | All

let mode =
  lazy (match Sys.getenv_opt "SNAKEHEAD_SHADOW_STACK" with
      | Some "alloc" -> Alloc
      | Some "all" -> All
      | Some "off" -> Off
      | _ -> Live)

let enabled () = Lazy.force mode <> Off

let frame_name = "snk_roots_"

(* the C++ types of locals that never hold a reference *)
let scalar t =
  let t = String.trim t in
  let t = if String.length t > 6 && String.sub t 0 6 = "const " then String.sub t 6 (String.length t - 6) else t in
  (* an int: a big one refers to its Big on the heap (a local proven 64-bit is a std::int64_t) *)
  (t = "snakehead::Int" && not !Syntax.Int_mode.bigint) ||
  List.mem t [ "double"; "float"; "bool"; "int"; "char"; "std::size_t"; "std::int8_t"; "std::int16_t";
               "std::int32_t"; "std::int64_t"; "std::uint8_t"; "std::uint16_t"; "std::uint32_t"; "std::uint64_t";
               "const snakehead::Descriptor*"; "snakehead::Traceback*"; "const bool";
               "const double"; "static bool" ]
  || (String.length t > 6 && String.sub t 0 6 = "static")
  || (String.length t > 9 && String.sub t 0 9 = "constexpr")


(* = and the compound assignments (a str's += makes a new one) *)
let assigns op =
  String.length op >= 1 && op.[String.length op - 1] = '=' && not (List.mem op [ "=="; "!="; "<="; ">=" ])

let root_fn = "snakehead::shadow::root<"
let is_root_fn s = String.length s > String.length root_fn && String.sub s 0 (String.length root_fn) = root_fn
let root k x = C.Call (C.Id (Printf.sprintf "%s%d>" root_fn k), [ C.Id frame_name; x ])

(* An object in its function's frame (snakehead::stack<T>, SPEC.md 5.1): its storage is a slot
   from its declaration on, whatever the liveness of the locals that point to it. *)
let is_stack t =
  let t = String.trim t and p = "snakehead::stack<" in
  String.length t > String.length p && String.sub t 0 (String.length p) = p

(* a local the shadow stack's own pass bound (hoist below) *)
let held_prefix = "snk_held_"
let is_held n = String.length n > String.length held_prefix && String.sub n 0 (String.length held_prefix) = held_prefix

(* the slot of a with's `as` value (the parameter of its body's lambda, which nothing of the
   frame names otherwise): a key of its own, as the name may be a local's too *)
let as_prefix = "snk_as_"
let is_as n = String.length n > String.length as_prefix && String.sub n 0 (String.length as_prefix) = as_prefix

(* The slot's C++ type for a local declared as [t]: [t] itself (the frame drops cv and
   references), or Erased where the compiler did not spell it. *)
let slot_type t =
  let t = String.trim t in
  let words = String.split_on_char ' ' t |> List.filter (fun w -> w <> "" && w <> "const") in
  match words with
  | [ ("auto" | "auto&" | "auto&&") ] | [ "auto"; ("&" | "&&") ] -> "snakehead::shadow::Erased"
  | _ -> t

(* -- liveness ("live") ---------------------------------------------------------------- *)

(* The atomic reads and stores of a program with threads (Lexpr.loaded, Lexpr.stores): no call, as
   no collection runs in one. *)
let is_access f =
  match f with
  | "snakehead::load" | "snakehead::load_global" | "snakehead::store" | "snakehead::store_global" | "snakehead::store_set_field"
  | "snakehead::still_object" | "snakehead::set_field" | "snakehead::get_field" | "snakehead::get_field_d" -> Syntax.Threads.atomic ()
  | _ -> false

(* Whether an expression calls anything: any call may allocate, as far as this goes (a
   collection runs only at an allocation). A name with a parenthesis in it is code the
   lowering wrote as text (a lambda), counted as a call. *)
let rec calls (e : C.expr) =
  match e with
  | C.Id s -> String.contains s '('
  | C.Line _ -> false
  | C.Call (C.Id f, _) when is_root_fn f -> false
  | C.Call (C.Id f, xs) when is_access f -> List.exists calls xs
  | C.Call _ -> true
  | C.Bin (_, a, b) | C.Index (a, b) -> calls a || calls b
  | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> calls a
  | C.Cond (a, b, c) -> calls a || calls b || calls c
  | C.Braced (_, xs) -> List.exists calls xs

let rec uses x (e : C.expr) =
  match e with
  | C.Id s -> s = x || (String.contains s '(' && String.length s > 0)  (* text: maybe *)
  | C.Line _ -> false
  | C.Call (g, xs) -> uses x g || List.exists (uses x) xs
  | C.Bin (_, a, b) | C.Index (a, b) -> uses x a || uses x b
  | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> uses x a
  | C.Cond (a, b, c) -> uses x a || uses x b || uses x c
  | C.Braced (_, xs) -> List.exists (uses x) xs

let init_exprs = function C.NoInit -> [] | C.Eq e -> [ e ] | C.Brace es -> es

(* the expressions of a statement itself, not of the statements in it *)
let own_exprs (x : C.stmt) =
  match x.st with
  | C.Decl (_, _, i) -> init_exprs i
  | C.ExprS e -> [ e ]
  | C.Return e -> Option.to_list e
  | C.If (c, _, _) | C.Check (c, _) | C.While (c, _) | C.Switch (c, _) -> [ c ]
  | C.Test (C.TRequire (e, _)) | C.Test (C.TRaise (e, _)) -> [ e ]
  | C.For (h, _) -> [ h.fstart; h.fcond; h.fstep ]
  | C.ForEach (_, _, r, _) -> [ r ]
  | C.WithGuard (m, _, _, _, _, _) -> [ m ]
  | _ -> []

let sub_stmts (x : C.stmt) =
  match x.st with
  | C.If (_, a, d) -> a @ d
  | C.Check (_, s) -> [ s ]
  | C.While (_, a) | C.For (_, a) | C.ForEach (_, _, _, a) | C.Block a | C.Switch (_, a) -> a
  | C.TryGuard (a, hs, o, fin) -> a @ List.concat_map (fun (_, _, _, h) -> h) hs @ Option.value o ~default:[] @ Option.value fin ~default:[]
  | C.WithGuard (_, _, _, a, c, _) -> a @ c
  | _ -> []

(* Whether a loop's interrupt check counts as a call: for the liveness, in a program with threads,
   where it is a stopping point (SPEC.md 5.3 T5), at which this thread's frames may be traced;
   not for where the safe points go. *)
let polls_count = ref false
let counting_polls f = polls_count := !Syntax.Threads.on; Fun.protect ~finally:(fun () -> polls_count := false) f

let rec stmt_calls (x : C.stmt) =
  List.exists calls (own_exprs x) || List.exists stmt_calls (sub_stmts x)
  || (!polls_count && match x.st with C.Test (C.TSafepoint _) -> true | _ -> false)
let rec stmt_uses v (x : C.stmt) = List.exists (uses v) (own_exprs x) || List.exists (stmt_uses v) (sub_stmts x)

(* A statement that uses [v] once, as an argument of its only call: the callee keeps its
   parameter itself, so [v] need not be kept across that call. *)
let passed_only v (x : C.stmt) =
  sub_stmts x = []
  && (let rec ncalls (e : C.expr) = match e with
      | C.Call (C.Id f, xs) when is_root_fn f || is_access f -> List.fold_left (fun n e -> n + ncalls e) 0 xs
      | C.Call (g, xs) -> 1 + ncalls g + List.fold_left (fun n e -> n + ncalls e) 0 xs
      | C.Id s -> if String.contains s '(' then 2 else 0
      | C.Line _ -> 0
      | C.Bin (_, a, b) | C.Index (a, b) -> ncalls a + ncalls b
      | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> ncalls a
      | C.Cond (a, b, c) -> ncalls a + ncalls b + ncalls c
      | C.Braced (_, xs) -> List.fold_left (fun n e -> n + ncalls e) 0 xs in
      List.fold_left (fun n e -> n + ncalls e) 0 (own_exprs x) = 1)
  && List.exists (fun e ->
      let rec direct (e : C.expr) = match e with
        | C.Call (_, xs) -> List.exists (function C.Id s -> s = v | _ -> false) xs || List.exists direct xs
        | C.Bin (_, a, b) -> direct a || direct b
        | C.Un (_, a) | C.Lined (_, a) -> direct a
        | _ -> false in
      direct e) (own_exprs x)

(* Whether [v], holding its value at the start of [rest], may be used after a call made while
   it holds it. A compound statement that uses it counts as such a use if it calls anything. *)
let live_across v (rest : C.stmt list) =
  let rec go crossed = function
    | [] -> false
    | (x : C.stmt) :: tl ->
      let u = stmt_uses v x and c = stmt_calls x in
      if u && (crossed || (c && not (passed_only v x))) then true
      else go (crossed || c) tl in
  go false rest

(* The locals that need a slot: each one live across a call after one of its definitions.
   A local assigned after its declaration, and a loop variable, are judged on the rest of
   their scope as a whole (any use after any call). *)
let needed ~(params : string list) (body : C.stmt list) =
  let need = Hashtbl.create 16 in
  let assigned = Hashtbl.create 16 in
  let rec note_assign (e : C.expr) = match e with
    | C.Bin ("=", C.Id n, r) -> Hashtbl.replace assigned n (); note_assign r
    | C.Call (g, xs) -> note_assign g; List.iter note_assign xs
    | C.Bin (_, a, b) | C.Index (a, b) -> note_assign a; note_assign b
    | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> note_assign a
    | C.Cond (a, b, c) -> note_assign a; note_assign b; note_assign c
    | C.Braced (_, xs) -> List.iter note_assign xs
    | C.Id _ | C.Line _ -> () in
  let rec all_assigns (xs : C.stmt list) = List.iter (fun x -> List.iter note_assign (own_exprs x); all_assigns (sub_stmts x)) xs in
  all_assigns body;
  let whole v rest = (* any use after any call, anywhere in the rest *)
    List.exists (stmt_calls) rest && List.exists (stmt_uses v) rest in
  List.iter (fun p -> if (if Hashtbl.mem assigned p then whole p body else live_across p body) then Hashtbl.replace need p ()) params;
  let rec block (xs : C.stmt list) =
    match xs with
    | [] -> ()
    | x :: rest ->
      (match x.st with
       | C.Decl (_, n, _) ->
         if (if Hashtbl.mem assigned n then whole n (x :: rest) else live_across n rest) then Hashtbl.replace need n ()
       | C.ForEach (_, n, _, a) -> if whole n a then Hashtbl.replace need n ()
       | _ -> ());
      List.iter (fun (b : C.stmt list) -> block b) (sub_blocks x);
      block rest
  and sub_blocks (x : C.stmt) = match x.st with
    | C.If (_, a, d) -> [ a; d ]
    | C.While (_, a) | C.For (_, a) | C.ForEach (_, _, _, a) | C.Block a | C.Switch (_, a) -> [ a ]
    | C.TryGuard (a, hs, o, fin) -> a :: List.map (fun (_, _, _, h) -> h) hs @ Option.to_list o @ Option.to_list fin
    | C.WithGuard (_, _, _, a, c, _) -> [ a; c ]
    | C.Check (_, s) -> [ [ s ] ]
    | _ -> [] in
  block body;
  need

(* -- safe points ---------------------------------------------------------------------- *)

(* A safe point (snakehead::shadow::safe_point()): where the collector may take a step while
   compiled code runs, if the allocator asked for one and every frame under way is rooted.
   One after each statement whose own expressions call something (a call that may allocate
   has returned), at every level of the function's blocks; none after a return or a raise,
   which leave. Inserted before the liveness below, which then counts each as a call: a
   reference live across one is kept in a slot. *)
let safe_point_fn = "snakehead::shadow::safe_point"

let safe_point () = C.s (C.ExprS (C.Call (C.Id safe_point_fn, [])))

(* A range or a with's manager the lowering wrote as an expression that makes it (a list
   display, a call): held by C++ alone (the range-for's hidden variable, with_'s parameter)
   while the body runs. Bound to a local of its own first, in a block with the statement, so
   that a slot keeps it. *)
let hoisted = ref 0

let hoist (x : C.stmt) : C.stmt list =
  (* (a value read from where another thread may store another: held by this frame alone) *)
  let rec made (e : C.expr) = calls e || (match e with
      | C.Braced _ -> true
      | C.Bin _ -> true   (* a + b of two lists: a new one *)
      | C.Call (C.Id f, _) -> is_access f
      | C.Lined (_, a) -> made a
      | _ -> false) in
  let fresh () = incr hoisted; Printf.sprintf "%s%d" held_prefix !hoisted in
  let bind e k =
    let v = fresh () in
    [ { x with st = C.Block [ C.s (C.Decl ("auto&&", v, C.Eq e)); k (C.Id v) ] } ] in
  match x.st with
  | C.ForEach (t, n, r, a) when made r -> bind r (fun r -> { x with st = C.ForEach (t, n, r, a) })
  | C.WithGuard (m, t, v, a, c, l) when made m -> bind m (fun m -> { x with st = C.WithGuard (m, t, v, a, c, l) })
  (* a structured binding (auto [a, b] = f(), or of a local: C++ copies it into a hidden
     variable): the value it unpacks, kept whole in a local of its own, the names bound to its
     parts *)
  | C.Decl (_, n, C.Eq e) when n <> "" && n.[0] = '[' ->
    let v = fresh () in
    [ { x with st = C.Decl ("auto", v, C.Eq e) }; { x with st = C.Decl ("auto&", n, C.Eq (C.Id v)) } ]
  | _ -> [ x ]

(* Safe points: outside a loop, after each statement that calls something (they run once per
   call of the function, which also covers recursion with no loop); inside a loop, one at the
   head of each body that calls anything, before its statements, so once per iteration rather
   than once per statement (step 4: a safe point is only where a step may start, so one fewer
   delays a collection and never misses a root, the liveness counting every call) *)
let rec with_safe_points ?(in_loop = false) (xs : C.stmt list) : C.stmt list =
  let body a =
    let a = with_safe_points ~in_loop:true a in
    if List.exists stmt_calls a then safe_point () :: a else a in
  List.concat_map (fun (x : C.stmt) ->
      List.concat_map (fun (x : C.stmt) ->
      let sp = with_safe_points ~in_loop in
      let x = { x with st = (match x.st with
          | C.If (c, a, d) -> C.If (c, sp a, sp d)
          | C.While (c, a) -> C.While (c, body a)
          | C.For (h, a) -> C.For (h, body a)
          | C.ForEach (t, n, r, a) -> C.ForEach (t, n, r, body a)
          | C.Block a -> C.Block (sp a)
          | C.Switch (c, a) -> C.Switch (c, sp a)
          | C.TryGuard (a, hs, o, fin) ->
            C.TryGuard (sp a, List.map (fun (t, v, q, h) -> (t, v, q, sp h)) hs,
                        Option.map sp o, Option.map sp fin)
          | C.WithGuard (m, t, v, a, c, l) -> C.WithGuard (m, t, v, sp a, sp c, l)
          | st -> st) } in
      let leaves = match x.st with C.Return _ | C.Test (C.TRaise _) -> true | _ -> false in
      if (not in_loop) && (not leaves) && List.exists calls (own_exprs x) then [ x; safe_point () ] else [ x ]) (hoist x)) xs
  |> after_tests

(* a safe point after the tests that follow its call (SNK_CHECK, SNK_REQUIRE): an exception the
   call left pending goes first *)
and after_tests = function
  | ({ C.st = C.ExprS (C.Call (C.Id f, [])); _ } as p) :: (({ C.st = C.Test (C.TCheck _ | C.TRequire _ | C.TPass) | C.Check _; _ } as t) :: rest)
    when f = safe_point_fn -> t :: after_tests (p :: rest)
  | x :: rest -> x :: after_tests rest
  | [] -> []

(* [params]: the parameters (and `this`) that are references, by C++ name, with their C++
   types. [allocates]: the function may allocate (or, in a program with threads, may stop:
   Effects.may_stop_func). [enter]: it counts its depth (its
   snakehead::activation is depth_, unless [context] names the runtime context otherwise).
   [always]: names that have a slot whatever the liveness says (a generator's `this`, whose fields
   its body names without it). *)
let frame ?(context = "") ?(always = []) ~allocates ~enter ~(params : (string * string) list) (body : C.stmt list) : C.stmt list =
  let m = Lazy.force mode in
  if m = Off || (m <> All && not allocates) then body
  else begin
    (* Safe points only where the function counts its depth: every call of such a function may
       raise RecursionError, so the lowering makes each its own statement, tested after it, and
       no temporary of the caller's lives only in a C++ expression across it (Lexpr). A function
       of stdlib/ that counts nothing may be called inside an expression, beside such a
       temporary; it has no safe point of its own, and what it calls of the program's code is a
       call that may raise, hoisted in its body as in any other. *)
    let body = if allocates && enter then with_safe_points body else body in
    (* each slot: its index in order of first sight, and its C++ type *)
    let slots : (string, int * string) Hashtbl.t = Hashtbl.create 16 and n = ref 0 in
    let stacks = Hashtbl.create 4 in
    let slot name t =
      let t = if is_held name then "snakehead::shadow::ErasedWide" else slot_type t in
      match Hashtbl.find_opt slots name with
      | Some (k, t') -> if t' <> t then Hashtbl.replace slots name (k, "snakehead::shadow::Erased")
      | None -> Hashtbl.replace slots name (!n, t); incr n in
    List.iter (fun (p, t) -> slot p t) params;
    (* each with's `as` value, in the order of the walks below: its key, or "" for none *)
    let as_keys = Queue.create () in
    (* the declared locals first, so that an assignment finds its slot *)
    let rec decls (xs : C.stmt list) =
      List.iter (fun (x : C.stmt) ->
          match x.st with
          (* a structured binding (auto [a, b] = ...) is left out *)
          | C.Decl (t, name, _) when not (scalar t) && name <> "" && name.[0] <> '[' ->
            slot name t;
            if is_stack t then Hashtbl.replace stacks name ()
          | C.ForEach (t, name, _, a) -> if not (scalar t) && name <> "" && name.[0] <> '[' then slot name t; decls a
          | C.If (_, a, d) -> decls a; decls d
          | C.Check (_, s) -> decls [ s ]
          | C.While (_, a) | C.For (_, a) | C.Block a | C.Switch (_, a) -> decls a
          | C.TryGuard (a, hs, o, fin) ->
            decls a; List.iter (fun (_, _, _, h) -> decls h) hs; Option.iter decls o; Option.iter decls fin
          | C.WithGuard (_, t, v, a, c, _) ->
            (match v with
             | Some _ when not (scalar t) ->
               let k = Printf.sprintf "%s%d" as_prefix (Queue.length as_keys) in
               Queue.add k as_keys; slot k t
             | _ -> Queue.add "" as_keys);
            decls a; decls c
          | _ -> ()) xs in
    decls body;
    let slots, n =
      if m <> Live then (slots, !n)
      else begin
        (* a program with cdata (snakehead.ffi): every local that may hold a reference keeps it
           until its function returns, as CPython's locals do. C memory may hold a pointer into
           memory that a local alone keeps (s.name = name), which no trace sees *)
        let all = Semantic.Ffi.used () <> [] in
        let need = counting_polls (fun () -> needed ~params:(List.map fst params) body) in
        let kept = Hashtbl.create 16 and n' = ref 0 in
        let names = Hashtbl.fold (fun name (k, t) acc -> (k, name, t) :: acc) slots [] |> List.sort compare in
        List.iter (fun (_, name, t) ->
            (* a bound value: what the names bound to its parts read, or the range a loop runs over *)
            if all || Hashtbl.mem need name || Hashtbl.mem stacks name || is_held name || is_as name || List.mem name always then (Hashtbl.replace kept name (!n', t); incr n')) names;
        (kept, !n')
      end in
    let params = List.filter (fun (p, _) -> Hashtbl.mem slots p) params in
    if n = 0 then body
    else begin
      (* the names an except clause's or a with's lambda binds: inside it, not the local *)
      let hidden : (string, unit) Hashtbl.t = Hashtbl.create 4 in
      let slotted name = Hashtbl.mem slots name && not (Hashtbl.mem hidden name) in
      let hiding v f = match v with
        | None -> f ()
        | Some v -> Hashtbl.add hidden v (); let r = f () in Hashtbl.remove hidden v; r in
      let index name = fst (Hashtbl.find slots name) in
      (* the names a structured binding binds to the parts of a held value (auto& [a, b] =
         snk_held_1): an assignment to one changes the held value, which is stored again after
         it, its slot holding a copy *)
      let bound : (string, string) Hashtbl.t = Hashtbl.create 4 in
      let rec bindings (xs : C.stmt list) =
        List.iter (fun (x : C.stmt) ->
            (match x.st with
             | C.Decl (_, n, C.Eq (C.Id v)) when n <> "" && n.[0] = '[' && is_held v ->
               String.sub n 1 (String.length n - 2) |> String.split_on_char ','
               |> List.iter (fun b -> Hashtbl.replace bound (String.trim b) v)
             | _ -> ());
            bindings (sub_stmts x)) xs in
      bindings body;
      let rec ex (e : C.expr) : C.expr =
        match e with
        | C.Bin (op, (C.Id name as l), r) when assigns op && slotted name -> root (index name) (C.Bin (op, l, ex r))
        | C.Id _ | C.Line _ -> e
        | C.Call (g, xs) -> C.Call (ex g, List.map ex xs)
        | C.Bin (op, a, b) -> C.Bin (op, ex a, ex b)
        | C.Un (op, a) -> C.Un (op, ex a)
        | C.Dot (a, f) -> C.Dot (ex a, f)
        | C.Arrow (a, f) -> C.Arrow (ex a, f)
        | C.Index (a, b) -> C.Index (ex a, ex b)
        | C.Cond (a, b, c) -> C.Cond (ex a, ex b, ex c)
        | C.Braced (t, xs) -> C.Braced (t, List.map ex xs)
        | C.Post (op, a) -> C.Post (op, ex a)
        | C.Lined (id, a) -> C.Lined (id, ex a) in
      let store name = C.s (C.ExprS (root (index name) (C.Id name))) in
      (* the locals an expression passes to a call by name, which the callee may write (an
         out parameter: a generator's next into `out`): stored again after it. Also a value
         whose method changes it in place, held in its slot by value: a range() loop's
         snakehead::RangeLoop, whose next() moves its counter (a big integer past the edge) *)
      let in_place v =
        match Hashtbl.find_opt slots v with
        | Some (_, t) -> String.length t >= 20 && String.sub t 0 20 = "snakehead::RangeLoop"
        | None -> false in
      let outs (e : C.expr) =
        let acc = ref [] in
        let add v = if slotted v && not (List.mem v !acc) then acc := v :: !acc in
        let rec go (e : C.expr) = match e with
          | C.Call (C.Id f, xs) when is_root_fn f -> List.iter go xs
          | C.Call (C.Dot (C.Id v, _), xs) when in_place v ->
            add v;
            List.iter (fun (a : C.expr) -> (match a with C.Id v | C.Un ("&", C.Id v) -> add v | _ -> ()); go a) xs
          | C.Call (g, xs) ->
            go g;
            List.iter (fun (a : C.expr) -> (match a with C.Id v | C.Un ("&", C.Id v) -> add v | _ -> ()); go a) xs
          | C.Bin (_, a, b) | C.Index (a, b) -> go a; go b
          | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> go a
          | C.Cond (a, b, c) -> go a; go b; go c
          | C.Braced (_, xs) -> List.iter go xs
          | C.Id _ | C.Line _ -> () in
        go e;
        List.rev !acc in
      (* the locals an expression gives back to the heap by eager freeing (snakehead::drop(old,
         now), integers.md section 7: the old value of a local, held until then by a local of
         its own): their slots are cleared after it, or a collection would trace the freed
         cell *)
      let dropped (e : C.expr) =
        let acc = ref [] in
        let rec go (e : C.expr) = match e with
          | C.Call (C.Id "snakehead::drop", C.Id v :: rest) ->
            if slotted v && not (List.mem v !acc) then acc := v :: !acc; List.iter go rest
          | C.Call (g, xs) -> go g; List.iter go xs
          | C.Bin (_, a, b) | C.Index (a, b) -> go a; go b
          | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> go a
          | C.Cond (a, b, c) -> go a; go b; go c
          | C.Braced (_, xs) -> List.iter go xs
          | C.Id _ | C.Line _ -> () in
        go e;
        List.rev !acc in
      let clear name = C.s (C.ExprS (root (index name) (C.Call (C.Id "snakehead::Int", [])))) in
      let rebound (e : C.expr) =
        let acc = ref [] in
        let rec go (e : C.expr) = match e with
          | C.Bin (op, C.Id b, r) when assigns op ->
            (match Hashtbl.find_opt bound b with
             | Some v when slotted v && not (List.mem v !acc) -> acc := v :: !acc
             | _ -> ());
            go r
          | C.Call (g, xs) -> go g; List.iter go xs
          | C.Bin (_, a, b) | C.Index (a, b) -> go a; go b
          | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> go a
          | C.Cond (a, b, c) -> go a; go b; go c
          | C.Braced (_, xs) -> List.iter go xs
          | C.Id _ | C.Line _ -> () in
        go e;
        List.rev !acc in
      let restore es =
        let gone = List.concat_map dropped es |> List.sort_uniq compare in
        (List.concat_map outs es @ List.concat_map rebound es |> List.sort_uniq compare
         |> List.filter (fun v -> not (List.mem v gone)) |> List.map store)
        @ List.map clear gone in
      let pointer t = let t = String.trim t in String.length t > 0 && t.[String.length t - 1] = '*' in
      let rec blk (xs : C.stmt list) = List.concat_map st xs
      and one (x : C.stmt) = match st x with [ y ] -> y | ys -> { x with st = C.Block ys }
      and st (x : C.stmt) : C.stmt list =
        let init = function C.NoInit -> C.NoInit | C.Eq e -> C.Eq (ex e) | C.Brace es -> C.Brace (List.map ex es) in
        match x.st with
        | C.Decl (t, name, i) ->
          let d = { x with st = C.Decl (t, name, init i) } in
          (* an object's storage is a slot from its declaration, made or not *)
          (* a local declared with no initialiser is default-constructed (a new list), except a
             raw pointer, which holds nothing yet: its slot stays null *)
          let after = List.filter (fun v -> v <> name) (List.concat_map outs (init_exprs i)) |> List.map store in
          if slotted name && (i <> C.NoInit || is_stack t || not (pointer t)) then d :: store name :: after else d :: after
        | C.ExprS e -> { x with st = C.ExprS (ex e) } :: restore [ e ]
        | C.Return e -> [ { x with st = C.Return (Option.map ex e) } ]
        | C.If (c, a, d) -> let r = restore [ c ] in [ { x with st = C.If (ex c, r @ blk a, r @ blk d) } ]
        | C.Check (c, s) -> { x with st = C.Check (ex c, one s) } :: restore [ c ]
        | C.Test (C.TRequire (ok, l)) -> { x with st = C.Test (C.TRequire (ex ok, l)) } :: restore [ ok ]
        | C.While (c, a) -> let r = restore [ c ] in { x with st = C.While (ex c, r @ blk a) } :: r
        (* what its condition and step write (the variable a RangeLoop's next() gives, the
           loop itself): stored first in the body, before its safe points *)
        | C.For (h, a) -> [ { x with st = C.For (h, restore [ h.fcond; h.fstep ] @ blk a) } ]
        | C.ForEach (t, name, r, a) ->
          let a = blk a in
          [ { x with st = C.ForEach (t, name, ex r, if slotted name then store name :: a else a) } ]
        | C.Block a -> [ { x with st = C.Block (blk a) } ]
        | C.Switch (c, a) -> [ { x with st = C.Switch (ex c, blk a) } ]
        | C.TryGuard (a, hs, o, fin) ->
          [ { x with st = C.TryGuard (blk a, List.map (fun (t, v, q, h) -> (t, v, q, hiding v (fun () -> blk h))) hs, Option.map blk o, Option.map blk fin) } ]
        | C.WithGuard (mg, t, v, a, c, l) ->
          (* the `as` value, stored first in the body *)
          let k = Queue.pop as_keys in
          let first = match v with
            | Some v when k <> "" && Hashtbl.mem slots k -> [ C.s (C.ExprS (root (index k) (C.Id v))) ]
            | _ -> [] in
          [ { x with st = C.WithGuard (ex mg, t, v, hiding v (fun () -> first @ blk a), blk c, l) } ]
        | _ -> [ x ] in
      let body = blk body in
      let types = Hashtbl.fold (fun _ (k, t) acc -> (k, t) :: acc) slots [] |> List.sort compare |> List.map snd in
      let decl =
        C.s (C.ExprS (C.Call (C.Id "SNK_ROOTS", C.Id (if context <> "" then context else if enter then "depth_.context()" else "snakehead::ctx()") :: List.map (fun t -> C.Id t) types))) in
      let head = decl :: List.map (fun (p, _) -> store p) params in
      if m <> Live then head @ body
      else begin
        (* "live": the frame is pushed where it is first needed, at the outermost level: before
           the first statement that stores into it, or, with a parameter to keep, before the
           first that calls anything. A path that returns before (a leaf) pushes none. *)
        let rec has_root (e : C.expr) = match e with
          | C.Call (C.Id f, _) when is_root_fn f -> true
          | C.Call (g, xs) -> has_root g || List.exists has_root xs
          | C.Bin (_, a, b) | C.Index (a, b) -> has_root a || has_root b
          | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> has_root a
          | C.Cond (a, b, c) -> has_root a || has_root b || has_root c
          | C.Braced (_, xs) -> List.exists has_root xs
          | C.Id _ | C.Line _ -> false in
        let rec stmt_has (x : C.stmt) = List.exists has_root (own_exprs x) || List.exists stmt_has (sub_stmts x) in
        let point (x : C.stmt) = stmt_has x || (params <> [] && stmt_calls x) in
        let rec place = function
          | [] -> head
          | x :: rest when point x -> head @ (x :: rest)
          | x :: rest -> x :: place rest in
        counting_polls (fun () -> place body)
      end
    end
  end
