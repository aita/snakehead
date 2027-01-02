(* SPDX-License-Identifier: MIT *)
(* Declarations (Decl): the fields of dataclasses, and of the others that a class's body declares. *)

open Hir
open Context
open Types
open Decl_defaults
module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast

let error = Syntax.Diag.error

(* -- dataclass fields ------------------------------------------------------------- *)

let typing_name menv n = Hashtbl.find_opt menv.globals n = Some (GTyping n)

(* The T of ClassVar[T] or InitVar[T] ([what]) *)
let wrapped_ann menv what (ann : S.expr) =
  match ann.desc with
  | S.Subscript ({ desc = S.Name n; _ }, t) when n = what && typing_name menv what -> Some t
  | S.Name n when n = what && typing_name menv what -> error ann.loc "%s needs its type: %s[int]" what what
  | _ -> None

(* A constant default or factory value as written: a literal, a container of them. *)
let literal_value (e : A.expr) =
  let pure = W.pure_expr ~cast:(fun n -> fixed_of_name n <> None) in
  match e.desc with
  | A.List xs | A.Set xs | A.Tuple xs -> List.for_all pure xs
  | A.Dict (ks, vs) -> List.for_all (function Some k -> pure k | None -> false) ks && List.for_all pure vs
  | _ -> pure e

(* What a default_factory makes a new value with, as an expression checked where the value is
   needed (Check_classes.fill_factories): [] for list, {} for dict, an empty set for set, a call without
   arguments of a class or a function, a lambda's body. *)
let factory_expr (v : A.expr) : A.expr =
  let mk d = A.mk d v.loc in
  match v.desc with
  | A.Name ("list", _) -> mk (A.List [])
  | A.Name ("dict", _) -> mk (A.Dict ([], []))
  | A.Name ("set", _) -> mk (A.Set [])
  | A.Name _ -> mk (A.Call (v, [], []))
  | A.Lambda (a, body) ->
    if a.args <> [] || a.posonlyargs <> [] || a.kwonlyargs <> [] || a.vararg <> None || a.kwarg <> None then
      error v.loc "a default_factory takes no arguments";
    if W.exists_expr (fun e -> match e.desc with
        | A.Comp _ | A.Lambda _ | A.NamedExpr _ -> true
        | _ -> false) body then
      error body.loc "a default_factory lambda with a comprehension, a lambda or := inside is not supported yet";
    body
  | _ -> error v.loc "a default_factory must be list, dict, set, a class, a function or a lambda"

(* A dataclass field [f] of type [ty] with its default [d]: a constant, or field(...) with its
   options; [kw_default]: keyword-only unless field() says otherwise (kw_only=True on the
   class, or after KW_ONLY). *)
let dc_field menv ~const ~kw_default ?(written = true) ?(tags = []) (f : string) (loc : A.loc) ty ~initvar ?hint (d : A.expr option) : field =
  let init = ref true and repr = ref true and compare = ref true and hash = ref None and kw = ref kw_default in
  let factory = ref None and default = ref None and meta = ref [] in
  let set_default (v : A.expr) =
    (match v.desc with
     | A.List _ | A.Dict _ | A.Set _ ->
       let k = match v.desc with A.List _ -> "list" | A.Dict _ -> "dict" | _ -> "set" in
       error v.loc "mutable default %s for field %s is not allowed: use default_factory" k f
     | _ when not (const_shape v) ->
       error v.loc "the default of field %s must be a constant: literals, names of constants, operators on them, or a tuple of them (default_factory for others)" f
     | _ -> ());
    in_field_default := true;
    let x = Fun.protect ~finally:(fun () -> in_field_default := false) (fun () -> at_def_time (fun () -> const menv v)) in
    default := Some (into ?who:(if written then None else Some (Attr f)) ?hint written (fun () -> expect_ty v.loc ~target:ty x)) in
  (match d with
   | None -> ()
   | Some { desc = A.Call ({ desc = A.Name ("field", _); _ }, args, kws); loc = cl } when typing_name menv "field" ->
     if args <> [] then error cl "field() takes keyword arguments only";
     List.iter (fun (k : A.keyword) ->
         let flag () = match k.value.desc with
           | A.Constant (A.Bool b) -> b
           | _ -> error k.value.loc "field(%s=...) takes True or False" (Option.value k.arg ~default:"**") in
         match k.arg with
         | Some "default" -> set_default k.value
         | Some "default_factory" -> factory := Some (factory_expr k.value)
         | Some "init" -> init := flag ()
         | Some "repr" -> repr := flag ()
         | Some "compare" -> compare := flag ()
         | Some "kw_only" -> kw := flag ()
         | Some "hash" -> (match k.value.desc with A.Constant A.None_ -> hash := None | _ -> hash := Some (flag ()))
         | Some "metadata" -> (
           (* a dict literal of str keys and constant values (N5), resolved by the checker *)
           match k.value.desc with
           | A.Dict (ks, vs) ->
             List.iter2 (fun (key : A.expr option) v ->
                 match key with
                 | Some { desc = A.Constant (A.Str n); _ } ->
                   if List.mem_assoc n !meta then error k.value.loc "metadata key %S is given twice" n;
                   meta := !meta @ [ (n, v) ]
                 | Some kx -> error kx.loc "field(metadata=...) takes a dict literal whose keys are str literals"
                 | None -> error k.value.loc "** in field(metadata=...) is not supported") ks vs
           | _ -> error k.value.loc "field(metadata=...) takes a dict literal of constants: {'doc': '...'}")
         | Some a -> error k.kloc "field(%s=...) is not supported" a
         | None -> error k.kloc "** arguments are not supported") kws;
     if !default <> None && !factory <> None then error cl "cannot specify both default and default_factory (CPython raises ValueError)"
   | Some v -> set_default v);
  if initvar && (!factory <> None || not !init) then error loc "an InitVar takes a plain default only";
  (* a field outside __init__ is made by the constructor: from a default, or a factory that only
     builds a literal (which neither raises nor runs code); without either, by __post_init__ (Defassign.check_post_init) *)
  if not !init then begin
    match !factory with
    | Some fx when not (literal_value fx) ->
      error fx.loc "a field outside __init__ (init=False) made by a default_factory other than a literal (list, dict, set, a lambda giving a literal) is not supported yet"
    | _ -> ()
  end;
  { fname = f; fty = ty; fdefault = !default; floc = loc;
    fopts = { finit = !init; frepr = !repr; fcompare = !compare; fhash = !hash; fkw_only = !kw; ffactory = !factory;
              ffactory_x = None; finitvar = initvar; ftags_src = tags; ftags = []; fmeta_src = !meta; fmeta = [] } }

(* Whether a class above [cls] has [f] as a field already, which it declares (`f: T` in its body): the one
   member serves both *)
let declared_above (cls : cls) (f : field) =
  match Option.bind cls.base (fun b -> find_field b f.fname) with
  | None -> false
  | Some g ->
    if not (equal_ty f.fty g.fty) then
      error f.floc "field %s redefines a base class's field of type %s with type %s: not supported" f.fname (ty_name g.fty) (ty_name f.fty);
    true

(* A dataclass's fields as CPython collects them ([own]: those its body declares): the nearest
   dataclass above it first (a field redefined keeps its place), then the new ones; its C++
   members are only the new ones (a redefined field stays the base's member). *)
let dc_fields_of (cls : cls) (own : field list) =
  let rec base_dc (k : cls option) =
    match k with
    | None -> None
    | Some b when b.cbuiltin -> None
    | Some b when b.chost <> None -> error cls.cloc "a dataclass deriving from a host class is not supported yet"
    | Some b when b.dataclass -> Some b
    | Some b ->
      if List.exists (fun m -> m.mname = "__init__") b.methods then
        error cls.cloc "%s derives from %s, whose __init__ the __init__ @dataclass generates does not call (its fields would be missing): not supported"
          cls.cname b.cname;
      base_dc b.base in
  let bdc = base_dc cls.base in
  (match bdc with
   | Some b when b.frozen && not cls.frozen -> error cls.cloc "cannot inherit non-frozen dataclass from a frozen one (CPython raises TypeError)"
   | Some b when cls.frozen && not b.frozen -> error cls.cloc "cannot inherit frozen dataclass from a non-frozen one (CPython raises TypeError)"
   | _ -> ());
  if cls.frozen && cls.base <> None && not (Option.get cls.base).cbuiltin then
    error cls.cloc "a frozen dataclass deriving from a class is not supported yet (a frozen dataclass is a C++ value struct)";
  let inherited = match bdc with Some b -> b.dfields | None -> [] in
  let redefined (f : field) = List.exists (fun (g : field) -> g.fname = f.fname) inherited in
  let dfields =
    List.map (fun (g : field) ->
        match List.find_opt (fun (f : field) -> f.fname = g.fname) own with
        | Some f ->
          if f.fopts.finitvar <> g.fopts.finitvar then
            error f.floc "%s redefines the %s %s of a base class as %s" f.fname (if g.fopts.finitvar then "InitVar" else "field") f.fname
              (if f.fopts.finitvar then "an InitVar" else "a field");
          if not (equal_ty f.fty g.fty) then
            error f.floc "field %s redefines a base class's field of type %s with type %s: not supported" f.fname (ty_name g.fty) (ty_name f.fty);
          f
        | None -> g) inherited
    @ List.filter (fun f -> not (redefined f)) own in
  cls.dfields <- dfields;
  cls.fields <- List.filter (fun (f : field) -> not f.fopts.finitvar && not (redefined f) && not (declared_above cls f)) own;
  List.iter (fun (k : const) ->
      if List.exists (fun (f : field) -> f.fname = k.kname) dfields then error k.kvalue.loc "%s is both a ClassVar and a field" k.kname) cls.classvars;
  List.iter (fun (f : field) ->
      match Option.bind cls.base (fun b -> const_owner b f.fname) with
      | Some o -> error f.floc "the field %s of %s has the name of a constant of the class %s: not supported yet" f.fname cls.cname o.cname
      | None -> ()) dfields;
  List.iter (fun (n, _) -> if List.exists (fun (f : field) -> f.fname = n) dfields then error cls.cloc "%s is both a constant of the class %s and a field" n cls.cname) cls.moved;
  (* CPython's rule for the positional parameters of the generated __init__ *)
  let seen = ref None in
  List.iter (fun (f : field) ->
      if f.fopts.finit && not f.fopts.fkw_only then
        if f.fdefault <> None || f.fopts.ffactory <> None then seen := Some f
        else
          match !seen with
          | Some d ->
            error (if List.memq f own then f.floc else cls.cloc) "non-default argument '%s' follows default argument '%s' (CPython raises TypeError)"
              f.fname d.fname
          | None -> ()) dfields;
  (* __post_init__ takes the InitVars, in order *)
  let initvars = List.filter (fun (f : field) -> f.fopts.finitvar) dfields in
  match find_method cls "__post_init__" with
  | Some m ->
    let at = if m.mcls == cls then m.mloc else cls.cloc in
    if List.length m.msig.params <> List.length initvars
    || not (List.for_all2 (fun p (f : field) -> equal_ty p.pty f.fty) m.msig.params initvars) then begin
      if initvars = [] then error at "__post_init__ must be `def __post_init__(self) -> None`"
      else
        error at "__post_init__ must take the InitVars: `def __post_init__(self, %s) -> None`"
          (String.concat ", " (List.map (fun (f : field) -> f.fname ^ ": " ^ ty_name f.fty) initvars))
    end
  | None -> ()

(* The method record of the __init__ a dataclass generates (Hir.cls.dinit): no body, never
   lowered; super().__init__(...) of a subclass calls it. *)
let dc_init_meth (cls : cls) =
  let no_args = { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
  { mname = "__init__"; mcls = cls; msig = { params = dc_init_params cls; ret = TNone }; mbody = []; mloc = cls.cloc; mdoc = None;
    mast = { A.fname = "__init__"; fargs = no_args; body = []; decorators = []; returns = None; type_params = []; is_async = false };
    mraises = []; mfails = false; mvirtual = false; moverrides = []; mnoalloc = None; mnoraise = None; munsafe = None; mhost = None; mmono = [] }

(* The default __str__ and __format__ of [cls] (Hir.cls.dstr, dfmt), as object's: __str__ and
   __repr__ (and __format__) are one family of virtual methods on the class that first defines
   one of them. A class gets the default __str__ where it is the first to define __repr__
   (or to generate one) and has no __str__ above; the default __format__ where it is the first to
   define any of them and defines no __format__. A class deriving from a built-in (an exception,
   whose __str__ is BaseException's) or a host class, a frozen dataclass (a value struct, which
   has no virtual methods), a NamedTuple, a TypedDict and a Protocol get neither. *)
let text_defaults (cls : cls) =
  let own n = List.exists (fun m -> m.mname = n) cls.methods in
  let repr_text (k : cls) = List.exists (fun m -> m.mname = "__repr__") k.methods || (k.dataclass && k.drepr) in
  let text (k : cls) = repr_text k || List.exists (fun m -> List.mem m.mname [ "__str__"; "__format__" ]) k.methods in
  let rec above (b : cls option) = match b with
    | Some (k : cls) when k.cbuiltin || k.chost <> None -> None
    | Some k -> Option.map (fun ks -> k :: ks) (above k.base)
    | None -> Some [] in
  let eligible = cls.ckind = CKPlain && not (cls.dataclass && cls.frozen) && cls.chost = None && not cls.cbuiltin in
  match above cls.base with
  | Some ups when eligible ->
    let made name params =
      let no_args = { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
      { mname = name; mcls = cls; msig = { params; ret = TStr }; mbody = []; mloc = cls.cloc; mdoc = None;
        mast = { A.fname = name; fargs = no_args; body = []; decorators = []; returns = None; type_params = []; is_async = false };
        mraises = []; mfails = false; mvirtual = false; moverrides = []; mnoalloc = None; mnoraise = None; munsafe = None; mhost = None; mmono = [] } in
    if repr_text cls && (not (own "__str__")) && not (List.exists (fun k -> repr_text k || find_method k "__str__" <> None) ups) then
      cls.dstr <- Some (made "__str__" []);
    if text cls && (not (own "__format__")) && not (List.exists text ups) then
      cls.dfmt <- Some (made "__format__" [ { pname = "spec"; pty = TStr; pdefault = None; pvar = new_var "spec" TStr; pkind = Positional } ])
  | _ -> ()

(* A field that an ordinary class declares, `x: T`, has no value until an object is given one: a read of it does not
   find what a class of the chain has under that name, as CPython's does. So a name is not both, in one class or in
   one and another above it. *)
let no_declared_twice (cls : cls) =
  let is_declared f = List.memq f !Class_consts.declared in
  let above = Option.map generic_of cls.base in
  let meth (k : cls) n = Option.map (fun (m : meth) -> ((if is_property m then "a property" else "a method"), m.mcls)) (find_method k n) in
  let const (k : cls) n = Option.map (fun o -> ("a constant", o)) (const_owner k n) in
  let first fs = List.find_map (fun f -> f ()) fs in
  let of_exception n =
    let one c = subclass cls (Exceptions.find c) in
    match n with
    | "args" -> subclass cls Exceptions.base_exc
    | "code" -> one "SystemExit"
    | "value" -> one "StopIteration"
    | "errno" | "strerror" | "filename" | "filename2" | "winerror" -> one "OSError"
    | "encoding" | "object" | "start" | "end" | "reason" -> one "UnicodeDecodeError" || one "UnicodeEncodeError"
    | _ -> false in
  List.iter (fun (f : field) ->
      if is_declared f then
        match first [ (fun () -> const cls f.fname); (fun () -> meth cls f.fname) ] with
        | Some (what, (o : cls)) ->
          error f.floc "%s declares the field %s, which is %s of the class %s: not supported yet (leave the declaration out, or rename one)" cls.cname f.fname what o.cname
        | None ->
          if of_exception f.fname then
            error f.floc "%s declares the field %s, which the exception has already: not supported yet (leave the declaration out, or rename it)" cls.cname f.fname) cls.fields;
  let bound = List.map (fun (k : const) -> (k.kname, "a constant", k.kvalue.loc)) cls.classvars
              @ List.map (fun (n, _) -> (n, "a constant", cls.cloc)) cls.moved
              @ List.map (fun (m : meth) -> (m.mname, (if is_property m then "a property" else "a method"), m.mloc)) cls.methods in
  Option.iter (fun b ->
      List.iter (fun (n, what, loc) ->
          match find_field b n with
          | Some f when is_declared f ->
            error loc "%s is %s of the class %s, and %s declares it as a field, which has no value of a class yet: not supported (give it a value there, or leave the declaration out)"
              n what cls.cname (match field_owner b n with Some o -> o.cname | None -> b.cname)
          | _ -> ()) bound) above

(* A class that writes an __eq__ and no __hash__ has none, though a class above it has one (CPython sets its
   __hash__ to None): it gets one that says so. *)
let with_no_hash (cls : cls) (c : A.classdef) =
  let defines n = List.find_opt (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef f -> f.fname = n
      | A.Assign (ts, _) -> List.exists (fun (t : A.expr) -> A.is_name n t) ts
      | _ -> false) c.cbody in
  let above = match Option.bind cls.base (fun b -> find_method b "__hash__") with
    | Some m -> m.mcls.chost = None && not m.mcls.cbuiltin
    | None -> false in
  match defines "__eq__", defines "__hash__" with
  | Some { s = A.FunctionDef eq; sloc }, None when above && cls.ckind = CKPlain && not cls.dhash && not (dynamic_now ()) -> (
    match eq.fargs.posonlyargs @ eq.fargs.args with
    | self :: _ :: _ ->
      let e d = A.mk d sloc and st d = { A.s = d; sloc } in
      let raised = e (A.Call (e (A.Name (Hidden.builtin "TypeError", A.Made)), [ e (A.Constant (A.Str (Printf.sprintf "unhashable type: '%s'" c.cname))) ], [])) in
      let fargs = { eq.fargs with posonlyargs = []; args = [ { self with annotation = None } ] } in
      let hash = st (A.FunctionDef { eq with fname = "__hash__"; fargs; returns = Some (S.mk (S.Name "int") sloc); body = [ st (A.Raise (Some raised, None)) ]; decorators = [] }) in
      { c with cbody = c.cbody @ [ hash ] }
    | _ -> c)
  | _ -> c

(* Whether [n] is a private member of a standard module's class that CPython's class has not (Private_names) *)
let is_ours md cname n =
  Stdmods.is_std_module md
  && match List.assoc_opt (md, cname) Private_names.names with
  | Some (methods, fields) -> List.mem n (String.split_on_char ' ' methods) || List.mem n (String.split_on_char ' ' fields)
  | None -> false
let () = Syntax.Own_member.is_ours := is_ours
let ours_somewhere : (string, unit) Hashtbl.t Lazy.t = lazy (
  let t = Hashtbl.create 1024 in
  List.iter (fun (_, (methods, fields)) -> List.iter (fun n -> Hashtbl.replace t n ()) (String.split_on_char ' ' methods @ String.split_on_char ' ' fields)) Private_names.names;
  t)

(* Notes [x], a member that the class [cls] of a program gives itself, where a class above it has one of that name that is ours
   alone: the program is loaded again, with a name of its own for it (Syntax.Own_member) *)
let private_clash (cls : cls) x =
  if W.is_private x && not (Stdmods.in_std_module ())
     && List.exists (fun (c : cls) -> let g = generic_of c in is_ours g.cmod g.cname x) (strict_ancestors cls)
     (* (a file of stdlib/ may be the program itself, by a path from the current directory) *)
     && not (Stdmods.in_dir (Filename.concat (Sys.getcwd ()) !Syntax.Diag.file)) then Syntax.Own_member.meet x

(* The class statement [c] of [cls], whose methods override those above it by the name as written, where such a name is another
   class's own and here one that CPython has (queue.Queue._put) *)
let shared_names (cls : cls) (c : A.classdef) =
  if Hashtbl.length Syntax.Own_member.names = 0 then c else
  let name n = match cls.base with
    | Some b when Syntax.Own_member.is_own n && not (List.exists (fun (k : cls) -> plain_method_ k n <> None) [ b ]) && find_method b n <> None ->
      Syntax.Own_member.unmarked n
    | _ -> n in
  { c with cbody = List.map (fun (s : A.stmt) -> match s.s with
        | A.FunctionDef f -> { s with s = A.FunctionDef { f with fname = name f.fname } }
        | _ -> s) c.cbody }

(* The same for what the class statement [c] of [cls] gives it: its methods, its body's names, and what its methods store in their
   own object *)
let private_clashes (cls : cls) (c : A.classdef) =
  if cls.base <> None then begin
    let rec store self (t : A.expr) = match t.desc with
      | A.Attribute ({ desc = A.Name (n, _); _ }, x) when Some n = self -> private_clash cls x
      | A.Tuple ts | A.List ts -> List.iter (store self) ts
      | A.Starred t -> store self t
      | _ -> () in
    let rec inside self (s : A.stmt) =
      (match s.s with
       | A.Assign (ts, _) -> List.iter (store self) ts
       | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) | A.For (t, _, _, _) -> store self t
       | A.With (items, _) -> List.iter (fun (it : A.withitem) -> Option.iter (store self) it.optional_vars) items
       | A.FunctionDef f when not (List.exists (fun (a : A.arg) -> Some a.name = self) (f.fargs.posonlyargs @ f.fargs.args @ f.fargs.kwonlyargs)) ->
         List.iter (inside self) f.body
       | _ -> ());
      List.iter (List.iter (inside self)) (W.blocks s) in
    let rec bound (t : A.expr) = match t.desc with
      | A.Name (x, _) -> private_clash cls x
      | A.Tuple ts | A.List ts -> List.iter bound ts
      | _ -> () in
    List.iter (fun (s : A.stmt) ->
        match s.s with
        | A.FunctionDef f ->
          if Syntax.Ctxmgr.source_name f.fname s.sloc.line = None then private_clash cls f.fname;
          (match f.fargs.posonlyargs @ f.fargs.args with
           | first :: _ -> List.iter (inside (Some first.name)) f.body
           | [] -> ())
        | A.Assign (ts, _) -> List.iter bound ts
        | A.AnnAssign (t, _, _, _) -> bound t
        | _ -> ()) c.cbody;
    Hashtbl.iter (fun (file, k, x) _ -> if file = !Syntax.Diag.file && k = cls.cname then private_clash cls x) Dynamic.attr_places
  end
