(* SPDX-License-Identifier: MIT *)
(* Effects (Effects): which functions are on a cycle of calls, and how much of the stack one takes: which count their
   depth, and which ask for an interrupt. *)

open Hir

(* Functions and methods on a cycle of the call graph, by Hir.func_key and Hir.meth_key. *)
let recursive : (string, unit) Hashtbl.t = Hashtbl.create 8

(* B6: the facts a function's lowering reads are recorded here (Facts), off unless a
   lowering that is being timed or cached turns recording on. [fact_names] renders an exception
   class list as the record's value; the global tables below are recorded by their digest. *)
let fact_names cs = String.concat "," (List.sort compare (List.map exc_type_name cs))
let fact_digest s = Digest.to_hex (Digest.string s)
let fact_bool b = if b then "1" else "0"

(* The record's identity of a function is position-independent, like the digest of its C++
   (B6 part 1): its module and C++ name, not Hir.func_key's line and column. Two closures
   that share a name in one module share a record (a superset, which only makes a key more
   conservative); a method's meth_key is already stable. *)
let fact_func_key (f : func) = "f:" ^ f.fmod ^ ":" ^ Context.func_cname f

let is_recursive_func (f : func) =
  let r = Hashtbl.mem recursive (func_key f) in
  Facts.note "recursive" (fact_func_key f) (fun () -> fact_bool r); r

let is_recursive_meth (m : meth) =
  let r = Hashtbl.mem recursive (meth_key m) in
  Facts.note "recursive" (meth_key m) (fun () -> fact_bool r); r

(* The bytes a value of a type takes in a frame: a word for a number or a reference, the whole of a
   value struct, a tuple or a union. [largest_value]: the program's largest value struct
   (raises_and_fails), which a type parameter may stand for. *)
let largest_value = ref 0

let rec value_bytes = function
  | TClass c when c.value -> List.fold_left (fun n (f : field) -> n + value_bytes f.fty) 0 (generic_of c).fields
  | TTuple ts -> List.fold_left (fun n t -> n + value_bytes t) 0 ts
  | TUnion ts -> List.fold_left (fun n t -> max n (value_bytes t)) 0 ts + 8
  | TOptional t | TLiteral (t, _) -> value_bytes t
  | TVar _ -> max 64 !largest_value
  | TAny | TFunc _ | TTupleOf _ -> 32
  | _ -> 8

(* What a body's frame takes at most in a build without optimisation, which keeps the values of
   each operation and, as the runtime's small functions are inlined into it, their locals: up to 620
   bytes for one (`xs[i] += k`, `k ** k`; clang 18, GCC a third; docs/design/recursion-limit.md) and
   the copies of a large value. A function that calls nothing leaves the native stack's test to its
   caller, so its frame must be small beside what that test keeps free (256 KiB: SPEC.md 4.3). *)
let small_frame = 64 * 1024
let operation_bytes = 640
(* A frame that may be larger than what is kept free: its function tests the stack with room for it before
   it has it, and its body is a function of its own (Decls_setup.with_frame, SNK_LARGE_FRAME) *)
let large_frame = 256 * 1024
(* One whose count is no more than this is small in an optimised build (an eighth of it: frame_room, errors.hpp), which
   tests nothing and keeps the function whole (SNK_LARGE_FRAME_DEV) *)
let large_frame_dev = 1536 * 1024
(* (counted no further than where the body's kind is known, unless [whole]) *)
let frame_bytes ?(whole = true) (params : param list) (body : stmt list) =
  let n = ref (List.fold_left (fun n (p : param) -> n + value_bytes p.pty) 0 params) in
  let take b = if whole || !n <= small_frame then n := !n + b in
  let rec e (x : expr) =
    (match x.e with
     | Int _ | BigInt _ | Float _ | Bool _ | Str _ | Bytes _ | None_ | Local _ | Self | EnumMember _ | Const _ -> take (value_bytes x.ty)
     | _ -> take (operation_bytes + 3 * value_bytes x.ty));
    List.iter e (children x) in
  let rec st (s : stmt) =
    (match s.s with
     | Assign (v, _) -> take (value_bytes v.vty)
     | AugLocal (v, _, _) -> take (operation_bytes + value_bytes v.vty)
     | SetField _ | AugField _ | SetIndex _ | AugIndex _ -> take operation_bytes
     | _ -> ());
    List.iter e (stmt_exprs s);
    List.iter (List.iter st) (sub_blocks s) in
  List.iter st body;
  !n

(* Whether a body begins no activation, its own aside: it runs nothing but operations on numbers,
   strings and the fields, elements and lengths of what it holds, each of which the runtime does
   without calling the program or a host. Such a function counts no depth, as library
   code does not (SPEC.md 4.3), so a call of it raises no RecursionError. A list of what is known to call nothing, so a new
   kind of expression or statement is not among them until it is added. No loop: it has a
   safe point, which a function that counts nothing has not (polls). [known]: whether a function called is one that counts
   nothing itself (find_leaves). *)
let begins_nothing ~known (b : stmt list) =
  let rec plain = function   (* its comparison, truth and arithmetic call nothing *)
    | TInt | TFloat | TBool | TStr | TBytes | TNone | TEnum _ | TFixed _ -> true
    | TLiteral (t, _) -> plain t
    | _ -> false in
  (* (== of two such objects asks which they are) *)
  let rec by_identity = function
    | TOptional t -> by_identity t
    | TNone -> true
    | TClass c -> 
      let rec generates (c : cls) = c.dataclass || List.exists generates c.subclasses in
      let rec above (c : cls) = c :: (match c.base with Some b -> above b | None -> []) in
      List.for_all (fun (c : cls) -> c.ckind = CKPlain && not c.value && c.chost = None && not c.cbuiltin && not c.dataclass) (above c)
      && not (generates c) && List.for_all (fun n -> Runtime_calls.runtime_dunder (generic_of c) n = []) [ "__eq__"; "__ne__" ]
    | _ -> false in
  let sequence = function TList _ | TArray _ | TTuple _ | TTupleOf _ | TStr | TBytes -> true | _ -> false in
  let sized = function TDict _ | TSet _ | TFrozenSet _ | TByteArray -> true | t -> sequence t in
  (* (a host class's attribute may be a function's, and a Protocol's is read through its adapter) *)
  let own (c : cls) = c.chost = None && (match (generic_of c).ckind with CKPlain | CKNamedTuple -> true | _ -> false) in
  (* an object made of its arguments alone: no __init__ or __post_init__ of the program's, and no
     default_factory of a field outside __init__ (one in it is an argument) *)
  let generated_ctor (c : cls) =
    ctor_meth c = None
    && (match init_source c with
        | `Gen d -> List.for_all (fun (f : field) -> f.fopts.finit || f.fopts.ffactory = None) (generic_of d).dfields
        | _ -> true) in
  let all = List.for_all in
  let rec e (x : expr) = match x.e with
    | Int _ | BigInt _ | Float _ | Bool _ | Str _ | Bytes _ | None_ | Local _ | Self | EnumMember _ -> true
    | Const { kruntime = None; kty; _ } -> plain kty
    | Field (o, c, _) -> own c && e o
    | Arith (_, a, b) -> plain a.ty && plain b.ty && e a && e b
    | Neg a | ToFloat a | Widen a -> plain a.ty && e a
    | Not a | IsNone (a, _) | NotNone (a, _) | UnionGet (a, _) | IsInstance (a, _) | InstanceOf (a, _) -> e a
    | ToUnion (_, a) -> e a
    | Truth a -> (plain a.ty || sized a.ty) && e a
    | Compare (_, a, b) when plain a.ty && plain b.ty -> e a && e b
    | Compare ((Eq | NotEq), a, b) -> by_identity a.ty && by_identity b.ty && e a && e b
    | Chain (xs, _) -> all (fun (a : expr) -> plain a.ty && e a) xs
    | And xs | Or xs | TupleLit xs -> all e xs
    | IfExp (c, a, b) -> e c && e a && e b
    | Index (a, i) -> sequence a.ty && e a && e i
    | Call (Ctor (c, _), xs, _) -> own c && generated_ctor c && all e xs
    | Call (callee, xs, _) when known callee -> all e xs
    | Call (Builtin { bk = Len; _ }, [ a ], _) -> sized a.ty && e a
    | Call (Builtin { bk = Abs; _ }, [ a ], _) -> plain a.ty && e a
    | Call (Builtin { bk = Append; _ }, xs, _) -> all e xs
    | Call (Builtin { bk = AnyGet t; _ }, [ a ], _) -> plain t && e a
    | Call (Builtin { bk = Runtime; info = { bcall = CFunc "snakehead::abs_int"; _ } }, [ a ], _) -> e a   (* (abs() of an int) *)
    | Call (Builtin { bk = Runtime; info = { bcall = CFunc ("snakehead::same_object" | "snakehead::dyn::own_list"); _ } }, xs, _) -> all e xs
    | _ -> false in
  let list_place (a : expr) i = (match a.ty with TList _ | TArray _ -> true | _ -> false) && e a && e i in
  (* (a built-in exception of no arguments, or of numbers and strings) *)
  let raised (x : expr) = match x.e with
    | Call (Builtin { bk = Runtime; info = { bcall = CFunc f; _ } }, xs, _) ->
      (* (each is boxed as an Any, one of the exception's args) *)
      let unboxed (a : expr) = match a.e with Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> y | _ -> a in
      String.starts_with ~prefix:"snakehead::exception_with<" f && all (fun (a : expr) -> let a = unboxed a in plain a.ty && e a) xs
    | _ -> false in
  let rec st (s : stmt) = match s.s with
    | Assign (_, a) | Unpack (_, a) | ExprStmt a -> e a
    | Raise (Some x, _) -> raised x
    | SetField (o, c, _, a) -> own c && e o && e a
    | AugField (o, c, f, _, a) -> own c && plain f.fty && plain a.ty && e o && e a
    | SetIndex (a, i, v) -> list_place a i && e v
    | AugIndex (a, i, _, v) -> (match a.ty with TList t | TArray t -> plain t | _ -> false) && plain v.ty && list_place a i && e v
    | AugLocal (v, _, a) -> plain v.vty && plain a.ty && e a
    | If (c, a, b) -> e c && all st a && all st b
    | Return a -> Option.fold ~none:true ~some:e a
    | Pass | SuperInit -> true
    | _ -> false in
  b <> [] && all st b   (* (none: a method the compiler writes, a default __str__, which runs __repr__) *)

(* The functions and methods that begin no activation, by Hir.func_key and Hir.meth_key: found once,
   before the raise sets (find_leaves), so that what the callers test and what the entry does agree
   whatever a later pass makes of the body. *)
let leaves : (string, unit) Hashtbl.t = Hashtbl.create 64
(* Those that a loop of the runtime may call each round (found with them, below), by the same keys *)
let passed_on : (string, unit) Hashtbl.t = Hashtbl.create 64
(* Whether every call of f is one that the program writes, by its name *)
let called_by_name (f : func) = f.extern = None && f.generator = None && not (Hashtbl.mem passed_on (func_key f))

(* The functions that others were put into (Opt.Inline), and whether each began no activation as it was written: it counts
   its depth, or not, as before, so that a RecursionError comes where it did. Lifetime: one program (Passes.analyse). *)
let leaf_as_written : (string, bool) Hashtbl.t = Hashtbl.create 16

(* Every override of [m], and theirs: what a call of [m] may dispatch to. *)
let rec all_overrides (m : meth) = List.concat_map (fun o -> o :: all_overrides o) m.moverrides

let find_leaves (p : program) =
  Hashtbl.reset leaves;
  largest_value := List.fold_left (fun n c -> if c.value then max n (value_bytes (TClass c)) else n) 0 (program_classes p);
  (* the copies of a constrained generic share its key: a leaf where each of them is one *)
  let bodies = Hashtbl.create 256 and every = Hashtbl.create 256 in   (* (every: the generators' too) *)
  let of_func (f : func) = (f.fsig.params, f.body) and of_meth (m : meth) = (m.msig.params, m.mbody) in
  List.iter (fun (f : func) ->
      let all = of_func f :: List.map (fun (_, g) -> of_func g) f.mono in
      Hashtbl.replace every (func_key f) all;
      if f.extern = None && f.generator = None then Hashtbl.replace bodies (func_key f) all) (program_funcs p);
  List.iter (fun (m : meth) ->
      let all = of_meth m :: List.map (fun (_, g) -> of_meth g) m.mmono in
      Hashtbl.replace every (meth_key m) all;
      if m.mhost = None && not (is_default_text m) then Hashtbl.replace bodies (meth_key m) all) (program_meths p);
  (* the room of each: its own frame and those of all that it calls. None: it counts, or is being asked about (a recursion counts) *)
  let rooms = Hashtbl.create 256 in
  let called = function
    | Func f -> [ func_key f ]
    (* (a virtual one: whichever of them it comes to) *)
    | Method m when List.for_all (fun (m : meth) -> m.mhost = None) (m :: all_overrides m) -> List.map meth_key (m :: all_overrides m)
    | _ -> [] in
  (* what a loop of the runtime may call each round (sorted()'s key, a comparison): it counts where it calls a function, since only
     a caller that counts has a safe point after a call that allocates, and that loop has none of its own *)
  Hashtbl.reset passed_on;
  let given = passed_on and got = Hashtbl.create 64 in
  let value (x : expr) = match x.e with
    | Closure f | FuncRef f | GenericRef (f, _) -> Hashtbl.replace given (func_key f) ()
    | BoundMethod (_, m) -> Hashtbl.replace given (meth_key m) ()
    | Call (Builtin { bk = Dyn n; _ }, _, _) when String.starts_with ~prefix:"getattr:" n -> Hashtbl.replace got (String.sub n 8 (String.length n - 8)) ()
    | _ -> () in
  Hashtbl.iter (fun _ all ->
      List.iter (fun ((ps : param list), b) ->
          List.iter (fun (p : param) -> Option.iter (iter_expr value) p.pdefault) ps;
          List.iter (iter_stmt (fun s -> List.iter (iter_expr value) (stmt_exprs s))) b) all) every;
  List.iter (fun (m : meth) ->
      if Hashtbl.mem got m.mname || List.mem m.mname [ "__eq__"; "__ne__"; "__lt__"; "__le__"; "__gt__"; "__ge__"; "__hash__" ] then
        Hashtbl.replace given (meth_key m) ()) (program_meths p);
  let rec room key = match Hashtbl.find_opt rooms key with
    | Some r -> r
    | None ->
      Hashtbl.replace rooms key None;
      let r = match Hashtbl.find_opt bodies key with
        | None -> None
        | Some all ->
          List.fold_left (fun most (ps, b) ->
              let below = ref 0 in
              let known callee = not (Hashtbl.mem given key) && match List.map room (called callee) with
                | [] -> false
                | rooms when List.mem None rooms -> false
                | rooms -> below := !below + List.fold_left (fun n r -> max n (Option.get r)) 0 rooms; true in
              match most with
              | Some n when begins_nothing ~known b ->
                let own = frame_bytes ~whole:false ps b + !below in
                if own <= small_frame then Some (max n own) else None
              | _ -> None) (Some 0) all in
      Hashtbl.replace rooms key r;
      r in
  Hashtbl.iter (fun key _ -> if room key <> None then Hashtbl.replace leaves key ()) bodies;
  Hashtbl.iter (fun key leaf -> if leaf then Hashtbl.replace leaves key () else Hashtbl.remove leaves key) leaf_as_written

(* Whether a function or method counts its depth (SPEC.md 4.3, C1 part 4): every
   activation of the program's code does, the module's top and each generator's resumption
   included (SNK_ENTER, and snakehead::resume() in a generator's next()), and so every call of
   one can raise RecursionError. Library code counts nothing (a module of stdlib/, the host's
   functions and methods, what the compiler makes, such as $start), but for a function of
   stdlib/ on a cycle of calls, which counts as before rather than run out of native stack; nor
   does one that begins no activation that counts (leaves): no recursion passes through it. *)
let counts_func (f : func) =
  let r =
    f.extern = None
    && (List.memq f (Hashtbl.find_all Context.mod_inits f.fmod) || not (Names.is_made f.name))
    && ((not (Stdmods.is_std_module f.fmod)) || is_recursive_func f)
    && not (Hashtbl.mem leaves (func_key f)) in
  Facts.note "counts" (fact_func_key f) (fun () -> fact_bool r); r

let counts_meth (m : meth) =
  let r = m.mhost = None && ((not (Stdmods.is_std_module m.mcls.cmod)) || is_recursive_meth m)
    && not (Hashtbl.mem leaves (meth_key m)) in
  Facts.note "counts" (meth_key m) (fun () -> fact_bool r); r

(* The loops that poll for an interrupt (SPEC.md 4.6, C8): every loop of a function or
   method that counts its depth (its back edge is a safe point, as the entry of such a function
   is), its comprehensions' included, by Hir statement id. Library code that counts nothing
   polls nowhere. Such a loop may raise KeyboardInterrupt, in a shipping build too: the
   analyses do not depend on it (4.6); a shipping build only compiles the polls away. Filled
   before the raise sets (mark_polling_loops); the lowering reads it (polls). *)
let polling_loops : (int, unit) Hashtbl.t = Hashtbl.create 64

let polls (s : stmt) =
  let r = Hashtbl.mem polling_loops s.id in
  Facts.note "polls" (string_of_int s.id) (fun () -> fact_bool r); r

(* The steps of a block of a strip-mined range loop (snakehead::poll_block_steps, interrupt.hpp):
   a loop over a range polls once per block (lstmt.ml, lfor_range). A leaf range loop of
   constant bounds with at most this many steps polls nowhere: its body runs no loop and calls
   none of the program's functions, so its whole run is at most this many bodies of bounded
   time. *)
let short_range_steps = 4096L

(* Whether a body runs no loop (a comprehension's included) and calls none of the program's
   functions or methods, nor a function value (a built-in that calls back into the program, a
   key=, runs code whose own loops poll; it is not counted). *)
let leaf_body (b : stmt list) =
  not (List.exists (exists_stmt (fun (s : stmt) ->
      match s.s with
      | While _ | ForRange _ | ForList _ | ForIter _ -> true
      | _ -> List.exists (exists_expr (fun (x : expr) ->
          match x.e with
          | Call ((Func _ | Generic _ | Method _ | GenericMethod _ | Super _ | Ctor _), _, _) | CallValue _ -> true
          | Comp _ -> true
          | _ -> false)) (stmt_exprs s))) b)

let short_range start stop step =
  match (Types.const_value start, Types.const_value stop) with
  | Some a, Some z ->
    let span = if Int64.compare step 0L > 0 then Int64.sub z a else Int64.sub a z in
    let k = Int64.abs step in
    Int64.compare span 0L <= 0 || Int64.compare (Int64.div (Int64.add span (Int64.sub k 1L)) k) short_range_steps <= 0
  | _ -> false

let mark_polling_loops (body : stmt list) =
  List.iter (iter_stmt (fun (s : stmt) ->
      match s.s with
      | ForRange (_, start, stop, step, b) when short_range start stop step && leaf_body b -> ()
      | While _ | ForRange _ | ForList _ | ForIter _ -> Hashtbl.replace polling_loops s.id ()
      | _ -> ())) body

(* Whether the entry of a function or method is a safe point (4.6): one that counts its depth and
   is on a cycle of calls (is_recursive_*: direct, through a function value, a method's dispatch
   or the host's re-entry). Code that runs without end loops or recurses; a loop polls at its back
   edge, so only a recursion needs its entry polled: a chain of calls without a cycle ends or
   reaches a loop (where the interrupt arrives is a listed difference, 8.1 item 7). Such an entry
   may raise KeyboardInterrupt beside RecursionError. *)
let polls_at_entry_func (f : func) =
  let r = counts_func f && is_recursive_func f in
  Facts.note "polls-at-entry" (fact_func_key f) (fun () -> fact_bool r); r

let polls_at_entry_meth (m : meth) =
  let r = counts_meth m && is_recursive_meth m in
  Facts.note "polls-at-entry" (meth_key m) (fun () -> fact_bool r); r

(* Two errors of texts, each a class of its own below CPython's, by which a claim tells them from others of
   that class: what print() raises for a str that stdout does not take, a lone surrogate, and the ValueError of
   an int past 4300 digits, for which check_noraise_texts looks. [written] is a raise set without them. *)
let below name = let c = Exceptions.find name in { c with base = Some c }
let unwritten = below "UnicodeEncodeError"
let too_long = below "ValueError"
let unordered = below "TypeError"   (* (a set among the values of a log call: check_noraise_texts looks for neither) *)
let written rs =
  List.fold_left (fun rs mark ->
      let own = Option.get mark.base in
      if List.memq own rs then List.filter (fun c -> c != mark) rs else List.map (fun c -> if c == mark then own else c) rs)
    rs [ unwritten; too_long; unordered ]
