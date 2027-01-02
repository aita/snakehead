(* SPDX-License-Identifier: MIT *)
(* Types (Types): Any, and the values of dynamic code: when one is boxed and how it is read
   (docs/design/microcontroller.md, 9.8). *)

module A = Syntax.Ast
open Hir
open Context
open Types_generics
open Types_keys
open Types_hints
open Types_protocols

(* -- Any ----------------------------------------------------------------------------- *)

(* Using an Any before narrowing it: an error (specification 3.2: stricter than mypy, by design). *)
let any_use_text = "an Any value must be narrowed before "   (* (Unchecked says it of dynamic code) *)
let any_use loc what =
  error loc "%s%s: test isinstance(x, T) first, as for object (Snakehead is stricter than mypy here)" any_use_text what

let no_any (x : expr) what = if x.ty = TAny then any_use x.loc what

(* Whether a type mentions Any (a list[Any], a tuple holding one). *)
let rec mentions_any = function
  | TAny -> true
  | TList t | TSet t | TOptional t | TMaybe t | TIter t | TCoro t | TJob t -> mentions_any t
  | TGen (y, s, r) -> List.exists mentions_any [ y; s; r ]
  | TDict (a, b) -> mentions_any a || mentions_any b
  | TTuple ts | TUnion ts -> List.exists mentions_any ts
  | TFunc (ps, r) -> List.exists mentions_any (r :: ps)
  | TClass c -> List.exists mentions_any c.targs
  | _ -> false

(* What a box holds: None, a bool, an int, a float, a str, a list[Any], a dict[str, Any], or an
   object of a (non-generic, script) class, which keeps its own type (its descriptor). (In the
   REPL a generic class's instance too: a variable there is an Any, whose methods the VM finds by
   the object's class.) A value of
   another type could not be narrowed back to its type ([None]: boxable; [Some why]: not). A
   Literal's value is boxed as its type's (an int, a str, a bool). *)
let rec unboxable (t : ty) =
  (* a value class of a program with dynamic code: its values go into an Any in a box, a copy *)
  let boxed_value (c : cls) = Hashtbl.length dynamic_mods > 0 && c.tparams = [] && c.targs = [] && not c.cbuiltin && c.chost = None in
  let class_problem (c : cls) =
    if is_protocol c then
      Some (c.cname ^ " is a Protocol, whose values are not held as objects of their own class (a stored one is a wrapper): isinstance() could not give them back")
    else if is_typeddict c then
      Some (c.cname ^ " is a TypedDict: a dict at run time in CPython, where isinstance(x, dict) holds, but an object of its own type here")
    else if c.value && not (boxed_value c) then
      Some (c.cname ^ " is a value (a frozen dataclass or a NamedTuple whose fields are all values), a C++ value without a type of its own")
    else if (is_instance_cls c || c.tparams <> []) && not !Class_consts.open_ended then Some "an instance of a generic class could not be narrowed back (isinstance names no type arguments)"
    else if c.chost <> None then Some "a host class's object as Any is not supported yet"
    else None in
  match t with
  | TNone | TBool | TInt | TFloat | TStr | TBytes | TByteArray | TAny -> None
  | TArray _ | TTraceback | TOptional TTraceback when Hashtbl.length dynamic_mods > 0 -> None
  | TLiteral (b, _) -> unboxable b
  | TMaybe t -> unboxable t
  | TVar n when Hashtbl.mem protocol_tvars n -> class_problem (Hashtbl.find protocol_tvars n)   (* a Protocol parameter *)
  | TList TAny | TDict (TStr, TAny) -> None
  | TList _ -> Some "only a list[Any] can be stored as Any (isinstance(x, list) narrows to list[Any]): build the list as a list[Any]"
  | TDict _ -> Some "only a dict[str, Any] can be stored as Any (isinstance(x, dict) narrows to dict[str, Any]): build the dict as a dict[str, Any]"
  | TClass c | TOptional (TClass c) -> class_problem c
  | TType _ | TOptional (TType _) -> None   (* a type object (Any::of_type) *)
  | TUnion ts -> List.find_map unboxable ts
  | TEnum en when Enum_twins.has_twin en -> None   (* the member of its twin *)
  | TTuple ts -> List.find_map unboxable ts   (* a tuple of its items boxed: isinstance(x, tuple) narrows to tuple[Any, ...] *)
  | TTupleOf t -> unboxable t
  | t -> Some (Printf.sprintf "a %s cannot be stored as Any yet (None, bool, int, float, str, bytes, bytearray, tuples of those, list[Any], dict[str, Any] and objects of classes can)" (ty_name t))

(* The locals of dynamic code that begin as a T and are given a `T | None` or None by a later assignment, by the place of the first one:
   declared as `T | None` in the next load of the program (Front.load_program). mypy asks for a hint there; CPython reads none. The flow
   of types finds the same of a class without type parameters, whose types it can write. *)
module Later_none = struct
  let known : (string * (int * int) * string, unit) Hashtbl.t = Hashtbl.create 8
  let asked = ref false   (* whether this load added one *)
  let sites : (int, string * (int * int) * string) Hashtbl.t = Hashtbl.create 16   (* by the variable. Lifetime: one check *)
  let reset () = Hashtbl.reset known; Hashtbl.reset sites; asked := false
  let site (loc : Syntax.Ast.loc) name = let l = Syntax.Ast.written loc in (!cur_mod, (l.line, l.col), name)
  let is loc name = Hashtbl.length known > 0 && Hashtbl.mem known (site loc name)
  let declared (v : var) loc = Hashtbl.replace sites v.vid (site loc v.vname)
  let add (v : var) = match Hashtbl.find_opt sites v.vid with
    | Some k when not (Hashtbl.mem known k) -> Hashtbl.replace known k (); asked := true
    | _ -> ()
end

(* Whether an Any can be read back as a [t] with its tag checked (snakehead::unbox_int ...), as a narrowed
   one is: an int, a float, a bool, a str, a bytes, a bytearray, a list[Any], a dict[str, Any] or a boxable object. *)
let any_reads_as (t : ty) =
  match t with
  | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TList TAny | TTupleOf TAny | TDict (TStr, TAny) -> true
  | TClass _ -> unboxable t = None
  | _ -> false

(* -- dynamic code (docs/design/microcontroller.md, 9.8) ----------------------------------- *)


(* Whether a hint of the source gives its type to the place the value being checked goes to. What is not
   known to be hinted counts as not: a marked module then falls back to Anys, which is always right. *)
type place = Unknown | Hinted | Inferred of name option
(* the parameter (its module, its place) or the field a value is given to, where that is known: the name an
   error makes an Any (Anys) *)
and name = Param of string * Syntax.Ast.loc | Attr of string
let into_hinted : place ref = ref Unknown
let param_places : (int, string * Syntax.Ast.loc) Hashtbl.t = Hashtbl.create 16
(* (a parameter of the __init__ that a dataclass generates: its field) *)
let field_params : (int, string) Hashtbl.t = Hashtbl.create 16
let param (v : var) = match Hashtbl.find_opt param_places v.vid with
  | Some (m, l) -> Some (Param (m, l))
  | None -> Option.map (fun f -> Attr f) (Hashtbl.find_opt field_params v.vid)
(* the hint itself, or the part of it that says the type of the value being checked, and that type *)
let hint_there : (Wider_hints.hint * ty) option ref = ref None
(* whether what is checked is a part of that value of whose type the hint says nothing: an item of a display with no type expected, what a
   comprehension goes over *)
let part_unsaid = ref false
let into_ ?hint h f =
  if !into_hinted = h && !hint_there = None && hint = None then f () else begin
    let saved = !into_hinted and there = !hint_there and unsaid = !part_unsaid in
    into_hinted := h; hint_there := hint; part_unsaid := false;
    Fun.protect ~finally:(fun () -> into_hinted := saved; hint_there := there; part_unsaid := unsaid) f
  end
let unsaid ?(by = true) f =
  let was = !part_unsaid in
  if was = by then f () else begin
    part_unsaid := by;
    Fun.protect ~finally:(fun () -> part_unsaid := was) f
  end
let into ?who ?hint hinted f = into_ ?hint:(if hinted then hint else None) (if hinted then Hinted else Inferred who) f

(* Whether an object of dynamic code may be an int or a str: an IntEnum's member, one of a class below int (stdlib/_dyn_values.py) *)
let objects_as_prims () = Hashtbl.mem dynamic_mods "_enum" || Hashtbl.mem dynamic_mods "_dyn_values"
let suspect () = match !into_hinted with
  | Inferred (Some (Param (m, l))) -> Anys.suspect := Option.map (fun f -> Anys.Param_at (f, l)) (Hashtbl.find_opt mod_files m)
  | Inferred (Some (Attr f)) -> Anys.suspect := Some (Anys.Attr f)
  | _ -> ()
let mixed_mod () = Hashtbl.length mixed_mods > 0 && not !typed_only && Hashtbl.mem mixed_mods !cur_mod
(* ... and the statement being checked is none that is left to dynamic code's ways (Anys.left_stmts) *)
let left_now = ref false
let mixed_now () = not !left_now && mixed_mod ()
let () = any_fields_unhashed := mixed_mod

(* Whether a run of the inference goes on past what it records there *)
let runs_on () = !typed_only || mixed_mod ()

(* A marked program that dynamic code does not compile either is typed code's, whose rules it then has (Front.load_program):
   the int converted, with its warning. [typed_takes]: whether one of the rules said otherwise. Lifetime: one program *)
let typed_rules = ref false
 let typed_takes = ref false
let as_typed () = !typed_rules || (typed_takes := true; false)
(* In a module with the marker, whether what an expression is worth is known only when it runs ([hinted]: but
   for operands whose types the source gives, which keep the rule of typed code): true where it is taken as
   dynamic code; one checked as an ordinary module so far is then taken again (Front.load_program) *)
let known_when_run ?(hinted = false) loc what =
  if !typed_only then (if hinted then false else error loc "%s is known only when it runs" what)
  else if Hashtbl.mem mixed_mods !cur_mod then true
  else if hinted then false
  else if Hashtbl.mem dynamic_mods !cur_mod then true
  else if Hashtbl.mem marked_mods !cur_mod && not (as_typed ()) then error loc "%s is known only when it runs" what
  else false

(* The hints inference wrote into the modules' trees, by module and place (Infer.apply). Lifetime: one
   program (Front.load_program). *)
let inferred_anns : (string * Syntax.Ast.loc, unit) Hashtbl.t = Hashtbl.create 16
let written_ann (a : Syntax.Ast.expr) = not (Hashtbl.mem inferred_anns (!cur_mod, a.loc))

(* What the source's hints give a type: variables (parameters too), functions' results by the module and
   their bodies' first statements, fields by their class's module, place and name. Lifetime: one run of
   the checker (Front). *)
let hinted_vars : (int, unit) Hashtbl.t = Hashtbl.create 16
let hinted_rets : (string * Syntax.Ast.loc, unit) Hashtbl.t = Hashtbl.create 16
let hinted_fields : (string * Syntax.Ast.loc * string, unit) Hashtbl.t = Hashtbl.create 16
(* (the place of a function's body, from its first statement to its last: the one that gives a nested function its default may have the place of
   the nested one's own first) *)
let body_place (body : H1.Tree.stmt list) = match body with
  | [] -> None
  | st :: _ -> let last = List.nth body (List.length body - 1) in Some { st.sloc with end_line = last.sloc.end_line; end_col = last.sloc.end_col }
let ret_written md body = match body_place body with Some l -> Hashtbl.mem hinted_rets (md, l) | None -> false
(* ... and the hints themselves (Wider_hints) *)
let var_hints : (int, Wider_hints.hint) Hashtbl.t = Hashtbl.create 16
let ret_hints : (string * Syntax.Ast.loc, Wider_hints.hint) Hashtbl.t = Hashtbl.create 16
let field_hints : (string * Syntax.Ast.loc * string, Wider_hints.hint) Hashtbl.t = Hashtbl.create 16
let keep_hint t k (a : Syntax.Ast.expr option) =
  if Hashtbl.length marked_mods > 0 || Hashtbl.length dynamic_mods > 0 then Option.iter (Hashtbl.replace t k) (Option.bind a (Wider_hints.of_hint !cur_mod))
let ret_hint_of md body = Option.bind (body_place body) (fun l -> Hashtbl.find_opt ret_hints (md, l))
let note_var ?ann (v : var) = Hashtbl.replace hinted_vars v.vid (); keep_hint var_hints v.vid ann
let note_param (v : var) (x : Syntax.Ast.arg) =
  Hashtbl.replace param_places v.vid (!cur_mod, x.aloc);
  match x.annotation with Some a when written_ann a -> note_var ~ann:a v | _ -> ()
let note_ret (f : H1.Tree.funcdef) = match (f.returns, body_place f.body) with
  | Some r, Some l when written_ann r -> Hashtbl.replace hinted_rets (!cur_mod, l) (); keep_hint ret_hints (!cur_mod, l) (Some r)
  | _ -> ()
(* ... the fields' of the whole program's loads, for an __init__ that a later one replays *)
let hinted_sites : (string * Syntax.Ast.loc * string, unit) Hashtbl.t = Hashtbl.create 16
let note_field ?ann md (f : field) =
  List.iter (fun t -> Hashtbl.replace t (md, f.floc, f.fname) ()) [ hinted_fields; hinted_sites ];
  keep_hint field_hints (md, f.floc, f.fname) ann
let () = Implicit.map_ty := map_ty
let note_replayed md (f : field) = if Hashtbl.mem hinted_sites (md, f.floc, f.fname) then note_field md f
let hinted_var (v : var) = Hashtbl.mem hinted_vars v.vid
let hinted_field (c : cls) (f : field) = match field_owner c f.fname with
  | Some g -> Hashtbl.mem hinted_fields (g.cmod, f.floc, f.fname)
  | None -> false
(* a parameter's copy of a combination of type arguments *)
let same_hint (from : var) (v : var) =
  Option.iter (Hashtbl.replace param_places v.vid) (Hashtbl.find_opt param_places from.vid);
  if hinted_var from then note_var v;
  Option.iter (Hashtbl.replace var_hints v.vid) (Hashtbl.find_opt var_hints from.vid); v
(* the place an expression reads, or the container it is *)
let rec hinted_place (e : expr) = match e.e with
  | Local v -> hinted_var v
  | Field (_, c, f) -> hinted_field c f
  | Index (x, _) | NotNone (x, _) | UnionGet (x, _) | NarrowedAs (x, _, _, _) -> hinted_place x
  | _ -> false
let var_hint (v : var) ty = Option.map (fun h -> (h, ty)) (Hashtbl.find_opt var_hints v.vid)
let field_hint (c : cls) (f : field) = match field_owner c f.fname with
  | Some g -> Hashtbl.find_opt field_hints (g.cmod, f.floc, f.fname)
  | None -> None
let rec place_hint (e : expr) = match e.e with
  | Local v -> Hashtbl.find_opt var_hints v.vid
  | Field (_, c, f) -> field_hint c f
  | Index (x, _) -> Option.bind (place_hint x) Wider_hints.item
  | NotNone (x, _) | UnionGet (x, _) | NarrowedAs (x, _, _, _) | Widen x -> place_hint x
  | _ -> None
let with_type ty h = Option.map (fun h -> (h, ty)) h
(* A hint that a `T | None` comes to, a T there: read with the None in the next load *)
let widen_hint (h : Wider_hints.hint) =
  if Hashtbl.mem marked_mods h.md || Hashtbl.mem dynamic_mods h.md then ignore (Wider_hints.add h)
(* The parts of a hint of type [ty], each with its type *)
let hint_parts h ty =
  let part f t = Option.to_list (Option.map (fun h -> (h, t)) (f h)) in
  match ty with
  | TOptional t | TUnion [ t; TNone ] -> [ (h, t) ]
  | TList t | TSet t | TDict (_, t) -> part Wider_hints.item t
  | TTupleOf t -> part (Wider_hints.component 0) t
  | TTuple ts -> List.concat (List.mapi (fun i t -> part (Wider_hints.component i) t) ts)
  | TFunc (ps, r) -> part Wider_hints.result r @ List.concat (List.mapi (fun i t -> part (Wider_hints.parameter i) t) ps)
  | _ -> []
(* (the value, or an item of it in a display) *)
let hint_too_narrow target =
  let rec go (h, t) =
    if equal_ty t target then widen_hint h
    else match t with TFunc _ -> () | _ -> List.iter go (hint_parts h t) in
  Option.iter go !hint_there
(* A hint [h] of type [a] where a type [b] meets it that is the same but for a None that some part of it has *)
let rec widen_as h a b =
  if not (equal_ty a b) then
    if equal_ty (or_none a) b then widen_hint h
    else
      match a, b with
      | (TOptional a | TUnion [ a; TNone ]), (TOptional b | TUnion [ b; TNone ]) -> widen_as h a b
      | _ ->
        let xs = hint_parts h a and ys = hint_parts h b in
        if List.length xs = List.length ys then List.iter2 (fun (h, a) (_, b) -> widen_as h a b) xs ys
(* into a container of that type *)
let into_elements (x : expr) f = match x.ty with
  | TList t | TDict (_, t) | TSet t -> into ?hint:(with_type t (Option.bind (place_hint x) Wider_hints.item)) (hinted_place x) f
  | _ -> into_ Hinted f   (* (of a built-in type: what its method takes) *)

(* An __exit__ of dynamic code's: its parameters Anys, not (exc_type, exc, tb) as the C++'s with
   passes them *)
let is_dyn_exit (m : meth) =
  Hashtbl.mem dynamic_mods m.mcls.cmod && m.mname = "__exit__" && List.for_all (fun p -> p.pty = TAny || p.pkind = VarArgs) m.msig.params

(* Set while a typed module's argument is boxed for a function of dynamic code *)
let boxing_for_dynamic = ref false

let dynamic_now () = Hashtbl.length dynamic_mods > 0 && not !typed_only && (!boxing_for_dynamic || Hashtbl.mem dynamic_mods !cur_mod)

(* The parameters of dynamic modules' functions (their variables): an Any one takes what dynamic code
   boxes, a tuple or a function too, from a typed caller *)
let dynamic_params : (int, unit) Hashtbl.t = Hashtbl.create 16
(* (one that became an Any in this run, after its function's signature was made, too) *)
let is_dynamic_any (p : param) = p.pty = TAny
                                 && (Hashtbl.mem dynamic_params p.pvar.vid
                                     || match Hashtbl.find_opt param_places p.pvar.vid with Some (m, _) -> Hashtbl.mem dynamic_mods m | None -> false)
let for_dynamic f = boxing_for_dynamic := true; Fun.protect ~finally:(fun () -> boxing_for_dynamic := false) f

(* A field of a typed tuple that dynamic code boxes (the VM's box_as) *)
let rec dyn_tuple_item (t : ty) =
  match t with
  | TTuple ts -> List.for_all dyn_tuple_item ts
  | TTupleOf TAny -> true
  | TList e -> unboxable e = None
  | TOptional e -> dyn_tuple_item e
  | TMaybe e -> dyn_tuple_item (or_none e)
  | t -> unboxable t = None

(* A typed dict or set that dynamic code takes by reference (docs/design/typed-tables.md): its keys and values are what it reads *)
let rec table (t : ty) =
  let part t = dyn_tuple_item t || table t || (match t with TList e -> dyn_tuple_item e || table e | _ -> false) in
  match t with
  | TDict (TStr, TAny) -> false   (* (dynamic code's own) *)
  | TDict (k, v) -> part k && part v
  | TSet t | TFrozenSet t -> part t
  | _ -> false

(* Whether that makes a copy, of it or of what is taken out of it: a change of the one is then not one of the
   other. (A function has a rule of its own, to_any; one held in another value is called through it.) *)
let rec copied (t : ty) =
  let held t = copied t || (match t with TFunc _ -> true | _ -> false) in
  match t with
  | TList t -> t <> TAny
  | TDict (k, v) -> not (k = TStr && v = TAny)
  | TDictView _ | TSet _ | TFrozenSet _ -> true
  | TTuple ts | TUnion ts -> List.exists held ts
  | TTupleOf t | TOptional t | TMaybe t | TIter t | TCoro t | TJob t -> held t
  | TGen (y, s, r) -> held y || held s || held r
  | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TClass _ | TExecutor | TExcType | TTraceback | TEnum _ | TFixed _
  | TFunc _ | TVar _ | TAny | TType _ | TLiteral _ -> false
(* made here, so that nothing else holds it, nor a list in it *)
let rec fresh (e : expr) =
  let flat = match e.ty with TList t | TDict (_, t) -> not (copied t) | _ -> false in
  match e.e with
  | _ when (match e.ty with TIter _ | TGen _ | TDictView _ -> true | _ -> false) -> false   (* (it gives what another list holds) *)
  | ListLit xs -> flat || List.for_all fresh xs
  (* (what struct's unpack() gives, a tuple made at the end of its reads: Struct_expand) *)
  | Comp (b, r) when (match e.ty, List.rev b with
      | (TTuple _ | TTupleOf _), { s = Assign (r', ({ e = TupleLit _ | Call (Builtin _, _, _); _ } as x)); _ } :: _ -> r' == r && Names.is_hidden r.vname && fresh x
      | _ -> false) -> true
  | Call (Builtin { bk = DynTo (TTuple _, _); _ }, [ { e = Call (Builtin { bk = AnyBox; _ }, [ { e = Call (Func f, _, _); _ } ], _); _ } ], _) ->
    Stdmods.is_std_module f.fmod && not (copied e.ty)
  (* (statements before a value that is there already, `d[k]` of an Any k or of a d that may be None: no comprehension, whose last
     statement is its loop) *)
  | Comp (b, r) when (match List.rev b with { s = Assign (r', _); _ } :: _ -> r' == r | _ -> false) ->
    (match List.rev b with { s = Assign (_, x); _ } :: _ -> fresh x | _ -> false)
  | Comp _ | Arith _ -> flat
  | Local v when Hidden.is_comp v.vname -> flat   (* (a comprehension whose loops come before the statement, read this once) *)
  | Or xs | And xs -> List.for_all (fun (x : expr) -> fresh x || not (copied x.ty)) xs
  | IfExp (_, a, b) -> fresh a && fresh b
  | TupleLit xs -> List.for_all (fun (x : expr) -> fresh x || not (copied x.ty)) xs
  | Call (Builtin _, xs, _) ->
    (* a new list of a list's items (xs[a:b], sorted(xs)); not a list out of one that holds it *)
    let rec holds t = equal_ty t e.ty || match t with
      | TList t | TDict (_, t) | TTupleOf t | TOptional t | TIter t | TSet t -> holds t
      | TTuple ts | TUnion ts -> List.exists holds ts
      | TInt | TFloat | TStr | TBool | TBytes | TNone -> false
      | _ -> true in
    List.for_all (fun (x : expr) -> (match x.ty with TInt | TFloat | TStr | TBool | TBytes -> true | t -> (equal_ty t e.ty && flat) || not (holds t))) xs
  | _ -> false
(* ... or of a type that a hint gives (a typed module's result too): copied, as docs/differences.md says *)
let hinted_temps : (int, unit) Hashtbl.t = Hashtbl.create 16   (* the compiler's own names that hold one for a moment: an item of a loop, a part of an unpacking *)
let rec hinted_value (e : expr) = hinted_place e || match e.e with
  | Local v -> Hashtbl.mem hinted_temps v.vid
  | Index (x, _) -> hinted_value x
  | Call (Func f, _, _) ->
    (not (Hashtbl.mem mixed_mods f.fmod)) || ret_written f.fmod f.fast.body
  | Call (Method m, _, _) ->
    (not (Hashtbl.mem mixed_mods m.mcls.cmod)) || ret_written m.mcls.cmod m.mast.body
  | _ -> false
(* a number whose type the source gives: a hint's, a literal's, or what is counted of such *)
let rec hinted_number (e : expr) = hinted_value e || match e.e with
  | Int _ | Float _ | Bool _ | Const _ -> true
  | Neg x -> hinted_number x
  | Arith (_, a, b) -> hinted_number a && hinted_number b
  | _ -> false
(* Whether a function's parameters take whatever a call of dynamic code gives, and the variables of the nested defs
   that do (assigned once: Check_functions.nested_def) *)
let takes_anys (ps : param list) =
  List.for_all (fun p -> match p.pkind with VarArgs -> p.pty = TTupleOf TAny | KwArgs -> p.pty = TDict (TStr, TAny) | _ -> p.pty = TAny) ps
let any_defs : (int, unit) Hashtbl.t = Hashtbl.create 8
(* ... and whether each that does not has its type from a hint of the source: a call of dynamic code then reads its argument as that
   type, or raises a TypeError. (One that inference gave may be too narrow for what such a call gives.) *)
let hinted_params : (param list -> bool) ref = ref (fun _ -> false)
let hinted_defs : (int, unit) Hashtbl.t = Hashtbl.create 8
let def_params : (int, param list) Hashtbl.t = Hashtbl.create 8   (* (of each def in a function, by its name's variable) *)

(* Whether the program asks which object a value is, `x is y` or id(x), of values that may be tuples (once seen, so for
   all later loads), and whether this load made typed tuples into Anys because it was not known to: a new
   object each time, which nothing else shows of a tuple of plain values *)
let identity_asked = ref false
(* Whether what an expression at a place of a module gives may be a tuple: false where the flow of types has seen that it is none (Flow) *)
let holds_tuple : (string -> A.loc -> bool) ref = ref (fun _ _ -> true)
(* ... and whether the loads since it was first asked that have noted what they ask *)
let identity_solved = ref false
let tuples_made = ref false
let note_identity () =
  if not !identity_asked && not (Stdmods.is_std_module !cur_mod && not (String.ends_with ~suffix:"_dyn_operator" !cur_mod)) then begin
    identity_asked := true;
    if !tuples_made then Anys.imports_asked := true
  end
let rec may_be_tuple = function
  | TAny | TTuple _ | TTupleOf _ -> true
  | TOptional t | TMaybe t -> may_be_tuple t
  | TUnion ts -> List.exists may_be_tuple ts
  | _ -> false
(* (int | float: see numbers_kept) *)
let num_union = function TUnion [ TFloat; TInt ] | TUnion [ TInt; TFloat ] -> true | _ -> false
(* (not one that may hold a container, whose repr could lead back to the tuple) *)
let rec plain_tuple = function
  | TTuple ts -> List.for_all plain_tuple ts
  | TTupleOf t | TOptional t -> plain_tuple t
  | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TNone | TEnum _ -> true
  | t -> num_union t
let loop_over : expr option ref = ref None   (* what the loop being checked iterates over *)
(* `a = b = (1, x)`: the held tuple, the Any that every target of an Any takes (CPython has one
   tuple there: `a is b`), and how many took it *)
let one_box : (var * var * int ref) option ref = ref None
let note_temp (v : var) (from : expr) =
  (* (`_dyn_` ones are Dynamic's) *)
  if (String.starts_with ~prefix:"$" v.vname || String.starts_with ~prefix:"_dyn_" v.vname) && hinted_value from then Hashtbl.replace hinted_temps v.vid ()
(* SNAKEHEAD_HELD_TABLES=0: a dict or a set with a type that inference found is none that an Any holds *)
let held_tables = Sys.getenv_opt "SNAKEHEAD_HELD_TABLES" <> Some "0"
(* Whether the flow of types has proved that all that is ever put into the list which the expression at a place gives, by whatever
   name, is of its items' type (Flow): an Any then holds that very list, by reference, and what dynamic code puts in it fits *)
let contents_proved : (string -> A.loc -> ty -> bool) ref = ref (fun _ _ _ -> false)
(* (list[int] | None and list[int] | str: the member that it holds, the list by reference) *)
let list_member = function TList t -> t <> TAny && unboxable t = None | _ -> false
let with_lists (t : ty) = match t with
  | TOptional t -> list_member t
  | TUnion ts -> List.exists list_member ts && List.for_all (fun t -> list_member t || t = TNone || unboxable t = None) ts
  | _ -> false
(* The dicts and sets that an Any holds so: of keys whose hash and == are not the program's own, which typed code asks at other times than
   dynamic code (set(d) of a dict), and of values that the register VM reads by their types too *)
let held_table (t : ty) =
  let rec key = function
    | TInt | TFloat | TBool | TStr | TBytes | TNone -> true
    | TTuple ts -> List.for_all key ts
    | TClass c | TOptional (TClass c) ->
      let rec own (c : cls) = Dunders.find (TClass c) "__hash__" <> None || Dunders.find (TClass c) "__eq__" <> None || List.exists own c.subclasses in
      unboxable (TClass c) = None && not c.value && not (own c)
    | t -> num_union t in
  let rec value t = key t || (match t with
      | TByteArray -> true
      | TClass c | TOptional (TClass c) -> unboxable (TClass c) = None && not c.value
      | TTuple ts -> List.for_all (function TTuple _ as t -> value t | t -> key t || t = TByteArray) ts
      | TList (TInt | TFloat | TBool | TStr | TBytes | TClass _ as e) -> value e
      | t -> table_ t)
  and table_ = function
    | TDict (TStr, TAny) -> false
    | TDict (k, v) -> key k && value v
    | TSet e | TFrozenSet e -> key e
    | _ -> false in
  table_ t && table t
let held_as_it_is (e : expr) = (list_member e.ty || with_lists e.ty || held_tables && held_table e.ty) && !contents_proved !cur_mod e.loc e.ty

(* Whether the flow of types has seen a key that is no str put into a dict that the expression at a place of a module gives, or looked for in it *)
let other_keys : (string -> A.loc -> bool) ref = ref (fun _ _ -> false)

(* [e] stored where an Any is expected: boxed. *)
let rec to_any loc (e : expr) =
  (* (a number, a str, an object: the box is what an ordinary module makes too, for an exception's argument) *)
  if !typed_only && not (match e.ty with TInt | TFloat | TBool | TStr | TBytes | TNone -> true | TClass _ -> (match e.e with BoundMethod _ | TypeRef _ -> false | _ -> unboxable e.ty = None && not (Dynamic.is_enum_class (match e.ty with TClass c -> c | _ -> assert false))) | _ -> false) then
    error loc "a %s made into an Any" (ty_name e.ty);
  match (e.e, !one_box) with
  | Local v, Some (held, box, taken) when v == held -> incr taken; { e with e = Local box; ty = TAny }
  | _ ->
  if mixed_mod () then begin
    (* (a function that a name holds, or whose parameters have types, is never left: Anys.widen_at) *)
    let takes_types = match e.e, e.ty with
      | (Closure _ | FuncRef _ | BoundMethod _), TFunc (ps, _) -> List.exists (fun p -> p <> TAny && p <> TTupleOf TAny && p <> TDict (TStr, TAny)) ps
      | _, TFunc _ -> true
      | _ -> false in
    let error loc text = Printf.ksprintf (fun m -> if not (!left_now && not takes_types || Anys.is_left !Syntax.Diag.file loc m) then error loc "%s" m) text in
    if copied e.ty && not (fresh e || hinted_value e || held_as_it_is e) then error loc "a %s made into an Any would be copied" (ty_name e.ty);
    (match e.ty with
     | TDict (TStr, TAny) | TOptional (TDict (TStr, TAny)) when not (fresh e || hinted_value e) && !other_keys !cur_mod e.loc ->
       error loc "a dict[str, Any] made into an Any would be copied, as other keys are put into it"
     | _ -> ());
    match (e.e, e.ty) with
    (* (the star parameter's tuple in dynamic code: the box holds that one) *)
    | _, TTupleOf TAny -> ()
    (* (its identity: `is`, and a repr that leads back to it, see a new one each time) *)
    | _, (TTuple _ | TTupleOf _) when not (fresh e || hinted_value e) && plain_tuple e.ty && not !identity_asked -> tuples_made := true
    | _, (TTuple _ | TTupleOf _) when not (fresh e || hinted_value e) -> error loc "a %s made into an Any would be another object" (ty_name e.ty)
    (* (a zip() or an iter() that typed code made is a generator there: one that a name holds is made as dynamic code's) *)
    | (Local _ | Field _), TIter _ when not (hinted_value e) -> error loc "a %s made into an Any would be a generator" (ty_name e.ty)
    (* (what a hint gives is copied, as docs/differences.md says) *)
    | FuncRef f, TFunc _ when not (Hashtbl.mem mixed_mods f.fmod) -> ()
    | BoundMethod (_, m), TFunc _ when not (Hashtbl.mem mixed_mods m.mcls.cmod) -> ()
    | _, TFunc (_, r) when copied r ->
      error loc "a function of %s made into an Any" (ty_name e.ty);
      (match e.e with FuncRef f -> Anys.reach (Value f.name) | BoundMethod (_, m) -> Anys.reach (Called m.mname) | _ -> ())
    | FuncRef f, _ -> Anys.reach (Value f.name)
    | BoundMethod (_, m), _ -> Anys.reach (Called m.mname)
    | TypeRef (TClass c), _ -> Anys.reach (Value c.cname)
    (* (its parameters' names and defaults are known where it is made) *)
    | (Local _ | Field _ | Index _ | Call _ | CallValue _ | IfExp _ | Or _ | And _ | NotNone _ | UnionGet _), TFunc _ when not (hinted_value e) ->
      error loc "a %s made into an Any" (ty_name e.ty)
    (* (star parameters of Anys are what any call gives them) *)
    | Closure { fsig; _ }, _ when takes_anys fsig.params || !hinted_params fsig.params -> ()
    | Local v, _ when Hashtbl.mem any_defs v.vid || Hashtbl.mem hinted_defs v.vid -> ()
    | _, TFunc (ps, _) when List.exists (fun p -> p <> TAny) ps -> error loc "a function of %s made into an Any" (ty_name e.ty)
    | _ -> ()
  end;
  match (e.e, e.ty) with
  | _, TAny -> e
  (* a method as a value: the one dynamic code reads, equal to another read of it *)
  | BoundMethod (o, m), _ when dynamic_now () && unboxable o.ty = None ->
    (* (one behind a bridge, Decl.make_bridge, by the name that the program has for it) *)
    let name = if String.starts_with ~prefix:Hir.own_prefix m.mname then Option.value (Hashtbl.find_opt Syntax.Diag.shown_names m.mname) ~default:m.mname else m.mname in
    Builtin_facts.call (Dyn ("getattr:" ^ name)) TAny loc [ Builtin_facts.call_ AnyBox TAny o.loc [ o ] [ 0 ] ]
  (* an Any narrowed by isinstance, stored as Any again: its box as it is (a bool narrowed to int
     stays a bool, an object keeps its own class) *)
  | Call (Builtin { bk = AnyGet _; _ }, [ y ], _), _ -> y
  (* (1, [2, 3]) written in dynamic code: each part as it would be alone, a list made there a list[Any] and not one that holds ints alone *)
  | TupleLit xs, TTuple _ when mixed_mod () && List.exists (fun (x : expr) -> copied x.ty) xs ->
    to_any loc { e with e = TupleLit (List.map (to_any loc) xs); ty = TTuple (List.map (fun _ -> TAny) xs) }
  (* a typed list in dynamic code: one made here (str.split()'s) as a list[Any] of its elements, one that
     something else holds by reference *)
  | _, TList (TTuple ts) when dynamic_now () && List.for_all dyn_tuple_item ts && not (fresh e) -> Builtin_facts.call (Dyn "reflist") TAny loc [ e ]
  (* (made here, of typed tuples: a list[Any] of tuples of Anys, a copy (box_as) *)
  | _, TList (TTuple ts) when dynamic_now () && List.for_all dyn_tuple_item ts -> Builtin_facts.call_ AnyBox TAny e.loc [ e ] [ 0 ]
  | _, TList t when dynamic_now () && t <> TAny && unboxable t = None -> Builtin_facts.call (Dyn (if fresh e then "boxlist" else "reflist")) TAny loc [ e ]
  | _, t when dynamic_now () && with_lists t -> Builtin_facts.call (Dyn "reflist") TAny loc [ e ]
  (* a typed dict or set, or a list of them, whose type a hint gives: the one it is. (Of another its type is the compiler's
     guess, which what dynamic code puts in it may prove wrong.) *)
  | _, (TDict _ | TSet _ | TFrozenSet _ | TList (TDict _ | TSet _ | TFrozenSet _))
    when dynamic_now () && (match e.ty with TList t -> table t | t -> table t) && (hinted_value e || not (mixed_now ()) || held_as_it_is e) ->
    Builtin_facts.call (Dyn "reflist") TAny loc [ e ]
  (* a typed tuple in dynamic code: a tuple of Anys, each field boxed (box_as) *)
  | _, TTuple ts when dynamic_now () && List.for_all dyn_tuple_item ts -> Builtin_facts.call_ AnyBox TAny e.loc [ e ] [ 0 ]
  (* *args of dynamic code: the tuple it is *)
  | _, TTupleOf TAny when dynamic_now () -> Builtin_facts.call_ AnyBox TAny e.loc [ e ] [ 0 ]
  (* a function or a generator in dynamic code: an object, as it is *)
  | _, (TFunc _ | TGen _ | TIter _) when dynamic_now () -> Builtin_facts.call_ AnyBox TAny e.loc [ e ] [ 0 ]
  | _, (TVar n | TOptional (TVar n) | TUnion [ TVar n; TNone ]) when dynamic_now () && written_param n && unboxable e.ty <> None ->
    Type_args.(note_use boxed) loc n;
    Builtin_facts.call_ AnyBox TAny e.loc [ e ] [ 0 ]
  | _, t -> (
    match unboxable t with
    | Some why -> error loc "%s where Any is expected: %s" (ty_name t) why
    | None -> (
      let x = Builtin_facts.call_ AnyBox TAny e.loc [ e ] [ 0 ] in
      match (t, x.e) with
      | TClass c, Call (Builtin b, xs, order) when c.value ->
        let info = { b.info with balloc = Some (Printf.sprintf "puts a %s into a box, which allocates" c.cname) } in
        { x with e = Call (Builtin { b with info }, xs, order) }
      | _ -> x))

(* The types that to_any takes in dynamic code *)
let boxed_in_dynamic (t : ty) =
  match t with
  | TList (TTuple ts) when List.for_all dyn_tuple_item ts -> true
  | TList e -> unboxable e = None
  | TTuple ts when List.for_all dyn_tuple_item ts -> true
  | TFunc _ | TGen _ | TIter _ -> true
  | t -> table t || unboxable t = None

(* The standard modules that compute a name of an attribute, for what is not the program's: argparse does it for the
   namespace, which is its own unless the program gives it one (Flow_solve.gives_namespace), copy for what it copies (Flow_attributes.call_fn), dataclasses' functions
   for objects of decorated classes, which are not followed. tempfile and configparser only have parameters called dir and vars *)
let own_names = [ "argparse"; "copy"; "_dyn_dataclasses"; "tempfile"; "configparser" ]
(* (what the dict that vars(o) is does, the program does; so does what object.__setattr__(o, n, v) is) *)
let () = Anys.origin := (fun () -> if Stdmods.in_std_module () && !cur_mod <> "_dyn_vars" && !cur_mod <> "_dyn_attributes" then !cur_mod else "")

(* What a dynamic operation may reach that the compiler does not see (Anys.close) *)
let note_reach op (args : expr list) =
  (match String.index_opt op ':' with
   | Some i when String.starts_with ~prefix:"setattr:" op -> Hashtbl.replace Whose.given (String.sub op (i + 1) (String.length op - i - 1)) ()
   | _ -> (match op, args with "builtin:setattr", _ :: { e = Str n; _ } :: _ -> Hashtbl.replace Whose.given n () | _ -> ()));
  if Hashtbl.length mixed_mods > 0 then begin
    let after p = if String.starts_with ~prefix:p op then
        let n = String.sub op (String.length p) (String.length op - String.length p) in
        Some (List.hd (String.split_on_char '/' n))
      else None in
    let note r = Anys.reach r; Anys.reach (Called "__getattr__") in   (* (asked where the object has no such attribute) *)
    match (after "getattr:", after "setattr:", after "callmethod:") with
    | Some n, _, _ -> note (Read n)
    | _, Some n, _ -> note (Set n)
    | _, _, Some n ->
      note (Called n);
      (* (what the built-ins getattr() and setattr() do) *)
      (match n with "__getattribute__" -> note Any_read | "__setattr__" | "__delattr__" -> note Any_set | _ -> ())
    | _ -> (
      match (op, args) with
      | ("builtin:getattr" | "builtin:method_held"), _ :: { e = Str n; _ } :: _ -> note (Read n)
      | "builtin:type", _ -> Anys.reach Class_asked
      | "builtin:method_there", _ -> ()   (* (the call itself is noted) *)
      | "builtin:setattr", _ :: { e = Str n; _ } :: _ -> note (Set n)
      | ("getattr" | "builtin:getattr"), _ -> note Any_read
      | ("setattr" | "builtin:setattr"), _ -> note Any_set
      | "builtin:__put__", _ when !cur_mod = "_dyn_attributes" -> note Any_set
      | _ -> ())
  end

(* A dynamic operation on [args] (each boxed), of result type [ty]. *)
let dyn op ty loc (args : expr list) =
  if !typed_only then error loc "%s is known only when it runs" op;
  note_reach op args;
  Builtin_facts.call (Dyn op) ty loc (List.map (fun (a : expr) -> to_any a.loc a) args)

(* The same, its arguments evaluated in [order] (indices into [args]) *)
let dyn_ordered op ty loc (args : expr list) order =
  note_reach op args;
  Builtin_facts.call_ (Dyn op) ty loc (List.map (fun (a : expr) -> to_any a.loc a) args) order

(* The dynamic operations' names of Python's operators *)
let dyn_binop : Syntax.Ast.binop -> string = function
  | Add -> "add" | Sub -> "sub" | Mult -> "mul" | MatMult -> "matmul" | Div -> "truediv" | Mod -> "mod"
  | Pow -> "pow" | LShift -> "lshift" | RShift -> "rshift" | BitOr -> "or" | BitXor -> "xor"
  | BitAnd -> "and" | FloorDiv -> "floordiv"

let dyn_cmpop : Syntax.Ast.cmpop -> string = function
  | Eq -> "eq" | NotEq -> "ne" | Lt -> "lt" | LtE -> "le" | Gt -> "gt" | GtE -> "ge"
  | Is -> "is" | IsNot -> "isnot" | In -> "contains" | NotIn -> "notcontains"

(* Whether dynamic code uses one of these values: an Any among them, in a dynamic module *)
let dyn_any (xs : expr list) = dynamic_now () && List.exists (fun (x : expr) -> x.ty = TAny) xs

(* Set where a module checked as an ordinary one reads such an attribute: it is taken as dynamic code, none of its names an Any for that *)
let param_asked = ref false
(* A value of a type parameter without a bound whose attribute dynamic code reads (`self.key.compare_to(key)` of a `_Node[K, V]`):
   an Any, as what K stands for says what it has. Passes.boxed_params looks at the types that it stands for *)
let param_any (x : expr) = match (match x.ty with TOptional (TVar _ as t) | TUnion [ (TVar _ as t); TNone ] -> t | t -> t) with
  | TVar n when Hashtbl.mem marked_mods !cur_mod && not (dynamic_now ()) && not !typed_only && written_param n && not (Implicit.is_placeholder x.ty) ->
    param_asked := true;
    error x.loc "what a value of the type parameter %s has is known only when it runs" n
  | TVar n when dynamic_now () && written_param n && not (Implicit.is_placeholder x.ty) -> to_any x.loc x
  | _ -> x

(* The union int | float, whose arithmetic dynamic code has: what a name holds that the program gives ints and floats
   and nothing else. An int stays an int in it. The operations are dynamic code's on the two boxed (so the VM runs them as
   any other), the result read as the type it is known to have; the C++ calls snakehead::num's (Lexpr_values.number_operation).
   SNAKEHEAD_NUMBERS=0 is without it: such a name is an Any. *)
let numbers_kept = Sys.getenv_opt "SNAKEHEAD_NUMBERS" <> Some "0"
let number t = t = TInt || t = TFloat || num_union t
(* ... or None, whose use as a number is the TypeError that dynamic code raises *)
let number_or_none t = number t || (match t with TUnion ts -> List.length ts = 3 && List.for_all (fun t -> t = TNone || t = TInt || t = TFloat) ts | _ -> false)
let known_as ty (e : expr) = Builtin_facts.call (DynTo (ty, LKeep)) ty e.loc [ e ]
(* an operation of dynamic code on numbers, wherever it is written *)
let dyn_number op ty loc (args : expr list) = for_dynamic (fun () -> dyn op ty loc args)

(* An object of a plain class in dynamic code: an operator on it is its dunder method's *)
let dyn_object (x : expr) = dynamic_now () && (match x.ty with TClass _ -> unboxable x.ty = None | _ -> false)

(* In typed code, an object of a dynamic module's class: its operators are run as dynamic code's,
   their result an Any (a Fraction + an int) *)
let of_dynamic_class (x : expr) =
  not (dynamic_now ()) && (match x.ty with TClass c -> Hashtbl.mem dynamic_mods c.cmod && c.ckind = CKPlain && unboxable x.ty = None | _ -> false)

(* Whether dynamic code can run an operation on these typed values as Anys (one the types
   refuse, as CPython's TypeError when it runs): each can be boxed. *)
let dyn_boxable (xs : expr list) =
  dynamic_now () && List.for_all (fun (x : expr) -> match x.ty with TList _ | TTuple _ | TTupleOf _ -> dyn_tuple_item x.ty | TFunc _ | TGen _ | TIter _ -> true | t -> with_lists t || unboxable t = None) xs

(* Whether an Any made of a list, a dict or a set (or of a union with a list) holds the very one *)
let by_reference (x : expr) =
  dynamic_now () && (held_as_it_is x || hinted_value x && (list_member x.ty || with_lists x.ty || (match x.ty with TDict _ | TSet _ | TFrozenSet _ -> table x.ty | _ -> false)))

(* The class of dynamic code beside a typed module's Enum (Enum_twins), and the Enum of such a class *)
let twin_class (en : enum_) : cls option =
  if not (Enum_twins.has_twin en) then None
  else Hashtbl.fold (fun twin md acc ->
      if md <> en.emod then acc
      else match Option.bind (Hashtbl.find_opt Context.pctx.module_globals twin) (fun g -> Hashtbl.find_opt g en.ename) with
        | Some (Context.GClass c) -> Some c
        | _ -> acc) Enum_twins.mods None

let twin_enum (t : ty) : enum_ option =
  match t with
  | TClass c when Hashtbl.length Enum_twins.mods > 0 -> (
    match Hashtbl.find_opt Enum_twins.mods c.cmod with
    | Some md -> (
      match Option.bind (Hashtbl.find_opt Context.pctx.module_globals md) (fun g -> Hashtbl.find_opt g c.cname) with
      | Some (Context.GEnum en) -> Some en
      | _ -> None)
    | None -> None)
  | _ -> None

(* A member of a union an Any is read as: a type its value tells *)
let dyn_union_member (t : ty) =
  match t with
  | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TNone | TList TAny | TTupleOf TAny | TDict (TStr, TAny) -> true
  | TClass _ | TEnum _ -> unboxable t = None
  | _ -> false

(* An Any of dynamic code where a [target] is expected: read as one, checked when it runs. *)
let rec dyn_reads_as (t : ty) =
  match t with
  | TAny | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TList TAny | TTupleOf TAny | TDict (TStr, TAny) | TNone -> true
  | TOptional t -> dyn_reads_as t
  | TMaybe t -> dyn_reads_as (or_none t)
  | TList e -> dyn_reads_as e && (match held e with TList _ | TDict _ | TOptional _ -> false | _ -> true)   (* a copy *)
  (* a function or an iterator of dynamic code takes and gives Anys, which typed code would read as
     its own types' values *)
  | TFunc (ps, r) -> List.for_all (fun p -> p = TAny) ps && (r = TAny || r = TNone)
  | TIter t | TGen (t, _, _) -> t = TAny
  | TClass _ | TEnum _ | TTraceback -> unboxable t = None
  | TTuple ts -> List.for_all dyn_reads_as ts   (* a copy *)
  (* (it becomes the typed one, or a copy where that is only read: Semantic.Given) *)
  | TDict (k, v) -> table t && dyn_reads_as k && dyn_reads_as v
  | TSet e | TFrozenSet e -> table t && dyn_reads_as e
  | TUnion ts -> List.for_all dyn_union_member ts
  | _ -> false

(* Values that no copy tells apart: a deep copy leaves a field of them as it is *)
let rec immutable (t : ty) =
  match t with
  | TInt | TFloat | TBool | TStr | TNone | TBytes | TEnum _ | TFixed _ | TLiteral _ | TFunc _ | TType _ -> true
  | TTuple ts | TUnion ts -> List.for_all immutable ts
  | TTupleOf t | TOptional t | TMaybe t | TFrozenSet t -> immutable t
  | _ -> false

(* Whether copy.deepcopy copies a field of type [t]: dynamic code reads it and writes it back *)
let rec deep_copied (t : ty) =
  has_type_var t   (* not inferred yet *)
  || immutable t
  || match t with
     | TAny | TByteArray | TArray _ | TList TAny | TTupleOf TAny | TDict (TStr, TAny) -> true
     | TClass _ | TOptional (TClass _) -> unboxable t = None
     | TMaybe t -> deep_copied (or_none t)
     | TList e -> (match held e with TList _ | TDict _ | TOptional _ | TUnion _ -> false | _ -> dyn_reads_as e && deep_copied e)
     | TTuple ts -> List.for_all deep_copied ts
     | TUnion _ -> dyn_reads_as t
     | _ -> false

(* how that error begins (Dropped_hints.unreadable) *)
let any_unread = "an Any value of dynamic code"

(* An Any where a type is expected, and the test that narrows it (Unchecked too) *)
let any_place_text target = Printf.sprintf "an Any value where %s is expected" (ty_name target)
let any_test target =
  Printf.sprintf "isinstance(x, %s)" (match target with TList _ -> "list" | TDict _ -> "dict" | TClass c -> c.cname | t -> ty_name t)

let dyn_to loc ~target (e : expr) =
  (* a union: the value checked to be of one of its members' types first *)
  let e = match target with
    | TUnion ts when dyn_reads_as target ->
      let type_of t = mk (TypeRef (match t with TTupleOf _ -> TTuple [] | TEnum en -> TClass (Option.get (twin_class en)) | t -> t)) (TType t) loc in
      dyn "builtin:union" TAny loc (e :: mk (Str (ty_name target)) TStr loc :: List.map type_of ts)
    | _ -> e in
  if dyn_reads_as target then Builtin_facts.call (DynTo (target, if Syntax.Ast.in_loop_copy loc then LLoop else LKeep)) target loc [ e ]
  else if (match target with TFunc _ | TOptional (TFunc _) -> true | _ -> false) then
    error loc "a function held in an untyped name of dynamic code where %s is expected is not supported yet: it takes and gives Anys (write it there, as a lambda or as the name of a def with hints)" (ty_name target)
  else error loc "%s where %s is expected: only None, bool, int, float, str, lists of them, dict[str, Any] and objects of classes are converted (narrow it with isinstance)" any_unread (ty_name target)

let () = hinted_params := List.for_all (fun p -> p.pkind = Positional && p.pdefault = None && (p.pty = TAny || (hinted_var p.pvar && dyn_reads_as p.pty)))

(* The Literal value a constant expression is: an int, str or bool literal, -n, an Enum member,
   or a constant of one of them. *)
let rec lit_of_expr (e : expr) =
  match e.e with
  | Int n -> Some (TInt, LInt n)
  | Neg { e = Int n; _ } -> Some (TInt, LInt (Int64.neg n))
  | Str s -> Some (TStr, LStr s)
  | Bool v -> Some (TBool, LBool v)
  | EnumMember (en, k) -> Some (TEnum en, LEnum k)
  | Const k -> lit_of_expr k.kvalue
  | _ -> None

(* A NamedTuple's fields as a tuple (its as_tuple_, generated next to it): for unpacking it
   and where a tuple is expected. *)
let as_tuple (e : expr) =
  match e.ty with
  | TClass c ->
    let ts = List.map (fun f -> member_ty c f.fty) (generic_of c).fields in
    Builtin_facts.call_rt (Builtin_facts.runtime ~allocates:Builtin_facts.nothing (CFunc "as_tuple_")) (TTuple ts) e.loc [ e ]
  | _ -> invalid_arg "as_tuple"

(* Whether NamedTuple [c]'s fields are of types [ts] *)
let nt_fits c ts =
  let fs = List.map (fun f -> member_ty c f.fty) (generic_of c).fields in
  List.length fs = List.length ts && List.for_all2 equal_ty ts fs

(* In an inference run (Implicit): a value where a placeholder is expected, or of one. A result
   or a generator's element being inferred takes the value's type (joined with what it had:
   T | None, a common base class); a partial type is settled by it (the run starts over); a
   function value whose types are inferred, where a function type is expected, is checked for
   those argument types. *)
let rec same_container (a : ty) (b : ty) = match a, b with
  | TList _, TList _ | TSet _, TSet _ | TDict _, TDict _ -> true
  | TTuple xs, TTuple ys -> List.length xs = List.length ys && List.for_all2 (fun x y -> equal_ty x y || Implicit.is_placeholder x || Implicit.is_placeholder y || same_container x y) xs ys
  | TClass { origin = Some g; _ }, TClass { origin = Some h; _ } -> g == h
  | _ -> false
