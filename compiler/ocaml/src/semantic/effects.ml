(* SPDX-License-Identifier: MIT *)
(* Effects (specification 4.1, 4.2, 7.2, 7.3, 7.4): which exceptions a function may raise, by
   class (those of its raise statements and those of the runtime's operations it performs: an
   IndexError of xs[i], a KeyError of d[k], ...), and whether it may allocate, as fixed points
   over the call graph. The raise set decides where the error lowering checks after a call and
   after a guard; the claims @noalloc and @noraise (SPEC.md 4.5) are checked against both. The
   fail flag (an operation's
   error: one of the raise set's classes, or an int's overflow, which no except clause catches
   until C9) is kept for the lowering's evaluation order and lines. *)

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
   it has it, and its body is a function of its own (Decls.with_frame, SNK_LARGE_FRAME) *)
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

let rec every_override (m : meth) = List.concat_map (fun o -> o :: every_override o) m.moverrides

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
    | Method m when List.for_all (fun (m : meth) -> m.mhost = None) (m :: every_override m) -> List.map meth_key (m :: every_override m)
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

(* The classes the claims and the effects report leave out (4.5): those of the depth count and
   the safe points, RecursionError (4.3) and KeyboardInterrupt (4.6), and the texts'. *)
let counted_raises = [ Exceptions.recursion_error; Exceptions.keyboard_interrupt; unwritten; too_long; unordered ]

(* The functions and methods on a cycle of script-to-script calls the compiler sees: the cycles
   above without those through the host. A host function that re-enters script code does call
   back into it (emit -> on_bounce -> update is a real cycle), but that edge is left out here:
   a cycle through it is not reported, an accepted false negative (SPEC.md 8.1 item 3), which
   is what the cpython-may-diff warning of a recursive function reads; the depth counting reads
   [recursive], which counts the host's re-entry. *)
let script_recursive : (string, unit) Hashtbl.t = Hashtbl.create 8
let is_script_recursive_func (f : func) = Hashtbl.mem script_recursive (func_key f)
let is_script_recursive_meth (m : meth) = Hashtbl.mem script_recursive (meth_key m)

(* [a], and what [b] has beside it, in the order of each. The analysis joins sets of a hundred classes some ten million times in a large
   program: a class that is in [a] has the number of this call as its mark. Most calls go on from what the last one gave, whose classes have
   theirs already. *)
let joining = ref (-1)
let joined : cls list ref = ref []   (* (the classes whose mark is [joining]) *)
let union a b =
  if a == b then a
  else match b with
    | [] -> a
    | [ c ] when !joined != a && List.memq c a -> a
    | _ ->
      if a == [] || !joined != a || !joining <> !last_mark then begin
        joining := new_mark ();
        List.iter (fun c -> c.mark <- !joining) a
      end;
      let now = !joining in
      let rec more found = function
        | [] -> found
        | c :: rest -> if c.mark = now then more found rest else (c.mark <- now; more (c :: found) rest) in
      match more [] b with
      | [] -> joined := a; a
      | found -> let all = a @ List.rev found in joined := all; all

(* Answers about a class that do not change within a computation ([keeping], raises_and_fails), which asks them of every
   expression at each round: by the class and a name. *)
let kept_answers : (string * string, cls * bool) Hashtbl.t list ref = ref []
let keep_answer table (c : cls) name f =
  match !kept_answers with
  | [] -> f ()
  | tables ->
    let t = List.nth tables table in
    let k = (c.cname, name) in
    match List.find_opt (fun (d, _) -> d == c) (Hashtbl.find_all t k) with
    | Some (_, r) -> r
    | None -> let r = f () in Hashtbl.add t k (c, r); r
let forget_kept = ref (fun () -> ())   (* (kept_dunders, below) *)
let keeping_answers f =
  let before = !kept_answers in
  kept_answers := [ Hashtbl.create 256; Hashtbl.create 256 ];
  !forget_kept ();
  Fun.protect ~finally:(fun () -> kept_answers := before; !forget_kept ()) f

(* What the runtime runs of the program's code: classes_in, runtime_dunder, default_runs *)
include Runtime_calls

(* The methods a dataclass generates (Hir.cls.deq, dhash, drepr: eq_, hash and repr_ in the C++),
   which have no HIR body: each a node of the recursion test (Callgraph.S, numbered below 0) whose
   callees are what it runs on the fields (item 1), and which counts its depth when it is on
   a cycle (a dataclass nested through its own fields: CPython raises RecursionError). [name]:
   "__eq__", "__hash__" or "__repr__" (which the default __str__ and __format__ run). *)
let generated_dunder_name name =
  match name with "__str__" | "__format__" -> "__repr__" | n -> n

let generator_of (c : cls) name =
  Types.generated_by (fun g -> match name with "__eq__" -> g.deq | "__hash__" -> g.dhash | "__repr__" -> g.drepr | _ -> false) name c

let generates (c : cls) name = generator_of c name <> None

let generated_key (c : cls) name = let g = Option.value (generator_of c name) ~default:(generic_of c) in String.concat "" [ "g:"; g.cmod; ":"; g.cname; "."; name ]

let generated_nodes : (string, int) Hashtbl.t = Hashtbl.create 8
let generated_of : (int, cls * string) Hashtbl.t = Hashtbl.create 8

let generated_node (c : cls) name =
  let name = generated_dunder_name name in
  if not (generates c name) then []
  else begin
    let k = generated_key c name in
    match Hashtbl.find_opt generated_nodes k with
    | Some n -> [ Callgraph.S n ]
    | None ->
      let n = -1 - Hashtbl.length generated_nodes in
      Hashtbl.replace generated_nodes k n;
      Hashtbl.replace generated_of n (Option.get (generator_of c name), name);
      [ Callgraph.S n ]
  end

(* Whether the generated [name] of [c] is on a cycle (it counts its depth: Lower.Decls). *)
let is_recursive_generated (c : cls) name =
  keep_answer 0 c name @@ fun () ->
  let k = generated_key c name in
  let r = Hashtbl.mem recursive k in
  Facts.note "generated-recursive" k (fun () -> fact_bool r); r

(* What the runtime runs for [name] on an object of [c], for the recursion test: the method
   (runtime_dunder), or the one the dataclass generates, its own or a subclass's (the object may
   be of a dataclass derived from [c], whose generated method overrides). *)
let runtime_runs (c : cls) name =
  let rec generated (c : cls) = generated_node c name @ List.concat_map generated (generic_of c).subclasses in
  runtime_dunder c name @ generated c

(* The classes of the keys and elements a value of type [t] hashes when it is compared: a dict's
   keys, a set's elements (== of two dicts looks each key up in the other). *)
let rec hashed_in (t : ty) =
  match t with
  | TDict (k, v) | TDictView (_, k, v) -> classes_in k @ hashed_in v
  | TSet x | TFrozenSet x -> classes_in x
  | TList x | TTupleOf x | TOptional x | TMaybe x -> hashed_in x
  | TTuple xs | TUnion xs -> List.concat_map hashed_in xs
  | _ -> []

(* What super().__init__(...) runs of [m]: the __init__ a dataclass generates (Hir.is_dinit)
   has no body, and runs its __post_init__. *)
let base_init_runs (m : meth) = if is_dinit m then find_method m.mcls "__post_init__" else Some m

(* What resuming a generator or coroutine known only by its type may raise: what any
   generator of the program raises (their union, kept by the fixed point of [run]). *)
let any_generator_raises : cls list ref = ref []

(* The exception classes the program's hosts declare in their stubs (a host class deriving from
   BaseException): what a host may give a waiter besides what the waited task raised. *)
let host_exceptions () =
  List.filter (fun (c : cls) -> c.chost <> None && subclass c Exceptions.base_exc) (List.rev !all_classes)

(* What a host function or a host class's method may raise (SPEC.md 5.2 B4, H1): any
   class, which the effects count as Exception and the classes under BaseException the hosts
   declare (a scheduler's cancellation); a method its stub claims @noraise (B5) raises nothing
   of its own. *)
let host_raised () = Exceptions.exc :: List.filter (fun c -> not (subclass c Exceptions.exc)) (host_exceptions ())

(* Whether a host's parameter of type [t] takes an int as a std::int64_t: one past 64 bits is an
   OverflowError of the call (snakehead::host_int). *)
let rec converts_int (t : ty) =
  match t with
  | TInt -> true
  | TOptional t | TList t | TTupleOf t -> converts_int t
  | TUnion ts -> List.exists converts_int ts
  | _ -> false

(* A call of a claimed method may raise that OverflowError, which is the call's and not the method's.
   (A virtual one's arguments pass as they are; an item's index is tested against the length.) *)
let claimed_raises_overflow (m : meth) =
  !Syntax.Int_mode.bigint && m.mnoraise <> None && not m.mvirtual
  && (match m.mhost with Some h -> not (Hashtbl.mem host_unchecked h.cpp) | None -> false)
  && List.exists (fun (p : param) -> converts_int p.pty) m.msig.params

(* While the raise sets are found that error is a class of its own below OverflowError, by which the
   check of a @noraise claim knows it: the sets count it wherever the argument's form does not show
   that it fits, and the check asks the function's ranges too (converted_site). claims_and_rules ends that. *)
let converted = { Exceptions.overflow with base = Some Exceptions.overflow }
let converting = ref false
let settled rs =
  if List.memq Exceptions.overflow rs then List.filter (fun c -> c != converted) rs
  else List.map (fun c -> if c == converted then Exceptions.overflow else c) rs

(* What a virtual call raises, by the method or an override, is asked at each such call, of hundreds of overrides: kept for as long as no function's or
   method's set is another ([raises_set] counts the times one was set). Lifetime: by the method itself *)
let raises_set = ref 0
let virtual_raises : (Callgraph.key, meth * meth list * int * cls list) Hashtbl.t = Hashtbl.create 32

let host_own_raises (m : meth) =
  if m.mnoraise = None then union m.mraises (host_raised ())
  else if claimed_raises_overflow m then union m.mraises [ (if !converting then converted else Exceptions.overflow) ]
  else m.mraises
let own_raises (m : meth) = if m.mhost <> None then host_own_raises m else m.mraises

(* What a job's result() may raise: what any function the program submits as a job raises
   (their union, kept by the fixed point of [run] with the generators' set). *)
let job_raises : cls list ref = ref []

(* PEP 479: a StopIteration leaving a generator's or coroutine's body is a RuntimeError where it
   leaves (snakehead::suspending), so its resumption raises that instead. *)
let pep479 (r : cls list) =
  if List.exists (fun c -> subclass c Exceptions.stop_iteration) r then
    union (List.filter (fun c -> not (subclass c Exceptions.stop_iteration)) r) [ Exceptions.runtime_error ]
  else r

(* What the runtime raises for a resumption of any generator: ValueError for one that is running,
   and in a program with threads RuntimeError for one another thread made (SPEC.md 5.3). *)
let resumption_errors () =
  if !Syntax.Threads.on then [ Exceptions.value_error; Exceptions.runtime_error ] else [ Exceptions.value_error ]

(* What resuming the generator (or coroutine) an expression gives may raise: one known only by
   its type may be running already (ValueError, "generator already executing"). *)
let resumed_raises (g : expr) =
  match g.e with
  | Call ((Func ({ generator = Some _; _ } as f) | Generic (({ generator = Some _; _ } as f), _)), _, _) ->
    Facts.note "resumed-raises" (fact_func_key f) (fun () -> fact_names f.raises);
    f.raises
  | _ ->
    Facts.note "generator-raises" "-" (fun () -> fact_digest (fact_names !any_generator_raises));
    union !any_generator_raises (resumption_errors ())

(* What a call of a function value may raise flows through its type: each function type the
   program makes values of (closures, functions, bound methods) with the user exceptions those
   values may raise, a fixed point with the rest. A call of a value of type t may raise what
   any value of t may: the type is all the call knows of the value. Type parameters match any
   type (a generic function calls whatever it is passed). *)
let fn_raises : (ty * cls list) list ref = ref []

(* Whether the program loads modules while it runs (importlib.import_module): a function value may then be a module's,
   and an operation on an Any may run a module's code, which raises whatever it likes (docs/design/vm-in-programs.md, 3).
   Set by Front. Lifetime: one program. *)
let loads = ref false
(* Whether objects of classes that this compilation does not see come here: of the modules it loads, or, in one of those, of the program *)
let is_loaded : (unit -> bool) ref = ref (fun () -> false)   (* (Front.loaded) *)
let meets_others () = !loads || !is_loaded ()

(* The whole-program raise tables a lowering reads through a value's type or a generator's
   resumption: recorded as one digest each, since a record re-derived later reads the same
   tables (B6). *)
let note_raise_tables () =
  Facts.note "fn-raises" "-" (fun () ->
      fact_digest (String.concat "\n"
                     (List.sort compare (List.map (fun (t, cs) -> ty_name t ^ "=" ^ fact_names cs) !fn_raises))));
  Facts.note "generator-raises" "-" (fun () -> fact_digest (fact_names !any_generator_raises));
  Facts.note "job-raises" "-" (fun () -> fact_digest (fact_names !job_raises))

(* (asked of every call of a function value, again at each round, and a large program makes values of a thousand function types:
   what it found is kept by the type while [fn_raises] is the same list) *)
let kept_value_raises : (cls list Types.by_function * (int, ty * cls list) Hashtbl.t) ref = ref (Types.by_function !fn_raises, Hashtbl.create 1)
let value_raises (t : ty) =
  note_raise_tables ();
  if (fst !kept_value_raises).all != !fn_raises then kept_value_raises := (Types.by_function !fn_raises, Hashtbl.create 64);
  let kept = snd !kept_value_raises and key = Types.shape 3 t in
  let found = match List.find_opt (fun (u, _) -> u == t || equal_ty u t) (Hashtbl.find_all kept key) with
    | Some (_, r) -> r
    | None ->
      let r = List.fold_left union [] (Types.matching (fst !kept_value_raises) t) in
      Hashtbl.add kept key (t, r); r in
  (* (one that dynamic code gave may be any callable, and what it gives back has to be of the type) *)
  let given = Hashtbl.length Types.dynamic_mods > 0 in
  let r = if !loads || !Stdmods.library_alone || given then union [ Exceptions.base_exc ] found else found in
  if !Facts.enabled then Facts.note "value-raises" (ty_name t) (fun () -> fact_names r);
  r

(* The classes the runtime's own functions raise, by their C++ name (Hir.builtin_info.bcall), as
   CPython's do (C1 part 2). Int arithmetic raises none: it wraps (SPEC.md 3.3).
   What runs the program's code (a key function, __eq__) raises what that code does
   (runtime_calls_raises). *)
let rec runtime_raises (call : bcpp) =
  match call with
  | CMethod ("append" | "extend" | "insert" | "pop" | "remove" | "clear" | "erase" | "erase_slice" | "set_slice" as n) when Ffi.in_use () ->
    (* (a bytearray's while ffi.from_buffer lends it) *)
    Exceptions.find "BufferError" :: runtime_raises (CFunc n)
  | _ -> runtime_raises_ call

and runtime_raises_ (call : bcpp) =
  let open Exceptions in
  let name = match call with CFunc n -> n | CMethod n -> n | CForm -> "" in
  let prefix p = String.length name >= String.length p && String.sub name 0 (String.length p) = p in
  let suffix x = String.length name >= String.length x && String.sub name (String.length name - String.length x) (String.length x) = x in
  let unicode_decode = find "UnicodeDecodeError" and unicode_encode = find "UnicodeEncodeError" in
  match name with
  | "snakehead::parse_int" | "snakehead::parse_float" | "snakehead::chr" | "snakehead::pow_mod"
  | "snakehead::str_maketrans" | "snakehead::str_translate" | "snakehead::bytes_maketrans" | "translate" | "index" | "py_index" | "snakehead::py_index"
  | "snakehead::py_remove" | "split" | "slice" | "set_slice" | "erase_slice" | "append" | "insert"
  | "snakehead::list_min" | "snakehead::list_max" | "snakehead::list_min_by" | "snakehead::list_max_by"
  | "snakehead::list_min_less" | "snakehead::list_max_less"
  | "snakehead::min_by" | "snakehead::max_by" | "rsplit" | "partition" | "rpartition" | "rindex" -> [ value_error ]
  | "snakehead::threading::lock_acquire" | "snakehead::threading::thread_join" | "snakehead::collect_for" | "snakehead::heap::collect" | "snakehead::heap::freeze" -> [ keyboard_interrupt ]
  | "snakehead::threading::lock_release" | "snakehead::threading::thread_start" -> [ runtime_error ]
  | "snakehead::sys::setrecursionlimit" -> [ value_error; overflow; recursion_error ]
  | "snakehead::int_to_bytes" -> [ value_error; overflow; find "MemoryError" ]
  | "snakehead::int_from_bytes" -> [ value_error ]
  | "snakehead::time::sleep" -> [ value_error; overflow ]   (* a negative time; one past the clock's range *)
  | "ljust" | "rjust" | "center" -> [ type_error ]
  | "find" | "count" -> [ value_error; type_error ]
  | "snakehead::truediv_u64_int" | "snakehead::truediv_wide" -> [ zero_division ]
  | "snakehead::to_int" | "snakehead::round_float" | "snakehead::floor_bits" | "snakehead::ceil_bits" | "snakehead::trunc_bits" | "snakehead::round_bits" ->
    [ value_error; overflow ]
  | "snakehead::round_float_digits" -> [ overflow ]
  | "expandtabs" -> [ overflow ]   (* a tabsize past a C int *)
  | "snakehead::percent_chr" -> [ overflow ]
  | "snakehead::ord" | "snakehead::overload_not_none" | "snakehead::dyn::own_list" -> [ type_error ]
  | "snakehead::divmod_float" | "snakehead::divmod_int" -> [ zero_division ]
  | "snakehead::tuple_index" -> [ index_error ]
  | "snakehead::len_result" -> [ value_error; overflow ]   (* a negative __len__, one past 64 bits *)
  | "snakehead::exception_notes" -> [ attribute_error ]   (* no add_note() yet *)
  | "snakehead::exception_code" -> [ type_error ]   (* a code int | str | None cannot hold *)
  | "snakehead::delitem_u64" -> [ key_error ]
  | "snakehead::key_check" | "snakehead::del_key" | "snakehead::literal_item" -> [ key_error ]
  | "snakehead::int_text" -> []   (* (past 4300 digits it leaves at once: int_text_site) *)
  | "snakehead::free_var" -> [ name_error ]   (* a closure's read of a local not assigned yet *)
  | "pop" | "pop_or_none" | "erase" -> [ index_error; key_error ]
  | "remove" -> [ value_error; key_error ]
  | "clear" -> []
  | "popitem" -> [ key_error ]
  | "contains" | "extend" -> [ value_error; type_error ]
  | "snakehead::list_fsum" -> []
  | "snakehead::sorted" | "sort" -> []
  | "snakehead::sorted_by" | "sort_by" | "snakehead::sorted_less" | "sort_less" -> [ value_error ]   (* list modified during sort *)
  | "snakehead::py_contains" | "snakehead::py_count" -> []
  | _ when prefix "snakehead::overload_member" -> [ type_error ]
  | _ when prefix "snakehead::format_" -> [ value_error ]   (* a format spec it cannot apply *)
  | _ when prefix "snakehead::math::" -> [ value_error; overflow ]
  (* an array's (Array_check): an index, a value its typecode cannot hold or that is not there, bytes
     or an array of another item; a change of length while ffi.from_buffer lends it *)
  | _ when prefix "snakehead::array_" ->
    [ index_error; overflow; value_error; type_error; find "MemoryError" ] @ if Ffi.in_use () then [ find "BufferError" ] else []
  (* a library opened while the program runs (ffi.dlopen): ffi.error is an Exception of cffi's own *)
  | _ when prefix "snakehead::ffi::dlopen" -> [ find "OSError"; type_error; unicode_encode; find "MemoryError" ]
  | "snakehead::ffi::dlclose" -> [ exc ]
  | _ when prefix "snakehead::ffi::library_function" -> [ exc; find "MemoryError" ]
  (* cdata (Cdata_check): an index, a null pointer, an initializer *)
  | _ when prefix "snakehead::ffi::" -> [ index_error; runtime_error; overflow; type_error; value_error; find "MemoryError" ]
  (* a codec named when the program runs: the codec's error, an unknown name or error
     handler (LookupError), a NUL in either (ValueError) *)
  | "decode_named" -> [ unicode_decode; unicode_encode; find "LookupError"; value_error ]
  | "snakehead::encode_named" -> [ unicode_encode; find "LookupError"; value_error ]
  | _ when prefix "decode_" -> [ unicode_decode ]
  | _ when prefix "snakehead::encode_" -> [ unicode_encode ]
  (* bytes(n): a negative count; SPEC.md 4.3's memory rule (CPython's OverflowError for a bytes, a
     MemoryError above 2**60 bytes) *)
  | "snakehead::bytes::of_count" -> [ value_error; find "MemoryError"; overflow ]
  | _ when suffix "::of_count" -> [ value_error; find "MemoryError" ]
  | _ when suffix "::of_ints" || suffix "::fromhex" -> [ value_error ]
  | _ when suffix "_u64" -> [ value_error; key_error ]
  | _ -> [ exc ]

(* Whether the text of a value of type [t] may hold one of a type that [found] says. *)
let in_text found (t : ty) =
  let seen = ref [] in
  let rec go ?(printed = false) = function   (* (printed: itself, where its __str__ goes first) *)
    | t when found t -> true
    | TList x | TTupleOf x | TOptional x | TSet x | TFrozenSet x -> go x
    | TDict (k, v) | TDictView (_, k, v) -> go k || go v
    | TTuple xs | TUnion xs -> List.exists go xs
    | TClass c when not (List.memq (generic_of c) !seen) -> (
      seen := generic_of c :: !seen;
      (match generator_of c "__repr__" with
       | Some g when not (printed && match find_method c "__str__" with Some m -> not (is_default_text m) | None -> false) ->
         List.exists (fun (f : field) -> f.fopts.frepr && go (Types.member_ty c f.fty)) g.dfields
       | _ -> false)
      || List.exists (fun k -> go ~printed (TClass k)) (generic_of c).subclasses)
    | _ -> false in
  go ~printed:true t

(* Whether it may hold an int past 4300 digits, whose text is CPython's ValueError. *)
let int_in_text = in_text (function TInt | TVar _ -> true | _ -> false)

(* The text of an exception shows its args, which may hold such an int, or one another too deep (RecursionError);
   check_noraise_texts does not look at it. *)
let args_text = [ too_long; Exceptions.recursion_error ]
let exception_in_text = in_text (function TClass c -> subclass c Exceptions.base_exc | _ -> false)
let is_exception_text = function
  | CFunc ("snakehead::exception_str" | "snakehead::exception_repr" | "snakehead::exception_str_or_none" | "snakehead::exception_repr_or_none") -> true
  | _ -> false

(* Whether the method [name] a dataclass generates, [c]'s or a subclass's, reads a field that may be unset
   (Lower.Decls.require_set: AttributeError) *)
let rec generated_reads_unset (c : cls) name =
  keep_answer 1 c name @@ fun () ->
  (match generator_of c name with
   | Some g -> List.exists (fun (f : field) -> (if name = "__repr__" then f.fopts.frepr else f.fopts.fcompare) && checked_field c f.fname <> None) g.dfields
   | None -> false)
  || List.exists (fun s -> generated_reads_unset s name) (generic_of c).subclasses

(* What the __repr__ a dataclass generates raises, [c]'s or a subclass's, behind the default __str__ or
   __format__ of [c]: a field not set, the text of a long int, the depth of a recursive one *)
let generated_text_raises (c : cls) =
  (if generated_reads_unset c "__repr__" then [ Exceptions.attribute_error ] else [])
  @ (if List.exists (fun k -> generates k "__repr__" && is_recursive_generated k "__repr__") (classes_in (TClass c)) then [ Exceptions.recursion_error ] else [])
  @ (if !Syntax.Int_mode.bigint && int_in_text (TClass c) then [ too_long ] else [])
  @ (if exception_in_text (TClass c) then args_text else [])

(* The __repr__ methods it runs of the objects that the fields it shows may hold *)
let generated_text_runs (c : cls) : meth list =
  let seen = ref [] and found = ref [] in
  let rec shown (k : cls) =
    let k = generic_of k in
    if not (List.memq k !seen) then begin
      seen := k :: !seen;
      Option.iter (fun (g : cls) ->
          List.iter (fun (f : field) -> if f.fopts.frepr then List.iter held (classes_in (Types.member_ty k f.fty))) g.dfields) (generator_of k "__repr__");
      List.iter shown k.subclasses
    end
  and held k =
    List.iter (function Callgraph.V m -> if not (List.memq m !found) then found := !found @ [ m ] | _ -> ()) (runtime_dunder k "__repr__");
    shown k in
  shown c;
  !found

(* What a built-in's own error raises (its facts' bfails): CPython's class (runtime_raises for
   the runtime's functions); Exception, which only `except Exception` (or BaseException, or a
   bare except) is taken to catch, for one not listed. A generator's operations, jobs and the
   calls of function values raise what the code they run raises (callee_raises, value_raises). *)
let rec builtin_raises (b : builtin) =
  if not b.info.bfails then []
  else
    let open Exceptions in
    match b.bk with
    | AssertFail -> [ assertion_error ]
    | EnumOf _ -> [ value_error ]
    | EnumNamed _ -> [ key_error ]
    | StoreFixed _ -> [ overflow ]
    | GenOp _ | JobOp _ -> []
    | JobSubmit -> [ runtime_error ]   (* a submit after shutdown() *)
    | ExecutorNew -> [ value_error ]   (* max_workers <= 0 *)
    | ParseInt | ParseIntBase | ParseFloat | Chr | PowMod -> [ value_error ]
    | FloatToInt | Round -> [ value_error; overflow ]
    | RoundDigits TFloat -> [ overflow ]
    | Ord -> [ type_error ]
    | DivMod _ -> [ zero_division ]
    | DelItem -> [ index_error; key_error ]
    | Hash _ | FrozenSetOf -> []
    | AnyGet _ -> [ type_error; attribute_error ]
    (* dynamic code (docs/design/microcontroller.md, 9.8): an operation may run any method of
       the program and raise what CPython's operations raise; a conversion, a TypeError *)
    | Dyn "builtin:unbound" -> []
    | Dyn _ ->
      let own = List.filter (fun (c : cls) -> c.chost = None && not c.cbuiltin && subclass c base_exc) (List.rev !all_classes) in
      union [ type_error; attribute_error; value_error; index_error; key_error; zero_division; overflow; stop_iteration;
              runtime_error; recursion_error; assertion_error; name_error; not_implemented ] (if !loads || !Stdmods.library_alone then base_exc :: own else own)
    | DynTo _ -> [ type_error ]
    | Narrow _ -> [ type_error ]
    (* SPEC.md 4.3 rows 14 to 23 *)
    | Reflect (("setattr" | "set"), _) -> [ attribute_error; type_error; overflow ]   (* FrozenInstanceError is an AttributeError *)
    | Reflect (("getattr" | "getattr_or" | "get" | "get_optional"), _) -> [ attribute_error; type_error; overflow ]
    | Reflect ("vars", _) -> [ type_error; overflow ]   (* row 22; a u64 field above 2**63 - 1 *)
    | Reflect _ -> [ attribute_error; type_error ]
    | _ -> runtime_raises b.info.bcall

and callee_raises_raw c = match c with
  | Method m when m.moverrides <> [] ->
    let k = Callgraph.key_of (Callgraph.V m) in
    (match Hashtbl.find_opt virtual_raises k with
     | Some (m', those, at, r) when m' == m && those == m.moverrides && at = !raises_set -> r
     | _ -> let at = !raises_set in let r = callee_raises_of c in Hashtbl.replace virtual_raises k (m, m.moverrides, at, r); r)
  | _ -> callee_raises_of c
and callee_raises_of = function
  | Func { generator = Some _; _ } | Generic ({ generator = Some _; _ }, _) -> []   (* making it runs nothing *)
  | Func { extern = Some _; _ } | Generic ({ extern = Some _; _ }, _) -> host_raised ()   (* what the host raised *)
  | Func f | Generic (f, _) -> f.raises
  | Method m ->
    let own = own_raises m in
    let own = List.fold_left (fun acc o -> union acc (callee_raises_raw (Method o))) own m.moverrides in
    let own = if is_default_text m then
        List.fold_left (fun acc h -> if h == m then acc else union acc (callee_raises_raw (Method h))) 
          (List.fold_left (fun acc f -> union acc (callee_raises_raw (Func f))) (union own (generated_text_raises m.mcls)) (enum_texts ~repr:true (TClass m.mcls))) (generated_text_runs m.mcls)
      else own in
    (* a default __format__ or __str__: what it runs, with that method's overrides *)
    List.fold_left (fun acc n -> match n with Callgraph.V r when r != m -> union acc (callee_raises_raw (Method r)) | _ -> acc) own (default_runs m)
  | GenericMethod (m, _) | Super m -> own_raises m   (* never virtual *)
  | Ctor (c, _) -> ( match ctor_meth c with Some m -> own_raises m | None -> [])   (* (a host class's too) *)
  (* each may find the generator running (ValueError) *)
  | Builtin { bk = GenOp "send"; _ } ->   (* a value sent to a just-started generator *)
    union !any_generator_raises (union [ Exceptions.stop_iteration; Exceptions.type_error ] (resumption_errors ()))
  | Builtin { bk = GenOp ("next" | "throw"); _ } -> union !any_generator_raises (union [ Exceptions.stop_iteration ] (resumption_errors ()))
  | Builtin { bk = GenOp "close"; _ } -> union !any_generator_raises [ Exceptions.runtime_error; Exceptions.value_error ]   (* GeneratorExit ignored *)
  | Builtin { bk = GenOp _; _ } -> union !any_generator_raises (resumption_errors ())
  | Builtin { bk = JobOp "result"; _ } -> union !job_raises [ Exceptions.runtime_error ]   (* a job a fatal error stopped *)
  | Builtin b -> builtin_raises b

(* The objects whose text the runtime makes (snakehead::str_text, behind a union or a `T | None`
   printed, passed to str() or formatted): it calls their str_() itself, where no check follows
   for a user exception, and it knows no __format__. The class, whether it was formatted, and
   where, in which module. *)
let runtime_text : (cls * bool * Syntax.Ast.loc * string) list ref = ref []

let note_runtime_text (c : cls) ~formatted loc =
  let c = generic_of c in
  if not (List.exists (fun (k, f, l, _) -> k == c && f = formatted && l = loc) !runtime_text) then
    runtime_text := (c, formatted, loc, !cur_mod) :: !runtime_text

(* What a callee may raise or fail, recorded for the lowering that read it (B6): the key
   is the callee's entity, the value its fact. The raw forms above are the computation; these
   wrappers are what the rest of the compiler calls. *)
let callee_key (c : callee) =
  match c with
  | Func f | Generic (f, _) -> fact_func_key f
  | Method m | GenericMethod (m, _) | Super m -> meth_key m
  | Ctor (k, _) -> "c:" ^ k.cmod ^ "." ^ k.cname
  | Builtin _ -> "-"

let callee_raises c =
  let r = callee_raises_raw c in
  (match c with Builtin _ -> note_raise_tables () | _ -> Facts.note "raises" (callee_key c) (fun () -> fact_names r));
  r

let callee_fails_raw = function
  | Builtin b -> b.info.bfails
  | Func f | Generic (f, _) -> f.fails || f.extern <> None
  | Method m -> m.mfails || List.exists (fun o -> o.mfails) m.moverrides
  | GenericMethod (m, _) | Super m -> m.mfails
  | Ctor (c, _) -> ( match ctor_meth c with Some m -> m.mfails | None -> false)

let callee_fails c = let r = callee_fails_raw c in Facts.note "fails" (callee_key c) (fun () -> fact_bool r); r

(* A call of a built-in that cannot raise with these arguments: str.expandtabs(n) of a constant n
   within a C int. *)
(* Whether the ints of a host call's argument fit 64 bits, by its form, or by [known] of an int in it *)
let rec fits_host ?(known = fun (_ : expr) -> false) (x : expr) =
  let fits = fits_host ~known in
  (not (converts_int x.ty))
  || (match x.e with
      | Int _ | Call (Builtin { bk = Len | Ord; _ }, _, _) -> true
      | Local v when v.raw -> true
      | Const { kvalue; _ } when fits kvalue -> true
      | Neg { e = Int n; _ } when n <> Int64.min_int -> true
      | Widen { ty = TFixed k; _ } when k <> U64 -> true
      | ToUnion (_, x) -> fits x
      | Pack items -> List.for_all (fun (x, spread) -> (not spread) && fits x) items
      | ListLit xs -> List.for_all fits xs
      | _ -> x.ty = TInt && known x)

(* The host's method claimed @noraise that a call is of, where it converts an int, and the arguments of
   its parameters *)
let claimed_host (c : callee) (xs : expr list) =
  let of_ (m : meth) xs = if claimed_raises_overflow m then Some (m, xs) else None in
  match (c, xs) with
  | (Method m | Super m), _ :: xs when m.mhost <> None -> of_ m xs
  | Ctor (k, _), xs -> (match ctor_meth k with Some ({ mhost = Some _; _ } as m) -> of_ m xs | _ -> None)
  | _ -> None

let call_cannot_raise (c : callee) (xs : expr list) =
  match (c, xs) with
  | _ when (match claimed_host c xs with Some (m, xs) -> m.mraises = [] && List.for_all (fun x -> fits_host x) xs | None -> false) -> true
  | Builtin { info = { bcall = CMethod "expandtabs"; _ }; _ }, [ _; n ] -> (
    match Types.const_value n with
    | Some v -> Int64.compare v 2147483647L <= 0 && Int64.compare v (-2147483648L) >= 0
    | None -> false)
  (* xs.pop() of a list proven not to be empty *)
  | Builtin { info = { bcall = CMethod "pop"; _ }; _ }, [ l ] -> Relations.nonempty l
  (* the library compiled apart (Library_apart) uses cffi's buffers whatever its user does, which keep a bytearray's size and no list's: a
     list's append would have a test in every program (runtime_raises) *)
  | Builtin { info = { bcall = CMethod ("append" | "insert" | "clear" as n); _ }; _ }, { ty = TList _; _ } :: _ when !Stdmods.library_alone ->
    Hashtbl.length Types.dynamic_mods = 0 && runtime_raises_ (CMethod n) = []
  | _ -> false

(* A divisor known not to be zero (a constant). *)
let rec nonzero (e : expr) =
  match e.e with
  | Float (f, _) -> f <> 0.0
  | Int n -> n <> 0L
  | Const { kvalue; _ } -> nonzero kvalue
  | BigInt n -> Syntax.Bigint.sign n <> 0
  (* 2**64, which is 0 where an int has 64 bits *)
  | (Neg _ | Arith _) when Types.int_folded e ->
    if !Syntax.Int_mode.bigint then (match Types.const_big e with Some n -> Syntax.Bigint.sign n <> 0 | None -> false)
    else (match Types.const_value e with Some n -> n <> 0L | None -> false)
  | Neg x | ToFloat x | Widen x -> nonzero x
  | _ -> false

(* A constant 2, as an exponent: what the square is for *)
let rec two (e : expr) =
  match e.e with
  | Float (f, _) -> f = 2.0
  | Int n -> n = 2L
  | Const { kvalue; _ } -> two kvalue
  | ToFloat x | Widen x -> two x
  | _ -> false

(* A divisor that is not zero: a constant, or a value relations prove (docs/design/relations.md) *)
let nonzero (e : expr) = nonzero e || Relations.nonzero e

(* A shift's count that is not negative, likewise *)
let count_ok (n : expr) =
  (match Types.const_value n with Some c -> Int64.compare c 0L >= 0 | None -> false) || Relations.nonnegative n

(* xs[i], by its container operand: an index proven to be inside raises nothing *)
let index_ok (l : expr) = match Relations.index l with Relations.Inside | Safe -> true | Kept _ -> false
(* The ranges of the function being looked at (I2), computed once for its body: what its int
   expressions may be, for the raises and the allocations below. *)
let cur_ranges : Ranges.result Lazy.t option ref = ref None

module Bodies = Hashtbl.Make (struct
    type t = stmt list
    let equal = ( == )
    let hash = Hashtbl.hash
  end)

let ranges_cache : Ranges.result Lazy.t Bodies.t = Bodies.create 64

(* each module's source, by its C++ module name, for the reasons' quotes *)
let mod_texts : (string, loc -> string) Hashtbl.t = Hashtbl.create 8

(* What Field_ranges knows over the whole program, once it does: the ranges of fields, of parameters, of results *)
type whole = { field : cls -> field -> Ranges.range option; given : var -> Ranges.range option; result : callee -> Ranges.range option }
let whole : whole option ref = ref None

let with_ranges (params : param list) (body : stmt list) k =
  if not !Syntax.Int_mode.bigint then k ()
  else begin
    let r =
      match Bodies.find_opt ranges_cache body with
      | Some r -> r
      | None ->
        let text = Option.value (Hashtbl.find_opt mod_texts !cur_mod) ~default:(fun _ -> "the expression") in
        let params = List.map (fun (p : param) -> p.pvar) params in
        let r = lazy (match !whole with
            | None -> Ranges.analyse ~text ~params body
            | Some w -> Ranges.analyse ~text ~fields:w.field ~given:w.given ~result:w.result ~params body) in
        Bodies.replace ranges_cache body r;
        r
    in
    let saved = !cur_ranges in
    cur_ranges := Some r;
    Fun.protect ~finally:(fun () -> cur_ranges := saved) k
  end

(* Whether x <= y wherever the body [with_ranges] was given evaluates them, by their ranges *)
let always_le (x : expr) (y : expr) =
  match !cur_ranges with
  | None -> false
  | Some r ->
    let of_ (e : expr) = Ranges.of_expr (Lazy.force r) e in
    Ranges.bcmp (of_ x).hi (of_ y).lo <= 0

let is_int_result (t : ty) = match t with TInt | TLiteral (TInt, _) -> true | _ -> false

(* At most how many bits an int expression's value has, where its form alone says so (a constant,
   a length, a range counter, a fixed width, a remainder by a constant, sums and products of
   those); None for any other, which may be of any size. *)
let rec int_bits (e : expr) =
  let both a b f = match (int_bits a, int_bits b) with Some x, Some y -> Some (f x y) | _ -> None in
  match e.e with
  | Int _ | Bool _ -> Some 64
  | Const { kvalue; _ } -> int_bits kvalue
  | Local v when v.raw -> Some 64
  | Widen _ -> Some 64
  | Call (Builtin { bk = Len | Ord; _ }, _, _) -> Some 64
  | Call (Builtin { bk = Runtime; info = { bcall = CFunc "snakehead::Int"; _ } }, [ { ty = TBool; _ } ], _) -> Some 1
  | Neg x -> int_bits x
  | Arith ((Syntax.Ast.Add | Sub), a, b) -> both a b (fun x y -> max x y + 1)
  | Arith (Syntax.Ast.Mult, a, b) -> both a b ( + )
  | Arith (Syntax.Ast.FloorDiv, a, _) -> Option.map (fun x -> x + 1) (int_bits a)
  | Arith (Syntax.Ast.Mod, _, b) -> int_bits b
  | Arith (Syntax.Ast.BitAnd, a, b) ->
    let mask x = match Types.const_value x with Some c when Int64.compare c 0L >= 0 -> true | _ -> false in
    if mask a || mask b then Some 64 else both a b (fun x y -> max x y + 1)
  | _ -> None

(* float(n) and n / m of an int that may be past a float's range: CPython's OverflowError. The
   function's ranges answer where they are known (the raise sets); the lowering, which asks
   without them, may test an operation the raise sets leave out, never the other way round. *)
let float_overflows (e : expr) =
  !Syntax.Int_mode.bigint
  && (match e.ty with TInt | TVar _ -> true | _ -> false)
  && (match int_bits e with Some n -> n > 1000 | None -> true)
  && (match !cur_ranges with
      | Some r when e.ty = TInt -> Ranges.width (Ranges.of_expr (Lazy.force r) e) = Ranges.Tagged
      | _ -> true)

(* Iterating a dict fails (RuntimeError) when the dict gains or loses a key meanwhile. The
   loop body may do that when it writes a dict or calls user code, which may write one. *)
let iterates_dict (x : expr) =
  match (x.ty, x.e) with
  | (TDict _ | TDictView _), _ -> true   (* a view value iterates its dict *)
  | _, Call (Builtin { bk = DictView _; _ }, [ { ty = TDict _; _ } ], _) -> true
  | _ -> false

(* Whether what the runtime does with a value of type [t] may run code of the program: a generator resumed, a function
   called, a method of an object's (its text, a comparison, a hash, its length) *)
let runs_code (t : ty) =
  let rec holds = function
    | TGen _ | TIter _ | TFunc _ | TAny | TVar _ -> true
    | TList x | TTupleOf x | TOptional x | TMaybe x | TSet x | TFrozenSet x -> holds x
    | TDict (k, v) | TDictView (_, k, v) -> holds k || holds v
    | TTuple xs | TUnion xs -> List.exists holds xs
    | _ -> false in
  let written (m : meth) = String.starts_with ~prefix:"__" m.mname && m.mname <> "__init__" && not (is_default_text m) in
  let rec below (c : cls) = List.exists written c.methods || List.exists below c.subclasses in
  let rec above (c : cls) = List.exists written c.methods || (match c.base with Some b -> above (generic_of b) | None -> false) in
  holds t || enum_texts t <> [] || List.exists (fun c -> not c.cbuiltin && (below c || above c)) (classes_in t)

let rec writes_dict_expr (x : expr) =
  (match x.e with
   | Call (Builtin { bk = DictSet | DelItem; _ }, _, _) -> true
   | Call (Builtin { info = { writes_receiver = true; _ }; _ }, { ty = TDict _; _ } :: _, _) -> true
   | Call ((Func _ | Generic _ | Method _ | GenericMethod _ | Super _ | Ctor _), _, _) | Operator _ | CallValue _ -> true
   | Call (Builtin { info = { bcall = CFunc ("snakehead::heap::collect" | "snakehead::heap::freeze"); _ }; _ }, _, _) -> true   (* (dropped generators' cleanups) *)
   | Call (Builtin { bk = Len; _ }, [ { ty = TList _ | TDict _ | TSet _ | TTuple _ | TTupleOf _ | TFrozenSet _; _ } ], _) -> false
   | Call (Builtin _, _, _) | Format _ | Compare _ | Chain _ | Index _ | Truth _ | Arith _ -> List.exists (fun (y : expr) -> runs_code y.ty) (children x)
   | _ -> false)
  || List.exists writes_dict_expr (children x)

let rec may_write_dict body =
  List.exists (fun (s : stmt) ->
      List.exists writes_dict_expr (stmt_exprs s)
      (* (a yield lets the consumer run, and a loop over a generator its body) *)
      || (match s.s with
          | With _ | Yield _ | YieldFrom _ | Await _ | ForIter _ -> true
          | Unpack _ | AugLocal _ | AugField _ | AugIndex _ | SetIndex _ -> List.exists (fun (x : expr) -> runs_code x.ty) (stmt_exprs s)
          | _ -> false)
      || List.exists may_write_dict (sub_blocks s)) body

(* Whether the loop `for v in x: body` may find its dict changed: by its body, or by another thread *)
let loop_may_change (x : expr) body = iterates_dict x && (!Syntax.Threads.on || may_write_dict body)

(* A field read through a check: it may be read before it is set (Unset). *)
let checked (o : expr) (f : field) = checked_read o f.fname

(* What the arithmetic [op] on operands of type [t] raises of itself (x op y, x op= y): a zero
   divisor, a negative shift count, a float power out of range, the quotient of two ints past a
   float's range ([a], the left operand, tells where it cannot be). Int arithmetic never raises
   OverflowError: it wraps modulo 2**64 (SPEC.md 3.3, 8.1 item 20). [b]: the right operand,
   where a constant tells. *)
let arith_raises ?a (op : Syntax.Ast.binop) (t : ty) (b : expr option) =
  let open Exceptions in
  let divisor = match b with Some b when nonzero b -> [] | _ -> [ zero_division ] in
  let count = match b with Some b when count_ok b -> [] | _ -> [ value_error ] in
  match (op, t) with
  (* a repetition, by SPEC.md 4.3's memory rule: CPython's size check (an OverflowError for str
     and bytes past 2**63 - 1, a MemoryError for the others), a MemoryError above 2**60 bytes *)
  | Syntax.Ast.Mult, (TStr | TBytes) -> [ find "MemoryError"; overflow ]
  | Syntax.Ast.Mult, (TByteArray | TArray _) when Ffi.in_use () -> [ find "MemoryError"; find "BufferError" ]
  | Syntax.Ast.Add, TArray _ -> type_error :: if Ffi.in_use () then [ find "BufferError" ] else []   (* of another typecode *)
  | Syntax.Ast.Add, TByteArray when Ffi.in_use () -> [ find "BufferError" ]   (* (+= while ffi.from_buffer lends it) *)
  | Syntax.Ast.Mult, (TByteArray | TArray _ | TList _) -> [ find "MemoryError" ]
  | (Syntax.Ast.Add | Sub | Mult), (TInt | TVar _) -> []
  | (Syntax.Ast.LShift | RShift), TInt -> count
  | Syntax.Ast.Pow, TInt when (match Option.bind b Types.const_value with Some c -> Int64.compare c 0L >= 0 | None -> false) -> []
  | Syntax.Ast.Pow, (TInt | TVar _) -> [ zero_division; value_error ]
  | Syntax.Ast.Pow, TFloat -> [ overflow; zero_division ]   (* a negative base to a fractional power: a nan (4.3 row 5) *)
  | Syntax.Ast.Div, (TInt | TVar _) when (match a with Some a -> float_overflows a | None -> !Syntax.Int_mode.bigint) -> overflow :: divisor
  | (Syntax.Ast.Div | FloorDiv | Mod), _ -> divisor
  | (Syntax.Ast.LShift | RShift), TFixed _ -> count
  | _ -> []

(* xs * n where one operand is a literal (a list display, a str or bytes constant) and the other a
   constant count small enough that neither CPython's size check nor 2**60 bytes is near: nothing
   raised, as for a constant shift count ([0.1] * 10 under @noraise). *)
let small_repeat (a : expr) (b : expr) =
  let lit (x : expr) = match x.e with ListLit xs -> Some (List.length xs) | Str s -> Some (String.length s) | Bytes s -> Some (String.length s) | _ -> None in
  let small (x : expr) = match Types.const_value x with Some c -> Int64.compare c 0x100000L <= 0 | None -> false in
  (match lit a with Some k -> k <= 0x10000 && small b | None -> false) || match lit b with Some k -> k <= 0x10000 && small a | None -> false

let repeated_ty (t : ty) = match t with TStr | TBytes | TByteArray | TArray _ | TList _ -> true | _ -> false

(* An arithmetic operation the lowering writes as a function whose own result says whether it
   failed, tested where it is (SNK_REQUIRE, in a temporary): / // % ** << >> that may raise
   (arith_raises), and (x << n) & mask with a count that may be negative; not one folded at
   compile time. A divisor that is a constant other than zero keeps the operator, which has no
   test to make (COMPILER.md "Exceptions", question 1, "The forms"). Lexpr and Cpp_shape.needs_pre
   both read it. *)
let arith_tested (e : expr) =
  match e.e with
  | Arith _ when Types.int_folded e -> false   (* folded *)
  | Arith (Syntax.Ast.BitAnd, a, b) when Types.masked_shift e a b <> None ->
    let _, n, _ = Option.get (Types.masked_shift e a b) in
    not (count_ok n)
  | Arith ((Syntax.Ast.Div | FloorDiv | Mod | Pow | LShift | RShift) as op, a, b) -> arith_raises ~a op a.ty (Some b) <> []
  | _ -> false

(* An optional module variable read where a test found it not None, in a program with threads:
   another thread may have stored None since (Lexpr: snakehead::still_object, a TypeError). *)
let optional_global (e : expr) =
  match e.e with
  | Local { vglobal = Some _; vty = TOptional _; _ } -> Syntax.Threads.atomic () && (match e.ty with TOptional _ | TNone -> false | _ -> true)
  | _ -> false

(* Whether an int fits 64 bits for certain, and whether its text has fewer than 4300 digits: by its form, or by
   the ranges of the function being looked at (the lowering, which asks without them, tests more, never less). *)
let int_known bits held (x : expr) =
  not !Syntax.Int_mode.bigint
  || Types.const_value x <> None
  || (match int_bits x with Some n -> n <= bits | None -> false)
  || (match !cur_ranges with
      | Some r when is_int_result x.ty -> held (Ranges.width (Ranges.of_expr (Lazy.force r) x))
      | _ -> false)
let fits_word (x : expr) =
  (match x.e with Widen { ty = TFixed k; _ } -> not (past_int k) | _ -> true) && int_known 64 (fun h -> h = Ranges.H64) x
let short_text (x : expr) = int_known 14000 (fun h -> h <> Ranges.Tagged) x

(* The arguments of a built-in that it takes as a machine integer (a place, a width, a count): an int past 64
   bits is CPython's OverflowError. (A dict's pop() and a set's add() take a key, an int of any size.) *)
let word_arguments (call : bcpp) (xs : expr list) =
  let keyed = match xs with { ty = TDict _ | TSet _; _ } :: _ -> true | _ -> false in
  let at = List.filteri (fun i _ -> match (call, i) with
      | CMethod ("insert" | "pop"), 1 when keyed -> false
      | CMethod ("insert" | "pop" | "zfill" | "center" | "ljust" | "rjust" | "split_whitespace"), 1
      | CMethod ("split" | "rsplit"), 2 | CMethod "replace", 3 -> true
      | CFunc n, 0 -> String.ends_with ~suffix:"::of_count" n
      | CFunc "snakehead::percent_spec", (3 | 5) -> true
      | _ -> false) xs in
  List.filter (fun (x : expr) -> is_int_result x.ty) at

(* Whether what print() writes of [x] holds no lone surrogate for certain, which stdout does not take
   (UnicodeEncodeError) *)
let rec encodes (x : expr) =
  let surrogate s =
    let r = ref false in
    String.iteri (fun i c -> if c = '\xED' && i + 1 < String.length s && Char.code s.[i + 1] >= 0xA0 then r := true) s;
    !r in
  match (x.e, x.ty) with
  | Str s, _ -> not (surrogate s)
  | Format ps, _ -> List.for_all (function FLit s -> not (surrogate s) | FFixed _ -> true | FValue y -> encodes y) ps
  | Call (Builtin { bk = StrOf | ReprOf; _ }, [ y ], _), _ -> encodes y
  | _, (TInt | TFloat | TBool | TNone | TFixed _ | TBytes | TByteArray | TEnum _) -> true
  | _, (TList (TInt | TFloat | TBool | TFixed _) | TTupleOf (TInt | TFloat | TBool | TFixed _) | TSet TInt | TDict (TInt, (TInt | TFloat | TBool))) -> true
  | _, TTuple ts -> List.for_all (function TInt | TFloat | TBool | TNone | TFixed _ -> true | _ -> false) ts
  | _ -> false

let rec holds_any = function
  | TAny -> true
  | TList t | TTupleOf t | TOptional t | TSet t | TFrozenSet t -> holds_any t
  | TDict (k, v) | TDictView (_, k, v) -> holds_any k || holds_any v
  | TTuple ts | TUnion ts -> List.exists holds_any ts
  | _ -> false

(* What a built-in raises for its arguments' values, its own table apart (runtime_raises): the text of an int
   past 4300 digits, an int past the machine's. *)
let argument_raises (e : expr) (b : builtin) (xs : expr list) =
  let open Exceptions in
  let long (x : expr) = !Syntax.Int_mode.bigint && int_in_text x.ty && not (is_int_result x.ty && short_text x) in
  let text = match (b.bk, b.info.bcall) with
    | (Print _ | StrOf | ReprOf), _ | _, CFunc "snakehead::int_text" -> List.exists long xs
    | _ -> false in
  let unprinted = match b.bk with Print (false, _) -> not (List.for_all encodes xs) | _ -> false in
  let formatted = match (b.info.bcall, xs) with
    | CFunc "snakehead::format_int", x :: spec when not (fits_word x) -> (
      match spec with   (* (its type's letter: base 2, 8 or 16 has no limit, a float's is to_float's) *)
      | { e = Str s; _ } :: _ when s <> "" -> (
        match s.[String.length s - 1] with
        | 'b' | 'B' | 'o' | 'O' | 'x' | 'X' -> []
        | 'e' | 'E' | 'f' | 'F' | 'g' | 'G' | '%' | 'c' -> [ overflow ]
        | _ -> [ too_long ])
      | _ -> [ value_error; overflow ])
    | _ -> [] in
  let logged = Builtin_facts.logs b && List.exists (fun (x : expr) -> holds_any x.ty)
                                         (match b.info.bcall with CFunc "snakehead::log::emit_bound" -> List.tl xs | _ -> xs) in   (* (a Logger's own values are converted ones) *)
  let shown = is_exception_text b.info.bcall
              || (match (b.bk, b.info.bcall) with
                  | (Print _ | StrOf | ReprOf), _ -> List.exists (fun (x : expr) -> exception_in_text x.ty) xs
                  | _ -> false) in
  union (if shown then args_text else []) @@
  union (if text then [ too_long ] else if unprinted then [ unwritten ] else if logged then [ unordered ] else [])
    (union formatted
       (if List.exists (fun x -> not (fits_word x)) (word_arguments b.info.bcall xs) then [ overflow ] else []))

(* A module variable its module's top may leave unassigned (Hir.var.vmaybe), whose flag each read tests: CPython's
   NameError, or AttributeError for another module's *)
let unassigned (v : var) =
  match v with
  | { vmaybe = true; vglobal = Some md; _ } -> [ (if md = !cur_mod then Exceptions.name_error else Exceptions.attribute_error) ]
  | _ -> []

(* Whether the function being looked at is a generator's (raises_and_fails): a range() loop in one, whose counter is a
   machine integer, ends with an OverflowError where its values pass 64 bits (Lstmt: snakehead::range_cut) *)
let in_generator = ref false
let range_may_cut (v : var) (a : expr) (b : expr) =
  !Syntax.Int_mode.bigint && !in_generator && v.raw && not (int_known 64 (fun h -> h = Ranges.H64) a && int_known 64 (fun h -> h = Ranges.H64) b)

(* An element of the container [l] read or stored where the index or the key may not be there: the
   runtime's forms that say so (list::item, put and the others). *)
let element_tested (l : expr) =
  match l.ty with
  | TList _ | TStr | TTupleOf _ | TBytes | TByteArray | TArray _ | TDict _ -> not (index_ok l)
  | _ -> false

(* An operation whose failure the lowering tests where it is, before its value is read
   (SNK_REQUIRE): arith_tested's, a u64 read as an int, a field read again after a narrowing (a
   union's member, a union narrowed, not None, a subclass), an overload's result, a field read
   that may find it unset, an element read by an index or a key that is not proven to be there.
   Lexpr.tested_read and Cpp_shape.needs_pre both read it. *)
let op_tested (e : expr) =
  arith_tested e
  ||
  match e.e with
  | Widen { ty = TFixed k; _ } when past_int k -> not !Syntax.Int_mode.bigint   (* an int of any size holds it *)
  | UnionGet (x, _) when may_change x -> true
  | UnionCast { e = (Call ((Func _ | Method _ | Super _), _, _) | Operator _); _ } -> true
  | UnionCast x when may_change x -> true
  | NotNone _ | NarrowedAs _ -> true
  | Field (o, _, f) -> checked o f
  | Index (l, _) -> element_tested l
  | Local v -> optional_global e || unassigned v <> []
  | _ -> false

(* What an expression's own operation raises (not its operands'): the classes of the runtime's
   errors (SPEC.md 4.3), left pending where the operation is converted (COMPILER.md "Exceptions",
   question 1, step 3), else jumping to the innermost guard, and caught there by class. *)
let op_raises (e : expr) =
  let open Exceptions in
  match e.e with
  | (Neg _ | Arith _) when Types.int_folded e -> []   (* -1, 2 * 3: folded *)
  | Arith (Syntax.Ast.BitAnd, a, b) when Types.masked_shift e a b <> None ->
    (* (x << n) & mask, unchecked (Types.masked_shift): only a negative count raises *)
    let _, n, _ = Option.get (Types.masked_shift e a b) in
    if count_ok n then [] else [ value_error ]
  | Arith (Syntax.Ast.Mult, a, b) when repeated_ty e.ty && small_repeat a b -> []
  | Arith (Syntax.Ast.Mult, _, b) when repeated_ty e.ty ->
    arith_raises Syntax.Ast.Mult e.ty (Some b)   (* s * n or n * s, xs * n or n * xs *)
  | Arith (op, a, b) -> arith_raises ~a op a.ty (Some b)
  | Index (a, _) when index_ok a -> []
  | Index (a, _) -> (
    match a.ty with
    | TDict _ -> [ key_error ]
    | TList _ | TStr | TTuple _ | TTupleOf _ | TBytes | TByteArray | TArray _ -> [ index_error ]
    | _ -> [ index_error; key_error ])
  | Local v when Hashtbl.mem Defassign.maybe_unbound (v.vid, e.loc) ->   (* dynamic code's, or a closure's: not assigned yet *)
    [ (if Hashtbl.find Defassign.maybe_unbound (v.vid, e.loc) then name_error else find "UnboundLocalError") ]
  | UnionCast { e = (Call ((Func _ | Method _ | Super _), _, _) | Operator _); _ } -> [ type_error ]   (* another member again; an overload's result *)
  | (UnionGet (x, _) | UnionCast x) when may_change x -> [ type_error ]
  | Local v -> (if optional_global e then [ type_error ] else []) @ unassigned v
  | Widen { ty = TFixed k; _ } when past_int k && not !Syntax.Int_mode.bigint -> [ overflow ]   (* past the int's bits *)
  | ToFloat x when float_overflows x -> [ overflow ]   (* the runtime's jump, as an index's (snakehead::to_float) *)
  | NotNone (_, (Attr _ | AttrStore _)) -> [ attribute_error ]   (* None again, an attribute read or stored: CPython's *)
  | NotNone (_, KeyOf) -> [ key_error ]
  | NotNone (_, (Passed | Raises _)) -> [ type_error ]   (* None again, passed on or stored (4.3 row 11) *)
  | Field (o, _, f) when checked o f -> [ attribute_error ]   (* not set yet *)
  | NarrowedAs _ -> [ type_error; attribute_error ]   (* another object again; no such attribute *)
  | Call (Builtin b, xs, _) -> argument_raises e b xs
  | Format ps ->
    let shows found = List.exists (function FValue y -> found y | FLit _ | FFixed _ -> false) ps in
    union (if shows (fun y -> exception_in_text y.ty) then args_text else [])
      (if !Syntax.Int_mode.bigint && shows (fun y -> int_in_text y.ty && not (is_int_result y.ty && short_text y)) then [ too_long ] else [])
  | _ -> []

(* What the methods the runtime calls on the objects [x] may hold raise: __str__, __repr__ and
   __format__ where it makes their text, __eq__ and __hash__ where it compares or hashes them
   (the same methods Callgraph's edges name, calls_of). *)
(* What it is made of: a class raised, or what a function or a method raises, each where it is met first *)
type raised_by = Raised of cls | By_func of func | By_meth of meth
let same_raised a b = match a, b with
  | Raised c, Raised d -> c == d
  | By_func f, By_func g -> f == g
  | By_meth m, By_meth n -> m == n
  | (Raised _ | By_func _ | By_meth _), _ -> false
(* (within [keeping_answers], and while the lowering runs, by the type: a union of a hundred classes asks each of them for each method, to find a few) *)
let kept_dunders : (int * bool option * string list, ty * raised_by list) Hashtbl.t = Hashtbl.create 64
let () = forget_kept := fun () -> Hashtbl.reset kept_dunders
let dunders_raised ?repr names (t : ty) =
  let found = ref [] in
  let add r = if not (List.exists (same_raised r) !found) then found := r :: !found in
  if List.mem "__repr__" names then List.iter (fun f -> add (By_func f)) (enum_texts ?repr t);
  List.iter (fun c ->
      List.iter (fun n ->
          let name = generated_dunder_name n in
          if generated_reads_unset c name then add (Raised Exceptions.attribute_error);
          if generates c name && is_recursive_generated c name then add (Raised Exceptions.recursion_error);
          List.iter (function Callgraph.V m -> add (By_meth m) | _ -> ()) (runtime_dunder c n)) names) (classes_for names t);
  List.rev !found
let dunders_raises ?repr names (x : expr) =
  let by =
    if !kept_answers = [] && (not !Settled.lowering || !Facts.enabled) then dunders_raised ?repr names x.ty
    else
      let key = (Types.shape 3 x.ty, repr, names) in
      match List.find_opt (fun (u, _) -> u == x.ty || equal_ty u x.ty) (Hashtbl.find_all kept_dunders key) with
      | Some (_, l) -> l
      | None -> let l = dunders_raised ?repr names x.ty in Hashtbl.add kept_dunders key (x.ty, l); l in
  List.fold_left (fun acc r -> match r with
      | Raised c -> union acc [ c ]
      | By_func f -> union acc (callee_raises (Func f))
      | By_meth m -> union acc (callee_raises (Method m))) [] by

let text_dunders = [ "__str__"; "__repr__"; "__format__" ]
let key_dunders = [ "__eq__"; "__hash__" ]

(* What == or != runs on its left operand's objects: __eq__, and for != __ne__ (a default
   __ne__ runs __eq__; a class's own, or a subclass's over the default, its own:). *)
let cmp_dunders (op : Syntax.Ast.cmpop) = if op = Syntax.Ast.NotEq then [ "__eq__"; "__ne__" ] else [ "__eq__" ]
(* An order of two values of a type parameter runs the methods of the classes given for it, the left
   one's or the right one's mirrored *)
let compare_dunders (op : Syntax.Ast.cmpop) (a : expr) =
  match (op, a.ty) with
  | (Lt | Gt), TVar _ -> [ "__lt__"; "__gt__" ]
  | (LtE | GtE), TVar _ -> [ "__lt__"; "__le__"; "__ge__" ]   (* (__lt__ tells the classes: Runtime_calls.classes_for) *)
  | _ -> cmp_dunders op
(* What x op= y combines in place that runs the methods of its keys: the element of a set, the key of a dict,
   as a value of that type *)
let combined_keys (s : stmt) : expr list =
  let of_ty (t : ty) = match t with TSet k | TFrozenSet k | TDict (k, _) -> [ mk None_ k s.sloc ] | _ -> [] in
  match s.s with
  | AugLocal (v, _, _) -> of_ty v.vty
  | AugField (_, _, f, _, _) -> of_ty f.fty
  | AugIndex ({ ty = TList t | TDict (_, t); _ }, _, _, _) -> of_ty t
  | _ -> []
(* Whether it stores a value under a key whose methods may raise, after an operation tested by itself *)
let stores_key (s : stmt) = match s.s with
  | AugIndex ({ ty = TDict _; _ }, k, _, _) -> dunders_raises key_dunders k <> []
  | _ -> false
let combined_raises (s : stmt) = List.fold_left (fun acc k -> union acc (dunders_raises key_dunders k)) [] (combined_keys s)
let chain_dunders ops = if List.mem Syntax.Ast.NotEq ops then [ "__eq__"; "__ne__" ] else [ "__eq__" ]

(* The classes whose objects the args of an exception the program makes may hold (`raise B(e)`,
   ValueError(node)), and the __str__ and __repr__ methods of theirs, which the text of that exception
   calls: str(e) shows its args. Lifetime: one program (raises_and_fails). *)
let held_classes : cls list ref = ref []
let held_texts : meth list ref = ref []

(* What a log call runs for the objects its Anys may hold *)
let logged_texts (b : builtin) (xs : expr list) =
  if Builtin_facts.logs b && List.exists (fun (x : expr) -> holds_any x.ty) xs then !held_texts else []

(* The program's methods that the runtime itself calls to evaluate [x], its parts apart: the
   __eq__ and __hash__ of the objects it compares, looks up or holds as keys, the text methods of
   those it formats. *)
let runtime_methods (x : expr) : meth list =
  let of_classes names cs =
    List.concat_map (fun c -> List.concat_map (fun n ->
        List.filter_map (function Callgraph.V m | Callgraph.M m -> Some m | _ -> None) (runtime_dunder c n)) names) cs in
  let of_value names (y : expr) = of_classes names (classes_for names y.ty) in
  let compared names (y : expr) = of_value names y @ of_classes [ "__hash__" ] (hashed_in y.ty) in
  match x.e with
  | Compare ((Syntax.Ast.In | NotIn), a, b) -> of_value key_dunders a @ compared [ "__eq__" ] b
  | Compare ((Syntax.Ast.Is | IsNot), _, _) -> []
  | Compare (op, a, b) -> compared (compare_dunders op a) a @ compared (compare_dunders op b) b
  | Chain (xs, ops) -> List.concat_map (compared (chain_dunders ops)) xs
  | Index (({ ty = TDict _; _ }), k) -> of_value key_dunders k
  | Arith (_, ({ ty = TSet _ | TFrozenSet _ | TDict _; _ } as a), _) -> of_classes key_dunders (hashed_in a.ty)
  | Call (Builtin b, xs, _) when Builtin_facts.shows b -> List.concat_map (of_value text_dunders) xs @ logged_texts b xs
  | Call (Builtin _, xs, _) -> List.concat_map (of_value key_dunders) (x :: xs)   (* (its result too: a set it makes) *)
  | Format ps -> List.concat_map (function FValue y | FFixed (y, _) -> of_value text_dunders y | FLit _ -> []) ps
  | _ -> []

(* What a == b or a != b of objects that calls their methods (Lexpr's branch: a dataclass's
   generated __eq__, a class's own __eq__ or __ne__) raises of them; it is tested after the call
   (Lexpr, Cpp_shape.needs_pre). *)
let compare_raises (op : Syntax.Ast.cmpop) (a : expr) =
  match a.ty with
  | TClass c when Types.has_gen_eq c || find_method c "__eq__" <> None || (op = Syntax.Ast.NotEq && find_method c "__ne__" <> None) ->
    dunders_raises (cmp_dunders op) a
  | TVar _ when Types.ordered_classes () <> [] -> dunders_raises (compare_dunders op a) a
  | _ -> []

let note_held_texts (bodies : stmt list list) =
  let is_exc (c : cls) = subclass c Exceptions.base_exc in
  let held = ref [] and any = ref false and boxed = ref [] and logs = ref false in
  let arg (x : expr) =
    let x = match x.e with Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> y | _ -> x in
    if holds_any x.ty then any := true else List.iter (fun c -> if not (List.memq c !held) then held := c :: !held) (classes_in x.ty) in
  let made (x : expr) = match (x.e, x.ty) with
    | Call (Ctor (c, _), xs, _), _ when is_exc (generic_of c) -> List.iter arg xs
    (* a built-in exception, or BaseException.__init__ (its first argument: self) *)
    | Call (Builtin { info = { args_escape = ArgsStored _; _ }; _ }, xs, _), TClass c when is_exc c -> List.iter arg xs
    | Call (Builtin { info = { bcall = CFunc ("snakehead::set_exception_args" | "snakehead::exception_set_value"); _ }; _ }, _ :: xs, _), _ ->
      List.iter arg xs
    (* a program that logs: a record's values show an object an Any holds by its class's text (snakehead::log::value) *)
    | Call (Builtin { bk = AnyBox; _ }, [ y ], _), _ -> boxed := y :: !boxed
    | Call (Builtin { info = { bcall = CFunc n; _ }; _ }, _, _), _ when String.starts_with ~prefix:"snakehead::log::" n -> logs := true
    | _ -> () in
  (* (iter_stmt visits the comprehensions' statements too) *)
  let block b = List.iter (iter_stmt (fun s ->
      (match s.s with BaseInit (m, xs, _) when is_exc m.mcls -> List.iter arg xs | _ -> ());
      List.iter (iter_expr made) (stmt_exprs s))) b in
  List.iter block bodies;
  if !logs then List.iter arg !boxed;
  (* (a held class's bases too: it may have its text from one of them) *)
  held_classes := List.filter (fun (k : cls) -> not k.cbuiltin && (!any || List.exists (fun h -> subclass k h || subclass h k) !held)) !all_classes;
  held_texts := List.concat_map (fun (k : cls) -> List.filter (fun (m : meth) -> m.mname = "__str__" || m.mname = "__repr__") k.methods) !held_classes

(* Whether the text of an exception shows objects of [c] by the __repr__ @dataclass generates: not
   where that may raise RecursionError, which the use of the text does not test for. *)
let held_by_generated (c : cls) =
  List.memq (generic_of c) !held_classes
  && not (List.exists (fun k -> is_recursive_generated k "__repr__") (classes_in (TClass c)))

(* str(e) or repr(e) of an exception by its args (Builtins.exc_text), where a class of the program
   below the static one, in whichever module, has its own __str__ or __repr__: the methods the
   runtime then finds by the object's class (snakehead::exception_own_str); and those of the
   objects its args may hold (held_texts). *)
let exception_texts (e : expr) : meth list =
  match e.e with
  | Call (Builtin { info = { bcall = CFunc ("snakehead::exception_str" | "snakehead::exception_repr" | "snakehead::exception_str_or_none"
                                           | "snakehead::exception_repr_or_none" as n); _ }; _ }, [ { ty = TClass c | TOptional (TClass c); _ } ], _) ->
    let name = if String.starts_with ~prefix:"snakehead::exception_str" n then "__str__" else "__repr__" in
    let below = List.concat_map (fun (k : cls) ->
        if k.cbuiltin || k == c || not (subclass k c) then [] else List.filter (fun (m : meth) -> m.mname = name) k.methods) !all_classes in
    below @ List.filter (fun m -> not (List.memq m below)) !held_texts
  | _ -> []

(* A dict's views and clear() run no method of its keys. *)
let runs_no_key = function
  | CMethod ("keys" | "values" | "items" | "keys_view" | "values_view" | "items_view" | "clear") | CFunc ("snakehead::same_object" | "snakehead::dyn::own_list") -> true
  | _ -> false

(* What asks a list for its length or its end, or changes it there, and so meets none of its items' methods. Said of the library where it is
   compiled apart alone (Library_apart): any class may be an item there, and what a program compiles by itself stays as it was. *)
let meets_no_item (b : builtin) (xs : expr list) =
  !Stdmods.library_alone && match b.info.bcall, xs with
  | CFunc "snakehead::len", [ { ty = TList _ | TTupleOf _ | TDict _ | TSet _ | TFrozenSet _; _ } ] -> true
  | CMethod ("append" | "insert" | "pop" | "erase" | "erase_slice"), { ty = TList _; _ } :: _ -> true
  | _ -> false

(* What the runtime runs of the program's code inside the operation [e] itself raises: those
   methods, and the function values a built-in is given (a key=, map()'s function). *)
let runtime_calls_raises (e : expr) =
  match e.e with
  | Call (Builtin { bk = (Print _ | StrOf | ReprOf) as bk; _ }, xs, _) ->
    List.fold_left (fun acc x -> union acc (dunders_raises ~repr:(bk = ReprOf) text_dunders x)) [] xs
  | Call (Builtin _, _, _) when exception_texts e <> [] ->
    List.fold_left (fun acc m -> union acc (callee_raises (Method m))) [] (exception_texts e)
  | Call (Builtin b, xs, _) when runs_no_key b.info.bcall || meets_no_item b xs -> []
  (* what a log call's texts raise stays in the record, but for what is no Exception (sys.exit()'s): snakehead::report_text *)
  | Call (Builtin b, xs, _) when Builtin_facts.logs b ->
    let of_texts = List.fold_left (fun acc x -> union acc (dunders_raises text_dunders x)) [] xs in
    let all = List.fold_left (fun acc m -> union acc (callee_raises (Method m))) of_texts (logged_texts b xs) in
    List.filter (fun c -> not (subclass c Exceptions.exc)) all
  | Call (Builtin _, xs, _) ->
    List.fold_left (fun acc (x : expr) ->
        union acc (union (dunders_raises key_dunders x) (match x.ty with TFunc _ -> value_raises x.ty | _ -> []))) [] xs
  | Format ps ->
    List.fold_left (fun acc p -> match p with FValue y | FFixed (y, _) -> union acc (dunders_raises text_dunders y) | FLit _ -> acc) [] ps
  | Compare (op, a, _) -> dunders_raises (compare_dunders op a) a
  | Chain (xs, ops) -> List.fold_left (fun acc x -> union acc (dunders_raises (chain_dunders ops) x)) [] xs
  | Index (({ ty = TDict _; _ }), k) -> dunders_raises key_dunders k
  | Arith (_, ({ ty = TSet _ | TFrozenSet _ | TDict _; _ } as a), _) -> dunders_raises key_dunders a
  | _ -> []

(* An operation tested after it (SNK_CHECK), its value in a temporary: one that may leave an exception
   pending and has no form that says so in its result. float(n) has one (Lexpr); a comparison of objects
   that calls their methods is tested by compare_raises' rule. *)
let result_tested (e : expr) =
  match e.e with
  | ToFloat x -> float_overflows x
  | Arith _ -> not (Types.int_folded e) && not (arith_tested e) && (op_raises e <> [] || runtime_calls_raises e <> [])
  | Compare (op, a, _) -> compare_raises op a = [] && runtime_calls_raises e <> []
  | Chain _ | Format _ -> op_raises e <> [] || runtime_calls_raises e <> []
  | _ -> false

(* A change of a list of Anys: a TypeError where typed code holds a copy of it (Hir.lent) *)
let change_raises (t : ty) = match t with
  | TList (TAny | TVar _) when Hashtbl.length Types.dynamic_mods > 0 -> [ Exceptions.type_error ]   (* (a generic function's T may be Any) *)
  | _ -> []

(* What a call leaves pending: what its callee raises, what its arguments' values do (argument_raises), and what
   the runtime runs of the program's code in it. Tested after it. *)
let call_raises (e : expr) =
  match e.e with
  | Call (Builtin { info = { writes_receiver = true; _ }; _ } as c, r :: _, _) when change_raises r.ty <> [] ->
    union (change_raises r.ty) (union (callee_raises c) (union (op_raises e) (runtime_calls_raises e)))
  | Call (c, xs, _) when call_cannot_raise c xs -> []
  | Call (c, _, _) -> union (callee_raises c) (union (op_raises e) (runtime_calls_raises e))
  | _ -> []

(* What a statement's own operation raises (not its expressions'): x op= y, a store into a list,
   an unpacking of a list, a loop over a dict its body may change. *)
let changed_raises (s : stmt) = match s.s with
  | AugLocal ({ vty = t; _ }, _, _) | AugField (_, _, { fty = t; _ }, _, _) | AugIndex ({ ty = t; _ }, _, _, _) | SetIndex ({ ty = t; _ }, _, _) -> change_raises t
  | _ -> []
let stmt_op_raises (s : stmt) =
  let open Exceptions in
  union (union (changed_raises s) (combined_raises s)) @@
  match s.s with
  | AugLocal (v, op, x) -> union (unassigned v) (arith_raises op v.vty (Some x))
  | ForRange (v, a, b, _, _) when range_may_cut v a b -> [ overflow ]
  | AugField (o, _, f, op, x) -> union (if checked o f then [ attribute_error ] else []) (arith_raises op f.fty (Some x))
  | AugIndex (l, k, op, x) ->
    let elt, read = match l.ty with TDict (_, v) -> (v, [ key_error ]) | TList t -> (t, if index_ok l then [] else [ index_error ]) | TByteArray -> (TInt, [ index_error; value_error ]) | TArray t -> (t, [ index_error; overflow ]) | _ -> (TAny, [ index_error; key_error ]) in
    union (union read (arith_raises op elt (Some x))) (match l.ty with TDict _ -> dunders_raises key_dunders k | _ -> [])
  | SetIndex (l, k, _) -> (
    match l.ty with
    | TDict _ -> dunders_raises key_dunders k
    | TList _ when index_ok l -> []
    | TList _ -> [ index_error ]
    | TByteArray -> [ index_error; value_error ]
    | TArray _ -> [ index_error; overflow ]
    | _ -> [ index_error; key_error ])
  | Unpack (_, { ty = TList _; _ }) -> [ value_error ]   (* not as many items as names *)
  | ForList (_, x, b) when loop_may_change x b -> [ runtime_error ]   (* it changed size meanwhile *)
  | _ -> []

(* The truth of what an __exit__ of dynamic code returned, which its with asks when an exception
   leaves the body: the operation, on a value of no effect. None: a bool, or nothing. *)
let exit_truth (exit_ : meth) =
  if exit_.msig.ret <> TAny then None
  else Some (Builtin_facts.call (Dyn "truth") TBool exit_.mloc [ mk None_ TAny exit_.mloc ])

let rec expr_raises (e : expr) =
  let sub = List.fold_left (fun acc x -> union acc (expr_raises x)) [] in
  union (union (op_raises e) (runtime_calls_raises e)) @@
  match e.e with
  | Call ((Builtin { bk = GenOp "throw"; _ } as t), ([ _; { ty = TClass c; _ } ] as xs), _) ->   (* the exception thrown may come back *)
    union (sub xs) (union (callee_raises t) [ c ])
  | Call (Builtin { info = { writes_receiver = true; _ }; _ } as c, (x :: _ as xs), _) when change_raises x.ty <> [] ->
    union (sub xs) (union (change_raises x.ty) (callee_raises c))
  | Call (c, xs, _) -> union (sub xs) (if call_cannot_raise c xs then [] else callee_raises c)
  | Operator (_, _, m, a, b) -> union (sub [ a; b ]) (callee_raises (Method m))
  | CallValue (c, xs, _) -> union (sub (c :: xs)) (value_raises c.ty)
  | Comp (b, _) -> block_raises b
  | _ -> sub (children e)

(* Whether a handler never runs: the compiler's own around a generator expression (Check.genexp_body),
   over a body raising ([raised]) no StopIteration. Not a program's own `except StopIteration`: what a
   yield in its body may raise (throw(), a with around a @contextmanager) is in no such set. *)
and idle_handler raised (h : handler) =
  (match h.hvar with Some v -> Context.Hidden.is_genexp_stop v.vname | None -> false)
  && not (List.exists (fun c -> subclass c Exceptions.stop_iteration || subclass Exceptions.stop_iteration c) raised)

(* a with's __exit__, and the truth of what it returned *)
and exit_raises (exit_ : meth) =
  union (callee_raises (Method exit_)) (Option.fold ~none:[] ~some:expr_raises (exit_truth exit_))

and block_raises body = List.fold_left (fun acc s -> union acc (stmt_raises s)) [] body

and stmt_raises (s : stmt) =
  let r = stmt_raises_ s in
  if polls s then union r [ Exceptions.keyboard_interrupt ] else r

and stmt_raises_ (s : stmt) =
  let own = List.fold_left (fun acc x -> union acc (expr_raises x)) (stmt_op_raises s) (stmt_exprs s) in
  match s.s with
  | Raise (Some { ty = TClass c; _ }, _) -> union own [ c ]
  | Raise (None, Some { vty = TClass c; _ }) -> [ c ]
  | Raise (None, None) -> [ Exceptions.base_exc ]   (* the exception being handled, or RuntimeError *)
  | ForIter (_, g, b) -> union own (union (resumed_raises g) (block_raises b))
  | YieldFrom (g, _) -> union own (resumed_raises g)
  | Yield (_, Some v) when not (holds_none v.vty) -> union own [ Exceptions.type_error ]   (* resumed with None *)
  | Await (w, _) -> (
    match w.ty with
    | TCoro _ -> union own (resumed_raises w)
    (* a host awaitable: the error of the wait, which is what the task waited on raised, or an
       exception class of the host's own (host_exceptions), such as a scheduler's cancellation *)
    | _ -> union own (union !any_generator_raises (host_exceptions ())))
  | Try (b, hs, o, f) ->
    let raised = block_raises b in
    let escaping = List.filter (fun c -> not (List.exists (fun h -> handles h c) hs)) raised in
    List.fold_left union escaping (List.map (fun h -> if idle_handler raised h then [] else block_raises h.hbody) hs @ [ block_raises o; block_raises f ])
  | With (_, _, enter, exit, body) ->
    union own (union (callee_raises (Method enter)) (union (exit_raises exit) (block_raises body)))
  | BaseInit (m, _, _) -> union own (match base_init_runs m with Some r -> r.mraises | None -> [])
  | _ -> List.fold_left (fun acc b -> union acc (block_raises b)) own (stmt_blocks s)

(* Whether [e] reads a field through a check (a comprehension's too): two such reads in one
   expression are evaluated in Python's order (item 6), so the
   AttributeError names the field CPython names. *)
let checked_answers : bool Settled.answers = Settled.answers ()
let rec has_checked_read (e : expr) = Settled.ask checked_answers e @@ fun () ->
  match e.e with
  | Field (o, _, f) when checked o f -> true
  | Comp (b, _) -> List.exists has_checked_read (own_exprs b)
  | _ -> List.exists has_checked_read (children e)

let fails_answers : bool Settled.answers = Settled.answers ()
let rec expr_fails (e : expr) = Settled.ask fails_answers e @@ fun () ->
  let any = List.exists expr_fails in
  match e.e with
  | (Neg _ | Arith _) when Types.int_folded e -> false   (* -1, 2 * 3: folded *)
  | Arith (Syntax.Ast.Mult, a, b) when repeated_ty e.ty && small_repeat a b -> expr_fails a || expr_fails b
  | Arith (Syntax.Ast.Mult, _, _) when repeated_ty e.ty -> true   (* MemoryError, OverflowError (4.3); before n * s's int case *)
  | Arith (Syntax.Ast.BitAnd, a, b) when Types.masked_shift e a b <> None ->
    (* (x << n) & mask, unchecked (Types.masked_shift): only a negative count fails *)
    let x, n, _ = Option.get (Types.masked_shift e a b) in
    expr_fails x || expr_fails n || not (count_ok n)
  | Call (c, xs, _) -> (callee_fails c && not (call_cannot_raise c xs)) || any xs
  (* a == b, a != b calling a method that may raise *)
  | Compare (((Syntax.Ast.Eq | NotEq) as op), ({ ty = TClass _; _ } as a), b) -> compare_raises op a <> [] || any [ a; b ]
  | Index (l, _) when index_ok l -> any (children e)
  | Compare (op, ({ ty = TVar _; _ } as a), b) when compare_raises op a <> [] -> ignore b; true
  | Compare ((Syntax.Ast.Eq | NotEq), ({ ty = TUnion _ | TOptional _; _ } as a), b) -> runtime_calls_raises e <> [] || any [ a; b ]
  | Index _ -> true
  (* int arithmetic wraps (SPEC.md 3.3), as a fixed width does: + - * never fail, a shift only
     on a negative count (a ValueError), ** with a constant exponent that is not negative never *)
  | Arith ((Syntax.Ast.Add | Sub | Mult), a, b) when a.ty = TInt || (match a.ty with TVar _ -> true | _ -> false) ->
    expr_fails a || expr_fails b
  | Arith ((Syntax.Ast.LShift | RShift), ({ ty = TInt | TFixed _; _ } as a), n) ->
    expr_fails a || expr_fails n || not (count_ok n)
  | Arith (Syntax.Ast.Pow, ({ ty = TInt; _ } as a), n) when (match Types.const_value n with Some c -> Int64.compare c 0L >= 0 | None -> false) ->
    expr_fails a || expr_fails n
  | Arith (((Syntax.Ast.Div | Mod | FloorDiv) as op), a, b) ->
    expr_fails a || not (nonzero b) || arith_raises ~a op a.ty (Some b) <> []   (* by zero, past a float's range: an error *)
  | ToFloat x when float_overflows x -> true
  | Arith (Syntax.Ast.Pow, _, _) -> true   (* overflow, zero to a negative power *)
  | Neg x -> expr_fails x
  | UnionCast { e = (Call ((Func _ | Method _ | Super _), _, _) | Operator _); _ } -> true   (* another member again, an overload's result: TypeError *)
  | (UnionGet (x, _) | UnionCast x) when may_change x -> true
  | Local v when optional_global e || unassigned v <> [] -> true
  | Widen { ty = TFixed k; _ } when past_int k && not !Syntax.Int_mode.bigint -> true   (* past the int's bits: OverflowError *)
  | Operator (_, _, m, a, b) -> m.mfails || any [ a; b ]
  | CallValue _ -> true   (* whatever function it holds may fail *)
  | NotNone _ -> true   (* None again: AttributeError or TypeError *)
  | Field (o, _, f) when checked o f -> true   (* not set yet: AttributeError *)
  | HasField _ -> false   (* a test of a set bit; its object is a name, or narrowed where an isinstance() test before it holds *)
  | NarrowedAs _ -> true   (* another object again: TypeError; no such attribute: AttributeError *)
  | Comp (b, _) -> block_fails b
  | _ -> any (children e)

and block_fails body = List.exists stmt_fails body

and stmt_fails (s : stmt) =
  polls s
  || List.exists expr_fails (stmt_exprs s)
  ||
  match s.s with
  | ForList (_, x, b) when loop_may_change x b -> true
  | ForList (_, _, b) -> block_fails b
  | ForIter (_, g, b) -> block_fails b || (match g.e with Call (Func f, _, _) -> f.fails | _ -> true)
  | YieldFrom (g, _) | Await (g, _) -> (match g.e with Call (Func f, _, _) -> f.fails | _ -> true)
  | Yield (_, Some v) -> not (holds_none v.vty)
  | With (_, _, enter, exit, body) -> enter.mfails || exit.mfails || Option.fold ~none:false ~some:expr_fails (exit_truth exit) || block_fails body
  | BaseInit (m, _, _) -> (match base_init_runs m with Some r -> r.mfails | None -> false)
  | AugField (o, _, f, _, _) when checked o f -> true
  | _ -> List.exists block_fails (stmt_blocks s)

(* -- @noalloc (SPEC.md 4.5, 5) --------------------------------------------------------- *)

(* @noalloc code does not allocate on the script heap (so it adds no work for the collector)
   and calls no host function that can re-enter script code (which may run code that does). It
   is judged on the paths that do not raise: an operation that can raise, or a raise statement,
   does not break it (the exception is allocated only when it is raised). Each function's first
   site that breaks this, in source order, with what it does. *)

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

(* What a field's default_factory allocates, as @noalloc reports it. *)
let dc_factory_allocates (f : field) =
  let what = match f.fty with TList _ -> "list" | TDict _ -> "dict" | TSet _ -> "set" | TTuple _ -> "tuple" | _ -> "value" in
  Printf.sprintf "allocates a %s (the default_factory of field %s)" what f.fname

(* Every override of [m], and theirs: what a call of [m] may dispatch to. *)
let all_overrides = every_override

(* The functions and methods a thread may stop in (find_stops, below), by key. *)
let stopping : (string, unit) Hashtbl.t = Hashtbl.create 64

let may_stop_func (f : func) =
  let r = !Syntax.Threads.on && Hashtbl.mem stopping (func_key f) in
  if !Syntax.Threads.on then Facts.note "may-stop" (fact_func_key f) (fun () -> fact_bool r);
  r

let may_stop_meth (m : meth) =
  let r = !Syntax.Threads.on && Hashtbl.mem stopping (meth_key m) in
  if !Syntax.Threads.on then Facts.note "may-stop" (meth_key m) (fun () -> fact_bool r);
  r

(* The functions and methods a collection may run in (reaches_step below), by key; and, while that
   is worked out, that only a callee that is one of them counts, and an int operation does not. In a
   program with threads the shared heap's collector runs wherever a thread may stop: those too. *)
let step_keys : (string, unit) Hashtbl.t = Hashtbl.create 64
let for_steps = ref false
let func_steps (f : func) =
  let r = Hashtbl.mem step_keys (func_key f) || may_stop_func f in
  Facts.note "steps" (fact_func_key f) (fun () -> fact_bool r); r
(* (a default __str__ or __format__ has no body that says what it runs: the __repr__ or __str__ of the program's, its
   overrides, and those of what a generated one shows) *)
let rec meth_steps (m : meth) =
  let all (r : meth) = List.exists meth_steps (r :: all_overrides r) in
  let r = Hashtbl.mem step_keys (meth_key m) || may_stop_meth m
          || is_default_text m
             && (List.exists (function Callgraph.V r -> r != m && all r | Callgraph.F f -> func_steps f | _ -> false) (Runtime_calls.default_runs m)
                 || List.exists (fun r -> r != m && all r) (generated_text_runs m.mcls)
                 || List.exists func_steps (enum_texts ~repr:true (TClass m.mcls))) in
  Facts.note "steps" (meth_key m) (fun () -> fact_bool r); r
let func_site (f : func) = if !for_steps && f.extern = None && not (func_steps f) then None else f.unsafe
(* What a method the compiler writes, which has no body here, makes: a __str__, __repr__ or __format__ its text. *)
let made_without_body (m : meth) =
  if m.mhost <> None || m.mbody <> [] then None
  else match m.msig.ret with
    | TStr when List.mem m.mname [ "__str__"; "__repr__"; "__format__" ] -> Some "allocates a str"
    | _ -> None
let meth_site (m : meth) =
  if !for_steps && m.mhost = None && not (meth_steps m) then None
  else if m.munsafe <> None then m.munsafe else Option.map (site m.mloc) (made_without_body m)

let meth_unsafe at (m : meth) =
  first (Option.map (via at (meth_name m)) (meth_site m))
    (lazy (first_of (fun (o : meth) -> Option.map (via at (meth_name o)) (meth_site o)) (all_overrides m)))

(* What an operator that gives a value of the type [ty] makes: a new container, text or tuple[T, ...]; a number's
   and an Enum's none (an int's is big_int_site's to say, a type parameter's constrained_site's), nor a tuple of
   fixed length, a value. No `_`: a new type must be judged here; one no operator gives today counts. *)
let rec operator_makes (ty : ty) =
  match ty with
  | TStr -> Some "allocates a str"
  | TBytes -> Some "allocates a bytes"
  | TByteArray -> Some "allocates a bytearray"
  | TArray _ -> Some "allocates an array"
  | TList _ -> Some "allocates a list"
  | TTupleOf _ -> Some "allocates a tuple"
  | TDict _ -> Some "allocates a dict"
  | TSet _ -> Some "allocates a set"
  | TFrozenSet _ -> Some "allocates a frozenset"
  | TInt | TFloat | TBool | TNone | TFixed _ | TEnum _ | TTuple _ | TVar _ -> None
  | TLiteral (t, _) -> operator_makes t
  | TClass _ | TOptional _ | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TDictView _ | TExcType | TTraceback | TFunc _ | TUnion _ | TMaybe _ | TAny
  | TType _ -> Some "may allocate"

(* x op= y: a list, a bytearray, a set or a dict grows in place, the others are made anew *)
let aug_unsafe loc ty =
  Option.map (site loc) (match ty with
      | TList _ -> Some "grows a list, which can allocate"
      | TByteArray -> Some "grows a bytearray, which can allocate"
      | TArray _ -> Some "grows an array, which can allocate"
      | TDict _ -> Some "grows a dict, which can allocate"
      | _ -> operator_makes ty)

(* What the constructor of a dataclass allocates itself: the value of a field outside __init__
   (init=False) made by a default_factory. *)
let dc_ctor_unsafe at (c : cls) =
  match init_source c with
  | `Gen d -> (
    match List.find_opt (fun f -> (not f.fopts.finit) && f.fopts.ffactory <> None) (generic_of d).dfields with
    | Some f -> Some (site at (dc_factory_allocates f))
    | None -> None)
  | _ -> None

(* -- an int that may be big (docs/design/integers.md 2.7) --------------------------------------

   With big integers on, an operation that makes a new int makes a big one, which allocates, when
   its result leaves the small range; I2's ranges say when it cannot. The ranges of the function
   being looked at, computed once for its body. *)

(* A built-in or a runtime function whose int result is no new big int: one a container, a tuple, a
   generator or a box holds already, or a value that is always a small one (a length, a position, a hash, a count,
   a number, a clock). Every other makes one, so that a new function is not forgotten (makes_int). *)
let int_held_or_small bk (c : bcpp) =
  match bk, c with
  (* (RangeLast: where a loop over reversed(range(n)) begins; the ints a loop over a range gives are not counted either way) *)
  (* (hash() of a str, a tuple or an object is of 64 bits: a big int above 62) *)
  | (Len | Ord | Hash (TInt | TFloat | TBool | TFixed _) | EnumValue | RangeLast | GenOp _ | JobOp _ | AnyGet _ | Narrow _ | DynTo _ | Dyn _ | Reflect _), _ -> true
  | Runtime, CMethod n ->
    List.mem n [ "find"; "rfind"; "index"; "rindex"; "count"; "pop"; "get"; "setdefault" ]
  | Runtime, CFunc n ->
    let under = "snakehead::" in
    let n = if String.starts_with ~prefix:under n then String.sub n 11 (String.length n - 11) else n in
    let n = match String.index_opt n '<' with Some i -> String.sub n 0 i | None -> n in
    List.mem n [ "std::get"; "tuple_index"; "free_var"; "overload_member"; "min_of"; "max_of"; "list_min"; "list_max"; "list_min_or"; "list_max_or";
                 "list_min_by"; "list_max_by"; "min_by"; "max_by"; "pop_u64"; "get_u64"; "setdefault_u64";
                 "Int"; "len_result"; "id_of"; "hash_u64"; "hash_i64"; "int_bit_length"; "int_bit_count"; "int_text"; "sys::getrecursionlimit"; "heap::live_bytes"; "heap::used_bytes"; "heap::collections"; "heap::shared_bytes"; "heap::shared_collections"; "enum_bit_count_"; "py_index"; "py_count"; "index_u64"; "count_u64";
                 "unicode_error_start"; "unicode_error_end"; "traceback_lineno"; "math::frexp_exponent"; "ffi::size_of"; "ffi::size_of_type"; "ffi::offset";
                 "ffi::length"; "ffi::buffer_length"; "ffi::distance";
                 "time::perf_counter_ns"; "time::time_ns" ]
  | _ -> false

(* the operations that make a new int: 2.3's table, int(), round(), sum(), divmod(), abs(),
   pow(), an int of a fixed-width value, a host function's int; not min, max, a conditional
   expression, a copy, a read or a comparison, nor a constant expression, whose value is in the
   program's data (Lexpr.big_literal, int_constant) *)
let makes_int (e : expr) =
  match e.e with
  | Arith _ | Neg _ -> is_int_result e.ty && not (Types.int_folded e)
  | Widen y -> is_int_result e.ty && not (is_int_result y.ty)
  | Call (Builtin { bk = DivMod TInt; _ }, _, _) -> true
  | Call (Builtin { bk; info = { bcall; _ } }, _, _) -> is_int_result e.ty && not (int_held_or_small bk bcall)
  | Call (Func { extern = Some _; _ }, _, _) -> is_int_result e.ty
  | _ -> false

let big_why (r : Ranges.range) =
  if Ranges.is_full r then
    Printf.sprintf "may make an int outside the small range ([%s, %s]), a big int, which allocates" (Ranges.show_bound r.lo) (Ranges.show_bound r.hi)
  else
    Printf.sprintf "makes an int that has no range (%s), which may be a big int, which allocates"
      (match r.why with Some w when w <> "" -> w | _ -> "no rule gives it one")

let big_range r = if Ranges.in_small r then None else Some (big_why r)

let big_int_site (e : expr) =
  if !for_steps || not (!Syntax.Int_mode.bigint && makes_int e) then None
  else
    let r = match !cur_ranges with
      | Some r when is_int_result e.ty -> Ranges.of_expr (Lazy.force r) e
      | _ -> Ranges.none "" in
    (* an int of a float: there is a form that makes none (Builtins.float_bits) *)
    let of_float = match e.e with
      | Call (Builtin { bk = FloatToInt | Round; _ }, _, _)
      | Call (Builtin { info = { bcall = CFunc ("snakehead::math::floor" | "snakehead::math::ceil" | "snakehead::math::trunc"); _ }; _ }, _, _) -> true
      | _ -> false in
    Option.map (fun why -> site e.loc (if of_float then "makes an int of a float, which may be a big int, which allocates (a fixed-width conversion right around it, i32(...), makes none)" else why)) (big_range r)

(* A local held as a machine integer whose range goes past the small ints: an int of any size made
   of its value is a big one where the value is (C9b), so it is not the read of the local that makes one but the
   store, the call or the return that takes it as an int *)
let boxed_local (x : expr) =
  match x.e, !cur_ranges with
  | Local v, Some r when !Syntax.Int_mode.bigint && v.vty = TInt -> (
    match Ranges.local (Lazy.force r) v with
    | Some { Ranges.held = Ranges.H64; range; _ } when not (Ranges.in_small range) ->
      Some (site x.loc (Printf.sprintf "makes a big int, which allocates, of `%s`, held as a machine integer whose range ([%s, %s]) goes past the small ints"
                          v.vname (Ranges.show_bound range.lo) (Ranges.show_bound range.hi)))
    | _ -> None)
  | _ -> None

(* ... what an expression or a statement takes as an int (the operands of an operator and of a comparison are
   the machine integer) *)
let boxed_in (e : expr) =
  match e.e with
  | IfExp (_, a, b) -> first_of boxed_local [ a; b ]
  | Call ((Func { extern = None; _ } | Generic ({ extern = None; _ }, _) | Method { mhost = None; _ } | GenericMethod ({ mhost = None; _ }, _)
          | Super { mhost = None; _ } | Ctor ({ chost = None; _ }, _) | Builtin { info = { bcall = CMethod _; _ }; _ }), xs, _) -> first_of boxed_local xs
  | Call (Builtin { info = { bcall = CFunc f; _ }; _ }, xs, _) when List.exists (fun p -> String.starts_with ~prefix:("snakehead::" ^ p) f) [ "min"; "max" ] ->
    first_of boxed_local xs
  | _ -> None

let boxed_by (s : stmt) =
  match s.s with
  | SetField _ | SetIndex _ | Return _ -> first_of boxed_local (stmt_exprs s)
  | Assign (v, x) when (match !cur_ranges with
      | Some r -> (match Ranges.local (Lazy.force r) v with Some { Ranges.held = Ranges.H64; _ } -> false | _ -> true)
      | None -> true) -> boxed_local x
  | _ -> None

(* Whether a loop over a range may give ints past the small ones, which its own step makes: from a small start and
   by a step of 32 bits it would have to run 2**30 times first. (@noalloc does not count them: SPEC.md 4.5.) *)
let range_makes (s : stmt) =
  match s.s, !cur_ranges with
  | ForRange (_, a, b, step, _), Some r when !Syntax.Int_mode.bigint ->
    let small x = Ranges.in_small (Ranges.of_expr (Lazy.force r) x) in
    (* (a loop does not count from there to the end of the small ints: not where the program's calls say that it begins beside it) *)
    let far x = !whole = None || Ranges.within (Syntax.Bigint.neg (Syntax.Bigint.pow2 61)) (Syntax.Bigint.pow2 61) (Ranges.of_expr (Lazy.force r) x) in
    not (small a && (small b || (Int64.abs step < 0x1_0000_0000L && far a)))
  | _ -> false

(* The type parameters in scope where a body is looked at. *)
let cur_tparams : Syntax.Ast.type_param list ref = ref []

(* An operation on values of a constrained type parameter gives a value of it (T: (int, str):
   a + b): it does what it does for each of the constraints. The checker allows one only where
   those are int, float, str and bool (Check.check_binop), and an int of it has no range. Read
   from the parameter as it is written, which the HIR keeps: a constraint under another name (an
   alias) is taken for a str, which always allocates. *)
let constrained_site at (t : ty) =
  match t with
  | TVar n ->
    let cs =
      match List.find_opt (fun (p : Syntax.Ast.type_param) -> p.tname = n) !cur_tparams with
      | Some { tbound = Some { desc = Syntax.Ast.Tuple cs; _ }; _ } ->
        List.map (fun (c : Syntax.Ast.expr) -> match c.desc with
            | Name ("int" | "float" | "bool" as t) -> t
            | Name n when n = Syntax.Read_params.numeric_mark -> "float"
            | _ -> "str") cs
      | _ -> [] in
    if List.mem "str" cs then Some (site at (Printf.sprintf "allocates a str where %s is str" n))
    else if !Syntax.Int_mode.bigint && (not !for_steps) && List.mem "int" cs then
      Some (site at (Printf.sprintf "makes an int that has no range where %s is int, which may be a big int, which allocates" n))
    else None
  | _ -> None

let aug_int_site (s : stmt) ty =
  if !for_steps || not (!Syntax.Int_mode.bigint && is_int_result ty) then None
  else
    let r = match !cur_ranges with
      | Some r -> Option.value (Ranges.aug (Lazy.force r) s) ~default:(Ranges.none "")
      | None -> Ranges.none "" in
    Option.map (site s.sloc) (big_range r)

let aug_site (s : stmt) ty = first (aug_unsafe s.sloc ty) (lazy (first (aug_int_site s ty) (lazy (constrained_site s.sloc ty))))

(* The methods the runtime calls on objects of the program's classes (as runtime_calls_raises):
   __eq__ of a comparison, of a list's search, and with __hash__ of a dict's or a set's keys. The
   operations that make a str or a set call __str__ or allocate themselves. *)
let dunders_unsafe at names (classes : cls list) =
  first_of (fun c -> first_of (fun n ->
      first_of (function Callgraph.V m | Callgraph.M m -> meth_unsafe at m | Callgraph.F _ | Callgraph.S _ -> None) (runtime_dunder c n)) names)
    classes

let runtime_calls_unsafe (e : expr) : unsafe option =
  let runs names (x : expr) = dunders_unsafe e.loc names (classes_for names x.ty) in
  let hashed (t : ty) = match t with TDict _ | TDictView _ | TSet _ | TFrozenSet _ -> true | _ -> false in
  match e.e with
  | Compare (op, a, _) -> first (runs (compare_dunders op a) a) (lazy (dunders_unsafe e.loc [ "__hash__" ] (hashed_in a.ty)))
  | Chain (xs, ops) -> first_of (fun (x : expr) -> first (runs (chain_dunders ops) x) (lazy (dunders_unsafe e.loc [ "__hash__" ] (hashed_in x.ty)))) xs
  | Index (({ ty = TDict _; _ }), k) -> runs key_dunders k
  | Call (Builtin { bk = Contains _ | Hash _; _ }, xs, _) -> first_of (runs key_dunders) xs
  | Call (Builtin { info = { bcall = CMethod n; _ }; _ }, r :: k :: _, _) when hashed r.ty || List.mem n [ "index"; "count"; "remove"; "contains" ] ->
    runs key_dunders k
  | Call (Builtin { info = { bcall = CFunc ("snakehead::py_contains" | "snakehead::py_remove" | "snakehead::py_index" | "snakehead::py_count"); _ }; _ }, r :: _, _) ->
    runs [ "__eq__" ] r
  | _ -> None

(* `E & m` of a constant m from 0 to 2**64 - 1, and `E % 2**k`: only E's low 64 bits are read (Lexpr.low_mask), so what + - * & | ^
   and a shift by a constant make on the way is no int. The operands that are computed as they are. Asked by the lowering's
   own round alone (allocations_again), as the claims go by the ranges *)
let low_operands (e : expr) =
  let constant (m : expr) = if Types.int_folded m then Types.const_big m else None in
  let rec leaves (x : expr) = match x.e with
    | _ when Types.int_folded x -> []
    | Arith (Syntax.Ast.(Add | Sub | Mult | BitAnd | BitOr | BitXor), a, b) when x.ty = TInt && a.ty = TInt && b.ty = TInt -> leaves a @ leaves b
    | Arith (Syntax.Ast.LShift, a, n) when x.ty = TInt && a.ty = TInt && (match Types.const_value n with Some k -> Types.const_exact n && Int64.compare k 0L >= 0 | None -> false) -> leaves a
    | Neg a when x.ty = TInt && a.ty = TInt -> leaves a
    | _ -> [ x ] in
  let module B = Syntax.Bigint in
  let masks m = B.sign m >= 0 && B.compare m (B.pow2 64) < 0 in
  if !whole = None || e.ty <> TInt || Types.int_folded e || arith_tested e then None
  else match e.e with
    | Arith (Syntax.Ast.BitAnd, a, b) when a.ty = TInt && b.ty = TInt -> (
      match (constant a, constant b) with
      | None, Some m when masks m -> Some (leaves a)
      | Some m, None when masks m -> Some (leaves b)
      | _ -> None)
    | Arith (Syntax.Ast.Mod, a, b) when a.ty = TInt && b.ty = TInt -> (
      match constant b with
      | Some m when B.sign m > 0 && B.is_zero (B.logand m (B.pred m)) && masks (B.pred m) -> Some (leaves a)
      | _ -> None)
    | _ -> None

let rec printed_plainly (t : ty) =
  match t with
  | TInt | TFloat | TBool | TStr | TNone | TFixed _ | TEnum _ -> true
  | TLiteral (t, _) -> printed_plainly t
  | _ -> false

let rec boxed_anew (t : ty) =
  match t with
  | TTuple _ | TList (TTuple _) | TFunc _ | TGen _ | TIter _ -> true
  | TUnion ts -> List.exists boxed_anew ts
  | _ -> false

let rec expr_unsafe (e : expr) : unsafe option =
  first (expr_unsafe_ e) (lazy (first (runtime_calls_unsafe e) (lazy (match e.e with
      | Arith _ | Neg _ -> first (big_int_site e) (lazy (constrained_site e.loc e.ty))
      | _ -> first (boxed_in e) (lazy (big_int_site e))))))

and expr_unsafe_ (e : expr) : unsafe option =
  let here why = Option.map (site e.loc) why in
  let subs xs = first_of expr_unsafe xs in
  match e.e with
  (* executor.submit(f, ...): f is named, not made into a function value; the job is the allocation *)
  | Call ((Builtin { bk = JobSubmit; _ } as c), ex :: { e = FuncRef _; _ } :: xs, order) ->
    expr_unsafe_ { e with e = Call (c, ex :: xs, order) }
  | Call (c, xs, _) ->
    first (subs (Host_spans.evaluated c xs)) (lazy (
      match c with
      (* numbers, strs and Enum members are written as they are; the text of anything else may be made first *)
      | Builtin { bk = Print _; _ } when List.exists (fun (x : expr) -> not (printed_plainly x.ty)) xs -> here (Some "makes the text it prints, which allocates")
      (* (what dynamic code makes an object of, to store as Any: Lexpr.box_value) *)
      | Builtin { bk = AnyBox; _ } when List.exists (fun (x : expr) -> boxed_anew x.ty) xs ->
        here (Some "makes an object of what it stores as Any, which allocates")
      | Builtin b -> here b.info.balloc
      | Func { generator = Some _; _ } | Generic ({ generator = Some _; _ }, _) -> here (Some "creates a generator, which allocates its frame")
      | Func { extern = Some { reenters = true; _ }; name; _ } ->
        here (Some (Printf.sprintf "calls the host function %s, which can re-enter script code" name))
      | Func { extern = Some { allocates = true; _ }; name; _ } ->
        here (Some (Printf.sprintf "calls the host function %s, which allocates (@allocates)" name))
      | Func { extern = Some _; fsig = { ret = TStr; _ }; name; _ } ->
        here (Some (Printf.sprintf "calls the host function %s, whose str result is copied into a new str" name))
      | Func f | Generic (f, _) -> Option.map (via e.loc f.name) (func_site f)
      (* a host class's method (SPEC.md 5.2 B17, B18): what its stub says, then the overrides
         of a virtual one *)
      | Method ({ mhost = Some { allocates = true; _ }; _ } as m) ->
        here (Some (Printf.sprintf "calls the host method %s, which allocates (@allocates)" (meth_name m)))
      | Method ({ mhost = Some _; mvirtual = false; msig = { ret = TStr; _ }; _ } as m) ->
        here (Some (Printf.sprintf "calls the host method %s, whose str result is copied into a new str" (meth_name m)))
      | Method m | GenericMethod (m, _) | Super m -> meth_unsafe e.loc m
      | Ctor (c, site) when not c.value && not (Escape.is_frame site) ->
        here (Some (match Escape.heap_reason site with
            | Some why -> Printf.sprintf "allocates a %s object (%s)" c.cname why
            | None -> Printf.sprintf "allocates a %s object" c.cname))
      | Ctor (c, _) -> first (dc_ctor_unsafe e.loc c) (lazy (Option.bind (ctor_meth c) (meth_unsafe e.loc)))))
  | ListLit xs -> first (subs xs) (lazy (here (Some "allocates a list")))
  | Pack items -> first (subs (List.map fst items)) (lazy (here (Some "allocates the tuple of *args")))
  | Format parts ->
    first (subs (List.filter_map (function FLit _ -> None | FValue x | FFixed (x, _) -> Some x) parts))
      (lazy (here (Some "allocates a str")))
  | Arith (_, a, b) ->
    first (subs (Option.value (low_operands e) ~default:[ a; b ])) (lazy (here (operator_makes e.ty)))
  | Index (a, b) -> first (subs [ a; b ]) (lazy (here (if a.ty = TStr then Some "allocates a str" else None)))
  | Operator (_, _, m, a, b) -> first (subs [ a; b ]) (lazy (meth_unsafe e.loc m))
  | Closure _ | FuncRef _ | GenericRef _ -> here (Some "makes a function value, which allocates")
  | BoundMethod (x, _) -> first (expr_unsafe x) (lazy (here (Some "makes a function value, which allocates")))
  | CallValue (c, xs, order) -> first (subs (c :: List.map (List.nth xs) order)) (lazy (here (Some "calls a function value, which may do anything")))
  | Comp (b, _) -> block_unsafe b
  (* (no `_`: a new form must be judged here) *)
  | Int _ | BigInt _ | Float _ | Bool _ | Str _ | Bytes _ | None_ | EnumMember _ | TypeRef _ | TypeOf _ | Local _ | Const _ | Self | Field _
  | HasField _ | Neg _ | Not _ | Compare _ | Chain _ | And _ | Or _ | IfExp _ | Truth _ | IsNone _ | TupleLit _ | ToFloat _ | Widen _
  | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | IsInstance _ | InstanceOf _ | NarrowedAs _ | NotNone _ -> subs (children e)

and block_unsafe body = first_of stmt_unsafe body

and stmt_unsafe (s : stmt) =
  match s.s with
  | Raise (x, _) ->
    (* the path that raises: what it allocates (the exception, its arguments) does not count, as
       for an operation that raises (SPEC.md 4.5, @noalloc); what is not an allocation still does:
       a host function that can re-enter script code, a function value's call *)
    let not_allocation (u : unsafe) =
      let has part =
        let n = String.length part and m = String.length u.root in
        let rec at i = i + n <= m && (String.sub u.root i n = part || at (i + 1)) in
        at 0
      in
      has "re-enter" || has "may do anything"
    in
    Option.bind x (fun x -> first_of (fun y -> Option.bind (expr_unsafe y) (fun u -> if not_allocation u then Some u else None)) (children x))
  | _ ->
    first (first (first_of expr_unsafe (stmt_exprs s)) (lazy (boxed_by s))) (lazy (
      match s.s with
      | AugLocal (v, _, _) -> aug_site s v.vty
      | AugField (_, _, f, _, _) -> aug_site s f.fty
      | AugIndex (l, k, _, _) -> (
        match l.ty with
        | TList t -> aug_site s t
        | TDict (_, t) -> first (dunders_unsafe s.sloc key_dunders (classes_in k.ty)) (lazy (aug_site s t))
        | _ -> None)
      | SetIndex ({ ty = TDict _; _ }, k, _) -> dunders_unsafe s.sloc key_dunders (classes_in k.ty)
      (* an iterator's own code runs at each item (a built-in's: what makes it says) *)
      | ForIter (_, g, _) when (match g.e with Call (Builtin _, _, _) -> false | _ -> true) ->
        Some (site s.sloc "resumes a generator, which may do anything")
      | With (_, _, enter, exit, body) ->
        first (first (meth_unsafe s.sloc enter) (lazy (first (meth_unsafe s.sloc exit) (lazy (Option.bind (exit_truth exit) expr_unsafe))))) (lazy (block_unsafe body))
      | BaseInit (m, _, _) ->
        (* a dataclass's generated __init__: what its fields' factories allocate, then its __post_init__ *)
        first (meth_unsafe s.sloc m) (lazy (if is_dinit m then Option.bind (base_init_runs m) (meth_unsafe s.sloc) else None))
      | _ -> first_of block_unsafe (stmt_blocks s)))

(* The @noalloc claims: each claimed function (and every override of a claimed method, which a
   call may dispatch to, SPEC.md 4.5) must have no site that allocates. *)
let check_noalloc funcs meths =
  let fail name (claim : loc) (u : unsafe) =
    Syntax.Diag.error u.at "%s is claimed @noalloc (line %d), but this %s" name claim.line (describe u)
  in
  List.iter (fun (f : func) -> enter_mod f.fmod;
      match f.noalloc with
      | Some claim when f.generator <> None ->
        Syntax.Diag.error claim "a generator cannot be @noalloc: calling it allocates its frame"
      | Some claim -> Option.iter (fail f.name claim) f.unsafe
      | None -> ()) funcs;
  List.iter (fun (m : meth) -> enter_mod m.mcls.cmod;
      match m.mnoalloc with
      | Some claim ->
        Option.iter (fail (meth_name m) claim) m.munsafe;
        List.iter (fun (o : meth) -> enter_mod o.mcls.cmod;
            Option.iter (fun (u : unsafe) ->
                Syntax.Diag.error u.at "%s overrides %s, which is claimed @noalloc (line %d), but this %s"
                  (meth_name o) (meth_name m) claim.line (describe u)) o.munsafe) (all_overrides m)
      | None -> ()) meths

(* -- @noraise (SPEC.md 4.5) ---------------------------------------------------------------- *)

(* What a @noraise claim covers of a raise set: all of it but RecursionError, which every call of
   the program's code may raise (4.3, counts_func). Decision 4, option (a): the claim does
   not cover it, as it does not cover the interrupt checks (4.6: nor their KeyboardInterrupt, 4.5
   "judged on the shipping build's shape"); one that leaves a @noraise function is reported by
   the host that could not propagate it (4.8). Nor the texts' two (unwritten, too_long). *)
let claimed_raises rs = List.filter (fun c -> not (List.memq c counted_raises)) rs

let class_names (cs : cls list) = String.concat ", " (List.map (fun (c : cls) -> c.cname) cs)

(* The first site found in a function's body for some of its classes, by function and classes;
   and the functions being searched (a call back into one of them names the call alone). One
   program's, from claims_and_rules on. *)
let raise_sites : (string, unsafe option) Hashtbl.t = Hashtbl.create 64
let raise_busy : (string, unit) Hashtbl.t = Hashtbl.create 8

(* What a statement's own operation raises (not its expressions' or its blocks'): as stmt_raises
   counts it. *)
let stmt_own_raises (s : stmt) =
  union (stmt_op_raises s)
    (match s.s with
     | Raise (Some { ty = TClass c; _ }, _) | Raise (None, Some { vty = TClass c; _ }) -> [ c ]
     | Raise (None, None) -> [ Exceptions.base_exc ]
     | ForIter (_, g, _) | YieldFrom (g, _) -> resumed_raises g
     | Yield (_, Some v) when not (holds_none v.vty) -> [ Exceptions.type_error ]
     | Await (w, _) -> (
       match w.ty with TCoro _ -> resumed_raises w | _ -> union !any_generator_raises (host_exceptions ()))
     | With (_, _, enter, exit, _) -> union (callee_raises (Method enter)) (exit_raises exit)
     | BaseInit (m, _, _) -> (match base_init_runs m with Some r -> r.mraises | None -> [])
     | _ -> [])

(* What relations would have to prove for the operation not to raise one of [cs] (Relations):
   the inequality missing for an index, or that a divisor is not 0, a count not negative *)
let missing_index (l : expr) cs =
  match (l.ty, Relations.index l) with
  | (TList _ | TStr | TBytes | TByteArray | TTupleOf _), Relations.Kept why when why <> Relations.not_analysed && List.memq Exceptions.index_error cs -> ": " ^ why
  | _ -> ""

let missing_operand (op : Syntax.Ast.binop) (b : expr) cs =
  let quoted () = (Option.value (Hashtbl.find_opt mod_texts !cur_mod) ~default:(fun _ -> "the operand")) b.loc in
  match op with
  | Div | FloorDiv | Mod when List.memq Exceptions.zero_division cs -> Printf.sprintf ": `%s != 0` is not proven" (quoted ())
  | LShift | RShift when List.memq Exceptions.value_error cs -> Printf.sprintf ": `%s >= 0` is not proven" (quoted ())
  | _ -> ""

(* The first site of [body], in source order, that one of the classes [want] may leave [body]
   from (not caught by a try around it inside [body]), with the call path down to the operation
   or raise statement that raises it. *)
let rec block_raise_site want body = if want = [] then None else first_of (stmt_raise_site want) body

and stmt_raise_site want (s : stmt) =
  match s.s with
  | Try (b, hs, o, f) ->
    let uncaught = List.filter (fun c -> not (List.exists (fun h -> handles h c) hs)) want in
    first (block_raise_site uncaught b) (lazy (first_of (block_raise_site want) (List.filter_map (fun h -> if idle_handler (block_raises b) h then None else Some h.hbody) hs @ [ o; f ])))
  | _ ->
    first (first_of (expr_raise_site want) (stmt_exprs s)) (lazy (
        match List.filter (fun c -> List.memq c want) (stmt_own_raises s) with
        | [] -> first_of (block_raise_site want) (stmt_blocks s)
        | cs ->
          let what = match s.s with Raise _ -> "raises " | ForIter _ | YieldFrom _ -> "resumes a generator, which may raise " | _ -> "may raise " in
          let missing = match s.s with
            | SetIndex (l, _, _) -> missing_index l cs
            | AugIndex (l, _, op, x) -> (match missing_index l cs with "" -> missing_operand op x cs | w -> w)
            | AugLocal (_, op, x) | AugField (_, _, _, op, x) -> missing_operand op x cs
            | _ -> "" in
          Some (site s.sloc (what ^ class_names cs ^ missing))))

and expr_raise_site want (e : expr) =
  let keep rs = List.filter (fun c -> List.memq c want) rs in
  let here why cs = match keep cs with [] -> None | cs -> Some (site e.loc (why ^ class_names cs)) in
  match e.e with
  | Comp (b, _) -> block_raise_site want b
  | _ ->
    first (first_of (expr_raise_site want) (children e)) (lazy (
        let own = Option.map (fun (u : unsafe) ->
            let cs = keep (op_raises e) in
            { u with root = u.root ^ match e.e with Index (l, _) -> missing_index l cs | Arith (op, _, b) -> missing_operand op b cs | _ -> "" })
            (here "may raise " (union (op_raises e) (runtime_calls_raises e))) in
        first own (lazy (
            match e.e with
            | Call ((Builtin { bk = GenOp "throw"; _ } as t), [ _; { ty = TClass c; _ } ], _) -> here "may raise " (union (callee_raises t) [ c ])
            | Call (c, xs, _) when claimed_host c xs <> None ->
              (* the argument that may not fit, asked of the ranges of this function's ints too *)
              let m, xs = Option.get (claimed_host c xs) in
              let known x = match !cur_ranges with Some r -> Ranges.width (Ranges.of_expr (Lazy.force r) x) = Ranges.H64 | None -> false in
              List.find_map (fun ((p : param), x) ->
                  if fits_host ~known x then None
                  else here (Printf.sprintf "gives %s of the host method %s an int that may be past 64 bits, which raises " p.pname (meth_name m)) (host_own_raises m))
                (List.combine m.msig.params xs)
            | Call (c, xs, _) -> if call_cannot_raise c xs then None else callee_raise_site want e.loc c
            | Operator (_, _, m, _, _) -> callee_raise_site want e.loc (Method m)
            | CallValue (c, _, _) -> here "calls a function value, which may raise " (value_raises c.ty)
            | _ -> None))))

(* A call at [at] of [name] ([key]), whose raise set is [rs] and body [body]: where in the body
   the classes of [want] among [rs] come from. Of an int given to a host's method alone ([converted]),
   None where the ranges of [params] and the body show that each fits. *)
and body_raise_site want at name key ~in_mod params rs body =
  match List.filter (fun c -> List.memq c want) rs with
  | [] -> None
  | cs ->
    let k = key ^ ":" ^ class_names cs in
    let inner =
      match Hashtbl.find_opt raise_sites k with
      | Some r -> r
      | None when Hashtbl.mem raise_busy k -> None
      | None ->
        Hashtbl.replace raise_busy k ();
        (* (its sites quote its own module's source) *)
        let caller = !cur_mod in
        cur_mod := in_mod;
        let r = Fun.protect ~finally:(fun () -> cur_mod := caller) (fun () -> with_ranges params body (fun () -> block_raise_site cs body)) in
        Hashtbl.remove raise_busy k;
        (* (None inside a cycle may be another's still being searched) *)
        if r <> None || Hashtbl.length raise_busy = 0 then Hashtbl.replace raise_sites k r;
        r in
    match inner with
    | Some u -> Some (via at name u)
    | None when List.for_all (fun c -> c == converted) cs -> None
    | None -> Some (site at (Printf.sprintf "calls %s, which may raise %s" name (class_names cs)))

and meth_raise_site want at (m : meth) =
  match m.mhost with
  | Some _ ->
    (match List.filter (fun c -> List.memq c want) (host_own_raises m) with
     | [] -> None
     | cs -> Some (site at (Printf.sprintf "calls the host method %s, which may raise %s" (meth_name m) (class_names cs))))
  | None -> body_raise_site want at (meth_name m) (meth_key m) ~in_mod:m.mcls.cmod m.msig.params m.mraises m.mbody

and callee_raise_site want at (c : callee) =
  match c with
  | Func ({ extern = None; generator = None; _ } as f) | Generic (({ extern = None; generator = None; _ } as f), _) ->
    body_raise_site want at f.name (func_key f) ~in_mod:f.fmod f.fsig.params f.raises f.body
  | Func ({ extern = Some _; _ } as f) | Generic (({ extern = Some _; _ } as f), _) -> (
    match List.filter (fun c -> List.memq c want) (callee_raises c) with
    | [] -> None
    | cs -> Some (site at (Printf.sprintf "calls the host function %s, which may raise %s" f.name (class_names cs))))
  | Method m ->
    first (meth_raise_site want at m) (lazy (first (first_of (meth_raise_site want at) (all_overrides m)) (lazy (
        (* a default __format__ or __str__: what it runs *)
        first_of (function Callgraph.V r when r != m -> callee_raise_site want at (Method r) | _ -> None) (default_runs m)))))
  | GenericMethod (m, _) | Super m -> meth_raise_site want at m
  | Ctor (k, _) -> Option.bind (ctor_meth k) (meth_raise_site want at)
  | _ -> (
    match List.filter (fun c -> List.memq c want) (callee_raises c) with
    | [] -> None
    | cs -> Some (site at ("may raise " ^ class_names cs)))

(* What breaks a @noraise claim of a body whose raise set is [raises], if anything does *)
let broken_claim loc params raises body =
  match List.partition (fun c -> c == converted) (claimed_raises raises) with
  | [], [] -> None
  | _ :: _, [] -> with_ranges params body (fun () -> block_raise_site [ converted ] body)
  | _, cs -> Some (match block_raise_site cs body with Some u -> u | None -> site loc ("may raise " ^ class_names cs))

(* The @noraise claims: no exception but RecursionError leaves a claimed function, nor any
   override of a claimed method. The error names the first site and the call path down to what
   raises. *)
let check_noraise funcs meths =
  let check what (claim : loc) loc params raises body =
    Option.iter (fun (u : unsafe) -> Syntax.Diag.error u.at "%s (line %d), but this %s" what claim.line (describe u))
      (broken_claim loc params raises body)
  in
  List.iter (fun (f : func) -> enter_mod f.fmod;
      Option.iter (fun claim -> check (f.name ^ " is claimed @noraise") claim f.floc_ f.fsig.params f.raises f.body) f.noraise) funcs;
  List.iter (fun (m : meth) -> enter_mod m.mcls.cmod;
      Option.iter (fun claim ->
          check (meth_name m ^ " is claimed @noraise") claim m.mloc m.msig.params m.mraises m.mbody;
          List.iter (fun (o : meth) -> enter_mod o.mcls.cmod;
              check (Printf.sprintf "%s overrides %s, which is claimed @noraise" (meth_name o) (meth_name m)) claim o.mloc o.msig.params o.mraises o.mbody)
            (all_overrides m)) m.mnoraise) meths

(* -- the call graph's edges (Callgraph) -------------------------------------------- *)

let body_of = function Callgraph.F (f : func) -> f.body | M (m : meth) -> m.mbody | V _ | S _ -> []

(* A method and every method that overrides it, directly or not, as nodes; kept per method
   for one analysis (a base class's method may have hundreds of overrides, called from as
   many functions). *)
let overrides_cache : (Callgraph.key, Callgraph.node list) Hashtbl.t = Hashtbl.create 64

let with_overrides (m : meth) =
  let k = Callgraph.key_of (M m) in
  match Hashtbl.find_opt overrides_cache k with
  | Some ns -> ns
  | None ->
    let seen = Hashtbl.create 8 and out = ref [] in
    let rec go (m : meth) =
      let k = Callgraph.key_of (M m) in
      if not (Hashtbl.mem seen k) then begin
        Hashtbl.replace seen k ();
        out := Callgraph.M m :: !out;
        List.iter go m.moverrides
      end in
    go m;
    let ns = List.rev !out in
    Hashtbl.replace overrides_cache k ns;
    ns

(* The recursion test's nodes for callees that are not one function (Callgraph.S), by number:
   what next(), send(), throw() and close() of a generator known only by its type may run (any
   generator, and the function of any map() or filter() iterator); what a loop over an iterator
   known only by its type may run (the function of a map() or filter() iterator: CPython 3.14
   does not count a generator resumed by a loop or by `yield from` as a call, so neither does
   the test; 3.12 does); what a host function that re-enters script code may run (an override
   of a host class's virtual method, a function value passed to the host); and from
   [first_value] on, one per function type called as a value: any function value of a type
   that matches it (ty_match), as for its raise set (fn_raises). *)
let resumed_by_call = 0
let resumed_by_loop = 1
let host_reentry = 2
let first_value = 3

(* A generator made by this very call: what resuming it runs is the call's callee. *)
let direct_generator (g : expr) =
  match g.e with Call ((Func { generator = Some _; _ } | Generic ({ generator = Some _; _ }, _)), _, _) -> true | _ -> false

(* The nodes of what the runtime runs of the program's for an operation on a value of a type: by the operation's methods, whether the
   text is repr()'s, and the type. A body then has an edge to one node, and not to the methods of each class that the value may hold, of
   which a tree of many classes has hundreds: [Callgraph.S]'s from [first_group] on, whose edges go there. [of_class]: those of
   one class and method; None: there are none. *)
let first_group = 1 lsl 28
type groups = { nodes_of : string list -> repr:bool -> ty -> Callgraph.node option; nodes_of_class : cls -> string -> Callgraph.node list; group : int -> Callgraph.node list }
let groups (of_class : cls -> string -> Callgraph.node list) =
  let known : (string list * bool * int, ty * Callgraph.node option) Hashtbl.t = Hashtbl.create 256 in
  let lists : (int, Callgraph.node list) Hashtbl.t = Hashtbl.create 256 in
  let classes : (string * string, cls * Callgraph.node list) Hashtbl.t = Hashtbl.create 256 in
  let group_of l = let k = first_group + Hashtbl.length lists in Hashtbl.replace lists k l; Callgraph.S k in
  (* (a class's too, which many types may hold) *)
  let class_nodes (c : cls) name =
    match List.find_opt (fun (d, _) -> d == c) (Hashtbl.find_all classes (c.cname, name)) with
    | Some (_, l) -> l
    | None ->
      let l = match of_class c name with [] | [ _ ] as l -> l | l -> [ group_of l ] in
      Hashtbl.add classes (c.cname, name) (c, l);
      l in
  let of_type names ~repr t =
    (if List.mem "__repr__" names then List.map (fun f -> Callgraph.F f) (enum_texts ~repr t) else [])
    @ List.concat_map (fun c -> List.concat_map (class_nodes c) names) (classes_for names t) in
  let nodes_of names ~repr t =
    let key = (names, repr, Types.shape 3 t) in
    match List.find_opt (fun (u, _) -> u == t || equal_ty u t) (Hashtbl.find_all known key) with
    | Some (_, n) -> n
    | None ->
      let n = match of_type names ~repr t with
        | [] -> None
        | l -> Some (group_of l) in
      Hashtbl.add known key (t, n);
      n in
  { nodes_of; nodes_of_class = class_nodes; group = (fun k -> Option.value (Hashtbl.find_opt lists k) ~default:[]) }

(* ... without a node for them: the methods, and those that a dataclass generates *)
let run_by_runtime names ~repr t =
  (if List.mem "__repr__" names then List.map (fun f -> Callgraph.F f) (enum_texts ~repr t) else [])
  @ List.concat_map (fun c -> List.concat_map (runtime_runs c) names) (classes_for names t)

(* What a generated method runs on the fields of its class: the same method of each object the
   fields may hold, and for __eq__ the __hash__ of the keys it looks up. *)
let generated_callees groups n =
  let c, name = Hashtbl.find generated_of n in
  let runs (f : field) =
    Option.to_list (groups.nodes_of [ name ] ~repr:true f.fty)
    @ (if name = "__eq__" then List.concat_map (fun k -> groups.nodes_of_class k "__hash__") (hashed_in f.fty) else []) in
  List.concat_map runs (generic_of c).dfields

(* What a body calls, for the recursion test: the functions and methods its calls run (a
   method call as a virtual call: the method and its overrides), a constructor's __init__ (or
   the __post_init__ of a generated one), operators' methods, the __init__ super().__init__()
   runs, a with's __enter__ and __exit__, the methods the runtime calls on the objects it
   prints, formats, compares or hashes, and the synthetic nodes above: a call of a function
   value ([value] of its type), a function value passed to a built-in or to the host (which
   may call it), a generator resumed by next() or a loop, a host function that re-enters. *)
let calls_of ?(logged = true) ?groups ?(direct = fun (_ : var) -> None) ?lends ~(value : ty -> Callgraph.node) body =
  let acc = ref [] in
  let add n = acc := n :: !acc in
  let runtime ?(repr = false) names (x : expr) = match groups with
    | Some g -> Option.iter add (g.nodes_of names ~repr x.ty)
    | None -> List.iter add (run_by_runtime names ~repr x.ty) in
  let text ?repr = runtime ?repr [ "__str__"; "__repr__"; "__format__" ] and keys = runtime [ "__eq__"; "__hash__" ] in
  let callbacks = List.iter (fun (x : expr) -> match x.ty with TFunc _ -> add (value x.ty) | _ -> ()) in
  (* A function value given to a function that calls it through its parameter: what that call runs, as an edge from
     here, where [lends] says that a call of the parameter adds none. (The value was made by, or lent to, a call
     still under way below: a recursion without end repeats one of these functions, with that edge as with the
     other; and one that lends on what it was lent leaves it to whoever lent it.) *)
  let given_out = lends <> None and lends = Option.value lends ~default:(fun _ -> false) in
  let rec lent (x : expr) = match x.ty, x.e with
    | _ when not given_out -> ()   (* (a call of a parameter adds its own) *)
    | _, Widen y -> lent y
    | (TFunc _ | TOptional (TFunc _)), (Closure f | FuncRef f | GenericRef (f, _)) -> add (F f)
    | (TFunc _ | TOptional (TFunc _)), BoundMethod (_, m) -> add (V m)
    | (TFunc _ | TOptional (TFunc _)), Local v when lends v -> ()
    | (TFunc _ | TOptional (TFunc _) as t), Local v -> (match direct v with Some f -> add (F f) | None -> add (value (match t with TOptional t -> t | t -> t)))
    | TFunc _, _ -> add (value x.ty)
    | TOptional (TFunc _ as t), None_ -> ignore t
    | TOptional (TFunc _ as t), _ -> add (value t)
    | _ -> () in
  let rec e (x : expr) =
    (match x.e with
     | Call ((Func f | Generic (f, _)), xs, _) -> (
       match f.extern with
       | None -> add (F f); List.iter lent xs
       | Some ext -> if ext.reenters || Ffi.wrapper_calls_back ext.cpp then add (S host_reentry))
     | Call ((Method m | GenericMethod (m, _)), _, _) -> add (V m)
     | Call (Super m, _, _) -> add (M m)
     | Call (Ctor (c, _), _, _) -> Option.iter (fun m -> add (M m)) (ctor_meth c)
     | Call (Builtin { bk = GenOp _; _ }, _, _) -> add (S resumed_by_call)
     (* gc.collect() and gc.freeze(): the cleanups of the generators that it finds dropped *)
     | Call (Builtin { info = { bcall = CFunc ("snakehead::heap::collect" | "snakehead::heap::freeze"); _ }; _ }, _, _) -> add (S resumed_by_call)
      | Call (Builtin b, _, _) when Builtin_facts.logs b && not logged -> ()
      (* ffi.release: a destructor, which may call the program as any C function *)
      | Call (Builtin { info = { bcall = CFunc "snakehead::ffi::release"; _ }; _ }, _, _) -> if Ffi.may_call_back () then add (S host_reentry)
      | Call (Builtin b, xs, _) when Builtin_facts.shows b -> List.iter (text ~repr:(b.bk = ReprOf)) xs; List.iter (fun m -> add (V m)) (logged_texts b xs)
     | Call (Builtin _, _, _) when exception_texts x <> [] -> List.iter (fun m -> add (V m)) (exception_texts x)
     | Call (Builtin { info = { bcall = CFunc "snakehead::free_var"; _ }; _ }, _, _) -> ()   (* the test of a forward reference: calls nothing *)
     | Call (Builtin _, xs, _) -> callbacks xs; List.iter keys xs
     | Format ps -> List.iter (function FValue y | FFixed (y, _) -> text y | FLit _ -> ()) ps
     | Compare (op, a, _) -> runtime (compare_dunders op a) a
     | Chain (xs, ops) -> List.iter (runtime (chain_dunders ops)) xs
     | Index (({ ty = TDict _; _ }), k) -> keys k
     | Arith (_, ({ ty = TSet _ | TFrozenSet _ | TDict _; _ } as a), _) -> keys a
     | Operator (_, _, m, _, _) -> add (V m)
     | CallValue (c, _, _) -> (
       (* a nested function called by its name (in a closure, maybe through the test of a
          forward reference): that function, not every function value of its type *)
       let callee = match c.e with
         | Local v -> Some v
         | Call (Builtin { info = { bcall = CFunc "snakehead::free_var"; _ }; _ }, { e = Local v; _ } :: _, _) -> Some v
         | _ -> None in
       match Option.bind callee direct with
       | Some f -> add (F f)
       | None -> if not (match c.e with Local v -> lends v | _ -> false) then add (value c.ty));
     | _ -> ());
    (match x.e with CallValue (_, xs, _) -> List.iter lent xs | _ -> ());
    List.iter e (children x)
  in
  let rec st (s : stmt) =
    (match s.s with
     | BaseInit (m, _, _) -> Option.iter (fun r -> add (M r)) (base_init_runs m)
     | With (_, _, enter, exit, _) -> add (V enter); add (V exit)
     | (ForIter (_, g, _) | YieldFrom (g, _)) when not (direct_generator g) -> add (S resumed_by_loop)
     | (SetIndex (({ ty = TDict _; _ }), k, _) | AugIndex (({ ty = TDict _; _ }), k, _, _)) -> keys k
     | _ -> ());
    List.iter keys (combined_keys s);
    List.iter e (stmt_exprs s);
    List.iter (List.iter st) (sub_blocks s)
  in
  List.iter st body;
  !acc

(* What the effects of a body (block_raises, block_fails, block_unsafe) read of other
   functions and methods: every one whose raise set, fail flag or unsafe site they may
   look at, a method with its overrides (as a virtual call: Callgraph.dispatch; a superset is
   safe, it only evaluates a body again); and
   whether they read the program's shared sets, any_generator_raises and fn_raises (resuming
   a generator, a coroutine or a host awaitable, a generator operation, a call of a value). *)
let reads_of groups body =
  let acc = ref [] and shared = ref false and texts = ref [] in
  (* a default __format__'s __str__ too, and what a default __str__ runs, its __repr__ *)
  let rec runs m =
    Callgraph.V m :: List.concat_map (function Callgraph.V r when r != m -> runs r | n -> [ n ]) (default_runs m)
    @ (if is_default_text m then List.map (fun h -> Callgraph.V h) (generated_text_runs m.mcls) @ List.map (fun f -> Callgraph.F f) (enum_texts ~repr:true (TClass m.mcls)) else []) in
  let meth m =
    if not (is_default_text m) then acc := Callgraph.V m :: !acc
    else if not (List.memq m !texts) then (texts := m :: !texts; acc := runs m @ !acc) in
  (* the methods the runtime calls on the objects (runtime_calls_raises) *)
  let dunders ?(repr = false) names (x : expr) = Option.iter (fun n -> acc := n :: !acc) (groups.nodes_of names ~repr x.ty) in
  let rec e (x : expr) =
    (match x.e with
     | Call ((Func f | Generic (f, _)), _, _) -> acc := Callgraph.F f :: !acc
     | Call ((Method m | GenericMethod (m, _)), _, _) | Operator (_, _, m, _, _) -> meth m
     | Call (Super m, _, _) -> acc := Callgraph.M m :: !acc
     | Call (Ctor (c, _), _, _) -> Option.iter meth (ctor_meth c)
     | Call (Builtin { bk = GenOp _ | JobOp _; _ }, _, _) | CallValue _ -> shared := true
     | Call (Builtin b, xs, _) when Builtin_facts.shows b -> List.iter (dunders ~repr:(b.bk = ReprOf) text_dunders) xs; List.iter meth (logged_texts b xs)
     | Call (Builtin _, _, _) when exception_texts x <> [] -> List.iter meth (exception_texts x)
     | Call (Builtin _, xs, _) ->
       List.iter (fun (y : expr) -> dunders key_dunders y; match y.ty with TFunc _ -> shared := true | _ -> ()) xs
     | Format ps -> List.iter (function FValue y | FFixed (y, _) -> dunders text_dunders y | FLit _ -> ()) ps
     | Compare (op, a, _) -> dunders (compare_dunders op a) a
     | Chain (xs, ops) -> List.iter (dunders (chain_dunders ops)) xs
     | Index (({ ty = TDict _; _ }), k) -> dunders key_dunders k
     | Arith (_, ({ ty = TSet _ | TFrozenSet _ | TDict _; _ } as a), _) -> dunders key_dunders a
     | _ -> ());
    List.iter e (children x)
  in
  let rec st (s : stmt) =
    (match s.s with
     | ForIter _ | YieldFrom _ | Await _ -> shared := true
     | With (_, _, enter, exit, _) -> meth enter; meth exit
     | BaseInit (m, _, _) -> meth m; Option.iter meth (base_init_runs m)
     | SetIndex (({ ty = TDict _; _ }), k, _) | AugIndex (({ ty = TDict _; _ }), k, _, _) -> dunders key_dunders k
     | _ -> ());
    List.iter (dunders key_dunders) (combined_keys s);
    List.iter e (stmt_exprs s);
    List.iter (List.iter st) (sub_blocks s)
  in
  List.iter st body;
  (!acc, !shared)

let roots_of (p : program) = List.map (fun f -> Callgraph.F f) (program_funcs p) @ List.map (fun m -> Callgraph.M m) (program_meths p)
let counts_node = function Callgraph.F f -> counts_func f | M me -> counts_meth me | V _ | S _ -> false

(* What a function or a method raises by its body, as far as is known of what it calls, and whether it fails. [counted]: its depth is *)
let raised_by_node ~counted n =
  let of_ params body = with_ranges params body (fun () -> (block_raises body, block_fails body || counted)) in
  let counting r = if counted then union r [ Exceptions.recursion_error ] else r in
  match n with
  | Callgraph.F f ->
    enter_mod f.fmod;
    in_generator := f.generator <> None;
    let r, fl = of_ f.fsig.params f.body in
    let r = counting r in
    let r = if polls_at_entry_func f then union r [ Exceptions.keyboard_interrupt ] else r in
    ((if f.generator <> None then pep479 r else r), fl)
  | M me ->
    enter_mod me.mcls.cmod;
    in_generator := false;
    let r, fl = of_ me.msig.params me.mbody in
    let r = counting r in
    ((if polls_at_entry_meth me then union r [ Exceptions.keyboard_interrupt ] else r), fl)
  | V _ | S _ -> ([], false)

(* The function values that a body makes, with their types, and how much else in it the sets that all functions share are made of (a job, an
   iterator's function, a value the host is given): see raises_and_fails_anew *)
let values_made (body : stmt list) =
  let values = ref [] and others = ref 0 in
  let rec e (x : expr) =
    (match x.e with
     | Closure f | FuncRef f | GenericRef (f, _) -> values := (x.ty, Callgraph.F f) :: !values
     | BoundMethod (_, m) -> values := (x.ty, Callgraph.V m) :: !values
     | Call (Builtin { bk = IterOp ("map" | "filter") | JobSubmit; _ }, _, _) -> incr others
     | Call ((Func { extern = Some _; _ } | Generic ({ extern = Some _; _ }, _) | Method { mhost = Some _; _ }), _, _) -> incr others
     | Comp (b, _) -> List.iter st b
     | _ -> ());
    List.iter e (children x)
  and st (s : stmt) = List.iter e (stmt_exprs s); List.iter (List.iter st) (stmt_blocks s) in
  List.iter st body;
  (!values, !others)

(* What raises_and_fails_anew found last, before it is settled, and of what. Lifetime: one program *)
type last = {
  roots : Callgraph.node array; bodies : stmt list array; mutable found : (cls list * bool) array;
  mutable shared : cls list * cls list * (ty * cls list) list;   (* any_generator_raises, job_raises, fn_raises *)
  called_by : stmt list -> Callgraph.node list;
  graph : Callgraph.t; on_cycles : int array array -> bool array * bool array; cycles : bool array * bool array;   (* of the calls, and without the host's *)
  leaves_then : (string, unit) Hashtbl.t; standard_then : bool;
  resume : int list -> unit }   (* goes on with the fixed point where these have other bodies, which raise no more than they did *)
let found_last : last option ref = ref None
let found_now roots =
  Array.of_list (List.map (function Callgraph.F f -> (f.raises, f.fails) | M m -> (m.mraises, m.mfails) | V _ | S _ -> ([], false)) roots)

(* What the program's functions and methods may raise (the errors of their operations among
   them, by class), which are recursive, and which classes are made in two phases. Before the escape analysis, which reads
   the recursive ones. *)
let raises_and_fails_anew (p : program) =
  let funcs = program_funcs p and meths = program_meths p in
  Hashtbl.reset overrides_cache;
  Hashtbl.reset generated_nodes;
  Hashtbl.reset generated_of;
  Hashtbl.reset kept_enum_texts;
  texted_enums := List.concat_map (fun (m : module_) ->
      List.filter_map (function IEnum en when en.estr <> None || en.erepr <> None -> Some en | _ -> None) m.items) p.modules;
  note_held_texts (List.map (fun (f : func) -> f.body) funcs @ List.map (fun (m : meth) -> m.mbody) meths);
  let roots = roots_of p in
  (* the function values the program makes: their types, and what they may raise *)
  let value_sites = ref [] in
  (* the function types map() and filter() iterators call when they are resumed *)
  let iterator_fns = ref [] in
  (* the functions and methods whose raise sets those values' sets are made of *)
  let value_nodes = ref [] in
  (* what a call of each function value may run (its type, and the function or virtual call) *)
  let value_calls = ref [] in
  (* the functions submitted as jobs (job_raises is made of their raise sets) *)
  let job_fns = ref [] in
  (* the types of the function values passed to the host, which it may call back *)
  let host_fns = ref [] in
  let rec sites_e (x : expr) =
    (match x.e with
     | Call (Builtin { bk = IterOp ("map" | "filter"); _ }, f :: _, _) -> iterator_fns := f.ty :: !iterator_fns
     | Call (Builtin { bk = JobSubmit; _ }, _ :: { e = FuncRef f; _ } :: _, _) -> if not (List.memq f !job_fns) then job_fns := f :: !job_fns
     | Call ((Func { extern = Some _; _ } | Generic ({ extern = Some _; _ }, _) | Method { mhost = Some _; _ }), xs, _) ->
       List.iter (fun (a : expr) -> match a.ty with TFunc _ -> host_fns := a.ty :: !host_fns | _ -> ()) xs
     | _ -> ());
    (match x.e with
     | Closure f | FuncRef f | GenericRef (f, _) ->
       value_sites := (x.ty, fun () -> f.raises) :: !value_sites;
       value_nodes := Callgraph.F f :: !value_nodes;
       value_calls := (x.ty, Callgraph.F f) :: !value_calls
     | BoundMethod (_, m) ->
       value_sites := (x.ty, fun () -> callee_raises (Method m)) :: !value_sites;
       value_nodes := with_overrides m @ !value_nodes;
       value_calls := (x.ty, Callgraph.V m) :: !value_calls
     | Comp (b, _) -> List.iter sites_s b   (* a comprehension's loops *)
     | _ -> ());
    List.iter sites_e (children x)
  and sites_s (s : stmt) = List.iter sites_e (stmt_exprs s); List.iter (List.iter sites_s) (stmt_blocks s) in
  List.iter (fun (f : func) -> List.iter sites_s f.body) funcs;
  List.iter (fun (me : meth) -> List.iter sites_s me.mbody) meths;
  (* functions on a cycle of the call graph count their depth (4.3): a callee is what a call
     runs, the host's not among them but what the host may call back; one Tarjan pass over the
     graph of all of them, with a node for each callee that is not one function (calls_of) *)
  let value_types = Hashtbl.create 8 and value_keys = Hashtbl.create 8 and next_value = ref first_value in
  let value (t : ty) =
    let key = Types.shape 3 t in
    match List.find_opt (fun k -> equal_ty t (Hashtbl.find value_types k)) (Hashtbl.find_all value_keys key) with
    | Some k -> Callgraph.S k
    | None -> let k = !next_value in incr next_value; Hashtbl.replace value_types k t; Hashtbl.add value_keys key k; S k in
  let iterator_values () = List.map value (List.rev !iterator_fns) in
  (* the locals that only ever hold one nested function (its def, assigned once): a call of one
     runs that function (calls_of) *)
  let assigns = Hashtbl.create 16 and defs = Hashtbl.create 16 in
  let rec def_s (s : stmt) =
    (match s.s with
     | Assign (v, { e = Closure f; _ }) -> Hashtbl.replace defs v.vid f; Hashtbl.replace assigns v.vid (1 + Option.value (Hashtbl.find_opt assigns v.vid) ~default:0)
     | Assign (v, _) | AugLocal (v, _, _) -> Hashtbl.replace assigns v.vid 2
     | Unpack (vs, _) -> List.iter (fun (v : var) -> Hashtbl.replace assigns v.vid 2) vs
     | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> Hashtbl.replace assigns v.vid 2
     | With (_, Some v, _, _, _) -> Hashtbl.replace assigns v.vid 2
     | Try (_, hs, _, _) -> List.iter (fun h -> Option.iter (fun (v : var) -> Hashtbl.replace assigns v.vid 2) h.hvar) hs
     | _ -> ());
    List.iter (List.iter def_s) (sub_blocks s) in
  List.iter (fun (f : func) -> List.iter def_s f.body) funcs;
  List.iter (fun (me : meth) -> List.iter def_s me.mbody) meths;
  let direct (v : var) = if v.vglobal = None && Hashtbl.find_opt assigns v.vid = Some 1 then Hashtbl.find_opt defs v.vid else None in
  Closure_frames.find_lending p;
  (* (a function value the host has may come back as an argument of a function's, from no call of the program's) *)
  let lends (v : var) = !host_fns = [] && Hashtbl.mem Closure_frames.lending v.vid && not (v.boxed || Hashtbl.mem assigns v.vid) in
  let called = lazy (Types.by_function (List.rev !value_calls)) in
  let run = groups runtime_runs in
  let called_by = calls_of ~groups:run ~direct ~lends ~value in
  let calls = Callgraph.build ~reach:true roots (fun _ n ->
      match n with
      | S k when k >= first_group -> run.group k
      | V m -> M m :: List.map (fun o -> Callgraph.V o) m.moverrides   (* each override, and theirs *)
      (* a default __str__ (Hir.cls.dstr) runs __repr__, the class's or the one @dataclass
         generates (print(x) of a dataclass on a cycle reached its repr only so); a
         default __format__, __str__ *)
      | M m when is_default_text m -> (
        match m.mcls.dstr with
        | Some d when d == m -> runtime_runs m.mcls "__repr__"
        | _ -> (match str_method m.mcls with Some s -> [ Callgraph.V s ] | None -> []))
      | F _ | M _ -> called_by (body_of n)
      | S k when k < 0 -> generated_callees run k
      | S k when k = resumed_by_call ->
        List.filter_map (fun (f : func) -> if f.generator <> None then Some (Callgraph.F f) else None) funcs @ iterator_values ()
      | S k when k = resumed_by_loop -> iterator_values ()
      | S k when k = host_reentry ->
        List.filter_map (fun (o : meth) ->
            match Option.bind o.mcls.base (fun b -> plain_method b o.mname) with
            | Some bm when bm.mcls.chost <> None -> Some (Callgraph.V o)
            | _ -> None) meths
        @ List.map value (List.rev !host_fns)
        (* what C calls: the functions of extern "Python" (snakehead.ffi) *)
        @ List.filter_map (fun (f : func) ->
            if Ffi.called_by_c f.fmod f.name then Some (Callgraph.F f) else None) funcs
      | S k ->
        let t = Hashtbl.find value_types k in
        Types.matching (Lazy.force called) t) in
  (* a module's initialisation runs once (snk_h_done is set before its top runs): the call an
     import's marker makes is no recursion, though the modules of an import cycle call
     each other's *)
  let inits = Hashtbl.fold (fun _ (f : func) acc -> f :: acc) Context.mod_inits [] in
  let is_init i = match calls.nodes.(i) with Callgraph.F f -> List.memq f inits | _ -> false in
  let on_cycles succ =
    let rsucc = Array.map (fun s -> Array.of_list (List.filter (fun j -> not (is_init j)) (Array.to_list s))) succ in
    let script_succ = Array.mapi (fun i s -> match calls.nodes.(i) with Callgraph.S k when k = host_reentry -> [||] | _ -> s) rsucc in
    (Callgraph.on_cycle_of rsucc, Callgraph.on_cycle_of script_succ) in
  let cyc, scyc = on_cycles calls.succ in
  Hashtbl.reset recursive;
  for i = 0 to calls.roots - 1 do
    if cyc.(i) then Hashtbl.replace recursive (Callgraph.key_string calls.nodes.(i)) ()
  done;
  Hashtbl.iter (fun key n -> if List.exists (fun i -> cyc.(i)) (Callgraph.find calls (S n)) then Hashtbl.replace recursive key ())
    generated_nodes;
  Hashtbl.reset script_recursive;
  for i = 0 to calls.roots - 1 do
    if scyc.(i) then Hashtbl.replace script_recursive (Callgraph.key_string calls.nodes.(i)) ()
  done;
  let update_values () =
    (* the last one met first; each type once *)
    let met = Hashtbl.create 64 and count = ref 0 in
    List.iter (fun (t, rs) ->
        match rs () with
        | [] -> ()
        | rs ->
          incr count;
          let key = Types.shape 3 t in
          match List.find_opt (fun e -> let _, t', _ = !e in equal_ty t t') (Hashtbl.find_all met key) with
          | Some e -> let _, _, old = !e in e := (!count, t, union old rs)
          | None -> Hashtbl.add met key (ref (!count, t, rs))) !value_sites;
    fn_raises := List.map (fun (_, t, rs) -> (t, rs))
        (List.sort (fun (a, _, _) (b, _, _) -> Int.compare b a) (Hashtbl.fold (fun _ e acc -> !e :: acc) met [])) in
  (* A fixed point over the raise sets and fail flags, the program's generators' raise set
     and the function values' (any_generator_raises, fn_raises). It gives what rounds over
     every function, in the order of [roots], would (Callgraph.Worklist): each round first
     makes the two shared sets again, then evaluates the functions whose inputs changed. A
     function's inputs: what its body reads (reads_of), and the shared sets when it reads
     them. A set is replaced when its length changes (or the flag does), as rounds over
     every function would. *)
  let read = groups runtime_dunder in
  let reads = Array.of_list (List.map (fun n -> reads_of read (body_of n)) roots) in
  let deps = Callgraph.dispatch ~group:read.group roots (fun i _ -> fst reads.(i)) in
  let readers = Callgraph.readers deps in
  let nroots = deps.roots in
  let shared_readers = List.filter (fun i -> snd reads.(i)) (List.init nroots Fun.id) in
  Hashtbl.reset polling_loops;
  List.iter (fun (f : func) -> if counts_func f then mark_polling_loops f.body) funcs;
  List.iter (fun (me : meth) -> if counts_meth me then mark_polling_loops me.mbody) meths;
  let rec_ = Array.init nroots (fun i -> counts_node deps.nodes.(i)) in
  (* the nodes the shared sets are made of: the generators, and the function values' *)
  let feeds = Array.make (Callgraph.size deps) false in
  List.iter (fun (f : func) -> if f.generator <> None then List.iter (fun i -> feeds.(i) <- true) (Callgraph.find deps (F f))) funcs;
  List.iter (fun n -> List.iter (fun i -> feeds.(i) <- true) (Callgraph.find deps n)) !value_nodes;
  List.iter (fun (f : func) -> List.iter (fun i -> feeds.(i) <- true) (Callgraph.find deps (F f))) !job_fns;
  let w = ref (Callgraph.Worklist.create nroots) in
  let shared_stale = ref true in
  let same_fn_raises a b =
    List.length a = List.length b
    && List.for_all2 (fun (t, rs) (t', rs') -> equal_ty t t' && List.length rs = List.length rs' && List.for_all2 ( == ) rs rs') a b in
  let round () =
    if !shared_stale then begin
      shared_stale := false;
      let gr = List.fold_left (fun acc (f : func) -> if f.generator <> None then union acc f.raises else acc) [] funcs in
      (* resuming an iterator of map() or filter() runs its function *)
      let gr = List.fold_left (fun acc t -> union acc (value_raises t)) gr !iterator_fns in
      let gr_changed = List.length gr <> List.length !any_generator_raises in
      if gr_changed then any_generator_raises := gr;
      let jr = List.fold_left (fun acc (f : func) -> union acc f.raises) [] !job_fns in
      let jr_changed = List.length jr <> List.length !job_raises in
      if jr_changed then job_raises := jr;
      let gr_changed = gr_changed || jr_changed in
      let before = !fn_raises in
      update_values ();
      let fn_changed = not (same_fn_raises before !fn_raises) in
      if not fn_changed then fn_raises := before;   (* (what value_raises keeps is of the list) *)
      (* the next round's generators' set reads the function values' *)
      if fn_changed then shared_stale := true;
      if List.map (fun (_, rs) -> List.length rs) !fn_raises <> List.map (fun (_, rs) -> List.length rs) before then
        Callgraph.Worklist.again !w;
      if gr_changed || fn_changed then List.iter (Callgraph.Worklist.dirty !w) shared_readers
    end in
  let changed i =
    readers i (Callgraph.Worklist.dirty !w);
    if feeds.(i) then (shared_stale := true; Callgraph.Worklist.again !w) in
  let eval i =
    let r, fl = raised_by_node ~counted:rec_.(i) deps.nodes.(i) in
    match deps.nodes.(i) with
    | F f -> if List.length r <> List.length f.raises || fl <> f.fails then (f.raises <- r; f.fails <- fl; incr raises_set; changed i)
    | M me -> if List.length r <> List.length me.mraises || fl <> me.mfails then (me.mraises <- r; me.mfails <- fl; incr raises_set; changed i)
    | V _ | S _ -> () in
  fn_raises := [];
  any_generator_raises := [];
  job_raises := [];
  Bodies.reset ranges_cache;
  let run () = keeping_answers (fun () -> Callgraph.Worklist.run !w ~round ~eval) in
  run ();
  let resume changed = w := Callgraph.Worklist.create ~only:changed nroots; run () in
  found_last := Some { roots = Array.of_list roots; bodies = Array.of_list (List.map body_of roots); found = found_now roots;
                       shared = (!any_generator_raises, !job_raises, !fn_raises); called_by; graph = calls; on_cycles; cycles = (cyc, scyc);
                       leaves_then = Hashtbl.copy leaves; standard_then = !Relations.standard; resume }

(* ... of a program that it ran on, some of whose bodies are others now (Passes.analyse_again). What it found then is a solution for the new
   bodies too, or one with too much in it, where these raise no more than the old ones did, their calls make the same cycles, and they make the
   same function values: then the fixed point goes on from it, and the few functions are evaluated that it changes for. (What is left is not
   always the least solution: in a recursion an exception that nothing raises any more may stay.) Else, all anew. *)
let raises_as_before (p : program) =
  match !found_last with
  | None -> false
  | Some last ->
    let roots = Array.of_list (roots_of p) in
    let same_leaves () = Hashtbl.length leaves = Hashtbl.length last.leaves_then && Hashtbl.fold (fun k _ same -> same && Hashtbl.mem last.leaves_then k) leaves true in
    let same_root a b = match a, b with Callgraph.F f, Callgraph.F g -> f == g | M m, M n -> m == n | _ -> false in
    let same_body a b =
      let values_a, others_a = values_made a and values_b, others_b = values_made b in
      others_a = 0 && others_b = 0
      && List.length values_a = List.length values_b
      && List.for_all2 (fun (t, n) (t', n') -> equal_ty t t' && Callgraph.key_of n = Callgraph.key_of n') values_a values_b
    in
    (* whether the same functions are on a cycle of calls *)
    let same_cycles changed =
      let succ = Array.copy last.graph.succ in
      List.for_all (fun i ->
          let calls = List.map (Callgraph.find last.graph) (last.called_by (body_of roots.(i))) in
          succ.(i) <- Array.of_list (List.sort_uniq Int.compare (List.concat calls));
          not (List.mem [] calls)) changed
      && last.on_cycles succ = last.cycles in
    let changed = ref [] in
    Array.length roots = Array.length last.roots && last.standard_then = !Relations.standard && Hashtbl.length Types.dynamic_mods = 0 && same_leaves ()
    && begin
      List.for_all2 same_root (Array.to_list roots) (Array.to_list last.roots)
      && begin
        Array.iteri (fun i n -> if body_of n != last.bodies.(i) then changed := i :: !changed) roots;
        List.for_all (fun i -> same_body last.bodies.(i) (body_of roots.(i))) !changed && same_cycles !changed
      end
      && begin
        Array.iteri (fun i n -> let r, fl = last.found.(i) in match n with
            | Callgraph.F f -> f.raises <- r; f.fails <- fl
            | M m -> m.mraises <- r; m.mfails <- fl
            | V _ | S _ -> ()) roots;
        incr raises_set;
        let g, j, v = last.shared in
        any_generator_raises := g; job_raises := j; fn_raises := v;
        keeping_answers (fun () ->
            List.for_all (fun i ->
                let counted = counts_node roots.(i) in
                if counted then mark_polling_loops (body_of roots.(i));
                let r, fl = raised_by_node ~counted roots.(i) and r', fl' = last.found.(i) in
                (fl' || not fl) && List.for_all (fun c -> List.memq c r') r) !changed)
      end
    end
    && begin
      last.resume !changed;
      List.iter (fun i -> last.bodies.(i) <- body_of roots.(i)) !changed;
      last.found <- found_now (Array.to_list roots);
      last.shared <- (!any_generator_raises, !job_raises, !fn_raises);
      true
    end

let forget_raises (p : program) =
  List.iter (fun (f : func) -> f.raises <- []; f.fails <- false) (program_funcs p);
  List.iter (fun (m : meth) -> m.mraises <- []; m.mfails <- false) (program_meths p);
  incr raises_set

let raises_and_fails ?(again = false) (p : program) =
  converting := true; incr raises_set;
  find_leaves p;
  if not (again && raises_as_before p) then begin
    if again then forget_raises p;
    raises_and_fails_anew p
  end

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
and callee_steps (c : callee) =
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
and virtual_steps m =
  let r = List.exists meth_steps (m :: all_overrides m) in   (* a stop of the thread too (may_stop_meth) *)
  Facts.note "virtual-steps" (meth_key m) (fun () -> fact_bool r); r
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
  Bodies.reset ranges_cache;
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
  incr raises_set;
  any_generator_raises := settled !any_generator_raises;
  job_raises := settled !job_raises;
  fn_raises := List.map (fun (t, rs) -> (t, settled rs)) !fn_raises;
  converting := false; incr raises_set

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
  Bodies.reset ranges_cache;
  List.iter (fun (f : func) -> if f.extern = None && f.body <> [] then f.unsafe <- None) funcs;
  List.iter (fun (m : meth) -> if m.mhost = None && m.mbody <> [] then m.munsafe <- None) meths;
  allocations funcs meths;
  find_stops funcs meths
