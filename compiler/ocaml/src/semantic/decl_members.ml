(* SPDX-License-Identifier: MIT *)
(* Declarations (Decl): the members of classes together: what a class may derive from, what overrides what, and the
   methods made between two that differ (bridges). *)

open Hir
open Context
open Types
open Decl_defaults
open Decl_signatures
open Decl_classes
open Decl_fields
module A = H1.Tree
module S = Syntax.Ast
module Lower = H1.Lower

let error = Syntax.Diag.error

(* The type, in an inference run, of an attribute that objects have of their own over a class's one that begins empty (Check) *)
(* ... of one that a method gives a value first, with the hint for its assignment *)
let late_attribute : (menv -> A.loc -> cls -> string -> ty) ref = ref (fun _ _ _ _ -> assert false)
let empty_attribute : (menv -> A.loc -> string -> A.expr -> ty option) ref = ref (fun _ _ _ _ -> None)

(* A class's members: dataclass fields (with their InitVars and KW_ONLY), ClassVars, and
   methods (their signatures), with its generic type parameters in scope; then what a
   dataclass and a subclass's __init__ need. Gives the generator methods (declare_method). *)
let class_members menv ~const (cls, (c : A.classdef), (_ : A.stmt)) =
  fctx.type_vars <- List.map (fun (t : A.type_param) -> t.tname) cls.tparams;
  fctx.cls <- Some cls;
  fctx.type_bounds <- type_param_bounds menv cls.tparams;
  Fun.protect ~finally:(fun () -> fctx.type_vars <- []; fctx.type_bounds <- []; fctx.cls <- None) @@ fun () ->
  let c = shared_names cls c in
  private_clashes cls c;
  let c = with_no_hash cls c in
  let own = ref [] and kw_marker = ref false in
  let class_kw = List.memq cls !dc_kw_only in
  let gens = List.concat (List.mapi (fun i (s : A.stmt) ->
      match s.s with
      | A.Expr { desc = A.Constant (A.Str _); _ } when i = 0 -> []
      | A.Pass -> []
      | _ when slots_value s <> None -> []
      | A.AnnAssign ({ desc = A.Name (f, _); loc }, ann, d, _) when cls.ckind <> CKPlain && cls.ckind <> CKNamedTuple ->
        (* a TypedDict's key, maybe Required[T] or NotRequired[T]; a Protocol's attribute *)
        let td = cls.ckind <> CKProtocol in
        let f = if td then Syntax.Own_member.unmarked f else f in   (* (a key, which is text) *)
        if d <> None then error s.sloc "%s" (if td then "a TypedDict's key has no default" else "a Protocol's attribute has no value: declare its type only");
        let req, ann = match ann.desc with
          | S.Subscript ({ desc = S.Name ("Required" | "NotRequired" as w); _ }, t)
            when td && Hashtbl.find_opt menv.globals w = Some (GTyping w) -> (Some (w = "Required"), t)
          | _ -> (None, ann) in
        let read_only (a : S.expr) = match a.desc with
          | S.Subscript ({ desc = S.Name "ReadOnly"; _ }, _) -> Hashtbl.find_opt menv.globals "ReadOnly" = Some (GTyping "ReadOnly")
          | _ -> false in
        let ty = ann_ty menv ann in
        if td then begin
          if read_only ann then Hashtbl.replace Types.read_only (cls.cmod, cls.cname, f) ();
          match Hashtbl.find_opt Syntax.Typing_forms.declared_twice (!Syntax.Diag.file, cls.cname, loc) with
          | Some other when not (read_only other) && not (equal_ty (ann_ty menv other) ty) ->
            error (if loc.line < cls.cloc.line then cls.cloc else loc) "Definition of field \"%s\" of %s incompatible with a base's: %s and %s" f cls.cname (ty_name (ann_ty menv other)) (ty_name ty)
          | _ -> ()
        end;
        let fld = { fname = f; fty = ty; fdefault = None; floc = loc; fopts = plain_fopts () } in
        if written_ann ann then note_field ~ann cls.cmod fld;
        (* a TypedDict is a dataclass: dc_fields_of makes its fields of these *)
        if td then own := !own @ [ fld ] else cls.fields <- cls.fields @ [ fld ];
        (match cls.ckind with
         | CKTypedDict nr ->
           let total = not (List.mem "" nr) in
           let required = match req with Some r -> r | None -> total in
           if not required then cls.ckind <- CKTypedDict (nr @ [ f ])
         | _ -> ());
        []
      | A.AnnAssign ({ desc = A.Name (f, _); loc }, ann, Some v, _) when Class_consts.mark_of ann <> None ->
        (* a constant of the class (Class_consts): a number, or the module's variable holding it *)
        let final, t = Option.get (Class_consts.mark_of ann) in
        (match Option.bind cls.base (fun b -> Option.map (fun o -> (b, o)) (const_owner b f)) with
         | Some (_, o) when List.mem f o.finals ->
           error s.sloc "Cannot assign to final name \"%s\" (declared in base class \"%s\")" f o.cname
         | _ -> ());
        if final then cls.finals <- cls.finals @ [ f ];
        let add_field ?(hinted = false) fty =
          let fld = { fname = f; fty; fdefault = None; floc = loc; fopts = plain_fopts () } in
          if hinted then note_field cls.cmod fld;
          cls.fields <- cls.fields @ [ fld ] in
        (match v.desc with
         | A.Name (h, _) when Hashtbl.mem Class_consts.constant_of h ->
           cls.moved <- cls.moved @ [ (f, h) ];
           if is_instance_attribute cls f then begin
             match t with
             | Some t when Syntax.Ast_walk.empty_or_none t ->
               add_field (match if !Implicit.active then !empty_attribute menv s.sloc h (Lower.of_syntax t) else None with
                   | Some ty -> ty
                   | None -> error s.sloc "an object is given a %s of its own over the class's: annotate it here (%s: T = ...)" f f);
               if !Implicit.local then Implicit.waiting_fields := (cls, f) :: !Implicit.waiting_fields
             | Some t -> add_field ~hinted:true (ann_ty menv t)
             | None -> error s.sloc "an object is given a %s of its own over the class's: annotate it here (%s: T = ...)" f f
           end
         | _ ->
           let x = at_def_time (fun () -> unwiden (const menv v)) in
           let ty = match t with Some t -> ann_ty menv t | None -> x.ty in
           let x = into (t <> None) (fun () -> expect_ty v.loc ~target:ty x) in
           let x =
             if x.ty = TInt && !Syntax.Int_mode.bigint && const_value x = None then
               Option.value (exact_int_const x) ~default:x
             else x in
           cls.classvars <- cls.classvars @ [ { kname = f; kty = ty; kvalue = x; kint = (if ty = TInt then const_value x else None);
                                                 kmod = cls.cmod; kruntime = None; kcls = Some cls } ];
           if is_instance_attribute cls f then add_field ~hinted:(t <> None) ty);
        []
      | A.AnnAssign ({ desc = A.Name (f, _); loc }, ann, d, _) when wrapped_ann menv "ClassVar" ann <> None ->
        (* a class-level constant: a static member *)
        let t = Option.get (wrapped_ann menv "ClassVar" ann) in
        let ty = ann_ty menv t in
        (match ty with
         | TInt | TFloat | TBool | TEnum _ | TFixed _ -> ()
         | _ -> error t.loc "a ClassVar of type %s is not supported yet (int, float, bool, Enum and fixed-width constants are)" (ty_name ty));
        if cls.ckind = CKNamedTuple then error s.sloc "a ClassVar in a NamedTuple is not supported";
        let v = match d with Some v -> v | None -> error s.sloc "a ClassVar needs its value here (ClassVar[int] = 3)" in
        if cls.tparams <> [] then error s.sloc "a ClassVar in a generic class is not supported yet";
        let x = at_def_time (fun () -> into true (fun () -> expect_ty v.loc ~target:ty (const menv v))) in
        let x =
          if x.ty = TInt && !Syntax.Int_mode.bigint && const_value x = None then
            Option.value (exact_int_const x) ~default:x
          else x in
        if List.exists (fun (k : const) -> k.kname = f) cls.classvars then error loc "%s is defined twice" f;
        cls.classvars <- cls.classvars @ [ { kname = f; kty = ty; kvalue = x; kint = (if ty = TInt then const_value x else None);
                                              kmod = cls.cmod; kruntime = None; kcls = Some cls } ];
        []
      | A.AnnAssign ({ desc = A.Name _; _ }, { desc = S.Name "KW_ONLY"; _ }, d, _) when cls.dataclass && typing_name menv "KW_ONLY" ->
        if d <> None then error s.sloc "KW_ONLY takes no value";
        if !kw_marker then error s.sloc "KW_ONLY is given twice (CPython raises TypeError)";
        kw_marker := true;
        []
      (* an attribute that a method gives a value first, of a type to be found (Late_attributes) *)
      | A.AnnAssign (_, ann, None, _) when Late_attributes.is_mark ann && not !Implicit.active -> []
      | A.AnnAssign ({ desc = A.Name (f, _); loc }, ann, d, _) ->
        if not cls.dataclass then begin
          (* `x: T` alone: a field that __init__, a subclass or some other code gives its value; until
             then a read of it is CPython's AttributeError (Unset.late_fields) *)
          if d <> None && cls.ckind = CKPlain && dynamic_now () && not (Stdmods.in_std_module ()) && not (Hashtbl.mem Class_consts.stored_hinted (cls.cname, f)) then begin
            let t = match ann_ty menv ann with (TInt | TFloat | TBool | TStr) as t -> Some t | _ -> None | exception Syntax.Diag.Error _ -> None in
            Hashtbl.replace Class_consts.stored_hinted (cls.cname, f) t;
            raise Class_consts.Load_again
          end;
          if d <> None || cls.ckind <> CKPlain then error s.sloc "a class-level field with a value is not supported here";
          let late = Late_attributes.is_mark ann in
          let fty = if late then !late_attribute menv s.sloc cls f else ann_ty menv ann in
          if late && !Implicit.local && Implicit.waits_in fty then Implicit.waiting_fields := (cls, f) :: !Implicit.waiting_fields;
          let fld = { fname = f; fty; fdefault = None; floc = loc; fopts = plain_fopts () } in
          if List.exists (fun (g : field) -> g.fname = f) cls.fields then error loc "field %s is defined twice" f;
          if String.starts_with ~prefix:"__" f && String.ends_with ~suffix:"__" f then
            error loc "declaring %s in the body of a class is not supported" f;
          if not (declared_above cls fld) then begin
            note_field ~ann cls.cmod fld;
            Class_consts.declared := fld :: !Class_consts.declared;
            cls.fields <- cls.fields @ [ fld ]
          end;
          []
        end else
        let whole = ann in
        let initvar, ann = match wrapped_ann menv "InitVar" ann with Some t -> (true, t) | None -> (false, ann) in
        (* Annotated[T, extras...]: the field is a T; its extras are its tags (R1, N5) *)
        let tags = match annotated_parts menv ann with Some (_, xs) -> List.map Lower.of_syntax xs | None -> [] in
        if tags <> [] && initvar then error ann.loc "an InitVar's Annotated extras are not supported";
        let ty = ann_ty menv ann in
        if List.exists (fun (g : field) -> g.fname = f) !own then error loc "field %s is defined twice" f;
        let fld = dc_field menv ~const ~kw_default:(class_kw || !kw_marker) ~written:(initvar || written_ann ann) ~tags f loc ty ~initvar ?hint:(with_type ty (Wider_hints.of_hint !cur_mod whole)) d in
        if written_ann ann then note_field ~ann:whole cls.cmod fld;
        own := !own @ [ fld ];
        []
      | A.FunctionDef _ when (match cls.ckind with CKTypedDict _ -> true | _ -> false) ->
        error s.sloc "a TypedDict has no methods"
      | A.FunctionDef f ->
        (* a method defined again (CPython keeps the later def; mypy --strict rejects it,
           [no-redef]); its overloads were taken out (Syntax.Overloads) *)
        let setter (g : A.funcdef) = List.exists (fun (d : A.expr) -> match d.desc with A.Attribute ({ desc = A.Name _; _ }, "setter") -> true | _ -> false) g.decorators in
        (match List.find_opt (fun (t : A.stmt) ->
             t.sloc.line < s.sloc.line && (match t.s with A.FunctionDef g -> g.fname = f.fname && setter g = setter f | _ -> false)) c.cbody with
         | Some first ->
           error s.sloc "%s is defined twice in class %s (first on line %d): CPython keeps the later def, and mypy --strict rejects it too (no-redef); rename one, or remove the earlier"
             f.fname c.cname first.sloc.line
         | None -> ());
        if setter f then declare_setter menv ~const cls s f;
        if setter f then [] else Option.to_list (declare_method menv ~const cls s f)
      | _ -> error s.sloc "unsupported statement in a class body") c.cbody) in
  (match cls.ckind with CKTypedDict nr -> cls.ckind <- CKTypedDict (List.filter (( <> ) "") nr) | _ -> ());
  (* what dynamic code stores into its objects outside __init__, as if it were declared here (Late_fields) *)
  if (not cls.dataclass) && cls.ckind = CKPlain && declared_slots cls = None then begin
    let find m n = match Option.bind (Hashtbl.find_opt pctx.module_globals m) (fun g -> Hashtbl.find_opt g n) with Some (GClass c) -> Some c | _ -> None in
    List.iter (fun (f, fty) ->
        let has (k : cls) = List.exists (fun (g : field) -> g.fname = f) k.fields || List.exists (fun (m : meth) -> m.mname = f) k.methods in
        let rec above (k : cls) = has k || (match k.base with Some b -> above (generic_of b) | None -> false) in
        if not (above cls) then begin
          let fld = { fname = f; fty; fdefault = None; floc = cls.cloc; fopts = plain_fopts () } in
          (* (not as a hint: a value of another type stored into it is an error, and takes the declaration away) *)
          Class_consts.declared := fld :: !Class_consts.declared;
          cls.fields <- cls.fields @ [ fld ]
        end) (Late_fields.of_class ~find cls)
  end;
  if cls.dataclass then begin
    let own_init = List.exists (fun m -> m.mname = "__init__") cls.methods in
    if own_init && not cls.dnoinit then error cls.cloc "a dataclass with its own __init__ is not supported";
    (* @dataclass(init=False) generates no __init__; the class's own makes the object. Without
       one, CPython gives object's constructor, which leaves every field unset *)
    if cls.dnoinit && not own_init then
      error cls.cloc "@dataclass(init=False) without its own __init__ is not supported yet: write __init__, or leave init=True";
    (* a NamedTuple's fields are names with types and maybe defaults *)
    if cls.ckind = CKNamedTuple then
      List.iter (fun (f : field) ->
          let o = f.fopts in
          if o.finitvar || o.ffactory <> None || not o.finit || o.fkw_only || not o.frepr || not o.fcompare || o.fhash <> None then
            error f.floc "a NamedTuple's field takes a plain default only (no field(), InitVar or KW_ONLY)";
          if String.starts_with ~prefix:"_" (Syntax.Own_member.unmarked f.fname) then
            error f.floc "a NamedTuple's field cannot start with an underscore: %s (CPython raises ValueError)" (Syntax.Own_member.unmarked f.fname)) !own;
    dc_fields_of cls !own;
    (* a dataclass whose fields are declared has its __init__ generated, so nothing checks a
       body; with init=False the body is the class's own, which ensure_fields checks (its
       assignments then write fields that already exist) *)
    cls.fields_done <- not cls.dnoinit;
    if cls.fields_done then check_slots cls;
    (* an explicit __hash__ wins over the generated one; with unsafe_hash it is CPython's TypeError *)
    if List.exists (fun m -> m.mname = "__hash__") cls.methods then begin
      if List.memq cls !dc_unsafe_hash then error cls.cloc "Cannot overwrite attribute __hash__ in class %s (unsafe_hash=True)" cls.cname;
      cls.dhash <- false
    end;
    if List.memq cls !dc_unsafe_hash && not cls.deq then error cls.cloc "@dataclass(unsafe_hash=True, eq=False) is not supported yet";
    if cls.frozen && not (dynamic_now ()) && List.exists (fun (f : field) -> f.fopts.finitvar) cls.dfields then
      error cls.cloc "an InitVar in a frozen dataclass is not supported yet (it has no __post_init__ to take it)";
    (* @dataclass generates __repr__ and __eq__ even where a base class wrote its own, which
       the C++ would not override yet *)
    let own n = List.exists (fun m -> m.mname = n) cls.methods in
    let inherited n = (not (own n)) && (match Option.bind cls.base (fun b -> find_method b n) with Some m -> not m.mcls.cbuiltin | None -> false) in
    if cls.drepr && inherited "__repr__" then
      error cls.cloc "%s inherits a __repr__ written in a base class, which the __repr__ @dataclass generates would replace: not supported yet (write repr=False, or a __repr__ here)" cls.cname;
    if cls.deq && inherited "__eq__" then
      error cls.cloc "%s inherits an __eq__ written in a base class, which the __eq__ @dataclass generates would replace: not supported yet (write eq=False, or an __eq__ here)" cls.cname;
    if not cls.dnoinit then cls.dinit <- Some (dc_init_meth cls)
  end;
  no_declared_twice cls;
  base_init_shape cls;
  text_defaults cls;
  gens

(* The members a Protocol has of the Protocols it names, the bases' in their order and then its own; one that two of them
   have, or that it writes again, is of one type *)
let protocol_members classes =
  let ready = Hashtbl.create 4 in
  let rec members (p : cls) =
    if not (Hashtbl.mem ready (p.cmod, p.cname)) then begin
      Hashtbl.replace ready (p.cmod, p.cname) ();
      match List.assq_opt p !protocol_bases with
      | None -> ()
      | Some above ->
        protocol_bases := List.filter (fun (q, _) -> q != p) !protocol_bases;
        let own_fields = p.fields and own_methods = p.methods in
        p.fields <- []; p.methods <- [];
        let differs loc n = error loc "%s has a member %s of its own or of another base with another type" p.cname n in
        let same_field (f : field) (g : field) = equal_ty f.fty g.fty in
        let same_method (m : meth) (n : meth) =
          equal_ty m.msig.ret n.msig.ret && List.length m.msig.params = List.length n.msig.params
          && List.for_all2 (fun a b -> equal_ty a.pty b.pty && (match a.pdefault, b.pdefault with
              | Some d, Some e -> const_same d e
              | None, None -> true
              | _ -> false)) m.msig.params n.msig.params in
        let add loc fields methods =
          List.iter (fun (f : field) ->
              if List.exists (fun (m : meth) -> m.mname = f.fname) p.methods then differs loc f.fname;
              match List.find_opt (fun (g : field) -> g.fname = f.fname) p.fields with
              | Some g -> if not (same_field f g) then differs loc f.fname
              | None -> p.fields <- p.fields @ [ f ]) fields;
          List.iter (fun (m : meth) ->
              if List.exists (fun (f : field) -> f.fname = m.mname) p.fields then differs loc m.mname;
              match List.find_opt (fun (n : meth) -> n.mname = m.mname) p.methods with
              | Some n -> if not (same_method m n) then differs loc m.mname
              | None -> p.methods <- p.methods @ [ (if m.mcls == p then m else { m with mcls = p; moverrides = []; mvirtual = false }) ]) methods in
        List.iter (fun ((b : cls), loc) ->
            if b.ckind <> CKProtocol then error loc "a Protocol's bases are Protocols: %s is not one" b.cname;
            (match Types.instance_of_protocol b with Some i -> members i.pgeneric; Types.fill_protocol i | None -> members b);
            add loc b.fields b.methods) above;
        add p.cloc own_fields own_methods
    end in
  List.iter (fun ((cls : cls), _, _) ->
      members cls;
      match Hashtbl.find_opt Types.protocol_traits (cls.cmod, cls.cname) with
      | Some { ordered = true; _ } when cls.ckind = CKProtocol && (cls.fields <> [] || cls.methods <> []) ->
        error cls.cloc "%s, a Protocol with Ordered among its bases, has other members too: not supported yet" cls.cname
      | _ -> ()) classes

(* What classes may derive from: not from a frozen dataclass, which is a C++ value struct. *)
let check_bases classes =
  List.iter (fun (cls, _, _) -> match cls.base with
      (* (dynamic code's NamedTuple is an object, whose subclass's is a tuple too) *)
      | Some b when is_namedtuple b && Hashtbl.mem Types.dynamic_mods b.cmod && not cls.dataclass -> ()
      | Some b when b.frozen && b.dataclass && not cls.frozen && not cls.dataclass ->
        error cls.cloc "deriving from the frozen dataclass %s is not supported yet (a frozen dataclass is a C++ value struct)" b.cname
      | _ -> ()) classes

(* Dynamic code's method calls by name. A subclass's method may take other parameters than the one it
   overrides (one more with a default, *args): no virtual function serves both, so such a method is
   not linked to the other, and a call of it on an object of the base looks the name up as it runs, as
   a call on an Any does. At the REPL's prompt every method call is one, a later chunk's class may
   override any. Not a special method, whose calls the operators make, but __call__; and in a program
   only within a module: another's calls of the base's method are compiled already. *)
let loose_methods : meth list ref = ref []

let named_call (m : meth) =
  Hashtbl.mem Types.dynamic_mods m.mcls.cmod && not (is_class_level m) && not (is_property m) && m.mast.type_params = [] && m.mhost = None
  && (m.mname = "__call__" || not (String.starts_with ~prefix:"__" m.mname)) && not (Names.is_hidden m.mname)

(* (a standard module's code calls its own methods through their table there too: CALLV) *)
let by_name (m : meth) =
  named_call m && ((!Class_consts.open_ended && not (Stdmods.in_std_module () && Stdmods.is_std_module m.mcls.cmod)) || List.memq m !loose_methods)

(* (not where the class below is generic itself, whose objects are no Anys: a bridge, or an error) *)
let loosely (bm : meth) (m : meth) = m.mcls.tparams = [] && named_call bm && named_call m && (!Class_consts.open_ended || bm.mcls.cmod = m.mcls.cmod)

(* [bm] and those it overrides itself: each may be the one a call finds *)
let rec note_loose (bm : meth) =
  loose_methods := bm :: !loose_methods;
  match Option.bind bm.mcls.base (fun b -> find_method b bm.mname) with Some up -> note_loose up | None -> ()

(* Of a method and the one above it that it overrides, where one has a `T | None` by what came to it (Wider_hints) and the other a T: the other's hint too *)
let wider_override (seen : signature) (bm : meth) (m : meth) =
  if Wider_hints.any () then begin
    let more a b = equal_ty b (or_none a) && not (equal_ty a b) in
    let hint (p : param) = Option.iter widen_hint (Hashtbl.find_opt var_hints p.pvar.vid) in
    List.iteri (fun i (s : param) ->
        match List.nth_opt m.msig.params i, List.nth_opt bm.msig.params i with
        | Some q, Some p -> if more q.pty s.pty then hint q else if more s.pty q.pty then hint p
        | _ -> ()) seen.params;
    if more seen.ret m.msig.ret then
      Option.iter widen_hint (ret_hint_of bm.mcls.cmod bm.mast.body)
  end

(* Whether [m], a method of dynamic code, overrides [bm] ([seen]: its signature) with one whose only difference
   is the result, or gives a value where [bm] gives None alone: what calls [bm] would take the None. The result
   of [bm], and of each it overrides itself, is an Any in the next load of the program (Dynamic.gives_more), and
   [m]'s is where it gives None alone. True where that is new. *)
let gives_more (seen : signature) (bm : meth) (m : meth) =
  let dynamic (x : meth) = Hashtbl.mem Types.dynamic_mods x.mcls.cmod in
  let note (x : meth) = match Hashtbl.find_opt Log_calls.places x.mcls.cmod with
    | Some (_, _, path) when dynamic x -> Dynamic.may_give_more path x.mloc
    | _ -> false in
  let only_result = overrides_signature { seen with ret = m.msig.ret } m.msig in
  if equal_ty seen.ret m.msig.ret || not (dynamic bm)
     || not ((seen.ret = TNone && dynamic m) || (only_result && (loosely bm m || (is_class_level m && is_class_level bm)))) then false
  else begin
    if !Dynamic.why then prerr_endline (Printf.sprintf "%s.%s gives an Any in the next load: %s here, %s in %s's" bm.mcls.cname bm.mname (ty_name seen.ret) (ty_name m.msig.ret) m.mcls.cname);
    let rec up (x : meth) =
      let above = Option.bind x.mcls.base (fun b -> find_method b x.mname) in
      let here = x.msig.ret <> TAny && note x in
      let above = match above with Some y -> up y | None -> false in
      here || above in
    let base = up bm in
    let own = (m.msig.ret = TNone || is_class_level m) && note m in
    base || own
  end

(* The methods of no dynamic module that give None by their hint, and that one of dynamic code overrides which
   gives a value: dynamic code looks a call of one up by its name, for the value *)
let valued : meth list ref = ref []
let rec note_valued (bm : meth) =
  if not (List.memq bm !valued) then valued := bm :: !valued;
  match Option.bind bm.mcls.base (fun b -> find_method b bm.mname) with Some up -> note_valued up | None -> ()

(* The default value of each parameter of [f] (a method's, without self) as written, in the
   signature's order (by position, *args, keyword-only). *)
let default_exprs (f : A.funcdef) =
  let a = f.fargs in
  let static = List.exists (fun (d : A.expr) -> A.is_name "staticmethod" d) f.decorators in
  let positional = match a.posonlyargs @ a.args with ps when static -> ps | _self :: rest -> rest | [] -> [] in
  let npos = List.length positional and nd = List.length a.defaults in
  List.mapi (fun i _ -> if i >= npos - nd then Some (List.nth a.defaults (i - (npos - nd))) else None) positional
  @ (match a.vararg with Some _ -> [ None ] | None -> [])
  @ a.kw_defaults
  @ (match a.kwarg with Some _ -> [ None ] | None -> [])

(* Whether a method of signature [m] may stand for one of signature [b] (what a class above gives
   it) through a bridge, as mypy takes it: the parameters of [b], each of a type [m]'s takes, then
   others with defaults or a *args, and a result that is one of [b]'s (an object of a subclass, a member of its
   union). [dynamic]: [m] is a method of dynamic code, whose Any parameters take what can be boxed
   and whose Any result is read as [b]'s when it comes back (Types.dyn_to); [stars]: [m]'s *args has a hint (one without
   has no type while types are looked for, and a method that nothing gives one is made no function) *)
let widens ?(dynamic = false) ?(library = false) ?(stars = true) (b : signature) (m : signature) =
  (* (a list or a dict that the caller, which is typed code, gives a parameter of dynamic code: one of Anys made of it, as of any such value) *)
  let rec container = function
    | TList t | TSet t -> held t | TDict (k, v) -> held k && held v | _ -> false
  and held t = unboxable t = None || container t in
  let n = List.length b.params in
  let fits ~target ty =
    let probe = mk (Local (new_var "probe" ty)) ty A.no_loc in
    equal_ty target ty
    || (target = TAny && (unboxable ty = None || dynamic && (match ty with TVar _ | TOptional (TVar _) | TUnion [ TVar _; TNone ] -> true | _ -> false)))   (* (boxed; object too) *)
    || (dynamic && ty = TAny && dyn_reads_as target)
    || (not (target = TFloat || ty = TAny || target = TAny))
       && (try Syntax.Diag.quietly (fun () -> ignore (expect_ty A.no_loc ~target probe)); true with Syntax.Diag.Error _ -> false) in
  let plain (p : param) = p.pkind = Positional || p.pkind = PosOnly in
  (* (both take a *args as their last: the bridge hands it on, http.server's log_message()) *)
  let rest (x : param) (y : param) = match x.pkind, x.pty, y.pkind, y.pty with
    | VarArgs, TTupleOf x, VarArgs, TTupleOf y -> fits ~target:y x
    | _ -> false in
  (* (def handle_charref(self, data) for the library's handle_charref(self, name), as where the types are the same: not a name that the other gives another
     parameter, which a call by keyword would mix up) *)
  let renamed (y : param) = not (List.exists (fun (p : param) -> p.pname = y.pname) b.params) in
  List.length m.params >= n
  && List.for_all (fun (p : param) -> plain p || (p.pkind = VarArgs && List.length m.params = n && p == List.nth b.params (n - 1))) b.params
  && List.for_all2 (fun (x : param) (y : param) ->
      rest x y || plain x && plain y && (x.pkind = PosOnly || (y.pkind = Positional && (x.pname = y.pname || (library && dynamic && renamed y)))) && (fits ~target:y.pty x.pty || (dynamic && y.pty = TAny && container x.pty)))
    b.params (List.filteri (fun i _ -> i < n) m.params)
  && List.for_all (fun (p : param) -> p.pdefault <> None || (p.pkind = VarArgs && stars && not dynamic)) (List.filteri (fun i _ -> i >= n) m.params)
  && (if dynamic && b.ret = TAny && (match m.ret with TGen _ | TIter _ -> true | _ -> false) then true   (* (boxed as it is) *)
      else if dynamic && (b.ret = TNone || (m.ret = TNone && dyn_reads_as b.ret)) then true
      else if b.ret = TNone || m.ret = TNone then equal_ty b.ret m.ret || (b.ret <> TNone && fits ~target:b.ret m.ret) else fits ~target:b.ret m.ret)

(* The default of [p], a parameter of dynamic code, as one of type [ty], where it is one *)
let default_as ty (p : param) =
  match p.pdefault with
  | Some { e = Call (Builtin { bk = AnyBox; _ }, [ d ], _); _ } when equal_ty ty d.ty -> Some d
  | Some ({ e = None_; _ } as d) when (match ty with TOptional _ -> true | _ -> false) -> Some { d with ty }
  | Some ({ e = None_; _ } as d) when ty = TAny && d.ty <> TAny -> Some (to_any d.loc { d with ty = TNone })
  | d -> d

let moved_facts ~from ~into =
  let move table = Option.iter (fun v -> Hashtbl.replace table (meth_key into) v) (Hashtbl.find_opt table (meth_key from)) in
  move class_method_calls;
  move overloads

(* The method [name] of signature [seen], its defaults [m]'s, that calls [target] of self: a bridge
   to [m]'s body, which is there *)
let bridge_to (seen : signature) name ~target (m : meth) =
  let loc = m.mloc in
  let e d = A.mk d loc in
  let first k xs = List.filteri (fun i _ -> i < k) xs in
  let n = List.length seen.params in
  let own = first n m.msig.params in
  let it = e (A.Attribute (e (A.Name ("self", A.Made)), target)) in
  let named (p : param) = e (A.Name (p.pname, A.Made)) in
  let call = if is_user_property m then it
    else e (A.Call (it, List.map (fun (p : param) -> if p.pkind = VarArgs then e (A.Starred (named p)) else named p) own, [])) in
  let self = List.hd (m.mast.fargs.posonlyargs @ m.mast.fargs.args) in
  let fargs = { A.posonlyargs = []; args = { self with annotation = None } :: List.filter_map (fun (p : param) -> if p.pkind = VarArgs then None else Some { A.name = p.pname; annotation = None; aloc = loc }) own;
                vararg = List.find_map (fun (p : param) -> if p.pkind = VarArgs then Some { A.name = p.pname; annotation = None; aloc = loc } else None) own; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = List.filter_map Fun.id (first n (default_exprs m.mast)) } in
  let body = [ { A.s = (if seen.ret = TNone then A.Expr call else A.Return (Some call)); sloc = loc } ] in
  { m with mname = name; mast = { m.mast with fname = name; fargs; body; returns = None };
           msig = { params = List.map2 (fun (b : param) (p : param) -> { b with pname = p.pname; pdefault = default_as b.pty p; pvar = new_var p.pname b.pty }) seen.params own;
                    ret = seen.ret };
           mbody = []; moverrides = []; mdoc = None }

(* Method [m] of [cls], which overrides one of signature [seen] with another that widens it, made two
   (Hir.bridges): the bridge comes back. *)
let make_bridge (cls : cls) (seen : signature) (m : meth) =
  let shown = shown_own m.mname in
  let name = Printf.sprintf "%s%d_%s_%s" own_prefix (String.length shown) shown cls.cname in
  (* (one of dynamic code that returns nothing where the base's gives a value: its None is read as one) *)
  let msig, mast =
    if m.msig.ret = TNone && seen.ret <> TNone && Hashtbl.mem dynamic_mods cls.cmod then
      ({ m.msig with ret = TAny },
       { m.mast with body = m.mast.body @ [ { A.s = A.Return (Some (A.mk (A.Constant A.None_) m.mloc)); sloc = m.mloc } ] })
    else (m.msig, m.mast) in
  let wide = { m with mname = name; msig; mast } in
  let bridge = bridge_to seen m.mname ~target:name m in
  moved_facts ~from:m ~into:wide;
  Hashtbl.remove overloads (meth_key bridge);
  Hashtbl.replace Syntax.Diag.shown_names name shown;
  bridges := (bridge, wide) :: !bridges;
  cls.methods <- List.concat_map (fun x -> if x == m then [ bridge; wide ] else [ x ]) cls.methods;
  bridge

let same_default (a : param) (b : param) =
  match (a.pdefault, default_as a.pty b) with
  | _ when a.pkind = KwArgs && b.pkind = KwArgs -> true   (* (what stands there names the method's `self`) *)
  | None, None -> true
  | Some d, Some d' -> const_same d d'
  | _ -> false

(* Method [m] of [cls], which overrides the one behind the bridges of the classes above, [b] the
   nearest: under that one's name, with a bridge of its own for each of theirs whose defaults are
   not [m]'s (a call through the base that leaves an argument out takes the object's class's) *)
let behind_bridges (cls : cls) (b : cls) (bm : meth) (m : meth) =
  let renamed = { m with mname = bm.mname } in
  moved_facts ~from:m ~into:renamed;
  let rec own name =
    match plain_method b name with
    | Some br when List.mem_assq br !bridges ->
      let w = List.assq br !bridges in
      let same = List.for_all2 same_default br.msig.params (List.filteri (fun i _ -> i < List.length br.msig.params) m.msig.params) in
      if same then own w.mname
      else begin
        let x = bridge_to br.msig name ~target:w.mname m in
        bridges := (x, renamed) :: !bridges;
        br.mvirtual <- true;
        br.moverrides <- br.moverrides @ [ x ];
        x :: own w.mname
      end
    | _ -> [] in
  let made = own m.mname in
  cls.methods <- List.concat_map (fun x -> if x == m then made @ [ renamed ] else [ x ]) cls.methods;
  renamed

(* The bridges that Protocols of typed code want over methods of dynamic code's classes (Types.want_bridge) *)
let protocol_bridges classes =
  if Hashtbl.length Types.wanted_bridges > 0 then
    List.iter (fun ((cls : cls), _, _) ->
        List.iter (fun (m : meth) ->
            match Hashtbl.find_opt Types.wanted_bridges (cls.cmod, cls.cname, m.mname) with
            | None -> ()
            | Some (md, name, shape) ->
              let seen = match shape with
                | Some s -> Some s
                | None -> Option.bind (List.find_opt (fun (p : cls) -> p.cmod = md && p.cname = name) !all_classes)
                            (fun p -> Option.map (fun (pm : meth) -> pm.msig) (find_method p m.mname)) in
              match seen with
              | Some seen when not (overrides_signature seen m.msig) && not (is_class_level m) && m.mast.type_params = [] && cls.tparams = []
                               && not (Hashtbl.mem overloads (meth_key m)) && not (is_user_property m)
                               && widens ~dynamic:true ~stars:(match m.mast.fargs.vararg with Some x -> x.annotation <> None | None -> true) seen m.msig ->
                ignore (make_bridge cls seen m)
              | _ -> ()) cls.methods) classes

(* A method a subclass overrides is virtual: same signature (the "may raise" part is checked
   with the effects). *)
let check_overrides classes =
  (* a method over a base's constant, or the reverse *)
  List.iter (fun ((cls : cls), _, (s : A.stmt)) ->
      match cls.base with
      | None -> ()
      | Some b ->
        List.iter (fun (m : meth) -> match const_owner b m.mname with
            | Some o when m.mname <> "__init__" -> error m.mloc "%s overrides %s.%s, a constant of the class, with a method: not supported" m.mname o.cname m.mname
            | _ -> ()) cls.methods;
        List.iter (fun n -> match find_method b n with
            | Some m -> error s.sloc "%s.%s, a constant of the class, overrides the method %s.%s: not supported" cls.cname n m.mcls.cname n
            | None -> ()) (List.map (fun (k : const) -> k.kname) cls.classvars @ List.map fst cls.moved)) classes;
  (* a class of the body over a base's method, or the reverse (dynamic code looks such a name up as it runs) *)
  let inner (c : cls) n = List.exists (fun (k : cls) -> k.cmod = c.cmod && k.cname = c.cname ^ "." ^ n) (List.map (fun (k, _, _) -> k) classes @ !all_classes) in
  let rec above (c : cls) = match c.base with Some b -> b :: above b | None -> [] in
  List.iter (fun ((cls : cls), _, (s : A.stmt)) ->
      if not (Hashtbl.mem dynamic_mods cls.cmod) then begin
        List.iter (fun (m : meth) ->
            Option.iter (fun (o : cls) -> error m.mloc "%s overrides %s.%s, a class defined inside the class, with a method: not supported" m.mname o.cname m.mname)
              (List.find_opt (fun b -> inner b m.mname) (above cls))) cls.methods;
        match Syntax.Nested.outer cls.cname with
        | None -> ()
        | Some o ->
          let n = Syntax.Nested.own_name cls.cname in
          List.iter (fun ((c : cls), _, _) ->
              if c.cname = o then
                match Option.bind c.base (fun b -> find_method b n) with
                | Some m -> error s.sloc "%s, a class defined inside the class, overrides the method %s.%s: not supported" cls.cname m.mcls.cname n
                | None -> ()) classes
      end) classes;
  (* typing's @final and @override, with mypy's messages: no class derives from a final class,
     no method overrides a final method, and an @override method overrides one (object's
     methods count) *)
  let object_methods = [ "__init__"; "__str__"; "__repr__"; "__eq__"; "__ne__"; "__hash__"; "__format__" ] in
  List.iter (fun (cls, _, _) ->
      (match cls.base with
       | Some b when Hashtbl.mem final_classes (Stdmods.abstract_key b "") ->
         error cls.cloc "Cannot inherit from final class \"%s\"" b.cname
       | _ -> ());
      List.iter (fun m ->
          match Option.bind cls.base (fun b -> find_method b m.mname) with
          | Some bm when Hashtbl.mem final_methods (Stdmods.abstract_key bm.mcls bm.mname) ->
            error m.mloc "Cannot override final attribute \"%s\" (previously declared in base class \"%s\")" m.mname bm.mcls.cname
          | Some _ -> ()
          | None ->
            let of_protocol = List.exists (fun (_, _, k, (p : cls)) -> k == cls && find_method p m.mname <> None) !named_protocols in
            if Hashtbl.mem override_methods (Stdmods.abstract_key cls m.mname) && not (List.mem m.mname object_methods || of_protocol) then
              error m.mloc "Method \"%s\" is marked as an override, but no base method was found with this name" m.mname)
        cls.methods) classes;
  List.iter (fun (cls, _, _) ->
      match cls.base with
      | Some b when b.chost = None && not b.cbuiltin ->
        List.iter (fun m ->
            (* a dataclass's __post_init__ takes its own InitVars: only its own __init__ calls it *)
            let own_post_init bm = m.mname = "__post_init__" && not (same_signature bm.msig m.msig) in
            if m.mname <> "__init__" then
              match find_method b m.mname with
              | Some bm when own_post_init bm -> ()
              | Some bm when is_user_property bm && is_user_property m && property_setter bm <> None && property_setter m = None ->
                error m.mloc "%s overrides %s.%s, a property with a setter, without one: not supported (mypy: a read-only property cannot override a read-write one)"
                  m.mname bm.mcls.cname m.mname
              | Some bm when (let memo (x : meth) =
                                List.exists (fun (k : meth) -> k.mname = Syntax.Memo.method_impl (Option.value (Hashtbl.find_opt mod_files x.mcls.cmod) ~default:"") x.mcls.cname x.mname) x.mcls.methods in
                              memo bm || memo m) ->
                error m.mloc "%s overrides %s.%s, one of them under functools.cache: not supported yet" m.mname bm.mcls.cname m.mname
              | Some bm when (String.starts_with ~prefix:"_decorated_" m.mname || String.starts_with ~prefix:"_cached_" m.mname) && Syntax.Ctxmgr.source_name m.mname m.mloc.line <> None ->
                error m.mloc "a decorated method of %s and one of its base class of the same name, in a file of the same name: not supported yet, rename the class" bm.mcls.cname
              | Some bm when bm.mcls.chost = None && is_user_property bm <> is_user_property m ->
                error m.mloc "%s overrides %s.%s, a %s, with a %s: not supported" m.mname bm.mcls.cname m.mname
                  (if is_user_property bm then "property" else "method") (if is_user_property m then "property" else "method")
              | Some bm when bm.mcls.chost = None && not (Class_consts.is_adapter m.mcls.cmod && is_class_level bm && is_class_level m) && (is_static_method bm <> is_static_method m || is_class_method bm <> is_class_method m) ->
                let kind x = if is_static_method x then "static method" else if is_class_method x then "class method" else "method" in
                error m.mloc "%s overrides %s.%s, a %s, with a %s: not supported" m.mname bm.mcls.cname m.mname (kind bm) (kind m)
              | Some bm when bm.mcls.chost = None ->
                let implicit (s : signature) = List.exists Implicit.open_param s.params || Implicit.is_placeholder s.ret in
                let seen = { params = List.map (fun p -> { p with pty = member_ty b p.pty }) bm.msig.params; ret = member_ty b bm.msig.ret } in
                let seen = if signature_names_self bm.msig then bm.msig else seen in
                (* one that overrides the method behind a bridge has its name *)
                let m =
                  if bm.mname = m.mname then m
                  else behind_bridges cls b bm m in
                let fits = overrides_signature seen m.msig || implicit bm.msig || implicit m.msig in
                (* a call that gives them by their names would give each the other's value (mypy: the same error) *)
                if fits && not (Hashtbl.mem dynamic_mods cls.cmod) then
                  List.iteri (fun i (q : param) ->
                      if q.pkind = Positional && List.exists (fun (j, (r : param)) -> j <> i && r.pname = q.pname) (List.mapi (fun j r -> (j, r)) m.msig.params) then
                        error m.mloc "%s overrides %s.%s with its parameters in another order: %s is at another place, so a call that gives it by name and one that does not would differ"
                          (shown_own m.mname) bm.mcls.cname (shown_own m.mname) q.pname) seen.params;
                (* (an object where the base's gives an object or None: a bridge makes the one of the other, and neither need be an Any) *)
                let narrower = not fits && Hashtbl.mem dynamic_mods cls.cmod && bm.mname = m.mname && not (is_class_level m)
                               && (match seen.ret, m.msig.ret with TOptional (TClass c), TClass d -> subclass d c | _ -> false)
                               && m.mast.type_params = [] && cls.tparams = [] && not (signature_names_self bm.msig || signature_names_self m.msig)
                               && not (Hashtbl.mem overloads (meth_key bm)) && overrides_signature { seen with ret = m.msig.ret } m.msig in
                if not fits && not narrower then wider_override seen bm m;
                let more = not fits && not narrower && gives_more seen bm m in
                (* (one that gives an Any, as dynamic code's do once gives_more found them, is overridden through a bridge) *)
                let bridged = narrower || seen.ret = TAny && overrides_signature { seen with ret = m.msig.ret } m.msig in
                if not fits && bm.mname = m.mname && loosely bm m && not bridged then note_loose bm
                else if more then ()   (* (the program is loaded again) *)
                else begin
                if seen.ret = TNone && m.msig.ret <> TNone && not fits then note_valued bm;
                let m =
                  if fits then m
                  else if (not (is_class_level m)) && m.mast.type_params = [] && not (signature_names_self bm.msig || signature_names_self m.msig)
                          && not (Hashtbl.mem overloads (meth_key bm)) && (cls.tparams = [] || Hashtbl.mem dynamic_mods cls.cmod) && widens ~dynamic:(Hashtbl.mem dynamic_mods cls.cmod)
                            ~library:(match Hashtbl.find_opt mod_files bm.mcls.cmod with Some f -> Stdmods.in_dir f | None -> false)
                                ~stars:(match m.mast.fargs.vararg with Some x -> x.annotation <> None | None -> true) seen m.msig then make_bridge cls seen m
                  else if seen.ret = TFloat && m.msig.ret = TInt && overrides_signature { seen with ret = TInt } m.msig then
                    error m.mloc "%s overrides %s.%s, which gives a float, with one that gives an int: not supported, as CPython keeps the int where the call through %s has a float here; write -> float, and float(...) of what it returns"
                      (shown_own m.mname) bm.mcls.cname (shown_own m.mname) bm.mcls.cname
                  else begin
                  (* (a bridge that only dynamic code has) *)
                  if Hashtbl.mem marked_mods cls.cmod && not (Hashtbl.mem dynamic_mods cls.cmod) && widens ~dynamic:true seen m.msig then param_asked := true;
                  error m.mloc "%s overrides %s.%s with a different signature" (shown_own m.mname) bm.mcls.cname (shown_own m.mname) end in
                (* Self in an override: C++ takes another class's pointer as a result only *)
                if List.exists (fun p -> mentions_self p.pty) (bm.msig.params @ m.msig.params) then
                  error m.mloc "%s overrides %s.%s, one of whose parameters is a Self: not supported yet" m.mname bm.mcls.cname m.mname;
                if self_inside bm.msig.ret || self_inside m.msig.ret then
                  error m.mloc "%s overrides %s.%s, which gives a %s: a Self inside another type is not supported in an override yet" m.mname bm.mcls.cname m.mname (ty_name bm.msig.ret);
                if bm.mast.type_params <> [] || m.mast.type_params <> [] then
                  error m.mloc "a generic method cannot be overridden yet (a C++ member template cannot be virtual)";
                bm.mvirtual <- true;
                bm.moverrides <- bm.moverrides @ [ m ]
                end
              | None when m.mname = "__ne__" -> (
                (* the default __ne__ of the topmost class above (Hir.ne_defaults), which a !=
                   through that class or one below it calls, virtual *)
                let rec top (k : cls) = match k.base with Some u when u.chost = None && not u.cbuiltin -> top u | _ -> k in
                let a = generic_of (top b) in
                match List.assq_opt a !ne_defaults with
                | Some d when not (same_signature d.msig m.msig) ->
                  error m.mloc "__ne__ takes another type here than in %s, both below %s, whose != calls either: not supported yet" d.mcls.cname a.cname
                | Some _ -> ()
                | None -> ne_defaults := (a, m) :: !ne_defaults)
              | None when m.mname = "__str__" || m.mname = "__format__" -> (
                (* overriding the default __str__ or __format__ of a class above (text_defaults) *)
                match find_default (fun k -> if m.mname = "__str__" then k.dstr else k.dfmt) b with
                | Some d when not (List.memq m d.moverrides) -> d.mvirtual <- true; d.moverrides <- d.moverrides @ [ m ]
                | _ -> ())
              | _ -> ()) cls.methods
      | _ -> ()) classes;
  (* (what is called by name is no virtual function: C++ would ask one result of all) *)
  List.iter (fun (m : meth) -> m.mvirtual <- false; m.moverrides <- []) !loose_methods;
  if !Dynamic.found_more then raise Class_consts.Load_again

(* A class below one with an __init_subclass__ that Dynamic.subclass_hooks has not seen by the names of its bases *)
let hooks_called classes =
  if Hashtbl.length Dynamic.hooked > 0 then
    List.iter (fun ((cls : cls), _, (s : A.stmt)) ->
        let hooked (k : cls) = Hashtbl.mem Types.dynamic_mods k.cmod && List.exists (fun (m : meth) -> String.starts_with ~prefix:Dynamic.hook_prefix m.mname) k.methods in
        let rec above (k : cls) = match k.base with Some b -> hooked (generic_of b) || above (generic_of b) | None -> false in
        if above cls && not (Hashtbl.mem Types.dynamic_mods cls.cmod && Dynamic.is_hooked cls.cname) then
          error s.sloc "class %s: the __init_subclass__ of a class above it is called only where its base is written by the name of its class statement, in dynamic code" cls.cname)
      classes

(* ... once the rewrites of dynamic code that overrides ask for are made: the program is loaded again with those that are not *)
let overrides classes =
  if !Dynamic.hooks_found then raise Class_consts.Load_again;
  if not !Dynamic.found_more then hooks_called classes;
  Dynamic.found_more := false;
  (* (another method's error may be one the next load has not) *)
  protocol_bridges classes;
  try check_overrides classes with Syntax.Diag.Error _ when !Dynamic.found_more -> raise Class_consts.Load_again
