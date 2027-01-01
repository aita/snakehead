(* SPDX-License-Identifier: MIT *)
(* Escape analysis: an object that never outlives the
   function creating it lives in that function's frame (snakehead::stack<T>) instead of on the
   script heap. It is then not an allocation, so @noalloc code may create it.

   The values followed are locals, self and allocation sites (a class's constructor call).
   Assignments make a value flow into a local; an escaping use (returned, yielded, raised,
   stored in a field or a container, passed to a parameter that escapes or to code the
   analysis cannot see, captured by a closure) makes a value escape, and with it every value
   flowing into that local. Each function's and method's parameters (self too) are summarised
   as escaping or borrowed, a fixed point over the call graph that starts from "borrowed".

   A site goes in the frame when its class can live there, it is not in a generator, it does
   not escape, its __init__ borrows self, it fits the frame budget, and, in a loop, the next
   iteration may reuse its storage: only the local it is directly assigned to holds it, and
   nothing reads that local's object once the next one is being made in its place. That is, the
   constructor's arguments do not name the local (`a = C(a.n + 1)`: the storage is cleared
   before they are read; `a = C(a)`: the old object is lent to an __init__ writing the new one
   over it), and an exception making it may raise is not caught in the function (CPython then
   leaves the old object in the local). *)

open Hir

(* Set for a build whose functions take function values by their type (Lowering.By_type): what a closure captures, and the object of a
   bound method, escape where the function value does, or inside the closure's body, and not by being captured. Otherwise they escape. *)
let through_closures = ref false

type value = V of int | S | A of int  (** a local, self, an allocation site (by its id) *)


(* -- results ---------------------------------------------------------------------- *)

(* Lifetime of the tables below: one program, from Escape.run (Passes.analyse) on; the @noalloc
   check and the lowering read them. The sites, by their id (Hir.Ctor). *)

let frame_sites : (int, unit) Hashtbl.t = Hashtbl.create 16
let heap_reasons : (int, string) Hashtbl.t = Hashtbl.create 16
let reports : (string * loc * string * string) list ref = ref []

let is_frame (site : int) =
  let r = Hashtbl.mem frame_sites site in
  (* B6: a whole-program fact the lowering reads (Lexpr's `new`: a heap object's frame) *)
  Facts.note "escape-frame" (string_of_int site) (fun () -> if r then "1" else "0"); r

(* Why a site's object is on the heap (for the @noalloc message), if it is. *)
let heap_reason (site : int) = Hashtbl.find_opt heap_reasons site

(* -- parameter summaries ---------------------------------------------------------- *)

(* Each function's and method's summary by Hir.func_key or Hir.meth_key (which a module's
   interface summary, the driver's Summary, prints), and the same by Callgraph.key, which the
   analysis reads. *)
let summaries : (string, bool array) Hashtbl.t = Hashtbl.create 32
let by_key : (Callgraph.key, bool array) Hashtbl.t = Hashtbl.create 32

let get n i = match Hashtbl.find_opt by_key (Callgraph.key_of n) with Some a when i < Array.length a -> a.(i) | _ -> false

(* What a virtual call of a method keeps, by the method or an override, is asked at each call of it, and a program may have hundreds of both: the
   answers are kept, for as long as no summary of a method below has changed ([stamp]; [above]: the methods that one is below). [plain]: none of
   them is a default text, which runs other methods too. Lifetime: one [run] and what reads it *)
type below = { of_ : meth; those : meth list; plain : bool; mutable stamp : int; mutable above : below list; answers : (int, int * bool) Hashtbl.t }
let belows : (Callgraph.key, below) Hashtbl.t = Hashtbl.create 32

let rec below_of (m : meth) =
  let k = Callgraph.key_of (Callgraph.V m) in
  match Hashtbl.find_opt belows k with
  | Some b -> b
  | None ->
    let those = List.map below_of m.moverrides in
    let b = { of_ = m; those = m.moverrides; plain = not (is_default_text m) && List.for_all2 (fun b o -> b.plain && b.of_ == o) those m.moverrides;
              stamp = 0; above = []; answers = Hashtbl.create 4 } in
    List.iter (fun o -> o.above <- b :: o.above) those;
    Hashtbl.replace belows k b; b

(* A method's summary is another *)
let changed_below n = match n with
  | Callgraph.M m ->
    let rec up b = b.stamp <- b.stamp + 1; List.iter up b.above in
    Option.iter up (Hashtbl.find_opt belows (Callgraph.key_of (Callgraph.V m)))
  | F _ | V _ | S _ -> ()

(* Whether argument i of a call escapes (a method's receiver is argument 0). *)
let rec arg_escapes callee i =
  match callee with
  | Func f | Generic (f, _) -> f.extern <> None || f.generator <> None || get (Callgraph.F f) i
  | Super m -> m.mcls.chost <> None || get (Callgraph.M m) i
  | Method m when is_default_text m ->
    (* a default __str__ or __format__ has no body: it runs another *)
    List.exists (function Callgraph.V m' | M m' -> arg_escapes (Method m') i | F _ | S _ -> false) (Runtime_calls.default_runs m)
    || List.exists (fun o -> arg_escapes (Method o) i) m.moverrides
  | Method m | GenericMethod (m, _) ->
    let asked () = m.mcls.chost <> None || get (Callgraph.M m) i || List.exists (fun o -> arg_escapes (Method o) i) m.moverrides in
    if m.moverrides = [] then asked ()
    else begin
      let b = below_of m in
      if b.of_ != m || b.those != m.moverrides || not b.plain then asked ()
      else match Hashtbl.find_opt b.answers i with
        | Some (stamp, r) when stamp = b.stamp -> r
        | _ -> let r = asked () in Hashtbl.replace b.answers i (b.stamp, r); r
    end
  | Ctor (c, _) when subclass c Exceptions.base_exc -> true   (* kept in its args too (SPEC.md 4.2) *)
  | Ctor (c, _) -> (
    match init_source c with
    | `Own m when m.mcls.chost = None -> get (Callgraph.M m) (i + 1)
    | _ -> true   (* a host class's, or a dataclass's constructor, which stores its arguments in fields *))
  | Builtin _ -> true

let self_escapes (m : meth) = m.mcls.chost <> None || get (Callgraph.M m) 0

(* The methods [names] the runtime calls on the objects [x] may hold, itself or inside: of the
   class, or where it has none of those below it (a method's overrides are what arg_escapes looks
   at). An Any may hold an object of any class of the program. *)
let methods_made names (x : expr) =
  let classes = if Types.mentions_any x.ty then List.filter (fun (c : cls) -> not c.cbuiltin) !all_classes else Runtime_calls.classes_in x.ty in
  List.concat_map (fun c ->
      List.concat_map (fun n -> List.filter_map (function Callgraph.V m | M m -> Some m | F _ | S _ -> None) (Runtime_calls.runtime_dunder c n)) names)
    classes

(* ... kept by the type while [run] asks them of every expression again and again: no class changes then *)
let made : (string * int, ty * meth list) Hashtbl.t option ref = ref None
let methods_of names (x : expr) = match !made with
  | None -> methods_made names x
  | Some table ->
    let key = (List.hd names, Types.shape 3 x.ty) in
    match List.find_opt (fun (t, _) -> t == x.ty || equal_ty t x.ty) (Hashtbl.find_all table key) with
    | Some (_, l) -> l
    | None -> let l = methods_made names x in Hashtbl.add table key (x.ty, l); l

(* An object printed through a user __str__ / __repr__ that keeps self. *)
let text_methods = methods_of [ "__str__"; "__repr__"; "__format__" ]
let printing_escapes (x : expr) = List.exists (fun m -> arg_escapes (Method m) 0) (text_methods x)

(* x == y and x != y run the program's __eq__ (or __ne__) of either operand, with the other as its
   argument. *)
let compare_methods = methods_of [ "__eq__"; "__ne__" ]
let comparing_escapes (x : expr) (y : expr) =
  List.exists (fun m -> arg_escapes (Method m) 0) (compare_methods x) || List.exists (fun m -> arg_escapes (Method m) 1) (compare_methods y)

(* x < y of a type parameter runs an order's method of the class it stands for, on either side *)
let order_methods (x : expr) = match x.ty with
  | TVar _ -> List.concat_map (fun (c : cls) -> List.filter_map (find_method c) Types.order_methods) (Types.ordered_classes ())
  | _ -> []
let ordering_escapes (x : expr) = List.exists (fun m -> arg_escapes (Method m) 0 || arg_escapes (Method m) 1) (order_methods x)

(* x in c hashes x and compares it with the elements, either on the left *)
let hash_methods = methods_of [ "__hash__" ]
let searching_escapes (x : expr) (others : expr list) =
  List.exists (fun m -> arg_escapes (Method m) 0) (hash_methods x) || List.exists (comparing_escapes x) others

let is_dict (x : expr) = match x.ty with TDict _ -> true | _ -> false

(* -- one body --------------------------------------------------------------------- *)

type site = {
  sid : int;
  sloc : loc;
  scls : cls;
  in_loop : bool;
  binder : int option;
  made : expr;  (** the constructor's call *)
  guarded : bool;  (** in a try or a with of the function, which may go on after an exception *)
}

type body_result = {
  esc : (value, string) Hashtbl.t;
  edges : (value * value) list;   (* (from, to): from flows into the local to *)
  sites : site list;
}

(* Whether a value of type [t] may be an object of a class. *)
let rec may_be_object = function
  | TClass _ | TOptional _ | TAny | TVar _ -> true
  | TUnion ts -> List.exists may_be_object ts
  | TMaybe t -> may_be_object t
  | _ -> false

(* The operands whose value [e] may give back as it is. *)
let gives_back (e : expr) : expr list =
  match e.e with
  | IfExp (_, a, b) -> [ a; b ]
  | Or xs | And xs -> xs
  | Widen x | ToUnion (_, x) | WidenUnion x | UnionCast x | UnionGet (x, _) | NotNone (x, _) | NarrowedAs (x, _, _, _) -> [ x ]
  (* an object boxed as Any, or read back from one, is the same object *)
  | Call (Builtin { bk = AnyBox | AnyGet _ | Narrow _; _ }, [ x ], _) -> [ x ]
  (* any other built-in that only reads its arguments, and gives an object: it may be one of them (an Any
     of dynamic code read as a class, DynTo) *)
  | Call (Builtin { info = { args_escape = ArgsPrinted; _ }; _ }, xs, _) when may_be_object e.ty ->
    List.filter (fun (x : expr) -> may_be_object x.ty) xs
  | Call ((Func _ | Generic _ | Method _ | GenericMethod _ | Super _ | Ctor _ | Builtin _), _, _) -> []   (* what a callee gives back it keeps (kept_operands) *)
  (* every other named, as in kept_operands *)
  | Int _ | Float _ | Bool _ | Str _ | Bytes _ | BigInt _ | None_ | Const _ | EnumMember _ | Local _ | Self
  | TypeOf _ | TypeRef _ | FuncRef _ | GenericRef _ | Closure _ | BoundMethod _ | CallValue _ | Operator _
  | Field _ | HasField _ | Index _ | Compare _ | Chain _ | Arith _ | Neg _ | Not _ | Truth _ | IsNone _ | IsInstance _ | InstanceOf _ | ToFloat _
  | ListLit _ | TupleLit _ | Pack _ | Format _ | Comp _ -> []

let rec flows (e : expr) : value list =
  match e.e with
  | Local v -> [ V v.vid ]
  | Self -> [ S ]
  | Call (Ctor (c, site), _, _) when not c.value -> [ A site ]
  | Comp (_, v) -> [ V v.vid ]   (* the hidden local its statements build *)
  | Closure f when !through_closures -> (if f.captures_self <> None then [ S ] else []) @ List.map (fun (v : var) -> V v.vid) f.captures
  | BoundMethod (x, _) when !through_closures -> flows x
  | _ -> List.concat_map flows (gives_back e)

let at what (l : loc) = Printf.sprintf "%s at line %d" what l.line

(* The operands an expression keeps, each with why, first the first to say so: the one list of them,
   for [analyse] and for the proofs' check (Formal.Bridge). Any other operand is only read, or given
   back (gives_back). What a closure captures is no operand (analyse). *)
let kept_operands (e : expr) : (expr * string) list =
  let all why xs = List.map (fun x -> (x, at why e.loc)) xs in
  let those keeps why xs = all why (List.filter keeps xs) in
  (* a function value given to a built-in, whose facts speak of the other arguments *)
  let functions xs = if not !through_closures then [] else
      List.filter (fun (x : expr) -> match x.ty with TFunc _ | TOptional (TFunc _) -> true | _ -> false) xs |> all "passed to a built-in" in
  let compared a b =
    let why = "compared by an __eq__ or __ne__ that keeps it" in
    (if comparing_escapes a b then all why [ a ] else []) @ if comparing_escapes b a then all why [ b ] else [] in
  let passed callee name xs = match List.filteri (fun i _ -> arg_escapes callee i) xs with
    | [] -> []
    | kept -> all (Printf.sprintf "passed to %s, which keeps it" name) kept in
  match e.e with
  | Call (callee, args, _) -> (
    match callee with
    | Builtin { bk = AnyBox | AnyIs _ | AnyGet _ | Narrow _; _ } -> []   (* the object flows on with the box (gives_back) *)
    | Builtin { bk = Contains _; _ } -> those (fun x -> searching_escapes x args) "looked up by a __hash__ or an __eq__ that keeps it" args
    | Builtin { info = { args_escape = ArgsPrinted; _ }; _ } -> those printing_escapes "printed by a __str__ that keeps it" args @ functions args
    | Builtin { info = { args_escape = ArgsStored what; _ }; _ } ->
      (* the first argument is what they are stored in; a call that makes a built-in exception
         has no such one: ValueError(x) keeps x too *)
      let makes = match e.ty with TClass c -> subclass c Exceptions.base_exc | _ -> false in
      all what (List.filteri (fun i _ -> i > 0 || makes) args) @ functions args
    | Builtin { bk = Reflect _; _ } -> all "passed to a reflective call" args
    | Builtin { info = { args_escape = ArgsPassed; _ }; _ } -> all "passed to a built-in" args
    | Func { extern = Some _; name; _ } -> all (Printf.sprintf "passed to the host function %s" name) args
    | _ ->
      let name = match callee with
        | Func f | Generic (f, _) -> f.name | Method m | GenericMethod (m, _) | Super m -> m.mcls.cname ^ "." ^ m.mname | Ctor (c, _) -> c.cname ^ "()"
        | Builtin _ -> "" in
      passed callee name args)
  | ListLit xs | TupleLit xs -> all "stored in a literal" xs
  | Pack items -> all "passed as *args" (List.map fst items)
  | CallValue (_, xs, _) -> all "passed to a function value" xs
  | BoundMethod (x, m) when not !through_closures || self_escapes m || List.exists self_escapes m.moverrides -> all "kept by a bound method" [ x ]
  | Format ps -> those printing_escapes "printed by a __str__ that keeps it" (List.filter_map (function FValue x | FFixed (x, _) -> Some x | FLit _ -> None) ps)
  | Index (d, k) when is_dict d -> all "kept by the KeyError of a missing key" [ k ]
  | Compare ((Syntax.Ast.Eq | NotEq), a, b) -> compared a b
  | Compare (_, a, b) when ordering_escapes a -> all "compared by an order's method that keeps it" [ a; b ]
  | Chain (x :: xs, _) -> List.rev (fst (List.fold_left (fun (l, a) b -> (List.rev_append (compared a b) l, b)) ([], x) xs))
  (* a value struct's operator: the other operand may be an object *)
  | Operator (_, _, m, a, b) -> passed (Method m) (m.mcls.cname ^ "." ^ m.mname) [ a; b ]
  (* every other named: a new one is decided about here *)
  | Int _ | Float _ | Bool _ | Str _ | Bytes _ | BigInt _ | None_ | Const _ | EnumMember _ | Local _ | Self
  | TypeOf _ | TypeRef _ | FuncRef _ | GenericRef _ | Closure _ | BoundMethod _ | Comp _ | Chain ([], _)
  | Field _ | HasField _ | Index _ | Compare _ | Arith _ | Neg _ | Not _ | Truth _ | IsNone _ | IsInstance _ | InstanceOf _ | ToFloat _ | Widen _
  | And _ | Or _ | IfExp _ | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | NotNone _ | NarrowedAs _ -> []

(* The same of a statement's own operands. An assignment to a plain local keeps nothing: its value
   flows into the local. *)
let kept_by (s : stmt) : (expr * string) list =
  let all why xs = List.map (fun x -> (x, at why s.sloc)) xs in
  match s.s with
  | Assign (v, x) when v.boxed -> all "stored in a variable a closure shares" [ x ]
  | Assign (v, x) when v.vglobal <> None -> all "stored in a module variable" [ x ]
  | Return (Some x) -> all "returned" [ x ]
  | Yield (x, _) -> all "yielded" [ x ]
  | YieldFrom (x, _) | Await (x, _) -> all "delegated to" [ x ]
  | Raise (Some x, _) -> all "raised" [ x ]
  | SetField (_, _, _, x) -> all "stored in a field" [ x ]
  | SetIndex (d, k, x) -> all "stored in a container" (if is_dict d then [ k; x ] else [ x ])
  | AugLocal (_, _, x) | AugField (_, _, _, _, x) -> all "stored" [ x ]
  | AugIndex (d, k, _, x) -> (if is_dict d then all "stored in a container" [ k ] else []) @ all "stored" [ x ]
  | Unpack (_, x) -> all "unpacked" [ x ]
  | With (mgr, _, enter, exit_, _) when arg_escapes (Method enter) 0 || arg_escapes (Method exit_) 0 -> all "kept by its __enter__ or __exit__" [ mgr ]
  (* a dataclass's generated __init__ stores its arguments in fields *)
  | BaseInit (m, xs, _) -> all "passed to the base class's __init__" (if is_dinit m then xs else List.filteri (fun i _ -> get (Callgraph.M m) (i + 1)) xs)
  | Assign _ | ExprStmt _ | If _ | While _ | ForRange _ | ForList _ | ForIter _ | With _ | Try _
  | Return None | Raise (None, _) | Break | Continue | Pass | SuperInit -> []

(* Whether an expression names local [vid], in a comprehension's statements or as what a
   closure captures too. *)
let rec names vid (e : expr) =
  exists_expr (fun (x : expr) -> match x.e with
      | Local v -> v.vid = vid
      | Closure f -> List.exists (fun (v : var) -> v.vid = vid) f.captures
      | Comp (ss, _) ->
        let rec inside (s : stmt) = List.exists (names vid) (stmt_exprs s) || List.exists (List.exists inside) (stmt_blocks s) in
        List.exists inside ss
      | _ -> false) e

let analyse (body : stmt list) : body_result =
  let esc = Hashtbl.create 16 and edges = ref [] and sites = ref [] in
  let mark v why = if not (Hashtbl.mem esc v) then Hashtbl.add esc v why in
  let keep = List.iter (fun ((x : expr), why) -> List.iter (fun v -> mark v why) (flows x)) in
  let st_ref = ref (fun (_ : bool) (_ : stmt) -> ()) in
  let guarded = ref false in
  let inside = ref 0 in   (* closures' bodies *)
  let rec ex loop (e : expr) =
    (match e.e with
     | Call (Ctor (c, sid), _, _) when not c.value && !inside = 0 ->
       sites := { sid; sloc = e.loc; scls = c; in_loop = loop; binder = None; made = e; guarded = !guarded } :: !sites
     | Closure f when !through_closures ->
       (* (a variable that is shared with it is in a cell) *)
       List.iter (fun (v : var) -> if v.boxed then mark (V v.vid) (at "captured by a closure" e.loc)) f.captures;
       incr inside;
       List.iter (!st_ref true) f.body;
       decr inside
     | Closure f ->
       List.iter (fun (v : var) -> mark (V v.vid) (at "captured by a closure" e.loc)) f.captures;
       if f.captures_self <> None then mark S (at "captured by a closure" e.loc)
     | Comp (ss, _) -> List.iter (!st_ref loop) ss   (* its statements: the flows into its local *)
     | _ -> ());
    keep (kept_operands e);
    List.iter (ex loop) (children e)
  in
  let rec st loop (s : stmt) =
    (match s.s with
     | Assign (v, x) when not v.boxed && v.vglobal = None -> List.iter (fun src -> edges := (src, V v.vid) :: !edges) (flows x)
     | BaseInit (m, _, _) when is_dinit m ->
       (* a dataclass's generated __init__ runs __post_init__ *)
       (match find_method m.mcls "__post_init__" with
        | Some p when arg_escapes (Method p) 0 -> mark S (at "kept by the base class's __post_init__" s.sloc)
        | _ -> ())
     | BaseInit (m, _, _) -> if self_escapes m then mark S (at "kept by the base class's __init__" s.sloc)
     | _ -> ());
    keep (kept_by s);
    let inner = match s.s with While _ | ForRange _ | ForList _ | ForIter _ -> true | _ -> loop in
    (* a while's condition runs at each iteration *)
    List.iter (ex (match s.s with While _ -> true | _ -> loop)) (stmt_exprs s);
    let blocks g bs =
      let saved = !guarded in
      guarded := saved || g;
      List.iter (List.iter (st inner)) bs;
      guarded := saved in
    (match s.s with
    | Try (b, hs, o, f) ->
      (* an exception of the body reaches a handler or the finally, one of a handler or of the
         else the finally *)
      blocks (hs <> [] || f <> []) [ b ];
      blocks (f <> []) (List.map (fun h -> h.hbody) hs @ [ o ]);
      blocks false [ f ]
    | With _ -> blocks true (stmt_blocks s)
    | _ -> blocks false (stmt_blocks s))   (* (a comprehension's: ex has walked them) *)
  in
  st_ref := st;
  List.iter (st false) body;
  (* binders: a site assigned directly to a local *)
  let binders = Hashtbl.create 8 in
  List.iter (iter_stmt (fun (s : stmt) ->
      match s.s with
      | Assign (v, { e = Call (Ctor (c, site), _, _); _ }) when not c.value -> Hashtbl.replace binders site v.vid
      | _ -> ())) body;
  let sites = List.map (fun s -> { s with binder = Hashtbl.find_opt binders s.sid }) !sites in
  (* a local that escapes takes every value flowing into it with it *)
  let changed = ref true in
  while !changed do
    changed := false;
    List.iter (fun (src, dst) ->
        match Hashtbl.find_opt esc dst with
        | Some why when not (Hashtbl.mem esc src) -> Hashtbl.add esc src why; changed := true
        | _ -> ()) !edges
  done;
  { esc; edges = !edges; sites }

(* The summaries [analyse] reads for a body (by the same walk): the callees, a method with its
   overrides (Callgraph.dispatch), a constructor's __init__, the __str__, __repr__ and __format__
   of what is printed, the __eq__ and __ne__ of what is compared, the __enter__ and __exit__ of a with, the base class's __init__ (or its
   __post_init__). *)
let reads_of (body : stmt list) =
  let acc = ref [] in
  let rec add n =
    acc := n :: !acc;
    match n with Callgraph.V m when is_default_text m -> List.iter add (Runtime_calls.default_runs m @ List.map (fun o -> Callgraph.V o) m.moverrides) | _ -> () in
  let runs methods (x : expr) = List.iter (fun m -> add (Callgraph.V m)) (methods x) in
  let printed = runs text_methods in
  let in_closure = ref (fun (_ : stmt) -> ()) in
  let rec ex (e : expr) =
    (match e.e with
     | Closure f when !through_closures -> List.iter (!in_closure) f.body
     | BoundMethod (_, m) when !through_closures -> add (Callgraph.V m)
     | Call ((Func f | Generic (f, _)), _, _) -> add (Callgraph.F f)
     | Call ((Method m | GenericMethod (m, _)), _, _) | Operator (_, _, m, _, _) -> add (Callgraph.V m)
     | Call (Super m, _, _) -> add (Callgraph.M m)
     | Call (Ctor (c, _), _, _) -> (match init_source c with `Own m -> add (M m) | _ -> ())
     | Call (Builtin { bk = Contains _; _ }, args, _) -> List.iter (fun x -> runs hash_methods x; runs compare_methods x) args
     | Call (Builtin { info = { args_escape = ArgsPrinted; _ }; _ }, args, _) -> List.iter printed args
     | Format ps -> List.iter (function FValue x | FFixed (x, _) -> printed x | FLit _ -> ()) ps
     | Compare ((Syntax.Ast.Eq | NotEq), a, b) -> List.iter (runs compare_methods) [ a; b ]
     | Compare (_, ({ ty = TVar _; _ } as a), _) -> runs order_methods a
     | Chain (xs, _) -> List.iter (runs compare_methods) xs
     (* (a value called keeps its arguments whatever it runs: kept_operands) *)
     | Call (Builtin _, _, _) | CallValue _
     | Int _ | Float _ | Bool _ | Str _ | Bytes _ | BigInt _ | None_ | Const _ | EnumMember _ | Local _ | Self
     | TypeOf _ | TypeRef _ | FuncRef _ | GenericRef _ | Closure _ | BoundMethod _
     | Field _ | HasField _ | Index _ | Compare _ | Arith _ | Neg _ | Not _ | Truth _ | IsNone _ | IsInstance _ | InstanceOf _ | ToFloat _ | Widen _
     | And _ | Or _ | IfExp _ | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | NotNone _ | NarrowedAs _
     | ListLit _ | TupleLit _ | Pack _ | Comp _ -> ());
    List.iter ex (children e)
  in
  let rec st (s : stmt) =
    (match s.s with
     | With (_, _, enter, exit_, _) -> add (V enter); add (V exit_)
     | BaseInit (m, _, _) -> add (M m); Option.iter (fun p -> add (V p)) (find_method m.mcls "__post_init__")
     | Assign _ | SetField _ | SetIndex _ | AugLocal _ | AugField _ | AugIndex _ | Unpack _ | ExprStmt _ | Return _ | Raise _
     | If _ | While _ | ForRange _ | ForList _ | ForIter _ | Try _ | Yield _ | YieldFrom _ | Await _ | Break | Continue | Pass | SuperInit -> ());
    List.iter ex (stmt_exprs s);
    List.iter (List.iter st) (sub_blocks s)
  in
  in_closure := st;
  List.iter st body;
  !acc

(* The locals a value flows into, directly or through others. *)
let reaches (r : body_result) (v : value) =
  let seen = Hashtbl.create 8 in
  let rec go x =
    List.iter (fun (src, dst) -> if src = x && not (Hashtbl.mem seen dst) then (Hashtbl.add seen dst (); go dst)) r.edges in
  go v;
  Hashtbl.fold (fun k () acc -> k :: acc) seen []

(* -- the frame's budget ----------------------------------------------------------- *)

let rec field_size (t : ty) = match t with TClass c when c.value -> fields_size c | _ -> 8
and fields_size (c : cls) =
  List.fold_left (fun acc (f : field) -> acc + field_size (Types.member_ty c f.fty)) 0 (generic_of c).fields
  + match c.base with Some b -> fields_size b | None -> 0

let object_size (c : cls) =
  let rec virt (c : cls) = List.exists (fun (m : meth) -> m.mvirtual) (generic_of c).methods || match c.base with Some b -> virt b | None -> false in
  8 + (if virt c then 8 else 0) + fields_size c

let site_budget = 512
let function_budget = 2048
let recursive_budget = 256

(* A field type the frame can hold: its C++ type has no destructor. *)
let rec frame_field (t : ty) =
  match t with
  | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TEnum _ | TFixed _ | TList _ | TTupleOf _ | TDict _ | TDictView _ | TSet _ | TFrozenSet _ | TFunc _ | TOptional _ | TAny -> true
  | TMaybe t -> frame_field (or_none t)
  | TUnion ts -> !through_closures && List.for_all frame_field ts   (* (a std::variant, which has a destructor only where a member has) *)
  | TClass c -> (not c.value) || List.for_all (fun (f : field) -> frame_field f.fty) c.fields
  | _ -> false

let class_problem (c : cls) =
  let rec chain (c : cls) = c :: (match c.base with Some b -> chain b | None -> []) in
  let all = chain c in
  if List.exists (fun (k : cls) -> k.chost <> None) all then Some "a host class, or derived from one"
  else if List.exists (fun (k : cls) -> k.cbuiltin) all then Some "an exception"
  else
    (* an instance of a generic class: its fields in its type arguments *)
    let fields = List.concat_map (fun (k : cls) -> List.map (fun (f : field) -> (f, Types.member_ty k f.fty)) (generic_of k).fields) all in
    match List.find_opt (fun (_, t) -> not (frame_field t)) fields with
    | Some (f, t) -> Some (Printf.sprintf "its field %s is a %s" f.fname (ty_name t))
    | None -> (
      match ctor_meth c with
      | Some m when self_escapes m -> Some (Printf.sprintf "its %s keeps self" m.mname)
      | _ -> None)

(* -- the analysis ----------------------------------------------------------------- *)

let run (p : program) ~(is_recursive : [ `F of func | `M of meth ] -> bool) ~(may_raise : expr -> bool) =
  made := Some (Hashtbl.create 256);
  Fun.protect ~finally:(fun () -> made := None) @@ fun () ->
  Hashtbl.reset frame_sites;
  Hashtbl.reset heap_reasons;
  Hashtbl.reset summaries;
  Hashtbl.reset by_key;
  Hashtbl.reset belows;
  reports := [];
  let funcs = program_funcs p and meths = program_meths p in
  (* summaries: a fixed point from "borrowed", evaluating again only the functions that read
     one that changed, as rounds over every function would (Callgraph.Worklist) *)
  let summarise_f (f : func) =
    let a = if f.generator <> None then Array.make (List.length f.fsig.params) true
      else
        let r = analyse f.body in
        Array.of_list (List.map (fun (p : param) -> Hashtbl.mem r.esc (V p.pvar.vid)) f.fsig.params) in
    a in
  let summarise_m (me : meth) =
    let r = analyse me.mbody in
    Array.of_list (Hashtbl.mem r.esc S :: List.map (fun (p : param) -> Hashtbl.mem r.esc (V p.pvar.vid)) me.msig.params) in
  let roots = List.map (fun f -> Callgraph.F f) funcs @ List.map (fun m -> Callgraph.M m) meths in
  List.iter (fun f -> Hashtbl.replace by_key (Callgraph.key_of (F f)) (Array.make (List.length f.fsig.params) false)) funcs;
  List.iter (fun me -> Hashtbl.replace by_key (Callgraph.key_of (M me)) (Array.make (1 + List.length me.msig.params) false)) meths;
  let deps = Callgraph.dispatch roots (fun _ n ->
      match n with Callgraph.F f when f.generator <> None -> [] | F f -> reads_of f.body | M me -> reads_of me.mbody | V _ | S _ -> []) in
  let readers = Callgraph.readers deps in
  let w = Callgraph.Worklist.create deps.roots in
  let update i a =
    let k = Callgraph.key_of deps.nodes.(i) in
    if Hashtbl.find_opt by_key k <> Some a then (Hashtbl.replace by_key k a; changed_below deps.nodes.(i); readers i (Callgraph.Worklist.dirty w)) in
  Callgraph.Worklist.run w ~round:ignore ~eval:(fun i ->
      match deps.nodes.(i) with
      | Callgraph.F f -> update i (summarise_f f)
      | M me -> update i (summarise_m me)
      | V _ | S _ -> ());
  for i = 0 to deps.roots - 1 do
    Hashtbl.replace summaries (Callgraph.key_string deps.nodes.(i)) (Hashtbl.find by_key (Callgraph.key_of deps.nodes.(i)))
  done;
  (* the sites *)
  let place owner (body : stmt list) ~generator =
    let r = analyse body in
    let budget = if is_recursive owner then recursive_budget else function_budget in
    let used = ref 0 in
    List.iter (fun (s : site) ->
        let reason =
          if generator then Some "in a generator"
          else match class_problem s.scls with
            | Some p -> Some p
            | None -> (
              match Hashtbl.find_opt r.esc (A s.sid) with
              | Some why -> Some ("it escapes: " ^ why)
              | None ->
                let holders = reaches r (A s.sid) in
                if s.in_loop && not (holders = [] || (match s.binder with Some b -> holders = [ V b ] | None -> false)) then
                  Some "in a loop, another local holds it too"
                else if s.in_loop && (match s.binder with Some b -> List.exists (names b) (children s.made) | None -> false) then
                  Some "in a loop, its constructor's arguments name the local it replaces the object of"
                else if s.in_loop && s.binder <> None && s.guarded && may_raise s.made then
                  Some "in a loop, making it may raise where the exception is caught"
                else
                  let size = object_size s.scls in
                  if size > site_budget || !used + size > budget then Some "beyond the frame's size budget"
                  else (used := !used + size; None))
        in
        (match reason with
         | None -> Hashtbl.replace frame_sites s.sid ()
         | Some why -> Hashtbl.replace heap_reasons s.sid why);
        reports := (!cur_mod, s.sloc, s.scls.cname, match reason with None -> "frame" | Some why -> "heap (" ^ why ^ ")") :: !reports)
      (List.rev r.sites)
  in
  List.iter (fun (f : func) -> enter_mod f.fmod; place (`F f) f.body ~generator:(f.generator <> None)) funcs;
  List.iter (fun (me : meth) -> enter_mod me.mcls.cmod; place (`M me) me.mbody ~generator:false) meths

(* `snakehead check --report=escapes`: every allocation site, where its object lives and why; [modules]
   in order, each named by its file. *)
let report (modules : (string * string) list) =
  List.concat_map (fun (md, file) ->
      List.filter (fun (m, _, _, _) -> m = md) !reports
      |> List.sort (fun (_, (a : loc), _, _) (_, (b : loc), _, _) -> compare (a.line, a.col) (b.line, b.col))
      |> List.map (fun (_, (l : loc), c, p) -> Printf.sprintf "%s:%d:%d %s: %s" file l.line ((Syntax.Ast.written l).col + 1) c p)) modules
