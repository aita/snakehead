(* SPDX-License-Identifier: MIT *)
(* The shadow stack (SPEC.md 10, Snakehead 0.2; runtime/include/snakehead/gc/shadow.hpp): the
   frames of typed slots in which compiled functions keep the references they hold across a
   call, so that the collector traces them as roots while compiled code runs. Off unless the
   compiler's environment sets SNAKEHEAD_SHADOW_STACK, until Snakehead 0.2 turns it on:

   - "live" (also "ctx", its name while it was measured): a frame in each function that may
     allocate (Semantic.Effects: the function's unsafe site, as @noalloc reads it), with a
     slot for each local that holds a reference and may be used after a call made while it
     holds its value (Live below), and for each object in the function's frame; no frame
     without a slot; the frame pushed at the first statement of the body that needs it;
   - "alloc": as "live", but a slot for every local of a type that is not a number, and the
     frame pushed at the function's start (measured: docs/memory.md);
   - "all": as "alloc", in every function, allocating or not (measured).

   A slot has the local's C++ type, or snakehead::shadow::Erased where the lowering did not
   spell it (auto). The local is stored into its slot where it is declared or assigned. The
   frame's head is in the thread's runtime context, reached through the function's
   snakehead::activation where it counts its depth (SNK_ROOTS). *)

module C = Cppgen.Cpp

type mode = Off | Alloc | Live | All

let mode =
  lazy (match Sys.getenv_opt "SNAKEHEAD_SHADOW_STACK" with
      | Some "alloc" -> Alloc
      | Some ("live" | "ctx") -> Live
      | Some "all" -> All
      | _ -> Off)

let enabled () = Lazy.force mode <> Off

let frame_name = "snk_roots_"

(* the C++ types of locals that never hold a reference *)
let scalar t =
  let t = String.trim t in
  let t = if String.length t > 6 && String.sub t 0 6 = "const " then String.sub t 6 (String.length t - 6) else t in
  List.mem t [ "snakehead::Int"; "double"; "float"; "bool"; "int"; "char"; "std::size_t"; "std::int8_t"; "std::int16_t";
               "std::int32_t"; "std::int64_t"; "std::uint8_t"; "std::uint16_t"; "std::uint32_t"; "std::uint64_t";
               "const snakehead::Descriptor*"; "snakehead::Traceback*"; "const bool"; "const snakehead::Int";
               "const double"; "static bool" ]
  || (String.length t > 6 && String.sub t 0 6 = "static")
  || (String.length t > 9 && String.sub t 0 9 = "constexpr")


let root_fn = "snakehead::shadow::root<"
let is_root_fn s = String.length s > String.length root_fn && String.sub s 0 (String.length root_fn) = root_fn
let root k x = C.Call (C.Id (Printf.sprintf "%s%d>" root_fn k), [ C.Id frame_name; x ])

(* An object in its function's frame (snakehead::stack<T>, SPEC.md 5.1): its storage is a slot
   from its declaration on, whatever the liveness of the locals that point to it. *)
let is_stack t =
  let t = String.trim t and p = "snakehead::stack<" in
  String.length t > String.length p && String.sub t 0 (String.length p) = p

(* The slot's C++ type for a local declared as [t]: [t] itself (the frame drops cv and
   references), or Erased where the compiler did not spell it. *)
let slot_type t =
  let t = String.trim t in
  let words = String.split_on_char ' ' t |> List.filter (fun w -> w <> "" && w <> "const") in
  match words with
  | [ ("auto" | "auto&" | "auto&&") ] | [ "auto"; ("&" | "&&") ] -> "snakehead::shadow::Erased"
  | _ -> t

(* -- liveness ("live") ---------------------------------------------------------------- *)

(* Whether an expression calls anything: any call may allocate, as far as this goes (a
   collection runs only at an allocation). A name with a parenthesis in it is code the
   lowering wrote as text (a lambda), counted as a call. *)
let rec calls (e : C.expr) =
  match e with
  | C.Id s -> String.contains s '('
  | C.Line _ -> false
  | C.Call (C.Id f, _) when is_root_fn f -> false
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

let rec stmt_calls (x : C.stmt) = List.exists calls (own_exprs x) || List.exists stmt_calls (sub_stmts x)
let rec stmt_uses v (x : C.stmt) = List.exists (uses v) (own_exprs x) || List.exists (stmt_uses v) (sub_stmts x)

(* A statement that uses [v] once, as an argument of its only call: the callee keeps its
   parameter itself, so [v] need not be kept across that call. *)
let passed_only v (x : C.stmt) =
  sub_stmts x = []
  && (let rec ncalls (e : C.expr) = match e with
      | C.Call (C.Id f, xs) when is_root_fn f -> List.fold_left (fun n e -> n + ncalls e) 0 xs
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

(* [params]: the parameters (and `this`) that are references, by C++ name, with their C++
   types. [allocates]: the function may allocate. [enter]: it counts its depth (its
   snakehead::activation is depth_). *)
let frame ~allocates ~enter ~(params : (string * string) list) (body : C.stmt list) : C.stmt list =
  let m = Lazy.force mode in
  if m = Off || (m <> All && not allocates) then body
  else begin
    (* each slot: its index in order of first sight, and its C++ type *)
    let slots : (string, int * string) Hashtbl.t = Hashtbl.create 16 and n = ref 0 in
    let stacks = Hashtbl.create 4 in
    let slot name t =
      let t = slot_type t in
      match Hashtbl.find_opt slots name with
      | Some (k, t') -> if t' <> t then Hashtbl.replace slots name (k, "snakehead::shadow::Erased")
      | None -> Hashtbl.replace slots name (!n, t); incr n in
    List.iter (fun (p, t) -> slot p t) params;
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
          | C.WithGuard (_, _, _, a, c, _) -> decls a; decls c
          | _ -> ()) xs in
    decls body;
    let slots, n =
      if m <> Live then (slots, !n)
      else begin
        let need = needed ~params:(List.map fst params) body in
        let kept = Hashtbl.create 16 and n' = ref 0 in
        let names = Hashtbl.fold (fun name (k, t) acc -> (k, name, t) :: acc) slots [] |> List.sort compare in
        List.iter (fun (_, name, t) ->
            if Hashtbl.mem need name || Hashtbl.mem stacks name then (Hashtbl.replace kept name (!n', t); incr n')) names;
        (kept, !n')
      end in
    let params = List.filter (fun (p, _) -> Hashtbl.mem slots p) params in
    if n = 0 then body
    else begin
      let index name = fst (Hashtbl.find slots name) in
      let rec ex (e : C.expr) : C.expr =
        match e with
        | C.Bin ("=", (C.Id name as l), r) when Hashtbl.mem slots name -> root (index name) (C.Bin ("=", l, ex r))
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
      let rec blk (xs : C.stmt list) = List.concat_map st xs
      and one (x : C.stmt) = match st x with [ y ] -> y | ys -> { x with st = C.Block ys }
      and st (x : C.stmt) : C.stmt list =
        let init = function C.NoInit -> C.NoInit | C.Eq e -> C.Eq (ex e) | C.Brace es -> C.Brace (List.map ex es) in
        match x.st with
        | C.Decl (t, name, i) ->
          let d = { x with st = C.Decl (t, name, init i) } in
          (* an object's storage is a slot from its declaration, made or not *)
          if Hashtbl.mem slots name && (i <> C.NoInit || is_stack t) then [ d; store name ] else [ d ]
        | C.ExprS e -> [ { x with st = C.ExprS (ex e) } ]
        | C.Return e -> [ { x with st = C.Return (Option.map ex e) } ]
        | C.If (c, a, d) -> [ { x with st = C.If (ex c, blk a, blk d) } ]
        | C.Check (c, s) -> [ { x with st = C.Check (ex c, one s) } ]
        | C.Test (C.TRequire (ok, l)) -> [ { x with st = C.Test (C.TRequire (ex ok, l)) } ]
        | C.While (c, a) -> [ { x with st = C.While (ex c, blk a) } ]
        | C.For (h, a) -> [ { x with st = C.For (h, blk a) } ]
        | C.ForEach (t, name, r, a) ->
          let a = blk a in
          [ { x with st = C.ForEach (t, name, ex r, if Hashtbl.mem slots name then store name :: a else a) } ]
        | C.Block a -> [ { x with st = C.Block (blk a) } ]
        | C.Switch (c, a) -> [ { x with st = C.Switch (ex c, blk a) } ]
        | C.TryGuard (a, hs, o, fin) ->
          [ { x with st = C.TryGuard (blk a, List.map (fun (t, v, q, h) -> (t, v, q, blk h)) hs, Option.map blk o, Option.map blk fin) } ]
        | C.WithGuard (mg, t, v, a, c, l) -> [ { x with st = C.WithGuard (ex mg, t, v, blk a, blk c, l) } ]
        | _ -> [ x ] in
      let body = blk body in
      let types = Hashtbl.fold (fun _ (k, t) acc -> (k, t) :: acc) slots [] |> List.sort compare |> List.map snd in
      let decl =
        C.s (C.ExprS (C.Call (C.Id "SNK_ROOTS", C.Id (if enter then "depth_.context()" else "snakehead::ctx()") :: List.map (fun t -> C.Id t) types))) in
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
        place body
      end
    end
  end
