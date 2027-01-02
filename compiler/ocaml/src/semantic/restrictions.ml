(* SPDX-License-Identifier: MIT *)
(* What the subset does not support yet, decided on the checked HIR so that the lowering never
   has to reject a program the checker accepted: the lowering only asserts these (an
   "internal error" if it meets one). Two passes:

   - [check], at the end of each module's check: what needs only the module (constants C++
     cannot make, value classes that contain each other);
   - [program], the last of the passes after the checker (Passes.analyse): what depends on how
     the lowering writes C++, which reads what the analyses found (what may raise or fail, the
     side-effect levels, the overrides, the classes made in two phases). These read the
     decisions the lowering itself takes from Cpp_shape: the order of a module's definitions,
     whether an expression's C++ needs statements before it, where a local is declared, a
     generator's regions.

   [entry_point] is the driver's, before it lowers the first module of a program it builds:
   `snakehead check` accepts a module without one. *)

open Hir

let error = Syntax.Diag.error

(* -- the module ------------------------------------------------------------------- *)

(* A module constant is a C++ constexpr: of a type C++ can make one of. *)
let constants (m : module_) =
  List.iter (function
      | IConst k -> (
        match k.kty with
        | TInt | TFloat | TBool | TEnum _ | TFixed _ -> ()
        | _ -> error k.kvalue.loc "only int, float, bool, Enum and fixed-width constants are supported yet")
      | _ -> ()) m.items

(* A value class (a C++ struct) holds its value fields' structs: two cannot hold each other.
   The order the lowering gives classes (Cpp_shape.order_classes). *)
let value_classes (m : module_) =
  match Cpp_shape.order_classes (List.filter_map (function IClass c -> Some c | _ -> None) m.items) with
  | Ok _ -> ()
  | Error c -> error c.cloc "value classes that contain each other are not supported"

let check (m : module_) =
  value_classes m;
  constants m

(* -- statements and expressions as the lowering writes them ------------------------ *)

(* Where a statement is lowered (the lowering's function and statement contexts): in a
   generator's state machine [gen] (not a finally clause run without suspending, when a jump
   unwinds a try), inside a guard's lambda [in_lambda] (the body of a try or a with, a loop
   over a generator that closes); [decisions]: where the function's locals are declared. *)
type ctx = { gen : bool; in_lambda : bool; decisions : (int, Cpp_shape.decision) Hashtbl.t }

let is_call (x : expr) = match x.e with Call _ -> true | _ -> false

(* The parameters of the __exit__ whose body is read, if one is, those it assigns left out (a
   place of vid -1). *)
let exit_params : var list ref = ref []

(* super().__exit__(...): the base's C++ exit_ takes the class, the exception and the traceback
   themselves, also where the base hints them `object`. *)
let super_exit (m : meth) args =
  if List.length args = List.length m.msig.params then
    List.iteri (fun i ((p : param), (x : expr)) ->
        if p.pty = TAny then
          match Cpp_shape.exit_argument i x with
          | Some (Pointer _) -> ()
          | Some (Given v) when (match List.nth_opt !exit_params i with Some g -> g.vid = v.vid | None -> false) -> ()
          | _ ->
            error x.loc
              "super().__exit__() giving an object to %s, hinted object, is not supported yet: give None, %s, or that parameter of the __exit__ the call is in, not assigned"
              p.pname (List.nth [ "an exception's class"; "an exception"; "a traceback" ] i)) (List.combine m.msig.params args)

(* An expression the lowering writes: [top] when its outermost call is a statement of its own
   (the lowering's `lcall ~top:true`), which may re-enter script code, or raise and return
   nothing. *)
let rec expr ~top (x : expr) =
  (match x.e with
   | Call (Super m, _ :: args, _) when m.mname = "__exit__" && not (Cpp_shape.exit_takes_anys m) -> super_exit m args
   | _ -> ());
  (match x.e with
   | Call (callee, _, _) when not top ->
     (match callee with
      | Func { extern = Some { reenters = true; _ }; _ } ->
        error x.loc "a host call that can re-enter script code must be a statement of its own"
      | _ -> ());
     if x.ty = TNone && Effects.call_raises x <> [] then
       error x.loc "a call that can raise and returns nothing must be a statement"
   | CallValue (c, _, _) when (not top) && Effects.value_raises c.ty <> [] && x.ty = TNone ->
     error x.loc "a call that can raise and returns nothing must be a statement"
   | _ -> ());
  List.iter (expr ~top:false) (children x)

(* An expression a statement holds, and the statements of the comprehensions in it (lowered
   where it is, in the same context). *)
and value ctx ~top (x : expr) =
  expr ~top x;
  List.iter (block ctx) (comp_blocks x)

and block ctx (b : stmt list) = List.iter (stmt ctx) b

and stmt ctx (s : stmt) =
  let v ?(top = false) x = value ctx ~top x in
  let raising_call (x : expr) = Effects.call_raises x <> [] in
  let region = { ctx with in_lambda = false } and guarded = { ctx with in_lambda = true } in
  match s.s with
  | BaseInit (_, xs, _) -> List.iter v xs   (* a call of the base's init_ *)
  | Pass | SuperInit | Break | Continue -> ()
  | Assign (var, x) -> v ~top:((not var.boxed) && is_call x) x
  | SetField (o, _, _, x) -> v x; v o
  | SetIndex (l, i, x) -> v x; v l; v i
  | AugLocal (_, _, x) -> v ~top:(raising_call x) x
  | AugField (o, _, _, _, x) -> v o; v ~top:(raising_call x) x
  | AugIndex (l, i, _, x) -> v l; v i; v ~top:(raising_call x) x
  | Unpack (_, x) -> v ~top:(is_call x) x
  | ExprStmt x ->
    v ~top:(match x.e with Call _ -> true | CallValue (c, _, _) -> Effects.value_raises c.ty <> [] | _ -> false) x
  | If (c, a, b) -> v c; block ctx a; block ctx b
  | While (c, b) -> v c; block ctx b
  | ForRange (_, a, b, _, body) -> v a; v b; block ctx body
  | ForList (_, l, b) -> v l; block ctx b
  | ForIter (_, g, b) -> (
    match Cpp_shape.direct_gen g with
    | None ->
      (* a generator value: a region in a generator, closed by a guard unless it is held *)
      v g;
      let held = match g.e with Local _ | Field _ | Self -> true | _ -> false in
      block (if ctx.gen && Cpp_shape.has_yield b then region else if held then ctx else guarded) b
    | Some (fn, g') ->
      v ~top:true g';
      block (if ctx.gen && Cpp_shape.has_yield b && Cpp_shape.gen_closes fn then region
             else if Cpp_shape.gen_closes fn then guarded else ctx) b)
  | Return None -> ()
  | Return (Some x) -> v ~top:((not ctx.gen) && (not ctx.in_lambda) && is_call x) x
  | Raise (x, _) -> Option.iter v x
  | Yield (x, _) -> if x.ty <> TNone then v x
  | YieldFrom (x, _) | Await (({ ty = TCoro _; _ } as x), _) ->
    let x = match Cpp_shape.direct_gen x with Some (_, x') -> x' | None -> x in
    v ~top:(is_call x) x
  | Await (x, _) ->
    v x
  | Try (b, hs, o, f) when ctx.gen && List.exists Cpp_shape.has_yield (b :: o :: f :: List.map (fun h -> h.hbody) hs) ->
    (* a region of the generator's: the clauses are code of the enclosing machine *)
    let excepts ctx' = List.iter (fun h -> block ctx' h.hbody) hs; block ctx' o in
    if f = [] then (block region b; excepts ctx)
    else begin
      if hs = [] && o = [] then block region b else stmt region { s with s = Try (b, hs, o, []) };
      block ctx f
    end
  | Try (b, hs, o, f) -> block guarded b; List.iter (fun h -> block guarded h.hbody) hs; block guarded o; block guarded f
  | With (m, _, _, _, b) when ctx.gen && Cpp_shape.has_yield b -> v m; block region b
  | With (m, _, _, _, b) ->
    (* the guard's lambda takes the value as its parameter (stored into the local where it is
       used after the block, Lstmt.lguard) *)
    v m;
    block guarded b

(* A function's body, as the lowering writes it: in a generator's state machine or not. *)
let body ~gen ~(params : param list) (b : stmt list) =
  let place = Cpp_shape.place ~raw:false b ~params:(Cpp_shape.place_params ~params b) in
  block { gen; in_lambda = false; decisions = place.decisions } b

(* An expression outside a function body (a constant, a default, a member initialiser). *)
let outside ~top (x : expr) = value { gen = false; in_lambda = false; decisions = Hashtbl.create 1 } ~top x

let defaults (ps : param list) = List.iter (fun p -> Option.iter (outside ~top:false) p.pdefault) ps

(* -- definitions ------------------------------------------------------------------ *)

let func (f : func) =
  defaults f.fsig.params;
  body ~gen:(f.generator <> None) ~params:f.fsig.params f.body

(* A closure: its captured values are the parameters of its struct's operator(). A closure in
   a method of a class (other than a value class) is defined after the classes, which a
   template cannot be. *)
let closure ~out_of_line (f : func) =
  let as_params = List.map (fun (v : var) -> { pname = v.vname; pty = v.vty; pdefault = None; pvar = v; pkind = Positional }) f.captures in
  body ~gen:false ~params:(f.fsig.params @ as_params) f.body

let method_ (me : meth) =
  defaults me.msig.params;
  (* (a parameter it assigns: none of them, its place kept) *)
  let assigned (v : var) =
    let found = ref false in
    let is (x : var) = if x.vid = v.vid then found := true in
    List.iter (iter_stmt (fun s -> match s.s with
        | Assign (x, _) | AugLocal (x, _, _) | ForRange (x, _, _, _, _) | ForList (x, _, _) | ForIter (x, _, _) -> is x
        | Unpack (xs, _) -> List.iter is xs
        | Yield (_, x) | YieldFrom (_, x) | Await (_, x) | With (_, x, _, _, _) -> Option.iter is x
        | Try (_, hs, _, _) -> List.iter (fun h -> Option.iter is h.hvar) hs
        | _ -> ())) me.mbody;
    !found in
  let typed_exit = me.mname = "__exit__" && not (Types.is_dyn_exit me) in
  if typed_exit then
    exit_params := List.map (fun (p : param) -> if assigned p.pvar then { p.pvar with vid = -1 } else p.pvar) me.msig.params;
  Fun.protect ~finally:(fun () -> exit_params := []) (fun () -> body ~gen:false ~params:me.msig.params me.mbody);
  if typed_exit then begin
    match me.msig.params with
    | [ _; _; _ ] -> ()
    | _ -> error me.mloc "__exit__ must take (exc_type, exc, tb)"
  end;
  (* its truth says whether it swallowed the exception: the with tests it *)
  if me.mname = "__exit__" then
    (match me.msig.ret with
     | t when exit_truth_known t -> ()
     | t -> error me.mloc "__exit__ returning a %s is not supported yet: write -> bool (or -> None when it swallows nothing)" (ty_name t))

let cls (c : cls) =
  (* a printed dataclass or NamedTuple with an Any field: the repr_ the compiler generates has
     no text for an Any (the runtime has no dynamic one), so reject it where it is printed, not
     let the generated C++ fail *)
  if c.printed && c.dataclass && c.drepr && find_method c "__repr__" = None && not (is_typeddict c) then
    List.iter (fun f -> match f.fty with
        | TAny -> error f.floc "%s, printed, has a field of Any: narrow the field before printing the class (its generated __repr__ has no text for an Any)" c.cname
        | TFunc _ -> ()
        | t when Types.mentions_any t ->
          (* an Any inside (list[Any], dict[str, Any]): the same, its repr has none either *)
          error f.floc "%s, printed, has a field of Any (a %s): narrow the field before printing the class (its generated __repr__ has no text for an Any)" c.cname (ty_name t)
        | _ -> ()) c.dfields;
  (* (a TypedDict's too; dynamic code has one) *)
  if c.printed && is_typeddict c && Hashtbl.length Types.dynamic_mods = 0 then
    List.iter (fun f -> if f.fty = TAny then error f.floc "%s, printed, has a field of Any: narrow the field before printing the dict (its repr has no text for an Any)" c.cname) c.fields;
  List.iter (fun f -> match f.fdefault with Some d -> outside ~top:false d | None -> ()) c.fields;
  (* a class made in two phases has its __init__ as the method init_ (every class with one but a
     value struct, which has none of its own) *)
  List.iter method_ (List.filter (fun me -> me.mname <> "__init__" || c.two_phase) c.methods)

let const (k : const) =
  outside ~top:false k.kvalue;
  if Cpp_shape.needs_pre k.kvalue then error k.kvalue.loc "this constant is not supported yet: it needs a check when it is made"

(* -- other modules' private names ------------------------------------------------- *)

(* Another module's private definition (_x, or not in __all__) is not exported from its C++
   module, so this module's C++ cannot name it: as the type of a value it has (any
   expression's, local's, parameter's or field's), a function it calls or takes as a value, a
   class it makes, derives from or catches, a method it takes as a value, a constant or an
   Enum member it reads. *)
let private_names (m : module_) =
  (* the statement or definition looked at (an expression in it may be another module's: a
     parameter's default value) *)
  let at = ref Syntax.Ast.no_loc in
  let shown md = match Hashtbl.find_opt mod_pynames md with
    | Some n -> n
    | None -> if md = m.mod_name then Filename.remove_extension (Filename.basename m.file) else md in
  (* (each expression has a type, and that of a large program may be a union of a hundred classes: a name found not private is
     not looked up again) *)
  let exported = Hashtbl.create 64 in
  let name md n =
    if md <> "" && md <> m.mod_name then begin
      let of_module = match Hashtbl.find_opt exported md with
        | Some t -> t
        | None -> let t = Hashtbl.create 64 in Hashtbl.replace exported md t; t in
      if not (Hashtbl.mem of_module n) then
        if Cpp_shape.private_in md (Names.cpp n) then begin
          if List.exists (fun t -> Hashtbl.mem t md) [ Types.dynamic_mods; Types.mixed_mods; Types.marked_mods ] && not (Hashtbl.mem Context.wanted_names (md, n)) then begin
            (* (dynamic code's own: exported in the next load, for which this one goes on, to find all of them) *)
            Hashtbl.replace Context.wanted_names (md, n) ();
            Anys.imports_asked := true
          end
          else if not (Hashtbl.mem Context.wanted_names (md, n)) then error !at
            "module %s uses %s of module %s, which is private there (it starts with _ or is not in __all__) and so not exported from its C++ module"
            (shown m.mod_name) n (shown md)
        end
        else Hashtbl.replace of_module n ()
    end in
  let cls_ (c : cls) = let g = generic_of c in name g.cmod g.cname in
  let rec ty = function
    | TClass c -> cls_ c; List.iter ty c.targs
    | TEnum en -> name en.emod en.ename
    | TList t | TTupleOf t | TOptional t | TIter t | TSet t | TFrozenSet t | TCoro t | TJob t | TMaybe t -> ty t
    | TGen (a, b, c) -> ty a; ty b; ty c
    | TDict (a, b) | TDictView (_, a, b) -> ty a; ty b
    | TTuple ts | TUnion ts -> List.iter ty ts
    | TFunc (ps, r) -> List.iter ty ps; ty r
    | TType t -> ty t
    | TLiteral (b, _) -> ty b
    | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TExcType | TTraceback | TExecutor | TFixed _ | TVar _ | TAny -> ()
  in
  let func_ (f : func) = if f.extern = None then name f.fmod f.name in
  let expr_ (x : expr) =
    ty x.ty;
    match x.e with
    | Call ((Func f | Generic (f, _)), _, _) | FuncRef f | GenericRef (f, _) -> func_ f
    | Call (Ctor (c, _), _, _) | InstanceOf (_, c) | NarrowedAs (_, c, _, _) -> cls_ c
    | BoundMethod (_, me) -> cls_ me.mcls
    | Const k when Cpp_shape.constant_by_value k -> ()
    | Const { kruntime = None; kmod; kname; _ } -> name kmod kname
    | EnumMember (en, _) -> name en.emod en.ename
    | Local { vglobal = Some md; vname; _ } -> name md vname
    | _ -> ()
  in
  let stmt_ (s : stmt) =
    at := s.sloc;
    match s.s with
    | Try (_, hs, _, _) -> List.iter (fun h -> List.iter cls_ h.hclasses) hs
    | With (_, _, enter, _, _) -> ty enter.msig.ret
    | BaseInit (bm, _, _) -> cls_ bm.mcls
    | _ -> ()
  in
  let sig_ loc (s : signature) =
    at := loc;
    List.iter (fun p -> ty p.pty; Option.iter (iter_expr expr_) p.pdefault) s.params; ty s.ret in
  let body_ (b : stmt list) =
    List.iter (iter_stmt (fun s -> stmt_ s; List.iter (iter_expr expr_) (stmt_exprs s))) b;
    List.iter (fun (v : var) -> ty v.vty) (Cpp_shape.collect_vars [] b)
  in
  let fn (f : func) = sig_ f.floc_ f.fsig; body_ f.body; List.iter (fun (v : var) -> ty v.vty) f.captures in
  List.iter (function
      | IFunc f -> fn f
      | IClass c ->
        at := c.cloc;
        (* (its run-time type information names every class above it: Decls_classes.lower_class) *)
        if c.value then Option.iter cls_ c.base else List.iter cls_ (strict_ancestors c);
        List.iter (fun f -> ty f.fty; Option.iter (iter_expr expr_) f.fdefault) c.fields;
        List.iter (fun me -> sig_ me.mloc me.msig; body_ me.mbody) c.methods
      | IConst k -> iter_expr expr_ k.kvalue
      | IEnum _ -> ()) m.items;
  List.iter (fun (f, _) -> fn f) m.closures;
  List.iter (fun (f, _) -> fn f) m.method_closures

(* -- the program ------------------------------------------------------------------ *)

let module_ (m : module_) =
  enter_mod m.mod_name;
  (* the order of its definitions in C++, and their C++ names *)
  (match Cpp_shape.order_generators (List.filter_map (function IFunc f when f.generator <> None -> Some f | _ -> None) m.items) with
   | Error f -> error f.floc_ "generators that make each other (%s and another) are not supported yet" f.name
   | Ok _ -> ());
  (match Cpp_shape.order_items m.items with
   | Ok ordered -> (
     match Cpp_shape.cpp_name_clash ordered with
     | Some (n, loc) -> error loc "two definitions have the C++ name %s: rename one" n
     | None -> ())
   | Error _ -> ());
  private_names m;
  List.iter (function
      | IConst k -> const k
      | IClass c ->
        List.iter (fun ((f : func), (o : cls)) -> if o == c then closure ~out_of_line:(not c.value) f) m.method_closures;
        cls c
      | IFunc f ->
        List.iter (fun ((c : func), (o : func)) -> if o == f then closure ~out_of_line:false c) m.closures;
        func f
      | IEnum _ -> ()) m.items

let program (p : program) = List.iter module_ p.modules

(* The first module of a program built with a generated main: it needs an entry point (its
   main guard, or entry in [host]), unless snakehead.toml names a hand-written main. *)
let entry_point ~has_entry (m : module_) =
  let start = List.exists (function IFunc f -> f.name = Names.hidden "start" | _ -> false) m.items in
  if (not has_entry) && m.main = None && not start then begin
    enter_mod m.mod_name;
    error Syntax.Ast.no_loc
      "no entry point: add `if __name__ == \"__main__\": main()`, or entry or main in [host] of snakehead.toml"
  end
