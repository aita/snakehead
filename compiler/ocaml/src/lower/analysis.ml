(* SPDX-License-Identifier: MIT *)
(* Analyses the lowering needs: side-effect levels (for evaluation order),
   stable expressions, where each local is declared, range()-proven counters,
   and whether a statement always returns. *)

open Hir

(* -- side effects ----------------------------------------------------------------- *)

(* The levels, computed for the whole program by Passes.analyse *)
include Semantic.Levels

(* Stable expressions and calls that can raise: Semantic.Cpp_shape, which the restrictions
   read too. *)
let stable = Semantic.Cpp_shape.stable

let callee_raises = Semantic.Effects.callee_raises

let has_raising_call = Semantic.Cpp_shape.has_raising_call

(* -- always returns --------------------------------------------------------------- *)

let rec always_returns (body : stmt list) = List.exists stmt_returns body

and stmt_returns (s : stmt) =
  match s.s with
  | Return _ | Raise _ -> true
  | If (_, a, b) -> always_returns a && always_returns b
  | Try (b, hs, o, _) -> (always_returns b || always_returns o) && List.for_all (fun h -> always_returns h.hbody) hs
  | With (_, _, _, exit, b) -> not (exit_returns_truth exit) && always_returns b   (* a True __exit__ may swallow *)
  | _ -> false

(* -- statements: children, variable occurrences, where locals are declared ----------

   Semantic.Cpp_shape: whether a with target can be the guard's parameter is a restriction
   too. *)

let blocks_of = Semantic.Cpp_shape.blocks_of
let own_vars = Semantic.Cpp_shape.own_vars

type decision = Semantic.Cpp_shape.decision =
  | Init of int  (** declared by the assignment with this id *)
  | Before of int  (** declared, without a value, before the statement with this id *)
  | Header of int  (** declared by the loop with this id *)
  | Param of int  (** the value parameter of the with statement with this id *)

type placement = Semantic.Cpp_shape.placement = { decisions : (int, decision) Hashtbl.t; raw_loops : (int, unit) Hashtbl.t; ranges : Semantic.Ranges.result Lazy.t }

let place = Semantic.Cpp_shape.place

(* -- loops: is len(xs) unchanged by the body? -------------------------------------- *)

(* values whose printing, formatting, comparing, hashing or truth runs no code of the program's
   (an object's __str__, __repr__, __eq__, __hash__ or __bool__ might append), whatever they
   hold *)
let rec plain (t : ty) =
  match t with
  | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TNone | TFixed _ -> true
  | TEnum en -> en.estr = None && en.erepr = None && not (List.mem_assoc "__format__" en.emethods)
  | TLiteral (t, _) | TList t | TSet t | TFrozenSet t | TTupleOf t -> plain t
  | TTuple ts | TUnion ts -> List.for_all plain ts
  | TDict (k, v) | TDictView (_, k, v) -> plain k && plain v
  | _ -> false

(* A value that no list, dict, set or object is reached from, and a container of such values: what
   an operation of the runtime's stores of them makes no list reachable from anywhere new. *)
let rec leaf (t : ty) =
  match t with
  | TInt | TFloat | TBool | TStr | TBytes | TNone | TFixed _ | TEnum _ -> true
  | TLiteral (t, _) | TOptional t -> leaf t
  | TTuple ts | TUnion ts -> List.for_all leaf ts
  | _ -> false

(* Whether a list or dict of type [target] may be reached from a value of type [t]: what a store of the value
   into a shared object would then publish with it. By the types alone, of the whole program: a
   class's fields, those of its bases and of every class below it. Whatever may hold anything (an Any, a
   function value, a host's object, a generic or built-in class, a Protocol) does. *)
let carries (target : ty) =
  let same = Cnames.cty target in
  let answers : (string, bool) Hashtbl.t = Hashtbl.create 16 in
  let exception Reached in
  let plain_class (c : cls) =
    c.chost = None && (not c.cbuiltin) && c.tparams = [] && c.targs = [] && c.origin = None && not c.cself
    && (match c.ckind with CKPlain -> true | _ -> false) in
  let ask (t : ty) =
    let seen = ref [] in
    let is_target t = if Cnames.cty t = same then raise Reached in
    let rec go (t : ty) =
      match t with
      | _ when leaf t -> ()
      | TLiteral (t, _) | TOptional t -> go t
      | TTuple ts | TUnion ts -> List.iter go ts
      | TList e | TSet e | TFrozenSet e | TTupleOf e -> is_target t; go e
      | TDict (k, v) -> is_target t; go k; go v
      | TDictView (_, k, v) -> go (TDict (k, v))
      | TClass c -> cls c
      | _ -> raise Reached
    and cls (c : cls) =
      if not (List.memq c !seen) then begin
        seen := c :: !seen;
        if not (plain_class c) then raise Reached;
        List.iter (fun (f : field) -> go f.fty) c.fields;
        Option.iter above c.base;
        List.iter cls c.subclasses
      end
    (* (a base's own fields: the classes beside this one are no part of the value) *)
    and above (b : cls) =
      if b.chost <> None || b.cbuiltin || b.tparams <> [] || b.origin <> None then raise Reached;
      List.iter (fun (f : field) -> go f.fty) b.fields;
      Option.iter above b.base in
    try go t; false with Reached -> true in
  fun t ->
    if leaf t then false
    else begin
      let key = Cnames.cty t in
      let r = match Hashtbl.find_opt answers key with
        | Some r -> r
        | None -> let r = ask t in Hashtbl.replace answers key r; r in
      Semantic.Facts.note "carries" (key ^ " " ^ same) (fun () -> if r then "1" else "0");
      r
    end

(* What a body is asked: whether a list's length may change (Lengths), or whether it may make a list or dict
   of the type reachable from anywhere new (Publish, with its [carries]). *)
type question = Lengths | Publish of string * (ty -> bool)

(* The program's functions found to publish no list or dict of a type, by key and type; one being looked at
   counts as one that may. Lifetime: one module (Decls.lower_module clears it and [asked]). *)
let quiet_calls : (string * string, bool) Hashtbl.t = Hashtbl.create 64

(* No appends and no calls that could append (through an alias) in the body: None, or what may
   change a length, with its line (for `snakehead check --report=bounds`). A comprehension's statements are
   blocks of the statement holding it (blocks_of). *)
let rec first_change (question : question) (body : stmt list) : string option =
  let publish = match question with Lengths -> false | Publish _ -> true in
  let leaf t = match question with Lengths -> leaf t | Publish (_, carries) -> not (carries t) in
  let flat (t : ty) =
    match t with
    | TList t | TSet t | TFrozenSet t | TTupleOf t -> leaf t
    | TDict (k, v) | TDictView (_, k, v) -> leaf k && leaf v
    | t -> leaf t in
  let quiet_callee c = match question with Lengths -> false | Publish (name, _) -> quiet_callee question name c in
  let exception Found of string in
  let found line fmt = Printf.ksprintf (fun w -> raise (Found (Printf.sprintf "line %d %s" line w))) fmt in
  let callee_text = function
    | Func f | Generic (f, _) -> f.name
    | Method m | GenericMethod (m, _) | Super m -> m.mcls.cname ^ "." ^ m.mname
    | Ctor (c, _) -> c.cname
    | Builtin { info = { bcall = CFunc n; _ }; _ } ->
      if String.starts_with ~prefix:"snakehead::" n then String.sub n 11 (String.length n - 11) else n
    | Builtin { info = { bcall = CMethod n; _ }; _ } -> n
    | Builtin _ -> "a built-in"
  in
  (* a type whose augmented assignment may change a list's length *)
  let resizable (t : ty) = match t with TList _ | TByteArray | TArray _ | TAny | TVar _ | TUnion _ | TOptional _ | TClass _ -> true | _ -> false in
  (* whether t op= x may do what is asked about: xs += ys lengthens a list, and stores the elements of ys into
     it; s |= t and d |= e store theirs, and hash and compare them; an object's runs its own method, and an
     iterator on the right the generator *)
  let in_place (t : ty) (x : expr) =
    let runs_none = plain t && plain x.ty in
    match question with
    | Lengths -> resizable t || not runs_none
    | Publish _ -> not (flat t && (runs_none || match (t, x.ty) with TList _, TList _ -> true | _ -> false)) in
  let plain_args line what (xs : expr list) =
    if not (List.for_all (fun (y : expr) -> plain y.ty) xs) then found line "%s a value that may run the program's code" what
  in
  let rec e (x : expr) =
    match x.e with
    (* the list a comprehension builds (Hidden.comp): an append only lengthens a list, which
       breaks no proof, and this one is new besides *)
    | Call (Builtin { bk = Append; _ }, ({ e = Local r; _ } :: _ as xs), _)
      when Semantic.Context.Hidden.is_comp r.vname -> List.iter e xs
    | Call (Builtin { bk = Len; _ }, xs, _) ->
      (* len of a container runs nothing of the program's; of an object, its __len__ *)
      if not (List.for_all (fun (y : expr) -> match y.ty with
          | TList _ | TStr | TBytes | TByteArray | TArray _ | TTuple _ | TTupleOf _ | TDict _ | TDictView _ | TSet _ | TFrozenSet _ -> true | _ -> false) xs)
      then found x.loc.line "takes the len() of an object";
      List.iter e xs
    | Call (Builtin { bk = Print _; _ }, xs, _) -> plain_args x.loc.line "prints" xs; List.iter e xs
    | Call (Builtin { bk = ParseInt | ParseIntBase | FloatToInt | Abs | RandomRandom | RandomSeed | RangeLast; _ }, xs, _) ->
      plain_args x.loc.line "passes" xs;
      List.iter e xs
    (* a call of the runtime's of Pure or Ordered level that allocates nothing, writes nothing
       and keeps its arguments only to print them: a standard module's function of the
       runtime's (Stdmods.externs: math's, the clocks) and the checker's own small runtime calls
       (std::get of a tuple item); it runs nothing of the program's but what its arguments may *)
    | Call (Builtin { bk = Runtime; info = { level = Pure | Ordered; balloc = None; writes_receiver = false; args_escape = ArgsPrinted; _ } }, xs, _) ->
      plain_args x.loc.line "passes" xs;
      List.iter e xs
    | Call ((Ctor (c, _) as k), xs, _) when c.value && callee_level k = Pure -> List.iter e xs
    | Call (Method m, xs, _) when m.mcls.value && callee_level (Method m) = Pure -> List.iter e xs
    (* what only reads or takes out gives nobody anything new *)
    | Call (Builtin { bk = Contains _; _ }, ([ { ty = TDict (k, _); _ }; _ ] as xs), _)
    | Call (Builtin { info = { bcall = CMethod ("get" | "get_or_none" | "pop"); _ }; _ }, ({ ty = TDict (k, _); _ } :: _ as xs), _)
      when publish && plain k -> List.iter e xs
    | Call (Builtin { info = { bcall = CMethod "pop"; _ }; _ }, ({ ty = TList _; _ } :: _ as xs), _) when publish -> List.iter e xs
    | Call (Builtin { bk = Append; _ }, xs, _) when publish && List.for_all (fun (y : expr) -> flat y.ty) xs -> List.iter e xs
    | Call (Builtin { info = { bcall = CMethod ("copy" | "slice" | "insert" | "clear" | "reverse"); _ }; _ }, ({ ty = TList _; _ } :: _ as xs), _)
      when publish && List.for_all (fun (y : expr) -> flat y.ty) xs -> List.iter e xs
    (* (any other may compare, hash or print what it is given, by the program's code) *)
    | Call (Builtin _, xs, _) when publish && List.for_all (fun (y : expr) -> plain y.ty && flat y.ty) xs -> List.iter e xs
    | Call (Builtin { bk = Append; _ }, { e = Local r; _ } :: _, _) -> found x.loc.line "appends to `%s`" r.vname
    | Call (Ctor (c, _), xs, _) when publish && c.cbuiltin && List.for_all (fun (y : expr) -> plain y.ty && leaf y.ty) xs -> List.iter e xs
    | Call (c, xs, _) when publish && quiet_callee c -> List.iter e xs
    | Call (c, _, _) -> found x.loc.line "calls %s" (callee_text c)
    (* a function value may be anything, a closure that appends among them *)
    | CallValue _ -> found x.loc.line "calls a function value"
    | Operator (_, _, m, a, b) ->
      if (m.mcls.value && callee_level (Method m) = Pure) || (publish && quiet_callee (Method m)) then (e a; e b)
      else found x.loc.line "calls %s.%s" m.mcls.cname m.mname
    | Format ps ->
      plain_args x.loc.line "formats" (List.filter_map (function FLit _ -> None | FValue y | FFixed (y, _) -> Some y) ps);
      List.iter e (children x)
    | Compare ((Syntax.Ast.Is | IsNot), _, _) -> List.iter e (children x)
    | Compare (_, a, b) -> plain_args x.loc.line "compares" [ a; b ]; List.iter e (children x)
    | Chain (ys, _) -> plain_args x.loc.line "compares" ys; List.iter e (children x)
    | Truth y | Not y | Neg y -> plain_args x.loc.line "tests or negates" [ y ]; List.iter e (children x)
    | And ys | Or ys -> plain_args x.loc.line "tests" ys; List.iter e (children x)
    | Index (l, _) -> key_of x.loc.line l; List.iter e (children x)
    | _ -> List.iter e (children x)
  (* a dict's key is hashed and compared: plain keys only *)
  and key_of line (l : expr) =
    match l.ty with
    | TList _ | TStr | TBytes | TByteArray | TArray _ | TTuple _ | TTupleOf _ -> ()
    | TDict (k, _) when plain k -> ()
    | _ -> found line "indexes a value that may run the program's code"
  in
  (* what a statement puts where another thread may come to it: a module variable, an object, a
     container, a closure's cell (op= on a container that a local names: in_place) *)
  let stores (s : stmt) =
    let into (v : var) = if (v.vglobal <> None || v.boxed) && not (leaf v.vty) then found s.sloc.line "stores into `%s`" v.vname in
    match s.s with
    | Assign (v, _) | AugLocal (v, _, _) | ForList (v, _, _) | With (_, Some v, _, _, _) -> into v
    | Unpack (vs, _) -> List.iter into vs
    | SetField (_, _, f, _) | AugField (_, _, f, _, _) -> if not (leaf f.fty) then found s.sloc.line "stores into the field `%s`" f.fname
    | SetIndex (l, _, _) | AugIndex (l, _, _, _) -> if not (flat l.ty) then found s.sloc.line "stores into a container"
    | _ -> () in
  let rec block (b : stmt list) =
    List.iter (fun (s : stmt) ->
        (* a yield lets the consumer run, and it may append *)
        if publish then stores s;
        (match s.s with
         | Try _ when publish -> ()
         | Try _ -> found s.sloc.line "is a try statement"
         | With _ -> found s.sloc.line "is a with statement"
         | ForIter _ -> found s.sloc.line "iterates over an iterator"
         | Yield _ | YieldFrom _ -> found s.sloc.line "yields"
         | Await _ -> found s.sloc.line "awaits"
         | BaseInit _ | SuperInit -> found s.sloc.line "runs a base class's __init__"
         | SetIndex (l, _, _) -> key_of s.sloc.line l
         (* xs += ys and xs *= n change the list itself, through whatever name holds it *)
         | AugLocal (v, _, x) when in_place v.vty x -> found s.sloc.line "changes `%s` in place" v.vname
         | AugField (_, _, f, _, x) when in_place f.fty x -> found s.sloc.line "changes the field `%s` in place" f.fname
         | AugIndex (l, _, _, x) ->
           key_of s.sloc.line l;
           let elt = match l.ty with TList t | TDict (_, t) -> Some t | _ -> None in
           if Option.fold ~none:true ~some:(fun t -> in_place t x) elt then found s.sloc.line "changes what a container holds in place"
         | _ -> ());
        List.iter e (Hir.stmt_exprs s);
        List.iter block (blocks_of s)) b
  in
  try block body; None with Found w -> Some w

(* Whether a call of the program's code publishes nothing: every function it may run. *)
and quiet_callee question name (c : callee) =
  let known key ~extern body =
    match Hashtbl.find_opt quiet_calls (key, name) with
    | Some r -> r
    | None ->
      Hashtbl.replace quiet_calls (key, name) false;
      let r = (not extern) && first_change question body = None in
      Hashtbl.replace quiet_calls (key, name) r;
      r in
  let noted id r = Semantic.Facts.note "publishes-nothing" (id ^ " " ^ name) (fun () -> if r then "1" else "0"); r in
  match c with
  | Func f | Generic (f, _) -> noted (Semantic.Effects.fact_func_key f) @@ (f.generator = None && known ("f " ^ func_key f) ~extern:(f.extern <> None) f.body)
  | Method m | GenericMethod (m, _) | Super m ->
    noted (meth_key m) @@ List.for_all (fun (m : meth) -> known ("m " ^ meth_key m) ~extern:(m.mhost <> None) m.mbody) (m :: Semantic.Effects.all_overrides m)
  | Ctor _ | Builtin _ -> false

let first_length_change body = first_change Lengths body

(* What may make a list or dict of type [t] reachable by another thread that was not (SPEC.md 5.3 T7), with
   its line: the store of a value it can be reached from into anything but a local, and every call but
   those known not to; None when nothing in the body may. One that is not shared before such statements
   is not shared after them: nothing but its own thread's code shares it. *)
let first_publish (t : ty) (body : stmt list) = first_change (Publish (Cnames.cty t, carries t)) body

let body_keeps_lengths (body : stmt list) = first_length_change body = None

let rec assigns_var (body : stmt list) (v : var) =
  List.exists (fun (s : stmt) ->
      (match s.s with
       | Assign (x, _) | AugLocal (x, _, _) | ForRange (x, _, _, _, _) | ForList (x, _, _) | ForIter (x, _, _) -> x.vid = v.vid
       | Yield (_, Some x) | YieldFrom (_, Some x) | Await (_, Some x) -> x.vid = v.vid
       | Unpack (xs, _) -> List.exists (fun (x : var) -> x.vid = v.vid) xs
       | _ -> false)
      || List.exists (fun b -> assigns_var b v) (blocks_of s)) body

(* -- list paths: locals and fields (R2) ---------------------------------------- *)

(* The list a proof is about: a local, or a field p.f of a local p (or self). *)
type recv = RSelf | RLocal of var

type lpath =
  | PLocal of var
  | PField of recv * cls * field

let path_of (x : expr) : lpath option =
  match x.e with
  | Local v -> Some (PLocal v)
  | Field (r, c, f) -> (
    match r.e with
    | Self -> Some (PField (RSelf, c, f))
    | Local p -> Some (PField (RLocal p, c, f))
    | _ -> None)
  | _ -> None

let path_name = function
  | PLocal v -> v.vname
  | PField (RSelf, _, f) -> "self." ^ f.fname
  | PField (RLocal v, _, f) -> v.vname ^ "." ^ f.fname

let recv_same a b =
  match (a, b) with
  | RSelf, RSelf -> true
  | RLocal x, RLocal y -> x.vid = y.vid
  | _ -> false

let path_same a b =
  match (a, b) with
  | PLocal x, PLocal y -> x.vid = y.vid
  | PField (r, _, f), PField (r', _, f') -> recv_same r r' && f.fname = f'.fname
  | _ -> false

(* Whether the body stores the field f of a class related to [c] (that class, a subclass, or a
   superclass that inherits it). A Protocol or an erased value is structural: any class may be
   behind it, so a store through one, or to [c] itself a structural type, is related. *)
let rec stores_field (body : stmt list) (c : cls) (f : field) =
  let structural k = match (generic_of k).ckind with CKProtocol | CKErased _ -> true | _ -> false in
  let related d = subclass d c || subclass c d || structural c || structural d in
  List.exists (fun (s : stmt) ->
      (match s.s with
       | SetField (_, d, sf, _) | AugField (_, d, sf, _, _) -> sf.fname = f.fname && related d
       | _ -> false)
      || List.exists (fun b -> stores_field b c f) (blocks_of s)) body

(* Whether a path's fact holds in the body: the list is not rebound, and a field is not stored.
   Length changes are the caller's ([first_length_change]). *)
let path_holds (body : stmt list) = function
  | PLocal v -> not (assigns_var body v)
  | PField (RLocal v, c, f) -> not (assigns_var body v) && not (stores_field body c f)
  | PField (RSelf, c, f) -> not (stores_field body c f)

(* The stop of a range() can stay inline when the body cannot change it. *)
let rec stop_is_stable (e : expr) (body : stmt list) =
  match e.e with
  | Int _ | Const _ -> true
  | Local v -> not (assigns_var body v)
  | Call (Builtin { bk = Len; _ }, [ { e = Local v; _ } ], _) -> not (assigns_var body v) && body_keeps_lengths body
  | Arith (_, a, b) -> stop_is_stable a body && stop_is_stable b body
  | ToFloat a | Widen a | ToUnion (_, a) | WidenUnion a | UnionCast a | UnionGet (a, _) | IsInstance (a, _) | Neg a -> stop_is_stable a body
  | _ -> false

(* -- range proofs of a program with threads (R1-R2) --------------------------------

   Semantic.Relations proves the indexes (unchecked, below), but nothing of a list another thread may reach. In a
   program with threads a loop asks once whether one does (find_asks), and where none does, an index
   proven here needs no check; under threads = "racy", whose loops see no other thread's change, none is asked.

   An index xs[e] is unchecked only when xs is a local list (or str) and e >= 0 and
   e <= len(xs) - 1 hold wherever it runs. What is known of an int expression: [lo] (e >= lo)
   and [ub], each (xs, c) meaning e <= len(xs) - c. Known are int constants, len(xs), a range()
   counter, a length alias (`n = len(xs)` earlier in the same block, P2), and any of them plus
   or minus a constant. A field path p.f of a local p or self may still name a length in the
   bounds (len(p.f), a length alias n = len(p.f), R2), but xs[p.f] always keeps its check:
   a field's list can be resized by another thread between the proof and the read.

   A range() counter v (a raw one: assigned only by its loops, used only in them) gets:
   - step 1, range(a, b): v >= lo(a), and v <= b - 1;
   - step -1, range(a, b, -1): v <= a, and v >= lo(b) + 1; reversed(range(a, b)) is lowered
     as ForRange (v, RangeLast (a, b, 1), a - 1, -1), whose start is read as b - 1 (the loop
     runs only when the range is not empty);
   - another step: nothing.
   Its [ub] facts hold only where no list it names is rebound or stored and no length changes:
   its loop's body must keep every length (body_keeps_lengths), not assign the list, and, for a
   field, store no such field of that class or a related one (path_holds). A length alias holds
   from its assignment on, in its block and the blocks inside, until a statement that may change
   a length, assign the list or store the field; `n` must be assigned once in the function and
   not be shared with a closure (boxed).

   The proofs of a function are made once (prove_indices, from Decls.make_fctx) into [verdicts],
   keyed by the index's list operand (the node itself), which the lowering asks (unchecked); an
   index not found keeps its check. `snakehead check --report=bounds` reports the list indexes that keep
   theirs, with why (checks_report). *)

type bounds = {
  lo : int64 option;
  ub : (lpath * int64) list;
  why_lo : string option;  (** why [lo] is unknown, where more is known than "not a counter" *)
  why_ub : string option;  (** why [ub] is empty or lacks a list *)
}

let unknown = { lo = None; ub = []; why_lo = None; why_ub = None }

type rctx = {
  counters : (int * bounds) list;  (** the counters of the loops around, by the counter's vid *)
  aliases : (var * lpath) list;  (** (n, xs) for each `n = len(xs)` that holds here *)
  not_aliases : (int * string) list;  (** n's vid -> why its `n = len(xs)` does not hold here *)
}

(* Constants far from the 64-bit limits, so that sums of a few of them cannot overflow. *)
let limit = Int64.shift_left 1L 40
let small c = Int64.compare c limit < 0 && Int64.compare c (Int64.neg limit) > 0
let checked_add a b = let c = Int64.add a b in if small a && small b && small c then Some c else None

let shift (b : bounds) d =
  { b with lo = Option.bind b.lo (checked_add d);
           ub = List.filter_map (fun (xs, c) -> Option.map (fun c' -> (xs, c')) (checked_add c (Int64.neg d))) b.ub }

let len_of (x : expr) = match x.e with
  | Call (Builtin { bk = Len; _ }, [ y ], _) -> path_of y
  | _ -> None

let rec bounds_of (ctx : rctx) (x : expr) : bounds =
  if x.ty <> TInt then unknown
  else
    match Semantic.Types.const_value x with
    | Some c -> if small c then { unknown with lo = Some c } else unknown
    | None -> (
      match x.e with
      | Local v -> (
        match List.assoc_opt v.vid ctx.counters with
        | Some b -> b
        | None -> (
          match List.find_opt (fun ((n : var), _) -> n.vid = v.vid) ctx.aliases with
          | Some (_, xs) -> { unknown with lo = Some 0L; ub = [ (xs, 0L) ] }
          | None -> { unknown with why_ub = List.assoc_opt v.vid ctx.not_aliases }))
      | Call _ -> (match len_of x with Some xs -> { unknown with lo = Some 0L; ub = [ (xs, 0L) ] } | None -> unknown)
      | Arith (Syntax.Ast.Add, a, b) -> (
        match (Semantic.Types.const_value a, Semantic.Types.const_value b) with
        | _, Some d -> shift (bounds_of ctx a) d
        | Some d, _ -> shift (bounds_of ctx b) d
        | _ -> unknown)
      | Arith (Syntax.Ast.Sub, a, b) -> (
        match Semantic.Types.const_value b with
        | Some d when small d -> shift (bounds_of ctx a) (Int64.neg d)
        | _ -> unknown)
      | _ -> unknown)

(* The facts a range() loop gives its counter. *)
let counter_bounds (ctx : rctx) ~raw (v : var) (start : expr) (stop : expr) step (body : stmt list) : bounds =
  let name = v.vname in
  if not raw then
    let w = Some (Printf.sprintf "`%s` is not a plain range() counter (it is assigned or read outside its loop)" name) in
    { unknown with why_lo = w; why_ub = w }
  else if step <> 1L && step <> -1L then
    let w = Some (Printf.sprintf "the step of `%s`'s range() is not 1 or -1" name) in
    { unknown with why_lo = w; why_ub = w }
  else begin
    let not_length what =
      Printf.sprintf "the %s of `%s`'s range() is not a length (len(xs), len(xs) - c, a length alias, or a counter bounded by one)" what name in
    let not_lower what =
      Printf.sprintf "the %s of `%s`'s range() is not a constant, a length or a counter (plus or minus a constant)" what name in
    let lo, ub, lo_what, ub_from, ub_what =
      if step = 1L then
        let b = bounds_of ctx stop in
        ((bounds_of ctx start).lo, (shift b (-1L)).ub, "start", b, "stop")
      else
        let top = match start.e with
          | Call (Builtin { bk = RangeLast; _ }, [ _; b; k ], _) when Semantic.Types.const_value k = Some 1L ->
            shift (bounds_of ctx b) (-1L)   (* reversed(range(a, b)): b - 1 *)
          | _ -> bounds_of ctx start in
        (Option.bind (bounds_of ctx stop).lo (checked_add 1L), top.ub, "stop", top, "start")
    in
    let why_lo = if lo = None then Some (not_lower lo_what) else None in
    let why_ub = if ub = [] then Some (Option.value ub_from.why_ub ~default:(not_length ub_what)) else None in
    match first_length_change body with
    | Some what when ub <> [] ->
      { lo; ub = []; why_lo; why_ub = Some (Printf.sprintf "the body of `%s`'s loop may change a list's length: %s" name what) }
    | _ ->
      let kept, lost = List.partition (fun (xs, _) -> path_holds body xs) ub in
      let why_lost = function
        | PLocal xs -> Printf.sprintf "`%s` is assigned in the body of `%s`'s loop" xs.vname name
        | PField (RLocal v, _, _) when assigns_var body v ->
          Printf.sprintf "`%s` is assigned in the body of `%s`'s loop" v.vname name
        | xs -> Printf.sprintf "the field `%s` may be stored in the body of `%s`'s loop" (path_name xs) name in
      let why_ub = match (why_ub, lost) with
        | Some w, _ -> Some w
        | None, (xs, _) :: _ -> Some (why_lost xs)
        | None, [] -> None in
      { lo; ub = kept; why_lo; why_ub }
  end

let threads_resize = "the program has threads: another one may resize the list between the proof and the read"

(* Whether xs[i] is in range wherever it runs: Ok, or why it keeps its check. *)
let index_verdict (ctx : rctx) (l : expr) (i : expr) : (unit, string) result =
  let list_like = match l.ty with TList _ | TStr -> true | _ -> false in
  match (list_like, path_of l) with
  | false, _ -> Error "not a list or a str"
  | true, None -> Error (match l.e with
      | Field _ -> "the list is a field of an expression that is not a local or self"
      | _ -> "the list is not a local variable or a field of one")
  | true, Some lp -> (
    let b = bounds_of ctx i in
    match b.lo with
    | Some _ when Semantic.Types.const_value i <> None -> Error "a constant index: the list's length is not known"
    | None -> Error (Option.value b.why_lo ~default:"the index is not a range() counter, a constant, or one of them plus or minus a constant")
    | Some lo when Int64.compare lo 0L < 0 -> Error (Printf.sprintf "the index may be negative (its least value is %Ld)" lo)
    | Some _ -> (
      match List.filter_map (fun (ys, c) -> if path_same ys lp then Some c else None) b.ub with
      | [] -> Error (match b.why_ub with
          | Some w -> w
          | None when b.ub <> [] ->
            Printf.sprintf "the index is bounded by the length of `%s`, not of `%s`" (path_name (fst (List.hd b.ub))) (path_name lp)
          | None -> Printf.sprintf "the index is not bounded by len(%s)" (path_name lp))
      | c :: rest ->
        let c = List.fold_left max c rest in
        if Int64.compare c 1L >= 0 then
          match lp with
          | PLocal _ when Syntax.Threads.atomic () && l.ty <> TStr ->
            Error threads_resize
          | PLocal _ -> Ok ()
          | PField _ -> Error "the list is a field, which another thread may resize between the proof and the read"
        else Error (Printf.sprintf "the index may reach len(%s)%s" (path_name lp) (if c = 0L then "" else Printf.sprintf " + %Ld" (Int64.neg c)))))

(* How often each local is assigned in a function (a loop's target counts once). *)
let assignments (body : stmt list) : (int, int) Hashtbl.t =
  let t = Hashtbl.create 32 in
  let bump (v : var) = Hashtbl.replace t v.vid (1 + Option.value (Hashtbl.find_opt t v.vid) ~default:0) in
  let rec block b =
    List.iter (fun (s : stmt) ->
        (match s.s with
         | Assign (x, _) | AugLocal (x, _, _) | ForRange (x, _, _, _, _) | ForList (x, _, _) | ForIter (x, _, _)
         | Yield (_, Some x) | YieldFrom (_, Some x) | Await (_, Some x) | With (_, Some x, _, _, _) -> bump x
         | Unpack (xs, _) -> List.iter bump xs
         | _ -> ());
        List.iter block (blocks_of s)) b
  in
  block body;
  t

(* The verdicts, by the index's list operand (the node itself). *)
module Phys = Hashtbl.Make (struct
    type t = expr
    let equal = ( == )
    let hash (x : expr) = Hashtbl.hash x.loc
  end)

let verdicts : (unit, string) result Phys.t = Phys.create 256

(* Every index of a function's body, (list, index, verdict) in the order met; each verdict is
   recorded for the lowering ([unchecked]). *)
let prove_indices (place : placement) (body : stmt list) : (expr * expr * (unit, string) result) list =
  let counts = assignments body in
  let met = ref [] in
  let index ctx l i =
    let v = index_verdict ctx l i in
    (* conservative: a node met twice keeps its check if either meeting does; the Error stays
       recorded so a later proven meeting cannot re-add it *)
    (match Phys.find_opt verdicts l with Some (Error w) when w != threads_resize || v = Ok () -> () | _ -> Phys.replace verdicts l v);
    met := (l, i, v) :: !met
  in
  let rec expr ctx (x : expr) =
    match x.e with
    | Index (l, i) -> index ctx l i; expr ctx l; expr ctx i
    | Comp (b, _) -> block ctx b
    | _ -> List.iter (expr ctx) (children x)
  and block ctx (b : stmt list) =
    ignore (List.fold_left (fun ctx (s : stmt) ->
        (* the aliases this statement keeps: none where it may change a length or the list *)
        let ctx =
          if ctx.aliases = [] then ctx
          else
            let change = first_length_change [ s ] in
            let keep, lost = List.partition (fun (_, xs) -> change = None && path_holds [ s ] xs) ctx.aliases in
            let why ((n : var), xs) =
              let what =
                match change with
                | Some w -> w
                | None -> (
                  match xs with
                  | PLocal v | PField (RLocal v, _, _) when assigns_var [ s ] v ->
                    Printf.sprintf "line %d assigns `%s`" s.sloc.line v.vname
                  | _ -> Printf.sprintf "line %d may store the field `%s`" s.sloc.line (path_name xs))
              in
              (n.vid, Printf.sprintf "`%s = len(%s)` may no longer hold: %s" n.vname (path_name xs) what) in
            { ctx with aliases = keep; not_aliases = List.map why lost @ ctx.not_aliases }
        in
        stmt ctx s;
        match s.s with
        | Assign (n, x) when n.vty = TInt -> (
          let ctx = { ctx with aliases = List.filter (fun ((m : var), _) -> m.vid <> n.vid) ctx.aliases;
                               not_aliases = List.remove_assoc n.vid ctx.not_aliases } in
          match len_of x with
          | Some xs when Hashtbl.find_opt counts n.vid = Some 1 && not n.boxed -> { ctx with aliases = (n, xs) :: ctx.aliases }
          | Some _ ->
            let w = if n.boxed then "it is shared with a closure" else "it is assigned more than once" in
            { ctx with not_aliases = (n.vid, Printf.sprintf "`%s` is not a length alias: %s" n.vname w) :: ctx.not_aliases }
          | None -> ctx)
        | _ -> ctx) ctx b)
  and stmt ctx (s : stmt) =
    match s.s with
    | ForRange (v, start, stop, step, b) ->
      expr ctx start;
      expr ctx stop;
      let c = counter_bounds ctx ~raw:(Hashtbl.mem place.raw_loops s.id) v start stop step b in
      block { ctx with counters = (v.vid, c) :: ctx.counters } b
    | _ ->
      (match s.s with SetIndex (l, i, _) | AugIndex (l, i, _, _) -> index ctx l i | _ -> ());
      List.iter (expr ctx) (Hir.stmt_exprs s);
      List.iter (block ctx) (Hir.stmt_blocks s)
  in
  block { counters = []; aliases = []; not_aliases = [] } body;
  List.rev !met

(* -- lists no other thread reaches: one test a loop (SPEC.md 5.3 T7) ---------------------------

   In a program with threads each operation of a list asks whether another thread may reach it. A
   loop that publishes no list or dict of its type ([first_publish]) asks once, before it, for each local one it
   reads or stores by index and does not assign: a list that is not shared then is not shared in the loop,
   as only its own thread shares it. The operations are given the answer, and where it is yes an
   index proven in range needs no check either: what the proof read before the loop (a length) was
   read of the same unshared list. The outermost such loop asks. *)

(* the lists a loop asks of, by the loop's id; and the loop that asks for an operation, by the
   operation's list operand *)
let asked : (int, var list) Hashtbl.t = Hashtbl.create 64
let asks : int Phys.t = Phys.create 64
let asks_for (l : expr) = Phys.find_opt asks l

(* a built-in operation that takes the answer as its last argument (runtime: Asked) *)
let asked_method (b : builtin) (t : ty) =
  match (t, b.bk, b.info.bcall) with
  | TList _, Append, _ | TList _, _, CMethod "pop" -> true
  | TDict _, (DictSet | Contains _), _ | TDict _, _, CMethod ("get" | "get_or_none" | "add_or") -> true
  | _ -> false

let find_asks (body : stmt list) =
  (* covered: the variables that a loop around asks of *)
  let rec outside covered b = List.iter (stmt covered) b
  and stmt covered (s : stmt) =
    match s.s with
    | ForRange _ | ForList _ | While _ ->
      let vars = loop covered s in
      List.iter (outside (vars @ covered)) (blocks_of s)
    | _ -> List.iter (outside covered) (blocks_of s)
  and loop covered (s : stmt) =
    let has vs (v : var) = List.exists (fun (w : var) -> w.vid = v.vid) vs in
    let vars = ref [] and not_ = ref [] in
    let quiet : (string, bool) Hashtbl.t = Hashtbl.create 4 in
    let publishes_none t =
      let key = Cnames.cty t in
      match Hashtbl.find_opt quiet key with
      | Some r -> r
      | None -> let r = first_publish t [ s ] = None in Hashtbl.replace quiet key r; r in
    let list_of (l : expr) =
      match (l.e, l.ty) with
      | Local v, (TList _ | TDict _) when v.vglobal = None && (not v.boxed) && not (has covered v || has !not_ v) ->
        if has !vars v then Phys.replace asks l s.id
        else if (not (assigns_var [ s ] v)) && publishes_none l.ty then begin
          vars := v :: !vars;
          Phys.replace asks l s.id
        end else not_ := v :: !not_
      | _ -> () in
    let expr (x : expr) = match x.e with
      | Index (l, _) | Call (Builtin { bk = Len; _ }, [ { ty = TList _; _ } as l ], _) -> list_of l
      | Call (Builtin b, l :: _, _) when asked_method b l.ty -> list_of l
      | _ -> () in
    iter_stmt (fun (s : stmt) ->
        (match s.s with SetIndex (l, _, _) | AugIndex (l, _, _, _) | ForList (_, ({ ty = TList _; _ } as l), _) -> list_of l | _ -> ());
        List.iter (iter_expr expr) (Hir.stmt_exprs s)) s;
    if !vars <> [] then Hashtbl.replace asked s.id (List.rev !vars);
    !vars
  in
  outside [] body

(* Whether xs[i] is proven in range of a list that is not shared, where the program asks for that
   ([asks_for]). *)
let unchecked_unshared (l : expr) = match Phys.find_opt verdicts l with Some (Error w) -> w == threads_resize | _ -> false

(* -- indexes that need no bounds check ----------------------------------------------

   Relations (docs/design/relations.md) proves them before the effects are found, since an index
   that cannot raise is part of what a function may raise; the lowering reads the answer. *)

(* Whether the lowering may write xs.unchecked(i) for xs[i]: 0 <= i < len(xs) is proven, and the
   container has the entry. *)
let unchecked (l : expr) =
  (match l.ty with TList _ | TStr | TBytes | TByteArray -> true | _ -> false)
  && (Semantic.Relations.index l = Semantic.Relations.Inside
      || (!Syntax.Threads.on && match Phys.find_opt verdicts l with Some (Ok ()) -> true | _ -> false))

(* The indexes of a function's body with their answers, (list, index, answer), in the order met *)
let answered_indexes (body : stmt list) =
  let met = ref [] in
  let add l i = met := (l, i, Semantic.Relations.index l) :: !met in
  let rec expr (x : expr) =
    (match x.e with Index (l, i) -> add l i | Comp (b, _) -> List.iter stmt b | _ -> ());
    List.iter expr (children x)
  and stmt (s : stmt) =
    (match s.s with SetIndex (l, i, _) | AugIndex (l, i, _, _) -> add l i | _ -> ());
    List.iter expr (stmt_exprs s);
    List.iter (List.iter stmt) (stmt_blocks s) in
  List.iter stmt body;
  List.rev !met

(* `snakehead check --report=bounds`: each list index of a module that keeps its bounds check, with why,
   in source order, then how many keep it. *)
let checks_report (m : module_) : string list =
  let lines = Array.of_list (String.split_on_char '\n' m.source) in
  (* the index as written: from the list's start to the index's end, then the bracket *)
  let text (l : expr) (i : expr) =
    let fallback () = "an index" in
    if l.loc.line <> i.loc.end_line || l.loc.line < 1 || l.loc.line > Array.length lines then fallback ()
    else
      let s = lines.(l.loc.line - 1) in
      let from = (Syntax.Ast.written l.loc).col and upto = (Syntax.Ast.written i.loc).end_col in
      if from < 0 || upto > String.length s || from >= upto then fallback ()
      else String.sub s from (upto - from) ^ "]"
  in
  let of_func name (f : func) = (name, f.generator <> None, f.fsig.params, f.body) in
  let funcs =
    List.concat_map (function
        | IFunc f -> [ of_func f.name f ]
        | IClass c -> List.map (fun (me : meth) -> (c.cname ^ "." ^ me.mname, false, me.msig.params, me.mbody)) c.methods
        | IConst _ | IEnum _ -> []) m.items
    @ List.map (fun ((c : func), _) -> of_func (Printf.sprintf "%s (line %d)" c.name c.floc_.line) c) m.closures
    @ List.map (fun ((c : func), _) -> of_func (Printf.sprintf "%s (line %d)" c.name c.floc_.line) c) m.method_closures
    @ (match m.main with
        | Some f when not (List.exists (function IFunc g -> g == f | _ -> false) m.items) -> [ of_func f.name f ]
        | _ -> [])
  in
  let found =
    List.concat_map (fun (name, generator, params, body) ->
        if !Syntax.Threads.on then begin
          let place = place ~generator body ~params:(Semantic.Cpp_shape.place_params ~params body) in
          ignore (prove_indices place body);
          if Syntax.Threads.atomic () && not generator then find_asks body
        end;
        List.filter_map (fun ((l : expr), i, v) ->
            (* (behind the loop's one test, for a list no other thread reaches) *)
            let v = if unchecked l || (!Syntax.Threads.on && unchecked_unshared l && asks_for l <> None) then Semantic.Relations.Inside else v in
            match l.ty with
            | TList _ -> Some (l.loc, name, text l i, v)
            | _ -> None) (answered_indexes body)) funcs
  in
  let at (loc : Syntax.Ast.loc) = (loc.line, loc.col) in
  let found = List.stable_sort (fun (a, _, _, _) (b, _, _, _) -> compare (at a) (at b)) found in
  let kept = List.filter_map (fun ((loc : Syntax.Ast.loc), name, t, v) ->
      match v with
      | Semantic.Relations.Inside -> None
      | Safe -> Some (Printf.sprintf "line %d, in %s: %s: it may count from the end, which the check adds; it cannot raise" loc.line name t)
      | Kept why -> Some (Printf.sprintf "line %d, in %s: %s: %s" loc.line name t why)) found in
  kept @ [ Printf.sprintf "%d of %d list indexes keep their bounds check" (List.length kept) (List.length found) ]
