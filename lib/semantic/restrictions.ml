(* What the subset does not support yet, decided on the checked HIR so that the lowering never
   has to reject a program the checker accepted: the lowering only asserts these (an
   "internal error" if it meets one). Two passes:

   - [check], at the end of each module's check: what needs only the module (constants C++
     cannot make, value classes that contain each other);
   - [program], the last of the passes after the checker (Passes.analyse): what depends on how
     the lowering writes C++, which reads what the analyses found (what may raise or fault, the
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
   generator's state machine [gen] (not a finally clause run without suspending, when a fault
   unwinds a try), inside a guard's lambda [in_lambda] (the body of a try or a with, a loop
   over a generator that closes); [decisions]: where the function's locals are declared. *)
type ctx = { gen : bool; in_lambda : bool; decisions : (int, Cpp_shape.decision) Hashtbl.t }

let is_call (x : expr) = match x.e with Call _ -> true | _ -> false

(* An expression the lowering writes: [top] when its outermost call is a statement of its own
   (the lowering's `lcall ~top:true`), which may re-enter script code, or raise and return
   nothing. *)
let rec expr ~top (x : expr) =
  (match x.e with
   | Call (callee, _, _) when not top ->
     (match callee with
      | Func { extern = Some { reenters = true; _ }; _ } ->
        error x.loc "a host call that can re-enter script code must be a statement of its own"
      | _ -> ());
     if Effects.callee_raises callee <> [] && x.ty = TNone then
       error x.loc "a call that can raise and returns nothing must be a statement"
   | CallValue (c, _, _) when (not top) && Effects.value_raises c.ty <> [] && x.ty = TNone ->
     error x.loc "a call that can raise and returns nothing must be a statement"
   | Chain (xs, _) ->
     (* a < f() < c: the later operands are evaluated only if the comparisons before hold *)
     List.iter (fun (y : expr) -> if Cpp_shape.needs_pre y then error y.loc "a later operand of a comparison chain that needs statements before it (a raising call, a comprehension) is not supported yet: compute it into a variable first") (List.tl xs)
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
  let raising_call (x : expr) = match x.e with Call (c, _, _) -> Effects.callee_raises c <> [] | _ -> false in
  let region = { ctx with in_lambda = false } and guarded = { ctx with in_lambda = true } in
  match s.s with
  | BaseInit (bm, xs, _) when bm.mcls.two_phase -> List.iter v xs
  | Pass | SuperInit | BaseInit _ | Break | Continue -> ()   (* BaseInit: the constructor's, below *)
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
    (* in a finally a fault's cleanup runs (finally_k), it stops there: inside a guard's
       lambda (a try or a with in the finally) it cannot *)
    if (not ctx.gen) && ctx.in_lambda then
      error s.sloc "yield from or await inside a try or a with in a finally clause is not supported yet";
    let x = match Cpp_shape.direct_gen x with Some (_, x') -> x' | None -> x in
    v ~top:(is_call x) x
  | Await (x, _) ->
    if (not ctx.gen) && ctx.in_lambda then
      error s.sloc "await inside a try or a with in a finally clause is not supported yet";
    v x
  | Try (b, hs, o, f) when ctx.gen && List.exists Cpp_shape.has_yield (b :: o :: f :: List.map (fun h -> h.hbody) hs) ->
    (* a region of the generator's: the clauses are code of the enclosing machine *)
    let excepts ctx' = List.iter (fun h -> block ctx' h.hbody) hs; block ctx' o in
    if f = [] then (block region b; excepts ctx)
    else begin
      if hs = [] && o = [] then block region b else stmt region { s with s = Try (b, hs, o, []) };
      (* the finally: run without suspending when a fault unwinds the try, and by the machine *)
      block { region with gen = false } f;
      if Cpp_shape.has_yield f then block ctx f
    end
  | Try (b, hs, o, f) -> block guarded b; List.iter (fun h -> block guarded h.hbody) hs; block guarded o; block guarded f
  | With (m, _, _, _, b) when ctx.gen && Cpp_shape.has_yield b -> v m; block region b
  | With (m, target, _, _, b) ->
    v m;
    (* the guard's lambda takes the value as its parameter *)
    (match target with
     | Some t when Hashtbl.find_opt ctx.decisions t.vid <> Some (Cpp_shape.Param s.id) ->
       error s.sloc "using the with target after the block is not supported yet"
     | _ -> ());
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
  body ~gen:(f.generator <> None) ~params:f.fsig.params f.body;
  if f.generator <> None then
    match Cpp_shape.generator_member_clash f with
    | Some v -> error f.floc_ "a local of generator %s named %s is not supported yet" f.name v.vname
    | None -> ()

(* A closure: its captured values are the parameters of its struct's operator(). A closure in
   a method of a class (other than a value class) is defined after the classes, which a
   template cannot be. *)
let closure ~out_of_line (f : func) =
  let as_params = List.map (fun (v : var) -> { pname = v.vname; pty = v.vty; pdefault = None; pvar = v }) f.captures in
  body ~gen:false ~params:(f.fsig.params @ as_params) f.body;
  if out_of_line && f.fast.type_params <> [] then error f.floc_ "a closure in a generic method is not supported yet"

let method_ (me : meth) =
  defaults me.msig.params;
  body ~gen:false ~params:me.msig.params me.mbody;
  if me.mname = "__exit__" then begin
    (* its C++ exit_ takes the exception alone *)
    let used = Cpp_shape.collect_vars [] me.mbody in
    let is_used (p : param) = List.exists (fun (v : var) -> v.vid = p.pvar.vid) used in
    match me.msig.params with
    | [ et; _; tb ] -> if is_used et || is_used tb then error me.mloc "__exit__ may use only its exception argument yet"
    | _ -> error me.mloc "__exit__ must take (exc_type, exc, tb)"
  end

(* A class's constructor: a base initialiser and member initialisers take no statements before
   their values. *)
let ctor (c : cls) =
  match Cpp_shape.ctor_init c with
  | None -> ()
  | Some init ->
    (match Cpp_shape.base_init init with
     | Some (_, xs) ->
       List.iter (fun (x : expr) ->
           if Cpp_shape.reads_self x || Cpp_shape.has_raising_call x || Cpp_shape.checked_in_place x then
             error x.loc "super().__init__ arguments that use self or can raise are not supported yet";
           outside ~top:false x;
           if Cpp_shape.needs_pre x then error x.loc "this super().__init__ argument is not supported yet") xs
     | None -> ());
    if Cpp_shape.simple_init c init then
      List.iter (fun (s : stmt) ->
          match s.s with
          | SetField ({ e = Self; _ }, _, _, x) ->
            let constant = Cpp_shape.constant_init x in
            outside ~top:(constant && is_call x) x;
            if (if constant then Cpp_shape.value_needs_pre x else Cpp_shape.needs_pre x) then
              error x.loc "this initial value is not supported yet"
          | _ -> ()) init.mbody
    else body ~gen:false ~params:init.msig.params init.mbody

let cls (c : cls) =
  ctor c;
  List.iter (fun f -> match f.fdefault with Some d -> outside ~top:false d | None -> ()) c.fields;
  (* a class made in two phases has its __init__ as the method init_ *)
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
  let name md n =
    let n = Names.cpp n in
    if md <> "" && md <> m.mod_name && Cpp_shape.private_in md n then
      error Syntax.Ast.no_loc
        "module %s uses %s of module %s, which is private there (it starts with _ or is not in __all__) and so not exported from its C++ module"
        m.mod_name n md in
  let cls_ (c : cls) = let g = generic_of c in name g.cmod g.cname in
  let rec ty = function
    | TClass c -> cls_ c; List.iter ty c.targs
    | TEnum en -> name en.emod en.ename
    | TList t | TOptional t | TIter t | TSet t | TCoro t -> ty t
    | TGen (a, b, c) -> ty a; ty b; ty c
    | TDict (a, b) -> ty a; ty b
    | TTuple ts | TUnion ts -> List.iter ty ts
    | TFunc (ps, r) -> List.iter ty ps; ty r
    | TType t -> ty t
    | TLiteral (b, _) -> ty b
    | TInt | TFloat | TBool | TStr | TNone | TExcType | TTraceback | TFixed _ | TVar _ | TAny -> ()
  in
  let func_ (f : func) = if f.extern = None then name f.fmod f.name in
  let expr_ (x : expr) =
    ty x.ty;
    match x.e with
    | Call ((Func f | Generic (f, _)), _, _) | FuncRef f | GenericRef (f, _) -> func_ f
    | Call (Ctor (c, _), _, _) | InstanceOf (_, c) | NarrowedAs (_, c, _) -> cls_ c
    | BoundMethod (_, me) -> cls_ me.mcls
    | Const { kruntime = None; kmod; kname; _ } -> name kmod kname
    | EnumMember (en, _) -> name en.emod en.ename
    | _ -> ()
  in
  let stmt_ (s : stmt) =
    match s.s with
    | Try (_, hs, _, _) -> List.iter (fun h -> cls_ h.htype) hs
    | With (_, _, enter, _, _) -> ty enter.msig.ret
    | BaseInit (bm, _, _) -> cls_ bm.mcls
    | _ -> ()
  in
  let sig_ (s : signature) = List.iter (fun p -> ty p.pty; Option.iter (iter_expr expr_) p.pdefault) s.params; ty s.ret in
  let body_ (b : stmt list) =
    List.iter (iter_stmt stmt_) b;
    List.iter (iter_expr expr_) (block_exprs b);
    List.iter (fun (v : var) -> ty v.vty) (Cpp_shape.collect_vars [] b)
  in
  let fn (f : func) = sig_ f.fsig; body_ f.body; List.iter (fun (v : var) -> ty v.vty) f.captures in
  List.iter (function
      | IFunc f -> fn f
      | IClass c ->
        Option.iter cls_ c.base;
        List.iter (fun f -> ty f.fty; Option.iter (iter_expr expr_) f.fdefault) c.fields;
        List.iter (fun me -> sig_ me.msig; body_ me.mbody) c.methods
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
   main guard, or build(entry=...)), unless snakehead.build names a hand-written main. *)
let entry_point ~has_entry (m : module_) =
  if (not has_entry) && m.main = None then begin
    enter_mod m.mod_name;
    error Syntax.Ast.no_loc
      "no entry point: add `if __name__ == \"__main__\": main()`, or build(entry=...) or build(main=...) in snakehead.build"
  end
