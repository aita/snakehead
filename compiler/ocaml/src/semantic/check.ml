(* SPDX-License-Identifier: MIT *)
(* The checker (specification 3, 4.1, 7.2): declares the module's classes,
   functions and constants, checks every body against the annotations with
   inference of locals (one type per variable), and produces the HIR. Only what
   is reachable from the program's roots is checked (closed world): `main`, or,
   for a module a host drives, its public names. Host APIs come from stubs.

   This file holds the module driver (check_module): the order of a module's definitions, its initialisation and
   the modules of an import cycle. Bodies are checked by the parts that Check_base lists. What they build on:
   Context (the scope and the checker's state), Types, Narrow, Builtins (the builtins' facts), Format_parse,
   Decl (declarations) and Stubs. *)

open Hir
open Context
open Types
open Builtins
open Decl
open Check_base
open Check_tools
open Check_bodies
open Check_names
open Check_comprehensions
open Check_inferred
open Check_generics
open Check_classes
module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast
module Lower = H1.Lower

(* The two ways back to the whole (Check_base) *)
let () =
  Check_base.expr_checker := Check_expr.any_expr;
  Check_base.stmt_checker := Check_stmt.any_stmt

(* A constant expression (folded from literals and other constants). *)
let const_expr menv (e : A.expr) : expr =
  let fs = make_scope menv ~self_cls:None ~ret:TNone ~in_init:false ~gen_elt:None [] [] in
  match W.float_special e with
  | Some f -> mk (Float (f, "")) TFloat e.loc
  | None ->
    if not (Decl.const_shape e) then error e.loc "a module constant must be a constant expression";
    check_expr fs e

(* The Annotated extras and the metadata of the classes' dataclass fields as constants (
   N5): a literal, an Enum member, or (an extra only) a value struct of constants; a metadata
   value is boxed as Any, so it is a literal (an Enum member or a value struct in an Any is step
   2). A value struct's arguments have its fields' types exactly: CPython stores 0 in a float
   field as the int 0, which compiled code would hold as 0.0. *)
let resolve_tags menv classes =
  let rec value ~meta (e : A.expr) : tagv =
    let lit (x : expr) =
      let rec of_x (x : expr) =
        match x.e with
        | Int n -> TagInt n
        | Neg { e = Int n; _ } -> TagInt (Int64.neg n)
        | Float (f, t) -> TagFloat (f, t)
        | Neg { e = Float (f, t); _ } -> TagFloat (-.f, if t = "" then "" else "-" ^ t)
        | Bool b -> TagBool b
        | Str s -> TagStr s
        | None_ -> TagNone
        | EnumMember (en, k) ->
          if meta then error e.loc "an Enum member as a metadata value is not supported yet (it would be boxed as Any: reflection's step 2)";
          TagEnum (en, k)
        | Const k -> of_x k.kvalue
        | Widen y -> of_x y
        | _ -> error e.loc "%s must be a constant (a literal%s): N5" (if meta then "a metadata value" else "an Annotated extra")
                 (if meta then "" else ", an Enum member, or a frozen value dataclass of constants") in
      of_x x in
    match e.desc with
    | A.Call ({ desc = A.Name (n, _); _ }, args, kws) when (match Hashtbl.find_opt menv.globals n with Some (GClass _) -> true | _ -> false) ->
      let c = match Hashtbl.find menv.globals n with GClass c -> c | _ -> assert false in
      if meta then error e.loc "a %s as a metadata value is not supported yet (it would be boxed as Any: reflection's step 2)" c.cname;
      if not c.value then
        error e.loc "an Annotated extra must be a constant: %s is not a frozen dataclass of value fields (N5: literals, Enum members, value structs of constants)" c.cname;
      let params = Decl.dc_init_fields c in
      if List.length args > List.length (List.filter (fun f -> not f.fopts.fkw_only) params) then error e.loc "too many arguments for %s" c.cname;
      let given = List.mapi (fun i a -> ((List.nth params i).fname, a)) args
                  @ List.map (fun (k : A.keyword) -> match k.arg with
                      | Some a -> if not (List.exists (fun f -> f.fname = a) params) then error k.kloc "%s has no field %s in __init__" c.cname a; (a, k.value)
                      | None -> error k.kloc "** arguments are not supported") kws in
      let vs = List.map (fun (f : field) ->
          let v = match List.assoc_opt f.fname given with
            | Some a -> value ~meta a
            | None -> (
              match f.fdefault with
              | Some d -> lit d
              | None -> error e.loc "%s() is missing its field %s" c.cname f.fname) in
          let ok = match (f.fty, v) with
            | (TInt | TLiteral (TInt, _)), TagInt _ | TFloat, TagFloat _ | (TBool | TLiteral (TBool, _)), TagBool _ -> true
            | TFixed (F32 | F64), TagFloat _ -> true
            | TFixed _, TagInt _ -> true
            | (TEnum en | TLiteral (TEnum en, _)), TagEnum (en', _) -> en == en'
            | TClass k, TagValue (k', _) -> k == k'
            | _ -> false in
          if not ok then
            error e.loc "%s's field %s is a %s: give it a constant of that type exactly (CPython keeps the value as written)" c.cname f.fname
              (ty_name f.fty);
          v) (dc_fields c) in
      TagValue (c, vs)
    | _ -> lit (const_expr menv e) in
  List.iter (fun ((c : cls), _, _) ->
      List.iter (fun (f : field) ->
          let o = f.fopts in
          if o.ftags_src <> [] && o.ftags = [] then o.ftags <- List.map (value ~meta:false) o.ftags_src;
          if o.fmeta_src <> [] && o.fmeta = [] then o.fmeta <- List.map (fun (k, v) -> (k, value ~meta:true v)) o.fmeta_src) c.dfields) classes

(* The names a module sees before its own definitions: the built-in exceptions, and what
   other modules give it ([bindings]). *)
let module_env mod_name bindings =
  let globals = Hashtbl.create 32 in
  Hashtbl.replace pctx.module_globals mod_name globals;
  List.iter (fun (n, c) -> Hashtbl.replace globals n (GClass c)) Exceptions.classes;
  List.iter (fun (n, g) -> Hashtbl.replace globals n g) bindings;
  { globals }

(* `import m`: a module of Snakehead's own (random, sys). *)
let import_module menv ~stub_for (names : A.alias list) =
  List.iter (fun (a : A.alias) ->
      let r = match a.aname with
        | "random" -> MRandom | "sys" -> MSys | "array" -> MArray
        | "dataclasses" -> error a.alias_loc "import dataclasses: write `from dataclasses import dataclass, field, ...`"
        | "concurrent" -> error a.alias_loc "import concurrent: write `import concurrent.futures`"
        | n when List.hd (String.split_on_char '.' n) = "snakehead" ->
          (* the support package is used by its names, not as a module value (this said
             "reserved", as if a module of the program had taken the name) *)
          error a.alias_loc "import %s is not supported by Snakehead yet: write `from %s import name`" n n
        | n when List.hd (String.split_on_char '.' n) = "sys" ->
          error a.alias_loc "import %s: No module named '%s'; 'sys' is not a package (CPython's ModuleNotFoundError)" n n
        | n ->
          if stub_for n <> None then error a.alias_loc "import %s: write `from %s import name` for a host API" n n
          else error a.alias_loc "import %s: there is no such module: neither a standard one Snakehead has (docs/stdlib.md), nor a host API (stubs in snakehead.toml), nor one of the program's own (no %s.py beside it)" n n in
      Hashtbl.replace menv.globals (Option.value a.asname ~default:a.aname) (GModule r)) names

(* `from m import x` of a host API's stub: its names, and where its C++ comes from. *)
let import_stub menv (spec : Project.stubspec) modname (names : A.alias list) =
  let sglobals, origin = Stubs.load ~signature:(fun ~loc menv f ~is_method -> signature ~const:const_expr ~loc menv f ~is_method) spec in
  List.iter (fun (a : A.alias) ->
      match Hashtbl.find_opt sglobals a.aname with
      | Some g -> Hashtbl.replace menv.globals (Option.value a.asname ~default:a.aname) g
      | None -> (
        match Hashtbl.find_opt Stubs.unusable (modname ^ "." ^ a.aname) with
        | Some why -> error a.alias_loc "%s.%s cannot be used yet: %s" modname a.aname why
        | None -> error a.alias_loc "the host API %s has no %s" modname a.aname)) names;
  origin

(* `from m import ffi, lib` of a module that cffi generates (snakehead.ffi, Ffi): lib a module
   whose C functions are host functions of this module (called through host_call; their C++ the
   wrapper Lower.Ffi_cpp writes into this module), their signatures read as a stub's. *)
let import_cffi menv mod_name modname (names : A.alias list) =
  let m = Ffi.find modname in
  (* those a program calls through a library that ffi.dlopen opened: one for each type of function *)
  let fns = if Ffi.by_dlopen m then List.map (fun f -> { (Ffi.with_callee f) with name = f.Cdef.name }) (Ffi.callers m) else m.fns in
  (* its libraries' keys are in snakehead.toml (an error in the build file otherwise) *)
  ignore (Ffi.libs m);
  if not (Hashtbl.fold (fun (md, mn, _) _ acc -> acc || (md = mod_name && mn = modname)) cffi_funcs false) then
    List.iter (fun (f : Cdef.fn) ->
        let fd = match (Syntax.Parse.module_once (Ffi.signature_text f)).body with
          | [ { s = S.FunctionDef fd; _ } ] -> Lower.of_def fd
          | _ -> failwith "internal error: Ffi.signature_text" in
        let fsig = signature ~const:const_expr ~loc:A.no_loc menv fd ~is_method:false in
        let fsig = Cdata_check.signature m f fsig in
        let ext = { cpp = Ffi.wrapper_cpp m f; reenters = false; allocates = Cdata_check.result_allocates f || Ffi.may_call_back () } in
        Hashtbl.replace cffi_funcs (mod_name, modname, f.name)
          (make_func ~fails:true ~extern:ext ~fmod:mod_name ~name:f.name ~fsig ~floc:A.no_loc fd)) fns;
  List.iter (fun (a : A.alias) ->
      Hashtbl.replace menv.globals (Option.value a.asname ~default:a.aname) (GModule (MCffi (modname, a.aname = "lib")))) names

(* `from m import x` of the typing names, dataclasses, enum, collections.abc, types and Snakehead
   (`snakehead`). *)
let import_names menv modname (names : A.alias list) =
  let lang = modname = "snakehead" in
  (* (one that the module reads nowhere, as its hints went, may be one that there is not) *)
  let unread (a : A.alias) = Hashtbl.mem Syntax.Plain_hints.unread (!Syntax.Diag.file, Option.value a.asname ~default:a.aname) in
  List.iter (fun (a : A.alias) -> try
      let ok = match (modname, a.aname) with
        | "collections.abc", "Callable" | "typing", "Callable"
        | "dataclasses", ("dataclass" | "field" | "InitVar" | "KW_ONLY" | "replace" | "astuple" | "asdict" | "fields" | "FrozenInstanceError")
        | "typing", ("Final" | "ClassVar" | "Any" | "Annotated" | "Optional" | "Union" | "TypeAlias" | "TYPE_CHECKING" | "Self") | ("collections.abc" | "typing"), ("Iterator" | "Generator" | "Coroutine")
        | "types", ("TracebackType" | "NoneType") -> true
        | "typing", ("Never" | "NoReturn" | "TypeIs" | "ReadOnly" | "assert_type" | "SupportsInt" | "SupportsFloat" | "SupportsAbs") -> true
        | "typing", n when List.mem_assoc n typing_names -> true
        | _, ("noalloc" | "noraise" | "reflect" | "narrow") when lang -> true
        (* (snakehead.futures: the same two, which under CPython too run a job on a thread) *)
        | ("concurrent.futures" | "snakehead.futures"), ("InterpreterPoolExecutor" | "Future") -> true
        | "array", "array" -> true
        | "array", n -> error a.alias_loc "from array import %s is not supported (only array)" n
        | "snakehead.futures", n ->
          error a.alias_loc "from snakehead.futures import %s is not supported (only InterpreterPoolExecutor and Future: jobs on heaps of their own)" n
        | "snakehead", "jobs" ->
          error a.alias_loc "from snakehead import jobs: snakehead.jobs is gone; write `from concurrent.futures import InterpreterPoolExecutor` and submit to an executor"
        | "typing", ("final" | "override") -> true
        | "typing", ("cast" | "get_type_hints") -> true
        | _, "cpp" when lang && Stdmods.in_std_module () -> true   (* a function of the runtime's (Stdmods.externs) *)
        | "snakehead", "third_party_notices" -> true
        | "typing", ("Literal" | "NewType" | "assert_never" | "overload" | "Protocol" | "NamedTuple" | "TypedDict" | "Required" | "NotRequired") -> true
        | "typing", ("ParamSpec" | "Concatenate" | "runtime_checkable" as n) ->
          error a.alias_loc "typing.%s is not supported%s" n
            (if n = "runtime_checkable" then ": isinstance() with a Protocol would need the members at run time (Protocols are checked when compiling)" else "")
        | "enum", ("Enum" | "IntEnum" | "StrEnum" | "Flag" | "IntFlag" | "auto") -> true
        | _, "Ordered" when lang -> true
        | ("collections.abc" | "typing"), "Hashable" -> true
        | ("collections.abc" | "typing"), ("Iterable" | "Sequence" | "Mapping") -> true   (* (a parameter's: Syntax.Read_params) *)
        | "_collections_abc", ("dict_keys" | "dict_values" | "dict_items") when Stdmods.in_std_module () -> true
        (* (what stands in annotations; `from snakehead import` gives the same) *)
        | "snakehead.types", n -> n = "Ordered" || n = "Numeric" || n = "narrow" || fixed_of_name n <> None
        | "snakehead.runtime", n -> n = "third_party_notices"
        | "snakehead.pragma", ("noalloc" | "noraise") -> true
        | "snakehead.pragma", "cpp" when Stdmods.in_std_module () -> true
        | _, n when lang -> fixed_of_name n <> None || wrap_of_name n <> None
        | _ -> false in
      if modname = "enum" && not ok then
        error a.alias_loc "from enum import %s is not supported yet (only Enum, IntEnum, StrEnum, Flag, IntFlag and auto)" a.aname;
      (* (concurrent.futures's two names may be imported `as` another: they are found by what they
         are bound to, GTyping) *)
      let own = List.mem modname [ "concurrent.futures"; "snakehead.futures"; "array" ] in
      let aliased = a.asname <> None && not own in
      if not ok || aliased then begin
        let builtin = List.mem (List.hd (String.split_on_char '.' modname)) [ "sys"; "typing"; "dataclasses"; "collections"; "enum"; "types"; "concurrent"; "snakehead" ] in
        if aliased && ok then
          error a.alias_loc "from %s import %s as %s is not supported yet: import %s by its own name" modname a.aname (Option.get a.asname) a.aname
        else if modname = "snakehead" || modname = "snakehead.pragma" then
          if List.mem a.aname [ "cpp"; "virtual"; "reenters"; "allocates"; "not_overridable" ] then
            error a.alias_loc "from %s import %s: %s is for a standard module's own code only (a program's host functions come from snakehead.toml)" modname a.aname a.aname
          else if modname = "snakehead" then error a.alias_loc "from snakehead import %s: the support package has no %s" a.aname a.aname
          else error a.alias_loc "from snakehead.pragma import %s: the module has no %s (it has noalloc and noraise)" a.aname a.aname
        else if modname = "snakehead.types" && not ok then
          error a.alias_loc "from snakehead.types import %s: the module has no %s (it has the fixed-width types i8 ... u64, f32, f64, Ordered, Numeric, Closable, Seekable and narrow)" a.aname a.aname
        else if modname = "snakehead.runtime" && not ok then
          error a.alias_loc "from snakehead.runtime import %s: the module has no %s (it has heap_info, HeapInfo, collect_for and third_party_notices)" a.aname a.aname
        else if not !Stdmods.files_allowed
             && ((modname = "sys" && List.mem a.aname [ "stdin"; "stdout"; "stderr" ]) || (modname = "typing" && List.mem a.aname [ "TextIO"; "BinaryIO"; "IO" ])) then
          error a.alias_loc "%s" (Stdmods.no_files (Printf.sprintf "from %s import %s" modname a.aname))
        else if List.mem modname [ "typing"; "types"; "collections.abc" ] then
          error a.alias_loc "from %s import %s is not supported yet%s" modname a.aname (match a.aname with
              | "TypeGuard" -> ": write the isinstance() test where its answer is used"
              | "reveal_type" -> ": it asks a type checker, and prints when it runs; take it out"
              | "Deque" | "DefaultDict" | "OrderedDict" | "Counter" | "ChainMap" -> ": the classes are collections' own (deque, defaultdict, OrderedDict, Counter)"
              | "TypeVarTuple" | "Unpack" -> ": write a tuple[T, ...], or a function for each number of values"
              | "Sized" | "Container" | "Collection" | "Reversible" | "MutableSequence" | "MutableMapping" | "Set" | "AbstractSet" | "MutableSet" -> ": write the type the values have (list[T], dict[K, V], set[T], str)"
              | "EllipsisType" -> ": `...` is no value here; write None"
              | "ContextManager" -> ": write the class of the objects, or a base class of theirs with __enter__ and __exit__"
              | "get_origin" | "get_args" | "GenericAlias" | "UnionType" | "FunctionType" | "MethodType" | "BuiltinFunctionType" | "ModuleType" -> ": types are read when compiling, and are no values of the program"
              | _ -> "")
        else if builtin then error a.alias_loc "from %s import %s is not supported (a host API needs its stub in snakehead.toml)" modname a.aname
        else error a.alias_loc "from %s import %s: no module %s beside the program, and no host API stub for it in snakehead.toml" modname a.aname modname
      end;
      if modname = "dataclasses" && a.aname = "FrozenInstanceError" then
        Hashtbl.replace menv.globals a.aname (GClass Exceptions.frozen_instance_error)
      else Hashtbl.replace menv.globals (if own then Option.value a.asname ~default:a.aname else a.aname) (GTyping a.aname)
    with Syntax.Diag.Error _ when unread a -> ()) names

(* The module's top level, in order: its imports (into [menv]), __all__, the main guard (of the
   program's first module, [root]) and its definitions by name. Gives the host APIs it
   imports, __all__, the main guard's function and the definitions. *)
let module_top menv ~mod_name ~stubs ~root (body : A.stmt list) =
  let main = ref None and all = ref None and host_imports = ref [] and defs = Hashtbl.create 32 in
  let stub_for n = List.find_opt (fun (sp : Project.stubspec) -> sp.module_name = n) stubs in
  List.iteri (fun i (s : A.stmt) ->
      match s.s with
      | A.Import names -> import_module menv ~stub_for names
      | A.ImportFrom (Some modname, names, 0) when stub_for modname <> None ->
        let origin = import_stub menv (Option.get (stub_for modname)) modname names in
        if not (List.mem origin !host_imports) then host_imports := !host_imports @ [ origin ]
      | A.ImportFrom (Some modname, names, 0) when Ffi.is_module modname -> import_cffi menv mod_name modname names
      | A.ImportFrom (Some modname, names, 0) -> import_names menv modname names
      | A.ImportFrom _ -> error s.sloc "relative imports are not supported"
      | A.Expr { desc = A.Constant (A.Str _); _ } when i = 0 -> ()
      | A.Assign ([ { desc = A.Name ("__all__", _); _ } ], { desc = A.List xs | A.Tuple xs; _ }) ->
        all := Some (List.map (fun (x : A.expr) ->
            match x.desc with A.Constant (A.Str n) -> n | _ -> error x.loc "__all__ must list names as strings") xs)
      | _ -> (
        match W.is_main_guard s with
        | Some name -> if root then main := Some (name, s.sloc)
        | None -> (
          match W.def_name s with
          | Some (("__getattr__" | "__dir__") as n) ->
            (* PEP 562: such a module answers names it has not bound; accepting it and ignoring
               the function would make those reads fail at run time *)
            error s.sloc "a module-level %s (PEP 562) is not supported by Snakehead yet (SPEC.md 8.1): name the attributes it would answer, or read them where they are defined" n
          | Some n -> Hashtbl.replace defs n s
          | None -> ()))) body;
  (!host_imports, !all, !main, defs)

(* Each default_factory of a dataclass's own fields, checked once here: a field outside
   __init__ (init=False) keeps it, as its constructor makes the value; the others are checked
   again where a call leaves their argument out (fill_factories), and kept for dynamic code's
   calls of the class (Dyn_tables). The generated __init__
   (cls.dinit) allocates what the former make. *)
let dc_factories classes =
  let rec inherited = function Some (b : cls) -> (generic_of b).dfields @ inherited b.base | None -> [] in
  List.iter (fun ((cls : cls), _, _) ->
      List.iter (fun (f : field) ->
          match f.fopts.ffactory with
          | Some fx when not (List.memq f (inherited cls.base)) ->
            let x = factory_value cls f.fty fx in
            if not f.fopts.finit || Hashtbl.length dynamic_mods > 0 then f.fopts.ffactory_x <- Some x
          | _ -> ()) cls.dfields;
      match (cls.dinit, List.find_opt (fun (f : field) -> (not f.fopts.finit) && f.fopts.ffactory <> None) cls.dfields) with
      | Some m, Some f -> m.munsafe <- Some { at = f.floc; path = []; root_at = f.floc; root = Effects.dc_factory_allocates f }
      | _ -> ()) classes

(* A method or a property under the name of a field: of its own class, declared in the body or set by a method, or of
   a base class; and a field under the name of a base's method. CPython keeps one of the two in the class, and an
   object's own field hides a method; the C++ has one member of a name. (A value of the class's body: Class_consts.one_meaning; a constant of a base class: Decl.overrides.) *)
let same_name : (string * A.loc * string) option ref = ref None   (* the first such error of the program (Front.load_program) *)
let one_name (cls : cls) =
  let error loc fmt = Printf.ksprintf (fun msg ->
      if !same_name = None then same_name := Some (!Syntax.Diag.file, loc, msg);
      error loc "%s" msg) fmt in
  (* a field over a base's method: the base's code, and any that has the object as a base's, calls the method *)
  if not (List.exists (fun t -> Hashtbl.mem t cls.cmod) [ Types.dynamic_mods; Types.mixed_mods; Types.marked_mods ]) then
    List.iter (fun (f : field) ->
        match Option.bind cls.base (fun b -> plain_method b f.fname) with
        (* (a private method of our standard library is none of CPython's: its own code calls it, whatever the object has) *)
        | Some m when not m.mcls.cbuiltin && m.mcls.chost = None && not (W.is_private m.mname && Stdmods.is_std_module m.mcls.cmod) && not (is_user_property m && property_setter m <> None) ->
          let what = if is_user_property m then "property" else "method" in
          error f.floc "the field %s of %s has the name of a %s of its base class %s%s: not supported yet, give one of them another name" f.fname cls.cname what m.mcls.cname
            (if m.mcls.cmod = cls.cmod then Printf.sprintf " (line %d)" m.mloc.line else "")
        | _ -> ()) (cls.dfields @ cls.fields);
  List.iter (fun (m : meth) ->
      let what = if is_user_property m then "property" else "method" in
      match field_owner cls m.mname with
      | None -> ()
      (* (dynamic code asks as it runs which of the two an object has: stored_over) *)
      (* (a field of a generic class has a type of its instance, which C++ keeps under the one name) *)
      | Some o when o.tparams = [] && o.origin = None && not (is_user_property m) && Hashtbl.mem Types.dynamic_mods cls.cmod && own_value_over cls m.mname -> ()
      | Some o when o == cls ->
        Option.iter (fun (f : field) ->
            error (if f.floc.line > m.mloc.line then f.floc else m.mloc)
              "%s is a field of the class %s (line %d) and a %s of it (line %d): not supported yet, give one of them another name" m.mname cls.cname f.floc.line what m.mloc.line) (List.find_opt (fun (f : field) -> f.fname = m.mname) (cls.dfields @ cls.fields))
      | Some o ->
        (* the base's code, and any that has the object as a base's, reads the field *)
        let line = match List.find_opt (fun (f : field) -> f.fname = m.mname) (o.dfields @ o.fields) with
          | Some f when o.cmod = cls.cmod -> Printf.sprintf " (line %d)" f.floc.line
          | _ -> "" in
        error m.mloc "the %s %s of %s has the name of a field of its base class %s%s: not supported yet (%s)" what m.mname cls.cname o.cname line
          (if what = "property" then Printf.sprintf "make it a property of %s too" o.cname else "give one of them another name")) cls.methods

(* What the check of a body must leave as it was, for a later run of the inference to be without it (Unchanged): besides what an
   instance must (reuse_mark), what is told, noted and asked for. (Not what is kept by an id or a site's number, exception_sites and the
   like: no other body reads it, and the check that counts starts them again.) *)
let quiet_mark () =
  ( reuse_mark (),
    (!Implicit.order, !Implicit.hints, !Implicit.postponed, !Implicit.unseen, !Syntax.Diag.warnings, !Anys.failures, !Anys.new_, !reflect_checks),
    (!Types.protocol_instances, !Decl.protocol_calls, !Decl.named_protocols, !all_classes, !Implicit.passing),
    (* (what is made once and then used by all) *)
    (!Cdata_check.classes, !ne_defaults, !bridges, !Decl.default_trampolines, !Decl.made_of_named, !generic_field_sites, !field_defaults, !same_name),
    [| Bool.to_int !Types.identity_asked; Bool.to_int !Types.tuples_made; Bool.to_int !Types.typed_takes; Bool.to_int !Anys.imports_asked;
       Bool.to_int !Class_consts.slices; Bool.to_int !Hold.any_text; Bool.to_int !Hold.any_spread; Hashtbl.length Stdmods.externs;
       Hashtbl.length read_called; Hashtbl.length used_up; Hashtbl.length Decl.type_is; Hashtbl.length Decl.makers; Hashtbl.length Stubs.unusable;
       Hashtbl.length Whose.given; Hashtbl.length Whose.proofs; Hashtbl.length Dynamic.gives_more; Hashtbl.length Syntax.Twins.wanted;
       Hashtbl.length read_failed; Hashtbl.length Anys.added; Hashtbl.length Anys.reached; Hashtbl.length Implicit.placeholders;
       Hashtbl.length Implicit.called; Hashtbl.length Implicit.partial_res; Hashtbl.length Implicit.ret_guess; !Implicit.left_out;
       Hashtbl.length read_only |] )

let same_quiet (m, (a1, a2, a3, a4, a5, a6, a7, a8), (b1, b2, b3, b4, b5), (c1, c2, c3, c4, c5, c6, c7, c8), x)
    (m', (a1', a2', a3', a4', a5', a6', a7', a8'), (b1', b2', b3', b4', b5'), (c1', c2', c3', c4', c5', c6', c7', c8'), x') =
  same_mark m m' && a1 == a1' && a2 == a2' && a3 == a3' && a4 == a4' && a5 == a5' && a6 == a6' && a7 == a7' && a8 == a8'
  && b1 == b1' && b2 == b2' && b3 == b3' && b4 == b4' && b5 == b5'
  && c1 == c1' && c2 == c2' && c3 == c3' && c4 == c4' && c5 == c5' && c6 == c6' && c7 == c7' && c8 == c8' && x = x'

(* Whether the classes of C types that there were when a body passed, which a load makes when it first comes to each, have been made in this one *)
let made_now =
  let last = ref ([], []) in
  fun () ->
    let now = !Cdata_check.classes in
    if fst !last != now then last := (now, List.map (fun (k, _, _) -> k) now);
    snd !last
let made_again =
  let last = ref ([], [], true) in
  fun (then_ : string list) ->
    let now = made_now () in
    let a, b, r = !last in
    if a == then_ && b == now then r
    else begin
      let r = then_ == now || List.for_all (fun k -> List.mem k now) then_ in
      last := (then_, now, r); r
    end

(* [check ()], which checks the body of the function or method [name] of the module [md], defined at [loc]: not where the inference
   runs and one of its runs before found that it leaves nothing behind but numbers (Unchanged), which are counted as if it were *)
let checked_once md name (loc : A.loc) check =
  let later () =
   Hashtbl.replace Unchanged.waiting (md, name, loc) (fun () ->
       let closures = mctx.closures and method_closures = mctx.method_closures and now = reuse_counters () in
       check ();
       set_counters now; mctx.closures <- closures; mctx.method_closures <- method_closures) in
 match if !Implicit.active then Hashtbl.find_opt Unchanged.stamps md else None with
  | None -> if !Implicit.active && Unchanged.is_complete md loc then later () else check ()
  | Some stamp ->
    let from = reuse_counters () in
    let watched () =
      let mark = quiet_mark () in
      let fr = Implicit.push_frame () in
      Fun.protect ~finally:(fun () -> Implicit.pop_frame fr) check;
      if same_quiet mark (quiet_mark ()) && Hashtbl.length fr.reads = 0 && fr.fcalled = [] && fr.ffields = [] && fr.fdone = [] then
        Some { Unchanged.counted = Array.map2 ( - ) (reuse_counters ()) from; made = made_now () }
      else None in
    match Option.bind (Hashtbl.find_opt Unchanged.passed (stamp, name, loc)) (fun p -> if made_again p.Unchanged.made then Some p.counted else None) with
    | Some counted when Lazy.force Unchanged.verified ->
      if Option.map (fun p -> p.Unchanged.counted) (watched ()) <> Some counted then
        prerr_endline (Printf.sprintf "%s:%d: internal error: the check of %s.%s is not as it was in the run before" !Syntax.Diag.file loc.line md name)
    | Some counted ->
      set_counters (Array.map2 ( + ) from counted);
      later ()
    | None when Unchanged.is_complete md loc -> later ()
    | None -> Option.iter (Hashtbl.replace Unchanged.passed (stamp, name, loc)) (watched ())

(* The bodies: the __init__s first (they define the fields), then the other methods, then the
   functions. Gives the closures of the functions (with the function each is in) and of the
   methods (with their class). *)
let check_bodies ?(init = fun () -> ()) ?(reset = true) menv classes funcs ~class_methods =
  let dummy = make_scope menv ~self_cls:None ~ret:TNone ~in_init:false ~gen_elt:None [] [] in
  if reset then mctx.method_closures <- [];
  (* the module's initialisation first: it types the variables the bodies read (an __init__
     too); a class it makes has its fields found then (ensure_fields) *)
  init ();
  constant_getters dummy classes;
  List.iter (fun (cls, _, _) -> ensure_fields menv cls ~reader:dummy) classes;
  List.iter (fun (cls, _, _) -> one_name cls) classes;
  dc_factories classes;
  (* what an inference run checks of itself, not for a call: where it reads a field of a class nothing
     has made yet, it is put off to the end of the run, and checked in its module again then *)
  let md = !cur_mod and top = !W.module_body in
  let root f =
    if not !Implicit.active then f ()
    else Implicit.root (fun () ->
        let saved = !cur_mod and saved_top = !W.module_body in
        enter_mod md; W.module_body := top;
        let back () = W.module_body := saved_top; enter_mod saved in
        match f () with
        | () -> back ()
        | exception (Syntax.Diag.Error _ as ex) -> raise ex
        | exception ex -> back (); raise ex) in
  (* an override of a method written once for each type of an Iterable, Sequence or Mapping is written so too: the
     base's would run where a call chose another *)
  List.iter (fun ((cls : cls), _, _) ->
      List.iter (fun (m : meth) ->
          match Option.bind cls.base (fun b -> Option.map (fun o -> (b, o)) (find_method b m.mname)) with
          | Some (b, o) when m.mname.[0] <> '$' && (Hashtbl.mem Syntax.Read_params.of_def (o.mcls.cmod, o.mloc) || Hashtbl.mem Syntax.Read_params.of_def (cls.cmod, m.mloc)) ->
            let types (k : cls) (x : meth) = List.map (fun (y : meth) -> List.map (fun p -> member_ty k p.pty) y.msig.params) (x :: meth_variants k x) in
            let a = types cls m and z = types b o in
            if not (List.length a = List.length z && List.for_all2 (fun p q -> List.length p = List.length q && List.for_all2 equal_ty p q) a z) then
              error m.mloc "%s.%s overrides %s.%s, one of which has a parameter of Iterable, Sequence or Mapping: not supported yet with other parameter types"
                cls.cname m.mname o.mcls.cname m.mname
          | _ -> ()) cls.methods) classes;
  List.iter (fun (cls, _, _) ->
      (* a Protocol's methods are signatures only *)
      if cls.ckind <> CKProtocol then
        List.iter (fun m -> if m.mname <> "__init__" && not (implicit_meth m) && not (made_implicitly cls) then
            (* (one that overrides another's, or is overridden, is never left out: the other would run for it) *)
            let rec below (k : cls) = List.exists (fun (d : cls) -> List.exists (fun (o : meth) -> o.mname = m.mname) d.methods || below d) (generic_of k).subclasses in
            let alone = Option.bind cls.base (fun b -> find_method b m.mname) = None && not (below cls) in
            checked_once cls.cmod (cls.cname ^ "." ^ m.mname) m.mloc @@ fun () -> root @@ fun () ->
            match if m.mname = Eq_object.name then Eq_object.checked cls m (fun body -> check_method menv cls { m with mast = { m.mast with body } }) else if alone then read_alternative cls.cmod m.mname m.mloc (fun () -> check_method menv cls m) else Some (check_method menv cls m) with
            | Some b -> m.mbody <- b
            | None -> cls.methods <- List.filter (fun o -> o != m) cls.methods) cls.methods) classes;
  (* a cycle's other modules may have followed one of this module's classes first: its
     __init__'s closures are this module's *)
  let foreign = match Hashtbl.find_opt foreign_method_closures !cur_mod with
    | Some l -> Hashtbl.remove foreign_method_closures !cur_mod; l
    | None -> [] in
  let method_closures = mctx.method_closures @ foreign in
  mctx.method_closures <- [];
  mctx.closures <- [];
  let closures = ref [] in
  List.iter (fun fn ->
      (* in an Enum's class method, `cls` is the Enum *)
      let cls_enum = List.assq_opt fn class_methods in
      let saved_cls = Hashtbl.find_opt menv.globals "cls" in
      Option.iter (fun en -> Hashtbl.replace menv.globals "cls" (GEnum en)) cls_enum;
      let () = Fun.protect ~finally:(fun () ->
          if cls_enum <> None then
            match saved_cls with Some g -> Hashtbl.replace menv.globals "cls" g | None -> Hashtbl.remove menv.globals "cls")
          (fun () ->
             if implicit_func fn then fn.body <- []
             else begin
               let check () =
                 fn.body <- [];
                 root (fun () -> fn.body <- Option.value (read_alternative fn.fmod fn.name fn.floc_ (fun () -> check_function menv fn)) ~default:[]) in
               (* (`cls` is another name in another function) *)
               if cls_enum = None then checked_once fn.fmod fn.name fn.floc_ check else check ()
             end) in
      closures := !closures @ List.map (fun c -> (c, fn)) mctx.closures;
      mctx.closures <- []) funcs;
  (* an inference run's roots: the implicit templates whose parameters are all written (main,
     a function with only its result left out), then such methods of the classes made *)
  if !Implicit.active then begin
    let written ps = not (List.exists Implicit.open_param ps) in
    List.iter (fun fn ->
        if implicit_func fn && written fn.fsig.params then root @@ fun () ->
          ignore (template_instance fn.floc_ ~fkey:(fn.fmod ^ "." ^ fn.name) ~name:fn.name ~menv ~mod_name:fn.fmod ~self_cls:None
                    ~in_init:false ~body:fn.fast.body ~params:fn.fsig.params ~is_gen:(fn.generator <> None) ~declared:fn.fsig.ret
                    (List.map (fun p -> p.pty) fn.fsig.params))) funcs;
    let fs0 = make_scope menv ~self_cls:None ~ret:TNone ~in_init:false ~gen_elt:None [] [] in
    List.iter (fun (cls, _, _) ->
        if (generic_of cls).fields_done && cls.tparams = [] then
          List.iter (fun m ->
              if implicit_meth m && m.mname <> "__init__" && written m.msig.params then root @@ fun () ->
                ignore (instantiate_method fs0 m.mloc m (List.map (fun p -> p.pty) m.msig.params))
              else if m.mname <> "__init__" && not (implicit_meth m) && made_implicitly cls && cls.ckind <> CKProtocol then root @@ fun () ->
                if m.mname <> Eq_object.name then m.mbody <- check_method menv cls m
                else match Eq_object.checked cls m (fun body -> check_method menv cls { m with mast = { m.mast with body } }) with
                  | Some b -> m.mbody <- b
                  | None -> cls.methods <- List.filter (fun o -> o != m) cls.methods) cls.methods) classes;
    if mixed_now () then begin
      let file = !Syntax.Diag.file and md = !cur_mod in
      let anything ps = List.map (fun p -> match p.pty with
          | TTupleOf _ when Implicit.open_param p && p.pkind = VarArgs -> TTupleOf TAny
          | TDict (k, _) when Implicit.open_param p && p.pkind = KwArgs -> TDict (k, TAny)
          | t -> if Implicit.is_placeholder t then TAny else t) ps in
      let unseen key loc check =
        Implicit.unseen := (key, fun () ->
            Syntax.Diag.file := file; enter_mod md;
            if Anys.unseen file loc then check ()) :: !Implicit.unseen in
      List.iter (fun (cls, _, _) ->
          if cls.tparams = [] && cls.ckind <> CKProtocol then
            List.iter (fun m ->
                if implicit_meth m && not (written m.msig.params) then
                  unseen (cls.cmod ^ "." ^ cls.cname ^ "." ^ m.mname) m.mloc (fun () -> ignore (instantiate_method fs0 m.mloc m (anything m.msig.params))))
              (List.stable_sort (fun (a : meth) (b : meth) -> compare (a.mname <> "__init__") (b.mname <> "__init__")) cls.methods)) classes;
      List.iter (fun fn ->
          if implicit_func fn && not (written fn.fsig.params) then
            unseen (fn.fmod ^ "." ^ fn.name) fn.floc_ (fun () ->
                ignore (template_instance fn.floc_ ~fkey:(fn.fmod ^ "." ^ fn.name) ~name:fn.name ~menv ~mod_name:fn.fmod ~self_cls:None
                          ~in_init:false ~body:fn.fast.body ~params:fn.fsig.params ~is_gen:(fn.generator <> None) ~declared:fn.fsig.ret (anything fn.fsig.params)))) funcs
    end;
    mctx.closures <- []
  end;
  (!closures, method_closures)

(* The hasattr(), getattr() and setattr() calls answered from subclasses, checked again over
   the whole program: a subclass with the attribute in a module checked later (one importing
   this one) would make the answer wrong, so it is an error. *)
let recheck_attributes () =
  List.iter (fun (file, loc, what, c) -> Syntax.Diag.file := file; no_object_values loc what c) (List.rev !reflect_checks);
  List.iter (fun (file, loc, (c : cls), a, ds) ->
      let now = attr_subclasses ~own:(fun k -> own_attribute k a) c a in
      match List.filter (fun k -> not (List.memq k ds)) now with
      | [] -> ()
      | (k : cls) :: _ ->
        Syntax.Diag.file := file;
        error loc "%s of module %s also has %s, but this module is checked before it: test isinstance() with the classes instead"
          k.cname (py_module_of k) a) (List.rev !attr_checks)

(* The checks that depend on the classes below one, again over the whole program *)
let recheck_closed_world () = Closed_world.run ~enter_mod

(* The type ids of the whole program's types (its classes, its host classes, the runtime's
   types) are distinct: a collision of two fully qualified names under FNV-1a would make two
   types one for whatever compares ids (Any's narrowing, protocol tables). Checked once every
   module is, so a type id is unique in the program. *)
let check_type_ids () =
  let seen = Hashtbl.create 64 in
  let note md n =
    let id = type_id md n in
    match Hashtbl.find_opt seen id with
    | Some q when q <> md ^ "." ^ n ->
      error Syntax.Ast.no_loc "the types %s and %s.%s have the same type id (0x%Lx): rename one" q md n id
    | _ -> Hashtbl.replace seen id (md ^ "." ^ n) in
  List.iter (note "builtins")
    ([ "int"; "float"; "bool"; "str"; "NoneType"; "list"; "dict"; "set"; "tuple" ] @ List.map fst Exceptions.classes);
  List.iter (fun (c : cls) -> note (py_module_of c) c.cname) !all_classes

(* -- the module's initialisation ---------------------------------------------------- *)

(* A top-level def's, or a class's methods', default values that always raise (W.always_raises:
   `def g(x: int = 1 // 0)`): CPython evaluates a default once, when the def runs, so the
   module's initialisation evaluates each such default where the def is, as a statement, and
   raises there (a call, which reads the default again, can never follow). Other defaults are
   constants, whose value is the same however often they are read. *)
let def_time_raises (s : A.stmt) =
  let of_def ?shadowed (f : A.funcdef) =
    List.filter (W.always_raises ?shadowed) (f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults) in
  let raising = match s.s with
    | A.FunctionDef f -> of_def f
    | A.ClassDef c ->
      (* a name the class body binds (a field, a method) is the class's there, not the module's
         Final: such a default stays on the per-call path *)
      let own = W.assigned_names c.cbody in
      List.iter (fun n -> Hashtbl.replace own n ()) (W.other_bindings c.cbody);
      List.concat_map (fun (m : A.stmt) -> match m.s with A.FunctionDef f -> of_def ~shadowed:(Hashtbl.mem own) f | _ -> []) c.cbody
    | _ -> [] in
  List.map (fun (d : A.expr) -> { A.s = A.Expr d; sloc = d.loc }) raising

(* What the module's initialisation runs, in source order: its variables' assignments
   (W.is_module_var; `X: Final = v` is X inferred, `X: Final[T] = v` is X: T, since nothing
   outside the module's top rebinds a variable) and the markers of its imports of the program's
   modules (W.import_marker), which run theirs. *)
let init_statements ?(type_checking = false) ~root (body : A.stmt list) =
  List.concat (List.mapi (fun i (s : A.stmt) ->
      if W.marker_module s <> None then [ s ]
      else if type_checking && W.type_checking_block s <> None then []   (* read for types, not run *)
      else if W.is_main_guard s <> None then []   (* the generated main calls its function *)
      else match W.main_block s with
        | Some b -> if root then b else []   (* `if __name__ == "__main__":` runs in the first module only *)
        | None ->
          if W.is_module_statement ~first:(i = 0) s then [ s ]
          else if def_time_raises s <> [] then def_time_raises s
          else if (match s.s with A.AnnAssign ({ desc = A.Name _; _ }, _, None, _) -> true | _ -> false) then [ s ]   (* its type alone *)
          else if not (W.is_module_var s) then []
          else match s.s with
            | A.AnnAssign (t, { desc = S.Name "Final"; _ }, Some v, _) -> [ { s with s = A.Assign ([ t ], v) } ]
            | A.AnnAssign (t, { desc = S.Subscript ({ desc = S.Name "Final"; _ }, a); _ }, v, simple) ->
              [ { s with s = A.AnnAssign (t, a, v, simple) } ]
            | _ -> [ s ]) body)

(* The module variables an annotation types, declared before the bodies (which may read them);
   one without is typed by its first assignment, when the initialisation is checked (a body
   checked before that, an __init__, asks for an annotation). *)
let is_gvar menv n = match Hashtbl.find_opt menv.globals n with Some (GVar _) -> true | _ -> false

let declare_module_vars menv mod_name (stmts : A.stmt list) =
  Hashtbl.reset pending_vars;
  List.iter (fun (s : A.stmt) ->
      match s.s with
      | A.AnnAssign ({ desc = A.Name (n, _); _ }, ann, _, _) -> (
        match Hashtbl.find_opt menv.globals n with
        | Some (GVar _) -> ()
        | _ ->
          let v = new_var n (ann_ty menv ann) in
          v.vglobal <- Some mod_name;
          Hashtbl.replace menv.globals n (GVar v))
      | _ -> ()) stmts;
  (* the names the top assigns without an annotation: typed by the initialisation *)
  Hashtbl.iter (fun n () -> if not (Hashtbl.mem menv.globals n) then Hashtbl.replace pending_vars n ()) (W.assigned_names stmts)

(* Where the initialisation's function is: its first statement. *)
let init_loc (stmts : A.stmt list) = match stmts with s :: _ -> s.sloc | [] -> A.no_loc

(* The initialisation's function, its body checked later (module_init ~keep): in an import
   cycle a member's import of this module runs it, and may be checked before it. *)
let module_init_shell mod_name ~(loc : A.loc) =
  match Hashtbl.find_opt mod_inits mod_name with
  | Some fn -> fn
  | None ->
    let name = Names.hidden "init" in
    let args = { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
    let fast = { A.fname = name; fargs = args; body = []; decorators = []; returns = None; type_params = []; is_async = false } in
    let fn = make_func ~fmod:mod_name ~name ~fsig:{ params = []; ret = TNone } ~floc:loc ~body:[] fast in
    Hashtbl.replace mod_inits mod_name fn;
    fn

let module_init_once ?(keep = false) menv mod_name ~(loc : A.loc) (stmts : A.stmt list) =
  (* the module variables: every name the top assigns (a loop's variable, a with target, a
     name unpacked...), not a definition's *)
  let names = Hashtbl.fold (fun n () acc -> if Hashtbl.mem menv.globals n && not (is_gvar menv n) then acc else n :: acc)
      (W.assigned_names stmts) [] in
  let fs = make_scope menv ~self_cls:None ~ret:TNone ~in_init:false ~gen_elt:None [] stmts in
  List.iter (fun n -> match Hashtbl.find_opt menv.globals n with Some (GVar v) -> Hashtbl.replace fs.vars n v | _ -> ()) names;
  let saved_top = !top_scope in
  top_scope := Some fs;
  let saved_rebound = !Narrow.top_rebound and saved_in_top = !Narrow.in_top in
  let rebound = lazy (W.rebound_globals !W.module_body) in
  Narrow.top_rebound := (fun v ->
      (match Hashtbl.find_opt fs.vars v.vname with Some x -> x == v | None -> false)
      && (Hashtbl.mem rebound_vars (mod_name, v.vname) || List.mem v.vname (Lazy.force rebound)));
  let saved = mctx.closures in
  mctx.closures <- [];
  let body = Fun.protect ~finally:(fun () -> Narrow.in_top := saved_in_top) @@ fun () ->
    Narrow.in_top := true;
    with_body_context menv [] (fun () ->
      (* an import of a module imported above already runs nothing more *)
      let seen = Hashtbl.create 8 in
      let stmts = List.filter (fun (s : A.stmt) ->
          match W.marker_module s with
          | Some c -> if Hashtbl.mem seen c then false else (Hashtbl.replace seen c (); true)
          | None -> true) stmts in
      share_targets (check_block fs stmts)) in
  let closures = mctx.closures in
  mctx.closures <- saved;
  top_scope := saved_top;
  Narrow.top_rebound := saved_rebound;
  Hashtbl.reset pending_vars;
  let vars = List.sort_uniq (fun (a : var) b -> compare a.vid b.vid) (List.filter_map (Hashtbl.find_opt fs.vars) names) in
  (* a closure of the initialisation that shares one boxed it while the top was checked: a
     module variable needs no cell *)
  List.iter (fun (v : var) -> v.vglobal <- Some mod_name; v.boxed <- false; Hashtbl.replace menv.globals v.vname (GVar v)) vars;
  (* (they are module variables only from here on: the top's loops, `with` and unpackings that bind them,
     in a program with threads) *)
  let body = if !Syntax.Threads.on then share_targets body else body in
  (* a lambda of the initialisation reads a module variable where it is, as functions do *)
  List.iter (fun (c : func) -> c.captures <- List.filter (fun (v : var) -> v.vglobal = None) c.captures) closures;
  if keep then begin
    (* a member of an import cycle: its shell, even with nothing to run *)
    let fn = module_init_shell mod_name ~loc in
    fn.body <- body;
    (Some fn, vars, closures)
  end
  (* (closures without a statement: the one they are in had an error, in a round of the inference) *)
  else if body = [] && closures = [] then (None, vars, [])
  else begin
    let name = Names.hidden "init" in
    let args = { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
    let fast = { A.fname = name; fargs = args; body = []; decorators = []; returns = None; type_params = []; is_async = false } in
    let fn = make_func ~fmod:mod_name ~name ~fsig:{ params = []; ret = TNone } ~floc:loc ~body fast in
    Hashtbl.replace mod_inits mod_name fn;
    (Some fn, vars, closures)
  end

(* The module's initialisation, checked as the body of a function of no parameters whose
   locals are the module variables: the function `$init` (C++ snk_h_init), which the lowering
   runs once (the first import of the module runs it; the generated main runs the first
   module's). None when there is nothing to run: no variables and no import of a module
   with an initialisation. Gives it and the closures in it. The variables become the module's
   (Hir.var.vglobal), read as such by its functions and by other modules. *)
(* ... once more where it settles a record that it read (`xs = []` at a module's top), as an instance is (Implicit.root) *)
let module_init ?keep menv mod_name ~loc (stmts : A.stmt list) =
  let once () = module_init_once ?keep menv mod_name ~loc stmts in
  if not (!Implicit.active && !Implicit.local) then once ()
  else begin
    let top = !top_scope and rebound = !Narrow.top_rebound and closures = mctx.closures and waiting = Hashtbl.copy pending_vars in
    let root = !Implicit.cur_root and from = !Implicit.starting () in
    let rec attempt () =
      let mine = Implicit.root_inst () in
      Implicit.cur_root := mine;
      try once () with Implicit.Again t when t == mine ->
        mine.given_up <- true;
        top_scope := top; Narrow.top_rebound := rebound; mctx.closures <- closures;
        Hashtbl.reset pending_vars; Hashtbl.iter (Hashtbl.replace pending_vars) waiting;
        from.again (); attempt () in
    Fun.protect ~finally:(fun () -> Implicit.cur_root := root) attempt
  end

(* Whether a statement of a module's top runs no code of a program's: it gives names, or imports a module of the standard library.
   No guess about the others: any call, operator or import may come to code that loads a module *)
let rec runs_nothing (s : stmt) =
  let basic t = match t with TInt | TFloat | TFixed _ | TBool | TStr | TBytes | TNone -> true | _ -> false in
  let rec quiet (x : expr) =
    let parts () = List.for_all quiet (children x) in
    match x.e with
    | Int _ | BigInt _ | Float _ | Bool _ | Str _ | Bytes _ | None_ | Local _ | Const _ | EnumMember _ | FuncRef _ | GenericRef _ | Closure _ | TypeRef _ -> true
    | Neg y | Truth y -> basic y.ty && quiet y
    | Arith (_, a, b) | Compare (_, a, b) -> basic a.ty && basic b.ty && quiet a && quiet b
    | Not _ | And _ | Or _ | IfExp _ | ListLit _ | TupleLit _ | ToFloat _ | Widen _ | ToUnion _ | WidenUnion _ | IsNone _ -> parts ()
    | Call (Builtin { bk = AnyBox | Dyn "builtin:unbound"; _ }, _, _) -> parts ()
    | Call (Builtin { bk = DictLit; _ }, xs, _) -> parts () && List.for_all (fun (k, (y : expr)) -> k mod 2 = 1 || basic y.ty) (List.mapi (fun k y -> (k, y)) xs)
    | Call (Func f, [], _) -> f.name = Names.hidden "init" && f.extern = None && Stdmods.is_std_module f.fmod
    | _ -> false in
  match s.s with
  | Assign (_, x) | ExprStmt x -> quiet x
  | If (c, a, b) -> quiet c && List.for_all runs_nothing (a @ b)
  | _ -> false

(* What the module's top uses before CPython would have it, found when compiling (CPython
   raises NameError there). [stmts]: the initialisation's statements, then the main guard's
   call where it runs after them; [tops]: where the statements of the module's top start. Following the code each statement runs (the calls, a
   method's overrides in the subclasses, a constructor's __init__ and a dataclass's
   __post_init__, and the dunder methods an operation calls implicitly: those of hashing and
   equality for a dict's or a set's keys, of order for sorting, of text for str() and print();
   a function value is followed where it is called: at each call of a value, every function
   whose value the top has made so far whose type matches), each of these is rejected:
   - a module variable of this module, read by code a statement calls before the top assigns it
     (the statement's own reads are Defassign's);
   - a name the top binds by a def, a class or an import (W.top_uses: a call, a class named in
     isinstance(), an Enum's member, `m.x`, `from m import x`) used before the statement that
     binds it ([defs_at]: the line of each top-level def and class);
   - a variable of another module before the import that runs that module's top (directly, or
     through the imports of a module imported above; inside a function, its own import).
   [read_later ~line x]: whether an operation of dynamic code in the top's statement at [line] may call a function that
   reads the variable x (Early_reads).
   [cyclic]: the module is in an import cycle, where a read of this module's variable from
   another module's code is checked at run time instead (CPython's AttributeError, PR 4c:
   Front_cycles.cycle_guards). *)
let check_init_order ?(cyclic = false) ~read_later ~(defs_at : (string, int) Hashtbl.t) ~(tops : loc list) ~mod_name ?init (stmts : stmt list) (vars : var list) =
  (* the statement of the module's top a statement of the initialisation comes from (one of a
     main block's): the scope its uses are recorded under *)
  let top_of (l : loc) =
    let above = List.fold_left (fun acc (t : loc) -> if t.line <= l.line then t else acc) l tops in
    (* (a class of a function comes before the function, whose line is above its own) *)
    List.fold_left (fun (acc : loc) (t : loc) ->
        if Syntax.Local_classes.is_lifted t && t.line <= l.line && (if acc = l then false else (t.line, t.col) = (l.line, l.col) || t.line >= acc.line) then t else acc) above tops in
  let py_name md = Option.value (Hashtbl.find_opt mod_pynames md) ~default:md in
  let mine (v : var) = List.memq v vars in
  let assigned = ref [] in
  (* the variables every path through the statements so far has assigned (Defassign): one the
     code a statement calls reads, assigned before only on some paths, is checked where it is
     read (var.vmaybe); so is one the top may leave unassigned at its end *)
  let paths = ref [ (Defassign.S.empty, []) ] in
  (* the variables the code a statement calls assigns (`global x` in a function): assigned from
     that statement on, on some paths *)
  let called_sets = ref [] in
  let definite (v : var) = Defassign.S.mem v.vid (Defassign.assigned !paths) in
  (* (declared as "unbound", dynamic code's: a read before it is assigned is found when it runs) *)
  let unbound (v : var) = Hashtbl.mem Defassign.unbound_first v.vid in
  Defassign.note_unbound_first stmts;
  let inited = Hashtbl.create 8 in
  let is_init = Init_facts.is_init and import_of = Init_facts.import_of in
  (* a module's top has run: its own imports at its top have too *)
  let rec run_init (f : func) =
    if not (Hashtbl.mem inited f.fmod) then begin
      Hashtbl.replace inited f.fmod ();
      List.iter (fun (s : stmt) -> Option.iter run_init (import_of s)) f.body
    end in
  (* whether the module's top has run, or there is nothing in it to run, so that none of its variables waits for it *)
  let has_run md = Hashtbl.mem inited md || not (Hashtbl.mem mod_inits md) in
  (* the modules an import inside a function runs: its own, and those its top imports; not one whose top has run (nor have those
     that it imports to be asked for then), so that the code that a statement runs is followed again only for modules that matter *)
  let rec imported_by acc (f : func) =
    if has_run f.fmod || List.mem f.fmod acc then acc
    else List.fold_left (fun acc s -> match import_of s with Some g -> imported_by acc g | None -> acc) (f.fmod :: acc) f.body in
  (* the function values made so far: their types, and the modules their makers' imports had run
     (as local_inited), which have run whenever one is called *)
  let taken : (ty * func * string list) list ref = ref [] in
  (* ... those of each function; and those that a call of a type may run, with how many there were when they were looked for; the new ones
     by the outside of their types (Types.outsides), each with its number *)
  let taken_count = ref 0 and taken_other = ref false in
  let taken_by : (int * int * int, (int * (ty * func * string list)) list) Hashtbl.t = Hashtbl.create 64 in
  let taken_of : (string, ty * func * string list) Hashtbl.t = Hashtbl.create 64 in
  let matching : (int, ty * (int * (ty * func * string list) list) ref) Hashtbl.t = Hashtbl.create 64 in
  let taken_as (t : ty) =
    let key = Types.shape 3 t in
    let kept = match List.find_opt (fun (u, _) -> equal_ty u t) (Hashtbl.find_all matching key) with
      | Some (_, k) -> k
      | None -> let k = ref (0, []) in Hashtbl.add matching key (t, k); k in
    let upto, found = !kept in
    if upto = !taken_count then found
    else begin
      let fits (t', _, _) = ty_match t t' in
      (* (the last one made first) *)
      let rec since n l = if n <= upto then found else match l with x :: rest -> let more = since (n - 1) rest in if fits x then x :: more else more | [] -> found in
      let found = match if !taken_other then None else Types.alike t with
        | None -> since !taken_count !taken
        | Some keys ->
          let rec fresh = function (n, x) :: rest when n > upto -> if fits x then (n, x) :: fresh rest else fresh rest | _ -> [] in
          let all = List.concat_map (fun k -> fresh (Option.value (Hashtbl.find_opt taken_by k) ~default:[])) keys in
          List.map snd (List.sort (fun (a, _) (b, _) -> Int.compare b a) all) @ found in
      kept := (!taken_count, found);
      found
    end in
  (* the module of the code being followed *)
  let reader = ref mod_name in
  (* (the question whether a dataclass's default has a hash, at the decorator's line, which may run any __hash__: not one of a class further down) *)
  let asks_hash (s : stmt) = match s.s with
    | ExprStmt { e = Call (Func f, _, _); _ } -> f.name = "field_value" && f.fmod = "_dyn_cell" && Stdmods.is_std_module f.fmod
    | _ -> false in
  List.iter (fun (s : stmt) ->
      let line = s.sloc.line in
      (* the types of the function values the statement's code calls; by the outside of each, how many values there were and what had
         run when all that a call of it may run had been followed: a call after that, with no more of either, finds nothing that is new *)
      let calls_here = ref [] in
      let called : (int, ty * (int * string list) ref) Hashtbl.t = Hashtbl.create 32 in
      (* the modules the imports of the function being followed have run so far, and those of its
         callers before they called it *)
      let local_inited = ref [] in
      (* the functions and methods followed, each with the modules that calls had imported by then ([local_inited]), of those
         the ones that what it does rested on ([relied]): followed again where one of them is missing *)
      let seen : (string, string list list) Hashtbl.t = Hashtbl.create 32 in
      let relied = ref [] in
      let rely mds = List.iter (fun md -> if not (List.mem md !relied) then relied := md :: !relied) mds in
      let visit key follow =
        let now = !local_inited in
        let before = Option.value (Hashtbl.find_opt seen key) ~default:[] in
        match List.find_opt (List.for_all (fun md -> List.mem md now)) before with
        | Some there -> rely there
        | None ->
          Hashtbl.replace seen key (now :: before);
          let outer = !relied in
          relied := [];
          incr Syntax.Check_counts.followed;
          follow ();
          let mine = List.filter (fun md -> List.mem md !relied) now in
          if now <> [] then Hashtbl.replace seen key (List.map (fun l -> if l == now then mine else l) (Hashtbl.find seen key));
          relied := outer;
          rely mine in
      (* what the code the statement runs does too soon: the first such thing the checked code
         shows (hir), and the first use of a name W.top_uses records (use); an import's binding
         used too soon says more than a read of that module's variable *)
      let hir = ref None and use = ref None in
      let note ?(foreign = false) msg = if !hir = None then hir := Some (msg, foreign) in
      let note_use ~import msg = if !use = None then use := Some (msg, import) in
      (* the class whose body the statement is of (the value of an attribute of it): its name is
         bound once the body ends *)
      let building = match s.s with
        | Assign (v, _) -> Option.map fst (Hashtbl.find_opt Class_consts.constant_of v.vname)
        | _ -> None in
      (* a standard module's class may give its attributes values of its own (`timedelta.min`,
         `timezone.utc`), which CPython assigns after the class statement, as this assignment runs *)
      let own_allowed = if Stdmods.is_std_module mod_name then building else None in
      let later_def name = match Hashtbl.find_opt defs_at name with
        | Some l when (l > line || (Some name = building && l <> line)) && Some name <> own_allowed -> Some l
        | _ -> None in
      let later_text who verb name l =
        let name = Syntax.Memo.shown name in
        let what = if who = "" then name ^ " is" else Printf.sprintf "%s %s %s, which is" who verb name in
        Printf.sprintf "%s defined only later in the module's top (line %d): CPython raises NameError here (define it before this line)" what l in
      let later who verb name l = note (later_text who verb name l) in
      (* a scope's uses of the names the top binds by a def, a class or an import *)
      let uses who md (loc : loc) =
        if md = mod_name then
          List.iter (fun (u : W.top_use) ->
              if (u.tu_line > line || (who <> "" && Some u.tu_name = building)) && Some u.tu_name <> own_allowed then begin
                if u.tu_import then
                  note_use ~import:true
                    (Printf.sprintf "%s %s, which the import at line %d binds only later in the module's top: CPython raises NameError here (import it before this line)"
                       (if who = "" then "this line uses" else who ^ " uses") u.tu_name u.tu_line)
                else note_use ~import:false (later_text who "uses" u.tu_name u.tu_line)
              end) (W.uses_in_scope md loc) in
      let rec dunders names ~deep (t : ty) =
        let cs = if deep then classes_in_ty [] t else match t with TClass c | TOptional (TClass c) when not c.cbuiltin -> [ c ] | _ -> [] in
        List.iter (fun c -> List.iter (fun n -> match find_method c n with Some m -> meth m | None -> ()) names) cs;
        if List.mem "__repr__" names then List.iter func (Runtime_calls.enum_texts t)
      (* a call of a function value of type [t] *)
      and value_call (t : ty) =
        rely !local_inited;   (* (what it calls is followed with all of them) *)
        let key = Types.shape 3 t in
        let done_ = match List.find_opt (fun (u, _) -> equal_ty t u) (Hashtbl.find_all called key) with
          | Some (_, d) -> d
          | None -> let d = ref (-1, []) in Hashtbl.add called key (t, d); calls_here := t :: !calls_here; d in
        let count = !taken_count and now = !local_inited in
        if not (fst !done_ = count && List.for_all (fun md -> List.mem md now) (snd !done_)) then begin
          List.iter (fun (_, f, ran) -> after ran (fun () -> func f)) (taken_as t);
          done_ := (count, now)
        end
      and after ran follow =
        let saved = !local_inited in
        local_inited := List.filter (fun md -> not (has_run md || List.mem md saved)) ran @ saved;
        follow ();
        local_inited := saved
      (* a function value made: followed where a call may run it *)
      and take (t : ty) (f : func) =
        rely !local_inited;
        let key = func_key f in
        if not (List.exists (fun (t', f', ran) -> f' == f && equal_ty t t' && ran = !local_inited) (Hashtbl.find_all taken_of key)) then begin
          let made = (t, f, !local_inited) in
          taken := made :: !taken; Hashtbl.add taken_of key made;
          incr taken_count;
          match t with
          | TFunc (ps, r) ->
            let k = Types.outsides ps r in
            Hashtbl.replace taken_by k ((!taken_count, made) :: Option.value (Hashtbl.find_opt taken_by k) ~default:[])
          | _ -> taken_other := true
        end;
        if List.exists (fun t' -> ty_match t' t) !calls_here then func f
      (* one of the things that the code does, as Init_facts found them *)
      and act ~direct who (a : Init_facts.act) =
        match a with
        | Dynamic ->
          List.iter (fun (v : var) -> if not (definite v || v.vmaybe || Def_defaults.is_hidden v.vname) && read_later ~line v.vname then v.vmaybe <- true) vars
        | Reads v when mine v ->
          if direct || cyclic && !reader <> mod_name then ()
          (* (who = "": a comprehension's of the statement itself, whose reads are Defassign's too) *)
          (* (dynamic code: the NameError when it runs) *)
          else if who <> "" && not (List.memq v !assigned) then begin
            if unbound v || Hashtbl.mem dynamic_mods mod_name || Hashtbl.mem mixed_mods mod_name then v.vmaybe <- true
            else note (Printf.sprintf "%s reads module variable %s, which is assigned only later in the module's top: CPython raises NameError here (assign %s before this line)"
                         who v.vname v.vname)
          end
          else if not (definite v) then v.vmaybe <- true
        | Reads { vglobal = Some md; vname; _ } ->
          if md = mod_name || has_run md then ()
          else if List.mem md !local_inited then rely [ md ]
          else
            let what = if who = "" then "this line reads" else who ^ " reads" in
            note ~foreign:true (Printf.sprintf "%s %s of module %s before the import that runs that module's top: CPython raises NameError here (import %s before this line)"
                    what vname (py_name md) (py_name md))
        | Reads _ -> ()
        | Calls f when is_init f && f.fmod <> mod_name -> if direct then (run_init f; Hashtbl.iter (fun _ (_, d) -> d := (-1, [])) called)
        | Calls f ->
          if f.fmod = mod_name then Option.iter (later who "calls" f.name) (later_def f.name);
          func f
        | Names (t, f) ->
          if f.fmod = mod_name then Option.iter (later who "uses" f.name) (later_def f.name);
          take t f
        | Closes (t, f) -> take t f
        | Calls_value t -> value_call t
        | Calls_method m -> meth m
        | Makes c ->
          let g = generic_of c in
          if g.cmod = mod_name then Option.iter (later who "makes" g.cname) (later_def g.cname);
          Option.iter meth (find_method c "__init__");
          Option.iter meth (ctor_meth c)
        | Dunders (names, deep, t) -> dunders names ~deep t
        | Sets v -> if who <> "" && mine v then called_sets := v :: !called_sets
      (* a function's or a method's body: its own imports (statements of the body itself) run the
         modules they import, for the code after them *)
      and scoped who key (b : stmt list) =
        let saved = !local_inited in
        List.iter (fun (p : Init_facts.part) ->
            let before = !local_inited in
            List.iter (fun g -> local_inited := imported_by !local_inited g) p.inside;
            List.iter (act ~direct:false who) p.acts;
            local_inited := before;
            Option.iter (fun g -> local_inited := imported_by !local_inited g) p.import) (Init_facts.of_body key b);
        local_inited := saved
      (* the code of a function or a method of another module: what called it had that module's function or object, so
         that the import has run, in whatever function it is *)
      and follow who key md (b : stmt list) =
        let saved = !reader and ran = !local_inited in
        reader := md;
        if md <> mod_name then local_inited := (match Hashtbl.find_opt mod_inits md with Some g -> imported_by ran g | None -> ran);
        scoped who key b;
        reader := saved;
        local_inited := ran
      and func (f : func) =
        if (match init with Some i -> f != i | None -> true) then let key = func_key f in visit key @@ fun () ->
          let who = if f.name = "lambda" then "a lambda" else f.name ^ "()" in
          uses who f.fmod f.floc_;
          Unchanged.ask f.fmod f.name f.floc_;
          follow who key f.fmod f.body
      and meth (m : meth) =
        let key = meth_key m in
        visit key @@ fun () ->
          let who = m.mcls.cname ^ "." ^ m.mname ^ "()" in
          uses who m.mcls.cmod m.mloc;
          Unchanged.ask m.mcls.cmod (m.mcls.cname ^ "." ^ m.mname) m.mloc;
          follow who key m.mcls.cmod m.mbody;
          (* a dataclass's generated __init__ runs its __post_init__ *)
          if is_dinit m then Option.iter meth (find_method m.mcls "__post_init__");
          (* a default __format__ is str(self), a default __str__ repr(self) *)
          if List.mem m.mname Init_facts.text_dunders then
            List.iter (fun n -> match find_method m.mcls n with Some o -> meth o | None -> ()) Init_facts.text_dunders;
          (* what a call of it may run: an override in a subclass (not one whose class statement
             has not run: it has no object yet) *)
          let rec subs (c : cls) =
            List.iter (fun (k : cls) ->
                if not (k.cmod = mod_name && later_def k.cname <> None) then begin
                  (match List.find_opt (fun (o : meth) -> o.mname = m.mname) k.methods with Some o -> meth o | None -> ());
                  subs k
                end) c.subclasses in
          subs m.mcls in
      (* (a module that a loaded one may come to: whatever this statement calls or imports may load one, which calls any function here) *)
      if Hashtbl.mem Early_reads.open_to_loaded mod_name && not (runs_nothing s) then
        List.iter (fun v -> if not (definite v) then v.vmaybe <- true) vars;
      (* the statement's uses, its own expressions (its reads of this module's variables are
         Defassign's), then the code it calls *)
      (* (a default's variable is assigned by the def statement, whose scope is its own) *)
      let of_default = match s.s with Assign (v, _) -> Def_defaults.is_hidden v.vname || String.starts_with ~prefix:Syntax.Made.dyn_default v.vname | _ -> false in
      uses "" mod_name (if of_default then W.def_time (top_of s.sloc) else top_of s.sloc);
      List.iter (act ~direct:true "") (Init_facts.of_exprs (block_exprs [ s ]));
      List.iter (act ~direct:true "") (Init_facts.of_statements iter_stmt [ s ]);
      (match (!hir, !use) with
       | (None | Some (_, true)), Some (msg, true) -> error s.sloc "%s" msg
       | Some (msg, _), _ | None, Some (msg, _) -> error s.sloc "%s" msg
       | None, None -> ());
      (* what the statement assigns, in any of its blocks, and what the code it calls does *)
      let set (v : var) = if mine v then assigned := v :: !assigned in
      List.iter set !called_sets;
      called_sets := [];
      iter_stmt (fun (st : stmt) ->
          match st.s with
          | Assign (_, x) when Defassign.is_unbound_value x -> ()
          | Assign (v, _) | AugLocal (v, _, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> set v
          | Unpack (vs, _) -> List.iter set vs
          | With (_, Some v, _, _, _) -> set v
          | Try (_, hs, _, _) -> List.iter (fun (h : handler) -> Option.iter set h.hvar) hs
          | _ -> ()) s;
      Defassign.quiet := true;
      paths := Fun.protect ~finally:(fun () -> Defassign.quiet := false) (fun () -> Defassign.block !paths [ s ])) (List.filter (fun s -> not (asks_hash s)) stmts);
  List.iter (fun (v : var) -> if not (definite v) then v.vmaybe <- true) vars

(* The flag of a module variable the top may leave unassigned (var.vmaybe): a bool module
   variable, false until the top assigns the variable, which a function's read tests
   (Lexpr: snakehead::module_var). *)
let flag_name (v : var) = Names.hidden ("set_" ^ v.vname)

let flags : (int, var) Hashtbl.t = Hashtbl.create 8

let flag_var (v : var) =
  match Hashtbl.find_opt flags v.vid with
  | Some f -> f
  | None ->
    let f = new_var (flag_name v) TBool in
    f.vglobal <- v.vglobal;
    Hashtbl.replace flags v.vid f;
    f

(* The initialisation's statements with each such variable's flag set where it is assigned:
   after an assignment, at the start of a loop's body (its target), a with's body, a handler.
   [want]: the variables flagged (a variable a module of its import cycle may read before the
   compound statement assigning it has run, PR 4c, has one too: Front_cycles.cycle_guards). *)
let rec set_flags ?(want = fun (v : var) -> v.vmaybe) (b : stmt list) =
  let set_flags = set_flags ~want in
  (* (an expression's: `(x := 1)`, a comprehension's) *)
  let sets (x : expr) = List.exists (exists_stmt (fun s -> match s.s with Assign (v, _) -> want v | _ -> false)) (List.concat (comp_blocks x)) in
  let rec expr x = if sets x then Guards.map_children expr set_flags x else x in
  List.concat_map (fun (s : stmt) ->
      let s = if List.exists sets (stmt_exprs s) then Guards.map_stmt expr Fun.id s else s in
      let set vs = List.filter_map (fun (v : var) ->
          if want v then Some (mk_stmt (Assign (flag_var v, mk (Bool true) TBool s.sloc)) s.sloc) else None) vs in
      (* the end of an except clause, however it is left, unbinds the variable of its `as` name *)
      let unset (h : handler) body =
        match h.hunbind with
        | Some v when want v ->
          [ mk_stmt (Try (body, [], [], [ mk_stmt (Assign (flag_var v, mk (Bool false) TBool h.hloc)) h.hloc ])) h.hloc ]
        | _ -> body in
      let s' = match s.s with
        | If (c, a, o) -> { s with s = If (c, set_flags a, set_flags o) }
        | While (c, body) -> { s with s = While (c, set_flags body) }
        | ForRange (v, a, z, st, body) -> { s with s = ForRange (v, a, z, st, set [ v ] @ set_flags body) }
        | ForList (v, l, body) -> { s with s = ForList (v, l, set [ v ] @ set_flags body) }
        | ForIter (v, g, body) -> { s with s = ForIter (v, g, set [ v ] @ set_flags body) }
        | With (m, v, en, ex, body) -> { s with s = With (m, v, en, ex, set (Option.to_list v) @ set_flags body) }
        | Try (body, hs, o, f) ->
          { s with s = Try (set_flags body, List.map (fun (h : handler) -> { h with hbody = set (Option.to_list h.hvar) @ unset h (set_flags h.hbody) }) hs,
                            set_flags o, set_flags f) }
        | _ -> s in
      s' :: (match s.s with Assign (v, x) when Defassign.is_unbound_value x -> if want v then [ mk_stmt (Assign (flag_var v, mk (Bool false) TBool s.sloc)) s.sloc ] else []
                                 | Assign (v, _) -> set [ v ] | Unpack (vs, _) -> set vs | _ -> [])) b

(* What the top's definitions run where they are, which the initialisation does not: a def's
   decorators and defaults, a class's bases, decorators and body (its fields' defaults, its
   methods' defaults), a constant's value. A name the top binds by a def, a class, an import or
   a constant used there before the statement binding it is CPython's NameError, rejected when
   compiling (W.top_uses; annotations are not uses: CPython evaluates them lazily). *)
let check_def_time ~mod_name (body : A.stmt list) =
  let around n = function Some c -> String.starts_with ~prefix:(n ^ ".") c | None -> false in
  let inside own n = match own with Some c -> String.starts_with ~prefix:(c ^ ".") n | None -> false in
  List.iter (fun (s : A.stmt) ->
      let scope = match s.s with
        | A.FunctionDef f -> Some (W.def_time s.sloc, Printf.sprintf "the def statement of %s" f.fname)
        | A.ClassDef c -> Some (s.sloc, Printf.sprintf "the class statement of %s" c.cname)
        | A.AnnAssign ({ desc = A.Name (n, _); _ }, _, Some _, _) when W.is_module_constant s -> Some (s.sloc, Printf.sprintf "constant %s" n)
        | _ -> None in
      (* a class's own name in its body: bound only when the class statement ends *)
      let own = match s.s with A.ClassDef c -> Some c.cname | _ -> None in
      Option.iter (fun (loc, what) ->
          let late = List.filter (fun (u : W.top_use) -> 
              (* (a constant of a class names its variable, assigned after the class: Class_consts) *)
              not (Hashtbl.mem Class_consts.constant_of u.tu_name && own <> None && u.tu_line <= s.sloc.end_line)
              (* (a class defined inside this one is there above it, though its line is below: Syntax.Nested) *)
              && not (inside own u.tu_name)
              && (u.tu_line > s.sloc.line || (Some u.tu_name = own && u.tu_line = s.sloc.line) || around u.tu_name own))
              (W.uses_in_scope mod_name loc) in
          match List.sort (fun (a : W.top_use) b -> compare a.tu_line b.tu_line) late with
          | [] -> ()
          | u :: _ when u.tu_import ->
            error s.sloc "%s uses %s, which the import at line %d binds only later in the module's top: CPython raises NameError here (import it before this line)"
              what u.tu_name u.tu_line
          | u :: _ when Some u.tu_name = own || around u.tu_name own ->
            error s.sloc "%s uses %s itself, which is bound only when the class statement ends: CPython raises NameError here (use it in a method's body, or after the class)"
              what u.tu_name
          | u :: _ ->
            error s.sloc "%s uses %s, which is defined only later in the module's top (line %d): CPython raises NameError here (define it before this line)"
              what u.tu_name u.tu_line) scope) body

(* The first module's start, `$start` (C++ snk_h_start), when it has an initialisation: the
   initialisation (the module's top, `if __name__ == "__main__":` blocks included), then the
   function the main guard calls, if it has one (unless the initialisation calls it, where the
   guard is: [main] None). The generated main runs it. *)
let module_start mod_name ~(loc : A.loc) ?(main_loc = loc) (init : func) (main : func option) =
  let name = Names.hidden "start" in
  let args = { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
  let fast = { A.fname = name; fargs = args; body = []; decorators = []; returns = None; type_params = []; is_async = false } in
  let call loc (f : func) = mk_stmt (ExprStmt (mk (Call (Func f, [], [])) TNone loc)) loc in
  (* main's call at the guard's line: a frame of the start (the register VM shows one as
     <module>) is at the guard's call, as CPython's module frame is *)
  make_func ~fmod:mod_name ~name ~fsig:{ params = []; ret = TNone } ~floc:loc
    ~body:(call loc init :: List.map (call main_loc) (Option.to_list main)) fast

(* The function the main guard calls: `def main() -> None`. *)
let main_function menv main =
  match main with
  | Some (name, loc) -> (
    match Hashtbl.find_opt menv.globals name with
    | Some (GFunc fn) ->
      if fn.fsig.params <> [] || (fn.fsig.ret <> TNone && not (Implicit.is_placeholder fn.fsig.ret)) then error loc "%s must be `def %s() -> None`" name name;
      Some fn
    | _ -> error loc "%s is not a function" name)
  | None -> None

(* The module's items in source order; an Enum's methods and the generator functions of
   generator methods after all the definitions (they may use any of them). *)
let module_items menv (ordered : A.stmt list) enum_methods gen_method_funcs =
  let items = List.filter_map (fun (s : A.stmt) ->
      match W.def_name s with
      | None -> None
      | Some n -> (
        match Hashtbl.find_opt menv.globals n with
        | Some (GClass c) when c.ckind = CKProtocol && c.tparams <> [] -> None   (* (its instances stand for it: Front) *)
        | Some (GClass c) -> Some (IClass c)
        | Some (GFunc f) -> Some (IFunc f)
        | Some (GConst { kty = TStr; _ }) -> None   (* read as its literal where it is used *)
        | Some (GConst k) -> Some (IConst k)
        | Some (GEnum en) -> Some (IEnum en)
        | _ -> None)) ordered in
  let items = items @ List.concat_map (fun ((en : enum_), _) ->
      List.map (fun (_, f) -> IFunc f) en.emethods @ List.map (fun f -> IFunc f) (Option.to_list en.estr @ Option.to_list en.erepr))
      enum_methods in
  items @ List.map (fun f -> IFunc f) gen_method_funcs

(* [bindings]: names other modules of the program give it (`from m import x`, and `m.x`
   rewritten as the name "m.x" by the loader); [reachable]: its definitions the program
   reaches (found by the loader, from the main guard or the public names of the first
   module, [root]); [imports]: the modules it imports; [imported]: the names its imports
   bind. *)
let () = ensure_fields_hook := fun c ->
    if not c.fields_done then
      ensure_fields { globals = Hashtbl.create 1 } c ~reader:(make_scope { globals = Hashtbl.create 1 } ~self_cls:None ~ret:TNone ~in_init:false ~gen_elt:None [] [])

(* What the checker keeps of the module it is checking between two of its phases (Context's
   per-module tables, the walkers' module): saved when a cycle's check moves on to another
   member, put back when it returns to this one (check_cycle). *)
type module_state = {
  ms_mod : string;
  ms_body : A.stmt list;
  ms_foreign : (string, unit) Hashtbl.t;
  ms_closures : func list;
  ms_method_closures : (func * cls) list;
  ms_lifted : func list;
  ms_in_progress : (string, unit) Hashtbl.t;
  ms_pending : (string, unit) Hashtbl.t;
}

let save_state () =
  { ms_mod = !cur_mod; ms_body = !W.module_body; ms_foreign = !W.module_foreign; ms_closures = mctx.closures;
    ms_method_closures = mctx.method_closures; ms_lifted = mctx.lifted; ms_in_progress = Hashtbl.copy mctx.in_progress;
    ms_pending = Hashtbl.copy pending_vars }

let restore_state s =
  let refill dst src = Hashtbl.reset dst; Hashtbl.iter (Hashtbl.replace dst) src in
  enter_mod s.ms_mod;
  W.module_body := s.ms_body;
  W.module_foreign := s.ms_foreign;
  mctx.closures <- s.ms_closures;
  mctx.method_closures <- s.ms_method_closures;
  mctx.lifted <- s.ms_lifted;
  refill mctx.in_progress s.ms_in_progress;
  refill pending_vars s.ms_pending

(* A module's check as phases (check_module runs them back to back): the declarations of
   each kind before the next kind, then the initialisation, the bodies and what needs the
   whole module. A module of an import cycle runs each phase after the members before it in
   the cycle have run that phase (check_cycle), so its annotations, bases and calls can name
   theirs and theirs its own. [refresh]: before each phase, the names its imports bind that
   the members have declared since (its [bindings] are those declared before it starts);
   [foreign]: names its imports bind to another module's variables, besides the [bindings]
   that are (a member's not declared yet); [cyclic]: every member gets an initialisation (a
   member's import of another runs the other's, whichever has statements). *)
let module_phases ~mod_name ~file ~source ?(stubs : Project.stubspec list = []) ?(bindings = []) ?(refresh = fun () -> [])
    ?(foreign = []) ?(cyclic = false) ?(beside = []) ~reachable ~root ?(imports = []) ?(imported = []) (m : A.module_) =
  let menv_ = ref None in
  let menv () = Option.get !menv_ in
  let top = ref None and classes = ref [] and enum_methods = ref [] and ordered = ref [] and gen_methods = ref [] in
  let funcs = ref [] and init_stmts = ref [] and guard_in_init = ref None and enum_funcs = ref [] and class_methods = ref [] in
  let gen_method_funcs = ref [] and init_result = ref (None, [], []) and bodies = ref ([], []) in
  let refresh_bindings () =
    let menv = menv () in
    List.iter (fun (n, g) -> if not (Hashtbl.mem menv.globals n) then Hashtbl.replace menv.globals n g) (refresh ()) in
  let p0 () =
    reset_module ();
    enter_mod mod_name;
    Hashtbl.filter_map_inplace (fun (md, _, _) f -> if md = mod_name then None else Some f) cffi_funcs;
    W.module_body := m.body;
    Hashtbl.replace module_bodies mod_name m.body;
    Hashtbl.remove module_sets mod_name;
    (* a Final whose value names another module's variable is a variable *)
    let fg = Hashtbl.create 8 in
    List.iter (fun (n, g) -> match g with GVar _ -> Hashtbl.replace fg n () | _ -> ()) bindings;
    List.iter (fun n -> Hashtbl.replace fg n ()) foreign;
    W.module_foreign := fg;
    Option.iter (fun pyname -> Stdmods.check_module_name ~pyname) (Hashtbl.find_opt mod_pynames mod_name);
    menv_ := Some (module_env mod_name bindings);
    let menv = menv () in
    let host_imports, all, main, defs = module_top menv ~mod_name ~stubs ~root m.body in
    top := Some (host_imports, all, main, defs);
    (* nothing may run at import time that the compiled program would skip *)
    let type_checking = match Hashtbl.find_opt menv.globals "TYPE_CHECKING" with Some (GTyping "TYPE_CHECKING") -> true | _ -> false in
    module_shape ~type_checking m.body;
    (* public names: __all__, or those not starting with _ *)
    (match all with
     | Some names ->
       let loc_of n = match W.dunder_all m.body with
         | Some xs -> (match List.find_opt (fun (x : A.expr) -> x.desc = A.Constant (A.Str n)) xs with Some x -> x.loc | None -> A.no_loc)
         | None -> A.no_loc in
       List.iter (fun n -> if not (Hashtbl.mem defs n || List.mem n imported) then error (loc_of n) "__all__ names %s, which is not defined" n) names
     | None -> ());
    (match main with
     | Some (name, loc) when not (Hashtbl.mem defs name) -> error loc "entry %s is not defined" name
     | _ -> ());
    let reached = Hashtbl.create 32 in
    List.iter (fun n -> if Hashtbl.mem defs n then Hashtbl.replace reached n ()) reachable;
    ordered := List.filter (fun (s : A.stmt) ->
        match W.def_name s with Some n -> Hashtbl.mem reached n && Hashtbl.find defs n == s | None -> false) m.body in
  (* Enums, then classes, so that annotations can name them *)
  let p1 () =
    let menv = menv () in
    let check_value v = check_expr (make_scope menv ~self_cls:None ~ret:TNone ~in_init:false ~gen_elt:None [] []) v in
    enum_methods := declare_enums menv ~check_value !ordered;
    classes := declare_classes menv mod_name !ordered in
  let p2 () =
    let menv = menv () in
    declare_aliases menv ~ordered:!ordered m.body;
    List.iter (class_header menv) !classes;
    Total_ordering.note !classes;
    declare_constants menv ~const:const_expr mod_name !ordered;
    early_value_structs menv !classes in
  let p3 () =
    let menv = menv () in
    (* again, now that the value structs are known: `OptReg: TypeAlias = Reg | None` of a value
       struct Reg is a union, not a pointer *)
    declare_aliases menv ~ordered:!ordered m.body;
    classes := Eq_object.expand menv (Total_ordering.expand ~md:mod_name !ordered !classes);
    gen_methods := List.concat_map (class_members menv ~const:const_expr) !classes in
  let p3b () =
    let menv = menv () in
    protocol_members !classes;
    List.iter (fun (c, _, _) -> if is_protocol c && c.tparams <> [] then Types.protocol_ready c) !classes;
    List.iter (fun (c, _, _) -> leave_out c) !classes;
    check_bases !classes;
    overrides !classes;
    dynamic_instances !classes;
    add_default_trampolines !classes;
    value_structs !classes;
    add_makers menv !classes;
    two_phase_classes !classes;
    resolve_tags menv !classes in
  (* the module's variables, and the initialisation's statements: a module alone declares them
     after its functions (a def's default cannot name one); a cycle's members declare them a
     phase earlier, so that a default can read another member's variable, guarded at run time
     (p3c) *)
  let declare_init () =
    let menv = menv () in
    let type_checking = match Hashtbl.find_opt menv.globals "TYPE_CHECKING" with Some (GTyping "TYPE_CHECKING") -> true | _ -> false in
    let stmts = init_statements ~type_checking ~root m.body in
    (* the first module's main guard with statements of the initialisation after it: its call
       runs where the guard is, inside the initialisation, as in CPython (those statements run
       after it) *)
    guard_in_init := (match W.main_guard m.body with
      | Some (name, gloc) when root && List.exists (fun (s : A.stmt) -> s.sloc.line > gloc.line) stmts ->
        Some (name, gloc)
      | _ -> None);
    init_stmts := (match !guard_in_init with
      | None -> stmts
      | Some (name, gloc) ->
        let call = { A.s = A.Expr { desc = A.Call ({ desc = A.Name (name, A.Made); loc = gloc }, [], []); loc = gloc }; sloc = gloc } in
        let before, after = List.partition (fun (s : A.stmt) -> s.sloc.line < gloc.line) stmts in
        before @ (call :: after));
    declare_module_vars menv mod_name !init_stmts in
  let p3c () = declare_init () in
  let p4 () =
    let menv = menv () in
    funcs := declare_functions menv ~const:const_expr mod_name !ordered;
    if not cyclic then declare_init ();
    declare_overloads menv ~const:const_expr m.body;
    let ef, cm = enum_functions menv ~const:const_expr mod_name !enum_methods in
    enum_funcs := ef;
    class_methods := cm;
    gen_method_funcs := generator_method_functions menv ~const:const_expr mod_name !gen_methods;
    (* in a cycle, the initialisation's function exists before any member's is checked: a
       member's import of this one runs it *)
    if cyclic then ignore (module_init_shell mod_name ~loc:(init_loc !init_stmts)) in
  (* (dynamic code's abstract classes: what a call of one as a value raises) *)
  let abstract_notes () =
    if not (Hashtbl.mem dynamic_mods mod_name) || Stdmods.is_std_module mod_name then []
    else List.filter_map (fun ((c : cls), _, (s : A.stmt)) ->
        if c.tparams = [] && c.ckind = CKPlain && Stdmods.checks_abstract c && Stdmods.missing_abstract c <> None then
          Some { s with s = A.Expr (a_call Names.abstract [ a_name c.cname s.sloc ] s.sloc) }
        else None) !classes in
  let init () =
    init_stmts := abstract_notes () @ !init_stmts;
    init_result := module_init (menv ()) mod_name ~loc:(init_loc !init_stmts) ~keep:cyclic !init_stmts in
  (* the initialisation, then the bodies: one phase in a module alone (check_bodies runs the
     initialisation first), two in a cycle, where every member's initialisation types its
     variables before any member's bodies read them *)
  let p5 () = bodies := check_bodies ~init (menv ()) !classes (!funcs @ !enum_funcs @ !gen_method_funcs) ~class_methods:!class_methods in
  let p5a () = mctx.method_closures <- []; init () in
  (* every member's classes have their fields (from their __init__) before any member's bodies
     read them: a subclass in one member reads its base's, in another *)
  let p5e () =
    let menv = menv () in
    let dummy = make_scope menv ~self_cls:None ~ret:TNone ~in_init:false ~gen_elt:None [] [] in
    List.iter (fun (cls, _, _) -> ensure_fields menv cls ~reader:dummy) !classes in
  let p5b () =
    bodies := check_bodies ~reset:false (menv ()) !classes (!funcs @ !enum_funcs @ !gen_method_funcs) ~class_methods:!class_methods in
  let finish () =
    let menv = menv () in
    let host_imports, all, main, _ = Option.get !top in
    let public n =
      (* (the compiler calls the variants for objects from other modules) *)
      (List.mem mod_name [ "bisect"; "heapq" ] && String.ends_with ~suffix:"_objects" n)
      ||
      (* (a class's constant held in a variable of the module is as public as its class) *)
      let n = match Hashtbl.find_opt Class_consts.constant_of n with Some (c, _) -> c | None -> n in
      (* (a computed default is read where another module's call leaves the argument out) *)
      Def_defaults.is_hidden n || Syntax.Module_stores.is_setter n || Context.sets_for_loaded n || Hashtbl.mem Types.opened (mod_name, n) || Context.wanted_elsewhere mod_name n || (Context.kept_for_tests ~private_:(W.is_private n) n && not (Stdmods.is_std_module mod_name)) || (match all with Some names -> List.mem n names | None -> not (W.is_private n)) in
    let doc = W.docstring m.body in
    let closures, method_closures = !bodies in
    let init_fn, init_vars, init_closures = !init_result in
    let defs_at = Hashtbl.create 16 in
    List.iter (fun (s : A.stmt) ->
        match s.s with
        | A.FunctionDef f -> Hashtbl.replace defs_at f.fname s.sloc.line
        | A.ClassDef c -> Hashtbl.replace defs_at c.cname s.sloc.line
        | _ -> ()) m.body;
    (* the main guard's call, where it runs after the initialisation: what it calls runs before
       the definitions after the guard *)
    let guard_call = match (W.main_guard m.body, main_function menv main) with
      | Some (_, gloc), Some mf when root && !guard_in_init = None ->
        [ mk_stmt (ExprStmt (mk (Call (Func mf, [], [])) TNone gloc)) gloc ]
      | _ -> [] in
    let order_stmts = (match init_fn with Some i -> i.body | None -> []) @ guard_call in
    (* (a chunk of the REPL runs after all that was typed before it, in whatever order the program has it) *)
    let in_order = not (root && !Class_consts.open_ended) in
    let typed = !Implicit.active && Hashtbl.length Types.mixed_mods = 0 && Hashtbl.length Types.marked_mods = 0 in
    if order_stmts <> [] && in_order then
      Runtime_calls.keeping_classes (fun () ->
          check_init_order ~cyclic ~read_later:(Early_reads.may_read ~beside m.body) ~defs_at ~tops:(List.map (fun (s : A.stmt) -> s.sloc) m.body) ~mod_name ?init:init_fn order_stmts init_vars);
    Option.iter (fun (i : func) -> if List.exists (fun (v : var) -> v.vmaybe) init_vars then i.body <- set_flags i.body) init_fn;
    (* a function that rebinds such a variable (`global x`) sets its flag too *)
    let flag_functions = List.exists (fun (v : var) -> v.vmaybe && is_rebound v) init_vars in
    if in_order then check_def_time ~mod_name m.body;
    let closures = List.map (fun c -> (c, Option.get init_fn)) init_closures @ closures in
    List.iter (fun (cls, _, _) -> if public cls.cname then cls.host_export <- true) !classes;
    let main = main_function menv main in
    let start = match init_fn with
      | Some i when root ->
        (* the guard's call statement, `main()` inside the `if` *)
        let main_loc = List.fold_left (fun acc (s : A.stmt) ->
            match (W.is_main_guard s, s.s) with
            | Some _, A.If (_, [ call ], _) -> Some call.sloc
            | _ -> acc) None m.body in
        Some (module_start mod_name ~loc:(match main with Some mf -> mf.floc_ | None -> i.floc_) ?main_loc i (if !guard_in_init = None then main else None))
      | _ -> None in
    let items = List.filter (function IFunc f -> not (Hashtbl.mem read_failed (f.fmod, f.floc_)) | _ -> true) (module_items menv !ordered !enum_methods !gen_method_funcs)
                @ List.map (fun f -> IFunc f) mctx.lifted
                @ List.map (fun f -> IFunc f) (Option.to_list init_fn @ Option.to_list start) in
    (* (of a program's dynamic code every module may have a class of another's as a type that is found: vectors that hold a `_Node`) *)
    let private_names = (if Hashtbl.mem Types.mixed_mods mod_name then [] else List.filter (fun n -> not (public n)) (List.filter_map W.def_name !ordered))
                        @ List.map (fun (f : func) -> f.name) mctx.lifted in
    if flag_functions then begin
      List.iter (function
          | IFunc f when not (match init_fn with Some i -> i == f | None -> false) -> f.body <- set_flags f.body
          | IClass c -> List.iter (fun (mt : meth) -> mt.mbody <- set_flags mt.mbody) c.methods
          | _ -> ()) items;
      List.iter (fun ((f : func), _) -> f.body <- set_flags f.body) closures;
      List.iter (fun ((f : func), _) -> f.body <- set_flags f.body) method_closures
    end;
    let m = { mod_name; file; source; doc; items; main; host_imports; private_names;
              stmt_locs = pctx.stmt_ids; closures; method_closures; imports } in
    Restrictions.check m;
    m in
  let refreshed f () = refresh_bindings (); f () in
  if cyclic then
    ([ p0; refreshed p1; refreshed p2; refreshed p3; refreshed p3b; refreshed p3c; refreshed p4; refreshed p5a; refreshed p5e; refreshed p5b ], refreshed finish)
  else ([ p0; p1; p2; p3; p3b; p4; p5 ], finish)

let check_module ~mod_name ~file ~source ?stubs ?bindings ~reachable ~root ?imports ?imported (m : A.module_) : module_ =
  let steps, finish = module_phases ~mod_name ~file ~source ?stubs ?bindings ~reachable ~root ?imports ?imported m in
  List.iter (fun f -> f ()) steps;
  finish ()

(* A module of an import cycle, as check_cycle takes it: module_phases's arguments, and how to
   find what its imports bind (the local name, the member's C++ and Python names, its name,
   and whether it is a bare `Final`). *)
type cycle_member = {
  cm_mod : string;
  cm_py : string;
  cm_file : string;
  cm_display : string;
  cm_source : string;
  cm_imports_of : (string * (string * string * string * bool)) list;
  cm_foreign : string list;
  cm_reachable : string list;
  cm_root : bool;
  cm_imports : string list;
  cm_imported : string list;
  cm_ast : A.module_;
}

(* The modules of an import cycle, in their order of initialisation (CPython's: the
   first to finish its top first): each phase of module_phases over every member before the
   next phase, so that each member's declarations of a kind are there when the others need
   them. Each member's checker state is saved between its phases. Gives the members' HIR. *)
let check_cycle ~stubs (members : cycle_member list) : module_ list =
  let bound (cm : cycle_member) =
    List.filter_map (fun (local, (c, _, x, _)) ->
        match Hashtbl.find_opt pctx.module_globals c with
        | Some g -> Option.map (fun gl -> (local, gl)) (Hashtbl.find_opt g x)
        | None -> None) cm.cm_imports_of in
  let pending (cm : cycle_member) =
    Hashtbl.reset cycle_pending;
    List.iter (fun (local, (c, py, x, final)) ->
        let known = match Hashtbl.find_opt pctx.module_globals c with Some g -> Hashtbl.mem g x | None -> false in
        if not known then Hashtbl.replace cycle_pending local (py, x, final)) cm.cm_imports_of in
  List.iter (fun (cm : cycle_member) ->
      Hashtbl.replace cycle_member_imports cm.cm_mod
        (List.map (fun (local, (c, py, x, final)) -> (local, c, py, x, final)) cm.cm_imports_of)) members;
  let runs = List.map (fun (cm : cycle_member) ->
      Syntax.Diag.file := cm.cm_display;
      let steps, finish =
        module_phases ~mod_name:cm.cm_mod ~file:cm.cm_file ~source:cm.cm_source ~stubs ~bindings:(bound cm)
          ~refresh:(fun () -> bound cm) ~foreign:cm.cm_foreign ~cyclic:true ~beside:(List.filter_map (fun o -> if o == cm then None else Some o.cm_ast) members) ~reachable:cm.cm_reachable ~root:cm.cm_root
          ~imports:cm.cm_imports ~imported:cm.cm_imported cm.cm_ast in
      (cm, ref steps, finish, ref None)) members in
  let in_member (cm, _, _, state) f =
    (match !state with Some s -> restore_state s | None -> Hashtbl.reset pending_vars);
    Syntax.Diag.file := cm.cm_display;
    pending cm;
    let r = Fun.protect ~finally:(fun () -> Hashtbl.reset cycle_pending) f in
    state := Some (save_state ());
    r in
  let rec phases () =
    if List.exists (fun (_, steps, _, _) -> !steps <> []) runs then begin
      List.iter (fun ((_, steps, _, _) as run) ->
          match !steps with
          | f :: rest -> steps := rest; in_member run f
          | [] -> ()) runs;
      phases ()
    end in
  phases ();
  List.map (fun ((_, _, finish, _) as run) -> in_member run finish) runs

(* A container whose items are of a type `T | Any` (Hir.TMaybe) where one of Ts is expected, or
   the other way round (Types.settled_items): mypy takes either for the other, but they are held
   apart. A new container of its items, each settled: a tuple's (which cannot change) always, and
   a list's or a dict's where the value is new, which nothing else holds. *)
let () =
  Types.std_result := (fun e -> match e.e with
      | Call ((Func f | Generic (f, _)), _, _) -> Stdmods.is_std_module f.fmod
      | Call ((Method m | GenericMethod (m, _)), _, _) -> Stdmods.is_std_module m.mcls.cmod
      | _ -> false);
  Types.settled_items := fun loc target (e : expr) ->
    match !Types.scope with
    | None -> None
    | Some fs ->
      let l = e.loc in
      let held k =
        bind_first ~always:true fs "settled" l e (fun x ->
            let name = match x.e with Local v -> v.vname | _ -> assert false in
            k (A.mk (A.Name (name, A.Made)) l)) in
      let v = A.mk (A.Name (Hidden.elt, A.Made)) l in
      let gen target iter = [ { A.target; iter; ifs = [] } ] in
      let checked = !any_checked || (match e.ty with TList (TAny | TTupleOf _) | TTupleOf TAny -> true | _ -> false) in
      let items t xs =
        let saved = !any_checked in
        any_checked := checked;
        Fun.protect ~finally:(fun () -> any_checked := saved)
          (fun () -> check_expr fs ~expected:(TList t) (A.mk (A.Comp (`List, [ v ], gen v xs)) l)) in
      let fresh = match e.e with Local _ | Field _ | Index _ | Self | Const _ | NotNone _ | UnionGet _ -> false | _ -> true in
      let must_be_fresh () =
        if not fresh then
          error loc "a %s where a %s is expected: they are held apart, so the value is not passed on as it is: give it that type where it is made (name: %s = ...)"
            (ty_name e.ty) (ty_name target) (ty_name target) in
      match target, e.ty with
      (* an iterator of dynamic code: a generator that walks it. (CPython takes any value, which a hint that says otherwise
         would let be walked twice) *)
      | (TIter TAny | TOptional (TIter TAny)), TAny ->
        let e_ d = A.mk d l in
        let call f xs = e_ (A.Call (a_name f l, xs, [])) and str s = e_ (A.Constant (A.Str s)) in
        Some (bind_first ~always:true fs "settled" l e (fun x ->
            let x = a_name (match x.e with Local v -> v.vname | _ -> assert false) l in
            let none = e_ (A.Compare (x, [ A.Is ], [ e_ (A.Constant A.None_) ])) in
            let other = e_ (A.UnaryOp (A.Not, call "hasattr" [ x; str "__next__" ])) in
            let optional = target <> TIter TAny in
            let test = if optional then e_ (A.BoolOp (A.And, [ e_ (A.UnaryOp (A.Not, none)); other ])) else other in
            let text = e_ (A.BinOp (str ("expected " ^ ty_name target ^ ", got "), A.Add, e_ (A.Attribute (call "type" [ x ], "__name__")))) in
            let parts = check_stmt fs (a_if test [ { A.s = A.Raise (Some (call "TypeError" [ text ]), None); sloc = l } ] [] l) in
            let walk = e_ (A.Comp (`Gen, [ v ], gen v x)) in
            let made = match check_expr fs walk with
              | { e = Comp (made, _); _ } as c -> (
                match List.rev made with
                | { s = Assign (_, { e = Call (Builtin { bk = AnyBox; _ }, [ g ], _); _ }); _ } :: before ->
                  let v = new_var (Hidden.part "settled_walk" l) (TIter TAny) in
                  { c with e = Comp (List.rev (mk_stmt (Assign (v, expect_ty l ~target:(TIter TAny) g)) l :: before), v); ty = TIter TAny }
                | _ -> error loc "internal error: a generator expression without its box")
              | _ -> error loc "internal error: a generator expression without its box" in
            let made = if optional then mk (IfExp (check_expr fs none, mk None_ target l, expect_ty l ~target made)) target l else made in
            let v = new_var (Hidden.part "settled_iter" l) target in
            mk (Comp (parts @ [ mk_stmt (Assign (v, made)) l ], v)) target l))
      | TList t, TList _ -> must_be_fresh (); Some (held (items t))
      | TTupleOf _, TTuple ts when not checked && not (dynamic_now ()) ->
        (* (a local's own items, read where it is) *)
        let held k = match e.e with
          | Local v when not v.boxed && v.vglobal = None && equal_ty v.vty e.ty && (match lookup_local fs v.vname with Some w -> w == v | None -> false) ->
            k (A.mk (A.Name (v.vname, A.Made)) l)
          | _ -> held k in
        Some (held (fun xs ->
            check_expr fs ~expected:target
              (A.mk (A.Tuple (List.mapi (fun k _ -> A.mk (A.Subscript (xs, A.mk (A.Constant (A.Int (string_of_int k))) l)) l) ts)) l)
            |> expect_ty loc ~target))
      | TTupleOf t, (TTupleOf _ | TTuple _) ->
        Some (held (fun xs ->
            let xs = match e.ty with
              | TTuple ts -> A.mk (A.List (List.mapi (fun k _ -> A.mk (A.Subscript (xs, A.mk (A.Constant (A.Int (string_of_int k))) l)) l) ts)) l
              | _ -> xs in
            call_rt (runtime ~allocates:(Some "copies the items into a tuple") (CFunc "snakehead::to_tuple")) target l [ items t xs ]))
      | TTuple ts, TTupleOf _ ->
        (* its length tested, as an unpacking does *)
        let names = List.mapi (fun k _ -> a_name (Hidden.unpacked l k) l) ts in
        List.iter (fun (n : A.expr) -> match n.desc with A.Name (n, _) -> Hashtbl.replace fs.local_names n () | _ -> ()) names;
        Some (bind_first ~always:true fs "settled" l e (fun x ->
            let name = match x.e with Local v -> v.vname | _ -> assert false in
            let parts = check_stmt fs { A.s = A.Assign ([ A.mk (A.Tuple names) l ], A.mk (A.Name (name, A.Made)) l); sloc = l } in
            let made = check_expr fs ~expected:target (A.mk (A.Tuple names) l) in
            let v = new_var (Hidden.part "settled_tuple" l) target in
            mk (Comp (parts @ [ mk_stmt (Assign (v, made)) l ], v)) target l))
      | TTuple ts, TTuple _ ->
        Some (held (fun xs ->
            check_expr fs ~expected:target
              (A.mk (A.Tuple (List.mapi (fun k _ -> A.mk (A.Subscript (xs, A.mk (A.Constant (A.Int (string_of_int k))) l)) l) ts)) l)))
      | TDict _, TDict _ ->
        must_be_fresh ();
        let k = A.mk (A.Name (Hidden.dict_key, A.Made)) l and v = A.mk (A.Name (Hidden.dict_value, A.Made)) l in
        Some (held (fun d ->
            let pairs = A.mk (A.Call (A.mk (A.Attribute (d, "items")) l, [], [])) l in
            comp_of fs ~expected:target l `Dict [ k; v ] (gen (A.mk (A.Tuple [ k; v ]) l) pairs)))
      | _ -> None

let () =
  Decl.empty_attribute := empty_attribute;
  Decl.late_attribute := (fun menv loc c f ->
      let t = part_of menv loc (Late_attributes.key ~md:c.cmod c.cname f) "late" in
      if not (Implicit.waits_in t) then Implicit.hints := (!cur_mod, loc, "self." ^ f, t, "") :: !Implicit.hints;
      t)
