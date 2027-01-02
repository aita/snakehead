(* SPDX-License-Identifier: MIT *)
(* What several parts of the checker of bodies use: small questions about expressions and types, hidden locals, the
   declaration of a local and the check of a block. *)

open Hir
open Context
open Types
open Narrow
open Builtins
open Decl
open Check_base
module A = H1.Tree
module W = H1.Walk

(* The locals that hold what a generator of -> Iterable[T] gave, by id (iterable_only) *)
let iterable_vars : (int, unit) Hashtbl.t = Hashtbl.create 8

(* The last error that no operand is the cause of: what is around the expression need not look *)
let no_union : exn option ref = ref None

(* A function whose hint says T where it will be called with a `T | None`, or one that gives a `T | None` where the hint of its place says T:
   those hints are read with the None in the next load (Wider_hints). Gives false, as nothing is changed yet *)
let wider_function (x : expr) own ret pts r =
  let more a b = takes_none b && not (takes_none a) && equal_ty b (or_none a) in
  let params ps i = Option.bind (List.nth_opt ps i) (fun (p : param) -> Hashtbl.find_opt var_hints p.pvar.vid) in
  let hint i = match x.e with
    | FuncRef f | Closure f -> params f.fsig.params i
    | BoundMethod (_, m) -> params m.msig.params i
    | Local v when Hashtbl.mem def_params v.vid -> params (Hashtbl.find def_params v.vid) i
    | _ -> Option.bind (place_hint x) (Wider_hints.parameter i) in
  List.iteri (fun i (o, p) -> if more o p then Option.iter widen_hint (hint i)) (List.combine own pts);
  if more r ret then (match !hint_there with
      | Some (h, (TFunc (_, r') | TOptional (TFunc (_, r')))) when equal_ty r r' -> Option.iter widen_hint (Wider_hints.result h)
      | _ -> ());
  false

(* Whether the function [x] of dynamic code, whose parameters have hints, takes objects of classes below those of a place that holds several such
   (Implicit.join) *)
let narrower_function (x : expr) own ret pts r =
  types_looked_for () && List.length own = List.length pts
  && List.for_all2 (fun o p -> equal_ty o p || (match o with TClass d -> below ~target:d p | _ -> false)
                              || (Wider_hints.any () && equal_ty o (or_none p))) own pts
  && (equal_ty ret r || assignable ~target:r ret)
  && (match x.e with
      | Closure f -> !hinted_params f.fsig.params
      | Local v when Hashtbl.mem hinted_defs v.vid -> true
      | FuncRef f -> !hinted_params f.fsig.params
      | BoundMethod (_, m) -> !hinted_params m.msig.params
      (* (a parameter without a hint, in an instance for one of the calls: in the end it is what holds them all) *)
      | _ -> !Implicit.active)

(* [e] for a dynamic operation: a display is made of Anys, not made typed and then copied *)
let check_any fs (e : A.expr) : expr = match e.desc with
  | A.List _ | A.Tuple _ | A.Set _ | A.Dict _ | A.Comp ((`List | `Set | `Dict), _, _) when mixed_now () -> check_expr fs ~expected:TAny e
  | _ -> check_expr fs e

(* A value of a few types in dynamic code: what its union has no operation for is dynamic code's operation, with
   that operand an Any *)
let operand_union (x : expr) = match x.ty with
  | TUnion _ | TOptional (TUnion _) -> not (num_union x.ty) && dyn_boxable [ x ]
  | _ -> false

(* ... and a dict, a set or a list that an Any holds by reference (`sizes.get(k)` of a dict[int, str] and an Any) *)
let operand_held (x : expr) = match x.ty with
  | TDict _ | TSet _ | TFrozenSet _ | TList _ -> dynamic_now () && held_tables && held_as_it_is x
  | _ -> false

let boxed_unions fs (e : A.expr) (f : unit -> expr) : expr =
  let kept = captures_kept fs and narrowed = fs.narrowed and file = !Syntax.Diag.file in
  let give_up failed = no_union := Some failed; raise failed in
  try f () with Syntax.Diag.Error _ as failed when dynamic_now () && !Syntax.Diag.file = file && (match !no_union with Some e -> e != failed | None -> true) ->
    let suspect = !Anys.suspect in
    let back () = kept (); fs.narrowed <- narrowed; Syntax.Diag.file := file in
    back ();
    let operands = List.concat_map (fun (c : A.expr) -> match e.desc, c.desc with
        | A.Call (g, _, _), A.Attribute (b, _) when g == c -> [ b ]
        | _ -> [ c ]) (W.children e) in
    let is_union (c : A.expr) = match c.desc with
      | A.Name _ | A.Attribute _ | A.Subscript _ | A.Call _ | A.IfExp _ | A.BinOp _ -> (match check_expr fs c with x -> operand_union x || operand_held x | exception _ -> false)
      | _ -> false in
    match List.filter is_union operands with
    | [] -> back (); Anys.suspect := suspect; give_up failed
    | unions ->
      back (); Anys.suspect := None;
      let before = !boxed_operands in
      boxed_operands := unions @ before;
      (match Fun.protect ~finally:(fun () -> boxed_operands := before) f with
       | x -> x
       | exception (Syntax.Diag.Error _ as failed) -> give_up failed)

let with_typed_functions_ fs (e : A.expr) : A.expr =
  let twin (e : A.expr) = match W.dotted_name e with
    | None -> None
    | Some n -> (match global_of fs n with
        | Some (GFunc f) -> Option.map (fun m -> (m, f.name)) (Syntax.Twins.typed_of f.fmod f.name)
        | _ -> None) in
  (* (random's of a list alone: what else they take, or refuse, is found when they run) *)
  let of_list (a : A.expr) = match (try (check_expr fs a).ty with Syntax.Diag.Error _ -> TNone) with TList _ -> true | _ -> false in
  let other (e : A.expr) = match e.desc with
    | A.Call (f, args, _) -> (match twin f with Some ("random", _) -> (match args with a :: _ -> not (of_list a) | [] -> true) | _ -> false)
    | _ -> false in
  if Stdmods.in_std_module () || not (W.exists_expr (fun e -> twin e <> None) e) || W.exists_expr other e then e
  else W.map_expr (fun (e : A.expr) -> match twin e with
      | None -> e
      | Some (m, n) ->
        match Option.bind (Hashtbl.find_opt pctx.module_globals m) (fun g -> Hashtbl.find_opt g n) with
        | Some (GFunc _ as f) ->
          let name = Syntax.Twins.typed_name m ^ "." ^ n in
          Hashtbl.replace fs.menv.globals name f;
          { e with desc = A.Name (name, A.Made) }
        | Some _ -> e
        | None -> Anys.ask_typed_function m n; e) e

(* [e] with the typed form of each function of a standard module that dynamic code has another of (Syntax.Twins) *)
let with_typed_functions fs (e : A.expr) : A.expr = let kept = captures_kept fs in Fun.protect ~finally:kept (fun () -> with_typed_functions_ fs e)

let note_ordinary loc = Anys.note_ordinary !Syntax.Diag.file loc

(* [f ()] by the rules of an ordinary module; None, and nothing is narrowed by it, where that stops *)
let as_ordinary : 'a. fscope -> (unit -> 'a) -> 'a option = fun fs f ->
  let narrowed = fs.narrowed and file = !Syntax.Diag.file and captured = captures_kept fs and texts = !Effects.runtime_text in
  typed_only := true;
  match Fun.protect ~finally:(fun () -> typed_only := false) f with
  | x -> Some x
  | exception Syntax.Diag.Error (l, m) ->
    if Dynamic.why_ordinary then prerr_endline (Printf.sprintf "%s:%d:%d: not as an ordinary module has it: %s" file l.line (l.col + 1) m);
    Effects.runtime_text := texts; captured (); fs.narrowed <- narrowed; Syntax.Diag.file := file; Anys.suspect := None; None

(* An object of a class of dynamic code's own standard modules (its Counter, its deque): what is done with it is found when it runs *)
let of_dynamic_std (t : ty) =
  let own (c : cls) = Hashtbl.mem dynamic_mods c.cmod && Stdmods.is_std_module c.cmod && c.cmod <> Dynamic.enum_module || Dynamic.is_value_enum c in
  (* (a dataclass with a field that is an Any: its text, its == and its hash are of its fields) *)
  let holds_any (c : cls) = (c.dataclass || is_namedtuple c) && List.exists (fun (f : field) -> mentions_any f.fty) (generic_of c).fields in
  let rec go = function
    | TClass c -> own c || holds_any c || List.exists (fun k -> own k || holds_any k) (strict_ancestors c)
    | TOptional t | TMaybe t | TList t | TSet t | TFrozenSet t | TTupleOf t | TIter t -> go t
    | TDict (k, v) -> go k || go v
    | TTuple ts | TUnion ts -> List.exists go ts
    | _ -> false in
  go t

let reads_any_ fs (e : A.expr) =
  let any (t : ty) = mentions_any t || of_dynamic_std t in
  W.exists_expr (fun (e : A.expr) -> match e.desc with
      (* (an attribute by a name that is a value; a copy of an object of any class below the one that is known) *)
      | A.Name (("getattr" | "setattr" | "hasattr" | "delattr" | "vars" | "dir" | "type" | "NotImplemented" as n), _) when builtin_name fs n -> true
      | A.Name (n, _) -> (match lookup_local fs n with
          | Some v -> any v.vty
          | None -> (match global_of fs n with
              | Some (GVar v) -> any v.vty
              | Some (GFunc f) -> List.mem f.fmod [ "copy"; "pickle"; "dataclasses" ] && Stdmods.is_std_module f.fmod
              | _ -> false))
      (* (rng.sample(range(10 ** 9), 3): an ordinary module makes a list of it) *)
      | A.Call ({ desc = A.Attribute (_, ("sample" | "choice" | "choices")); _ }, { desc = A.Call ({ desc = A.Name ("range", _); _ }, _, _); _ } :: _, _) -> true
      | A.Attribute ({ desc = A.Name (("copy" | "pickle" | "dataclasses" as m), _); _ }, _) when lookup_local fs m = None && Stdmods.is_std_module m -> true
      | A.Attribute (_, x) -> Dynamic.is_class_stored x || Dynamic.may_store x || (Dynamic.is_stored x && List.mem x [ "add_note"; "with_traceback"; "args" ])   (* (an exception's own) *)
                              || (Dynamic.is_stored x && List.exists (fun (c : cls) -> not (Stdmods.is_std_module c.cmod) && List.exists (fun (m : meth) -> m.mname = x) c.methods) !all_classes)
      | _ -> Anys.is_display !Syntax.Diag.file (A.written_there e.loc)) e

(* Whether an expression reads a name that is an Any, an attribute that dynamic code may give any object, or has a display
   that is one from the start: it is dynamic code's *)
let reads_any fs (e : A.expr) = let kept = captures_kept fs in Fun.protect ~finally:kept (fun () -> reads_any_ fs e)

(* set(x for x in xs) and dict((k, v) for ...): each value put in as it comes, the comprehension of a set or a dict *)
let comprehension_call fs (f : A.expr) (args : A.expr list) (kws : A.keyword list) =
  match f.desc, args with
  | A.Name ((("set" | "dict") as n), _), [ { desc = A.Comp (`Gen, [ x ], _); _ } ] when kws = [] && builtin_name fs n ->
    n = "set" || (match x.desc with A.Tuple [ k; v ] -> not_starred k && not_starred v | _ -> false)
  | _ -> false

(* A literal. *)
let literal loc (c : A.constant) =
  match c with
  | A.Int s -> (
    match Int64.of_string_opt s with
    | Some n when Syntax.Int_mode.fits n -> mk (Int n) TInt loc
    | _ when !Syntax.Int_mode.bigint -> (
      (* past 64 bits: exact (CPython's SyntaxError past 4300 decimal digits is the lexer's) *)
      match Syntax.Bigint.of_literal_opt s with
      | Some _ when String.length s > 4300 && not (String.length s > 1 && s.[0] = '0') ->
        error loc "Exceeds the limit (4300 digits) for integer string conversion: value has %d digits; use sys.set_int_max_str_digits() to increase the limit - Consider hexadecimal for huge integer literals to avoid decimal conversion limits." (String.length s)
      | Some b -> mk (BigInt b) TInt loc
      | None -> error loc "invalid integer literal")
    | _ when Syntax.Int_mode.narrow () && Stdmods.is_std_module !cur_mod ->
      error loc "the standard module %s needs ints past 32 bits: it is not for a program built with int = 32"
        (if Log_calls.is_log_module !cur_mod then "snakehead.log" else !cur_mod)
    | _ when Syntax.Int_mode.narrow () ->
      error loc "integer literal beyond 32 bits (int has 32 bits: int = 32); in a fixed width, u32(...) or i64(...), it may stand"
    | _ -> error loc "integer literal beyond 64 bits (int has 64 bits: int = 64)")
  | A.Float (f, text) -> mk (Float (f, text)) TFloat loc
  | A.Str s -> mk (Str s) TStr loc
  | A.Bytes s -> mk (Bytes s) TBytes loc
  | A.Bool b -> mk (Bool b) TBool loc
  | A.None_ -> mk None_ TNone loc
  | A.Ellipsis ->
    error loc "`...` is not supported as a value; as the body of a method (an abstract one, a Protocol's) it gives no types, so the method needs its hints (def f(self) -> T: ...)"
  | A.Imag _ -> error loc "a complex number is not supported here yet"

let is_self fs (e : A.expr) = match e.desc with A.Name ("self", _) -> fs.self_cls <> None | _ -> false

(* Whether the local [n] has a value at [at] on every path that a glance at the statements before it shows: a parameter, one
   assigned above, or the target of the loop around it *)
let surely_bound fs n (at : A.loc) =
  let before (l : A.loc) = l.end_line < at.line || (l.end_line = at.line && l.end_col <= at.col) in
  let around (l : A.loc) = (l.line < at.line || (l.line = at.line && l.col <= at.col)) && not (before l) in
  let binds (t : A.expr) = List.mem n (W.target_names t) in
  let rec above (body : A.stmt list) = List.exists (fun (s : A.stmt) ->
      if before s.sloc then match s.s with
        | A.Assign (ts, _) -> List.exists binds ts
        | A.AnnAssign (_, _, Some { desc = A.Name (u, _); _ }, _) when u = Dynamic.unbound_name -> false
        | A.AnnAssign (t, _, Some _, _) | A.AugAssign (t, _, _) -> binds t
        | A.With (items, _) -> List.exists (fun (i : A.withitem) -> Option.fold ~none:false ~some:binds i.optional_vars) items
        | _ -> false
      else around s.sloc && (match s.s with
          | A.For (t, _, inside, _) -> (binds t && List.exists (fun (b : A.stmt) -> around b.sloc) inside) || List.exists above (W.blocks s)
          | _ -> List.exists above (W.blocks s))) body in
  fs.comp_state = None && lookup_local fs n <> None && not (Hashtbl.mem (W.handler_names fs.body_ast) n)
  && (List.mem n fs.param_names || above fs.body_ast)

(* Whether evaluating [e] raises nothing and runs nothing of the program's, so that it does not matter whether it is
   evaluated before what stands before it raises: a constant, a name that has a value here, a field of self's that
   __init__ always sets, a sum of numbers, a slice of them *)
let rec is_quiet fs (e : A.expr) = match e.desc with
  | A.Constant _ | A.Lambda _ -> true
  | A.Name (n, _) -> Names.is_hidden n || surely_bound fs n e.loc
  | A.Attribute ({ desc = A.Name ("self", _); _ }, x) ->
    (match fs.self_cls with
     | Some c when is_self fs { e with desc = A.Name ("self", A.Made) } && not fs.in_init && find_field c x <> None ->
       (match find_method c "__init__" with
        | Some m -> List.mem x (W.init_fields ~surely:true m.mast.body)
        | None -> false)
     | _ -> false)
  | A.UnaryOp (A.USub, { desc = A.Constant (A.Int _ | A.Float _); _ }) -> true
  | A.BinOp (a, (A.Add | A.Sub | A.Mult), b) ->
    let number x = is_quiet fs x && (match (check_expr fs x).ty with TInt | TFloat | TBool -> true | _ -> false) in
    number a && number b
  | A.Slice (a, b, c) -> List.for_all (Option.fold ~none:true ~some:(is_quiet fs)) [ a; b; c ]
  | _ -> false

(* [e] checked, where it is a `T | None` of dynamic code *)
let none_probe fs (e : A.expr) = match check_expr fs e with x when may_be_none x -> Some x | _ -> None

(* What [none] makes of a statement or an expression of dynamic code on a `T | None`, or else what [plain] does. A
   module whose types all are known passes as typed code does, and is the same with the marker: [plain] first there *)
let none_or_plain (none : unit -> stmt list option) (plain : unit -> stmt list) : stmt list =
  if not (types_looked_for ()) then plain ()
  else if mixed_now () || !typed_only then (match none () with Some r -> r | None -> plain ())
  else match plain () with
    | r -> r
    | exception (Syntax.Diag.Error _ as e) -> (match none () with Some r -> r | None -> raise e)

let mk_stmt s (loc : A.loc) =
  let id = fresh_id () in
  Hashtbl.replace pctx.stmt_ids id loc;
  { s; id; sloc = loc }

(* [e] held in a hidden local (for [what], at [l]), by a statement at [loc] *)
let hold_hidden fs loc ?ty what l (e : expr) =
  let v = new_var (Hidden.part what l) (Option.value ty ~default:e.ty) in
  Hashtbl.replace fs.local_names v.vname ();
  Hashtbl.replace fs.vars v.vname v;
  (v, mk_stmt (Assign (v, e)) loc)

(* [e] held in a hidden local for a place at [at], whose end tells it from those that begin where it does (a[i][j]) *)
let hold_none fs loc what (at : A.loc) (e : expr) =
  hold_hidden fs loc (Printf.sprintf "none_%s_%d_%d" what at.end_line at.end_col) at e

(* The type of the items of a display without a type expected that has a None written among them, or
   among the items of its tuples, [("a", 1.5), ("b", None)]: T | None there, as mypy joins them, T being
   the others' (one type, or classes with a common base; a float where there are ints and floats).
   None where nothing is None, or where the rest have no such type. *)
let optional_items fs (items : A.expr list) : ty option =
  let is_none (x : A.expr) = match x.desc with A.Constant A.None_ -> true | _ -> false in
  let rec has_none (x : A.expr) = is_none x || (match x.desc with A.Tuple xs -> List.exists has_none xs | _ -> false) in
  let rec column (cells : A.expr list) : ty option =
    let some = List.filter (fun x -> not (is_none x)) cells in
    let t = match some with
      | [] -> None
      | { desc = A.Tuple xs; _ } :: _ when List.exists has_none some ->
        let n = List.length xs in
        let rows = List.map (fun (x : A.expr) -> match x.desc with
            | A.Tuple xs when List.length xs = n && not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) xs) -> xs
            | _ -> []) some in
        if n = 0 || List.mem [] rows then None
        else
          let columns = List.init n (fun k -> column (List.map (fun xs -> List.nth xs k) rows)) in
          if List.mem None columns then None else Some (TTuple (List.map Option.get columns))
      | _ ->
        let one (x : A.expr) = (unwiden (check_expr fs x)).ty in
        let join acc t = match acc with
          | Some (TInt | TFloat as a) when (t = TInt || t = TFloat) && not (equal_ty a t) -> Some TFloat
          | Some a -> Implicit.join a t
          | None -> None in
        (match List.map one some with
         | t :: ts -> List.fold_left join (Some t) ts
         | [] -> None) in
    if List.length some = List.length cells then t else Option.bind t (fun t -> Implicit.join t TNone) in
  if List.length items > 1 && List.exists has_none items then column items else None

(* The type of two different ones, of objects (or None) of the program's classes: the nearest base class of both *)
let joined_classes (a : ty) (b : ty) : ty option =
  let rec classy = function TClass c -> not c.cbuiltin && c.tparams = [] && c.chost = None && not c.value | TOptional t -> classy t | _ -> false in
  if dynamic_now () || equal_ty a b || not (classy a && classy b) then None else Implicit.join a b

(* The statement that evaluates [x]: a log call's test and call are statements of their own (log_call) *)
let expr_stmt (x : expr) loc =
  match x.e with
  | Comp (_ :: written, v) when Log_calls.is_mark v.vname -> written
  | _ -> [ mk_stmt (ExprStmt x) loc ]

(* [k] of [x] held in a local, evaluated once and before what [k] makes evaluates: [x] itself where
   it is a local already, else in a hidden one (the statements of an expression, Comp). *)
let bind_first ?(always = false) fs name loc (x : expr) (k : expr -> expr) =
  match x.e with
  | (Local _ | Self) when not always -> k x
  | _ ->
    (* a name of its own: each attribute of p.node.r.line starts at one place, and an expression
       may be checked for several tests (p.node.line in (1, 2)) *)
    let rec free n =
      let part = if n = 1 then name else Printf.sprintf "%s%d" name n in
      if Hashtbl.mem fs.vars (Hidden.part part loc) then free (n + 1) else part in
    let name = free 1 in
    let v = new_var (Hidden.part name loc) x.ty in
    Hashtbl.replace fs.vars v.vname v;
    (* (ids in order: Cpp_shape.place declares a local at the first statement by id) *)
    let first = mk_stmt (Assign (v, x)) x.loc in
    let r = k (mk (Local v) x.ty x.loc) in
    let res = new_var (Hidden.part (name ^ "_result") loc) r.ty in
    if r.ty = TNone then begin   (* (a call of a function without a result is a statement) *)
      let ran = mk_stmt (ExprStmt r) loc in
      mk (Comp ([ first; ran; mk_stmt (Assign (res, mk None_ TNone loc)) loc ], res)) TNone loc
    end else
    let second = mk_stmt (Assign (res, r)) loc in
    mk (Comp ([ first; second ], res)) r.ty loc

(* Of a parameter of the method [m] of the object [b]: where [m] is of a standard generic class and the parameter's type
   names the class's (deque[T].append's x, defaultdict[K, V].__setitem__'s), whether a hint gives the type of [b] *)
let held_by (b : expr) (m : meth) (p : param) =
  if not (Stdmods.is_std_module m.mcls.cmod) then None else
  match List.find_opt (fun (q : param) -> q.pname = p.pname) m.msig.params with
  | Some q when has_type_var q.pty -> Some (hinted_place b)
  | _ -> None

(* A call of an Any [c] in dynamic code *)
let call_of_any fs loc (c : expr) (args : A.expr list) (kws : A.keyword list) =
  if List.exists (fun (k : A.keyword) -> k.arg = None) kws then error loc "** in a call of an Any is not supported yet";
  (* keyword arguments: their names after a "/", their values after the positional ones *)
  let spec = if kws = [] then "call" else "call:/" ^ String.concat "," (List.map (fun (k : A.keyword) -> Option.get k.arg) kws) in
  dyn spec TAny loc (c :: List.map (fun a -> as_bound (check_expr fs a)) args
                     @ List.map (fun (k : A.keyword) -> as_bound (check_expr fs k.value)) kws)

(* Whether [v] is a module variable: one the module's top assigns too, while the top is checked
   (it is the module's, Hir.var.vglobal, only after: module_init) *)
let module_var fs (v : var) =
  v.vglobal <> None
  || (match !top_scope with Some t -> t == fs && Hashtbl.fold (fun _ (w : var) found -> found || w == v) t.vars false | None -> false)

(* What a generator gives whose result is written Iterable[T], or a local that holds it: what takes an Iterator does not
   take it, though it is one as it runs *)
let iterable_only (x : expr) =
  Hashtbl.length Decl.iterable_results > 0
  && match x.e with
  | Call ((Func f | Generic (f, _)), _, _) -> Hashtbl.mem Decl.iterable_results (f.fmod, f.name, f.floc_)
  | Call ((Method m | GenericMethod (m, _)), _, _) -> Hashtbl.mem Decl.iterable_results (m.mcls.cmod, m.mname, m.mloc)
  | Local v -> Hashtbl.mem iterable_vars v.vid
  | _ -> false

(* raise E or raise E(...) *)
let check_raise fs loc (e : A.expr) (cause : A.expr option) =
  let one s = [ mk_stmt s loc ] in
  (* an exception class raised (or given as the cause) is called with no arguments *)
  let made (e : A.expr) =
    match e.desc with
    | A.Name (n, _) -> (
      match Hashtbl.find_opt fs.menv.globals n with
      | Some (GClass c) when lookup_local fs n = None -> check_expr fs { e with desc = A.Call (e, [], []) }
      | _ -> check_expr fs e)
    | _ -> check_expr fs e
  in
  (* a value of dynamic code: an exception (an object made of it where it is a class), or CPython's TypeError as it runs *)
  (* (and what is seen to be no exception, `raise "text"`: that TypeError where it runs) *)
  let known what target (x : expr) =
    let x = match x.ty with
      | TClass c when subclass c (base_exception fs.menv) -> x
      | (TNone | TOptional _) when what = "to_cause" -> x
      | TAny -> x
      | _ when dynamic_now () -> to_any e.loc x
      | _ -> x in
    if x.ty = TAny && dynamic_now () then dyn_to e.loc ~target (dyn ("builtin:" ^ what) TAny e.loc [ x ]) else x in
  let raised x = known "to_raise" (TClass (base_exception fs.menv)) x in
  let class_named (e : A.expr) = match e.desc with
    | A.Name (n, _) -> lookup_local fs n = None && (match Hashtbl.find_opt fs.menv.globals n with Some (GClass _) -> true | _ -> false)
    | _ -> false in
  (* raise X from Y: X, then Y, evaluated; Y (an exception or None) becomes X's __cause__ and
     __suppress_context__ is set (snakehead::with_cause gives X back) *)
  let x = match cause with
    | None -> raised (made e)
    | Some ce ->
      let with_cause (x : expr) y0 =
        let y = known "to_cause" (TOptional (TClass (base_exception fs.menv))) y0 in
        (match y.ty with
         | TNone -> ()
         | TClass k | TOptional (TClass k) when subclass k (base_exception fs.menv) -> ()
         | t -> error ce.loc "exception causes must derive from BaseException (not %s)" (ty_name t));
        (* it gives X back: every argument escapes *)
        call_rt (runtime ~allocates:nothing ~level:Heap ~writes:true ~escape:ArgsPassed (CFunc "snakehead::with_cause"))
          x.ty loc [ x; y ] in
      (* a class is called, and an Any looked at, once both are evaluated: X first, then Y *)
      let held name (e : A.expr) k =
        if class_named e then k (fun () -> made e) else bind_first ~always:true fs name e.loc (made e) (fun v -> k (fun () -> v)) in
      if ce.desc = A.Constant A.None_ then with_cause (raised (made e)) (made ce)
      else if class_named e || (dynamic_now () && (made e).ty = TAny) then
        held "raised" e (fun x -> held "cause" ce (fun y ->
            with_cause (raised (x ())) (y ())))
      else with_cause (raised (made e)) (made ce) in
  match x.ty with
  | TClass c when subclass c (base_exception fs.menv) ->
    (* SystemExit ends the program with its code, KeyboardInterrupt as interrupted (the runtime's
       run_main; SPEC.md 4.2, 4.6) *)
    ignore c;
    one (Raise (Some x, None))
  | _ -> error e.loc "raise needs an exception"

(* The loops of a generator expression ([pre], as desugar_comp gives them) as the body of the
   generator CPython makes of it (PEP 479): a StopIteration that leaves it is a RuntimeError with
   the original as its cause. Not one of the first iterable's own evaluation, before the generator
   runs, nor of its consumer's work ([running], set around that: consumer): it goes on as it is. *)
let genexp_body fs loc ~running ~running_id (pre : stmt list) =
  let calls (x : expr) = match x.e with
    | Call (Builtin { bk = GenOp _ | JobOp _; _ }, _, _) | CallValue _ | Operator _ -> true
    | Call (Builtin _, xs, _) -> List.exists (fun (x : expr) -> classes_in_ty [] x.ty <> [] || x.ty = TAny || (match x.ty with TFunc _ -> true | _ -> false)) xs
    | Call _ -> true
    | Compare _ | Chain _ | Not _ | Format _ | Index _ | Arith _ | Neg _ ->
      List.exists (fun (y : expr) -> classes_in_ty [] y.ty <> []) (children x)
    | _ -> false in
  let runs (e : expr) = exists_expr calls e in
  let body_runs b = List.exists (exists_stmt (fun s -> List.exists runs (stmt_exprs s))) b in
  match List.rev pre with
  | ({ s = (ForList (_, _, b) | ForIter (_, _, b) | ForRange (_, _, _, _, b)); _ } as l) :: rest when body_runs b ->
    let own = match l.s with
      | ForIter (_, { e = Call ((Func { generator = Some _; _ } | Method { msig = { ret = TIter _ | TGen _; _ }; _ }), xs, _); _ }, _) ->
        List.exists runs xs
      | ForIter (_, x, _) | ForList (_, x, _) -> runs x
      | ForRange (_, a, b, _, _) -> runs a || runs b
      | _ -> false in
    let stop = Exceptions.find "StopIteration" in
    let e = new_var (Hidden.genexp_stop loc) (TClass stop) in
    Hashtbl.replace fs.local_names e.vname ();
    Hashtbl.replace fs.vars e.vname e;
    let narrowed = fs.narrowed in
    let raised = check_raise fs loc
        (A.mk (A.Call (a_name (Hidden.builtin "RuntimeError") loc, [ A.mk (A.Constant (A.Str "generator raised StopIteration")) loc ], [])) loc)
        (Some (a_name e.vname loc)) in
    fs.narrowed <- narrowed;
    let flag, l, first =
      if not own && !running = None then ([], l, [])
      else begin
        let v = match !running with Some v -> v | None -> new_var (Hidden.part "running" loc) TBool in
        Hashtbl.replace fs.vars v.vname v;
        let started = mk_stmt (Assign (v, mk (Bool true) TBool loc)) loc in
        let l = match l.s with
          | ForList (x, i, b) -> { l with s = ForList (x, i, started :: b) }
          | ForIter (x, i, b) -> { l with s = ForIter (x, i, started :: b) }
          | ForRange (x, a, z, k, b) -> { l with s = ForRange (x, a, z, k, started :: b) }
          | _ -> l in
        ([ { s = Assign (v, mk (Bool false) TBool loc); id = running_id; sloc = loc } ], l,
         [ mk_stmt (If (mk (Not (mk (Local v) TBool loc)) TBool loc, [ mk_stmt (Raise (None, Some e)) loc ], [])) loc ])
      end in
    let handler = { htype = stop; hclasses = [ stop ]; hvar = Some e; hunbind = None; hbody = first @ raised; hloc = loc } in
    List.rev rest @ flag @ [ mk_stmt (Try ([ l ], [ handler ], [], [])) loc ]
  | _ -> pre

(* A read with no effect, which may be repeated or left out: a local, a field of one, self, a
   literal. *)
let rec plain_read (y : expr) =
  match y.e with
  | Local _ | Self | Const _ | Int _ | Float _ | Bool _ | Str _ | None_ | EnumMember _ -> true
  | Field (o, _, _) -> plain_read o
  | Widen z | UnionGet (z, _) | NotNone (z, _) | NarrowedAs (z, _, None, _) -> plain_read z
  | Neg { e = Int _ | Float _; _ } -> true
  | _ -> false

(* A fixed tuple whose length (truth) is a constant: reading it runs no code (a name, a field, a
   literal of such reads), so the read can be left out *)
let rec fixed_tuple_read (x : expr) =
  match x.e with
  | TupleLit xs -> List.for_all (fun y -> plain_read y || fixed_tuple_read y) xs
  | _ -> plain_read x

(* Whether objects of a [t] are ordered by a method of their class (or by the order @dataclass
   makes), and the function value `lambda a, b: a < b` (or >) that a sort of them calls *)
let object_order (t : ty) =
  match t with
  | TClass c when not (c.cbuiltin || c.chost <> None || is_protocol c || is_typeddict c || is_namedtuple c) ->
    c.dorder || List.exists (fun n -> Dunders.find t n <> None) [ "__lt__"; "__gt__" ]
  | _ -> false

let order_lambda (loc : A.loc) op =
  (* (one column on: a closure is named by its place) *)
  let at = { loc with col = loc.col + 1 } in
  let arg n = { A.name = n; annotation = None; aloc = at } in
  let args = { A.posonlyargs = []; args = [ arg Hidden.left; arg Hidden.right ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
  A.mk (A.Lambda (args, a_cmp (a_name Hidden.left at) op (a_name Hidden.right at) at)) at

(* A read of a narrowed variable or field as what it is declared to be *)
let whole (x : expr) =
  match x.e with
  | NotNone (({ e = Field _ | Local _; _ } as y), _) | UnionGet (({ e = Field _ | Local _; _ } as y), _)
  | NarrowedAs (({ e = Field _ | Local _; _ } as y), _, None, _) -> y
  | Local v -> { x with ty = v.vty }
  | _ -> x

(* The module variable holding class attribute [attr] of dynamic code of [c] or its nearest
   base (Dynamic.class_attrs) *)
let class_attr_owner fs (c : cls) attr =
  if Dynamic.is_given attr then None else   (* (looked up when it runs) *)
  let rec go (c : cls) =
    let n = Dynamic.class_attr_global c.cname attr in
    match Hashtbl.find_opt fs.menv.globals n with
    | Some (GVar v) when v.vglobal = Some (generic_of c).cmod -> Some n   (* (not that of another module's class of the name) *)
    | _ -> (match c.base with Some b -> go b | None -> None) in
  go c

(* The class attribute of dynamic code that [c] has for a method [attr] of a base's: of [c] itself or of a class between the two *)
let attr_over_method (c : cls) attr =
  let rec go (c : cls) =
    if List.exists (fun (m : meth) -> m.mname = attr) (generic_of c).methods then None
    else if own_class_attr c attr then Some c
    else Option.bind c.base go in
  if Hashtbl.length Types.dynamic_mods = 0 || not (Dynamic.is_stored attr) then None else go c

(* A type named as a value, where one is compared with type(x): a class, an Enum, a built-in
   type; or a value of a type object (a local holding type(y)). *)
let type_value fs (e : A.expr) =
  let loc = e.A.loc in
  match e.A.desc with
  | A.Name (n, _) when lookup_local fs n = None -> (
    match global_of fs n with
    | Some (GClass c) ->
      if c.tparams <> [] then error loc "the generic class %s as a type object is not supported yet" n;
      mk (TypeRef (TClass c)) (TType (TClass c)) loc
    | Some (GEnum en) -> mk (TypeRef (TEnum en)) (TType (TEnum en)) loc
    | Some (GVar _) when dynamic_now () -> check_expr fs e   (* (a type a variable holds) *)
    | Some _ -> error loc "%s is not a type" n
    | None -> (
      let t = match n with
        | "int" -> TInt | "float" -> TFloat | "bool" -> TBool | "str" -> TStr
        | "list" -> TList TInt | "dict" -> TDict (TInt, TInt) | "set" -> TSet TInt | "tuple" -> TTuple []
        | _ -> cycle_not_ready loc n; error loc "unknown type %s" n in
      if not (builtin_name fs n) then (cycle_not_ready loc n; error loc "unknown type %s" n);
      mk (TypeRef t) (TType t) loc))
  | _ ->
    let x = check_expr fs e in
    (match x.ty with TType _ -> () | TAny when dynamic_now () -> () | t -> error loc "a %s compared with a type object" (ty_name t));
    x

(* Whether an operand of a comparison is a type object: type(x), or a local holding one. *)
let is_type_operand fs (e : A.expr) =
  match e.A.desc with
  | A.Call ({ desc = A.Name ("type", _); _ }, [ _ ], []) -> builtin_name fs "type"
  | A.Name (n, _) -> (match lookup_local fs n with
      | Some { vty = TType _; _ } -> true
      | Some _ -> false
      | None -> (* int, float, str, bool: the built-in type itself (hints["n"] is int) *)
        List.mem n [ "int"; "float"; "str"; "bool" ] && builtin_name fs n)
  | _ -> false

let struct_module m = Hashtbl.find_opt mod_pynames m = Some "struct" && Stdmods.is_std_module m

(* A value kept in an exception's args, which the exception's text shows: a dataclass's __repr__ is
   generated where it can be *)
let shown_in_args (x : expr) =
  match x.ty with
  | TClass _ | TOptional (TClass _) | TUnion _ -> (try printable_check ~try_:true ~as_repr:true x.loc x.ty with Syntax.Diag.Error _ -> ())
  | _ -> ()

(* A built-in exception, ValueError("bad"): its args are the arguments, as Any (SPEC.md 4.2) *)
let builtin_exception fs loc (c : cls) (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "%s() takes no keyword arguments (CPython raises TypeError)" c.cname;
  let xs = List.map (fun (a : A.expr) -> let x = check_expr fs ~expected:TAny a in shown_in_args x; to_any a.loc x) args in
  call_rt (runtime ~allocates:(Some (Printf.sprintf "allocates a %s" c.cname)) ~level:Heap ~escape:(ArgsStored "stored in the exception's args")
             (CFunc (Printf.sprintf "snakehead::exception_with<snakehead::%s>" c.cname))) (TClass c) loc xs

(* A call of a function value: positional arguments only. *)
let call_value fs loc (c : expr) (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "a function value takes no keyword arguments";
  match c.ty with
  | TFunc (pts, r) ->
    if List.length args <> List.length pts then
      error loc "this %s takes %d argument(s), not %d" (ty_name c.ty) (List.length pts) (List.length args);
    let hinted = hinted_place c || (match c.e with Local v -> v.vname = passed_function | _ -> false) and hint = place_hint c in
    let xs = List.mapi (fun i ((a : A.expr), t) ->
        into ?hint:(with_type t (Option.bind hint (Wider_hints.parameter i))) hinted (fun () -> expect_ty a.loc ~target:t (check_expr fs ~expected:t a))) (List.combine args pts) in
    mk (CallValue (c, xs, List.mapi (fun i _ -> i) xs)) r loc
  | _ -> assert false

(* The call of a function that may be None, in dynamic code: the arguments are evaluated before None raises *)
let none_call fs (loc : A.loc) (c : expr) (args : A.expr list) (kws : A.keyword list) =
  let none = Raises "'NoneType' object is not callable" in
  if List.for_all (is_quiet fs) args && List.for_all (fun (k : A.keyword) -> is_quiet fs k.value) kws then call_value fs loc (settle none c) args kws
  else begin
    let v, first = hold_none fs loc "called" loc c in
    let pre = ref [ first ] in
    let held k (a : A.expr) =
      if is_quiet fs a then a
      else let v, s = hold_none fs loc (Printf.sprintf "argument%d" k) loc (as_bound (check_expr fs a)) in pre := s :: !pre; a_name v.vname a.loc in
    let args = List.mapi held args in
    let kws = List.mapi (fun i (k : A.keyword) -> { k with value = held (List.length args + i) k.value }) kws in
    let r = call_value fs loc (settle none (mk (Local v) c.ty loc)) args kws in
    if r.ty = TNone then begin
      let res = new_var (Hidden.part (Printf.sprintf "none_result_%d_%d" loc.end_line loc.end_col) loc) TNone in
      mk (Comp (List.rev !pre @ [ mk_stmt (ExprStmt r) loc; mk_stmt (Assign (res, mk None_ TNone loc)) loc ], res)) TNone loc
    end else
      let res, last = hold_none fs loc "result" loc r in
      mk (Comp (List.rev !pre @ [ last ], res)) r.ty loc
  end

(* A call of a function, or of a method of self's, whose result is Never *)
let calls_never fs (st : A.stmt) =
  Hashtbl.length never_returns > 0
  && match st.s with
  | A.Expr { desc = A.Call ({ desc = A.Name (n, _); _ }, _, _); _ } ->
    lookup_local fs n = None && (match global_of fs n with Some (GFunc f) -> Hashtbl.mem never_returns (f.fmod, f.name, f.floc_) | _ -> false)
  | A.Expr { desc = A.Call ({ desc = A.Attribute ({ desc = A.Name ("self", _); _ }, n); _ }, _, _); _ } ->
    (match fctx.cls with
     | Some c -> (match find_method c n with Some m -> Hashtbl.mem never_returns (m.mcls.cmod, m.mname, m.mloc) | None -> false)
     | None -> false)
  | _ -> false

(* Whether [st] is `m.exit(...)` of the module sys (or an alias of it): it raises SystemExit, so
   its block ends there for the narrowings (Narrow.exits) and the count (4.7) *)
let is_sys_exit fs (st : A.stmt) =
  match W.exit_call_module st with
  | Some m -> (match global_of fs m with Some (GModule MSys) -> true | _ -> false)
  | None -> calls_never fs st

(* lib.name of a generated module whose cdef has no function [attr] *)
let cffi_unknown loc cm m attr =
  error loc "%s.%s: the cdef of %s (its build file, %s) declares no function %s, nor a constant (global variables are not read yet)"
    m attr cm (Filename.basename (Ffi.find cm).build_file) attr

(* Whether nothing that the arguments of a call do can be seen, nor what they raise *)
let quiet_args (args : A.expr list) (kws : A.keyword list) =
  let rec quiet (a : A.expr) = match a.desc with
    | A.Name _ | A.Constant _ | A.Lambda _ -> true
    | A.Tuple xs | A.List xs -> List.for_all quiet xs
    | A.UnaryOp (_, { desc = A.Constant _; _ }) -> true
    | _ -> false in
  List.for_all quiet args && List.for_all (fun (k : A.keyword) -> quiet k.value) kws

(* The receiver of a call of an Any's method: CPython's AttributeError where it has none of the name comes before the arguments run *)
let having_method loc (b : expr) attr (args : A.expr list) (kws : A.keyword list) =
  if quiet_args args kws then b else dyn "builtin:method_there" TAny loc [ to_any loc b; mk (Str attr) TStr loc ]

(* ThreadPoolExecutor's submit(f, a, b) and map(f, xs): _submit2 and _map1 of stdlib/concurrent/futures/thread.py,
   generic in the arguments' types *)
let pool_function loc home name n =
  match Option.bind (Hashtbl.find_opt pctx.module_globals home) (fun g -> Hashtbl.find_opt g (Printf.sprintf "%s%d" name n)) with
  | Some (GFunc fn) -> fn
  | _ -> error loc "internal error: stdlib/concurrent/futures/thread.py has no %s%d" name n

let implicit_meth (m : meth) =
  !Implicit.active && m.mcls.chost = None
  && (Implicit.is_placeholder m.msig.ret || List.exists Implicit.open_param m.msig.params)

(* The signatures of a method's overloads (Decl.declare_method_overloads), as class [c] sees them *)
let method_overloads (c : cls) (m : meth) =
  if implicit_meth m || (Hashtbl.mem dynamic_mods m.mcls.cmod && (dynamic_now () || Decl.by_name m)) then None
  else
    Option.map (List.map (fun ((sg : signature), _) ->
        { params = List.map (fun p -> { p with pty = member_ty c p.pty }) sg.params; ret = member_ty c sg.ret }))
      (Hashtbl.find_opt overloads (meth_key m))

(* t[k] of a tuple, k a constant within it *)
let tuple_item loc (x : expr) k =
  match x.ty with
  | TTuple ts -> call_rt (runtime ~allocates:nothing ~escape:ArgsPrinted (CFunc (Printf.sprintf "std::get<%d>" k))) (List.nth ts k) loc [ x ]
  | _ -> assert false

(* A value read more than once by a format: a hidden local where reading it again could differ
   (the statements that set it, and the value to read). *)
let bind_once fs loc k (x : expr) =
  match x.e with
  | Local v when not (module_var fs v) -> ([], x)
  | Int _ | Float _ | Bool _ | Str _ | Const _ | None_ -> ([], x)
  | _ ->
    let v = new_var (Hidden.arg k) x.ty in
    v.cname_ <- Hidden.arg_cpp k loc;
    ([ mk_stmt (Assign (v, x)) loc ], mk (Local v) x.ty x.loc)

(* A variable shared with a closure that assigns it or reads it after it changes: it moves
   into a heap cell, made once per call of the function owning it. *)
let box fs loc (v : var) =
  if not v.boxed then begin
    let rec owner s =
      if (match Hashtbl.find_opt s.vars v.vname with Some w -> w == v | None -> false)
      || List.exists (function Some w -> w == v | None -> false) s.handler then Some s
      else match s.outer with Some o -> owner o | None -> None in
    match owner fs with
    | None ->
      let clause = Names.hidden "clause_" in
      if String.starts_with ~prefix:clause v.vname then
        error loc "%s, an except clause's name, is read by a function made in a comprehension: not supported yet: assign it to another variable first"
          (String.sub v.vname (String.length clause) (String.length v.vname - String.length clause));
      error loc "%s cannot be shared with a closure" v.vname
    | Some s ->
      (* a parameter gets its cell when the function starts (Decls); a loop, with, except or
         unpacking target takes its value through a hidden local (share_targets) *)
      if s.gen_elt <> None && List.mem v.vname s.param_names then
        error loc "a closure in a generator sharing the parameter %s, which changes, is not supported yet: copy it into a local first" v.vname;
      v.boxed <- true
  end

(* A body whose loop, with, except and unpacking targets that closures share (in cells) bind
   a hidden local first, assigned into the cell at the top of the block (or right after the
   unpacking): `for i in r: ...` becomes `for i_value in r: i = i_value; ...`, so each closure
   reads the one cell, as CPython's closures read the one variable. In a program with threads a
   module variable's too: each store into one is then an Assign, published and atomic (T7). *)
let share_targets (body : stmt list) =
  let shared (v : var) = v.boxed || (v.vglobal <> None && !Syntax.Threads.on) in
  let taken = Hashtbl.create 16 in
  List.iter (fun (v : var) -> Hashtbl.replace taken v.cname_ ()) (Cpp_shape.collect_vars [] body);
  let hidden = Hashtbl.create 4 in
  let rename (v : var) =
    if not (shared v) then v
    else match Hashtbl.find_opt hidden v.vid with
      | Some h -> h
      | None ->
        let rec pick k = let n = v.vname ^ (if k = 0 then "_value" else "_value" ^ string_of_int k) in
          if Hashtbl.mem taken (Names.cpp n) then pick (k + 1) else n in
        let h = new_var (pick 0) v.vty in
        Hashtbl.replace taken h.cname_ ();
        Hashtbl.replace hidden v.vid h;
        h in
  let set (v : var) loc = mk_stmt (Assign (v, mk (Local (rename v)) v.vty loc)) loc in
  let sets vs loc = List.filter_map (fun (v : var) -> if shared v then Some (set v loc) else None) vs in
  let rec block b = List.concat_map stmt b
  and stmt (s : stmt) =
    let re d = { s with s = d } in
    match s.s with
    | If (c, a, b) -> [ re (If (c, block a, block b)) ]
    | While (c, b) -> [ re (While (c, block b)) ]
    | ForRange (v, a, b, k, body) -> [ re (ForRange (rename v, a, b, k, sets [ v ] s.sloc @ block body)) ]
    | ForList (v, x, body) -> [ re (ForList (rename v, x, sets [ v ] s.sloc @ block body)) ]
    | ForIter (v, x, body) -> [ re (ForIter (rename v, x, sets [ v ] s.sloc @ block body)) ]
    | With (m, Some v, en, ex, body) -> [ re (With (m, Some (rename v), en, ex, sets [ v ] s.sloc @ block body)) ]
    | With (m, None, en, ex, body) -> [ re (With (m, None, en, ex, block body)) ]
    | Unpack (vs, x) when List.exists shared vs -> re (Unpack (List.map rename vs, x)) :: sets vs s.sloc
    | Try (b, hs, o, f) ->
      let hs = List.map (fun h ->
          match h.hvar with
          | Some v when shared v ->
            (* a bare raise re-raises what the hidden local holds *)
            let rec reraise b = List.map (fun (s : stmt) ->
                match s.s with
                | Raise (x, Some w) when w.vid = v.vid -> { s with s = Raise (x, Some (rename v)) }
                | If (c, a, b') -> { s with s = If (c, reraise a, reraise b') }
                | While (c, b') -> { s with s = While (c, reraise b') }
                | ForRange (w, a, b', k, body) -> { s with s = ForRange (w, a, b', k, reraise body) }
                | ForList (w, x, body) -> { s with s = ForList (w, x, reraise body) }
                | ForIter (w, x, body) -> { s with s = ForIter (w, x, reraise body) }
                | With (m, w, en, ex, body) -> { s with s = With (m, w, en, ex, reraise body) }
                | Try (b', hs', o', f') ->
                  { s with s = Try (reraise b', List.map (fun h' -> { h' with hbody = reraise h'.hbody }) hs', reraise o', reraise f') }
                | _ -> s) b in
            { h with hvar = Some (rename v); hbody = sets [ v ] h.hloc @ reraise (block h.hbody) }
          | _ -> { h with hbody = block h.hbody }) hs in
      [ re (Try (block b, hs, block o, block f)) ]
    | Yield (x, Some v) when v.vglobal <> None && shared v -> re (Yield (x, Some (rename v))) :: sets [ v ] s.sloc
    | YieldFrom (x, Some v) when v.vglobal <> None && shared v -> re (YieldFrom (x, Some (rename v))) :: sets [ v ] s.sloc
    | Await (x, Some v) when v.vglobal <> None && shared v -> re (Await (x, Some (rename v))) :: sets [ v ] s.sloc
    | _ -> [ s ]
  in
  (* (collect_vars has the function's own variables alone) *)
  if !Syntax.Threads.on || List.exists shared (Cpp_shape.collect_vars [] body) then block body else body

(* Whether every construction of [c] sets its args through its __init__: a super().__init__(...)
   among the __init__'s top-level statements (before any return), reaching BaseException's or a
   base __init__ that sets them in turn. Then BaseException.__new__'s args are overwritten, and
   are not made. *)
let rec init_sets_args (c : cls) =
  match find_method c "__init__" with
  | None -> false
  | Some m ->
    let rec top = function
      | [] -> false
      | (st : A.stmt) :: rest -> (
        match (W.super_init st, st.s) with
        | Some _, _ -> true
        | None, A.Return _ -> false
        | None, _ -> top rest) in
    top m.mast.body
    && (match m.mcls.base with
        | Some b when b.cbuiltin -> true
        | Some b -> (match find_method b "__init__" with None -> true | Some _ -> init_sets_args b)
        | None -> false)

(* An exception class of dynamic code whose __init__ takes *args, and may leave args to BaseException.__new__: the __init__ gives them itself first *)
let gives_own_args (m : meth) =
  m.mname = "__init__" && m.mast.fargs.vararg <> None && Hashtbl.mem Types.dynamic_mods m.mcls.cmod && subclass m.mcls Exceptions.base_exc
let init_body (m : meth) =
  if not (gives_own_args m) || init_sets_args m.mcls then m.mast.body
  else
    let loc = (match m.mast.body with s :: _ -> s.sloc | [] -> A.no_loc) in
    let e k desc = A.mk desc { loc with A.col = loc.col + k } in
    let self, firsts = match m.mast.fargs.posonlyargs @ m.mast.fargs.args with (self : A.arg) :: rest -> (self.name, rest) | [] -> ("self", []) in
    let args = List.mapi (fun i (a : A.arg) -> e (i + 1) (a_name a.name loc).A.desc) firsts
               @ [ e 0 (A.Starred (a_name (Option.get m.mast.fargs.vararg).name loc)) ] in
    { A.s = A.Assign ([ e 0 (A.Attribute (a_name self loc, "args")) ], e 0 (A.Tuple args)); sloc = loc } :: m.mast.body

(* A value kept in an exception's args (a tuple[Any, ...]): boxed, so of a type an Any holds *)
let exception_arg (x : expr) =
  shown_in_args x;
  match unboxable x.ty with
  | Some why -> error x.loc "an exception's args hold Any values: a %s cannot be one yet (%s)" (ty_name x.ty) why
  | None -> to_any x.loc x

let declare_var fs (loc : A.loc) name ty =
  match fs.comp_state with
  | Some cs ->
    (* a comprehension's variable: its own scope, as in Python 3 *)
    let v = new_var name ty in
    v.cname_ <- Hidden.scoped_cpp name cs.cs_loc;
    fs.scoped <- (name, v) :: fs.scoped;
    v
  | None ->
  match lookup_local fs name with
  | Some v ->
    if not (equal_ty v.vty ty) then error loc "%s already has the type %s" name (ty_name v.vty) else begin
      (* a binding here (an annotated assignment, a for target, an unpacking) ends a narrowing, as
         assign_var does: the variable may hold another member of its union now *)
      fs.narrowed <- List.filter (fun (id, _) -> id <> v.vid) fs.narrowed;
      v
    end
  | None ->
    let v = new_var name ty in
    Hashtbl.replace fs.vars name v;
    if Hashtbl.mem fs.cells name then box fs loc v;
    v

(* Whether an assignment gives the local [v] of dynamic code, a T without a hint, a `T | None` or None *)
let later_none (v : var) (value : expr) =
  (Hashtbl.mem marked_mods !cur_mod || mixed_now ()) && not (hinted_var v) && v.vglobal = None && not (takes_none v.vty)
  && not (Implicit.mentions_placeholder v.vty) && not (maybe_none value)   (* (a `T | Any` is a T wherever one is wanted) *)
  && (value.ty = TNone || (match but_none value.ty with Some t -> assignable ~target:v.vty t | None -> false))

let rec assign_var fs (loc : A.loc) name (value : expr) : var * expr =
  match lookup_local fs name with
  | _ when fs.comp_state <> None && List.mem name !comp_pairs && not (List.mem_assoc name fs.scoped) ->
    (* a comprehension's own variable: not the function's of that name *)
    let value = unwiden value in
    (declare_var fs loc name value.ty, value)
  | Some v ->
    let given = value.ty in
    if later_none v value then Later_none.add v;
    let value = into ?hint:(var_hint v v.vty) (hinted_var v) (fun () -> expect_ty loc ~target:v.vty value) in
    (* an assignment ends a narrowing (`is not None`) unless the value is narrow too (its type
       before it becomes the union's member) *)
    if not (equal_ty given (match List.assoc_opt v.vid fs.narrowed with Some t -> t | None -> v.vty)) then
      fs.narrowed <- List.filter (fun (id, _) -> id <> v.vid) fs.narrowed;
    fs.narrowed <- drop_var v.vid fs.narrowed |> List.append (List.filter (fun (id, _) -> id = v.vid) fs.narrowed);
    (* `node = Node(1)` of a Node | None: a Node until the next assignment, as in mypy *)
    note_assigned fs v given;
    (v, value)
  | None ->
    let value = unwiden value in   (* x = i32(3): x is an i32, as mypy infers *)
    if value.ty = TNone then error loc "the type of %s is unknown: annotate it (x: T | None = None)" name;
    if Later_none.is loc name && not (takes_none value.ty) then begin
      ignore (declare_var fs loc name (or_none value.ty));
      assign_var fs loc name value
    end
    else
    let v = new_var name value.ty in
    Later_none.declared v loc;
    if iterable_only value then Hashtbl.replace iterable_vars v.vid ();
    Hashtbl.replace fs.vars name v;
    (* (buf = self.buf, the only thing buf is: its list is the one whose type the field's hint gives) *)
    if mixed_now () && (match value.ty with TList _ -> true | _ -> false) && hinted_value value
       && W.binding_sites fs.body_ast name = 1 && not (Hashtbl.mem fs.cells name) then note_var v;
    if Hashtbl.mem fs.cells name then box fs loc v;
    (v, value)

(* A statement, then the set of the flag of the local it assigns that a closure reads before
   it is assigned (forward_ref) *)
let check_stmt_flagged fs (s : A.stmt) =
  (* (a compound statement's parts may start with narrowings of its own, and names it binds) *)
  let see () = Option.iter (fun seen -> fs.seen <- Some (fs.narrowed :: seen)) fs.seen in
  see ();
  let out = check_stmt fs s in
  see ();
  let bound = match s.s with
    | A.Assign ([ { desc = A.Name (n, _); _ } ], _) | A.AnnAssign ({ desc = A.Name (n, _); _ }, _, Some _, _) -> Some n
    | A.FunctionDef f -> Some f.fname
    | _ -> None in
  match bound with
  | None -> out
  | Some n -> (
    match Hashtbl.find_opt fs.vars n with
    | Some { vforward = Some fname; _ } when fname <> "" -> (
      match Hashtbl.find_opt fs.vars fname with
      | Some flag -> out @ [ mk_stmt (Assign (flag, mk (Bool true) TBool s.sloc)) s.sloc ]
      | None -> out)
    | _ -> out)

(* What `isinstance(x, str)` (a str, a bytes or a bytearray, or a tuple of them) is of a local of one
   of those types or a number, in a body checked for a combination of constrained type parameters: mypy checks
   only the branch that the combination runs, and so does this. *)
let rec static_test fs (test : A.expr) : bool option =
  match test.desc with
  | A.UnaryOp (A.Not, t) -> Option.map not (static_test fs t)
  | A.Call ({ desc = A.Name ("isinstance", _); _ }, [ { desc = A.Name (n, _); _ }; t ], []) when !in_combination && builtin_name fs "isinstance" -> (
    let named (t : A.expr) = match t.desc with
      | A.Name ((("str" | "bytes" | "bytearray") as b), _) when builtin_name fs b -> Some (match b with "str" -> TStr | "bytes" -> TBytes | _ -> TByteArray)
      | _ -> None in
    let types = List.map named (match t.desc with A.Tuple ts -> ts | _ -> [ t ]) in
    match lookup_local fs n with
    | Some { vty = (TStr | TBytes | TByteArray | TInt | TFloat | TBool) as ty; _ } when types <> [] && List.for_all Option.is_some types -> Some (List.exists (function Some t -> equal_ty t ty | None -> false) types)
    | _ -> None)
  | _ -> None

let rec check_block_ fs (body : A.stmt list) =
  match body with
  | [] -> []
  (* `if isinstance(x, str): return ...` in the body for T = str: what follows never runs *)
  | ({ s = A.If (test, b, _); _ } as s) :: _ :: _ when static_test fs test = Some true && exits ~is_exit:(is_sys_exit fs) b -> check_stmt_flagged fs s
  (* `del a[0], b[1:]` (or with parentheses): each in turn *)
  | ({ s = A.Delete ((_ :: _ :: _ | [ { desc = A.Tuple _; _ } ]) as ts); _ } as s) :: rest ->
    let rec flat (t : A.expr) = match t.desc with A.Tuple ts | A.List ts -> List.concat_map flat ts | _ -> [ t ] in
    check_block_ fs (List.map (fun t -> { s with s = A.Delete [ t ] }) (List.concat_map flat ts) @ rest)
  | s :: rest -> let first = check_stmt_flagged fs s in first @ check_block_ fs rest

let check_block fs (body : A.stmt list) = Crossing.ask fs (Block body) Crossing.stmts (fun () -> check_block_ fs body)

(* The attributes of locals that evaluating [e] reads whatever its values are: (d, n) of d.n *)
let rec surely_read (e : A.expr) : (string * string) list =
  let all = List.concat_map surely_read in
  match e.desc with
  | A.Attribute ({ desc = A.Name (d, _); _ }, n) -> [ (d, n) ]
  | A.BoolOp (_, x :: _) | A.IfExp (x, _, _) -> surely_read x
  | A.Compare (a, _, b :: _) -> all [ a; b ]
  | A.BinOp (a, _, b) | A.Subscript (a, b) -> all [ a; b ]
  | A.Attribute (a, _) | A.UnaryOp (_, a) -> surely_read a
  | A.Call (f, args, kws) -> all ((f :: args) @ List.map (fun (k : A.keyword) -> k.value) kws)
  | A.Tuple xs | A.List xs -> all xs
  | _ -> []

let may_be_ours attr =
  let made = [ "_as_dict"; "_shown"; "_whole"; "_several"; "_findall_texts"; "_findall_groups"; "_split_texts"; "_taken" ] in
  W.is_private attr && not (Stdmods.in_std_module ()) && Hashtbl.mem (Lazy.force Decl.ours_somewhere) attr && not (List.mem attr made)

(* The same of an object of class [c], the name a text of the program (getattr's, a format field's) *)
let seen_of c attr =
  let attr = if Stdmods.in_std_module () then attr else Syntax.Own_member.own attr in
  if may_be_ours attr && has_ours c attr then Syntax.Own_member.seek attr else attr

(* range(stop), range(start, stop), range(start, stop, step): ints, the step a constant (a
   constant expression folded). *)
let int_arg fs (a : A.expr) message =
  let x = settle (Raises "'NoneType' object cannot be interpreted as an integer") (check_expr fs a) in
  (* (its __index__; a TypeError where it has none) *)
  let x = if dyn_any [ x ] then dyn_to a.loc ~target:TInt (dyn "builtin:index_of" TAny a.loc [ x ]) else x in
  if x.ty <> TInt then error a.loc "%s" message;
  x

(* return, of what the function gives (a generator's return type, an async def's result) *)
let hinted_ret fs = ret_written !cur_mod fs.body_ast
  || (* (a method without a hint whose result's type is that of an ordinary module's class above: the compiler's own, as a bridge
        (Decl.make_bridge) or what makes an object of a class below int (stdlib/_dyn_values.py)) *)
  (mixed_mod () && fs.outer = None && match fctx.meth with
   | Some m when Decl.trampoline_of_name m.mname -> true
   | Some { mast = { returns = Some r; _ }; _ } when written_ann r -> true   (* (Dynamic's Generator[Any, Any, Any]) *)
   | Some ({ mast = { returns = None; _ }; _ } as m) ->
     let rec above (c : cls) = match c.base with
       | Some b -> (match List.find_opt (fun (x : meth) -> x.mname = m.mname) b.methods with
           | Some x -> not (Hashtbl.mem mixed_mods b.cmod) && equal_ty x.msig.ret fs.ret
           | None -> above b)
       | None -> false in
     above m.mcls
   | _ -> false)
let ret_hint fs = ret_hint_of !cur_mod fs.body_ast

(* A value whose evaluation runs no code (a constant, a name): it may be evaluated after the
   object it is stored into *)
let rec a_runs_nothing (v : A.expr) =
  match v.desc with
  | A.Constant _ | A.Name _ -> true
  | A.UnaryOp (_, x) -> a_runs_nothing x
  | _ -> false

(* what typed code gives to an Any of dynamic code (a parameter, an object's field): boxed as that code boxes it *)
let given_to_dynamic fs (a : A.expr) =
  let x = match a.desc with
    | A.Lambda (ps, _) -> check_expr fs ~expected:(TFunc (List.map (fun _ -> TAny) ps.args, TAny)) a
    (* a list of tuples ([(1, "a"), (2, "b")]): each boxed as a tuple passed alone is *)
    | A.List ((_ :: _) as elts) when List.for_all (fun (e : A.expr) -> match e.desc with A.Tuple _ -> true | _ -> false) elts ->
      mk (ListLit (List.map (fun (e : A.expr) -> let y = check_expr fs e in for_dynamic (fun () -> to_any e.loc y)) elts)) (TList TAny) a.loc
    | A.List _ | A.Dict _ -> check_expr fs ~expected:TAny a
    | _ -> as_bound (check_expr fs a) in
  for_dynamic (fun () -> to_any a.loc x)
