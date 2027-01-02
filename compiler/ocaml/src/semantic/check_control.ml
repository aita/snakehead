(* SPDX-License-Identifier: MIT *)
(* Checking if, while, for, try, with, return and raise. *)

open Hir
open Context
open Types
open Narrow
open Builtins
open Check_base
open Check_tools
open Check_names
open Check_comprehensions
open Check_inferred
open Check_dunders
open Check_arguments
open Check_generics
open Check_attributes
open Check_reflection
open Check_operators
open Check_iterators
open Check_expr
module A = H1.Tree
module W = H1.Walk

(* Whether mypy types [e] as Any where Snakehead does not: getattr(x, "a") without a default (Snakehead
   knows the attribute's type, mypy's getattr gives Any), and what operates on one, which mypy
   types Any in turn (arithmetic, an attribute, an index, a method call). *)
let rec mypy_reads_as_any (e : A.expr) =
  match e.desc with
  | A.Call ({ desc = A.Name ("getattr", _); _ }, [ _; _ ], []) -> true
  | A.BinOp (a, _, b) -> mypy_reads_as_any a || mypy_reads_as_any b
  | A.UnaryOp ((A.Invert | A.UAdd | A.USub), a) | A.Attribute (a, _) | A.Subscript (a, _)
  | A.Call ({ desc = A.Attribute (a, _); _ }, _, _) ->
    mypy_reads_as_any a
  | _ -> false

(* An if statement: each branch sees what the condition narrows *)
let check_if fs loc (test : A.expr) (body : A.stmt list) (orelse : A.stmt list) =
  match static_test fs test with
  | Some b -> check_block fs (if b then body else orelse)
  | None ->
  let one s = [ mk_stmt s loc ] in
  let c = check_cond fs test in
  prove fs (surely_read test) test;
  let then_n, else_n = narrowings fs c in
  let then_n = match List.find_opt (fun (e, _) -> e == test) !match_narrowing with Some (_, n) -> with_subjects fs n @ then_n | None -> then_n in
  let saved = fs.narrowed in
  fs.narrowed <- then_n @ saved;
  (* the else branch does not run after the body: it starts from the count of code run before
     (Narrow.code_ran), and after the if the count is the larger of the branches that run on *)
  let ran = !code_ran in
  let b = check_block fs body in
  let then_ran = !code_ran in
  code_ran := ran;
  let then_end = fs.narrowed in
  fs.narrowed <- else_n @ saved;
  let o = check_block fs orelse in
  let else_end = fs.narrowed in
  let else_ran = !code_ran in
  code_ran := (match (exits ~is_exit:(is_sys_exit fs) body, exits ~is_exit:(is_sys_exit fs) orelse) with
      | true, false -> else_ran
      | false, true -> then_ran
      | _ -> max then_ran else_ran);
  (* after `if x is None: return`, what the other branch narrows holds on *)
  let kept =
    match (exits ~is_exit:(is_sys_exit fs) body, exits ~is_exit:(is_sys_exit fs) orelse) with
    | true, false -> kill_assigned fs (else_n @ saved) orelse
    | false, true -> kill_assigned fs (then_n @ saved) body
    | _ -> kill_assigned fs saved (body @ orelse) in
  (* and what every branch that runs on ends with: after `if self.kids is None: self.kids = []`,
     the field holds a list on both ways *)
  let ends = (if exits ~is_exit:(is_sys_exit fs) body then [] else [ then_end ]) @ (if exits ~is_exit:(is_sys_exit fs) orelse then [] else [ else_end ]) in
  fs.narrowed <- add_missing kept (meet ends);
  let st = mk_stmt (If (c, b, o)) loc in
  if orelse = [] && not (dynamic_now ()) then
    Option.iter (fun (key, tested) ->
        let tested = ref tested and name = ref "the value" in
        let rec path (x : expr) = match x.e with
          | Local v -> v.vname
          | Self -> "self"
          | Field (o, _, f) -> path o ^ "." ^ Syntax.Own_member.unmarked f.fname
          | NotNone (y, _) | UnionGet (y, _) | NarrowedAs (y, _, _, _) | Widen y -> path y
          | _ -> "the value" in
        iter_expr (fun (x : expr) ->
            (match x.e with Local v when v.vid = key -> tested := Defassign.Own v | _ -> ());
            if base_key x = Some key then name := path x) c;
        Hashtbl.replace Defassign.covering st.id (!tested, !name)) (leaves_nothing else_n);
  [ st ]

(* for ... else, while ... else: the else block runs when the loop ends without a break.
   Without a break of the loop's own, it is the statements after the loop; with one, a hidden
   flag the breaks set:
     broke = False
     for t in it:  ...  broke = True; break  ...
     if not broke: <else block>
   (a break of a nested loop is that loop's; one in a nested loop's else block is this one's) *)
let loop_else fs loc (body : A.stmt list) (orelse : A.stmt list) (make : A.stmt list -> A.stmt_desc) =
  let flag = Hidden.broke loc in
  let found = ref false in
  let rec block (b : A.stmt list) = List.concat_map stmt b
  and stmt (s : A.stmt) =
    let re d = [ { s with s = d } ] in
    match s.s with
    | A.Break ->
      found := true;
      [ { s with s = A.Assign ([ a_name flag s.sloc ], A.mk (A.Constant (A.Bool true)) s.sloc) }; s ]
    | A.If (c, b, o) -> re (A.If (c, block b, block o))
    | A.With (items, b) -> re (A.With (items, block b))
    | A.Try (b, hs, o, f) -> re (A.Try (block b, List.map (fun (h : A.handler) -> { h with hbody = block h.hbody }) hs, block o, block f))
    | A.Match (x, cases) -> re (A.Match (x, List.map (fun (c : A.match_case) -> { c with mbody = block c.mbody }) cases))
    | A.For (t, it, b, o) -> re (A.For (t, it, b, block o))
    | A.While (c, b, o) -> re (A.While (c, b, block o))
    | _ -> [ s ] in
  let body' = block body in
  let loop = { A.s = make body'; sloc = loc } in
  if not !found then List.concat_map (check_stmt fs) (loop :: orelse)
  else begin
    Hashtbl.replace fs.local_names flag ();
    let init = { A.s = A.Assign ([ a_name flag loc ], A.mk (A.Constant (A.Bool false)) loc); sloc = loc } in
    let after = { A.s = A.If (A.mk (A.UnaryOp (A.Not, a_name flag loc)) loc, orelse, []); sloc = loc } in
    List.concat_map (check_stmt fs) [ init; loop; after ]
  end

(* A while loop *)
let check_while fs loc (test : A.expr) (body : A.stmt list) (orelse : A.stmt list) =
  let one s = [ mk_stmt s loc ] in
  if orelse <> [] then error loc "while ... else is not supported yet";
  (* the condition and the body run again after the body: no narrowing the body may undo (nor
     a Literal field's, which a call in the body could) *)
  let start, counted = enter_loop (kill_assigned fs fs.narrowed body) in
  fs.narrowed <- start;
  (* the test runs again after any pass: anything may have run before it (Narrow.frames) *)
  bump ();
  counted ();
  let brk = ref !code_ran and cont = ref !code_ran and at_test = ref [] in
  let c, b = within (FLoop { brk; cont }) (fun () ->
      (* (what was told of its fields is of the first test's alone) *)
      List.iter (fun n -> match lookup_local fs n with
          | Some v -> fs.narrowed <- List.filter (fun (id, _) -> id >= 0 || key_root id <> v.vid) fs.narrowed
          | None -> ()) (W.walrus_in test);
      let before = fs.narrowed in
      let c = check_cond fs test in
      (* `while (node := node.next) is not None`: what narrowed node before the loop holds before
         the next test too only where this one gives it (the body does not assign node, or
         [start] would not have it) *)
      let holds = fst (narrowings fs c) in
      let lost = List.filter (fun vid -> match List.assoc_opt vid before with
          | Some t -> (match List.assoc_opt vid holds with Some u -> not (equal_ty t u) | None -> true)
          | None -> false) (walrus_ids c) in
      let c = if lost = [] then c else (fs.narrowed <- drop_vars lost before; forget_met [ test ]; check_cond fs test) in
      let saved = fs.narrowed in
      fs.narrowed <- fst (narrowings fs c) @ saved;
      fs.loops <- fs.loops + 1;
      let b = check_block fs body in
      fs.loops <- fs.loops - 1;
      at_test := saved;
      fs.narrowed <- kill_assigned fs saved body;
      (c, b)) in
  join [ !brk; !cont ];
  (* a loop that no `break` leaves ends where its test does not hold, and nothing runs between: what that narrows holds after it *)
  if not (W.breaks body) then begin
    let after = fs.narrowed in
    fs.narrowed <- !at_test;
    let ends = snd (narrowings fs c) in
    fs.narrowed <- ends @ after
  end;
  (* under a host that drives the program collect_for() gives False each time *)
  if exists_expr (fun x -> match x.e with Call (Builtin { info = { bcall = CFunc "snakehead::collect_for"; _ }; _ }, _, _) -> true | _ -> false) c then
    Syntax.Diag.warn Syntax.Diag.May_diff test.loc ~hint:"call it once a frame, or count the turns: for _ in range(100): if collect_for(us): break"
      "a loop until collect_for() is True never ends under a host that drives the program, where it does nothing and returns False";
  one (While (c, b))

(* A loop over a value [it] of another type: a list, a dict's keys, a str's code points, a
   generator ([loop]: check_for's). *)
let rec for_iterate fs (iter : A.expr) loop (it : expr) =
  match it.e with
  (* (the members of an Enum of dynamic code: objects of the class) *)
  | TypeRef (TClass c as t) when dynamic_now () && Dynamic.is_enum_class c && not (Dynamic.is_value_enum c) ->
    (* (each is read as one: a list of Anys says nothing of its items, and a loaded module's image has to prove what they are) *)
    let l = iter.loc in
    let xs = dyn_to l ~target:(TList TAny) (dyn "builtin:list" TAny l [ to_any l it ]) in
    let member = declare_var fs l (Hidden.enum_item l) TAny in
    Hashtbl.replace fs.local_names member.vname ();
    let id = fresh_id () in   (* (before the body's: ids go up in the order statements run) *)
    Hashtbl.replace pctx.stmt_ids id l;
    loop t (fun var b ->
        let item = { (mk_stmt (Assign (var, dyn_to l ~target:t (mk (Local member) TAny l))) l) with id } in
        ForList (member, xs, item :: b))
  | _ ->
  let it = enum_class_value fs (settle (Raises "'NoneType' object is not iterable") it) in
  let it = match it.ty with TSet _ -> as_seq it | _ -> it in
  loop_over := Some it;
  match it.ty with
  | TList t -> loop t (fun var b -> ForList (var, it, b))
  | TTupleOf t -> loop t (fun var b -> ForList (var, as_seq it, b))
  | TDict (k, _) -> loop k (fun var b -> ForList (var, it, b))   (* a dict iterates its keys *)
  | TDictView (w, k, v) -> loop (dview_elt w k v) (fun var b -> ForList (var, it, b))   (* live: the dict's iterator *)
  | TBytes | TByteArray -> loop TInt (fun var b -> ForList (var, it, b))   (* each byte as an int *)
  | TArray t -> loop t (fun var b -> ForList (var, it, b))
  | TStr ->   (* each code point as a str *)
    let chars = call_rt_ (method_fact ~allocates:(Some "allocates a list") ~writes:false ~fails:false "chars") (TList TStr) iter.loc [ it ] [ 0 ] in
    loop TStr (fun var b -> ForList (var, chars, b))
  | TSet _ | TFrozenSet _ -> error iter.loc "a set is iterated through sorted(s): its own order is CPython's hash order"
  | TEnum en when is_flag en ->
    (* a Flag value: its members of one bit, in definition order, as CPython iterates it *)
    let ms = call_rt (runtime ~allocates:(Some "allocates a list") ~escape:ArgsPrinted (CFunc "enum_value_members_")) (TList it.ty) iter.loc [ it ] in
    loop it.ty (fun var b -> ForList (var, ms, b))
  | TClass _ when held_list fs iter.loc it "__iter__" <> None -> for_iterate fs iter loop (Option.get (held_list fs iter.loc it "__iter__"))
  | TAny | TClass _ when it.ty = TAny && dynamic_now () || dyn_boxable [ it ] ->
    (* walked one value at a time (a generator resumed for each), not closed when the loop is
       left: what holds it lets go of it *)
    let xs = call_builtin (IterOp "borrow") (TIter TAny) iter.loc [ dyn "iter" (TIter TAny) iter.loc [ it ] ] in
    loop TAny (fun var b -> ForIter (var, xs, b))
  | TAny -> any_use iter.loc "iterating it"
  | TIter t | TGen (t, _, _) -> loop t (fun var b -> ForIter (var, it, b))   (* a generator value, or a generator method's *)
  | TClass _ when Dunders.host_container it.ty <> None ->
    (* a host container: `for k in 0, 1, ...: if not k < len(o): break; x = o.at(k); body`, the length
       read again at each step, as CPython walks a class by its __getitem__ *)
    let l = iter.loc in
    let _, len, at = Option.get (Dunders.host_container it.ty) in
    let held = declare_var fs l (Hidden.host_container l) it.ty and k = declare_var fs l (Hidden.host_index l) TInt in
    Hashtbl.replace fs.local_names held.vname (); Hashtbl.replace fs.local_names k.vname ();
    let hold = mk_stmt (Assign (held, it)) l in
    let o = mk (Local held) it.ty l and i = mk (Local k) TInt l in
    let stop = mk (Not (mk (Compare (A.Lt, i, mk (Call (Method len, [ o ], [ 0 ])) TInt l)) TBool l)) TBool l in
    let left = mk_stmt (If (stop, [ mk_stmt Break l ], [])) l in
    let id = fresh_id () in   (* (before the body's: ids go up in the order statements run) *)
    Hashtbl.replace pctx.stmt_ids id l;
    let loops = loop at.msig.ret (fun var b ->
        let item = { (mk_stmt (Assign (var, mk (Call (Method at, [ o; i ], [ 0; 1 ])) at.msig.ret l)) l) with id } in
        ForRange (k, mk (Int 0L) TInt l, mk (Int (Syntax.Int_mode.max_value ())) TInt l, 1L, left :: item :: b)) in
    hold :: loops
  | TClass c when Dunders.find it.ty "__iter__" <> None -> for_iterate fs iter loop (dunder_iter fs iter.loc it c)
  (* a typed tuple: the list of its items, of one type, or of Anys in dynamic code *)
  | TTuple (t :: rest) when List.for_all (equal_ty t) rest || dyn_boxable [ it ] ->
    let xs = items_taken fs it in
    let t = match xs.ty with TList t -> t | t -> t in
    loop t (fun var b -> ForList (var, xs, b))
  | TUnion _ when operand_union it -> for_iterate fs iter loop (to_any it.loc it)
  | t -> error iter.loc "iterating a %s is not supported yet" (ty_name t)

(* A for loop's body, and the loop [make] makes of it: the body runs again after itself, so no
   narrowing it may undo holds in it or after it. *)
let loop_body fs loc (body : A.stmt list) make =
  let start, counted = enter_loop (kill_assigned fs fs.narrowed body) in
  fs.narrowed <- start;
  let saved = fs.narrowed in
  (* each pass may follow another: anything may have run before it (Narrow.frames) *)
  bump ();
  counted ();
  let brk = ref !code_ran and cont = ref !code_ran in
  fs.loops <- fs.loops + 1;
  let b = within (FLoop { brk; cont }) (fun () -> check_block fs body) in
  join [ !brk; !cont ];
  fs.loops <- fs.loops - 1;
  fs.narrowed <- kill_assigned fs saved body;
  [ mk_stmt (make b) loc ]

(* A loop's target: a name, or (`for a, b in ...`) a hidden loop variable unpacked at the top
   of the body. Gives the variable's name and the body. *)
let loop_target fs (loc : A.loc) (target : A.expr) (body : A.stmt list) =
  match target.desc with
  | A.Name (n, _) -> (n, body)
  | A.Tuple _ | A.List _ ->
    (* (a nested one, `for i, (a, b) in ...`, as its assignment unpacks it) *)
    let item = Hidden.item target.loc in
    let first_line = { loc with end_line = loc.line; end_col = loc.col } in
    Hashtbl.replace fs.local_names item ();
    (item, { A.s = A.Assign ([ target ], A.mk (A.Name (item, A.Made)) target.loc); sloc = first_line } :: body)
  | _ -> error target.loc "only a name or a tuple is supported as a loop target yet"

let range_args fs loc (args : A.expr list) =
  let ints = List.map (fun a -> int_arg fs a "range() takes ints") args in
  match ints with
  | [ stop ] -> (mk (Int 0L) TInt loc, stop, 1L)
  | [ start; stop ] -> (start, stop, 1L)
  | [ start; stop; step ] -> (
    (* a literal, a constant, or a constant expression of 64 bits (2**62) *)
    let folded = match const_int step with
      | Some s -> Some s
      | None -> if Types.const_exact step then const_value step else None in
    match folded with
    | Some 0L -> error step.loc "range() step must not be zero"
    | Some s -> (start, stop, s)
    | None -> error step.loc "range() step must be a constant yet")
  | _ -> error loc "range() takes 1 to 3 arguments"

(* list(range(a, b)) and its like in dynamic code: how many items there are is known before the first is made. More
   than a list can hold are the errors CPython gives at once (SPEC.md 4.3), not a loop that ends when memory does.
   The statements before the loop, and its bounds, held. *)
let range_room fs loc (target : A.expr) (body : A.stmt list) rloc (start : expr) (stop : expr) step =
  let whole = match fs.comp_state, body with
    | Some { cs_kind = `List; cs_append; _ }, [ s ] -> s == cs_append && A.is_name Hidden.elt target
    | _ -> false in
  let small (e : expr) = match const_int e with Some n -> Int64.abs n < 0x100000000000000L && n <> Int64.min_int | None -> false in
  (* (a module with the marker that is no ordinary program, and has no Any with the solver's hints: dynamic code's rule all the same) *)
  let dynamic = dynamic_now () || !Anys.flow_first && Hashtbl.mem marked_mods !cur_mod in
  if not (whole && dynamic && !Syntax.Int_mode.bigint) || (small start && small stop) then ([], start, stop)
  else begin
    let at desc = A.mk desc rloc in
    let int n = at (A.Constant (A.Int (Int64.to_string n))) in
    let name part = at (A.Name (Hidden.part part rloc, A.Made)) in
    let hold part x =
      let v = declare_var fs rloc (Hidden.part part rloc) TInt in
      (mk_stmt (Assign (v, x)) loc, mk (Local v) TInt rloc) in
    let first, start = hold "range_start" start in
    let second, stop = hold "range_stop" stop in
    let span = at (A.BinOp (name "range_stop", A.Sub, name "range_start")) in
    let count =
      if step = 1L then span
      else if step > 0L then at (A.BinOp (at (A.BinOp (span, A.Add, int (Int64.pred step))), A.FloorDiv, int step))
      else
        (* (the same of the range the other way round: -step may be no int of 64 bits, so step stays below 0) *)
        at (A.BinOp (at (A.BinOp (span, A.Add, at (A.UnaryOp (A.USub, int (Int64.neg (Int64.succ step)))))), A.FloorDiv, at (A.BinOp (at (A.UnaryOp (A.USub, int (Int64.neg (Int64.succ step)))), A.Sub, int 1L)))) in
    let stmt s = { A.s; sloc = loc } in
    let raised exc args = stmt (A.Raise (Some (a_call (Hidden.builtin exc) args rloc), None)) in
    let above n b = stmt (A.If (at (A.Compare (count, [ A.Gt ], [ int n ])), b, [])) in
    let checked = check_block fs [
      above 0x200000000000000L   (* (2 ** 60 bytes, 8 an item) *)
        [ above Int64.max_int [ raised "OverflowError" [ at (A.Constant (A.Str "Python int too large to convert to C ssize_t")) ] ];
          raised "MemoryError" [] ] ] in
    ((first :: second :: checked), start, stop)
  end

(* The type of a for's variable whose values are Anys, or of a name in a tuple of targets: the class that the solver has for
   all it ever holds *)
let target_class (target : A.expr) =
  if not (mixed_now ()) then None
  else match !Types.target_objects !cur_mod target.loc with
    | None -> None
    | Some (names, none) ->
      let cls (m, n) = match Option.bind (Hashtbl.find_opt pctx.module_globals m) (fun g -> Hashtbl.find_opt g n) with
        | Some (GClass c) when c.tparams = [] -> Some (generic_of c) | _ -> None in
      match List.map cls names with
      | Some c :: rest when List.for_all (( <> ) None) rest ->
        let line (c : cls) = c :: List.map generic_of (strict_ancestors c) in
        let rest = List.filter_map Fun.id rest in
        Option.map (fun k -> if none then TOptional (TClass k) else TClass k)
          (List.find_opt (fun k -> List.for_all (fun d -> List.memq k (line d)) rest) (line c))
      | _ -> None

(* for x in range(a, b, k) (or reversed(range(a, b, k)), [back]) where k is computed: the count of
   the values first, then each from its place *)
let computed_range fs loc (target : A.expr) rloc ~back (a : A.expr) (b : A.expr) (k : A.expr) (body : A.stmt list) =
  List.iter (fun x -> ignore (int_arg fs x "range() takes ints")) [ a; b; k ];
  let at desc = A.mk desc rloc in
  let name part = at (A.Name (Hidden.part part rloc, A.Made)) in
  let int n = at (A.Constant (A.Int (string_of_int n))) in
  let bin x op y = at (A.BinOp (x, op, y)) in
  let stmt s = { A.s; sloc = loc } in
  let set part x = stmt (A.Assign ([ name part ], x)) in
  let start = name "range_start" and step = name "range_step" and i = name "range_at" and n = name "range_count" in
  let positive = at (A.Compare (step, [ A.Gt ], [ int 0 ])) in
  let count = bin (bin (bin (bin (name "range_stop") A.Sub start) A.Add step) A.Sub (at (A.IfExp (positive, int 1, bin (int 0) A.Sub (int 1))))) A.FloorDiv step in
  let place = if back then bin (bin n A.Sub (int 1)) A.Sub i else i in
  let zero = at (A.Call (at (A.Name (Hidden.builtin "ValueError", A.Made)), [ at (A.Constant (A.Str "range() arg 3 must not be zero")) ], [])) in
  let bounds = check_block fs [
    set "range_start" a; set "range_stop" b; set "range_step" k;
    stmt (A.If (at (A.Compare (step, [ A.Eq ], [ int 0 ])), [ stmt (A.Raise (Some zero, None)) ], [])) ] in
  bounds @
  if not !Syntax.Int_mode.bigint then begin
    (* an int of a fixed size: the count, on 64 unsigned bits (range_count), counted down; what is added to
       the place after the last value wraps, and is not read *)
    let part p = check_expr fs (name p) in
    let count = call_rt (runtime ~allocates:nothing ~level:Pure (CFunc "snakehead::range_count")) (TFixed U64) rloc [ part "range_start"; part "range_stop"; part "range_step" ] in
    let left = declare_var fs rloc (Hidden.part "range_count" rloc) (TFixed U64) in
    let counted = mk_stmt (Assign (left, count)) loc in   (* (before the loop: their ids are their order) *)
    let n = name "range_count" in
    let last = if not back then [] else
        (match (part "range_start").e with
         | Local v -> [ mk_stmt (Assign (v, call_builtin RangeLast TInt rloc [ part "range_start"; part "range_stop"; part "range_step" ])) loc ]
         | _ -> assert false) in
    let loop = check_block fs [ stmt (A.While (at (A.Compare (n, [ A.NotEq ], [ int 0 ])),
                                      { A.s = A.Assign ([ target ], start); sloc = target.loc }
                                      :: stmt (A.AugAssign (start, (if back then A.Sub else A.Add), step))
                                      :: stmt (A.AugAssign (n, A.Sub, int 1)) :: body, [])) ] in
    (counted :: last) @ loop
  end
  else check_block fs [
    set "range_count" count;
    stmt (A.For (i, at (A.Call (at (A.Name ("range", A.Made)), [ n ], [])),
                 { A.s = A.Assign ([ target ], bin start A.Add (bin place A.Mult step)); sloc = target.loc } :: body, [])) ]

(* A for loop: over a range, an Enum, a generator, a dict's view, or a value of another type *)
let rec check_for fs loc (target : A.expr) (iter : A.expr) (body : A.stmt list) (orelse : A.stmt list) =
  if orelse <> [] then error loc "for ... else is not supported yet";
  (* vars(o) or vars(o).items() ...: iterated at once (R6), and the body may not change a field *)
  let vars_call = match iter.desc with
    | A.Call ({ desc = A.Name ("vars", _); _ }, _, _) when builtin_name fs "vars" -> Some iter.loc
    | A.Call ({ desc = A.Attribute ({ desc = A.Call ({ desc = A.Name ("vars", _); _ }, _, _); loc = vl }, ("keys" | "values" | "items")); _ }, [], [])
      when builtin_name fs "vars" -> Some vl
    | _ -> None in
  match vars_call, iter.desc with
  | None, A.Call (({ desc = A.Name ("range", _); _ } as f), [ { desc = A.Starred t; _ } ], []) when builtin_name fs "range" && not (dynamic_now ()) ->
    (* the range of a tuple of ints (what k.indices(n) gives), held first *)
    let x = check_expr fs t in
    let n = match x.ty with
      | TTuple ts when List.for_all (( = ) TInt) ts && List.length ts <= 3 -> List.length ts
      | ty -> error t.loc "range(*t) takes a tuple of one to three ints here, not a %s" (ty_name ty) in
    let v = new_var (Hidden.part "range" t.loc) x.ty in
    Hashtbl.replace fs.vars v.vname v;
    let first = mk_stmt (Assign (v, x)) loc in
    let args = List.init n (fun k -> A.mk (A.Subscript (a_name v.vname t.loc, a_int k t.loc)) t.loc) in
    first :: check_for fs loc target { iter with desc = A.Call (f, args, []) } body orelse
  | _ ->
  match vars_call with
  | Some vl ->
    vars_at := Some vl;
    let stmts = Fun.protect ~finally:(fun () -> vars_at := None) (fun () -> check_for_ fs loc target iter body) in
    vars_loop_body vl stmts;
    stmts
  | None -> check_for_ fs loc target iter body

and check_for_ fs loc (target : A.expr) (iter : A.expr) (source_body : A.stmt list) =
  (* whether range()'s step is known when compiling *)
  let known_step k = let k = check_expr fs k in const_int k <> None || (Types.const_exact k && const_value k <> None) in
  (* (in dynamic code of three ints alone, which are taken as they are; and not in a comprehension, whose list may be asked its size first: range_room) *)
  let counted ints = not (dynamic_now ()) || (fs.comp_state = None && List.for_all (fun (x : A.expr) ->
      (match x.desc with A.Starred _ -> false | _ -> true) && (check_expr fs x).ty = TInt) ints) in
  match iter.desc with
  | A.Call ({ desc = A.Name ("range", _); _ }, [ a; b; k ], []) when builtin_name fs "range" && counted [ a; b; k ] && not (known_step k) ->
    computed_range fs loc target iter.loc ~back:false a b k source_body
  | A.Call ({ desc = A.Name ("reversed", _); _ }, [ { desc = A.Call ({ desc = A.Name ("range", _); _ }, [ a; b; k ], []); loc = rloc } ], [])
    when builtin_name fs "reversed" && builtin_name fs "range" && counted [ a; b; k ] && not (known_step k) ->
    computed_range fs loc target rloc ~back:true a b k source_body
  | _ -> check_for_known fs loc target iter source_body

and check_for_known fs (loc : A.loc) (target : A.expr) (iter : A.expr) (source_body : A.stmt list) =
  (* range(a, f(b)) in dynamic code: an a that is no int is found to be none after f has run *)
  let rec later_runs = function
    | (a : A.expr) :: rest ->
      ((match a.desc with A.Constant _ -> false | _ -> true) && List.exists (fun b -> not (a_runs_nothing b)) rest) || later_runs rest
    | [] -> false in
  let orelse = [] in
  let name, body = loop_target fs loc target source_body in
  loop_over := None;
  (* the loop variable, of the element type [ty]; then the loop ([make]) of it and the body *)
  let loop ty make =
    (match target.desc with
     | A.Name (n, _) when ty = TAny && fs.comp_state = None && lookup_local fs n = None ->
       Option.iter (fun t -> ignore (declare_var fs target.loc n t)) (target_class target)
     | _ -> ());
    match target.desc, (if fs.comp_state = None then lookup_local fs name else None) with
    | A.Name _, Some v when fs.comp_state = None && not (equal_ty v.vty ty)
                              && (assignable ~target:v.vty ty || member_of_union ~target:v.vty ty || (v.vty = TAny && dynamic_now ())
                                  || ty = TAny && mixed_now () && !Types.proved !cur_mod target.loc v.vty) ->
      (* a variable of a wider type (`for v in ["b"]` of a `v: str | None`, or an Any of dynamic code): assigned from
         a hidden one *)
      let item = Hidden.item target.loc in
      let first_line = { loc with end_line = loc.line; end_col = loc.col } in
      let var = declare_var fs target.loc item ty in
      Option.iter (note_temp var) !loop_over;
      loop_body fs loc ({ A.s = A.Assign ([ target ], A.mk (A.Name (item, A.Made)) target.loc); sloc = first_line } :: body) (make var)
    | _ ->
    let var = declare_var fs target.loc name ty in
    Option.iter (note_temp var) !loop_over;
    loop_body fs loc body (make var) in
  (* a range whose step dynamic code computes and whose arguments may be no ints: its object, iterated *)
  let computed_step = function
    | [ _; _; s ] -> dynamic_now () && const_int (check_expr fs s) = None
    | _ -> false in
  match iter.desc with
  | A.Call (({ desc = A.Name ("range", _); _ } as f), args, [])
    when builtin_name fs "range" && dynamic_now () && later_runs args && List.length args <= 3 && not (computed_step args)
         && List.for_all (fun (a : A.expr) -> match a.desc with A.Starred _ -> false | _ -> true) args ->
    (* each held first, and then asked for its int in turn *)
    let held, names = List.split (List.mapi (fun i (a : A.expr) -> match a.desc with
        | A.Constant _ -> ([], a)
        | _ when const_int (check_expr fs a) <> None -> ([], a)
        | _ ->
          let v, s = hold_hidden fs loc (Printf.sprintf "range%d" i) a.loc (as_bound (check_expr fs a)) in
          ([ s ], a_name v.vname a.loc)) args) in
    List.concat held @ check_for_known fs loc target { iter with desc = A.Call (f, names, []) } source_body
  | A.Call ({ desc = A.Name ("range", _); _ }, args, []) when builtin_name fs "range" && not (dynamic_now () && (later_runs args || computed_step args)) ->
    let start, stop, step = range_args fs iter.loc args in
    let pre, start, stop = range_room fs loc target source_body iter.loc start stop step in
    pre @ loop TInt (fun var b -> ForRange (var, start, stop, step, b))
  | A.Call ({ desc = A.Name ("reversed", _); _ }, [ { desc = A.Call ({ desc = A.Name ("range", _); _ }, args, []); loc = rloc } ], [])
    when builtin_name fs "reversed" && builtin_name fs "range" ->
    (* the range backwards: from its last value down to start, by -step *)
    let start, stop, step = range_args fs rloc args in
    let room, start, stop = range_room fs loc target source_body rloc start stop step in
    let pre, start = match start.e with
      | Int _ | Const _ | Local _ -> (room, start)
      | _ ->
        (* start is read twice: once into a temporary *)
        let v = declare_var fs rloc (Hidden.start rloc) TInt in
        ([ mk_stmt (Assign (v, start)) loc ], mk (Local v) TInt rloc) in
    let first = call_builtin RangeLast TInt rloc [ start; stop; mk (Int step) TInt rloc ] in
    let past = mk (Arith (A.Sub, start, mk (Int step) TInt rloc)) TInt rloc in
    pre @ loop TInt (fun var b -> ForRange (var, first, past, Int64.neg step, b))
  | A.Call ({ desc = A.Name ("iter", _); _ }, [ inner ], []) when builtin_name fs "iter" ->
    (* for x in iter(xs) is for x in xs *)
    check_for fs loc target inner body orelse
  | A.Call ({ desc = A.Name ("enumerate", _); _ }, src :: rest, kws) when builtin_name fs "enumerate"
      && (match (rest, kws) with
          | [], [] -> true
          | [ st ], [] | [], [ { A.arg = Some "start"; value = st; _ } ] ->
            (* the count is read first: a name only where xs runs no code that could change it
               (a cell a call assigns) *)
            (match st.desc with A.Name _ -> a_runs_nothing src | _ -> a_runs_nothing st)
          | _ -> false) ->
    (* for t in enumerate(xs, start): a loop over xs itself, with a count (no iterator):
         count = start
         for counted in xs:
             t = count, counted
             count += 1
             ...
       (a start that runs code, or a name read where xs runs code, stays an iterator, which
       evaluates it after xs) *)
    let l = iter.loc in
    let start = match (rest, kws) with [ st ], _ -> st | _, [ k ] -> k.value | _ -> A.mk (A.Constant (A.Int "0")) l in
    let count = Hidden.count l and counted = Hidden.counted l in
    List.iter (fun n -> Hashtbl.replace fs.local_names n ()) [ count; counted ];
    let first_line = { loc with end_line = loc.line; end_col = loc.col } in
    let st s = { A.s; sloc = first_line } in
    let x = int_arg fs start "enumerate()'s start must be an int" in
    let var = declare_var fs l count TInt in
    let init = mk_stmt (Assign (var, x)) loc in
    let step = [ st (A.Assign ([ target ], A.mk (A.Tuple [ a_name count l; a_name counted l ]) l));
                 st (A.AugAssign (a_name count l, A.Add, A.mk (A.Constant (A.Int "1")) l)) ] in
    let saved = !comp_pairs in
    (match target.desc with A.Name (n, _) when fs.comp_state <> None -> comp_pairs := n :: saved | _ -> ());
    let loop = Fun.protect ~finally:(fun () -> comp_pairs := saved) (fun () ->
        check_for fs loc (a_name counted target.loc) src (step @ source_body) orelse) in
    init :: loop
  | _ when enum_named fs iter <> None ->
    let en = Option.get (enum_named fs iter) in
    let all = call_builtin (EnumAll en) (TList (TEnum en)) iter.loc [] in
    loop (TEnum en) (fun var b -> ForList (var, all, b))
  | A.Call ({ desc = A.Name (g, _); _ }, args, kws) when (match global_of fs g with
      | Some (GFunc ({ generator = Some _; fast = { type_params = []; _ }; _ } as f)) -> not (implicit_func f) && func_variants fs f = [] | _ -> false) ->
    let fn = match Hashtbl.find fs.menv.globals g with GFunc f -> f | _ -> assert false in
    let xs, order = bind_args fs iter.loc fn.fsig.params args kws in
    let call = mk (Call (Func fn, xs, order)) fn.fsig.ret iter.loc in
    loop (Option.get fn.generator) (fun var b -> ForIter (var, call, b))
  | A.Call (({ desc = A.Attribute (d, (("keys" | "values" | "items") as view)); _ } as callee), [], [])
    when (match d.desc with A.Call ({ desc = A.Name ("super", _); _ }, [], []) -> false | _ -> true) -> (
    (* d checked once: a dict's view, or another object's method (super().items() is a
       base method's call, checked as any other below) *)
    let d' = check_expr fs d in
    match d'.ty with
    | TDict (k, v) ->
      let elt = match view with "keys" -> k | "values" -> v | _ -> TTuple [ k; v ] in
      (* the view is an iterable of the loop only (as a list type here) *)
      let it = call_builtin_ (DictView view) (TList elt) iter.loc [ d' ] [ 0 ] in
      loop elt (fun var b -> ForList (var, it, b))
    | _ -> for_iterate fs iter loop (method_call fs iter.loc callee d' view [] []))
  | A.Tuple ((_ :: _) as elts) when not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) elts) ->
    (* for x in (a, b, c): the items, checked once each, as the list [a, b, c] of the one type
       they share (or join to, as the branches of an if-expression do): the loop runs over it *)
    let xs = List.map (fun (x : A.expr) -> unwiden (check_expr fs x)) elts in
    let tys = List.map (fun (x : expr) -> x.ty) xs in
    let all_assign c = List.for_all (fun u -> assignable ~target:c u) tys in
    let t =
      match List.find_opt all_assign tys with
      (* functions of dynamic code: boxed where they are named, by which each stays the one object it is *)
      | Some (TFunc _) when dyn_boxable xs -> TAny
      | Some t -> t
      | None -> (
        (* `T` and None: a T | None *)
        let some = List.filter (fun u -> u <> TNone) tys in
        match List.find_opt (fun c -> List.for_all (fun u -> assignable ~target:c u) some) some with
        | Some c when List.mem TNone tys ->
          if is_reference c then TOptional c else union_ty iter.loc [ (iter.loc, c); (iter.loc, TNone) ]
        | _ when dyn_boxable xs || mixed_now () -> TAny
        | _ ->
          error iter.loc
            "iterating a tuple whose items have no one type (%s): the loop variable needs one; write the items as a list of a declared type (CPython would run it)"
            (String.concat ", " (List.map ty_name tys))) in
    if t = TNone then error iter.loc "iterating a tuple of None is not supported";
    let es = if t = TAny && not (dyn_boxable xs) then List.map (fun (x : A.expr) -> to_any x.loc (as_bound (check_expr fs ~expected:TAny x))) elts   (* (a display is an Any's object from the start) *)
      else List.map (fun (x : expr) -> expect_ty x.loc ~target:t x) xs in
    loop t (fun var b -> ForList (var, mk (ListLit es) (TList t) iter.loc, b))
  (* for a, b in zip(xs, ys) of dynamic code, all of them lists and arrays of types that are known: the pairs are the loop's alone,
     so they need be no objects *)
  | A.Call ({ desc = A.Name ("zip", _); _ }, (_ :: _ as args), [])
    when mixed_now () && builtin_name fs "zip"
         && (match target.desc with
             | A.Tuple ts -> List.compare_lengths ts args = 0 && List.for_all (fun (t : A.expr) -> match t.desc with A.Name _ -> true | _ -> false) ts
             | _ -> false)
         && List.for_all (fun (a : A.expr) -> match a.desc with
             | A.Name _ | A.Attribute _ -> (match (as_bound (check_expr fs a)).ty with TList t -> t <> TAny && not (Implicit.mentions_placeholder t) | TArray _ -> true | _ -> false)
             | _ -> false) args ->
    for_iterate fs iter loop (builtin_zip fs iter.loc args [])
  | _ when Cdata_check.any () && Cdata_check.is_array (check_expr fs iter).ty ->
    (* an array of C's: each item when the loop comes to it, as cffi's iterator reads them *)
    let n = Hidden.prop_object iter.loc and k = Hidden.count iter.loc in
    let l = iter.loc in
    let held = check_stmt fs (a_assign n iter loc) in
    let len = Option.get (Cdata_check.builtin l "len" (check_expr fs (a_name n l))) in
    let first_line = { loc with end_line = loc.line; end_col = loc.col } in
    let item = { A.s = A.Assign ([ target ], A.mk (A.Subscript (a_name n l, a_name k l)) l); sloc = first_line } in
    let var = declare_var fs l k TInt in
    held @ loop_body fs loc (item :: source_body) (fun b -> ForRange (var, mk (Int 0L) TInt l, len, 1L, b))
  | _ -> for_iterate fs iter loop (check_expr fs iter)

(* print(..., flush=f): the print(), then its stream flushed where f is true *)
let flushed_print fs loc (f : A.expr) ploc (args : A.expr list) (kws : A.keyword list) =
  let flush, others = List.partition (fun (k : A.keyword) -> k.arg = Some "flush") kws in
  let value = match flush with
    | [ k ] -> k.value
    | k :: _ -> error k.kloc "print() takes flush= once"
    | [] -> assert false in
  let stderr = List.exists (fun (k : A.keyword) -> k.arg = Some "file" && (match k.value.desc with A.Attribute (_, "stderr") -> true | _ -> false)) others in
  (* (each statement made in its place: their ids are their order) *)
  let flushed () = mk_stmt (ExprStmt Builtin_facts.(call_rt (runtime ~allocates:nothing ~level:Heap (CFunc "snakehead::flush_printed")) TNone loc [ mk (Bool stderr) TBool loc ])) loc in
  let print () = mk_stmt (ExprStmt (check_expr fs (A.mk (A.Call (f, args, others)) ploc))) loc in
  match value.desc with
  | A.Constant (A.Bool false | A.None_) -> [ print () ]
  | A.Constant (A.Bool true) -> let p = print () in [ p; flushed () ]
  | _ ->
    (* evaluated with the arguments: before them, which only shows where one of them runs code *)
    if not (List.for_all a_runs_nothing (args @ List.filter_map (fun (k : A.keyword) -> if k.arg = Some "file" then None else Some k.value) others)) then
      error value.loc "print(flush=...) of a value that is not True or False is not supported yet beside an argument that runs code: assign the arguments first";
    let c = check_cond fs value in
    let v = new_var (Hidden.part "flush" value.loc) TBool in
    let c = if c.ty = TBool then c else mk (Truth c) TBool value.loc in
    let held = mk_stmt (Assign (v, c)) loc in
    let p = print () in
    let f = flushed () in
    [ held; p; mk_stmt (If (mk (Local v) TBool value.loc, [ f ], [])) loc ]

let check_return fs loc (v : A.expr option) =
  match (v, fctx.meth) with
  | Some { desc = A.Name ("NotImplemented", _); _ }, Some m
    when (not (dynamic_now ())) && fs.outer = None && builtin_name fs "NotImplemented" && Dunders.declined_text m.mname <> None ->
    operator_declined fs loc m (Option.get (Dunders.declined_text m.mname))
  | _ ->
  let one s = [ mk_stmt s loc ] in
  if fs.in_finally <> None then error loc "return inside finally is not allowed (it would swallow the exception in flight; PEP 765)";
  (* what return gives: in a generator its return type, in an async def its result *)
  let target = match fs.ret with
    | TVar n when runs_on () && (match Hashtbl.find_opt Implicit.placeholders n with
        | Some (Implicit.PRet { binding = Some TAny; _ }) -> true | _ -> false) -> TAny   (* (an Any whatever this one gives) *)
    | _ when fs.gen_elt = None -> fs.ret
    | TGen (_, _, r) -> r
    | TCoro t -> t
    | _ -> TNone in
  let hint = with_type target (if fs.gen_elt = None then ret_hint fs else Option.bind (ret_hint fs) Wider_hints.returned) in
  into ?hint (hinted_ret fs) @@ fun () ->
  let x =
    match v with
    | None when !Implicit.active && Implicit.is_placeholder target -> ignore (expect_ty loc ~target (mk None_ TNone loc)); None
    | None when dynamic_now () && (match target with TOptional _ | TMaybe _ -> true | TUnion ts -> List.mem TNone ts | _ -> false) ->
      Some (expect_ty loc ~target (mk None_ TNone loc))
    | None when target = TAny && dynamic_now () -> Some (to_any loc (mk None_ TNone loc))
    | None -> if target <> TNone && (dynamic_now () || Hashtbl.mem marked_mods !cur_mod) then hint_too_narrow target;
      if target <> TNone then error loc "return without a value in a function returning %s" (ty_name target); None
    | Some { desc = A.Constant A.None_; _ } when target = TNone -> None
    | Some v when (match fs.ret with TIter _ -> fs.gen_elt <> None | _ -> false) ->
      error v.loc "return with a value in a generator annotated Iterator[T]: annotate it Generator[Y, S, R]"
    | Some v ->
      let x = check_expr fs ~expected:target v in
      (* __float__ of dynamic code: an int is float()'s TypeError, not converted as elsewhere *)
      let x = match fctx.meth with
        | Some { mname = "__float__"; _ } when dynamic_now () && fs.outer = None && target = TFloat && x.ty <> TFloat ->
          dyn "builtin:float_result" TAny v.loc [ check_expr fs (A.mk (A.Name ("self", A.Made)) v.loc); x ]
        | _ -> x in
      (* Snakehead types getattr(x, "a") by the attribute; mypy types it Any, and --strict's
         warn_return_any rejects returning it where the result is not Any *)
      if target <> TAny && mypy_reads_as_any v then
        error v.loc "returning getattr()'s result directly: mypy --strict reads it as Any (warn_return_any); assign it to an annotated variable first";
      let x = if target = TNone then call_alone x else x in
      let x = expect_ty v.loc ~target (as_iterator target x) in
      Some (match fctx.meth with
          | Some { mname = "__eq__" | "__ne__"; _ } when fs.outer = None -> Dunders.answer x
          | _ -> x)
  in
  one (Return x)

(* try, its handlers (of any exception classes, a tuple of them, or a bare except), else and finally *)
let check_try fs loc (body : A.stmt list) (handlers : A.handler list) (orelse : A.stmt list) (final : A.stmt list) =
  let one s = [ mk_stmt s loc ] in
  let start = fs.narrowed in
  (* the count (Narrow.frames): what leaves the body reaches the handlers and the finally;
     what leaves a handler or the else reaches the finally *)
  let start_ran = !code_ran in
  let exc = ref start_ran and fin = ref start_ran in
  let b = within (FTry { exc; fin }) (fun () -> check_block fs body) in
  let body_ran = !code_ran in
  let handler_ran = List.fold_left max start_ran [ !exc; body_ran ] in
  let fin2 = ref start_ran in
  let ends_ran = ref [] in
  let body_end = fs.narrowed in
  (* a handler may start anywhere in the body: nothing the body may undo holds in it *)
  let handler_start = kill_assigned fs start body in
  let handler_ends = ref [] in
  let hs =
    List.map (fun (h : A.handler) ->
        (* an exception class by name: a built-in one (any of CPython's hierarchy) or the program's *)
        let one (x : A.expr) =
          match x.desc with
          | A.Name (n, _) when Hidden.builtin_named n = Some "BaseException" -> base_exception fs.menv
          | A.Name (n, _) -> (
            match global_of fs n with
            | Some (GClass c) when subclass c (base_exception fs.menv) -> c
            | None when lookup_local fs n = None && Hashtbl.mem fs.local_names n ->
              error x.loc "local variable %s is used before it is assigned" n   (* CPython: UnboundLocalError *)
            | _ -> error x.loc "except needs an exception class (a class derived from BaseException)")
          (* cffi's ffi.error, of a generated module's ffi *)
          | A.Attribute ({ desc = A.Name (r, _); _ }, "error") when Types.ffi_module fs.menv r <> None && lookup_local fs r = None -> Exceptions.ffi_error
          | _ -> error x.loc "except needs an exception class, or a tuple of them, by name" in
        let classes =
          match h.htype with
          | None -> [ base_exception fs.menv ]   (* a bare except: every exception *)
          | Some { desc = A.Tuple []; loc } -> error loc "except () catches nothing: name the exception classes"
          | Some { desc = A.Tuple xs; _ } -> List.map one xs
          | Some x -> [ one x ] in
        let cls = List.fold_left common_base (List.hd classes) (List.tl classes) in
        (* the function's own local of that name (a parameter, an earlier local, an enclosing
           clause's `as` name): unbound after this clause, as CPython deletes the name *)
        let at_top = match !top_scope with Some t -> t == fs | None -> false in
        (* CPython binds and then deletes the module's (the enclosing function's) variable, which every
           reader of it sees; mypy rejects each such read *)
        (match h.hname with
         | Some n when List.mem n fs.nonlocals ->
           error h.hloc "`as %s` of a name declared nonlocal is not supported (CPython deletes the enclosing function's variable at the clause's end): use another name in the clause" n
         | Some n when (not at_top) && (match Hashtbl.find_opt fs.vars n with Some v -> v.vglobal <> None | None -> false) ->
           error h.hloc "`as %s` of a name declared global is not supported (CPython deletes the module variable at the clause's end): use another name in the clause" n
         | _ -> ());
        (* (a closure of an enclosing clause keeps that clause's exception, in a cell of its own) *)
        (match h.hname with
         | Some n -> (match List.assoc_opt n fs.scoped with
             | Some { vforward = Some flag; _ } when flag <> "" ->
               error h.hloc "`as %s` rebinds the name of the enclosing except clause, which a function made in that clause reads: not supported yet: use another name in this clause" n
             | _ -> ())
         | None -> ());
        let unbind = match h.hname with
          | Some n -> (
            match List.assoc_opt n fs.scoped, Hashtbl.find_opt fs.vars n with
            | Some _, Some v when dynamic_now () && v.vty = TAny -> Some v   (* the local, below *)
            | Some v, _ -> Some v
            | None, _ -> (match Hashtbl.find_opt fs.vars n with Some v when v.vglobal = None || at_top -> Some v | _ -> None))
          | None -> None in
        (* dynamic code: the local of that name holds the exception from this clause's start, for the
           closures that read it. A clause inside this one with the same name rebinds and unbinds
           it: what follows that clause reads the local (all of this clause does where that one is
           in a loop, or where a nested function assigns the name) *)
        let rebinds body = match h.hname with Some n -> Hashtbl.mem (W.handler_names body) n | None -> false in
        let renamed = match unbind with
          | Some v when dynamic_now () && v.vty = TAny -> Some v
          | _ -> None in
        let rec in_loop (s : A.stmt) = match s.s with
          | A.For _ | A.While _ -> rebinds [ s ]
          | _ -> List.exists (List.exists in_loop) (W.blocks s) in
        let var, saved = (match h.hname with
          | Some n ->
            let v = new_var n (TClass cls) in
            (* a nested function of this clause writes it with `nonlocal`: a cell from the
               handler's start, so that a read before that def in source order is checked too
               *)
            if List.mem n (W.nested_nonlocals h.hbody) then v.boxed <- true;
            (* the local of that name is assigned in the clause (below): the clause's own needs another C++ name *)
            if dynamic_now () && unbind <> None then v.cname_ <- Hidden.scoped_cpp n h.hloc;
            let saved = fs.scoped in
            if renamed = None || not (List.exists in_loop h.hbody || List.mem n (W.nested_nonlocals fs.body_ast)
                                     || (at_top && List.mem n (W.rebound_globals !W.module_body))) then fs.scoped <- (n, v) :: fs.scoped;
            (Some v, saved)
          | None -> (None, fs.scoped)) in
        fs.handler <- var :: fs.handler;
        fs.narrowed <- handler_start;
        code_ran := handler_ran;
        let body = within (FTry { exc = ref 0; fin = fin2 }) (fun () -> check_block fs h.hbody) in
        let body = match (renamed, var) with
          | Some local, Some v -> mk_stmt (Assign (local, to_any h.hloc (mk (Local v) v.vty h.hloc))) h.hloc :: body
          | _ -> body in
        (* a closure in the clause reads the name (clause_name_read): its flag is set while the
           clause runs, and cleared however it is left, as CPython deletes the name *)
        let body = match var with
          | Some { vforward = Some fname; _ } when fname <> "" -> (
            match lookup_local fs fname with
            | Some flag ->
              let set b = mk_stmt (Assign (flag, mk (Bool b) TBool h.hloc)) h.hloc in
              [ set true; mk_stmt (Try (body, [], [], [ set false ])) h.hloc ]
            | None -> body)
          | _ -> body in
        (* dynamic code's local of that name holds "unbound" once the clause ends, as it does before
           its first assignment (Dynamic.local_declaration): a later read raises UnboundLocalError
           (typed code's is an error when compiling, Defassign's) *)
        let body = match unbind with
          | Some v when dynamic_now () && v.vty = TAny ->
            let unbound = check_expr fs ~expected:TAny (a_name Dynamic.unbound_name h.hloc) in
            [ mk_stmt (Try (body, [], [], [ mk_stmt (Assign (v, unbound)) h.hloc ])) h.hloc ]
          | _ -> body in
        if not (exits ~is_exit:(is_sys_exit fs) h.hbody) then begin
          handler_ends := fs.narrowed :: !handler_ends;
          ends_ran := !code_ran :: !ends_ran
        end;
        fs.handler <- List.tl fs.handler;
        fs.scoped <- (if not (dynamic_now ()) then saved
                      else let inner = W.handler_names h.hbody in
                        List.filter (fun (n, _) -> Some n <> h.hname && not (Hashtbl.mem inner n)) saved);
        Option.iter (fun n -> fs.unbound <- n :: fs.unbound) h.hname;
        { htype = cls; hclasses = classes; hvar = var; hunbind = unbind; hbody = body; hloc = h.hloc }) handlers
  in
  fs.narrowed <- body_end;
  code_ran := body_ran;
  let o = within (FTry { exc = ref 0; fin = fin2 }) (fun () -> check_block fs orelse) in
  if not (exits ~is_exit:(is_sys_exit fs) body || exits ~is_exit:(is_sys_exit fs) orelse) then ends_ran := !code_ran :: !ends_ran;
  (* after the statement: the largest count of the paths that fall out of it *)
  code_ran := List.fold_left max start_ran !ends_ran;
  (* after the statement: what the body (and else) and every handler that runs on end with *)
  if hs <> [] then fs.narrowed <- meet (fs.narrowed :: !handler_ends);
  let after = fs.narrowed in
  let saved = fs.in_finally in
  fs.in_finally <- Some fs.loops;
  (* finally may start anywhere in the body, a handler or else (a return, a raise) *)
  if final <> [] then begin
    fs.narrowed <- meet [ after; kill_assigned fs start (body @ List.concat_map (fun (h : A.handler) -> h.hbody) handlers @ orelse) ];
    (* the finally: from everything that reaches it, the falling-out paths and every exit *)
    join [ handler_ran; !fin; !fin2 ]
  end;
  (* a bare raise in the finally raises the exception in flight, if any, not the enclosing named
     clause's: reraise() reads it (the runtime makes it `handling` while the finally runs) *)
  let handler = fs.handler in
  fs.handler <- None :: handler;
  let f = check_block fs final in
  fs.handler <- handler;
  if final <> [] then fs.narrowed <- add_missing fs.narrowed (kill_assigned fs after final);
  fs.in_finally <- saved;
  one (Try (b, hs, o, f))

(* with of a context manager known when it runs (PEP 343), [m] its value: __exit__ is given the
   exception that leaves the body, which goes on unless it answers true, else three Nones (its
   traceback argument is None here: an Any cannot hold one yet) *)
let dyn_with fs loc (it : A.withitem) rest (body : A.stmt list) m =
    let at = it.context_expr.loc in
    let st d = { A.s = d; sloc = loc } in
    let hidden what = A.mk (A.Name (Printf.sprintf "_dyn_with_%s_%d_%d" what at.line at.col, A.Made)) at in
    let mgr = hidden "mgr" and left = hidden "left" and e = hidden "e" in
    let const c = A.mk (A.Constant c) at in
    let call f args = A.mk (A.Call (f, args, [])) at in
    let meth n args = call (A.mk (A.Attribute (mgr, n)) at) args in
    let got = hidden "got" in
    let enter, bind = match it.optional_vars with
      | None -> (A.Expr (meth "__enter__" []), [])
      | Some t -> (A.Assign ([ got ], meth "__enter__" []), [ st (A.Assign ([ t ], got)) ]) in
    let inner = if rest = [] then body else [ st (A.With (rest, body)) ] in
    let exit_e = meth "__exit__" [ call (A.mk (A.Name ("type", A.Made)) at) [ e ]; e; const A.None_ ] in
    let handler = { A.htype = Some (A.mk (A.Name ("BaseException", A.Made)) at);
                    hname = (match e.desc with A.Name (n, _) -> Some n | _ -> None);
                    hbody = [ st (A.Assign ([ left ], const (A.Bool true)));
                              st (A.If (A.mk (A.UnaryOp (A.Not, exit_e)) at, [ st (A.Raise (None, None)) ], [])) ];
                    hloc = loc } in
    let v, value = (match mgr.desc with A.Name (n, _) -> assign_var fs at n m | _ -> assert false) in
    let held = mk_stmt (Assign (v, value)) loc in
    let nones = [ const A.None_; const A.None_; const A.None_ ] in
    held :: check_block fs
      ([ st enter; st (A.Assign ([ left ], const (A.Bool false)));
           st (A.Try ([ st (A.Try (bind @ inner, [ handler ], [], [])) ], [], [],
                      [ st (A.If (A.mk (A.UnaryOp (A.Not, left)) at, [ st (A.Expr (meth "__exit__" nones)) ], [])) ])) ])

(* with: each item a context manager, the next ones inside it *)
let rec check_with fs (loc : A.loc) (items : A.withitem list) (body : A.stmt list) =
  let rec nest = function
    | [] -> check_block fs body
    | (it : A.withitem) :: rest -> (
      let m = check_expr fs it.context_expr in
      (* the manager's code and __enter__ run before the body, __exit__ after it, and what
         leaves the body reaches __exit__, which may swallow an exception (Narrow.frames) *)
      bump ();
      match m.ty with
      (* a cdata (snakehead.ffi): `with p as q: body` is `q = p; try: body finally: ffi.release(p)`, p held in a
         hidden local, once ffi.release is known to take it *)
      | t when Cdata_check.is_cdata t ->
        let at = it.context_expr.loc in
        let hname = Hidden.executor at in
        let v, value = assign_var fs at hname (Cdata_check.entered at m) in
        let name = A.mk (A.Name (hname, A.Made)) at in
        let st d = { A.s = d; sloc = loc } in
        let bind = match it.optional_vars with
          | None -> []
          | Some ({ desc = A.Name _; _ } as target) -> [ st (A.Assign ([ target ], name)) ]
          | Some { loc; _ } -> error loc "only a name is supported after `as`" in
        let inner = if rest = [] then body else [ st (A.With (rest, body)) ] in
        let release = st (A.Expr (A.mk (A.Call (A.mk (A.Name (Cdata_check.release_name, A.Made)) at, [ name ], [])) at)) in
        let held = mk_stmt (Assign (v, value)) loc in
        held :: check_stmt fs (st (A.Try (bind @ inner, [], [], [ release ])))
      (* a class of dynamic code whose __exit__ does not take the three arguments one by one but as a tuple:
         called as one known when it runs *)
      | TClass c when (match find_method c "__exit__" with
          | Some x -> is_dyn_exit x && (List.length x.msig.params <> 3 || List.exists (fun p -> p.pkind = VarArgs) x.msig.params)
          | None -> false) ->
        if not (dynamic_now ()) then
          error it.context_expr.loc "a with on a %s in typed code is not supported yet: its __exit__ does not take (exc_type, exc, tb)" c.cname;
        dyn_with fs loc it rest body (to_any m.loc m)
      | TClass c when dynamic_now () && (match it.optional_vars with
          | Some { desc = A.Name (n, _); _ } when not (String.starts_with ~prefix:"_dyn_as_" n) ->
            (match lookup_local fs n with Some v -> v.vty = TAny | None -> true)
          | Some { desc = A.Name _; _ } | None -> false
          | Some _ -> true) && find_method c "__enter__" <> None ->
        (* `as x` of dynamic code: x an Any (or several targets), assigned from a hidden local *)
        let t = Option.get it.optional_vars in
        let held = A.mk (A.Name (Printf.sprintf "_dyn_as_%d_%d" t.loc.line t.loc.col, A.Made)) t.loc in
        let inner = if rest = [] then body else [ { A.s = A.With (rest, body); sloc = loc } ] in
        check_with fs loc [ { it with optional_vars = Some held } ] ({ A.s = A.Assign ([ t ], held); sloc = loc } :: inner)
      | TClass c -> (
        match (find_method c "__enter__", find_method c "__exit__") with
        | Some enter, Some exit ->
          let entered =
            if implicit_meth enter && enter.msig.params = [] then instantiate_method fs it.context_expr.loc enter [] else member_ty c enter.msig.ret in
          if implicit_meth exit && List.length exit.msig.params = 3 then
            ignore (instantiate_method fs it.context_expr.loc exit
                      (List.map2 (fun (p : param) t -> if Implicit.is_placeholder p.pty then t else p.pty) exit.msig.params
                         [ TOptional TExcType; TOptional (TClass Exceptions.base_exc); TOptional TTraceback ]));
          let bound = ref [] in
          let var =
            match it.optional_vars with
            | None -> None
            | Some { desc = A.Name (n, _); loc } when entered = TNone ->
              error loc "%s's __enter__ gives None: binding it to %s is not supported (a local of type None; drop `as %s`)" c.cname n n
            | Some { desc = A.Name (n, _); loc } ->
              let t = entered in
              if mentions_self enter.msig.ret && generic_of enter.mcls != generic_of c then begin
                (* the base's __enter__ gives the base's Self: held, then read as this class's *)
                let held = declare_var fs loc (Hidden.self_result loc) (member_ty (as_seen_from c enter.mcls) enter.msig.ret) in
                let x = self_result fs loc c enter.mcls enter.msig.ret (fun t -> mk (Local held) t loc) in
                let v = declare_var fs loc n t in
                bound := [ (fun () -> mk_stmt (Assign (v, x)) loc) ];
                Some held
              end
              else Some (declare_var fs loc n t)
            | Some { loc; _ } -> error loc "only a name is supported after `as`"
          in
          let exc = ref !code_ran and fin = ref !code_ran in
          let start = fs.narrowed in
          let swallows = exit_may_swallow m exit in
          let saved = fs.seen in
          if swallows then fs.seen <- Some [ start ];
          let inner = within (FTry { exc; fin }) (fun () -> let first = List.map (fun f -> f ()) !bound in first @ nest rest) in
          let seen = Option.value fs.seen ~default:[] in
          fs.seen <- Option.map (fun s -> if swallows then seen @ s else seen) saved;
          (* an __exit__ that can return True may swallow an exception anywhere in the body: after
             the statement only what held before it and after each statement of the body holds too
             (what a statement assigns otherwise than as `x = v` may be undone inside it) *)
          if swallows then begin
            let ran = if rest = [] then body else [ { A.s = A.With (rest, body); sloc = loc } ] in
            fs.narrowed <- kill_assigned fs (meet (fs.narrowed :: seen)) (W.without_plain_assignments ran)
          end;
          join [ !exc; !fin ];
          bump ();
          [ mk_stmt (With (m, var, enter, exit, inner)) loc ]
        | _ -> error it.context_expr.loc "%s is not a context manager (__enter__ and __exit__)" c.cname)
      | TExecutor ->
        (* `with InterpreterPoolExecutor(...) as ex: body` is `try: ex = <it>; body finally:
           <it>.shutdown(wait=True)`, <it> held in a hidden local (__enter__ gives the executor
           itself, and __exit__ shuts it down, as CPython's Executor) *)
        let at = it.context_expr.loc in
        let hname = Hidden.executor at in
        let v, value = assign_var fs at hname m in
        let name = A.mk (A.Name (hname, A.Made)) at in
        let st d = { A.s = d; sloc = loc } in
        let bind = match it.optional_vars with
          | None -> []
          | Some ({ desc = A.Name _; _ } as target) -> [ st (A.Assign ([ target ], name)) ]
          | Some { loc; _ } -> error loc "only a name is supported after `as`" in
        let inner = if rest = [] then body else [ st (A.With (rest, body)) ] in
        let shutdown = st (A.Expr (A.mk (A.Call (A.mk (A.Attribute (name, "shutdown")) at, [], [])) at)) in
        let held = mk_stmt (Assign (v, value)) loc in   (* (made first: statements are numbered in order) *)
        held :: check_stmt fs (st (A.Try (bind @ inner, [], [], [ shutdown ])))
      | TAny when dynamic_now () -> dyn_with fs loc it rest body m
      | t -> error it.context_expr.loc "a %s is not a context manager" (ty_name t))
  in
  nest items
