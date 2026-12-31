(* SPDX-License-Identifier: MIT *)
(* branch: what fails where its own function catches it, in a clause that cannot tell, goes to the clause without an
   exception object (docs/design/exceptions.md, "A branch in the place of the raise").

       try: t += d[k]                 the lookup says that k is not there: on to t -= 1
       except KeyError: t -= 1

   Lemma. An exception that nothing looks at is not seen. The clause has no name for it; its body runs none of the
   program's code, asks no sys.exception() and raises nothing, so no __context__, no traceback and no sys.exc_info()
   ever has it; when the body ends, returns, breaks or goes on, the exception is dropped. Preconditions:
   - the try has no finally, and the place that fails is in no other try, with or generator loop inside it, whose
     code would run between the two (the lowerings ask: Lctx.sctx.miss, Vmgen.quiet);
   - the class is known: an operation's own (a KeyError of d[k] whose keys are compared by the runtime alone, an
     IndexError, a ZeroDivisionError), or that of a `raise` that makes the object here, of a class whose construction
     runs nothing and always gives that class; the first clause that takes the class is such a quiet one;
   - what a dropped `raise` would have evaluated does nothing but give its value, or raises what the same clause takes.
   Any other exception of the try's body goes its old way to the same clause.

   Both back ends ask here; neither the HIR nor the analyses change. Off with --no-opt[=branch]. *)

open Hir

let on = ref true

(* (kept beside Opt's rewrites' names) *)
let name = "branch"

let routed (hs : handler list) c = List.find_opt (fun h -> handles h c) hs

let runs_none body = Effects.calls_of ~value:(fun _ -> Callgraph.S Effects.host_reentry) body = []

let plain_receiver = function
  | TList _ | TDict _ | TSet _ | TFrozenSet _ | TStr | TBytes | TByteArray -> true
  | _ -> false

(* A built-in that neither shows nor asks for what is being handled *)
let looks_at_nothing (b : builtin) (xs : expr list) =
  match b.bk with
  | Len | Abs | Append | Contains _ | DictLit | SetLit | DictSet | DictMerge | Sorted | StrOf | ReprOf | Ord | Chr | StrSlice
  | EnumName | EnumValue | AnyBox | FrozenSetOf | Hash _ | DictView _ -> true
  | Runtime -> (
    match (b.info.bcall, xs) with
    | CMethod _, r :: _ -> plain_receiver r.ty
    | CFunc _, _ -> b.info.level = Pure   (* (sys.exception() is none: its level is Ordered) *)
    | _ -> false)
  | _ -> false

let quiet_exprs (b : stmt list) =
  let ok = ref true in
  let expr (x : expr) = match x.e with
    | Call (Builtin b, xs, _) -> if not (looks_at_nothing b xs) then ok := false
    | Call _ | CallValue _ | Operator _ | Closure _ -> ok := false
    | _ -> () in
  let rec stmt (s : stmt) =
    (match s.s with
     | Assign _ | SetField _ | SetIndex _ | AugLocal _ | AugField _ | AugIndex _ | Unpack _ | ExprStmt _ | If _ | Return _ | Break | Continue | Pass -> ()
     | _ -> ok := false);   (* (a loop is a safe point, where KeyboardInterrupt may come) *)
    List.iter walk (stmt_exprs s);
    List.iter (List.iter stmt) (stmt_blocks s)
  and walk x = iter_expr (fun x -> expr x; match x.e with Comp (b, _) -> List.iter stmt b | _ -> ()) x in
  List.iter stmt b;
  !ok

let text_raises (b : stmt list) = !Syntax.Int_mode.bigint && Effects.int_text_site ~params:[] b <> None

(* A clause that cannot tell whether there is an exception *)
let quiet_clause (h : handler) =
  h.hvar = None && h.hunbind = None && quiet_exprs h.hbody && runs_none h.hbody
  && Effects.block_raises h.hbody = [] && (not (Effects.block_fails h.hbody)) && not (text_raises h.hbody)

(* The clause of the try [s] to which an exception of class c goes unseen: none where [s] has a finally *)
let clause (s : stmt) : cls -> handler option =
  match s.s with
  | Try (_, hs, _, []) when !on ->
    let quiet = List.filter quiet_clause hs in
    if quiet = [] then fun _ -> None
    else fun c -> (match routed hs c with Some h when List.memq h quiet -> Some h | _ -> None)
  | _ -> fun _ -> None

(* Keys that the runtime alone hashes and compares *)
let rec plain_key = function
  | TInt | TStr | TBool | TFloat | TBytes | TEnum _ -> true
  | TLiteral (t, _) -> plain_key t
  | TTuple ts -> List.for_all plain_key ts
  | _ -> false

(* What a missing item of a container raises, where nothing but the item's absence does *)
let missing_item (l : expr) =
  match l.ty with
  | TDict (k, _) when plain_key k -> Some Exceptions.key_error
  | TList _ | TStr | TBytes | TByteArray | TTupleOf _ -> Some Exceptions.index_error
  | _ -> None

(* Exception classes whose construction may give another class, or raise *)
let odd = lazy (List.map Exceptions.find [ "OSError"; "UnicodeError" ])

let rec plain_class (c : cls) =
  c.chost = None && (not c.dataclass) && not (List.exists (fun o -> subclass c o) (Lazy.force odd))
  && match c.base with Some b -> plain_class b | None -> true

(* `raise E(args)` that goes to a clause unseen: that clause ([clause]: of its try) *)
let raise_unseen (hs : cls -> handler option) (x : expr) =
  let made = match (x.e, x.ty) with
    | Call (Builtin { bk = Runtime; info = { bcall = CFunc f; _ }; _ }, args, _), TClass c
      when String.starts_with ~prefix:"snakehead::exception_with<" f && c.cbuiltin -> Some (c, args)
    | Call (Ctor (c, _), args, _), _ when subclass c Exceptions.base_exc && init_source c = `None -> Some (c, args)
    | _ -> None in
  match made with
  | Some (c, args) when plain_class c -> (
    match hs c with
    | None -> None
    | Some h ->
      let same r = match hs r with Some h' -> h' == h | None -> false in
      let as_stmts = List.map (fun (a : expr) -> { s = ExprStmt a; id = 0; sloc = a.loc }) args in
      if List.for_all (fun (a : expr) -> Levels.expr_level a = Pure && not (Effects.expr_fails a) && List.for_all same (Effects.expr_raises a)) args
      && quiet_exprs as_stmts && runs_none as_stmts && ((not (text_raises as_stmts)) || same Exceptions.value_error)
      then Some h else None)
  | _ -> None
