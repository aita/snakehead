(* SPDX-License-Identifier: MIT *)
(* Checking what a name means: whether it is bound where it is read, the classes and their constants, and `:=`. *)

open Hir
open Context
open Types
open Narrow
open Builtins
open Check_base
open Check_tools
module A = H1.Tree
module W = H1.Walk
module Lower = H1.Lower

(* the names whose first `:=` is being typed (bound_in_unit) *)
let typing : string list ref = ref []

(* A typed module's Enum member that typed code gives dynamic code is its twin's there (Enum_twins),
   whatever is done with it; and the twin's class, which a function of dynamic code may give, is the
   Enum in typed code. *)
let twinned ?expected (x : expr) =
  match x.ty with
  (* (a member that is an int or a str as well, where a hint names its class: its operators, its
     methods and its comparisons are found when they run) *)
  | TClass c when dynamic_now () && c.cmod <> Dynamic.enum_module && Hashtbl.mem Types.dynamic_mods c.cmod && Dynamic.is_value_enum c
                  && (match expected with Some (TClass _ | TOptional _) -> false | _ -> true) -> to_any x.loc x
  | _ ->
  if Hashtbl.length Enum_twins.mods = 0 || Hashtbl.mem Enum_twins.mods !cur_mod then x
  else match x.ty with
    | TEnum en when dynamic_now () && Enum_twins.has_twin en && (match expected with Some (TEnum _) -> false | _ -> true) -> to_any x.loc x
    | TClass _ when not (dynamic_now ()) -> (
      match twin_enum x.ty with
      | Some en -> dyn_to x.loc ~target:(TEnum en) (to_any x.loc x)
      | None -> x)
    | _ -> x

(* A call that returns nothing, as a value of dynamic code (x = f(), [print(v) for v in xs],
   f() is None): the call made, then None. Not where a None is what is expected: the return of a
   function that returns None, which gives the call itself. *)
let none_of_call ?expected (x : expr) =
  match x.e with
  | (Call _ | CallValue _ | Comp _) when x.ty = TNone && expected <> Some TNone && dynamic_now () ->
    let res = new_var (Hidden.none_result x.loc) TAny in
    mk (Comp ([ mk_stmt (ExprStmt x) x.loc; mk_stmt (Assign (res, to_any x.loc (mk None_ TNone x.loc))) x.loc ], res)) TAny x.loc
  | _ -> twinned ?expected x

(* Whether [n] names a class whose call makes a value: a built-in type or one of the program's *)
let class_as_callable fs n =
  (builtin_name fs n && List.mem n [ "list"; "dict"; "set"; "int"; "float"; "str"; "bool" ])
  || (lookup_local fs n = None && (not (Hashtbl.mem fs.local_names n))
      && (match global_of fs n with Some (GClass c) -> not c.cbuiltin | _ -> false))

(* x := value: a Comp that assigns x and gives what x holds then. Where the value is of a narrower
   type than x (an int given to an int | None), a temporary holds it, and the expression is of
   the value's type, as mypy types it. *)
let check_walrus fs loc n (value : A.expr) =
  if List.mem n fs.unbound then
    error loc "Assignment to variable \"%s\" outside except: block (the except clause deleted it at its end, as CPython does; use another name in the clause)" n;
  let expected = Option.map (fun (v : var) -> v.vty) (lookup_local fs n) in
  let x = match Hashtbl.find_opt first_met loc with
    | None -> Hashtbl.replace first_met loc fs.narrowed; check_expr fs ?expected value
    | Some narrowed ->
      let now = fs.narrowed in
      fs.narrowed <- narrowed;
      let x = check_expr fs ?expected value in
      fs.narrowed <- now;
      x in
  let x = if lookup_local fs n = None then unwiden x else x in
  let hold v pre ty result =
    let last = List.nth pre (List.length pre - 1) in
    Hashtbl.replace walrus_ends last.id (last, v);
    rebound := v.vid :: !rebound;
    mk (Comp (pre, result)) ty loc in
  (* where a closure made before it reads x (forward_ref): x is bound now *)
  let flag = match lookup_local fs n with
    | Some { vforward = Some f; _ } when f <> "" -> Hashtbl.find_opt fs.vars f
    | _ -> None in
  let bind x =
    let v, x = assign_var fs loc n x in
    (* (the statement's operands are not checked in the order they run: nothing is told of x) *)
    fs.narrowed <- drop_var v.vid fs.narrowed;
    (v, x) in
  match lookup_local fs n with
  | known when (match known with Some v -> x.ty <> TNone && (flag <> None || not (equal_ty x.ty v.vty)) | None -> false)
               || (is_overtaken loc n && (known <> None || x.ty <> TNone)) ->
    let x = match known with Some v when x.ty = TNone -> expect_ty loc ~target:v.vty x | _ -> x in
    let t = new_var (Hidden.walrus loc) x.ty in
    Hashtbl.replace fs.vars t.vname t;
    let first = mk_stmt (Assign (t, x)) loc in
    let set = match flag with Some f -> [ mk_stmt (Assign (f, mk (Bool true) TBool loc)) loc ] | None -> [] in
    let v, x = bind (mk (Local t) t.vty loc) in
    hold v ((first :: set) @ [ mk_stmt (Assign (v, x)) loc ]) t.vty t
  | _ ->
    let v, x = bind x in
    hold v [ mk_stmt (Assign (v, x)) loc ] v.vty v

(* A name that has no type yet and that a `:=` of the statement being checked binds: its type is
   that value's (the operands are not checked in the order they run; Defassign finds a read
   before the binding). *)
let bound_in_unit fs loc n =
  match W.walrus_value n !current_unit with
  | Some value when Hashtbl.mem fs.local_names n && not (List.mem n !typing) ->
    let saved = !typing in
    typing := n :: saved;
    let x = Fun.protect ~finally:(fun () -> typing := saved) (fun () -> unwiden (check_expr fs value)) in
    if lookup_local fs n = None && x.ty <> TNone then ignore (declare_var { fs with comp_state = None } loc n x.ty);
    lookup_local fs n <> None
  | _ -> false

(* In an inference run, a function without hints that the module's top calls is checked at that
   call, in the middle of the initialisation: the variable [n] of the top, where the statements
   before the call gave it a type (it is the module's once the initialisation is checked). *)
let typed_by_top fs n =
  match !top_scope with
  | Some t when !Implicit.active && t.menv.globals == fs.menv.globals && t != fs && Hashtbl.mem pending_vars n -> Hashtbl.find_opt t.vars n
  | _ -> None

(* A name nothing binds, in code of the REPL's prompt: reading it raises NameError when it runs, as
   in CPython (a name bound later compiles this code again) *)
let late_name () = !Dynamic.late_names && dynamic_now () && List.mem !Syntax.Diag.file !Dynamic.forced
let undefined_name loc n =
  if not (List.mem n !Dynamic.late) then Dynamic.late := n :: !Dynamic.late;
  dyn "builtin:defined" TAny loc [ dyn "builtin:unbound" TAny loc []; mk (Str n) TStr loc ]

let clause_ended : 'a. A.loc -> string -> 'a = fun loc n ->
  error loc "%s is unbound here: an except clause's `as` name is deleted at the end of the clause (CPython raises NameError); assign it to another variable inside the clause" n

(* A closure reads [n], a local of an enclosing function that the function assigns only after
   the closure is made (`def g(): return x` then `x = 5`): CPython reads it when the closure
   runs. [n] is declared at the read, in a cell, with the type of the first assignment of it
   after the closure's statement (a literal, `x: T = ...`, or a def). A flag, in a cell too and
   set after that assignment, tells whether it ran: every read of [n] in a closure tests it
   (check_name) and is CPython's NameError ("cannot access free variable ...") where it is not
   set, which no analysis of the calls could replace. Without such an assignment, or one whose
   type is not known here, the read is rejected, saying why. *)
let forward_ref fs (loc : A.loc) n =
  let rec up s =
    match s.outer with
    | None -> None
    | Some o ->
      if s.comp_state <> None then None
      else if Hashtbl.mem o.local_names n && o.comp_state = None then Some o
      else up o in
  match up fs with
  | None -> false
  | Some p ->
    let nope why =
      error loc "%s is read here by a closure before the enclosing function assigns it, as CPython allows (it reads %s when the closure runs); %s: not supported (assign %s before the closure is made)" n n why n in
    if p.gen_elt <> None then nope "the function is a generator or async";
    let body = Array.of_list p.body_ast in
    let i = ref (-1) in
    Array.iteri (fun k (s : A.stmt) -> if s.sloc.line <= loc.line then i := k) body;
    if !i < 0 then nope "the read is outside the function's statements";
    let i = !i in
    let assigns (s : A.stmt) = Hashtbl.mem (W.assigned_names [ s ]) n in
    if assigns body.(i) then nope "the same statement assigns it";
    let j = ref (-1) in
    Array.iteri (fun k s -> if !j < 0 && k > i && assigns s then j := k) body;
    if !j < 0 then nope "no later top-level statement assigns it";
    let sj = body.(!j) in
    let ty =
      let rec lit (e : A.expr) = match e.desc with
        | A.Constant (A.Int _ | A.Float _ | A.Str _ | A.Bool _) -> true
        | A.UnaryOp ((A.USub | A.UAdd), x) -> lit x
        | A.BinOp (a, _, b) -> lit a && lit b
        | _ -> false in
      match sj.s with
      | A.Assign ([ { desc = A.Name (m, _); _ } ], v) when m = n && lit v -> (check_expr p v).ty
      | A.Assign ([ { desc = A.Name (m, _); _ } ], _) when m = n ->
        nope "its type is not known here; annotate the assignment (x: T = ...) or assign a literal"
      | A.AnnAssign ({ desc = A.Name (m, _); _ }, a, Some _, _) when m = n -> ann_ty p.menv a
      | A.FunctionDef f when f.fname = n ->
        let a = f.fargs in
        if f.is_async || W.contains_yield f.body || f.decorators <> [] || a.posonlyargs <> [] || a.vararg <> None || a.kwonlyargs <> []
           || a.kwarg <> None || a.defaults <> [] || f.type_params <> [] then
          nope "the function it names is a generator, async, generic, decorated or takes defaults, *args or keyword-only parameters";
        let pt (x : A.arg) = match x.annotation with Some t -> ann_ty p.menv t | None -> nope "the function it names has unannotated parameters" in
        let ret = match f.returns with Some r -> ann_ty p.menv r | None -> nope "the function it names has no return annotation" in
        TFunc (List.map pt a.args, ret)
      | _ -> nope "its first assignment is not a plain `name = value`, `name: T = value` or def" in
    let v = declare_var p loc n ty in
    box p loc v;
    let fname = Names.hidden ("bound_" ^ n) in
    let flag = declare_var p loc fname TBool in
    box p loc flag;
    v.vforward <- Some fname;
    flag.vforward <- Some "";
    true

(* A closure reads [v], the `as` name of an enclosing except clause: CPython deletes the name at
   the clause's end, however the clause is left, so a call of the closure after it raises
   NameError ("cannot access free variable ..."). [v] goes into a cell with a flag, in a cell too,
   as for forward_ref: check_try sets the flag at the clause's start and clears it in a finally
   around the clause's body, and every read of [v] in a closure tests it (check_name). *)
let clause_name_read fs loc (v : var) =
  let rec owner s =
    if List.exists (function Some w -> w == v | None -> false) s.handler then Some s
    else match s.outer with Some o -> owner o | None -> None in
  match owner fs with
  | Some o when o != fs ->
    box fs loc v;
    (* a clause at the module's top (or in a function where the name is `global`): the closure
       reads a module variable, whose NameError is a global's *)
    let global = (match !top_scope with Some t -> t == o | None -> false)
                 || (match Hashtbl.find_opt o.vars v.vname with Some g -> g.vglobal <> None | None -> false) in
    let fname = Names.hidden ((if global then "clause_global_" else "clause_") ^ v.vname) in
    let flag = declare_var o loc fname TBool in
    box o loc flag;
    v.vforward <- Some fname;
    flag.vforward <- Some ""
  | _ -> ()

(* Whether [n] is `cls` in a class method (or a closure or lambda in one): the class of the object
   the method runs on. *)
let class_name fs n =
  n = "cls" && (match fctx.binding with Class _ -> true | _ -> false)
  && lookup_local fs n = None && not (Hashtbl.mem fs.local_names n)

(* The class `self` has in the method being checked: its Self where the signature names one (mypy) *)
let self_type_of (c : cls) = if fctx.self_type && c.origin = None then self_class c else c

(* The object a class method runs on, whose class is `cls`: self, or the parameter of the
   function a generator method makes *)
let class_receiver fs loc =
  match fctx.binding with
  | Class (Some n) -> check_expr fs (A.mk (A.Name (n, A.Made)) loc)
  | _ ->
    let rec mark s = match s.outer with Some o -> s.uses_self <- true; mark o | None -> () in
    mark fs;
    let rec cls s = match s.self_cls, s.outer with Some c, _ -> c | None, Some o -> cls o | None, None -> assert false in
    mk Self (TClass (self_type_of (cls fs))) loc

(* A Self inside another type (list[Self]) of a class above [c]: another C++ type for each class *)
let no_inner_self loc (c : cls) (owner : cls) (t : ty) =
  if generic_of c != generic_of owner && self_inside t then
    error loc "a %s of %s used on an object of its subclass %s is not supported yet (a Self inside another type)" (ty_name t) owner.cname (generic_of c).cname

(* What a call of a method of class [owner] on an object of class [c] gives, [raw] the type the
   method's signature has and [call] the call at a type: with a Self in it, of [c]. Where [c] is a
   class below [owner] the C++ gives an [owner], checked to be a [c] (as it is, unless an object
   was passed through [owner]'s type). *)
let self_result fs loc (c : cls) (owner : cls) (raw : ty) (call : ty -> expr) =
  if not (mentions_self raw) || generic_of c == generic_of owner then call (member_ty c raw)
  else begin
    let owner = as_seen_from c owner in
    let narrow (x : expr) = call_builtin (Narrow (TClass (unself c))) (TClass c) loc [ x ] in
    match raw with
    | TClass { cself = true; _ } -> narrow (call (TClass owner))
    | TOptional (TClass { cself = true; _ }) ->
      let v = new_var (Hidden.self_result loc) (TOptional (TClass owner)) and r = new_var (Hidden.self_narrowed loc) (TOptional (TClass c)) in
      Hashtbl.replace fs.vars v.vname v;
      Hashtbl.replace fs.vars r.vname r;
      let set = mk_stmt (Assign (v, call v.vty)) loc in
      let none = mk_stmt (Assign (r, mk None_ r.vty loc)) loc in
      let read = mk (Local v) v.vty loc in
      let some = mk_stmt (Assign (r, narrow read)) loc in
      mk (Comp ([ set; mk_stmt (If (mk (IsNone (read, true)) TBool loc, [ none ], [ some ])) loc ], r)) r.vty loc
    | _ -> no_inner_self loc c owner raw; assert false
  end

let class_object loc (c : cls) =
  let rec host (k : cls) = k.chost <> None || (match k.base with Some b -> host b | None -> false) in
  if host c then error loc "a static or class method called on %s, a class deriving from a host class, is not supported yet: call it on an object" c.cname;
  call_builtin (ClassObject c) (TClass c) loc []

(* What `base.attr` names where [base] is a class and [attr] one of its static or class methods:
   the object the method runs on. For `C` and `Box[int]` it is the class's own (ClassObject);
   for `cls` the object the method being checked runs on, whose class it is; for `type(x)` x. *)
let class_level_receiver fs (base : A.expr) attr =
  let has (c : cls) = match find_method c attr with Some m -> is_class_level m | None -> false in
  match base.desc with
  | A.Name (n, _) when class_name fs n -> Some (class_receiver fs base.loc)
  | A.Name (n, _) -> (
    match global_of fs n with
    | Some (GClass c) when has c ->
      if c.tparams <> [] then
        error base.loc "calling a static or class method of the generic class %s needs its type arguments here: %s[...].%s" n n attr;
      Some (class_object base.loc c)
    | _ -> None)
  | A.Subscript ({ desc = A.Name (n, _); _ }, _) -> (
    match global_of fs n with
    | Some (GClass c) when c.tparams <> [] && (has c || const_owner c attr <> None) -> (
      match written_type fs.menv base with TClass i -> Some (class_object base.loc i) | _ -> None)
    | _ -> None)
  | A.Call ({ desc = A.Name ("type", _); _ }, [ x ], []) when builtin_name fs "type" -> (
    match (check_expr fs x).ty with
    | TClass c when has c || const_owner c attr <> None -> Some (check_expr fs x)
    | _ -> None)
  | _ -> None

(* -- the constants of classes (Class_consts) -- *)

(* The value of class [k]'s own constant [attr] *)
let constant_value fs loc (k : cls) attr =
  match List.find_opt (fun (x : const) -> x.kname = attr) k.classvars with
  | Some x -> mk (Const x) x.kty loc
  | None ->
    let h = List.assoc attr k.moved in
    (* (typed by the module's initialisation, which may be under way: its variable then) *)
    let started = match !top_scope with
      | Some t when k.cmod = !cur_mod && not (Hashtbl.mem fs.menv.globals h) -> Hashtbl.find_opt t.vars h
      | _ -> None in
    if started <> None then local_expr fs (Option.get started) loc
    else if k.cmod = !cur_mod then
      match Hashtbl.find_opt fs.menv.globals h with
      | Some (GVar v) when lookup_local fs h = None && not !Decl.in_def_time -> local_expr fs v loc
      | _ -> check_expr fs (A.mk (A.Name (h, A.Made)) loc)
    else
      match Option.bind (Hashtbl.find_opt pctx.module_globals k.cmod) (fun g -> Hashtbl.find_opt g h) with
      | Some (GConst { kty = TStr; kvalue = { e = Str _; _ } as v; _ }) -> { v with loc }
      | Some (GConst x) -> mk (Const x) x.kty loc
      | Some (GVar v) -> local_expr fs v loc
      | _ -> error loc "%s.%s is not known yet here: annotate it (%s: ClassVar[T] = ...)" k.cname attr attr

(* Whether a module that the program loads while it runs may derive a class from [c] or one below it (Driver.Adapters) *)
let adapted (c : cls) =
  let c = generic_of c in
  Hashtbl.length Class_consts.adapted > 0
  && (Hashtbl.mem Class_consts.adapted (c.cmod, c.cname)
      || List.exists (fun (k : cls) -> Hashtbl.mem Class_consts.adapted (k.cmod, k.cname) && derives k c) !all_classes)

(* What a class of such a module has for [attr], which its class below the program's asks for: [value], the program's, or its own *)
let asked_constant (k : cls) attr (value : expr) loc =
  match Option.bind (Hashtbl.find_opt pctx.module_globals "_snakehead_derive") (fun g -> Hashtbl.find_opt g "over_value") with
  | Some (GFunc f) ->
    let args = [ to_any loc (mk Self (TClass k) loc); mk (Str attr) TStr loc; to_any loc value ] in
    mk (Call (Func f, args, [ 0; 1; 2 ])) TAny loc
  | _ -> value

(* Whether class [k]'s constant [attr] has its type yet: a variable of the module being checked
   gets it from the module's initialisation *)
let constant_known (k : cls) attr =
  match List.assoc_opt attr k.moved with
  | None -> true
  | Some h -> (match Option.bind (Hashtbl.find_opt pctx.module_globals k.cmod) (fun g -> Hashtbl.find_opt g h) with
      | Some (GConst _ | GVar _) -> true
      | _ -> k.cmod = !cur_mod && (match !top_scope with Some t -> Hashtbl.mem t.vars h | None -> false))

(* The hidden class method that gives [attr], of the type it has in [o], for the class of its
   object: a method of the topmost class of [o]'s chain that gives it that type, overridden by each
   class below that binds it (those the program has declared; a module checked later adds its own,
   constant_getters). *)
let const_getter fs loc (o : cls) attr =
  let ret = (constant_value fs loc o attr).ty in
  let rec root (k : cls) =
    match Option.bind k.base (fun b -> const_owner b attr) with
    | Some b when equal_ty (constant_value fs loc b attr).ty ret -> root b
    | _ -> k in
  let root = root o in
  let name = Class_consts.getter attr (Decl.depth root) in
  let has (k : cls) = List.find_opt (fun (m : meth) -> m.mname = name) k.methods in
  let below (k : cls) = Class_consts.is_adapter k.cmod && (match const_owner k attr with Some o -> not (List.mem attr o.finals) && constant_known o attr | None -> false) in
  let own = List.filter (fun (k : cls) -> derives k root && (Hir.own_attribute k attr || below k) && k.origin = None) !all_classes in
  let own = List.stable_sort (fun a b -> compare (Decl.depth a) (Decl.depth b)) own in
  List.iter (fun (k : cls) ->
      if has k = None && constant_known k attr then begin
        if not (below k || List.exists (fun (x : const) -> x.kname = attr) k.classvars || List.mem_assoc attr k.moved) then
          error k.cloc "%s.%s, a constant of the class %s, is something else in %s: not supported" root.cname attr root.cname k.cname;
        let l = k.cloc in
        let args = { A.posonlyargs = []; args = [ { A.name = "cls"; annotation = None; aloc = l } ]; vararg = None; kwonlyargs = [];
                     kw_defaults = []; kwarg = None; defaults = [] } in
        let mast = { A.fname = name; fargs = args; body = []; decorators = [ A.mk (A.Name ("classmethod", A.Made)) l ]; returns = None; type_params = []; is_async = false } in
        let value = if not (below k) then constant_value fs l k attr
          else
            let own = constant_value fs l (Option.get (const_owner k attr)) attr in
            if dyn_reads_as own.ty then asked_constant k attr own l else own in   (* (else Driver.Adapters lets none give it another) *)
        let value = expect_ty l ~target:ret value in
        let m = { mname = name; mcls = k; msig = { params = []; ret }; mbody = [ mk_stmt (Return (Some value)) l ]; mloc = l; mdoc = None; mast;
                  mraises = []; mfails = false; mvirtual = false; moverrides = []; mnoalloc = None; mnoraise = None; munsafe = None; mhost = None; mmono = [] } in
        (match Option.bind k.base (fun b -> find_method b name) with
         | Some bm -> bm.mvirtual <- true; bm.moverrides <- bm.moverrides @ [ m ]
         | None -> ());
        (* the getters last, by name: the VM's slots are the same in each chunk of the REPL,
           whichever constant is read first *)
        let getters, others = List.partition (fun (m : meth) -> Class_consts.is_getter m.mname) k.methods in
        k.methods <- others @ List.sort (fun (a : meth) (b : meth) -> compare a.mname b.mname) (m :: getters)
      end) own;
  match find_method o name with
  | Some m -> m
  | None -> error loc "%s.%s is read here before the module's top gave it its value" o.cname attr

(* [attr], a constant of [c]'s chain, read on the class ([recv] None) or through an object: the
   object's class may be one below [c] that gives it another value, so there the class of the
   object gives it (const_getter), where the program has such a class *)
let class_constant fs loc (c : cls) attr (recv : expr option) =
  let o = Option.get (const_owner c attr) in
  match recv with
  | None -> constant_value fs loc o attr
  | Some r ->
    let simple = match r.e with Local _ | Self | Call (Builtin { bk = ClassObject _; _ }, _, _) -> true | _ -> false in
    let fixed = List.mem attr o.finals || Decl.makes_itself (generic_of c) || not (Class_consts.maybe_overridden attr || adapted c) in
    if simple && fixed then constant_value fs loc o attr
    else begin
      let m = const_getter fs loc o attr in
      mk (Call (Method m, [ r ], [ 0 ])) m.msig.ret loc
    end

(* The constant a base of [n]'s class has of the same name, with its type *)
let inherited_constant fs n =
  match Hashtbl.find_opt Class_consts.constant_of n with
  | None -> None
  | Some (cname, attr) -> (
    match Hashtbl.find_opt fs.menv.globals cname with
    | Some (GClass c) ->
      Option.map (fun (o : cls) -> (o, (constant_value fs A.no_loc o attr).ty)) (Option.bind c.base (fun b -> const_owner b attr))
    | _ -> None)

(* mypy's rule for a constant a base class has too *)
let check_constant_type loc t (base : cls) bt =
  let fits =
    equal_ty t bt || assignable ~target:bt t || (bt = TFloat && t = TInt)
    || (try ignore (expect_ty loc ~target:bt (mk (Local (new_var "_" t)) t loc)); true with Syntax.Diag.Error _ -> false) in
  if not fits then
    error loc "Incompatible types in assignment (expression has type \"%s\", base class \"%s\" defined the type as \"%s\")" (ty_name t) base.cname (ty_name bt)

(* Each constant of the module's classes that a base has too, once the module's initialisation gave every
   one its type: of a type the base's takes, and the base's getter, if one was made, overridden *)
let constant_getters fs classes =
  List.iter (fun ((c : cls), _, _) ->
      List.iter (fun attr ->
          (* (in the REPL a class's getters are there from its own chunk on; dynamic code reads by them) *)
          if (!Class_consts.open_ended || Hashtbl.length Types.dynamic_mods > 0) && c.tparams = [] then ignore (const_getter fs c.cloc c attr);
          match Option.bind c.base (fun b -> const_owner b attr) with
          | None -> ()
          | Some o ->
            check_constant_type c.cloc (constant_value fs c.cloc c attr).ty o (constant_value fs c.cloc o attr).ty;
            List.iter (fun (k : cls) ->
                if List.exists (fun (m : meth) -> m.mname = Class_consts.getter attr (Decl.depth k)) k.methods then ignore (const_getter fs c.cloc k attr))
              (List.map generic_of (strict_ancestors c)))
        (List.map (fun (k : const) -> k.kname) c.classvars @ List.map fst c.moved);
      if Class_consts.is_adapter c.cmod then
        List.iter (fun (o : cls) ->
            List.iter (fun attr -> if not (List.mem attr o.finals) && (match const_owner c attr with Some k -> k == o | None -> false) then ignore (const_getter fs c.cloc o attr))
              (List.map (fun (k : const) -> k.kname) o.classvars @ List.map fst o.moved)) (List.map generic_of (strict_ancestors c))) classes

let nonlocal_note fs (xs : expr list) =
  let cell (x : expr) = match x.e with
    | Local v when Hashtbl.mem fs.cells v.vname && (match v.vty with TOptional _ | TUnion _ -> true | _ -> false) -> Some v.vname
    | _ -> None in
  match List.find_map cell xs with
  | Some n ->
    Printf.sprintf ": %s is not narrowed here, as a nested function assigns it (nonlocal %s) and a call in this statement may run it (a compile-time difference: CPython reads %s before the call); copy %s into a local first" n n n n
  | None -> ""

(* Whether [body] uses the name [n] only to call it, outside its nested functions and after [def], which alone binds it *)
let called_only n (def : A.stmt) (body : A.stmt list) =
  let after (l : A.loc) = (l.line, l.col) > (def.sloc.end_line, def.sloc.end_col) in
  let rec expr (e : A.expr) = match e.desc with
    | A.Name (x, _) -> x <> n && x <> "locals"
    | A.Call ({ desc = A.Name (x, _); loc }, args, kws) when x = n -> after loc && List.for_all expr args && List.for_all (fun (k : A.keyword) -> expr k.value) kws
    | A.Lambda _ | A.Comp (`Gen, _, _) -> not (W.exists_expr (fun x -> A.is_name n x) e)   (* (a function of its own) *)
    | _ -> List.for_all expr (W.children e) in
  let used = W.exists_expr (fun x -> A.is_name n x) in
  let rec names (s : A.stmt) = match s.s with
    | A.FunctionDef f -> List.exists names f.body || List.exists used (f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults @ f.decorators)
    | A.ClassDef c -> List.exists names c.cbody || List.exists used (List.map Lower.of_syntax c.bases @ c.cdecorators)
    | _ -> List.exists used (W.own_exprs s) || List.exists (List.exists names) (W.blocks s) in
  let rec stmt (s : A.stmt) = s == def || match s.s with
    | A.FunctionDef _ | A.ClassDef _ -> not (names s)
    | A.Delete ts -> not (List.exists used ts)
    | _ -> List.for_all expr (W.own_exprs s) && List.for_all (List.for_all stmt) (W.blocks s) in
  not (Hashtbl.mem (W.assigned_names (List.filter (fun s -> s != def) body)) n) &&
  List.for_all stmt body

(* A local that no other function and no thread assigns: read twice, it gives the same *)
let own_local fs (v : var) =
  not (module_var fs v) && not v.boxed && not (Hashtbl.mem fs.cells v.vname) && not (List.mem v.vname fs.nonlocals)

(* The class [v], where it is an Enum of dynamic code's (Dynamic.enums), as an Any: what is done with
   one (for m in C, C["RED"], C(1), m in C) is the runtime's work, which reads its __members__ *)
let enum_class_value fs (v : expr) =
  match v.e with
  | TypeRef (TClass c) when dynamic_now () && Dynamic.is_enum_class c -> to_any v.loc v
  | _ when dynamic_now () && (match v.ty with TType (TClass c) -> Dynamic.is_enum_class c | _ -> false) -> to_any v.loc v   (* (type(self)) *)
  | _ -> v

(* The names of the module defining a generic function or class ([home], a C++ module name),
   where its type parameters' bounds are written. *)
let home_env fs home =
  match Option.bind home (Hashtbl.find_opt pctx.module_globals) with
  | Some globals -> { globals }
  | None -> fs.menv
