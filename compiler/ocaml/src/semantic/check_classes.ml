(* SPDX-License-Identifier: MIT *)
(* Checking calls of a class and of super(), and the fields that a class's __init__ gives. *)

open Hir
open Context
open Types
open Builtins
open Decl
open Check_base
open Check_tools
open Check_bodies
open Check_names
open Check_inferred
open Check_dunders
open Check_arguments
open Check_calls
open Check_generics
module A = H1.Tree
module W = H1.Walk

(* Method [m] of class [b] itself, called on self (no override of it is called) *)
let base_method_call fs loc (b : cls) (m : meth) _attr (args : A.expr list) (kws : A.keyword list) =
    let self = match fctx.binding with Class _ -> class_receiver fs loc | _ -> check_expr fs (A.mk (A.Name ("self", A.Made)) loc) in
    let sc = match self.ty with TClass k -> k | _ -> Option.get fs.self_cls in
    match method_overloads b m with
    | Some sigs ->
      let pos, named = overload_args fs args kws in
      method_overload_call fs loc b m sigs pos named (fun xs order -> mk (Call (Super m, self :: xs, 0 :: List.map (fun i -> i + 1) order)))
    | None ->
    let of_self t = if mentions_self t then member_ty sc t else member_ty b t in
    List.iter (fun p -> no_inner_self loc sc m.mcls p.pty) m.msig.params;
    let params = List.map (fun p -> { p with pty = of_self p.pty }) m.msig.params in
    let xs, order = bind_args ~floats:(Stdmods.is_std_module m.mcls.cmod) fs loc params args kws in
    let call t = mk (Call (Super m, self :: xs, 0 :: List.map (fun i -> i + 1) order)) t loc in
    if mentions_self m.msig.ret then self_result fs loc sc m.mcls m.msig.ret call
    else if Dunders.order_declines m then
      error loc "super().%s() may give NotImplemented, which %s.%s raises TypeError for where it is called by name: not supported (test here what it declines, or give the comparison a method of its own that both call)"
        m.mname m.mcls.cname m.mname
    else if m.msig.ret = TBool && Dunders.settles m then
      let () = Dunders.any_decline := true in
      call_rt (runtime ~allocates:nothing ~level:Pure (CFunc Dunders.undeclined)) TBool loc [ call TBool ]
    else call (member_ty b m.msig.ret)

(* The arguments of super().m( *args, **kwds) in dynamic code, [m]'s parameters known and what they get
   not: bound when it runs (_dyn_builtins.bind_), into a hidden list, one for each parameter. Gives
   the statement and the arguments and keywords read from the list. *)
let bound_super fs (loc : A.loc) shown (m : meth option) (args : A.expr list) (kws : A.keyword list) =
  let e d = A.mk d loc in
  let bind, kws = List.partition (fun (k : A.keyword) -> k.arg = Some Dynamic.bind_keyword) kws in
  let str s = e (A.Constant (A.Str s)) in
  let held = Printf.sprintf "_super_args_%d_%d" loc.line loc.col in
  let params, defaults = match m with Some m -> (m.msig.params, Decl.default_exprs m.mast) | None -> ([], []) in
  let kinds = String.concat "" (List.map (fun p -> match p.pkind with PosOnly -> "p" | Positional -> "n" | VarArgs -> "*" | KwOnly -> "k" | KwArgs -> "K") params) in
  let call = e (A.Call ((match bind with k :: _ -> k.value | [] -> e (A.Name (Dynamic.bind_name, A.Made))),
                        [ str shown; e (A.List (List.map (fun p -> str p.pname) params)); str kinds;
                          str (String.concat "" (List.map (fun d -> if d = None then "0" else "1") defaults));
                          e (A.List (List.map (Option.value ~default:(e (A.Constant A.None_))) defaults));
                          e (A.List args);
                          e (A.List (List.map (fun (k : A.keyword) -> e (A.Dict ([ Option.map str k.arg ], [ k.value ]))) kws));
                          str (match m with Some m -> py_module_of m.mcls ^ "." | None -> "") ], [])) in
  let pre = check_stmt fs { A.s = A.AnnAssign (a_name held loc, Dynamic.any_ann loc, Some call, true); sloc = loc } in
  let at i = e (A.Subscript (a_name held loc, e (A.Constant (A.Int (string_of_int i))))) in
  let indexed = List.mapi (fun i p -> (i, p)) params in
  let args = List.filter_map (fun (i, p) -> match p.pkind with
      | PosOnly | Positional -> Some (at i) | VarArgs -> Some (e (A.Starred (at i))) | KwOnly | KwArgs -> None) indexed in
  let kws = List.filter_map (fun (i, p) -> match p.pkind with
      | KwOnly -> Some { A.arg = Some p.pname; value = at i; kloc = loc }
      | KwArgs -> Some { A.arg = None; value = at i; kloc = loc }
      | _ -> None) indexed in
  (pre, args, kws)

(* super().m(...) in a method: the method m the base classes give, called on self as itself
   (no override of it is called, as CPython's super() looks past the class) *)
let super_call ?(read = false) fs loc attr (args : A.expr list) (kws : A.keyword list) =
  if fctx.binding = Static then error loc "super() in a static method is not supported (CPython raises RuntimeError: it has no self)";
  let c = match fs.self_cls with
    | Some c when fs.outer = None -> c
    | Some _ -> error loc "super() inside a nested function or lambda is not supported (CPython raises RuntimeError: it has no self)"
    | None -> (
      (* a generator method: self is its parameter *)
      match (fs.outer, lookup_local fs "self") with
      | None, Some { vty = TClass c; _ } when List.mem "self" fs.param_names -> c
      | _ -> error loc "super() outside a method is not supported (CPython raises RuntimeError)") in
  let of_protocol = List.find_map (fun (_, _, k, (p : cls)) ->
      if k == generic_of c && not (match c.base with Some b -> find_method b attr <> None | None -> false) then find_method p attr else None) (List.rev !named_protocols) in
  match of_protocol with
  | Some m when m.msig.ret = TNone && args = [] && kws = [] && not read -> mk None_ TNone loc   (* (its `...`, as CPython runs it) *)
  | Some m ->
    error loc "super().%s of %s's: the Protocol leaves it without a body, so there is nothing to call (mypy: unsafe; CPython gives None)" attr m.mcls.cname
  | None ->
  let b = match c.base with
    | Some b when not b.cbuiltin -> b
    | _ -> error loc "%s has no base class with a method %s (CPython raises AttributeError)" c.cname attr in
  (* the attribute that the class [k], or one above it, has (a decorated method), called with the object *)
  let of_class (k : cls) =
    if not (dynamic_now ()) || read then error loc "super().%s of what %s has as a class attribute is not supported yet" attr k.cname;
    match class_attr_owner fs k attr with
    | Some v -> check_expr fs (A.mk (A.Call (A.mk (A.Name (v, A.Made)) loc, A.mk (A.Name ("self", A.Made)) loc :: args, kws)) loc)
    | None ->   (* (of another module) *)
      call_of_any fs loc (dyn ("getattr:" ^ attr) TAny loc [ to_any loc (mk (TypeRef (TClass k)) (TType (TClass k)) loc) ]) (A.mk (A.Name ("self", A.Made)) loc :: args) kws in
  match attr_over_method b attr with
  | Some k -> of_class k
  | None ->
  match find_method b attr with
  (* (a base's decorated method, or another function that is its attribute: called with the object) *)
  | None when dynamic_now () && not read && class_attr_owner fs b attr <> None ->
    of_class b
  | None when dynamic_now () && not read && Dynamic.is_class_stored attr && find_field b attr = None -> of_class b
  | None -> error loc "the base classes of %s have no method %s (CPython raises AttributeError)" c.cname attr
  | Some m when m.mhost <> None && is_property m -> error loc "super().%s of a host class's property is not supported yet" attr
  | Some m when is_property m && not read -> error loc "%s is a property: read it without calling it" attr
  | Some m when read && not (is_property m) -> error loc "super().%s of a method as a value is not supported yet: call it" attr
  | Some m when m.mhost <> None && Hashtbl.mem Stdmods.abstract (Stdmods.abstract_key m.mcls attr) ->
    error loc "super().%s() of an abstract host method: it has no implementation to call (CPython raises NotImplementedError or runs the stub's body)" attr
  | Some m when not (dynamic_now ()) && m.msig.ret <> TNone && Hashtbl.mem Stdmods.abstract (Stdmods.abstract_key m.mcls attr) && W.gives_none m.mast.body ->
    error loc "super().%s of an abstract method without a body: it gives None in CPython, no %s (as mypy: give %s.%s a body)" attr (ty_name m.msig.ret) m.mcls.cname attr
  | Some m when implicit_meth m && (read || m.mast.type_params <> [] || m.mcls.targs <> [] || m.mast.decorators <> []) ->
    error loc "super().%s() of a method without hints is not supported yet: annotate %s.%s" attr m.mcls.cname attr
  | Some m when implicit_meth m -> 
    mk (Call (Super m, [ mk Self (TClass b) loc ], [ 0 ])) (instantiate_method fs loc m (implicit_method_args fs loc m args kws)) loc
  | Some m when m.mast.type_params <> [] -> error loc "super().%s() of a generic method is not supported yet" attr
  | Some m when fctx.binding <> Instance && not (is_class_level m) ->
    error loc "super().%s() in a class method: %s.%s needs an object (CPython raises TypeError)" attr m.mcls.cname attr
  | Some m when memo_method fs m Syntax.Memo.cached <> None -> error loc "super().%s() of a method under functools.cache is not supported yet: call self.%s()" attr attr
  | Some m when meth_variants b m <> [] && Hashtbl.mem Syntax.Read_params.of_def (m.mcls.cmod, m.mloc) ->
    let defs = m :: meth_variants b m in
    read_call fs loc attr (List.map (fun (o : meth) -> (o.mcls.cmod, o.mloc)) defs) defs
      ~names:(List.map (fun p -> p.pname) m.msig.params) args kws (fun o args kws -> base_method_call fs loc b o attr args kws)
  | Some m when dynamic_now () && spreads_args args kws ->
    let pre, args, kws = bound_super fs loc (m.mcls.cname ^ "." ^ attr) (Some m) args kws in
    let call = as_bound (base_method_call fs loc b m attr args kws) in
    let res = new_var (Hidden.none_result loc) TAny in
    mk (Comp (pre @ (if call.ty = TNone then [ mk_stmt (ExprStmt call) loc; mk_stmt (Assign (res, to_any loc (mk None_ TNone loc))) loc ]
                     else [ mk_stmt (Assign (res, to_any loc call)) loc ]), res)) TAny loc
  | Some m -> base_method_call fs loc b m attr args kws

(* A dataclass's keyword-only parameters (kw_only, KW_ONLY) take no positional argument. *)
let check_positional loc (c : cls) (args : A.expr list) =
  let n = positional_count c in
  if List.length args > n && List.length args <= List.length (ctor_params c) then
    error loc "%s() takes %d positional argument(s) but %d were given (the others are keyword-only)" c.cname n (List.length args)

(* -- fields of ordinary classes, inferred from __init__ --------------------------- *)

let rec ensure_fields menv (c : cls) ~reader =
  let c = generic_of c in
  if not c.fields_done then begin
    let empties = !Implicit.empties in
    ignore (Crossing.ask reader (Fields c) Crossing.nothing (fun () -> find_fields menv c ~reader; true));
    Implicit.empties := empties   (* (those of its __init__ have hints there) *)
  end

and find_fields menv (c : cls) ~reader =
  begin
    (* a base's first: a field its __init__ assigns is one of c's too (`class C(B): pass`,
       C(5).n at the module's top, read before any function made a B) *)
    (match c.base with
     | Some b when not b.cbuiltin && b.chost = None && not (Hashtbl.mem mctx.in_progress (generic_of b).cname) -> ensure_fields menv b ~reader
     | _ -> ());
    if Hashtbl.mem mctx.in_progress c.cname then begin
      match reader.self_cls with
      | Some s when generic_of s == c -> ()   (* reading its own fields in __init__: they exist only once assigned (an instance of it too: a constrained class's combination) *)
      | _ -> error c.cloc "the field types of %s depend on each other" c.cname
    end else begin
      Hashtbl.add mctx.in_progress c.cname ();
      (* another module's check may follow the class first (an import cycle): its
         __init__ is checked in the class's own module (its names and its file), and its
         closures wait for that module's check_bodies *)
      let menv = module_menv reader c.cmod in
      let saved_mod = !cur_mod and saved_mc = mctx.method_closures and saved_c = mctx.closures in
      let saved_body = !W.module_body in
      let foreign = c.cmod <> "" && c.cmod <> saved_mod in
      let failed = ref None in   (* (an error in the class is one of its module's file) *)
      let restore () =
        if foreign then begin
          W.module_body := saved_body;
          let rec drop k l = if k <= 0 then l else match l with [] -> [] | _ :: tl -> drop (k - 1) tl in
          let added = drop (List.length saved_mc) mctx.method_closures in
          if added <> [] then
            let have = match Hashtbl.find_opt foreign_method_closures c.cmod with Some l -> l | None -> [] in
            Hashtbl.replace foreign_method_closures c.cmod (added @ have);
          mctx.method_closures <- saved_mc;
          mctx.closures <- saved_c;
          enter_mod saved_mod
        end;
        Option.iter (fun f -> Syntax.Diag.file := f) !failed in
      (* the class's module's names not bound yet: D9's hint where its __init__ reads one *)
      let with_pending f =
        if foreign then begin
          let saved = Hashtbl.copy cycle_pending in
          Hashtbl.reset cycle_pending;
          (match Hashtbl.find_opt cycle_member_imports c.cmod with
           | Some l -> List.iter (fun (local, md, py, x, final) ->
               let known = match Hashtbl.find_opt pctx.module_globals md with Some g -> Hashtbl.mem g x | None -> false in
               if not known then Hashtbl.replace cycle_pending local (py, x, final)) l
           | None -> ());
          Fun.protect ~finally:(fun () -> Hashtbl.reset cycle_pending; Hashtbl.iter (Hashtbl.replace cycle_pending) saved) f
        end else f () in
      Fun.protect ~finally:restore (fun () ->
          if foreign then begin
            enter_mod c.cmod;
            W.module_body := (match Hashtbl.find_opt module_bodies c.cmod with Some b -> b | None -> saved_body)
          end;
          with_pending (fun () ->
              match find_method c "__init__" with
              | Some m when m.mcls == c && implicit_meth m -> ()   (* its instance declares the fields *)
              | Some m when m.mcls == c ->
                Implicit.touch ();
                (try m.mbody <- check_method menv c m
                 with Syntax.Diag.Error _ as ex -> failed := Some !Syntax.Diag.file; raise ex)
              | _ -> ());
          check_slots c);
      Hashtbl.remove mctx.in_progress c.cname;
      (* a field its body declares that a base's __init__ makes: the base's *)
      if List.exists (fun (f : field) -> f.fdefault = None && Decl.declared_above c f) c.fields then
        c.fields <- List.filter (fun f -> not (Decl.declared_above c f)) c.fields;
      Implicit.note_done c;
      c.fields_done <- true
    end
  end

let factory_value (c : cls) ty (fx : A.expr) =
  let menv = { globals = Hashtbl.find pctx.module_globals (generic_of c).cmod } in
  let fs = make_scope menv ~self_cls:None ~ret:TNone ~in_init:false ~gen_elt:None [] [] in
  let x = check_expr fs ~expected:ty fx in
  into true (fun () -> expect_ty fx.loc ~target:ty x)   (* (a dataclass's field has a hint) *)

(* The values of default_factory fields that the arguments left out (Decl.factory_default
   marks them): each made here, by the factory's expression checked in the dataclass's module,
   so that every call makes a new one with an allocation site of its own. *)
let fill_factories (c : cls) (params : param list) (xs : expr list) =
  List.map2 (fun p x ->
      if x != factory_default then x
      else
        (* (the dataclass whose __init__ this is: [c], or the one it inherits it from) *)
        let rec made_by (d : cls) =
          match List.find_opt (fun f -> Syntax.Own_member.unmarked f.fname = p.pname) (generic_of d).dfields, d.base with
          | Some { fopts = { ffactory = Some fx; _ }; _ }, _ -> factory_value d p.pty fx
          | _, Some b -> made_by b
          | _, None -> assert false in
        made_by c) params xs

(* A call of class [c]'s constructor (an instance of a generic class: in its type arguments). *)
let construct fs loc (c : cls) (args : A.expr list) (kws : A.keyword list) =
  if is_protocol c then error loc "%s is a Protocol: it cannot be made" c.cname;
  if c.cbuiltin && subclass c Exceptions.base_exc then builtin_exception fs loc c args kws
  else if subclass c Exceptions.base_exc && init_source c = `None then begin
    (* an exception class of the program's with no __init__: BaseException's takes any positional
       arguments, its args (SPEC.md 4.2) *)
    Stdmods.check_instantiable loc c;
    note_made loc c;
    if kws <> [] then error loc "%s() takes no keyword arguments (CPython raises TypeError)" c.cname;
    let xs = List.map (fun (a : A.expr) -> exception_arg (check_expr fs ~expected:TAny a)) args in
    let site = fresh_site () in
    Hashtbl.replace exception_sites site Boxed;
    mk (Call (Ctor (c, site), xs, List.init (List.length xs) Fun.id)) (TClass c) loc
  end
  else match if dynamic_now () then Stdmods.missing_abstract c else None with
  | Some text ->   (* (CPython's TypeError as it runs) *)
    let e desc = A.mk desc loc in
    let raised = check_block fs [ { A.s = A.Raise (Some (a_call (Hidden.builtin "TypeError") [ e (A.Constant (A.Str text)) ] loc), None); sloc = loc } ] in
    let v, last = hold_hidden fs loc "abstract" loc (to_any loc (mk None_ TNone loc)) in
    mk (Comp (raised @ [ last ], v)) TAny loc
  | None ->
  Stdmods.check_instantiable loc c;
  note_made loc c;
  match find_method c "__init__" with
  | Some m when implicit_meth m ->
    let tys = implicit_args ~fkey:((generic_of m.mcls).cmod ^ "." ^ m.mcls.cname ^ "." ^ m.mname) fs loc c.cname m.msig.params args kws in
    ignore (instantiate_method fs loc m tys);
    if not (generic_of c).fields_done then Implicit.note_done (generic_of c);
    (generic_of c).fields_done <- true;
    mk (Call (Ctor (c, fresh_site ()), [], [])) (TClass c) loc
  | _ ->
  ensure_fields fs.menv c ~reader:fs;
  let params = ctor_params c in
  if c.targs <> [] then List.iter (fun (f : field) -> check_keys loc (member_ty c f.fty)) (generic_of c).fields;
  let iters = if Dunders.trusted c then `Whole else `No in
  let args0 = args in
  let args, kws = if iters = `Whole then mapping_args fs loc params args kws else (args, kws) in
  check_positional loc c args;
  let std = Stdmods.is_std_module (generic_of c).cmod in
  let held (p : param) = match List.find_opt (fun (q : param) -> q.pname = p.pname) (match find_method c "__init__" with Some m -> m.msig.params | None -> []) with
    | Some q when std && has_type_var q.pty -> Some false
    | _ -> None in
  let xs, order = bind_args ~floats:std ~held ~iters fs loc params args kws in
  let xs = if iters = `Whole then shown_class fs params args0 xs else xs in
  let xs = fill_factories c params xs in
  let site = fresh_site () in
  Hashtbl.remove exception_sites site;   (* a site number an earlier run of the checker gave an exception *)
  let own_args = match find_method c "__init__" with Some m -> gives_own_args m | None -> false in
  if own_args && not (init_sets_args c) then
    List.iter (fun (k : A.keyword) ->
        if List.exists (fun p -> Some p.pname = k.arg && p.pkind = Positional) params then
          error k.kloc "%s=... of an exception class whose __init__ takes *args is not supported yet: CPython's args leave it out; give it by its place" (Option.get k.arg)) kws;
  if subclass c Exceptions.base_exc && not own_args && not (init_sets_args c) then begin
    (* the positional arguments are its args too (BaseException.__new__), boxed where it is made
       (Lexpr_calls.ctor_call): the first k parameters' values. Where one cannot be boxed, args stay
       () and a warning says so (CPython would have them) *)
    let k = List.length args in
    let firsts = List.filteri (fun i _ -> i < k) (List.combine params xs) in
    List.iter (fun ((p : param), _) ->
        if p.pkind = VarArgs then
          error loc "%s() through *%s: an exception class whose __init__ takes *args is not supported yet" c.cname p.pname) firsts;
    match List.find_opt (fun (_, (x : expr)) -> unboxable x.ty <> None) firsts with
    | Some (p, x) ->
      Syntax.Diag.warn Syntax.Diag.May_diff x.loc
        ~hint:"call super().__init__(...) in its __init__ with the arguments args should hold, or pass a value an Any can hold"
        "%s's args stay () here: its argument %s is a %s, which an Any cannot hold yet, so it is not kept in args as CPython keeps it (str(e), repr(e) and e.args differ)"
        c.cname p.pname (ty_name x.ty)
    | None -> List.iter (fun (_, x) -> shown_in_args x) firsts; Hashtbl.replace exception_sites site (Leading k)
  end;
  mk (Call (Ctor (c, site), xs, order)) (TClass c) loc

(* t(args) of a type object t, a type[C]: the class t holds made with the arguments, as CPython
   makes it. The program's classes are all known (SPEC.md 3.6, step 2): the arguments evaluated
   once, in order, then the class compared with C and each class derived from C, and that class's
   constructor called (each checked as a call of it would be, so a subclass whose __init__ takes
   other arguments is an error here, where mypy checks C's alone). A class no module the checker
   has read yet defines is a TypeError at run time. *)
let type_call fs loc (t : expr) (k : cls) (args : A.expr list) (kws : A.keyword list) =
  if is_protocol k || is_typeddict k || k.tparams <> [] then error loc "calling a type[%s] is not supported" k.cname;
  let hidden name (x : expr) =
    let v = new_var name x.ty in
    Hashtbl.replace fs.vars v.vname v;
    (v, mk_stmt (Assign (v, x)) x.loc) in
  let tv, set_t = hidden (Hidden.tcall_type loc) t in
  let n = ref 0 in
  let held (a : A.expr) =
    (match a.desc with A.Starred _ -> error a.loc "*args in a call of a type object is not supported yet" | _ -> ());
    let v, s = hidden (Hidden.tcall_arg !n loc) (as_bound (check_any fs a)) in
    incr n;
    (A.mk (A.Name (v.vname, A.Made)) a.loc, s) in
  let pos = List.map held args in
  let kw = List.map (fun (kx : A.keyword) ->
      if kx.arg = None then error kx.kloc "** in a call of a type object is not supported yet";
      let a, s = held kx.value in
      ({ kx with value = a }, s)) kws in
  let args' = List.map fst pos and kws' = List.map fst kw in
  (* (`type(self)(...)` where self is a Self: the classes below its class) *)
  let self = k in
  let k = unself k in
  let classes = List.filter (fun (d : cls) ->
      d != k && d.tparams = [] && d.targs = [] && subclass d k && not d.cbuiltin && not (is_protocol d)) !all_classes in
  let res = new_var (Hidden.tcall_value loc) (TClass self) in
  Hashtbl.replace fs.vars res.vname res;
  let type_error msg =
    check_stmt fs { A.s = A.Raise (Some (A.mk (A.Call (A.mk (A.Name ("TypeError", A.Made)) loc, [ A.mk (A.Constant (A.Str msg)) loc ], [])) loc), None); sloc = loc } in
  let make (d : cls) =
    match Stdmods.missing_abstract d with
    | Some msg when Stdmods.checks_abstract d -> type_error msg
    | _ -> [ mk_stmt (Assign (res, construct fs loc d args' kws')) loc ] in
  let is_class (d : cls) = mk (Compare (A.Eq, mk (Local tv) t.ty loc, mk (TypeRef (TClass d)) (TType (TClass d)) loc)) TBool loc in
  let other =
    type_error (Printf.sprintf "a class derived from %s that this call does not know (calling a type[%s] makes the program's classes known where it is checked)" k.cname k.cname) in
  (* (the built-in exceptions, but for those made of an encoding's five arguments) *)
  let classes = if not (subclass k Exceptions.base_exc && k.cbuiltin) then classes else
      List.filter (fun (d : cls) -> d != k && subclass d k && not (subclass d (Exceptions.find "UnicodeError") && d.cname <> "UnicodeError")) (List.map snd Exceptions.classes) @ classes in
  let last = [ mk_stmt (If (is_class k, make k, other)) loc ] in
  let dispatch = List.fold_left (fun rest d -> [ mk_stmt (If (is_class d, make d, rest)) loc ]) last classes in
  mk (Comp ((set_t :: List.map snd pos) @ List.map snd kw @ dispatch, res)) (TClass self) loc

(* C.key(args), [x] the value of the constant [attr] of [c]: a function or a class *)
let constant_call fs loc (x : expr) (c : cls) attr (args : A.expr list) (kws : A.keyword list) =
  match x.ty with
  | TFunc _ -> call_value fs loc x args kws
  | TType (TClass k) -> type_call fs loc x k args kws
  | t -> error loc "%s.%s, a %s, is not callable" c.cname attr (ty_name t)

(* Whether an object of [c] is an int, a str...: of a class below one in dynamic code, which has what is done with it done as the
   program runs *)
let is_value_object (c : cls) =
  dynamic_now () && Hashtbl.mem pctx.module_globals "_dyn_values" && List.exists (fun (k : cls) -> k.cmod = "_dyn_values" && k.cname <> "ValueObject") (strict_ancestors c)

(* copy.deepcopy of a [t]: an error here where an object of a class it reaches has a field dynamic
   code does not copy (of a subclass's object, or of one in an Any: the TypeError when it runs) *)
let deep_fields fs loc (t : ty) =
  let seen = Hashtbl.create 8 in
  let rec visit = function
    | TClass c when c.ckind = CKPlain && not c.value && not c.cbuiltin && c.chost = None && c.tparams = [] && c.origin = None
                    && not (Hashtbl.mem seen (c.cmod, c.cname)) ->
      Hashtbl.replace seen (c.cmod, c.cname) ();
      if not (Hashtbl.mem mctx.in_progress c.cname) then ensure_fields fs.menv c ~reader:fs;
      if find_method c "__deepcopy__" = None then
        List.iter (fun (f : field) ->
            if not (Types.deep_copied f.fty) then
              error loc "copy.deepcopy() of a %s: its field '%s' of type %s is not copied by dynamic code yet (define __deepcopy__, or copy the object field by field)"
                c.cname f.fname (ty_name f.fty);
            visit f.fty) c.fields;
      Option.iter (fun b -> visit (TClass b)) c.base
    | TOptional t | TList t | TTupleOf t | TDict (_, t) -> visit t
    | TTuple ts | TUnion ts -> List.iter visit ts
    | _ -> () in
  visit t

(* Whether field [a] of [c] may not be set where a class pattern reads it (item 6): the
   class that declares it is init_skipped, or the field is a late one of its class
   (Unset.late_fields, from the __init__s of its chain, checked here where they are not yet).
   Where one of them is being checked, it may: a test too many is still right. A subclass in a
   module checked later can still make the class init_skipped; Unset.pattern_reads finds that. *)
let pattern_field_may_be_unset fs (c : cls) a =
  match field_owner c a with
  | None -> false
  | Some g when g.init_skipped -> true
  | Some g ->
    let rec chain (k : cls) =
      let k = generic_of k in
      k :: (match k.base with Some b when not b.cbuiltin && b.chost = None -> chain b | _ -> []) in
    let ks = chain g in
    if List.exists (fun (k : cls) -> (not k.fields_done) && Hashtbl.mem mctx.in_progress k.cname) ks then true
    else begin
      List.iter (fun k -> ensure_fields fs.menv k ~reader:fs) ks;
      List.mem a (Unset.late_fields g)
    end

(* BaseException.__init__(self, *args), reached by super().__init__(...) in an exception class:
   args become the arguments (none: ()) *)
let exception_init fs loc (args : A.expr list) kws =
  if kws <> [] then error loc "BaseException.__init__() takes no keyword arguments (CPython raises TypeError)";
  let self_ty = match fs.self_cls with Some c -> TClass c | None -> assert false in
  let xs = List.map (fun (a : A.expr) -> exception_arg (check_expr fs ~expected:TAny a)) args in
  ExprStmt (call_rt (runtime ~allocates:(if xs = [] then nothing else Some "allocates the exception's args") ~level:Heap ~writes:true ~escape:(ArgsStored "stored in the exception's args")
                       (CFunc "snakehead::set_exception_args")) TNone loc (mk Self self_ty loc :: xs))

(* super().__init__(...) in __init__ *)
let super_init fs (loc : A.loc) (st : A.stmt) =
  let one s = [ mk_stmt s loc ] in
  let args, kws = Option.get (W.super_init st) in
  let base_params = match fs.self_cls with
    | Some { base = Some b; _ } when not b.cbuiltin && b.chost = None -> (match base_ctor b with Some m when not (is_dinit m) -> Some (b, m) | _ -> None)
    | _ -> None in
  match base_params with
  | Some (b, m) when dynamic_now () && spreads_args args kws ->
    let pre, args, kws = bound_super fs loc (m.mcls.cname ^ ".__init__") (Some m) args kws in
    let params = List.map (fun p -> { p with pty = member_ty b p.pty }) m.msig.params in
    let xs, order = bind_args fs loc params args kws in
    pre @ [ mk_stmt (BaseInit (m, xs, order)) loc ]
  | None when dynamic_now () && spreads_args args kws
              && (match fs.self_cls with Some c -> not (subclass c Exceptions.base_exc) && Option.bind c.base base_ctor = None | None -> false) ->
    (* object's, or a base's without one: CPython's TypeError where there are any *)
    let pre, _, _ = bound_super fs loc "object.__init__" None args kws in
    pre @ [ mk_stmt SuperInit loc ]
  | _ ->
  if not fs.in_init then error loc "super().__init__() is supported only in __init__";
  let to_exception = match fs.self_cls with
    | Some c when dynamic_now () && subclass c Exceptions.base_exc -> (match c.base with Some b -> b.cbuiltin || find_method b "__init__" = None | None -> false)
    | _ -> false in
  let spread_kws = List.filter (fun (k : A.keyword) -> k.arg <> Some Dynamic.bind_keyword) kws in
  if to_exception && (List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args
                      || spread_kws <> []) && List.for_all (fun (k : A.keyword) -> k.arg = None) spread_kws then begin
    (* BaseException.__init__ of spread arguments: self.args = ( *args, ) *)
    let e k desc = A.mk desc { loc with A.col = loc.col + k } in
    let refused (k : A.keyword) =
      let c = Option.get fs.self_cls in
      { A.s = A.If (k.value, [ { A.s = A.Raise (Some (a_call (Hidden.builtin "TypeError") [ e 0 (A.Constant (A.Str (c.cname ^ "() takes no keyword arguments"))) ] loc), None); sloc = loc } ], []); sloc = loc } in
    check_block fs (List.map refused spread_kws
                    @ [ { A.s = A.Assign ([ e 0 (A.Attribute (a_name "self" loc, "args")) ], e 0 (A.Tuple args)); sloc = loc } ])
  end
  else
  let host_init b = match find_method b "__init__" with Some ({ mhost = Some _; _ } as m) -> Some m | _ -> None in
  match fs.self_cls with
  | Some ({ base = Some b; _ } as c) when host_init b <> None ->
    (* the __init__ found from the base is a host class's (the base is the host class, or a script
       class between them that has none of its own): the object was made with the host class's
       default constructor (two-phase construction), and its __init__ is the host's method
       init(...), called on self like any host method (SPEC.md 5.2 B17) *)
    let m = Option.get (host_init b) in
    (match List.find_opt (fun p -> p.pdefault = None) m.msig.params with
     | Some p ->
       error loc "%s's __init__ is made in two phases from the host class %s's default constructor, but its parameter %s has no default: give the C++ constructor's parameters defaults"
         c.cname m.mcls.cname p.pname
     | None -> ());
    let xs, order = bind_args fs loc m.msig.params args kws in
    let init = { m with mname = "init" } in
    one (ExprStmt (mk (Call (Method init, mk Self (TClass c) loc :: xs, 0 :: List.map (fun i -> i + 1) order)) TNone loc))
  | Some { base = Some b; _ } when not b.cbuiltin && b.chost = None -> (
    (* a user base class's __init__ (or the one a dataclass generates): the C++ base
       initialiser (it is the first statement) *)
    match base_ctor b with
    | Some m when implicit_meth m ->
      ignore (instantiate_method fs loc m (implicit_args fs loc m.mname m.msig.params args kws));
      one SuperInit
    | Some m ->
      if is_dinit m then check_positional loc b args;
      let params = List.map (fun p -> { p with pty = member_ty b p.pty }) m.msig.params in
      let xs, order = bind_args fs loc params args kws in
      let xs = if is_dinit m then fill_factories b params xs else xs in
      one (BaseInit (m, xs, order))
    | None when subclass b Exceptions.base_exc -> one (exception_init fs loc args kws)
    | None -> if args <> [] || kws <> [] then error loc "%s has no __init__ taking arguments" b.cname; one SuperInit)
  | Some c when subclass c Exceptions.base_exc -> one (exception_init fs loc args kws)
  | _ ->
    if args <> [] || kws <> [] then error loc "super().__init__() of a built-in or host base takes no arguments here";
    one SuperInit
