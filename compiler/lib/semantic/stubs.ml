(* SPDX-License-Identifier: MIT *)
(* Host APIs: the stubs (.pyi) snakehead stubgen writes from a C++ header or module, read into
   the names they define and where their C++ comes from. A definition whose types Snakehead does
   not support yet is left out, with why ([unusable]). *)

module A = Syntax.Ast
open Hir
open Context

let error = Syntax.Diag.error

let decorator_name (d : A.expr) =
  match d.desc with
  | A.Name n -> Some (n, [])
  | A.Call ({ desc = A.Name n; _ }, args, []) -> Some (n, args)
  | _ -> None

let cpp_name loc (ds : A.expr list) =
  match
    List.find_map (fun d ->
        match decorator_name d with
        | Some ("cpp", [ { desc = A.Constant (A.Str q); _ } ]) -> Some q
        | _ -> None) ds
  with
  | Some q -> q
  | None -> error loc "a stub definition needs @cpp(\"C++ name\")"

let has_decorator name (ds : A.expr list) =
  List.exists (fun d -> match decorator_name d with Some (n, _) -> n = name | None -> false) ds

(* `@name.setter`: the property the method sets. *)
let setter_of (ds : A.expr list) =
  List.find_map (fun (d : A.expr) ->
      match d.desc with A.Attribute ({ desc = A.Name n; _ }, "setter") -> Some n | _ -> None) ds

(* The last part of a C++ qualified name. *)
let last_part q =
  match String.rindex_opt q ':' with Some i -> String.sub q (i + 1) (String.length q - i - 1) | None -> q

(* The definitions of stubs left out: "module.name" -> why. *)
let unusable : (string, string) Hashtbl.t = Hashtbl.create 8

(* The stubs read so far in this program, by file. *)
let cache : (string, (string, global) Hashtbl.t * host_import) Hashtbl.t = Hashtbl.create 4

(* The names a stub module defines, and where its C++ comes from ([signature]: the checker's,
   for its functions and methods). *)
(* A host function or method takes its parameters by position or keyword: C++ has no *args. *)
let plain (s : signature) = List.for_all (fun p -> p.pkind = Positional) s.params

(* The type an annotation names, read as a function's return type is. *)
let ann_type ~(signature : loc:A.loc -> menv -> A.funcdef -> is_method:bool -> signature) ~loc senv (ann : A.expr) =
  let f = { A.fname = "_"; fargs = { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] };
            body = []; decorators = []; returns = Some ann; type_params = []; is_async = false } in
  (signature ~loc senv f ~is_method:false).ret

(* A field of a host class a script reads and writes as the C++ member of the same name: only
   values the collector need not see (numbers, bools, tuples of them), so no barrier and no
   trace are needed. *)
let rec plain_value (t : ty) =
  match t with
  | TInt | TFloat | TBool | TFixed _ -> true
  | TTuple ts -> List.for_all plain_value ts
  | _ -> false

(* `name: Annotated[T, cpp("ns::name")]`: T and the C++ name. *)
let annotated_cpp (ann : A.expr) =
  match ann.desc with
  | A.Subscript ({ desc = A.Name "Annotated"; _ }, { desc = A.Tuple [ t; { desc = A.Call ({ desc = A.Name "cpp"; _ }, [ { desc = A.Constant (A.Str q); _ } ], []); _ } ]; _ }) ->
    Some (t, q)
  | _ -> None

let read ~(signature : loc:A.loc -> menv -> A.funcdef -> is_method:bool -> signature) (spec : Project.stubspec) =
  let file = spec.output in
  if not (Sys.file_exists file) then failwith (file ^ " does not exist: run snakehead stubgen");
  let m = Syntax.Parse.module_ (Syntax.Parse.read_file file) in
  let globals = Hashtbl.create 16 in
  let senv = { globals } in
  let origin = ref None in
  (* classes first, so that signatures can name them; Callable for function values passed to
     the host *)
  List.iter (fun (s : A.stmt) ->
      match s.s with
      | A.ImportFrom (Some ("collections.abc" | "typing"), names, 0) ->
        List.iter (fun (a : A.alias) -> if a.aname = "Callable" then Hashtbl.replace globals "Callable" (GTyping "Callable")) names
      | A.ClassDef c ->
        let cls = { (builtin_class c.cname None) with cbuiltin = false; chost = Some (cpp_name s.sloc c.cdecorators);
                                                      cloc = s.sloc } in
        Hashtbl.replace host_pymods (Option.get cls.chost) spec.module_name;
        all_classes := cls :: !all_classes;
        Hashtbl.replace globals c.cname (GClass cls)
      | _ -> ()) m.body;
  List.iter (fun (s : A.stmt) ->
      match s.s with
      | A.ClassDef c ->
        let cls = match Hashtbl.find globals c.cname with GClass k -> k | _ -> assert false in
        (* its base: a class of the stub, or a built-in exception (an exception class of the
           host's own, such as a scheduler's cancellation: its C++ derives from the runtime's
           class of that name, and scripts catch it as any exception) *)
        (match c.bases with
         | [ { desc = A.Name b; loc } ] -> (
           match Hashtbl.find_opt globals b with
           | Some (GClass bc) -> cls.base <- Some bc
           | _ -> (
             match List.assoc_opt b Exceptions.classes with
             | Some bc -> cls.base <- Some bc
             | None ->
               error A.no_loc "%s:%d: %s: unknown base class %s (neither a class of this stub nor a built-in exception)"
                 (Filename.basename file) loc.line c.cname b))
         | _ -> ());
        let bad (st : A.stmt) fmt =
          Printf.ksprintf (fun why -> error A.no_loc "%s:%d: %s" (Filename.basename file) st.sloc.line why) fmt in
        List.iter (fun (st : A.stmt) ->
            match st.s with
            | A.FunctionDef f when setter_of f.decorators <> None -> (
              (* `@name.setter` (with `@cpp("ns::Class::set_name")`): `obj.name = v` calls that
                 method, as a host method call (B17); it is not a method a script calls by name *)
              let n = Option.get (setter_of f.decorators) in
              let getter = match List.find_opt (fun (m : meth) -> m.mname = n) cls.methods with
                | Some g when n = f.fname && is_host_property g -> g
                | _ -> bad st "%s.%s: @%s.setter follows the @property %s of the same class" c.cname f.fname n n in
              match signature ~loc:st.sloc senv f ~is_method:true with
              | exception Syntax.Diag.Error (_, why) -> bad st "%s.%s: its setter: %s" c.cname n why
              | { params = [ p ]; ret = TNone } as msig when p.pkind = Positional && equal_ty p.pty getter.msig.ret ->
                if has_decorator "virtual" f.decorators || has_decorator "reenters" f.decorators then
                  bad st "%s.%s: a host property's setter is not virtual and does not re-enter script code" c.cname n;
                let cpp = cpp_name st.sloc f.decorators in
                let setter = { mname = last_part cpp; mcls = cls; msig; mbody = []; mloc = st.sloc; mdoc = None; mast = f;
                               mraises = []; mfails = true; mvirtual = false; moverrides = []; mnoalloc = None; mnoraise = None;
                               munsafe = None; mmono = [];
                               mhost = Some { cpp; reenters = false; allocates = has_decorator "allocates" f.decorators } } in
                let gcpp = (Option.get getter.mhost).cpp in
                (* (a stub may be read again in one process: the same property's setter is replaced) *)
                if Hashtbl.fold (fun g (s : meth) found -> found || (g <> gcpp && (Option.get s.mhost).cpp = cpp)) host_setters false then
                  bad st "%s.%s: %s is another property's setter already" c.cname n cpp;
                Hashtbl.replace host_setters gcpp setter
              | _ -> bad st "%s.%s: a host property's setter takes self and one value of the property's type, and returns None" c.cname n)
            | A.FunctionDef f -> (
              match signature ~loc:st.sloc senv f ~is_method:true with
              | exception Syntax.Diag.Error _ -> ()   (* types Snakehead does not support yet *)
              | msig when not (plain msig) -> ()
              | msig ->
                (* called through snakehead::host_call (SPEC.md 5.2 B17); a host method cannot
                   re-enter script code (B19: stubgen leaves such a method out) *)
                if has_decorator "reenters" f.decorators then
                  bad st "%s.%s: a host method cannot be @reenters: make it a host function (SPEC.md 5.2 B19)" c.cname f.fname;
                let mhost = Some { cpp = Option.get cls.chost ^ "::" ^ f.fname; reenters = false;
                                   allocates = has_decorator "allocates" f.decorators } in
                (* a read-only property: `obj.name` calls the method (it takes self alone) *)
                if has_decorator "property" f.decorators then begin
                  if msig.params <> [] || has_decorator "virtual" f.decorators then
                    error A.no_loc "%s:%d: %s.%s: a host property takes self alone and is not virtual"
                      (Filename.basename file) st.sloc.line c.cname f.fname;
                  Hashtbl.replace host_properties (Option.get cls.chost ^ "::" ^ f.fname) ()
                end;
                (* @not_overridable("why"): a script class may not override it *)
                List.iter (fun d ->
                    match decorator_name d with
                    | Some ("not_overridable", [ { desc = A.Constant (A.Str why); _ } ]) ->
                      Hashtbl.replace host_no_override (Option.get cls.chost ^ "::" ^ f.fname) why
                    | _ -> ()) f.decorators;
                cls.methods <- cls.methods @ [ { mname = f.fname; mcls = cls; msig; mbody = []; mloc = st.sloc; mdoc = None;
                                                 mast = f; mraises = []; mfails = true;
                                                 mvirtual = has_decorator "virtual" f.decorators; moverrides = [];
                                                 (* @noraise (SPEC.md 5.2 B5): the host's implementation
                                                    raises nothing, and every script override is checked *)
                                                 mnoalloc = None; mnoraise = (if has_decorator "noraise" f.decorators then Some st.sloc else None);
                                                 munsafe = None; mhost; mmono = [] } ])
            | A.AnnAssign ({ desc = A.Name n; _ }, ann, None, _) -> (
              (* a field: the C++ member of that name, read and written directly *)
              match ann_type ~signature ~loc:st.sloc senv ann with
              | exception Syntax.Diag.Error _ -> ()
              | t when plain_value t ->
                cls.fields <- cls.fields @ [ { fname = n; fty = t; fdefault = None; floc = st.sloc; fopts = plain_fopts () } ]
              | _ ->
                error A.no_loc "%s:%d: %s.%s: a host class's field holds a number, a bool or a tuple of them (a reference needs a method)"
                  (Filename.basename file) st.sloc.line c.cname n)
            | _ -> ()) c.cbody;
        cls.fields_done <- true
      | A.FunctionDef f -> (
        match signature ~loc:s.sloc senv f ~is_method:false with
        | exception Syntax.Diag.Error (_, why) -> Hashtbl.replace unusable (spec.module_name ^ "." ^ f.fname) why
        | fsig when not (plain fsig) ->
          Hashtbl.replace unusable (spec.module_name ^ "." ^ f.fname) "a host function with /, * or *args parameters is not supported"
        | fsig ->
          if has_decorator "noraise" f.decorators then
            error A.no_loc "%s:%d: %s: @noraise is for a host class's methods (SPEC.md 5.2 B5), not a host function"
              (Filename.basename file) s.sloc.line f.fname;
          let ext = { cpp = cpp_name s.sloc f.decorators; reenters = has_decorator "reenters" f.decorators;
                      allocates = has_decorator "allocates" f.decorators } in
          Hashtbl.replace globals f.fname
            (GFunc (make_func ~fails:true ~extern:ext ~fmod:"" ~name:f.fname ~fsig ~floc:s.sloc f)))
      | A.AnnAssign ({ desc = A.Name n; _ }, ann, None, _) when annotated_cpp ann <> None -> (
        (* a module variable of the host (`keyboard: Annotated[Keyboard, cpp("ns::keyboard")]`):
           the C++ variable itself wherever a script names it *)
        let t, q = Option.get (annotated_cpp ann) in
        match ann_type ~signature ~loc:s.sloc senv t with
        | exception Syntax.Diag.Error (_, why) -> Hashtbl.replace unusable (spec.module_name ^ "." ^ n) why
        | ty ->
          let k = { kname = n; kty = ty; kvalue = mk None_ TNone s.sloc; kint = None; kmod = ""; kruntime = Some (HostValue q);
                    kcls = None } in
          Hashtbl.replace globals n (GConst k))
      | A.AnnAssign ({ desc = A.Name "__cpp_module__"; _ }, _, Some { desc = A.Constant (A.Str n); _ }, _) ->
        origin := Some (HostModule n)
      | A.AnnAssign ({ desc = A.Name "__cpp_header__"; _ }, _, Some { desc = A.Constant (A.Str h); _ }, _) ->
        let header = match spec.header with Some h' -> h' | None -> Filename.concat (Filename.dirname file) h in
        origin := Some (HostHeader header)
      | _ -> ()) m.body;
  match !origin with
  | Some o -> (globals, o)
  | None -> error A.no_loc "%s names neither __cpp_module__ nor __cpp_header__" file

(* A stub is read once in a program: modules importing one host class share its record. *)
let load ~signature (spec : Project.stubspec) =
  match Hashtbl.find_opt cache spec.output with
  | Some r -> r
  | None -> let r = read ~signature spec in Hashtbl.replace cache spec.output r; r
