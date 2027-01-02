(* SPDX-License-Identifier: MIT *)
(* The whole-program passes after the checker, in their order. Each reads what the ones
   before it left in the HIR (or in their tables):

   1. definite assignment (Defassign), each function and method on its own; the fields that may
      be read before they are set (Unset.classes), which the effects and the lowering read;
   2. raises and fails (Effects.raises_and_fails): what each function may raise, whether it
      may fail, which functions are recursive, which classes are made in two phases;
   3. escapes (Escape.run, Closure_frames.run): which objects and closures live in their function's frame; it needs the
      recursive functions (their frame budget) and what making an object may raise;
   4. the claims and the rules on effects (Effects.claims_and_rules): an object in the frame is
      no allocation, so it needs the escapes;
   5. side-effect levels (Levels.compute), which the lowering's evaluation order reads;
   6. the restrictions that depend on how the lowering writes C++ (Restrictions.program),
      which read all of the above;
   7. a call returning None used as a value (none_values).

   Before them, the generic functions whose instances would have no end (Instances), and the
   dataclasses hashed by their fields (check_hashed), wherever the program uses them as keys.

   They run over all modules at once: a subclass in an importing module can override a method
   of an imported one, which changes what a call of it in the imported module may do. *)

open Hir

(* [b] with an else for each if of Defassign.closed: its block in the place of the statement where no other code can
   change what it tests, so that the test always holds; else a stop, where CPython would go on past it. *)
let rec close_ifs (b : stmt list) : stmt list = List.concat_map (fun (s : stmt) ->
    match s.s with
    | If (c, body, []) when Hashtbl.mem Defassign.closed s.id ->
      let body = close_ifs body in
      let tested, name = Hashtbl.find Defassign.covering s.id in
      let holds = match tested with
        | Own v -> not (v.boxed || v.vglobal <> None) && test_only c
        | Still -> not !Syntax.Threads.on && (match c.e with Compare (_, a, b) -> test_only ~field:true a && test_only ~field:true b | _ -> false)
        | Shared -> (match c.e with Bool true -> true | _ -> false) in
      if holds then body
      else begin
        let text = Printf.sprintf "no branch matched: %s changed between the tests of it" name in
        let stop = Builtins.call_builtin AssertFail TNone s.sloc [ { e = Str text; ty = TStr; loc = s.sloc } ] in
        [ { s with s = If (c, body, [ Guards.mk_stmt (ExprStmt stop) s.sloc ]) } ]
      end
    | _ -> [ map_blocks close_ifs s ]) b

(* An expression that only reads locals and compares; with [~field], a field too *)
and test_only ?(field = false) (x : expr) =
  match x.e with
  | Local _ | EnumMember _ | Int _ | Str _ | Bool _ | None_ | TypeRef _ -> true
  | Self | Field _ -> field && List.for_all (test_only ~field) (children x)
  | Compare _ | IsNone _ | IsInstance _ | InstanceOf _ | TypeOf _ | Not _ | And _ | Or _ | Truth _ | Widen _ | UnionGet _ ->
    List.for_all (test_only ~field) (children x)
  | _ -> false

(* [check], of a function whose body is [body]: where it is refused, again with the ifs that cover every value taken
   as such (Defassign.covering), and the body written so *)
let checked_closed check body set =
  try check () with Syntax.Diag.Error _ when Hashtbl.length Defassign.covering > 0 ->
    Hashtbl.reset Defassign.closed;
    Defassign.at_breaks := [];
    Defassign.close := true;
    Fun.protect ~finally:(fun () -> Defassign.close := false) check;
    set (close_ifs body)

(* A function whose result is Never or NoReturn may not reach its end, as mypy has it *)
let never_ends ~md ~name loc body =
  if Hashtbl.mem Decl.never_returns (md, name, loc) && not (Hashtbl.mem Types.dynamic_mods md) && Defassign.completes body then
    Syntax.Diag.error loc "Implicit return in function which does not return: %s can reach its end" name

(* (a generic function's instances only: in its body, which has them one after the other, what follows one that always
   returns is not reached. The body is made of theirs again where one of them was written anew.) *)
let rec check_func (f : func) =
  if f.mono = [] then begin
    checked_closed (fun () -> Defassign.check_func f) f.body (fun b -> f.body <- b);
    never_ends ~md:f.fmod ~name:f.name f.floc_ f.body
  end
  else begin
    let before = List.map (fun (_, (g : func)) -> g.body) f.mono in
    List.iter (fun (_, g) -> check_func g) f.mono;
    if not (List.for_all2 (fun b (_, (g : func)) -> b == g.body) before f.mono) then f.body <- Numeric_args.func_body f
  end

let rec check_meth (m : meth) =
  if m.mmono = [] then begin
    checked_closed (fun () -> Defassign.check_meth m) m.mbody (fun b -> m.mbody <- b);
    if m.mcls.ckind <> CKProtocol && not (Hashtbl.mem Stdmods.abstract (Stdmods.abstract_key m.mcls m.mname)) then
      never_ends ~md:m.mcls.cmod ~name:m.mname m.mloc m.mbody
  end
  else begin
    let before = List.map (fun (_, (g : meth)) -> g.mbody) m.mmono in
    List.iter (fun (_, g) -> check_meth g) m.mmono;
    if not (List.for_all2 (fun b (_, (g : meth)) -> b == g.mbody) before m.mmono) then m.mbody <- Numeric_args.meth_body m
  end

(* The bodies that have been through it. Lifetime: one program *)
let assigned_in : unit Effects.Bodies.t = Effects.Bodies.create 64

(* [again]: of a program that has been through it (analyse_again), whose flags are in it: what is asked of a body of typed code is of it
   alone, so that one which is as it was is not asked again *)
let definite_assignment ~again (p : program) =
  Hashtbl.reset Defassign.unbound_globals;
  List.iter (fun (m : module_) ->
      List.iter (function
          | IFunc f when f.name = Names.hidden "init" -> Defassign.note_unbound_globals f
          | _ -> ()) m.items) p.modules;
  Hashtbl.reset Defassign.maybe_free;
  if not again then Effects.Bodies.reset assigned_in;
  let as_it_was body = again && Hashtbl.length Types.dynamic_mods = 0 && Effects.Bodies.mem assigned_in body in
  let check_func (f : func) = if not (as_it_was f.body) then (check_func f; Effects.Bodies.replace assigned_in f.body ()) in
  let check_meth (m : meth) = if not (as_it_was m.mbody) then (check_meth m; Effects.Bodies.replace assigned_in m.mbody ()) in
  let check () = List.iter (fun (m : module_) ->
      enter_mod m.mod_name;
      List.iter (function
          | IFunc f -> check_func f
          | IClass c -> Defassign.check_post_init c; List.iter check_meth c.methods
          | IConst _ | IEnum _ -> ()) m.items;
      List.iter (fun ((c : func), _) -> check_func c) m.closures;
      List.iter (fun ((c : func), _) -> check_func c) m.method_closures) p.modules in
  (* again while a function shows one more local its closures may read unbound (dynamic code's) *)
  let rec go known =
    check ();
    let n = Hashtbl.length Defassign.maybe_free in
    if n > known then go n in
  Hashtbl.reset Defassign.unset_reads;
  go 0;
  if not again then Unset_locals.program p

(* A call that returns None as an operand (`print(xs.remove(x))`, `str(f())`): C++ has no
   value of a void call, and mypy rejects it too (func-returns-value). Only as a statement,
   or as what a function returning None returns (a lambda's body). After the restrictions,
   whose messages say more of the cases they know (a raising call, a re-entering host call). The first is the error; those after it in
   dynamic code are noted with it, so that one more load of the program answers all of them (Front.load_program). *)
let none_places (m : module_) =
  let found = ref [] in
  let returns_none (x : expr) = match x.e with Call _ | CallValue _ | Comp _ -> x.ty = TNone | _ -> false in
  let rec operand (x : expr) =
    if returns_none x then found := (!Syntax.Diag.file, x.loc) :: !found;
    List.iter operand (children x)
  in
  let top (x : expr) = if returns_none x then List.iter operand (children x) else operand x in
  let body (b : stmt list) =
    List.iter (iter_stmt (fun (s : stmt) ->
        match s.s with
        | ExprStmt x | Return (Some x) -> top x
        | _ -> List.iter operand (stmt_exprs s))) b
  in
  List.iter (function
      | IFunc f -> body f.body
      | IClass c -> List.iter (fun me -> body me.mbody) c.methods
      | IConst _ | IEnum _ -> ()) m.items;
  List.iter (fun ((f : func), _) -> body f.body) m.closures;
  List.iter (fun ((f : func), _) -> body f.body) m.method_closures;
  List.rev !found

let refuse_none_values = function
  | [] -> ()
  | (file, loc) :: others ->
    let message = "this call returns None, which is not a value: make the call a statement of its own" in
    List.iter (fun (file, loc) -> if Anys.ours file then Anys.fail file loc message) others;
    Syntax.Diag.file := file;
    Syntax.Diag.error loc "%s" message
let none_values (m : module_) = refuse_none_values (none_places m)

(* The types that generic code hashes: a type parameter that is a dict key or a set element in a
   generic function or class (in its signature, its fields, its bodies) must stand for a hashable type
   wherever it is given one, whose hash is then generated as for `dict[Key, V]` written out
   (Types.require_hashable). A generic body is checked once, whatever its parameters stand for, so
   that is followed here over the whole program, through generic code that gives its own type
   parameter on, and through the bases of classes (`class Rows(Repo[Key, Row])`). *)
type generic = GFunc of string * string * int | GClass of string * string

let hashed_type_args (p : program) =
  let fkey (f : func) = GFunc (f.fmod, f.name, f.floc_.line)
  and mkey (m : meth) = GFunc (m.mcls.cmod, m.mcls.cname ^ "." ^ m.mname, m.mloc.line)
  and ckey (c : cls) = let g = generic_of c in GClass (g.cmod, g.cname) in
  let names tps = List.map (fun (t : Syntax.Ast.type_param) -> t.tname) tps in
  (* the type parameters hashed, and what each generic is given: at which place, by which one *)
  let hashed = Hashtbl.create 16 and work = Queue.create () in
  let given = Hashtbl.create 64 in
  let hash scope n =
    match List.find_opt (fun (_, ns) -> List.mem n ns) scope with
    | Some (k, _) when not (Hashtbl.mem hashed (k, n)) -> Hashtbl.replace hashed (k, n) (); Queue.add (k, n) work
    | _ -> () in
  let give target ns tys scope loc =
    if List.length ns = List.length tys then
      List.iter2 (fun n t -> Hashtbl.add given (target, n) (t, scope, loc, !cur_mod)) ns tys in
  let rec has_var = function
    | TVar _ -> true
    | TTuple ts | TUnion ts -> List.exists has_var ts
    | TTupleOf t | TOptional t | TFrozenSet t -> has_var t
    | _ -> false in
  (* a key of type [t]: its type parameters are hashed; a part without one, where the generic code
     is given it (at [loc]), must be hashable *)
  let rec key ?(check = true) scope loc t =
    if not (has_var t) then (if check then Types.require_hashable `Either loc t)
    else match t with
      | TVar n -> hash scope n
      | TTuple ts | TUnion ts -> List.iter (key ~check scope loc) ts
      | TTupleOf t | TOptional t | TFrozenSet t -> key ~check scope loc t
      | _ -> () in
  (* hash(x) of a type parameter's value: what it stands for is of a type whose hash is CPython's *)
  let valued = Hashtbl.create 4 and value_work = Queue.create () in
  let rec value scope loc t = match t with
    | TVar n ->
      (match List.find_opt (fun (_, ns) -> List.mem n ns) scope with
       | Some (k, _) when not (Hashtbl.mem valued (k, n)) -> Hashtbl.replace valued (k, n) (); Queue.add (k, n) value_work
       | _ -> ())
    | TInt | TFloat | TBool | TStr | TBytes -> ()
    | TTuple ts -> List.iter (value scope loc) ts
    | TFrozenSet t -> value scope loc t
    | TClass c when find_method c "__hash__" <> None && c.chost = None -> ()
    | t -> Syntax.Diag.error loc "hash() of a %s, which a type parameter stands for here, is not supported yet" (ty_name t) in
  let bounds scope (tps : Syntax.Ast.type_param list) =
    match Hashtbl.find_opt Context.pctx.module_globals !cur_mod with
    | Some g -> List.iter (fun (p : Syntax.Ast.type_param) -> match p.tbound with
        | Some b when (Types.traits_of g b).hashed -> hash scope p.tname
        | _ -> ()) tps
    | None -> () in
  let seen = Hashtbl.create 64 in
  let rec ty scope loc t =
    match t with
    | TInt | TFloat | TBool | TStr | TNone | TVar _ | TAny -> ()
    | _ ->
      (* (each type once in a scope) *)
      let k = (Types.shape 3 t, List.map fst scope) in
      let met = Option.value (Hashtbl.find_opt seen k) ~default:[] in
      if not (List.exists (equal_ty t) met) then begin
        Hashtbl.replace seen k (t :: met);
        (match t with
         | TDict (k, _) | TDictView (_, k, _) | TSet k | TFrozenSet k -> key ~check:false scope loc k
         | TClass ({ origin = Some g; targs; _ } as c) when not c.cself ->
           give (ckey g) (names g.tparams) targs scope loc;
           Option.iter (fun b -> ty scope loc (TClass b)) c.base
         | _ -> ());
        ignore (Types.map_ty (fun u -> ty scope loc u; u) t)
      end in
  let expr scope (x : expr) =
    ty scope x.loc x.ty;
    match x.e with
    | Call (Generic (f, tys), _, _) | GenericRef (f, tys) -> give (fkey f) (names f.fast.type_params) tys scope x.loc
    | Call (GenericMethod (m, tys), _, _) -> give (mkey m) (names m.mast.type_params) tys scope x.loc
    | Call (Builtin { bk = Hash t; _ }, [ y ], _) -> key ~check:false scope x.loc y.ty; (match t with TVar _ -> value scope x.loc t | _ -> ())
    | _ -> () in
  let body scope (b : stmt list) =
    List.iter (iter_stmt (fun s -> List.iter (iter_expr (expr scope)) (stmt_exprs s))) b;
    List.iter (fun (v : var) -> ty scope Syntax.Ast.no_loc v.vty) (Cpp_shape.collect_vars [] b) in
  let sig_ scope loc (s : signature) = List.iter (fun p -> ty scope loc p.pty) s.params; ty scope loc s.ret in
  let func scope (f : func) =
    let scope = if f.fast.type_params = [] then scope else (fkey f, names f.fast.type_params) :: scope in
    bounds scope f.fast.type_params;
    sig_ scope f.floc_ f.fsig; body scope f.body in
  let of_class (c : cls) = if c.tparams = [] then [] else [ (ckey c, names c.tparams) ] in
  List.iter (fun (m : module_) ->
      enter_mod m.mod_name;
      List.iter (function
          | IFunc f -> func [] f
          | IClass c ->
            let scope = of_class c in
            bounds scope c.tparams;
            Option.iter (fun b -> ty scope c.cloc (TClass b)) c.base;
            List.iter (fun (f : field) -> ty scope f.floc f.fty) c.fields;
            List.iter (fun (me : meth) ->
                let scope = if me.mast.type_params = [] then scope else (mkey me, names me.mast.type_params) :: scope in
                bounds scope me.mast.type_params;
                sig_ scope me.mloc me.msig; body scope me.mbody) c.methods
          | IConst _ | IEnum _ -> ()) m.items;
      List.iter (fun ((f : func), (o : func)) -> sig_ [ (fkey o, names o.fast.type_params) ] f.floc_ f.fsig;
                  body [ (fkey o, names o.fast.type_params) ] f.body) m.closures;
      List.iter (fun ((f : func), (o : cls)) -> sig_ (of_class o) f.floc_ f.fsig; body (of_class o) f.body) m.method_closures) p.modules;
  while not (Queue.is_empty work) do
    let k = Queue.pop work in
    List.iter (fun (t, scope, loc, md) -> enter_mod md; key scope loc t) (Hashtbl.find_all given k)
  done;
  while not (Queue.is_empty value_work) do
    let k = Queue.pop value_work in
    List.iter (fun (t, scope, loc, md) -> enter_mod md; value scope loc t) (Hashtbl.find_all given k)
  done

(* Functions compared inside a container (`f in fs`, fs.index(f), fs == gs, a deque's), which the checker refuses
   where they are compared themselves: refused with the same text. Generic code is checked once, whatever its type
   parameters stand for, and may compare them (a deque's index): so each function that does is noted, and what its
   callers give those parameters is followed, through generic code that gives its own on. *)
let compared_functions (p : program) =
  let fkey (f : func) = GFunc (f.fmod, f.name, f.floc_.line)
  and mkey (m : meth) = GFunc (m.mcls.cmod, m.mcls.cname ^ "." ^ m.mname, m.mloc.line) in
  let names tps = List.map (fun (t : Syntax.Ast.type_param) -> t.tname) tps in
  let compared = Hashtbl.create 16 and work = Queue.create () and given = Hashtbl.create 64 in
  (* values of type [t] are compared in [owner], at [loc] *)
  let rec compare owner loc t = match t with
    | TFunc _ -> Syntax.Diag.error loc "comparing %s is not supported yet" (ty_name t)
    | TVar n when not (Hashtbl.mem compared (owner, n)) -> Hashtbl.replace compared (owner, n) (); Queue.add (owner, n) work
    | TOptional t | TMaybe t | TList t | TTupleOf t | TDict (_, t) -> compare owner loc t
    | TTuple ts | TUnion ts -> List.iter (compare owner loc) ts
    | TClass c -> Option.iter (fun m -> meth owner loc m t) (find_method c "__eq__")
    | _ -> ()
  and give target ns tys owner loc =
    if List.length ns = List.length tys then
      List.iter2 (fun n t ->
          Hashtbl.add given (target, n) (t, owner, loc, !cur_mod);
          if Hashtbl.mem compared (target, n) then compare owner loc t) ns tys
  (* a method's class type parameters, as its receiver, of type [t], has them *)
  and meth owner loc (m : meth) t = match t with
    | TClass c ->
      let ns = names (generic_of m.mcls).tparams in
      if ns <> [] then give (mkey m) ns (List.map (fun n -> Types.member_ty c (TVar n)) ns) owner loc
    | _ -> () in
  let expr owner (x : expr) =
    let meth m (recv : expr) = meth owner x.loc m recv.ty in
    let container (c : expr) = match c.ty with
      | TList _ | TTuple _ | TTupleOf _ | TDictView (VValues, _, _) -> true
      | _ -> false in
    let items (c : expr) = match c.ty with TDictView (_, _, v) -> v | t -> t in
    match x.e with
    | Compare ((Syntax.Ast.Eq | Syntax.Ast.NotEq), a, _) -> compare owner x.loc a.ty
    | Call (Generic (f, tys), _, _) | GenericRef (f, tys) -> give (fkey f) (names f.fast.type_params) tys owner x.loc
    | Call (GenericMethod (m, tys), recv :: _, _) -> give (mkey m) (names m.mast.type_params) tys owner x.loc; meth m recv
    | Call ((Method m | Super m), recv :: _, _) | BoundMethod (recv, m) | Operator (_, _, m, recv, _) -> meth m recv
    | Call (Builtin { bk = Contains _; _ }, c :: _, _) when container c -> compare owner x.loc (items c)
    | Call (Builtin { info = { bcall = CMethod ("contains" | "index" | "count" | "remove"); _ }; _ }, c :: _, _) when container c ->
      compare owner x.loc (items c)
    | Call (Builtin { info = { bcall = CFunc ("snakehead::py_contains" | "snakehead::py_index" | "snakehead::py_count" | "snakehead::py_remove"); _ }; _ }, c :: _, _)
      when container c -> compare owner x.loc (items c)
    | Call (Builtin { info = { bcall = CFunc ("snakehead::py_eq" | "snakehead::py_ne"); _ }; _ }, a :: _, _) -> compare owner x.loc a.ty
    | _ -> () in
  let body owner (b : stmt list) = List.iter (iter_stmt (fun s -> List.iter (iter_expr (expr owner)) (stmt_exprs s))) b in
  List.iter (fun (m : module_) ->
      enter_mod m.mod_name;
      List.iter (function
          | IFunc f -> body (fkey f) f.body
          | IClass c -> List.iter (fun (me : meth) -> body (mkey me) me.mbody) c.methods
          | IConst _ | IEnum _ -> ()) m.items;
      List.iter (fun ((f : func), (o : func)) -> body (fkey o) f.body) m.closures;
      List.iter (fun ((f : func), _) -> body (fkey f) f.body) m.method_closures) p.modules;
  while not (Queue.is_empty work) do
    let k = Queue.pop work in
    List.iter (fun (t, owner, loc, md) -> enter_mod md; compare owner loc t) (Hashtbl.find_all given k)
  done

(* A dataclass hashed by its fields (a dict key or set element) hashes them as CPython's tuple
   of them would, which the runtime can do for ints, floats, strs, bools, Enums and objects hashed so
   themselves. *)
let check_hashed (p : program) =
  let seen = ref [] in
  let rec hashed (cls : cls) =
    if not (List.memq cls !seen) then begin
      seen := cls :: !seen;
      if cls.subclasses <> [] then
        Syntax.Diag.error cls.cloc "%s, a class with subclasses, as a dict key or set element (hashed by its fields) is not supported yet" cls.cname;
      if cls.tparams <> [] then Syntax.Diag.error cls.cloc "a generic dataclass as a dict key or set element (hashed by its fields) is not supported yet";
      cls.hashed <- true;
      List.iter (fun (f : field) ->
          let ok = match (match f.fty with TMaybe t -> or_none t | t -> t) with
            | TInt | TFloat | TStr | TBool | TEnum _ -> true
            | TClass k when find_method k "__hash__" <> None -> true
            | TClass k when is_namedtuple k -> Types.hashable f.fty   (* as its tuple (Structural.nt_decls) *)
            | TClass k when (generic_of k).dhash -> hashed (generic_of k); true
            | (TTuple _ | TTupleOf _ | TUnion _ | TOptional _) as t when Types.hashable t -> parts t; true
            | _ -> false in
          if not ok then
            Syntax.Diag.error f.floc "%s is a dict key or set element, hashed by its fields, but its field %s is a %s: not supported yet (int, float, str, bool, Enum and hashable objects are)"
              cls.cname f.fname (ty_name f.fty)) (List.filter hash_field (dc_fields cls));
      Builtins.mark_compared (TClass cls);
      (* a missing key's KeyError shows its repr: generated where it can be *)
      (try Builtins.printable_check ~try_:true ~as_repr:true cls.cloc (TClass cls) with Syntax.Diag.Error _ -> ())
    end
  (* the dataclasses a tuple or a union holds, hashed with it *)
  and parts = function
    | TClass k when Types.hashed_by_fields k -> hashed (generic_of k)
    | TTuple ts | TUnion ts -> List.iter parts ts
    | TTupleOf t | TOptional t | TMaybe t -> parts t
    | _ -> () in
  List.iter (fun (cls : cls) ->
      if cls.hashed && cls.dhash then begin
        enter_mod cls.cmod;
        (* (asked of every class of the library where it is compiled apart: Library_apart.all_traits) *)
        try hashed cls with Syntax.Diag.Error _ when !Stdmods.library_alone -> cls.hashed <- false
      end
      else if cls.hashed && find_method cls "__hash__" <> None && Types.has_gen_eq cls then begin
        enter_mod cls.cmod;
        if not (Builtins.eq_comparable (TClass cls)) then
          Syntax.Diag.error cls.cloc "%s is a dict key or set element, compared by its fields, but a field of it cannot be compared as CPython does yet: write an __eq__ on it" cls.cname;
        Builtins.mark_compared (TClass cls);
        (try Builtins.printable_check ~try_:true ~as_repr:true cls.cloc (TClass cls) with Syntax.Diag.Error _ -> ())
      end) (program_classes p)

(* What generic code does with the classes its type parameters stand for (Type_args): the
   __eq__ and __repr__ dataclasses generate are written where it may run them, and an instance
   printed through a __repr__ that shows values of its type parameters shows printable ones. *)
let check_type_args (p : program) =
  List.iter (fun (((_, n, _) as k), (file, loc)) ->
      let fits = function
        | TClass c | TOptional (TClass c) -> not (is_protocol c || is_typeddict c || c.value || c.chost <> None || c.cbuiltin)
        | TInt | TFloat | TBool | TStr | TBytes | TAny -> true
        | _ -> false in
      match List.find_opt (fun t -> not (fits t)) (Type_args.stands_for k) with
      | Some t ->
        Syntax.Diag.file := file;
        Syntax.Diag.error loc "an attribute of a value of the type parameter %s, which stands for %s here, is not supported yet: give it a bound (a class that has the attribute)" n (ty_name t)
      | None -> ()) !Type_args.boxed;
  List.iter (fun (((_, n, _) as k), (file, loc)) ->
      match List.find_opt Types.takes_none (Type_args.stands_for k) with
      | Some t ->
        Syntax.Diag.file := file;
        Syntax.Diag.error loc "expected %s, got %s | None: %s stands for %s here, whose None is no error, which is not supported yet: write %s | None in the hint" n n n (ty_name t) n
      | None -> ()) !Type_args.unwrapped;
  if !Type_args.compared then
    List.iter (fun (c : cls) ->
        if (not c.cbuiltin) && c.tparams = [] then
          if Builtins.eq_comparable (TClass c) then Builtins.mark_compared (TClass c)
          else if c.dataclass && c.deq then begin
            enter_mod c.cmod;
            Syntax.Diag.warn Syntax.Diag.May_diff c.cloc ~hint:"write an __eq__ on it"
              "%s is held by a generic class or function, where it is compared as the same object: a field of it cannot be compared as CPython does" c.cname
          end) !Type_args.classes;
  (* The instances of generic classes whose __repr__ the text of a [c] may run: its own, the one it inherits
     (`class Ranks(Bag[Rank])`: Bag[Rank]'s), and those of the classes below, one of which the object may be *)
  let texts (c : cls) =
    let rec up (k : cls) =
      k :: (if List.exists (fun (m : meth) -> m.mname = "__repr__") (generic_of k).methods then [] else match k.base with Some b -> up b | None -> []) in
    let rec is_one (d : cls) =
      (generic_of d == generic_of c && List.length d.targs = List.length c.targs && List.for_all2 equal_ty d.targs c.targs)
      || (match d.base with Some b -> is_one b | None -> false) in
    List.filter (fun (k : cls) -> k.targs <> []) (List.concat_map up (c :: List.filter is_one (List.tl (Types.subtree c)))) in
  let seen : cls list ref = ref [] in   (* a class may hold itself: @dataclass class N: c: deque["N"] *)
  let rec shown () =
    match !Type_args.printed with
    | (_, _, c) :: rest when List.exists (fun (k : cls) -> generic_of k == generic_of c && List.length k.targs = List.length c.targs && List.for_all2 equal_ty k.targs c.targs) !seen ->
      Type_args.printed := rest;
      shown ()
    | [] -> ()
    | (m, loc, c) :: rest ->
      Type_args.printed := rest;
      seen := c :: !seen;
      List.iter (fun (k : cls) ->
          if List.memq (generic_of k) !Type_args.showing then begin
            enter_mod m;
            List.iter (Builtins.printable_check loc) k.targs
          end) (texts c);
      shown () in
  shown ();
  ignore p

(* The differences from CPython (SPEC.md 8.1) the compiler can see at a site, as warnings
   (Syntax.Diag.warn; COMPILER.md, Warnings): after the analyses, which say which functions are
   recursive. *)
module W = Syntax.Ast_walk

let cpython_diffs (p : program) =
  let may ?once loc ~hint fmt = Syntax.Diag.warn ?once Syntax.Diag.May_diff loc ~hint fmt in
  let rec holds_float = function
    | TFloat -> true
    | TTuple ts -> List.exists holds_float ts
    | TTupleOf t | TList t | TOptional t | TMaybe t | TDict (_, t) -> holds_float t
    | TUnion ts -> List.exists holds_float ts
    | _ -> false in
  (* a container of floats, itself or a union's member (a float alone compares by value in CPython
     too) *)
  let rec float_container = function
    | (TTuple _ | TTupleOf _ | TList _) as t -> holds_float t
    | TUnion ts -> List.exists (function TDict (_, t) -> holds_float t | t -> float_container t) ts
    | _ -> false in
  (* a tuple holding a float, which CPython compares with an identity test first (4.3 row 8),
     or a NamedTuple (a tuple) or a dataclass ordered as a tuple of its fields with one *)
  let rec tuple_float = function
    | TTuple ts -> List.exists holds_float ts || List.exists tuple_float ts
    | TTupleOf t | TList t -> holds_float t   (* a list ordered item by item *)
    | TClass c when is_namedtuple c -> List.exists (fun (f : field) -> holds_float f.fty || tuple_float f.fty) c.fields
    | TClass c when c.dataclass ->
      List.exists (fun (f : field) -> f.fopts.fcompare && (holds_float f.fty || tuple_float f.fty)) (dc_fields c)
    | _ -> false in
  let row8 loc =
    may loc ~hint:"compare the floats themselves, testing math.isnan() first"
      "comparing tuples of floats takes nans of the same bits as equal, where CPython takes the same nan object only (SPEC.md 4.3 row 8)" in
  let row8a loc =
    may loc ~hint:"compare the floats themselves, testing math.isnan() first"
      "comparing floats takes nans of the same bits as equal, where CPython finds the same nan object only (SPEC.md 4.3 row 8a)" in
  (* a float base [base] (its value when constant) to the power [b]: maybe negative and fractional *)
  let frac_pow base (b : expr) =
    b.ty = TFloat
    && (match (b.e, Builtins.const_float b) with
        | ToFloat _, _ -> false
        | _, Some f -> not (Float.is_integer f)
        | _, None -> true)
    && (match base with Some f -> f < 0.0 | None -> true) in
  let row5 loc =
    if not (Syntax.Complex_forms.in_copy loc) then may loc ~hint:"use math.sqrt() or math.pow(), which raise ValueError as CPython's do, or test the base first"
      "a negative float to a fractional power is a nan, where CPython gives a complex number (SPEC.md 4.3 row 5)" in
  let rec has_str = function
    | TStr -> true
    | TTuple ts -> List.exists has_str ts
    | TTupleOf t | TFrozenSet t -> has_str t
    | _ -> false in
  (* a set of strs printed (alone or in a container): 8.1 item 11, as hash() of a str *)
  let rec str_set = function
    | TSet t | TFrozenSet t -> has_str t || str_set t
    | TList t | TTupleOf t | TOptional t | TMaybe t | TDictView (_, _, t) -> str_set t
    | TDict (k, v) -> str_set k || str_set v
    | TTuple ts | TUnion ts -> List.exists str_set ts
    | _ -> false in
  let set_text (x : expr) (shown : expr list) =
    if List.exists (fun (y : expr) -> str_set y.ty) shown then
      may ~once:"str-set-order" x.loc ~hint:"print sorted(s); one order needs a seed: PYTHONHASHSEED=0 for CPython and SNAKEHEAD_HASH_SEED=0 for the program"
        "a set of strs prints in an order that changes from run to run, as CPython's does" in
  let exprs (x : expr) =
    match x.e with
    | Call (Builtin { bk = Print _ | StrOf | ReprOf; _ }, args, _) -> set_text x args
    | Format ps -> set_text x (List.filter_map (function FLit _ -> None | FValue y | FFixed (y, _) -> Some y) ps)
    | Call (Builtin { bk = Hash t; _ }, _, _) when has_str t ->
      (* 8.1 item 11: once per build *)
      may ~once:"str-hash" x.loc ~hint:"do not keep or print the hash of a str; one value needs a seed: PYTHONHASHSEED=0 for CPython and SNAKEHEAD_HASH_SEED=0 for the program"
        "hash() of a str changes from run to run, as CPython's does"
    | Call (Builtin { bk = Hash TFloat; _ }, [ a ], _) when Builtins.const_float a = None ->
      may x.loc ~hint:"test math.isnan(x) first" "hash() of a nan is made of its bits, where CPython hashes the object (SPEC.md 4.3 row 7)"
    | Call (Builtin { bk = Runtime; info = { bcall = CFunc ("snakehead::math::sin" | "snakehead::math::cos"); _ } }, _, _) ->
      (* math.sin, math.cos: @cpp functions of stdlib/math.py *)
      (* 8.1 item 11: once per module *)
      may ~once:("math-ulp:" ^ !Syntax.Diag.file) x.loc ~hint:"compare the results with math.isclose(), not =="
        "math.sin and math.cos come from the platform's libm, which can be an ulp off CPython's results"
    | Arith (Syntax.Ast.Pow, a, b) when a.ty = TFloat && frac_pow (Builtins.const_float a) b -> row5 x.loc
    | Compare (_, a, _) when float_container a.ty ->
      may x.loc ~hint:"compare the floats themselves, testing math.isnan() first"
        "comparing containers of floats takes nans of the same bits as equal, where CPython takes the same nan object only (SPEC.md 4.3 rows 8, 8a)"
    | Chain (a :: _, _) when (match a.ty with TTuple _ | TTupleOf _ | TList _ -> holds_float a.ty | _ -> false) ->
      may x.loc ~hint:"compare the floats themselves, testing math.isnan() first"
        "comparing containers of floats takes nans of the same bits as equal, where CPython takes the same nan object only (SPEC.md 4.3 rows 8, 8a)"
    | Call (Builtin { bk = Runtime; info = { bcall = (CFunc n | CMethod n); _ } }, args, _)
      when List.mem n [ "snakehead::sorted"; "snakehead::sorted_by"; "sort"; "sort_by"; "snakehead::list_min"; "snakehead::list_max";
                        "snakehead::list_min_or"; "snakehead::list_max_or"; "snakehead::list_min_by"; "snakehead::list_max_by";
                        "snakehead::min_by"; "snakehead::max_by" ]
           && List.exists (fun (a : expr) -> match a.ty with TList t -> tuple_float t | TFunc (_, r) -> tuple_float r | _ -> false) args ->
      (* sort, sorted, min, max of tuples holding floats, or by such keys *)
      row8 x.loc
    | Call (Builtin { bk = Runtime; info = { bcall = (CFunc n | CMethod n); _ } }, ({ ty = TList t; _ } :: _), _)
      when List.mem n [ "index"; "count"; "remove"; "snakehead::py_index"; "snakehead::py_count"; "snakehead::py_remove" ] && holds_float t ->
      row8a x.loc
    | Compare ((Syntax.Ast.Eq | NotEq), a, _) when (match a.ty with TDict (_, v) -> holds_float v | TClass c -> is_namedtuple c && tuple_float a.ty | _ -> false) ->
      row8a x.loc
    | Compare ((Syntax.Ast.Lt | LtE | Gt | GtE), a, _) when (match a.ty with TClass _ -> tuple_float a.ty | _ -> false) -> row8 x.loc
    | Call (Func fn, _, _) when fn.fmod = "traceback" && List.mem fn.name [ "format_exception"; "format_exc"; "format_tb"; "extract_tb"; "print_exception"; "print_exc" ] ->
      (* 8.1 item 4: once per module *)
      may ~once:("traceback-text:" ^ !Syntax.Diag.file) x.loc
        ~hint:"read a frame's name and line (extract_tb, tb_lineno), not the file's path or the whole text"
        "the traceback module's text has no caret lines and names files as the build does, where CPython writes carets and the paths it ran (SPEC.md 8.1 item 4)"
    | Call (Builtin { bk = Contains _; _ }, [ c; _ ], _) when (match c.ty with TList t | TTupleOf t -> holds_float t | TTuple ts -> List.exists holds_float ts | _ -> false) ->
      may x.loc ~hint:"compare the floats themselves, testing math.isnan() first"
        "`in` on floats finds a nan by its bits, where CPython finds the same nan object only (SPEC.md 4.3 row 8a)"
    | Call (Builtin { bk = Runtime; info = { bcall = CFunc "snakehead::py_contains"; _ } }, [ c; _ ], _)
      when (match c.ty with TTuple ts -> List.exists holds_float ts | _ -> false) ->
      (* x in t of a fixed tuple is a runtime call (Check.check_in), where a list's or a
         tuple[T, ...]'s is the Contains built-in *)
      may x.loc ~hint:"compare the floats themselves, testing math.isnan() first"
        "`in` on floats finds a nan by its bits, where CPython finds the same nan object only (SPEC.md 4.3 row 8a)"
    | _ -> () in
  let stmt (st : stmt) =
    (match st.s with
     | AugLocal (v, Syntax.Ast.Pow, b) when v.vty = TFloat && frac_pow None b -> row5 st.sloc
     | AugField (_, _, f, Syntax.Ast.Pow, b) when f.fty = TFloat && frac_pow None b -> row5 st.sloc
     | AugIndex ({ ty = TList TFloat; _ }, _, Syntax.Ast.Pow, b) when frac_pow None b -> row5 st.sloc
     | _ -> ());
    List.iter (iter_expr exprs) (stmt_exprs st) in
  (* `low = 0`, a float by what it is given later, and read only beside a float (`low + x`, `x < low`): CPython has the same
     float there, so what was said of the literal (Types.int_as_float) is taken back *)
  let unseen_ints (b : stmt list) =
    let literal (x : expr) = match x.e with ToFloat { e = Int _ | Neg { e = Int _; _ }; _ } -> true | _ -> false in
    let given = Hashtbl.create 4 in
    List.iter (iter_stmt (fun st -> match st.s with
        | Assign (v, x) when literal x && not v.boxed && v.vglobal = None -> Hashtbl.add given v.vid x.loc
        | _ -> ())) b;
    if Hashtbl.length given > 0 then begin
      let an_int (v : var) = Hashtbl.mem given v.vid in
      (* (a float in CPython too: one that is no such name's) *)
      let rec float (x : expr) = x.ty = TFloat && match x.e with
        | ToFloat _ -> false
        | Local v -> not (an_int v)
        | Neg x -> float x
        | IfExp (_, a, b) -> float a && float b
        | Arith (Syntax.Ast.Div, _, _) -> true
        | Arith (_, a, b) -> float a || float b
        | _ -> true in
      let reads = Hashtbl.create 4 in   (* (how often each is read where the int may show) *)
      let count d (x : expr) = match x.e with
        | Local v when an_int v -> Hashtbl.replace reads v.vid (d + Option.value (Hashtbl.find_opt reads v.vid) ~default:0)
        | _ -> () in
      let look (x : expr) =
        count 1 x;
        match x.e with
        | Arith (op, a, b) -> if op = Syntax.Ast.Div || float b then count (-1) a; if op = Syntax.Ast.Div || float a then count (-1) b
        | Compare (_, a, b) when a.ty = TFloat && b.ty = TFloat -> count (-1) a; count (-1) b
        | Closure f -> List.iter (fun (v : var) -> if an_int v then Hashtbl.replace reads v.vid 1_000_000) f.captures
        | _ -> () in
      List.iter (iter_stmt (fun st ->
          (match st.s with AugLocal (v, _, x) when v.vty = TFloat && not (an_int v) -> count (-1) x | _ -> ());
          List.iter (iter_expr look) (stmt_exprs st))) b;
      let quiet = Hashtbl.fold (fun id loc l -> if Option.value (Hashtbl.find_opt reads id) ~default:0 = 0 then loc :: l else l) given [] in
      if quiet <> [] then
        Syntax.Diag.warnings := List.filter (fun (w : Syntax.Diag.warning) ->
            not (w.what = Types.int_as_float_text && List.mem w.wloc quiet && w.wfile = !Syntax.Diag.file)) !Syntax.Diag.warnings
    end in
  let body (b : stmt list) = unseen_ints b; List.iter (iter_stmt stmt) b in
  (* a method's warning once, under its own name: a generator method's or an Enum's method's
     function (Tree_walk) and the method itself (Tree.walk) are both on a cycle *)
  let recursion_warned = Hashtbl.create 16 in
  let func ~recursive ~loc ~name (fast : H1.Tree.funcdef) ~generator b =
    if recursive && not (Names.is_made name) && not (Hashtbl.mem recursion_warned (!cur_mod, loc)) then begin
      Hashtbl.replace recursion_warned (!cur_mod, loc) ();
      (* 8.1 item 3 *)
      may loc ~hint:"keep the depth well below CPython's limit (1000), or make it a loop"
        "%s is on a cycle of calls (direct, through a function value or a method's dispatch): the depth at which RecursionError is raised differs from CPython's"
        (if name = "lambda" then "this lambda" else Option.value (Syntax.Ctxmgr.source_name name loc.line) ~default:name)
    end;
    (* a @contextmanager function's generator: its __exit__ finishes or closes it (Syntax.Ctxmgr) *)
    if generator && H1.Walk.yield_in_cleanup fast.body && not (Syntax.Ctxmgr.is_generated loc) then
      (* 8.1 item 1 *)
      may loc ~hint:"close it (g.close()) or run it to its end where it is dropped; a for loop left early closes it"
        "generator %s yields inside try/finally or with: dropped unfinished, it is closed later than CPython closes it (when the collector reclaims it, or at the program's end)" name;
    body b in
  let shown (me : meth) = Option.value (Syntax.Ctxmgr.source_name me.mname me.mloc.line) ~default:me.mname in
  (* the standard modules (stdlib/) are not the program's: their differences are SPEC.md 4.3's *)
  List.iter (fun (m : module_) ->
      enter_mod m.mod_name;
      (* the functions that implement a method, by the method's place: Class.method *)
      let method_names = Hashtbl.create 16 in
      List.iter (function
          | IClass c -> List.iter (fun (me : meth) -> Hashtbl.replace method_names me.mloc (c.cname ^ "." ^ shown me)) c.methods
          | IEnum en ->
            List.iter (fun (n, (fn : func)) -> Hashtbl.replace method_names fn.floc_ (en.ename ^ "." ^ n)) en.emethods;
            List.iter (fun (n, fn) -> Option.iter (fun (fn : func) -> Hashtbl.replace method_names fn.floc_ (en.ename ^ "." ^ n)) fn)
              [ ("__str__", en.estr); ("__repr__", en.erepr) ]
          | IFunc _ | IConst _ -> ()) m.items;
      let f (fn : func) =
        let name = Option.value (Hashtbl.find_opt method_names fn.floc_) ~default:fn.name in
        func ~recursive:(Effects.is_script_recursive_func fn) ~loc:fn.floc_ ~name fn.fast ~generator:(fn.generator <> None) fn.body in
      List.iter (function
          | IFunc fn -> f fn
          | IClass c -> List.iter (fun (me : meth) ->
              func ~recursive:(Effects.is_script_recursive_meth me) ~loc:me.mloc ~name:(c.cname ^ "." ^ shown me) me.mast ~generator:false me.mbody) c.methods
          | IConst _ | IEnum _ -> ()) m.items;
      List.iter (fun ((fn : func), _) -> f fn) m.closures;
      List.iter (fun ((fn : func), _) -> f fn) m.method_closures) (List.filter (fun (m : module_) -> not (Stdmods.is_std_module m.mod_name)) p.modules)

(* The program the analyses began on last: of one they reject, all a test has of it. *)
let given : program option ref = ref None

(* [trial]: a program whose set of Anys is still being looked for (Anys.trial): what may add to it *)
(* What an error or a warning of the effects may rest on: a proof that was left out *)
exception Unproven

let analyse_once ~trial ~again ~rewritten (p : program) =
  Runtime_calls.keeping_classes @@ fun () ->
  given := Some p;
  Instances.check p;   (* first: what follows the instances ends *)
  Eq_object.program p;
  Numeric_args.program p;
  if not rewritten then hashed_type_args p;   (* (no rewrite gives generic code another type) *)
  compared_functions p;
  check_hashed p;
  Any_args.program p;
  Ordered_args.program p ~order_check:Check.order_check;
  check_type_args p;
  definite_assignment ~again p;
  if not trial then begin
  Jobs_check.program p;
  Unset.classes p;
  Cdata_views.program p;
  if not again then Relations.forget_starts ();   (* (what the calls of another program say) *)
  Relations.program p ~again ~texts:(Ranges.source_texts p);
  Effects.raises_and_fails ~again p;
  Escape.run p ~is_recursive:(function `F f -> Effects.is_recursive_func f | `M m -> Effects.is_recursive_meth m)
    ~may_raise:(fun e -> Effects.expr_raises e <> []);
  Closure_frames.run p;
  if Hashtbl.length Types.dynamic_mods > 0 || Sys.getenv_opt "SNAKEHEAD_GIVEN" <> None then Given.run p;
  let judged rule =
    let warned = !Syntax.Diag.warnings in
    match rule p with
    | () -> if !Syntax.Diag.warnings != warned && not !Relations.standard then raise Unproven
    | exception Syntax.Diag.Error _ when not !Relations.standard -> raise Unproven in
  judged Effects.claims_and_rules;
  Effects.find_stops (program_funcs p) (program_meths p);
  Thread_vars.program p;
  Thread_vars.find_alone p;
  Thread_types.program p;
  Small.reset ();
  Let_go.program p;
  (* before the lowering reads the C++ names: a generator's fields must differ *)
  List.iter Cpp_shape.unique_generator_locals (program_funcs p);
  Levels.compute p;
  Extras.program p;
  Direct_fns.program p;
  judged Restrictions.program;
  refuse_none_values (List.concat_map (fun (m : module_) -> enter_mod m.mod_name; none_places m) p.modules);
  cpython_diffs p
  end

let forget (p : program) =
  List.iter (fun (f : func) -> f.raises <- []; f.fails <- false; f.unsafe <- None) (program_funcs p);
  List.iter (fun (m : meth) -> m.mraises <- []; m.mfails <- false; m.munsafe <- None) (program_meths p)

(* Without the proofs of the standard library (Relations.standard) a function may raise more, never less. So what the effects
   refuse or warn of then is judged again with all of them, and `check` says what `build` does. *)
let analyse ?(trial = false) ?(again = false) ?(rewritten = false) (p : program) =
  if not again then Hashtbl.reset Effects.leaf_as_written;
  let warnings = !Syntax.Diag.warnings and file = !Syntax.Diag.file in
  try analyse_once ~trial ~again ~rewritten p with Unproven ->
    Relations.standard := true;
    Syntax.Diag.warnings := warnings; Syntax.Diag.file := file;
    forget p;
    analyse_once ~trial ~again ~rewritten p

(* The analyses once more, of a program they ran on whose bodies a rewrite changed (Opt), or read
   back from its JSON (Hirjson): the facts in the HIR again (what each function raises, why it may
   allocate...), and the tables the lowering reads. Effects computes both from what a function
   had, which is nothing after the checker: what it has is forgotten first, or a function that
   changed would keep facts of its old body. No warnings: they were given when the program was
   checked. [rewritten]: it is the program they ran on last. *)
let analyse_again ?(rewritten = false) (p : program) =
  forget p;
  analyse ~again:true ~rewritten p;
  Syntax.Diag.reset_warnings ()
