(* SPDX-License-Identifier: MIT *)
(* Definite assignment: every read of a local is preceded by an assignment on
   every path (CPython would raise UnboundLocalError otherwise).

   A match statement's flag (Context.Hidden.matched: whether a case that is no `elif` has
   matched) is followed through the paths: `if not matched:` runs where no case matched, so a
   match whose every case returns (or assigns a name) is seen to, as the match statement
   itself would be. The flag of a loop with an else (Context.Hidden.broke) likewise: after the loop what every
   break's path has assigned is, where the flag says that a break ended it. A state is the sets of locals assigned on the paths reaching a point, one
   per value of the flags known there. *)

open Hir

module S = Id_set

(* The paths reaching a point: for each valuation of the match flags known on them (flag
   variable id -> value, sorted), the locals assigned on all of them. [] when the point is
   unreachable (after return, raise, break...). *)
type state = (S.t * (int * bool) list) list

let normalise (st : state) : state = match st with
  | [] | [ _ ] -> st
  | (s, []) :: rest when List.for_all (function (_, []) -> true | _ -> false) rest -> [ (List.fold_left (fun a (b, _) -> if a == b then a else S.inter a b) s rest, []) ]
  | _ ->
    (* (a function of many matches has thousands) *)
    let rec order a b = match a, b with
      | [], [] -> 0 | [], _ -> -1 | _, [] -> 1
      | (v, x) :: a', (w, y) :: b' -> if a == b then 0 else if v <> w then Int.compare v w else if x <> y then (if x then 1 else -1) else order a' b' in
    let rec merged = function
      | (s, k) :: (s', k') :: rest when order k k' = 0 -> merged (((if s == s' then s else S.inter s s'), k) :: rest)
      | x :: rest -> x :: merged rest
      | [] -> [] in
    merged (List.stable_sort (fun (_, k) (_, k') -> order k k') st)

let join (a : state) (b : state) = normalise (a @ b)

(* What every path has assigned. *)
let assigned (st : state) =
  match st with [] -> S.empty | (s, _) :: rest -> List.fold_left (fun acc (s, _) -> S.inter acc s) s rest

let is_broke (v : var) = Context.Hidden.is_broke v.vname
let is_flag (v : var) = Context.Hidden.is_matched v.vname || is_broke v

let add v (st : state) = List.map (fun (s, k) -> (S.add v.vid s, k)) st

let set_flag (v : var) b (st : state) =
  normalise (List.map (fun (s, k) -> (S.add v.vid s, List.sort compare ((v.vid, b) :: List.remove_assoc v.vid k))) st)

(* A break that leaves this loop (not one of a nested loop). *)
let rec breaks (body : stmt list) =
  List.exists (fun (s : stmt) ->
      match s.s with
      | Break -> true
      | If (_, a, b) -> breaks a || breaks b
      | Try (a, hs, b, f) -> breaks a || List.exists (fun h -> breaks h.hbody) hs || breaks b || breaks f
      | With (_, _, _, _, a) -> breaks a
      | _ -> false) body

(* The states at the breaks of the loop being followed, joined: where `while True` ends, only a
   break leaves it, so what every break's path assigned is assigned after it. *)
let at_breaks : state ref = ref []

(* [f ()], a loop's body, and the states at its breaks *)
let with_breaks f =
  let outer = !at_breaks in
  at_breaks := [];
  Fun.protect ~finally:(fun () -> at_breaks := outer) (fun () -> f (); !at_breaks)

(* Only following the paths (completes): reads are not checked. *)
let quiet = ref false

(* The ifs without an else whose test cannot fail, as the tests before leave no other value (`elif c is Color.BLUE:`
   after RED and GREEN; Check.check_if), by the statement's id, each with what may change the value between the tests, and its name.
   mypy takes
   the path past one for dead. Here it is a path of the program, as in the C++, unless a function is refused with it:
   then Passes.definite_assignment checks the function again with [close], and writes an else where one was needed
   ([closed]). Lifetime: one program (Front.load_program). *)
type tested =
  | Own of var   (* a local: no other code, unless functions share it *)
  | Still        (* a field, and no code runs between: another thread *)
  | Shared       (* a field: any code that ran between *)
let covering : (int, tested * string) Hashtbl.t = Hashtbl.create 16
let close = ref false
let closed : (int, unit) Hashtbl.t = Hashtbl.create 16

(* The module whose initialisation is checked: its variables' reads there are checked as a
   local's; elsewhere a module variable is assigned by the initialisation that ran before. *)
let init_of : string option ref = ref None

(* The locals an except clause's end unbinds (handler.hunbind), by id: the clause's line, for
   the message. *)
let unbound_by : (int, Syntax.Ast.loc) Hashtbl.t = Hashtbl.create 8

(* Dynamic code's: a local's first value, "unbound" (Dynamic.local_declaration), is no assignment, and `del v` gives it that value;
   a read that may come before one is recorded (by its variable and place) for the VM to check,
   where typed code's is an error: true for a local the function captured (a free variable, whose
   error is a NameError) *)
let dynamic_fn = ref false
let captured_here = ref S.empty
let maybe_unbound : (int * Syntax.Ast.loc, bool) Hashtbl.t = Hashtbl.create 8

(* ... and those of a local with a hint, or a def's, which has no such value: a flag says whether it is set (Unset_locals) *)
let unset_reads : (int * Syntax.Ast.loc, unit) Hashtbl.t = Hashtbl.create 8

(* Dynamic code's locals that a closure may read while they are "unbound": not assigned on every
   path to where the closure is made, or unbound by an except clause. Filled as the functions
   making the closures are checked (Passes.definite_assignment checks them until it stands);
   the closure's reads of them are in maybe_unbound too, and raise CPython's NameError. *)
let maybe_free : (int, unit) Hashtbl.t = Hashtbl.create 8
(* The module variables of dynamic code declared so, by id (note_unbound_globals) *)
let unbound_first : (int, unit) Hashtbl.t = Hashtbl.create 8
let is_unbound_value (e : expr) = match e.e with Call (Builtin { bk = Dyn "builtin:unbound"; _ }, [], _) -> true | _ -> false

(* The locals the except clauses of a body unbind at their ends, with the clauses' lines, for the
   paths that do not run through the body once from its start to its end: a loop's next pass and
   what follows it, a handler or a finally the body may leave to at any place, what follows a with
   whose __exit__ swallows an exception. [leaving]: a clause that only leaves the function or the
   loop counts too (a finally still runs after it); [breaking]: one that breaks the loop does
   (what follows the loop). *)
let rec leaves_only ~breaking (body : stmt list) =
  let plain before =
    not (List.exists (exists_stmt (fun s -> match s.s with Break | Continue | Return _ -> true | _ -> false)) before) in
  match List.rev body with
  | { s = Return _ | Raise _; _ } :: before -> plain before
  | { s = Break; _ } :: before -> (not breaking) && plain before
  | _ -> false

and unbinds ?(breaking = false) ~leaving (body : stmt list) : (var * Syntax.Ast.loc) list =
  List.concat_map (fun (s : stmt) ->
      match s.s with
      | Try (b, hs, o, f) ->
        (* a clause that ends in a return may still raise, to a handler or a with around it *)
        unbinds ~breaking ~leaving:(leaving || hs <> []) b
        @ List.concat_map (fun h ->
            (match h.hunbind with Some v when leaving || not (leaves_only ~breaking h.hbody) -> [ (v, h.hloc) ] | _ -> [])
            @ unbinds ~breaking ~leaving h.hbody) hs
        @ unbinds ~breaking ~leaving o @ unbinds ~breaking ~leaving f
      | With (_, _, _, _, b) -> unbinds ~leaving:true b
      | Assign (v, x) when is_unbound_value x -> [ (v, s.sloc) ]   (* `del v` *)
      (* a break in a nested loop leaves that one *)
      | While _ | ForRange _ | ForList _ | ForIter _ -> List.concat_map (unbinds ~breaking:true ~leaving) (stmt_blocks s)
      | _ -> List.concat_map (unbinds ~breaking ~leaving) (stmt_blocks s)) body

(* [st] without those locals *)
let forget (vs : (var * Syntax.Ast.loc) list) (st : state) =
  if vs = [] then st
  else begin
    if not !quiet then
      List.iter (fun ((v : var), loc) -> if not (Hashtbl.mem unbound_by v.vid) then Hashtbl.replace unbound_by v.vid loc) vs;
    List.map (fun (s, k) -> (List.fold_left (fun s ((v : var), _) -> S.remove v.vid s) s vs, k)) st
  end

(* The module variables an except clause of their module's top unbinds, by id: the clause's
   place. Filled from every module's initialisation before the functions are checked. *)
let unbound_globals : (int, Syntax.Ast.loc) Hashtbl.t = Hashtbl.create 8

let note_unbound_globals (init : func) =
  List.iter (fun ((v : var), loc) -> if v.vglobal <> None then Hashtbl.replace unbound_globals v.vid loc)
    (* (less the variables that dynamic code's top begins with as "unbound", which nothing unbinds: Dynamic.module_) *)
    (unbinds ~leaving:true (List.filter (fun (s : stmt) -> match s.s with Assign (_, x) -> not (is_unbound_value x) | _ -> true) init.body))

(* The fields that the __init__ being checked assigns first below its top level (in an if's
   branches, a with, a try): by name, an id beside the locals' and the place of the first
   assignment. Decl.init_shape sees to the others. *)
let fields : (string, int * Syntax.Ast.loc) Hashtbl.t = Hashtbl.create 8

(* [self] used before a field of it is there: an error, but in a class of dynamic code, whose fields then have
   their set bits (as Decl.init_shape does) *)
let init_class : cls option ref = ref None

(* Whether the method being checked is a dataclass's __post_init__: it may use self before it has assigned the fields
   that are its to assign, which then have their set bits (Unset.late_fields) *)
let post_init = ref false
let post_returns : state ref = ref []   (* the states where it returns *)

let too_early loc text =
  match !init_class with
  | Some c when !dynamic_fn && c.ckind = CKPlain && not c.dataclass -> (generic_of c).init_skipped <- true
  | _ -> Syntax.Diag.error loc "%s: assign the fields first in %s" text (if !post_init then "__post_init__" else "__init__")

let field_id (f : field) = Option.map fst (Hashtbl.find_opt fields f.fname)

(* [self] handed on, where [set] is assigned: it has every field. *)
let whole_self set loc =
  if not !quiet && not !post_init && Hashtbl.fold (fun _ (id, _) found -> found || not (S.mem id set)) fields false then
    too_early loc "self is used before every field is assigned"

let read_field set loc (f : field) =
  match field_id f with
  | Some id when not !quiet && not (S.mem id set) ->
    too_early loc (Printf.sprintf "self.%s may be read before it is assigned" f.fname)
  | _ -> ()

(* A read, where [set] is assigned. *)
let rec read (set : S.t) (e : expr) =
  match e.e with
  | _ when !quiet -> ()
  | Local v when Context.Hidden.is_asked v.vname -> ()
  | Local v when !dynamic_fn && v.vglobal = None && not (S.mem v.vid set) ->
    (* (only a local declared as an Any starts unbound: Anys declares it. One of another type has a flag beside it: Unset_locals) *)
    if v.vty = TAny && Types.mixed_now () && not (Types.hinted_var v) then
      (let said = v.vname ^ " may be unbound here" in if not (Anys.is_left !Syntax.Diag.file e.loc said) then Anys.fail !Syntax.Diag.file e.loc said);
    if v.vty = TAny then Hashtbl.replace maybe_unbound (v.vid, e.loc) (S.mem v.vid !captured_here)
    else Hashtbl.replace unset_reads (v.vid, e.loc) ()
  (* (one of the module's, read in its top: declared "unbound" too, Dynamic.module_) *)
  | Local v when !dynamic_fn && v.vglobal <> None && v.vglobal = !init_of && v.vty = TAny && Hashtbl.mem unbound_first v.vid && not (S.mem v.vid set) ->
    Hashtbl.replace maybe_unbound (v.vid, e.loc) true
  | Local v when v.vglobal <> None && v.vglobal <> !init_of ->
    (match Hashtbl.find_opt unbound_globals v.vid with
     | Some (loc : Syntax.Ast.loc) when not !dynamic_fn ->
       (* as mypy --strict (a deleted variable, for every function of the module) *)
       Syntax.Diag.error e.loc
         "module variable %s may be unbound here: the except clause at line %d of its module's top deletes its `as` name %s at its end, as CPython does (CPython raises NameError when this read runs after the clause); use another name in the clause"
         v.vname loc.line v.vname
     | _ -> ())
  | Local v when not (S.mem v.vid set) && Hashtbl.mem unbound_by v.vid ->
    (* a compile-time difference: CPython raises UnboundLocalError only where the read runs after
       the clause ran *)
    Syntax.Diag.error e.loc
      "%s may be unbound here: the except clause at line %d deletes its `as` name %s at its end, as CPython does (CPython raises UnboundLocalError when this read runs after the clause); use another name in the clause, or assign %s again before this read"
      v.vname (Hashtbl.find unbound_by v.vid).line v.vname v.vname
  | Local v ->
    if not (S.mem v.vid set) then
      Syntax.Diag.error e.loc "%s may be used before it is assigned" v.vname
  | Closure f ->
    (* read when it is made; a nested function calling itself reads its own cell later *)
    if !dynamic_fn then
      List.iter (fun (v : var) -> if v.vglobal = None && v.vty = TAny && not (S.mem v.vid set) then Hashtbl.replace maybe_free v.vid ()) f.captures;
    List.iter (fun (v : var) ->
        if not ((v.boxed && (v.vname = f.name || v.vforward <> None)) || Hashtbl.mem maybe_free v.vid) then
          read set (mk (Local v) v.vty e.loc)) f.captures
  | _ -> ()

(* The locals assigned after an expression, given those assigned before it: its operands in the
   order they run (Hir.evaluated), each after what the earlier ones assign (`:=`). *)
let rec expr (set : S.t) (e : expr) : S.t =
  match e.e with
  | Local _ -> read set e; set
  | Closure f -> read set e; if f.captures_self <> None then whole_self set e.loc; set
  | Self -> whole_self set e.loc; set
  | Field ({ e = Self; _ }, _, f) -> read_field set e.loc f; set
  (* the base's __post_init__ assigns the fields of the dataclass it is of *)
  | Call (Super ({ mname = "__post_init__"; _ } as m), { e = Self; _ } :: xs, _) when !post_init ->
    List.fold_left (fun set f -> match field_id f with Some id -> S.add id set | None -> set) (List.fold_left expr set xs)
      (List.filter by_post_init (dc_fields m.mcls))
  (* its static and class methods read no field; the base's __init__ sets its own *)
  | Call (Method m, { e = Self; _ } :: xs, order) when Hashtbl.length fields > 0 && (is_class_level m || is_host_accessor m || m.mname = "__init__") ->
    (* (the arguments' places in the order, less self's) *)
    List.fold_left expr set (evaluated { e with e = Call (Method m, xs, List.filter_map (fun i -> if i = 0 then None else Some (i - 1)) order) })
  | Comp (b, _) -> assigned_or set (block [ (set, []) ] b)
  | And _ | Or _ | Not _ -> let t, f = cond set e in S.inter t f
  | IfExp (c, a, b) -> let t, f = cond set c in S.inter (expr t a) (expr f b)
  | Chain (a :: b :: rest, _) ->
    (* a later operand runs only where the comparisons before it hold *)
    let two = expr (expr set a) b in
    ignore (List.fold_left expr two rest);
    two
  | _ -> List.fold_left expr set (evaluated e)

(* The same for a condition: after it where it holds, and where it does not. *)
and cond (set : S.t) (e : expr) : S.t * S.t =
  match e.e with
  | Not x -> let t, f = cond set x in (f, t)
  | Truth x when x.ty = TBool -> cond set x
  | And (x :: rest) ->
    List.fold_left (fun (t, f) y -> let t', f' = cond t y in (t', S.inter f f')) (cond set x) rest
  | Or (x :: rest) ->
    List.fold_left (fun (t, f) y -> let t', f' = cond f y in (S.inter t t', f')) (cond set x) rest
  | Chain (a :: b :: rest, _) ->
    let two = expr (expr set a) b in
    (List.fold_left expr two rest, two)
  | Comp (b, r) when (match List.rev b with { s = Assign (v, { ty = TBool; _ }); _ } :: _ -> v == r | _ -> false) ->
    (* a test held in a local (Check.check_cond) *)
    let last, first = match List.rev b with l :: before -> (l, List.rev before) | [] -> assert false in
    let set = assigned_or set (block [ (set, []) ] first) in
    (match last.s with
     | Assign (v, x) -> let t, f = cond set x in (S.add v.vid t, S.add v.vid f)
     | _ -> assert false)
  | _ -> let s = expr set e in (s, s)

(* (a comprehension's statements always run on, or raise) *)
and assigned_or set (st : state) = if st = [] then set else S.union set (assigned st)

and block (st : state) (body : stmt list) : state = List.fold_left stmt st body

and stmt (st : state) (s : stmt) : state =
  match st with
  | [] -> []
  | _ -> (
    let set = assigned st in
    (* what expressions assign (`:=`), on every path *)
    let with_ set' st = List.map (fun (s, k) -> (S.union s set', k)) st in
    let after set' = if S.equal set' set then st else with_ set' st in
    let e x = after (expr set x) in
    let es xs = after (List.fold_left expr set xs) in
    match s.s with
    | Assign (v, { e = Bool b; _ }) when is_flag v -> set_flag v b st
    | Assign (v, x) when is_unbound_value x -> List.map (fun (s, k) -> (S.remove v.vid s, k)) st
    | Assign (v, x) -> add v (e x)
    | ExprStmt { e = Call (Builtin { bk = AssertFail; _ }, xs, _); _ } -> ignore (es xs); []   (* assert_never(): unreachable *)
    | SetField ({ e = Self; _ }, _, f, x) ->
      let st = match x.e with Self -> st | _ -> e x in   (* (`self.next = self` stores what nothing reads yet) *)
      (match field_id f with Some id -> List.map (fun (s, k) -> (S.add id s, k)) st | None -> st)
    | AugField ({ e = Self; _ }, _, f, _, x) -> read_field set s.sloc f; e x
    | SetField _ | SetIndex _ | AugField _ | AugIndex _ | ExprStmt _ | BaseInit _ -> es (stmt_operands s)
    | AugLocal (v, _, x) -> es [ mk (Local v) v.vty s.sloc; x ]
    | Unpack (vs, x) -> List.fold_left (fun acc v -> add v acc) (e x) vs
    | Yield (x, v) | YieldFrom (x, v) | Await (x, v) -> let st = e x in (match v with Some v -> add v st | None -> st)
    | If ({ e = Not { e = Local v; _ }; _ }, b, o) when is_flag v ->
      (* `if not matched:`: the paths where no case matched run it, the others skip it *)
      let runs = List.filter (fun (_, k) -> List.assoc_opt v.vid k <> Some true) st in
      let skips = List.filter (fun (_, k) -> List.assoc_opt v.vid k <> Some false) st in
      let after = join (block runs b) (block skips o) in
      (* (the else of a loop is the one place that asks its flag) *)
      if is_broke v then normalise (List.map (fun (s, k) -> (s, List.remove_assoc v.vid k)) after) else after
    | If ({ e = Local v; _ }, b, o) when is_flag v ->
      (* `if matched_alt:`, the last test of a | pattern's flag: its value is not kept after it *)
      let runs = List.filter (fun (_, k) -> List.assoc_opt v.vid k <> Some false) st in
      let skips = List.filter (fun (_, k) -> List.assoc_opt v.vid k <> Some true) st in
      let after = join (block runs b) (block skips o) in
      normalise (List.map (fun (s, k) -> (s, List.remove_assoc v.vid k)) after)
    | If (c, b, []) when !close && Hashtbl.mem covering s.id ->
      let t, f = cond set c in
      let runs = block (after t) b and skips = after f in
      if runs = [] || not (S.subset (assigned runs) (assigned skips)) then begin
        Hashtbl.replace closed s.id ();
        runs
      end
      else join runs skips
    | If (c, b, o) -> let t, f = cond set c in join (block (after t) b) (block (after f) o)
    (* a loop's head (a while's test, each pass) and what follows it: also after a pass, whose
       except clauses may have unbound their `as` names; what follows it also after a break *)
    | While ({ e = Bool true; _ }, b) when not (breaks b) -> ignore (loop (loop_head st b) b); []   (* while True without break *)
    | While ({ e = Bool true; _ }, b) ->   (* left by a break only *)
      loop_after (with_breaks (fun () -> ignore (block (loop_head st b) b))) b
    | While (c, b) ->
      let head = loop_head st b in
      let t, f = cond (assigned head) c in
      let left = loop (with_ t head) b in
      (* left where the test fails, or by a break of the body, which runs where it held *)
      loop_after (join (with_ f st) left) b
    | ForRange (v, a, b, _, body) -> let st = es [ a; b ] in let left = loop (add v (loop_head st body)) body in loop_after (join st left) body
    | ForList (v, l, body) -> let st = e l in let left = loop (add v (loop_head st body)) body in loop_after (join st left) body
    | ForIter (v, g, body) -> let st = e g in let left = loop (add v (loop_head st body)) body in loop_after (join st left) body
    | Return x ->
      Option.iter (fun x -> ignore (e x)) x;
      if !post_init then post_returns := join !post_returns st;
      []
    | Break -> at_breaks := join !at_breaks st; []
    | Continue -> []
    | Pass | SuperInit -> st
    | Raise (x, _) -> Option.iter (fun x -> ignore (e x)) x; []
    | Try (b, hs, o, f) ->
      (* (what the finally unbinds, the name of an except clause that Dynamic.except_names wrote so, is so on every way out) *)
      let unbound = List.filter_map (fun (s : stmt) -> match s.s with Assign (v, x) when is_unbound_value x -> Some (v, s.sloc) | _ -> None) f in
      let breaks_before = !at_breaks in
      if unbound <> [] then at_breaks := [];
      let normal = block (block st b) o in
      (* a handler may start anywhere in the body *)
      let caught = forget (unbinds ~leaving:true b) st in
      let ends = List.fold_left (fun acc h ->
          let start = match h.hvar with Some v -> add v caught | None -> caught in
          let before = !at_breaks in
          at_breaks := [];
          let after = block start h.hbody in
          (* a break out of the clause deletes its `as` name too *)
          let left = match h.hunbind with
            | Some v -> List.map (fun (s, k) -> (S.remove v.vid s, k)) !at_breaks
            | None -> !at_breaks in
          at_breaks := join before left;
          (* the clause's end deletes the `as` name: the local of that name is unbound after it *)
          let after = match h.hunbind with
            | Some v ->
              if not !quiet then Hashtbl.replace unbound_by v.vid h.hloc;
              List.map (fun (s, k) -> (S.remove v.vid s, k)) after
            | None -> after in
          join acc after) normal hs in
      (* the finally runs on every path; it may assume only what held before the try, less the
         locals a clause's end unbinds *)
      if unbound <> [] then at_breaks := join breaks_before (forget unbound !at_breaks);
      let fin = block (forget (unbinds ~leaving:true [ s ]) st) f in
      (match (ends, fin) with
       | [], _ | _, [] -> []
       | _ -> let extra = assigned fin in forget unbound (List.map (fun (s, k) -> (S.union s extra, k)) ends))
    | With (m, v, _, exit, body) ->
      let st = e m in
      let start = match v with Some v -> add v st | None -> st in
      let after = block start body in
      (* an __exit__ that can return True may swallow an exception anywhere in the body, which
         runs after the `as` name is bound (__exit__ is not called when __enter__ raises) *)
      if exit_may_swallow m exit then join after (forget (unbinds ~leaving:true body) start) else after)

and loop_head (st : state) (body : stmt list) = forget (unbinds ~leaving:false body) st

and loop_after (st : state) (body : stmt list) = forget (unbinds ~breaking:true ~leaving:false body) st

(* a loop that may end without a break: what its body assigns may not be assigned after it, but where a flag says
   that a break ended it (the states at its breaks, which this gives) *)
and loop st body = with_breaks (fun () -> ignore (block st body))

(* Whether a path runs on past the end of [body]. *)
let completes (body : stmt list) =
  quiet := true;
  Fun.protect ~finally:(fun () -> quiet := false) (fun () -> block [ (S.empty, []) ] body <> [])

let params (ps : param list) = List.fold_left (fun acc p -> S.add p.pvar.vid acc) S.empty ps

(* A function returning a value may not reach its end (CPython would return None). *)
let check_end ~ret ~(loc : Syntax.Ast.loc) ~what (st : state) =
  if st <> [] && ret <> TNone then
    Syntax.Diag.error loc "%s can reach its end without returning a %s" what (ty_name ret)

(* [params]: a local that is none of them is first declared "unbound" (Dynamic.local_declaration), which is no `del` *)
let note_free md ~params (body : stmt list) =
  if Hashtbl.mem Types.dynamic_mods md then begin
    let declared = Hashtbl.create 8 in
    let body = List.filter (fun (s : stmt) -> match s.s with
        | Assign (v, x) when is_unbound_value x && not (S.mem v.vid params || Hashtbl.mem declared v.vid) -> Hashtbl.replace declared v.vid (); false
        | _ -> true) body in
    List.iter (fun ((v : var), _) -> if v.vglobal = None && v.vty = TAny then Hashtbl.replace maybe_free v.vid ()) (unbinds ~leaving:true body)
  end

(* A module's variables declared "unbound", by its initialisation *)
let note_unbound_first (init : stmt list) =
  List.iter (fun (s : stmt) -> match s.s with Assign (v, x) when v.vglobal <> None && is_unbound_value x -> Hashtbl.replace unbound_first v.vid () | _ -> ()) init

let check_func (f : func) =
  if f.name = Names.hidden "init" then note_unbound_first f.body;
  (* a closure's captures were assigned when it was made *)
  let assigned = List.fold_left (fun s (v : var) -> if Hashtbl.mem maybe_free v.vid then s else S.add v.vid s) (params f.fsig.params) f.captures in
  note_free f.fmod ~params:(params f.fsig.params) f.body;
  captured_here := List.fold_left (fun s (v : var) -> S.add v.vid s) S.empty f.captures;
  init_of := (if f.name = Names.hidden "init" then Some f.fmod else None);
  dynamic_fn := Hashtbl.mem Types.dynamic_mods f.fmod;
  let st = Fun.protect ~finally:(fun () -> init_of := None; dynamic_fn := false) (fun () -> block [ (assigned, []) ] f.body) in
  if f.generator = None then check_end ~ret:f.fsig.ret ~loc:f.floc_ ~what:f.name st

(* Field [f] is not assigned by the __post_init__ [m]: at the field where [m]'s class declares it, else at [m] *)
let not_by_post_init (m : meth) f =
  let c = generic_of m.mcls in
  match List.find_opt (fun (g : field) -> g.fname = f) c.fields with
  | Some g ->
    Syntax.Diag.error g.floc "field %s is not in __init__ (init=False) and has no default, and __post_init__ (line %d) does not itself assign it on every path: assign it on each, or give it a default or a default_factory"
      f m.mloc.line
  | None ->
    Syntax.Diag.error m.mloc "this __post_init__ replaces the one that assigns self.%s, a field of a class above %s, and does not assign it on every path: call super().__post_init__()"
      f c.cname

(* A dataclass [c]'s fields that __post_init__ is to assign, where it has none of its own: the inherited one assigns
   those of the dataclass it is of *)
let check_post_init (c : cls) =
  let mine = List.filter by_post_init c.fields in
  if c.dataclass && mine <> [] && not (List.exists (fun (m : meth) -> m.mname = "__init__" || m.mname = "__post_init__") c.methods) then
    let f = List.hd mine in
    Syntax.Diag.error f.floc "field %s is not in __init__ (init=False) and has no default: give it a default or a default_factory, or assign it in __post_init__" f.fname

(* The fields of [m]'s class, an __init__, that it assigns below its top level before any
   statement of the top level does. *)
let note_fields (m : meth) =
  Hashtbl.reset fields;
  init_class := Some m.mcls;
  let own = (generic_of m.mcls).fields and at_top = Hashtbl.create 8 in
  let rec note top (s : stmt) =
    (match s.s with
     | SetField ({ e = Self; _ }, _, f, _) when List.exists (fun (g : field) -> g.fname = f.fname) own && not (is_instance_attribute m.mcls f.fname) ->
       if top then Hashtbl.replace at_top f.fname ()
       else if not (Hashtbl.mem at_top f.fname || Hashtbl.mem fields f.fname) then
         Hashtbl.replace fields f.fname (-1 - Hashtbl.length fields, s.sloc)
     | _ -> ());
    List.iter (List.iter (note false)) (stmt_blocks s) in
  List.iter (note true) m.mbody

(* The same of a __post_init__: the fields of its class, and of the dataclass above it, that are its to assign *)
let note_post_fields (m : meth) =
  Hashtbl.reset fields;
  init_class := Some m.mcls;
  post_init := true;
  post_returns := [];
  let rec nearest (c : cls) = let c = generic_of c in if c.dataclass then dc_fields c else match c.base with Some b -> nearest b | None -> [] in
  List.iter (fun f -> if by_post_init f then Hashtbl.replace fields f.fname (-1 - Hashtbl.length fields, m.mloc)) (nearest m.mcls)

let check_meth (m : meth) =
  if m.mcls.ckind = CKProtocol then () else
  let () = dynamic_fn := Hashtbl.mem Types.dynamic_mods m.mcls.cmod in
  note_free m.mcls.cmod ~params:(params m.msig.params) m.mbody;
  captured_here := S.empty;
  if m.mname = "__init__" then note_fields m;
  if m.mname = "__post_init__" then note_post_fields m;
  let st = Fun.protect ~finally:(fun () -> dynamic_fn := false; post_init := false; post_returns := []; Hashtbl.reset fields) (fun () ->
      let st = block [ (params m.msig.params, []) ] m.mbody in
      let set = assigned (st @ !post_returns) in
      (* (the first of them, by its place) *)
      let missing = if st = [] && !post_returns = [] then [] else Hashtbl.fold (fun f (id, loc) acc -> if S.mem id set then acc else (loc, f) :: acc) fields [] in
      (match List.sort compare missing with
       | (_, f) :: _ when !post_init -> not_by_post_init m f
       | (loc, f) :: _ -> Syntax.Diag.error loc "self.%s is assigned only on some paths: every path through __init__ must assign every field" f
       | [] -> ());
      st) in
  (* __exit__ -> bool too, as mypy asks (a missing return): its end returns None, a false *)
  if m.mname <> "__init__" then check_end ~ret:m.msig.ret ~loc:m.mloc ~what:m.mname st
