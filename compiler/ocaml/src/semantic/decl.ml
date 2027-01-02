(* SPDX-License-Identifier: MIT *)
(* Declarations: what a module's definitions declare before any body is checked. Signatures, Enums, classes (bases,
   decorators, fields, methods, overrides, value structs), constants, what may run at import time (module_shape) and
   what __init__ must do first (init_shape). The checker passes what needs it: [const], a constant expression's value;
   [check_value], an Enum member's.

   It is made of the files below, each of which uses only those before it; functions, and the classes that are C++
   values, are declared here. *)

open Hir
open Context
open Types
include Decl_defaults
include Decl_signatures
include Decl_shapes
include Decl_classes
include Decl_fields
include Decl_members
include Decl_makers
module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast
module SW = Syntax.Ast_walk

let error = Syntax.Diag.error

(* A frozen dataclass whose objects may be held by value. Not a class of a dynamic module, whose
   names are Anys: they keep one object. (A typed module's goes into an Any in a box: snakehead::ValueBox)
   Nor one whose own __eq__ may answer False of an object and itself (Own_eq), nor one with a __ne__ written in it, which
   takes any object: a value has no box that keeps its class's methods. *)
let writes_ne (c : A.classdef) = List.exists (fun (s : A.stmt) -> match s.s with A.FunctionDef { fname = "__ne__"; _ } -> true | _ -> false) c.cbody
let may_be_value (c : cls) = c.frozen && c.base = None && not (Hashtbl.mem dynamic_mods c.cmod)

(* Value structs, decided first from the field annotations alone, before class_members types
   the fields and methods: `T | None` of a value struct is a union (std::variant), of a heap
   class an optional pointer (Types.union_ty), so the classes' annotations need to know which
   is which (a field `base: Reg | None` of a value struct Reg was a null pointer). A
   union with None is never a value, however it is held, so the annotations decide alone;
   value_structs decides again from the fields. *)
let early_value_structs menv classes =
  let fields = List.map (fun (cls, (c : A.classdef), _) ->
      if not (cls.frozen && cls.base = None) then (cls, [])
      else begin
        fctx.type_vars <- List.map (fun (t : A.type_param) -> t.tname) cls.tparams;
        fctx.type_bounds <- type_param_bounds menv cls.tparams;
        Fun.protect ~finally:(fun () -> fctx.type_vars <- []; fctx.type_bounds <- []) @@ fun () ->
        (cls, List.filter_map (fun (s : A.stmt) ->
             match s.s with
             | A.AnnAssign ({ desc = A.Name (n, _); _ }, ann, _, _)
               when wrapped_ann menv "ClassVar" ann = None && wrapped_ann menv "InitVar" ann = None
                    && (match ann.desc with S.Name "KW_ONLY" -> false | _ -> true) ->
               Some (n, (try ann_ty menv ann with Syntax.Diag.Error _ -> TAny))   (* class_members reports it *)
             | _ -> None) c.cbody)
      end) classes in
  List.iter2 (fun (cls, tys) (_, c, _) -> cls.value <- may_be_value cls && not (writes_ne c) && Own_eq.sure_of_itself c tys) fields classes;
  let changed = ref true in
  while !changed do
    changed := false;
    List.iter (fun (cls, tys) ->
        if cls.value && not (List.for_all (fun (_, t) -> is_value_ty t) tys) then (cls.value <- false; changed := true)) fields
  done

(* Value structs: frozen dataclasses of value fields (a fixed point: a field of another such
   class is a value only while that class stays one). *)
let value_structs classes =
  let changed = ref true in
  List.iter (fun (cls, c, _) -> cls.value <- may_be_value cls && not (writes_ne c) && Own_eq.sure_of_itself c (List.map (fun (f : field) -> (f.fname, f.fty)) cls.fields)) classes;
  while !changed do
    changed := false;
    List.iter (fun (cls, _, _) ->
        if cls.value && not (List.for_all (fun f -> is_value_ty f.fty) cls.fields) then (cls.value <- false; changed := true)) classes
  done
  (* the others (reference fields, a base class, type parameters) are heap objects whose fields
     the checker does not let anything assign *)

(* Two-phase construction (specification 4.2): every class with an __init__, its own or
   the one a dataclass generates, is allocated whole and then its __init__ runs as the member
   init_ on the finished object. The object has its final C++ dynamic type while __init__
   runs, so a method a subclass overrides, called from a base's __init__ (on self, through a
   function self is passed to, a closure or an implicit dunder call), runs the override, as
   CPython runs it. Not a value struct (an aggregate built with braces, which no class derives
   from and which has no __post_init__ yet), a TypedDict or a Protocol; a class with no
   __init__ of its own inherits its base's init_. *)
let two_phase_classes classes =
  (* a class's Self was made before its value struct was decided *)
  List.iter (fun ((cls : cls), _, _) -> Option.iter (fun (s : cls) -> s.value <- cls.value; s.frozen <- cls.frozen) cls.selfty) classes;
  List.iter (fun (cls, _, _) ->
      let kind_ok = match cls.ckind with CKPlain | CKNamedTuple -> true | CKTypedDict _ | CKProtocol | CKErased _ -> false in
      if kind_ok && (not cls.value) && (cls.dataclass || List.exists (fun m -> m.mname = "__init__") cls.methods) then
        cls.two_phase <- true) classes

(* A module function's parameters of a Protocol type, each a type parameter of its own bounded by
   the Protocol: the function is a template, which a call instantiates with the argument's class
   (static dispatch, no wrapper). Not for a generator or coroutine, nor a parameter with a
   default, nor one whose class the body asks (isinstance(x, C), a class pattern: the instances would
   be of different types there); those keep the Protocol type (a wrapper, Types.erase). *)
let protocol_params menv (f : A.funcdef) =
  if f.is_async || W.contains_yield f.body then f
  else begin
    let a = f.fargs in
    let nd = List.length a.defaults and n = List.length a.args in
    let extra = ref [] in
    let rec asks n (s : A.stmt) =
      List.exists (W.exists_expr (fun (e : A.expr) -> match e.desc with
          | A.Call ({ desc = A.Name ("isinstance", _); _ }, { desc = A.Name (m, _); _ } :: _, _) -> m = n
          | _ -> false)) (W.stmt_exprs s)
      || (match s.s with A.Match ({ desc = A.Name (m, _); _ }, _) -> m = n | A.FunctionDef f -> List.exists (asks n) f.body | _ -> false)
      || List.exists (List.exists (asks n)) (W.blocks s) in
    let args = List.mapi (fun i (x : A.arg) ->
        match x.annotation with
        | Some ({ desc = (S.Name pn | S.Subscript ({ desc = S.Name pn; _ }, _)); _ } as ann) when i < n - nd && not (List.exists (asks x.name) f.body) -> (
          let generic = match ann.desc with S.Name _ -> false | _ -> true in
          match Hashtbl.find_opt menv.globals pn with
          | Some (GClass p) when is_protocol p && generic = (p.tparams <> [])
                                 && not (generic && List.exists (fun (t : A.type_param) -> SW.exists_expr (fun (e : A.hint) -> e.desc = S.Name t.tname) ann) f.type_params) && not (Hashtbl.mem Types.dynamic_mods !cur_mod) && Types.traits_of menv.globals ann = Types.no_traits ->
            let p = if generic then (match ann_ty menv ann with TClass i -> i | _ -> p) else p in
            (* (a name for one Protocol in the whole program: two functions may ask for Source[int] and Source[str] by one name) *)
            let rec free k =
              let n = pn ^ "_" ^ x.name ^ (if k = 1 then "" else string_of_int k) in
              match Hashtbl.find_opt protocol_tvars n with Some q when q != p -> free (k + 1) | _ -> n in
            let tname = free 1 in
            Hashtbl.replace protocol_tvars tname p;
            extra := !extra @ [ { A.tname; tbound = Some ann; tloc = x.aloc } ];
            { x with annotation = Some { ann with desc = S.Name tname } }
          | _ -> x)
        | _ -> x) a.args in
    if !extra = [] then f else { f with fargs = { a with args }; type_params = f.type_params @ !extra }
  end

(* A standard module's function declared @cpp (Stdmods.externs): plain parameters, no generics,
   and a body that only says so (a docstring, `...`). Gives its facts. *)
let extern_shape loc (f : A.funcdef) (fn : func) d =
  if f.type_params <> [] || fn.generator <> None || f.is_async then error loc "a @cpp function is neither generic, a generator nor async";
  if List.exists (fun p -> p.pkind = VarArgs) fn.fsig.params || f.fargs.kwarg <> None then
    error loc "a @cpp function takes no *args or **kwargs";
  if not (List.for_all (fun (st : A.stmt) -> match st.s with A.Expr { desc = A.Constant (A.Str _ | A.Ellipsis); _ } -> true | _ -> false) f.body) then
    error loc "a @cpp function's body is `...` (its C++ is the runtime's)";
  Stdmods.cpp_info d

(* The module's functions, declared (their signatures). *)
let declare_functions menv ~const mod_name (ordered : A.stmt list) =
  List.filter_map (fun (s : A.stmt) ->
      match s.s with
      | A.FunctionDef f ->
        let f = protocol_params menv f in
        let cpp, decorators = split_cpp f.decorators in
        let claims = claims_of menv "function" decorators in
        (* mypy's errors *)
        Option.iter (fun l -> error l "@final cannot be used with non-method functions") claims.c_final;
        Option.iter (fun l -> error l "\"override\" used with a non-method") claims.c_override;
        let fsig = signature ~const ~loc:s.sloc menv f ~is_method:false in
        let fsig, generator = generator_of s.sloc f fsig in
        let fn = make_func ?fdoc:(W.docstring f.body) ?generator ?noalloc:claims.c_noalloc ?noraise:claims.c_noraise ~fmod:mod_name ~name:f.fname ~fsig ~floc:s.sloc f in
        Option.iter (fun d -> Hashtbl.replace Stdmods.externs (func_key fn) (extern_shape s.sloc f fn d)) cpp;
        Hashtbl.replace menv.globals f.fname (GFunc fn);
        Some fn
      | _ -> None) ordered

(* An Enum's methods: functions named Enum_method whose self is the member (a static or
   class method's without it). Gives them, and the class methods with their Enum (in a class
   method `cls` is the Enum). *)
let enum_functions menv ~const mod_name enum_methods =
  let class_methods = ref [] in
  let funcs = List.concat_map (fun ((en : enum_), ms) ->
      List.map (fun ((s : A.stmt), kind) ->
          let f = match s.s with A.FunctionDef f -> f | _ -> assert false in
          let self_ann = { S.desc = S.Name en.ename; loc = s.sloc } in
          let args = match (kind, f.fargs.args) with
            | "staticmethod", args -> args
            | "classmethod", _ :: rest -> rest
            | _, self :: rest -> { self with A.annotation = Some self_ann } :: rest
            | _, [] -> assert false in
          let own = match f.fname with "__str__" -> "str_" | "__repr__" -> "repr_" | n -> n in
          let f' = { f with fname = en.ename ^ "_" ^ own; fargs = { f.fargs with args }; decorators = [] } in
          if W.contains_yield f.body then error s.sloc "generator methods are not supported yet";
          if Hashtbl.mem menv.globals f'.fname then error s.sloc "%s.%s would clash with the name %s" en.ename f.fname f'.fname;
          let fsig = signature ~const ~loc:s.sloc menv f' ~is_method:false in
          let fcname = Names.join (Names.cpp en.ename) own in
          let fn = make_func ?fdoc:(W.docstring f.body) ~fcname ~fmod:mod_name ~name:f'.fname ~fsig ~floc:s.sloc f' in
          (match (kind, f.fname) with
           | _, "__str__" -> en.estr <- Some fn
           | _, "__repr__" -> en.erepr <- Some fn
           | ("staticmethod" | "classmethod"), _ -> en.estatics <- en.estatics @ [ f.fname ]
           | "property", _ -> en.eprops <- en.eprops @ [ f.fname ]
           | _ -> ());
          if kind = "classmethod" then class_methods := (fn, en) :: !class_methods;
          if not (List.mem f.fname [ "__str__"; "__repr__" ]) then en.emethods <- en.emethods @ [ (f.fname, fn) ];
          fn) ms) enum_methods in
  (funcs, !class_methods)

(* The generator functions of generator and async methods (declare_method): self first. *)
let generator_method_functions menv ~const mod_name gen_methods =
  List.map (fun (cls, (s : A.stmt), (f : A.funcdef), gname) ->
      (* of a generic class: a generic generator of the class's type parameters (Box[T]'s
         items(self) is Box_items[T](self: Box[T])) *)
      let cname = { S.desc = S.Name cls.cname; loc = s.sloc } in
      let self_ann = match cls.tparams with
        | [] -> cname
        | tps ->
          let names = List.map (fun (t : A.type_param) -> S.mk (S.Name t.tname) s.sloc) tps in
          S.mk (S.Subscript (cname, (match names with [ n ] -> n | ns -> S.mk (S.Tuple ns) s.sloc))) s.sloc in
      let bound k = List.exists (fun (d : A.expr) -> A.is_name k d) f.decorators in
      let args = match f.fargs.args with
        | args when bound "staticmethod" -> args
        | self :: rest ->
          { self with A.annotation = Some self_ann; name = (if bound "classmethod" then Hidden.class_object else self.name) } :: rest
        | [] -> error s.sloc "a method needs self" in
      let f' = { f with fname = gname; fargs = { f.fargs with args }; decorators = []; type_params = cls.tparams @ f.type_params } in
      if Hashtbl.mem menv.globals gname then error s.sloc "%s.%s would clash with the name %s" cls.cname f.fname gname;
      let saved = fctx.self_of in
      fctx.self_of <- Some cls;
      let fsig = Fun.protect ~finally:(fun () -> fctx.self_of <- saved) (fun () -> signature ~const ~loc:s.sloc menv f' ~is_method:false) in
      (* its self is a Self where the method names one *)
      let fsig = match fsig.params with
        | p :: rest when signature_names_self fsig && not (bound "staticmethod") ->
          let ty = TClass (self_class cls) in
          { fsig with params = { p with pty = ty; pvar = new_var p.pname ty } :: rest }
        | _ -> fsig in
      let fsig, generator = generator_of s.sloc f' fsig in
      let fcname = Names.join (Names.cpp cls.cname) f.fname in
      let fn = make_func ?fdoc:(W.docstring f.body) ?generator ~fcname ~fmod:mod_name ~name:gname ~fsig ~floc:s.sloc f' in
      Hashtbl.replace menv.globals gname (GFunc fn);
      fn) gen_methods

(* The overloads of the module's functions: each @overload def before its implementation (the
   last def of the name, which the module's own definitions hold), its signature read with its
   `...` defaults as defaults, and checked against the implementation's (overload_signature). *)
let declare_overloads menv ~const (body : A.stmt list) =
  let last = Hashtbl.create 8 in
  List.iter (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> Hashtbl.replace last f.fname s | _ -> ()) body;
  List.iter (fun (s : A.stmt) ->
      match s.s with
      | A.FunctionDef f when List.exists is_overload_dec f.decorators -> (
        if Hashtbl.find_opt menv.globals "overload" <> Some (GTyping "overload") then
          error s.sloc "@overload needs `from typing import overload`";
        let impl_stmt = Hashtbl.find last f.fname in
        (match impl_stmt.s with
         | A.FunctionDef g when List.exists is_overload_dec g.decorators ->
           error impl_stmt.sloc "the overloads of %s need an implementation: a def of it without @overload after them" f.fname
         | _ -> ());
        match Hashtbl.find_opt menv.globals f.fname with
        | Some (GFunc fn) when fn.fast != f && fn.fmod = !cur_mod ->
          if f.type_params <> [] || fn.fast.type_params <> [] then error s.sloc "generic overloads are not supported yet";
          if fn.generator <> None then error s.sloc "overloads of a generator or coroutine are not supported yet";
          if f.is_async then error s.sloc "async overloads are not supported";
          let sg = overload_signature menv ~const ~is_method:false s f fn.fsig in
          let k = func_key fn in
          Hashtbl.replace overloads k ((match Hashtbl.find_opt overloads k with Some l -> l | None -> []) @ [ (sg, s.sloc) ])
        | _ -> ())
      | _ -> ()) body
