(* SPDX-License-Identifier: MIT *)
(* Checking calls of functions whose types are inferred (Implicit, Infer): each call an instance of the function, and
   the containers that begin empty, whose type comes from what is put in them. *)

open Hir
open Context
open Types
open Decl
open Check_base
open Check_tools
open Check_bodies
module A = H1.Tree
module W = H1.Walk
module Lower = H1.Lower

(* How many types [t] holds one inside another *)
let rec type_depth (t : ty) =
  let d = ref 0 in
  ignore (Types.map_ty (fun u -> d := max !d (1 + type_depth u); u) t);
  !d

(* Whether an instance of [fkey] for [tys] ([key] both), about to be checked, is one of a chain with no end:
   the function is being checked ten times already, each inside the one before for a deeper type
   (def f(x): f([x])), or a larger one: a tuple of one item more (def f(x, acc=()): f(x, acc + (1,))); or thirty times for
   the same types but for the numbers of those not known yet (def f(d): f({}): each {} is another). *)
let endless ~key fkey (tys : ty list) =
  let rec size (t : ty) =
    let n = ref 1 in
    ignore (Types.map_ty (fun u -> n := !n + size u; u) t);
    !n in
  let deepest tys = List.fold_left (fun d t -> max d (type_depth t)) 0 tys and largest tys = List.fold_left (fun n t -> n + size t) 0 tys in
  let rec chain measure n d = function
    | [] -> false
    | i :: rest when i.Implicit.fkey <> fkey -> chain measure n d rest
    | i :: rest -> let e = measure (List.map snd i.Implicit.args) in
      (* (an instance for types of the same measure, f(x, 1.5) before f([x], 1), neither counts nor ends it) *)
      if e = d then chain measure n d rest else e < d && (n = 1 || chain measure (n - 1) e rest) in
  let again () =
    let own = Implicit.unnumbered key in
    let rec same n = function
      | [] -> false
      | i :: rest when i.Implicit.fkey = fkey && String.equal (Lazy.force i.Implicit.shape) own -> n = 1 || same (n - 1) rest
      | _ :: rest -> same n rest in
    same 30 !Implicit.stack in
  chain deepest 10 (deepest tys) !Implicit.stack || chain largest 10 (largest tys) !Implicit.stack
  || (List.exists Implicit.mentions_placeholder tys && again () && (if !Implicit.local then raise Implicit.Endless else true))

(* The type of a value that goes to an Any, before it is boxed *)
let bound_ty (x : expr) = match x.e with Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> y.ty | _ -> x.ty

(* What is put into the container that is an attribute of an object, one its class does not declare (Late_fields) *)
let note_late_items (b : expr) items =
  match b.e with
  | Call (Builtin { bk = Dyn spec; _ }, [ o ], _) when mixed_now () && String.starts_with ~prefix:"getattr:" spec -> (
    let f = String.sub spec 8 (String.length spec - 8) in
    match bound_ty o with
    | TClass c when Hashtbl.mem mixed_mods c.cmod && find_field c f = None -> Late_fields.note_items (generic_of c) f items
    | _ -> ())
  | _ -> ()

let implicit_func (f : func) =
  !Implicit.active && f.extern = None
  && (Implicit.is_placeholder f.fsig.ret || List.exists Implicit.open_param f.fsig.params)

(* A class whose fields its implicit __init__'s instance declares: its written methods are checked
   once it is made. *)
let made_implicitly (c : cls) = match find_method c "__init__" with Some m -> implicit_meth m | None -> false

let module_menv fs m = match Hashtbl.find_opt pctx.module_globals m with Some g -> { globals = g } | None -> fs.menv

(* A type of the inference's records read back; one that names a class [menv]'s module does not
   import is an error at [at], the place that needs the type *)
let parse_ty ~at menv text =
  let read menv = ann_ty menv (Syntax.Ast_walk.expr_of_text ~made:true text) in
  try
    try read menv
    with Syntax.Diag.Error (l, _) when l.line = 1 && types_looked_for () ->
      (* (typing's names that inference writes, which dynamic code need not import) *)
      let globals = Hashtbl.copy menv.globals in
      List.iter (fun n -> if not (Hashtbl.mem globals n) then Hashtbl.replace globals n (GTyping n)) [ "Any"; "Callable"; "Iterator"; "Generator"; "Literal" ];
      read { globals }
  with Syntax.Diag.Error (l, _) when l.line = 1 ->
    error at "the type here is %s, and this module does not import a class it names: import it, or write the type as a hint (`ms: list[re.Match[str]] = []` with `import re`)" text

(* Whether a function's body has a `return x` or ends in a raise (what follows no path gives nothing) *)
let calls_itself name (body : A.stmt list) =
  let rec expr (e : A.expr) = (match e.desc with
      | A.Call ({ desc = A.Name (n, _) | A.Attribute (_, n); _ }, _, _) -> n = name
      | _ -> false) || List.exists expr (W.children e) in
  let rec stmt (s : A.stmt) = List.exists expr (W.own_exprs s) || List.exists (List.exists stmt) (W.blocks s) in
  List.exists stmt body

(* [None] * n, [None, None], [None for _ in range(n)]: a list of T | None, whose T the first store of another value says *)
let rec nones (v : A.expr) = match v.desc with
  | A.List (_ :: _ as xs) -> List.for_all (fun (x : A.expr) -> x.desc = A.Constant A.None_) xs
  | A.BinOp (a, A.Mult, b) -> nones a || nones b
  | A.Comp (`List, [ { desc = A.Constant A.None_; _ } ], _) -> true
  | _ -> false

let empty_container (v : A.expr) = match v.desc with
  | A.List [] | A.Dict ([], []) | A.Call ({ desc = A.Name (("list" | "dict" | "set"), _); _ }, [], []) -> true
  | _ -> nones v

let rec part_of menv loc key kind =
  let k = key ^ "#" ^ kind in
  match recorded_part menv loc k with
  | Some t -> t
  | None ->
    Implicit.wait k;
    if String.starts_with ~prefix:"param@" key then Implicit.partial_var k kind else Implicit.fresh_var "p" (Implicit.PPartial (k, kind))

(* ... what its record [k] says *)
and recorded_part menv loc k : ty option =
  let sub = part_of menv loc k in
  let optional t = union_ty loc [ (loc, t); (loc, TNone) ] in
  Option.map (function
      | "@list" -> TList (sub "elt")
      | "@set" -> TSet (sub "elt")
      | "@dict" -> TDict (sub "key", sub "value")
      | "@list?" -> optional (TList (sub "elt"))
      | "@set?" -> optional (TSet (sub "elt"))
      | "@dict?" -> optional (TDict (sub "key", sub "value"))
      | text when String.starts_with ~prefix:"@fn" text ->
        let i = String.index text ':' in
        let f = TVar ("?fn:" ^ Implicit.group (String.sub text (i + 1) (String.length text - i - 1))) in
        if text.[i - 1] = '?' then or_none f else f
      | text -> parse_ty ~at:loc menv text) (Implicit.find_partial k)

(* The part [kind] of the partial type whose record is [key]. One that is known to be a list, a set or a dict and no more
   (`d[k] = []`) has records of its own parts (Implicit.container_of) *)
let partial_part fs loc key kind = part_of fs.menv loc key kind

(* `name = []`, `{}`, `set()` or `None` without a hint: a partial type, settled by its first use
   (mypy's partial types). [key] names its record, [stmt] the statement a hint would go on. *)
let partial_value ?(none_first = false) fs (value : A.expr) ~key ~(stmt : A.loc) ~target : expr option =
  let empty = value.desc = A.Constant A.None_ || empty_container value in
  if not (!Implicit.active && empty) then None
  else begin
    (* each part (an element, a key, a value, what replaces None) settled on its own *)
    let part = partial_part fs value.loc key in
    let t = match value.desc with
      | A.Constant A.None_ -> part "none"
      | _ when nones value -> TList (part "none")
      | A.List [] | A.Call ({ desc = A.Name ("list", _); _ }, _, _) -> TList (part "elt")
      | A.Dict _ | A.Call ({ desc = A.Name ("dict", _); _ }, _, _) -> TDict (part "key", part "value")
      | _ -> TSet (part "elt") in
    let whole = if none_first then or_none t else t in
    if not (Implicit.waits_in t) && target <> "" then
      Implicit.hints := (!cur_mod, stmt, target, whole, (match Implicit.current () with Some i -> i.key | None -> "")) :: !Implicit.hints;
    if none_first then Some (mk None_ whole value.loc)
    else if not (Implicit.waits_in t) then begin
      Some { (expect_ty value.loc ~target:t (check_expr fs ~expected:t value)) with ty = t }
    end else
      match value.desc with
      | A.Constant A.None_ -> Some (mk None_ t value.loc)
      | _ -> Some (mk (ListLit []) t value.loc)
  end

(* The argument types of a call of an implicit template: a written parameter's type (the
   argument checked against it), the argument's own type, or a default's where it is left out. *)
let implicit_args ?(fkey = "") ?(body = []) fs loc name (params : param list) (args : A.expr list) (kws : A.keyword list) : ty list =
  (* *args and **kwargs: a tuple and a dict of the type a hint gives their items, which are checked here *)
  let is k p = p.pkind = k in
  let firsts = List.length (List.filter (fun p -> not (is VarArgs p || is KwArgs p || is KwOnly p)) params) in
  List.iter (fun p ->
      if (is VarArgs p || is KwArgs p) && Implicit.open_param p
         && (fkey = "" || List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) (List.filteri (fun i _ -> i < firsts) args) || List.exists (fun (k : A.keyword) -> k.arg = None) kws) then begin
        into ?who:(param p.pvar) false suspect;
        error loc "the types of the arguments in %s of %s are not inferred: add a hint to it" p.pname name
      end) params;
  let positional = List.filter (fun p -> not (is VarArgs p || is KwArgs p || is KwOnly p)) params in
  let n = List.length positional in
  let vararg = List.find_opt (is VarArgs) params and kwarg = List.find_opt (is KwArgs) params in
  (* (one without a hint: what each argument of its calls is, one type for all of them) *)
  let gathered = Hashtbl.create 2 in
  let item p (a : A.expr) = match p.pty with
    | _ when Implicit.open_param p -> Hashtbl.add gathered p.pname (unwiden (check_expr fs a)).ty
    | TTupleOf t | TDict (_, t) -> ignore (expect_ty a.loc ~target:t (check_expr fs ~expected:t a))
    | _ -> () in
  let spread_items p (xs : A.expr) =
    match (as_bound (check_expr fs xs)).ty with
    | TList t | TTupleOf t -> Hashtbl.add gathered p.pname t
    | TTuple ts -> List.iter (Hashtbl.add gathered p.pname) ts
    | t -> error xs.loc "*%s: only a list or a tuple can be spread into arguments" (ty_name t) in
  (match vararg with
   | Some p -> List.iteri (fun i (a : A.expr) -> if i >= n then match a.desc with
       (* (f( *xs): the items of a list or a tuple) *)
       | A.Starred xs when Implicit.open_param p -> spread_items p xs
       | A.Starred _ -> ()
       | _ -> item p a) args
   | None -> if List.length args > n then error loc "%s takes %d argument(s), not %d" name n (List.length args));
  List.iteri (fun i (a : A.expr) -> match a.desc with
      | A.Starred _ when i >= n && vararg <> None && not (List.exists (fun (k : A.keyword) -> List.exists (fun p -> Some p.pname = k.arg) positional) kws) -> ()
      | A.Starred _ -> error a.loc "a * argument in a call of %s, whose types are inferred, is not supported: add hints to %s" name name
      | _ -> ()) args;
  List.iter (fun (k : A.keyword) -> match k.arg with
      | Some kn when not (List.exists (fun p -> p.pname = kn && not (is VarArgs p || is KwArgs p)) params) ->
        (match kwarg with Some p -> item p k.value | None -> error k.kloc "unexpected keyword argument %s" kn)
      | _ -> ()) kws;
  let gathers i p =
    let k = "rest@" ^ fkey ^ "#" ^ string_of_int i ^ ":" ^ p.pname in
    let recorded = Option.map (parse_ty ~at:loc fs.menv) (Implicit.find_partial k) in
    let met = List.filter (fun t -> not (Implicit.mentions_placeholder t)) (List.rev (Hashtbl.find_all gathered p.pname)) in
    let join a t = match Implicit.join a t with
      | Some j -> j
      | None -> into ?who:(param p.pvar) false suspect;
        error loc "cannot infer one type for the arguments in %s of %s: %s and %s; add a hint" p.pname name (ty_name a) (ty_name t) in
    let all = match recorded, met with
      | Some r, ts -> Some (List.fold_left join r ts)
      | None, t :: ts -> Some (List.fold_left join t ts)
      | None, [] -> None in
    (match all with
     | Some j when (match recorded with Some r -> not (equal_ty r j) | None -> true) ->
       Implicit.set_partial k (ty_name j);
       if runs_on () then (Implicit.settled_some := true; raise Implicit.Settled);
       Implicit.settled_fields k j;
       Implicit.changed k
     | _ -> ());
    let t = match recorded with Some r -> r | None -> Implicit.wait k; Implicit.partial_var k "none" in
    match p.pty with TDict (key, _) -> TDict (key, t) | _ -> TTupleOf t in
  List.mapi (fun i p ->
      if is VarArgs p || is KwArgs p then (if Implicit.open_param p then gathers i p else p.pty) else
      let given = match if i < n then List.nth_opt args i else None with
        | Some a -> Some a
        | None -> Option.map (fun (k : A.keyword) -> k.value) (List.find_opt (fun (k : A.keyword) -> k.arg = Some p.pname) kws) in
      match given with
      | Some a when Implicit.is_placeholder p.pty && fkey <> "" && empty_container a && not (nones a)
                    && (match a.desc with A.Call ({ desc = A.Name (n, _); _ }, _, _) -> builtin_name fs n | _ -> true) -> (
        (* an empty container: its type from another call of the function *)
        let k = "arg@" ^ fkey ^ "#" ^ string_of_int i in
        match Implicit.find_partial k with
        | Some text -> let t = parse_ty ~at:a.loc fs.menv text in ignore (check_expr fs ~expected:t a); t
        | None ->
          let other = List.find_map (fun (inst : Implicit.inst) ->
              if inst.done_ then
                match List.nth_opt inst.args i with
                | Some (_, (TList _ | TDict _ | TSet _ as t)) when !Implicit.local || not (runs_on () && Implicit.mentions_placeholder t) -> Some t
                | _ -> None
              else None) (Option.value (Hashtbl.find_opt Implicit.done_of fkey) ~default:[]) in
          match other with
          (* (a type that names one not known yet: its number is of this run alone, so what follows is that of starting over) *)
          | Some t when !Implicit.local && Implicit.mentions_placeholder t -> raise Implicit.Endless
          | Some t -> Implicit.set_partial k (ty_name t); ignore (check_expr fs ~expected:t a); t
          (* (one that calls itself: what its body puts into it, as with a name's `xs = []`; no name here for a hint) *)
          | None when calls_itself name body ->
            (match partial_value fs a ~key:k ~stmt:a.loc ~target:"" with
             | Some x -> x.ty
             | None -> error a.loc "cannot infer the type of the empty container passed to %s" name)
          | None ->
            Hashtbl.replace Implicit.wanted (fkey, i) k;
            Implicit.wait k;
            error a.loc "an empty container passed to %s: its type comes from another call of %s with a value" name name)
      | _ when Implicit.is_placeholder p.pty && fkey <> "" && (match p.pdefault with Some d -> (unwiden d).ty = TNone | None -> false) -> (
        (* a parameter whose default is None: T | None, T from the calls that pass a value (a
           partial type, as `x = None` is) *)
        let k = "param@" ^ fkey ^ "#" ^ string_of_int i ^ ":" ^ p.pname in
        let given_ty = Option.map (fun a -> (unwiden (check_expr fs a)).ty) given in
        let recorded = recorded_part fs.menv loc k in
        (match given_ty with
         (* (a function whose types are inferred: what its record names, or one of a group with it) *)
         | Some t when Implicit.function_key t <> None && not (runs_on ()) -> (
             match Option.map but_none recorded with
             | Some (Some r) -> ignore (expect_ty loc ~target:r (mk None_ t loc))
             | Some None -> ()
             | None -> Implicit.set_partial k ("@fn?:" ^ Option.get (Implicit.function_key t)); raise Implicit.Restart)
         (* (the body makes one of them empty where it is None: the first given says what it holds) *)
         | Some t when t <> TNone && (match recorded with Some r -> Implicit.waits_in r && not (Implicit.mentions_placeholder t) | None -> false) ->
           ignore (expect_ty loc ~target:(Option.get recorded) (mk None_ t loc))
         | Some t when t <> TNone && not (Implicit.mentions_placeholder t) -> (
           let j = match recorded with Some r -> Implicit.join r t | None -> Implicit.join TNone t in
           match j with
           | Some j when (match recorded with Some r -> not (equal_ty r j) | None -> true) ->
             Implicit.set_partial k (ty_name j);
             (* (with a dynamic module the run goes on, to settle others too) *)
             if runs_on () then (Implicit.settled_some := true; raise Implicit.Settled);
             Implicit.settled_fields k j;
             Implicit.changed k
           | Some _ -> ()
           | None -> error loc "cannot infer one type for parameter %s of %s: %s and %s; add a hint" p.pname name
                       (ty_name (Option.value recorded ~default:TNone)) (ty_name t))
         | _ -> ());
        match recorded with
        | Some r -> r
        | None -> Implicit.wait k; Implicit.partial_var k "none")
      | Some a when Implicit.is_placeholder p.pty -> (unwiden (check_expr fs a)).ty
      | Some a when is_dynamic_any p && not (dynamic_now ()) -> ignore (given_to_dynamic fs a); TAny
      | Some a -> into ?who:(param p.pvar) ?hint:(var_hint p.pvar p.pty) (hinted_var p.pvar) (fun () -> ignore (expect_ty a.loc ~target:p.pty (check_expr fs ~expected:p.pty a))); p.pty
      | None -> (
        match p.pdefault with
        (* (computed where the def runs: the type of the variable that holds it, Def_defaults) *)
        | Some { e = Local { vglobal = Some m; vname; _ }; _ } when Implicit.is_placeholder p.pty && Def_defaults.is_hidden vname -> (
          let globals = Hashtbl.find_opt pctx.module_globals m in
          (* (while the module's statements are checked, their variables are its scope's) *)
          let var = match !top_scope, globals with
            | Some t, Some g when t.menv.globals == g && Hashtbl.mem t.vars vname -> Hashtbl.find_opt t.vars vname
            | _ -> (match Option.bind globals (fun g -> Hashtbl.find_opt g vname) with Some (GVar v) -> Some v | _ -> None) in
          match var with
          | Some v when not (Implicit.is_placeholder v.vty) -> v.vty
          | _ -> error loc "the type of the default value of %s of %s is not known yet here" p.pname name)
        | Some d -> if Implicit.is_placeholder p.pty then (unwiden d).ty else p.pty
        | None -> error loc "%s() is missing an argument for %s" name p.pname)) params

let no_end : 'a. A.loc -> string -> 'a = fun loc name ->
  error loc "this call, on a cycle of calls, passes %s an ever larger type: each type is a function of its own when compiled, and there is no end of them" name

(* The instance's body checked (template_instance). *)
let fresh_instance loc ~key ~fkey ~name ~menv ~mod_name ~(self_cls : cls option) ~in_init ~(body : A.stmt list) ~(params : param list) ~is_gen ?declared ?(no_vote = fun () -> None) (tys : ty list) : ty =
    if endless ~key fkey tys then no_end loc name;
    let i = { Implicit.key; serial = Implicit.serial (); shape = lazy (Implicit.unnumbered key); fkey; args = List.map2 (fun p t -> (p.pname, t)) params tys; call_line = loc.A.line; binding = (if runs_on () && declared = Some TAny then declared else None);
              ret = None; done_ = false; skipped = false; yields = None; partials = Hashtbl.create 2; before = !Implicit.left_out; left = false; given_up = false; callers = [] } in
    Implicit.note_caller i;
    Implicit.checks_one i.key;
    if List.exists Implicit.mentions_placeholder tys then Implicit.passing := i :: !Implicit.passing;
    Hashtbl.replace Implicit.instances key i;
    Implicit.order := i :: !Implicit.order;
    let empties = !Implicit.empties in
    let ps = List.map2 (fun p t -> { p with pty = t; pvar = new_var p.pname t; pdefault = None }) params tys in
    let retv = Implicit.fresh_var "r" (Implicit.PRet i) in
    let gen = if is_gen then Some (Implicit.fresh_var "y" (Implicit.PYield i)) else None in
    (* (a generator with a `return x`: a Generator[Y, None, R]) *)
    let rec gives (s : A.stmt) = match s.s with
      | A.Return (Some { desc = A.Constant A.None_; _ }) | A.FunctionDef _ | A.ClassDef _ -> false
      | A.Return (Some _) -> true
      | _ -> List.exists (List.exists gives) (W.blocks s) in
    let gives = is_gen && List.exists gives body in
    (* (... that may reach its end gives None there) *)
    let body = if gives && Bare_hints.falls (Lower.back_block body) then body @ [ Lower.of_stmt (Dynamic.returns_none (Lower.back_stmt (List.hd (List.rev body)))) ] else body in
    (* (what a `v = yield x` is given: None, or what the calls of send() give) *)
    let rec takes (s : A.stmt) = match s.s with
      | A.Assign (_, { desc = A.Yield _; _ }) | A.AnnAssign (_, _, Some { desc = A.Yield _; _ }, _) -> true
      | A.FunctionDef _ | A.ClassDef _ -> false
      | _ -> List.exists (List.exists takes) (W.blocks s) in
    let sent = if not is_gen then TNone else begin
        let k = "sent@" ^ key in
        match Implicit.find_partial k with
        | Some text -> parse_ty ~at:loc menv text
        (* (one that yields from a generator that is sent values is sent the same: check_suspend records it) *)
        | None when not (List.exists takes body) -> TNone
        | None -> Implicit.wait k; Implicit.partial_var k "none"
      end in
    let ret = match gen with
      | Some y -> if gives then TGen (y, sent, retv) else if sent <> TNone then TGen (y, sent, TNone) else TIter y
      | None -> retv in
    let saved_stack = !Implicit.stack and saved_cls = fctx.cls and saved_mod = !cur_mod in
    Implicit.stack := i :: saved_stack;
    let restore () = Implicit.stack := saved_stack; fctx.cls <- saved_cls; enter_mod saved_mod in
    (try
       enter_mod mod_name;
       if self_cls <> None then fctx.cls <- self_cls;
       (* (a method's binding is set by its caller, instantiate_method) *)
       with_binding (if self_cls = None then function_binding params else fctx.binding) @@ fun () ->
       let fs' = make_scope ~function_scope:true menv ~self_cls ~ret ~in_init ~gen_elt:gen ps body in
       (match self_cls with Some c when in_init -> init_shape c body | _ -> ());
       ignore (with_body_context menv [] (fun () -> share_targets (check_block fs' body)));
       if i.binding = None && not i.skipped then i.binding <- no_vote ()
     with ex ->
       (* (an error in the body is one of its module's file) *)
       let file = !Syntax.Diag.file in
       restore (); Hashtbl.remove Implicit.instances key;
       (match ex with Implicit.Again _ -> i.given_up <- true | _ -> ());
       (match ex with Syntax.Diag.Error _ -> Syntax.Diag.file := file | _ -> ());
       raise ex);
    restore ();
    Implicit.empties := empties;   (* (those of its body have hints there: none for what calls it) *)
    (* (one that failed in an attempt whose error was caught is checked again: its error, at its place, is told of there) *)
    let forget () = if runs_on () then Hashtbl.remove Implicit.instances key; loc in
    if Anys.lost ("result:" ^ key) then error (forget ()) "%s" Anys.cascade;
    let result = match gen with
      | Some _ -> (match i.yields with
          | Some y when gives || sent <> TNone -> TGen (y, sent, Option.value i.binding ~default:TNone)
          | Some y -> TIter y
          | None -> error (forget ()) "cannot infer what %s yields: add a hint, e.g. `-> Iterator[int]`" name)
      | None -> (match i.binding with Some t -> t | None -> TNone) in
    (* (it is checked again with the guess, and so is what read it. One that names a type which waits for a record has that one's
       number in this run, which only a run from the start gives again) *)
    let guessed t =
      Implicit.set_guess key (ty_name t);
      if Implicit.mentions_placeholder t then raise Implicit.Restart else Implicit.changed ~stack:(i :: !Implicit.stack) key in
    if i.skipped then begin
      match if gen <> None then Some result else i.binding with
      (* (`return []`, and one that waits, a part of which says more: `return [n] + f(n - 1)`) *)
      | Some t when gen = None && not (runs_on ()) && Implicit.mentions_placeholder t && Implicit.find_guess ~by:i key = None && Hashtbl.mem Implicit.parts key ->
        guessed (Hashtbl.find Implicit.parts key)
      | Some t when Implicit.find_guess ~by:i key <> Some (ty_name t) -> guessed t
      | Some _ -> error (forget ()) "cannot infer the result of %s: its recursive calls do not settle; add a hint" name
      | None when Implicit.find_guess ~by:i key = None && Hashtbl.mem Implicit.parts key -> guessed (Hashtbl.find Implicit.parts key)
      | None -> error (forget ()) "cannot infer the result of %s: every return waits on a recursive call; add a hint, e.g. `-> int`" name
    end;
    (match Implicit.find_guess ~by:i key with
     (* (a result that holds the last guess gains a level each run, without end: each run slower than the last) *)
     | Some text when text <> ty_name result && type_depth result > 32 ->
       error (forget ()) "cannot infer the result of %s: its recursive calls do not settle; add a hint" name
     | Some text when text <> ty_name result -> guessed result
     | _ -> ());
    i.ret <- Some result;
    i.done_ <- true;
    Implicit.note_done_of i;
    Implicit.finished i;
    (* an empty container waiting for this function's parameter type *)
    List.iteri (fun k t ->
        match (Hashtbl.find_opt Implicit.wanted (fkey, k), t) with
        | Some rk, (TList _ | TDict _ | TSet _) when not (Implicit.mem_partial rk) ->
          Implicit.set_partial rk (ty_name t); Implicit.changed ~use:false rk
        | _ -> ()) tys;
    result

let gives_value (body : A.stmt list) =
  let rec returns (s : A.stmt) = match s.s with
    | A.Return (Some { desc = A.Constant A.None_; _ }) -> false
    | A.Return (Some _) -> true
    | A.FunctionDef _ | A.ClassDef _ -> false
    | _ -> List.exists (List.exists returns) (W.blocks s) in
  List.exists returns body || (match List.rev body with { A.s = A.Raise _; _ } :: _ -> true | _ -> false)

(* -- instances reused across runs (Implicit, "instances reused across runs") ----------- *)

(* The checker's counters, which number what it makes (variables, placeholders, statements). *)
let reuse_counters () = [| !Implicit.next; pctx.var_count; pctx.generic_count; !next_id; !next_site |]

(* What an instance must leave as it found it to be recorded: the state an entry does not replay. *)
let reuse_mark () =
  ( (pctx.instances, mctx.closures, mctx.method_closures, mctx.lifted, !attr_checks, !match_narrowing, !Implicit.swallowed),
    [| List.length !Closed_world.checks; List.length !Type_args.classes; List.length !Type_args.showing; List.length !Type_args.printed;
       Bool.to_int !Type_args.compared; !Implicit.impure; !Implicit.unresolved; Hashtbl.length Implicit.fvalues; Hashtbl.length Implicit.wanted;
       Hashtbl.length nt_order_used; Hashtbl.length erased; Hashtbl.length overloads; Hashtbl.length protocol_tvars;
       Bool.to_int !program_reflects |] )

(* A type of an earlier run in this run's classes (each run declares them again); None where
   it names something not found again by name (a generic class's instance, a host class, a
   type parameter, a placeholder, a function value). *)
let reuse_ty (t : ty) : ty option =
  let exception No in
  let lookup md n = match Hashtbl.find_opt pctx.module_globals md with Some g -> Hashtbl.find_opt g n | None -> None in
  let rec go t =
    match t with
    | TClass c when c.cbuiltin && c.chost = None && c.origin = None -> t
    | TClass c when c.origin = None && c.tparams = [] && c.chost = None && c.cmod <> "" -> (
      match lookup c.cmod c.cname with
      | Some (GClass c') when c'.cname = c.cname && c'.cmod = c.cmod && c'.origin = None -> TClass c'
      | _ -> raise No)
    | TClass _ -> raise No
    | TEnum e -> (
      match lookup e.emod e.ename with
      | Some (GEnum e') when e'.ename = e.ename && e'.emod = e.emod -> TEnum e'
      | _ -> raise No)
    | TVar _ | TFunc _ -> raise No
    | TLiteral (b, ls) -> TLiteral (go b, ls)
    | TType b -> TType (go b)
    | t -> map_ty go t in
  try Some (go t) with No -> None

let same_mark ((a1, a2, a3, a4, a5, a6, a7), x) ((b1, b2, b3, b4, b5, b6, b7), y) =
  a1 == b1 && a2 == b2 && a3 == b3 && a4 == b4 && a5 == b5 && a6 == b6 && a7 == b7 && x = y

(* The instance [key] checked in this run, its body's reads and effects in [fr]: recorded for
   the next run, when it left nothing behind that the record would not replay. *)
let record_instance key (fr : Implicit.frame) ~mark ~order0 (r : ty) =
  if same_mark mark (reuse_mark ()) then begin
    let rec made acc l = if l == order0 then acc else match l with i :: rest -> made (i :: acc) rest | [] -> acc in
    let insts = made [] !Implicit.order in
    let fits t = reuse_ty t <> None in
    let ok = fits r
             && List.for_all (fun (i : Implicit.inst) ->
                 List.for_all (fun (_, t) -> fits t) i.args && (match i.ret with Some t -> fits t | None -> true)
                 && i.yields = None) insts
             && List.for_all (fun (_, (f : field)) -> fits f.fty) fr.ffields in
    if ok then
      Hashtbl.replace Implicit.entries key
        { Implicit.e_reads = Hashtbl.fold (fun k () acc -> k :: acc) fr.reads [];
          e_insts = List.map (fun (i : Implicit.inst) ->
              (i, match Hashtbl.find_opt Implicit.instances i.key with Some j -> j == i | None -> false)) insts;
          e_called = List.rev fr.fcalled; e_fields = List.rev fr.ffields; e_done = List.rev fr.fdone;
          e_counters = reuse_counters (); e_ret = r }
  end

let reuse_ty_exn t = match reuse_ty t with Some t -> t | None -> raise Not_found

let set_counters (a : int array) =
  Implicit.next := a.(0); pctx.var_count <- a.(1); pctx.generic_count <- a.(2); next_id := a.(3); next_site := a.(4)

(* The instance [key] as the run before checked it, replayed (Implicit.reusable says when it
   may be): its result. *)
let reuse_instance key : ty option =
  match Implicit.reusable key with
  | None -> None
  | Some e -> (
    let cls_now (c : cls) = match reuse_ty_exn (TClass c) with TClass c' -> c' | _ -> raise Not_found in
    match
      ( reuse_ty_exn e.e_ret,
        List.map (fun ((i : Implicit.inst), kept) ->
            ({ i with serial = Implicit.serial (); args = List.map (fun (n, t) -> (n, reuse_ty_exn t)) i.args; ret = Option.map reuse_ty_exn i.ret;
                      binding = Option.map reuse_ty_exn i.ret; yields = None; partials = Hashtbl.create 1; before = !Implicit.left_out; left = false; given_up = false; callers = [] }, kept)) e.e_insts,
        List.map (fun (c, (f : field)) -> (cls_now c, { f with fty = reuse_ty_exn f.fty; fopts = plain_fopts () })) e.e_fields,
        List.map cls_now e.e_done )
    with
    | exception Not_found -> None
    | r, insts, fields, done_ ->
      List.iter (fun ((i : Implicit.inst), kept) ->
          Implicit.order := i :: !Implicit.order;
          if i.done_ then Implicit.note_done_of i;
          if kept then Hashtbl.replace Implicit.instances i.key i) insts;
      List.iter (fun k -> Hashtbl.replace Implicit.called k ()) e.e_called;
      List.iter (fun ((c : cls), f) -> c.fields <- c.fields @ [ f ]; note_replayed (generic_of c).cmod f) fields;
      List.iter (fun (c : cls) -> c.fields_done <- true) done_;
      set_counters e.e_counters;
      (* the module the instance's check returned to *)
      enter_mod !cur_mod;
      Implicit.replayed key e ~fields ~done_;
      Some r)

(* One instance of an implicit template for argument types [tys]: checked once (memoised on
   the types), its result what its returns give. A recursive call before any return is known
   waits (Implicit.Pending): the statement is left out, and the run starts over with the result
   of the returns that did not wait. *)
let template_instance loc ~fkey ~name ~menv ~mod_name ~(self_cls : cls option) ~in_init ~(body : A.stmt list) ~(params : param list) ~is_gen ?declared ?no_vote (tys : ty list) : ty =
  let key = fkey ^ "(" ^ String.concat ", " (List.map ty_name tys) ^ ")" in
  Implicit.note_called fkey;
  if Anys.lost ("result:" ^ key) then error loc "%s" Anys.cascade;
  match Hashtbl.find_opt Implicit.instances key with
  | Some ({ done_ = true; ret = Some r; _ } as i) -> Implicit.note_caller i; r
  | Some _ -> (
    (* (a generator method is one that gives a call of the generator's function, Decl: what waits is that one) *)
    let key = match body with
      | [ { A.s = A.Return (Some { desc = A.Call ({ desc = A.Name (gname, _); _ }, _, _); _ }); _ } ] when self_cls <> None ->
        let rec above = function
          | (g : Implicit.inst) :: (m : Implicit.inst) :: _ when m.key = key -> if String.ends_with ~suffix:("." ^ gname) g.fkey then g.key else key
          | _ :: rest -> above rest
          | [] -> key in
        above !Implicit.stack
      | _ -> key in
    match Implicit.find_guess key with
    | Some text -> parse_ty ~at:loc menv text
    (* (a procedure on a cycle of calls: no `return x` in it, whatever the calls give) *)
    | None when not is_gen && not (gives_value body) -> TNone
    | None -> raise (Implicit.Pending key))
  | None -> (
    match reuse_instance key with
    | Some r -> r
    | None when not !Implicit.recording -> fresh_instance loc ~key ~fkey ~name ~menv ~mod_name ~self_cls ~in_init ~body ~params ~is_gen ?declared ?no_vote tys
    | None ->
      let rec attempt () =
      let fr = Implicit.push_frame () in
      let mark = reuse_mark () and order0 = !Implicit.order in
      let r = (try fresh_instance loc ~key ~fkey ~name ~menv ~mod_name ~self_cls ~in_init ~body ~params ~is_gen ?declared ?no_vote tys
               with ex -> Implicit.pop_frame fr; raise ex) in
      Implicit.pop_frame fr;
      record_instance key fr ~mark ~order0 r;
      r in
      (* (a record that its check read is settled: checked again with it) *)
      let from = Implicit.start () in
      let rec settled () = try attempt () with Implicit.Again i when i.key = key ->
        i.given_up <- true;
        Hashtbl.remove Implicit.instances key; Implicit.start_again from; settled () in
      settled ())

(* What a `return e` that waits on a recursive call gives, by the part of e that does not: an arm of a conditional
   expression, an operand, an argument of max(). A guess, which the next run checks as it does each *)
let rec known_part fs (e : A.expr) : ty option =
  let some_of xs = List.find_map (known_part fs) xs in
  match (unwiden (check_expr fs e)).ty with
  | t -> if Implicit.mentions_placeholder t || t = TNone then None else Some t
  | exception (Implicit.Pending _ | Syntax.Diag.Error _ | Implicit.Unfilled _) -> (
    match e.desc with
    | A.IfExp (_, a, b) -> some_of [ a; b ]
    | A.BoolOp (_, xs) -> some_of xs
    | A.BinOp (a, (A.Add | A.Sub | A.Mult | A.BitOr | A.BitAnd | A.BitXor), b) -> some_of [ a; b ]
    | A.UnaryOp ((A.USub | A.UAdd | A.Invert), a) -> known_part fs a
    | A.Call ({ desc = A.Name (("max" | "min" | "abs"), _); _ }, xs, []) -> some_of xs
    | _ -> None)

(* `into.append(e)` was left out as e waits for the type of into's own items (`ws.append(W(i, [w.a for w in ws]))`,
   `xs.append(xs[-1] + 1 if xs else 0)`): the type that the parts of e that do not wait give it, where they agree. Not where e has
   another fault, `n if n % 2 else str(n)`, and no float in code without hints, where the ints beside it stay ints *)
let appended_part fs (into : A.expr) (e : A.expr) =
  let typed x = match (unwiden (check_expr fs x)).ty with
    | t -> Some t
    | exception (Implicit.Pending _ | Syntax.Diag.Error _ | Implicit.Unfilled _) -> None in
  let rec waits (x : A.expr) = match x.desc with
    | A.Lambda _ -> false
    | A.Comp (`List, _, c :: _) | A.Comp (`Set, _, c :: _) | A.Comp (`Dict, [ _; _ ], c :: _) | A.Comp (`Gen, _, c :: _) -> waits c.iter
    | _ -> (match typed x with Some t -> Implicit.mentions_placeholder t
                             | None -> (match x.desc with A.Name _ -> true | _ -> List.exists waits (W.children x))) in
  let number = function TInt | TBool | TFloat -> true | _ -> false in
  let rec parts (x : A.expr) = match typed x with
    | Some t when not (Implicit.mentions_placeholder t) -> [ t ]
    | _ -> (
      match x.desc with
      | A.IfExp (_, a, b) -> parts a @ parts b
      | A.BoolOp (_, xs) | A.Call ({ desc = A.Name (("max" | "min"), _); _ }, xs, []) -> List.concat_map parts xs
      | A.UnaryOp ((A.USub | A.UAdd | A.Invert), a) -> parts a
      | A.BinOp (a, (A.Add | A.Sub), b) -> parts a @ parts b
      (* (a factor says little, `s * 2`, but that of a float) *)
      | A.BinOp (a, A.Mult, b) -> List.filter (( = ) TFloat) (parts a @ parts b)
      | A.BinOp (_, A.Div, b) when List.exists number (parts b) -> [ TFloat ]
      | A.Call ({ desc = A.Name (n, _); _ }, _, _) when lookup_local fs n = None -> (
          match global_of fs n with Some (GClass c) when not c.cbuiltin && c.tparams = [] -> [ TClass c ] | _ -> [])
      | _ -> []) in
  match typed into with
  | Some (TList (TVar v) | TSet (TVar v)) -> (
      match Hashtbl.find_opt Implicit.placeholders v with
      | Some (Implicit.PPartial (k, _)) when Implicit.find_partial k = None && not (Hashtbl.mem Implicit.appended k) && waits e -> (
          match parts e with
          | t :: rest when t <> TNone && t <> TAny && List.for_all (equal_ty t) rest && not (t = TFloat && mixed_now ()) ->
            Hashtbl.replace Implicit.appended k t
          | _ -> ())
      | _ -> ())
  | _ -> ()

let implicit_call fs loc (fn : func) (args : A.expr list) (kws : A.keyword list) =
  let tys = implicit_args ~fkey:(fn.fmod ^ "." ^ fn.name) ~body:fn.fast.body fs loc fn.name fn.fsig.params args kws in
  let r = template_instance loc ~fkey:(fn.fmod ^ "." ^ fn.name) ~name:fn.name ~menv:(module_menv fs fn.fmod) ~mod_name:fn.fmod ~self_cls:None
      ~in_init:false ~body:fn.fast.body ~params:fn.fsig.params ~is_gen:(fn.generator <> None) ~declared:fn.fsig.ret tys in
  mk (Call (Func fn, [], [])) r loc

let rec instantiate_method fs loc (m : meth) tys =
  let c = m.mcls in
  let md = (generic_of c).cmod in
  with_method m @@ fun () -> with_binding (method_binding m) @@ fun () ->
  with_self_type (m.mname <> "__init__" && signature_names_self m.msig) @@ fun () ->
  template_instance loc ~fkey:(md ^ "." ^ c.cname ^ "." ^ m.mname) ~name:(c.cname ^ "." ^ m.mname)
    ~menv:(module_menv fs md) ~mod_name:md ~self_cls:(Some c) ~in_init:(m.mname = "__init__") ~body:m.mast.body
    ~params:m.msig.params ~is_gen:false ~declared:m.msig.ret ~no_vote:(fun () -> given_by_family fs loc m tys) tys

(* What a method of dynamic code that only raises gives: it has no result of its own, so it says nothing of what a call
   of one of its family gives. The first below it, or else above, that gives something says it; None: none does *)
and given_by_family fs loc (m : meth) tys : ty option =
  let raises (m : meth) = match List.rev m.mast.body with
    | { A.s = A.Raise _; _ } :: _ ->
      let rec returns (s : A.stmt) = (match s.s with A.Return _ -> true | A.FunctionDef _ | A.ClassDef _ -> false | _ -> List.exists (List.exists returns) (W.blocks s)) in
      not (List.exists returns m.mast.body)
    (* (an abstract one without a body: no class that leaves it so is made (Stdmods.missing_abstract), and none asks super() for it) *)
    | body -> Hashtbl.mem Stdmods.abstract (Stdmods.abstract_key m.mcls m.mname)
              && List.for_all (fun (s : A.stmt) -> match s.s with A.Pass | A.Expr { desc = A.Constant _; _ } -> true | _ -> false) body in
  let md = (generic_of m.mcls).cmod in
  if m.mast.returns <> None || m.mname = "__init__" || not (Hashtbl.mem mixed_mods md || Hashtbl.mem marked_mods md) || not (raises m) then None
  else begin
    let own (c : cls) = List.find_opt (fun (x : meth) -> x.mname = m.mname) c.methods in
    let rec below (c : cls) = List.concat_map (fun (k : cls) -> Option.to_list (own k) @ below k) c.subclasses in
    let rec above (c : cls) = match c.base with Some b -> Option.to_list (own (generic_of b)) @ above (generic_of b) | None -> [] in
    let rec asks (e : A.expr) = (match e.desc with
        | A.Attribute ({ desc = A.Call ({ desc = A.Name ("super", _); _ }, _, _) | A.Attribute _; _ }, n) -> n = m.mname
        | A.Attribute ({ desc = A.Name (c, _); _ }, n) -> n = m.mname && c <> "self"
        | _ -> false) || List.exists asks (W.children e) in
    let rec runs (s : A.stmt) = List.exists asks (W.stmt_exprs s) || List.exists (List.exists runs) (W.blocks s) in
    if List.exists (fun (o : meth) -> List.exists runs o.mast.body) (below m.mcls) then None else
    let rec awaited (c : cls) = Option.value (Hashtbl.find_opt Implicit.based_on c.cname) ~default:0 > List.length c.subclasses || List.exists awaited c.subclasses in
    match List.find_map (fun (o : meth) ->
        if raises o || List.length o.msig.params <> List.length tys then None
        else if implicit_meth o then Some (instantiate_method fs loc o tys)
        else if Implicit.mentions_placeholder o.msig.ret then None
        else Some o.msig.ret) (below m.mcls @ above m.mcls) with
    | None when not !Implicit.all_declared && awaited m.mcls ->
      raise (Implicit.Unfilled (m.mloc, Printf.sprintf "%s.%s only raises: its result is that of a class not declared yet" m.mcls.cname m.mname, !Syntax.Diag.file))
    | found -> found
  end

(* A call of an implicit method: its instance, and the same instance of each override (an
   override family shares one signature). *)
let implicit_method_args fs loc (m : meth) (args : A.expr list) (kws : A.keyword list) =
  implicit_args ~fkey:((generic_of m.mcls).cmod ^ "." ^ m.mcls.cname ^ "." ^ m.mname) ~body:m.mast.body fs loc m.mname m.msig.params args kws

(* What it gives for arguments of these types *)
let implicit_family_call fs loc (m : meth) tys : ty =
  let r = instantiate_method fs loc m tys in
  (* the family: the topmost definition of the name and every override below it *)
  let rec up (c : cls) = match c.base with
    | Some b when List.exists (fun (x : meth) -> x.mname = m.mname) (generic_of b).methods || find_method b m.mname <> None -> up b
    | _ -> c in
  let top = if m.mname = "__init__" then m.mcls else up m.mcls in
  let rec subs (c : cls) = c :: List.concat_map subs c.subclasses in
  List.iter (fun (sub : cls) ->
      match List.find_opt (fun (x : meth) -> x.mname = m.mname) sub.methods with
      | Some m' when m' != m && implicit_meth m' && List.length m'.msig.params = List.length tys -> (
        try ignore (instantiate_method fs loc m' tys)
        (* (its class is made later in the program: once everything else has been checked) *)
        with Implicit.Unfilled _ when not (runs_on ()) && not !Implicit.last_chance && not !Implicit.all_declared ->
          Implicit.touch ();
          Implicit.postponed := (fun () -> ignore (instantiate_method fs loc m' tys)) :: !Implicit.postponed)
      | _ -> ()) (if m.mname = "__init__" then [] else subs top);
  r

let implicit_method_call fs loc (b : expr) (m : meth) (args : A.expr list) (kws : A.keyword list) =
  let tys = implicit_method_args fs loc m args kws in
  let r = implicit_family_call fs loc m tys in
  (* (of a generic class: in its object's type arguments) *)
  let r = match b.ty with TClass c when c.targs <> [] && has_type_var r -> member_ty c r | _ -> r in
  mk (Call (Method m, [ b ], [ 0 ])) r loc

(* The type of a function of a module's, and of a method of an object, whose types are inferred *)
let takes_count loc name params tys =
  if List.length tys <> List.length params then
    error loc "%s, whose types are inferred, is used as a function value of %d parameter(s) but has %d: not supported yet (a compile-time difference: mypy accepts it); add hints to %s"
      name (List.length tys) (List.length params) name

(* A function value whose types are inferred: a placeholder type, each call of it an instance. *)
let function_value key name (call : A.loc -> ty list -> ty) =
  let own = { Implicit.fv_call = call; fv_sig = (fun () -> None); fv_name = name } in
  let any_of g = { own with fv_call = fun loc tys ->
      let g = Implicit.group g in
      if not (List.exists (fun (l, us) -> l = loc && List.length us = List.length tys && List.for_all2 equal_ty us tys) (Hashtbl.find_all Implicit.group_calls g)) then Hashtbl.add Implicit.group_calls g (loc, tys);
      let given = List.filter_map (fun (k, (v : Implicit.fvalue)) ->
          if Implicit.group k = g then Some (v.fv_call loc tys) else None) (List.rev !Implicit.functions) in
      let first = List.hd given in
      Option.value (List.fold_left (fun t r -> Option.bind t (fun t -> Implicit.join t r)) (Some first) given) ~default:first } in
  let g = Implicit.group key in
  if not (List.mem_assoc key !Implicit.functions) then begin
    Implicit.functions := (key, own) :: !Implicit.functions;
    (* (a module's own function has no variables of the check that names it) *)
    if String.starts_with ~prefix:"def@" key || String.starts_with ~prefix:"lamb" key then Hashtbl.replace Implicit.defined_by key (Implicit.here ());
    (* (what called the others before this one was there: once every module has been checked) *)
    List.iter (fun (loc, tys) -> Implicit.postponed := (fun () -> ignore (call loc tys)) :: !Implicit.postponed) (Hashtbl.find_all Implicit.group_calls g)
  end;
  List.iter (fun k ->
      if not (Hashtbl.mem Implicit.fvalues k) then Hashtbl.replace Implicit.fvalues k (any_of k);
      Hashtbl.replace Implicit.placeholders ("?fn:" ^ k) (Implicit.PFunc k)) [ key; g ];
  TVar ("?fn:" ^ g)

let inferred_func_value fs (f : func) =
  function_value (f.fmod ^ "." ^ f.name) f.name (fun loc tys ->
      takes_count loc f.name f.fsig.params tys;
      template_instance loc ~fkey:(f.fmod ^ "." ^ f.name) ~name:f.name ~menv:(module_menv fs f.fmod) ~mod_name:f.fmod ~self_cls:None
        ~in_init:false ~body:f.fast.body ~params:f.fsig.params ~is_gen:(f.generator <> None) tys)

let inferred_method_value fs (m : meth) =
  let name = m.mcls.cname ^ "." ^ m.mname in
  function_value ((generic_of m.mcls).cmod ^ "." ^ name) name (fun loc tys ->
      takes_count loc name m.msig.params tys;
      implicit_family_call fs loc m (List.map2 (fun p t -> if Implicit.open_param p then t else p.pty) m.msig.params tys))

(* The function that a record names by its key [k], where this run has not met it as a value yet *)
let meet_function fs k =
  let part s = Option.map (fun i -> (String.sub s 0 i, String.sub s (i + 1) (String.length s - i - 1))) (String.rindex_opt s '.') in
  let global md n = Option.bind (Hashtbl.find_opt pctx.module_globals md) (fun g -> Hashtbl.find_opt g n) in
  match part k with
  | None -> ()
  | Some (before, n) -> (
    match global before n with
    | Some (GFunc f) when implicit_func f -> ignore (inferred_func_value fs f)
    | _ -> (
      match Option.bind (part before) (fun (md, c) -> global md c) with
      | Some (GClass c) ->
        Option.iter (fun (m : meth) -> if implicit_meth m then ignore (inferred_method_value fs m)) (List.find_opt (fun (m : meth) -> m.mname = n) c.methods)
      | _ -> ()))

let function_placeholder t = Implicit.function_key t <> None

(* Whether [a] names a function or a method whose types are inferred *)
let inferred_function fs (a : A.expr) =
  (match (check_expr fs a).ty with t -> function_placeholder t | exception (Syntax.Diag.Error _ | Implicit.Unfilled _ | Implicit.Pending _) -> false)

let placeholder_call fs loc (c : expr) (args : A.expr list) (kws : A.keyword list) =
  if kws <> [] then error loc "a function value takes no keyword arguments";
  match c.ty with
  | TVar n -> (
    (match Implicit.function_key c.ty with Some k when not (Hashtbl.mem Implicit.placeholders n) -> meet_function fs k | _ -> ());
    match Hashtbl.find_opt Implicit.placeholders n with
    (* (a record's, whose function this run has not met yet) *)
    | None when function_placeholder c.ty -> raise (Implicit.Unfilled (loc, "the functions that this value may be are not known yet here: add a hint", !Syntax.Diag.file))
    | Some (Implicit.PFunc k) ->
      let fv = Hashtbl.find Implicit.fvalues k in
      let tys = List.map (fun a -> (unwiden (check_expr fs a)).ty) args in
      mk (CallValue (c, [], [])) (fv.fv_call loc tys) loc
    | _ -> error loc "this call is not supported")
  | _ -> error loc "this call is not supported"

(* An instance of a lambda or a nested function of the module [home], recorded as an implicit template's: what calls it may
   be another module's. *)
let closure_instance ~home loc key (tys : ty list) (names : string list) (check : Implicit.inst -> ty) =
  let ikey = key ^ "(" ^ String.concat ", " (List.map ty_name tys) ^ ")" in
  Implicit.note_called key;
  match Hashtbl.find_opt Implicit.instances ikey with
  | Some ({ ret = Some r; _ } as i) -> Implicit.note_caller i; r
  | Some _ -> raise (Implicit.Pending ikey)
  | None ->
    if endless ~key:ikey key tys then no_end loc (match Hashtbl.find_opt Implicit.fvalues key with Some v -> v.fv_name | None -> Implicit.short key);
    let names = List.filteri (fun k _ -> k < List.length tys) names in
    let settled () =
    let i = { Implicit.key = ikey; serial = Implicit.serial (); shape = lazy (Implicit.unnumbered ikey); fkey = key; args = List.combine names (List.filteri (fun k _ -> k < List.length names) tys);
              call_line = loc.A.line; binding = None; ret = None;
              done_ = false; skipped = false; yields = None; partials = Hashtbl.create 2; before = !Implicit.left_out; left = false; given_up = false; callers = [] } in
    Implicit.note_caller i;
    Implicit.checks_one i.key;
    Implicit.passing := i :: !Implicit.passing;
    Hashtbl.replace Implicit.instances ikey i;
    Implicit.order := i :: !Implicit.order;
    let saved = !Implicit.stack in
    Implicit.stack := i :: saved;
    let from = !cur_mod in
    let restore () = Implicit.stack := saved; if home <> from then enter_mod from in
    let r = (try if home <> from then enter_mod home; check i with ex ->
        (* (an error in the body is one of its module's file) *)
        let file = !Syntax.Diag.file in
        restore (); Hashtbl.remove Implicit.instances ikey;
        (match ex with Implicit.Again _ -> i.given_up <- true | _ -> ());
        (match ex with Syntax.Diag.Error _ -> Syntax.Diag.file := file | _ -> ());
        raise ex) in
    restore ();
    i.ret <- Some r; i.done_ <- true;
    Implicit.finished i;
    r in
    let from = Implicit.start () in
    let rec attempt () = try settled () with Implicit.Again i when i.key = ikey -> i.given_up <- true; Implicit.start_again from; attempt () in
    attempt ()

let place_key (loc : A.loc) = Printf.sprintf "%s:%d:%d" !cur_mod loc.line loc.col

(* The record of a local's partial type *)
let local_key loc n = "local@" ^ (match Implicit.current () with Some i -> i.key | None -> "") ^ "@" ^ place_key loc ^ ":" ^ n
(* The type of what objects have of their own over a class's attribute that begins empty, [value] at [loc]: that of the variable
   [n] that holds the class's (Decl) *)
let empty_attribute menv loc n (value : A.expr) : ty option =
  let part = part_of menv loc (local_key loc n) in
  match value.desc with
  | A.List _ | A.Call ({ desc = A.Name ("list", _); _ }, _, _) -> Some (TList (part "elt"))
  | A.Dict _ | A.Call ({ desc = A.Name ("dict", _); _ }, _, _) -> Some (TDict (part "key", part "value"))
  | A.Call ({ desc = A.Name ("set", _); _ }, _, _) -> Some (TSet (part "elt"))
  | A.Constant A.None_ -> Some (part "none")
  | _ -> None

(* An empty list, set or dict where nothing says a type, in an inference run: a partial type too, of the place it goes to
   where that waits for its own (`d[k] = []`, `return []`), else of its own place. The hint is written on what takes it: a
   result, a name (hint_empties). *)
let own_place loc = "value@" ^ (match Implicit.current () with Some i -> i.key | None -> "") ^ "@" ^ place_key loc

let empty_part fs ?expected loc (shape : [ `List | `Set | `Dict ]) : expr option =
  if not !Implicit.active || runs_on () || dynamic_now () then None
  else
    let made key =
      Implicit.empties := !Implicit.empties + 1;
      let part = partial_part fs loc key in
      let t = match shape with `List -> TList (part "elt") | `Set -> TSet (part "elt") | `Dict -> TDict (part "key", part "value") in
      Some (mk (ListLit []) t loc) in
    match expected with
    | None -> made (own_place loc)
    | Some (TVar n) -> (
      match Hashtbl.find_opt Implicit.placeholders n with
      (* (the type parameter of what it is given to: defaultdict(list)) *)
      | None when n <> "" && n.[0] <> '?' && String.contains n '\'' -> made (own_place loc)
      | Some (Implicit.PRet i) -> made ("result@" ^ i.key)
      | Some (Implicit.PPartial (k, kind)) when Implicit.nests k ->
        Implicit.set_partial k ((match shape with `List -> "@list" | `Set -> "@set" | `Dict -> "@dict") ^ if kind = "none" then "?" else "");
        raise Implicit.Restart
      | _ -> None)
    | Some _ -> None

(* Whether a display has an empty one in it, whose type only what is expected says *)
let rec holds_empty (e : A.expr) = empty_container e || (match e.desc with
    | A.List xs | A.Tuple xs | A.Dict (_, xs) -> List.exists holds_empty xs
    | A.Comp (`List, [ x ], _) | A.Comp (`Dict, [ _; x ], _) -> holds_empty x
    | _ -> false)

(* An object that held nothing where it was made (deque()): the record of what it holds, by the name or the field that has it *)
let note_holder before (value : A.expr) (x : expr) who =
  if !Implicit.active && !Implicit.empties > before then
    match value.desc, x.ty with
    | A.Call _, TClass { origin = Some g; _ } when g.tparams <> [] ->
      Hashtbl.replace Implicit.partial_names who (own_place value.loc ^ "#" ^ (List.nth g.tparams (List.length g.tparams - 1)).tname)
    | _ -> ()

(* `name = [[] for _ in xs]`: the hint that says the type of the empties in it, on the name. [before]: Implicit.empties before the value *)
let hint_empties ?value before (stmt : A.loc) ~target (t : ty) =
  let lambda = match value with Some v -> not (runs_on ()) && W.displays_lambda v | None -> false in
  if !Implicit.active && (!Implicit.empties > before || lambda) && not (Implicit.waits_in t) then
    Implicit.hints := (!cur_mod, stmt, target, t, (match Implicit.current () with Some i -> i.key | None -> "")) :: !Implicit.hints

(* `name = [Dog(), Cat()]`: the checker types a list from its first item; mypy joins them, and
   so does inference here (a nominal base), with the hint written on the name. *)
let mixed_literal fs (value : A.expr) ~(stmt : A.loc) ~target : expr option =
  match value.desc with
  | (A.List (_ :: _ :: _ as xs) | A.Set (_ :: _ :: _ as xs)) when !Implicit.active
                                                                   && not (dynamic_now () && (match value.desc with A.Set _ -> true | _ -> false))
                                                                   && not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) xs)
                                                                   (* (tuples with None among their items: list_lit's, optional_items) *)
                                                                   && not (List.exists (fun (x : A.expr) -> match x.desc with A.Tuple _ -> true | _ -> false) xs && optional_items fs xs <> None) -> (
    let tys = List.map (fun x -> (unwiden (check_expr fs x)).ty) xs in
    match tys with
    | t :: rest when List.exists (fun u -> not (equal_ty t u)) rest -> (
      match List.fold_left (fun acc u -> Option.bind acc (fun a -> Implicit.join a u)) (Some t) rest with
      | Some j ->
        let ty = match value.desc with A.Set _ -> TSet j | _ -> TList j in
        Implicit.hints := (!cur_mod, stmt, target, ty, (match Implicit.current () with Some i -> i.key | None -> "")) :: !Implicit.hints;
        Some { (expect_ty value.loc ~target:ty (check_expr fs ~expected:ty value)) with ty }
      | None -> None)
    | _ -> None)
  | _ -> None

(* The set or the dict that a generator expression of dynamic code gives its items to, [make] with the type its display is
   expected to have: one of Anys where the items are, or are of no type that a typed one takes *)
let genexp_any : fscope -> (ty option -> expr) -> expr = fun _ make ->
  if displays_any None then make (Some TAny)
  else if not (mixed_now ()) then make None
  else
    let taken m = String.starts_with ~prefix:"set elements must be" m || String.starts_with ~prefix:"dict keys must be" m || String.starts_with ~prefix:"dict keys and set elements" m in
    try Anys.tried (fun () -> make None) with Syntax.Diag.Error (_, m) when taken m -> make (Some TAny)
