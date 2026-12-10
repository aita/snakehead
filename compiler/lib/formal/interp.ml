(* The whole program in the terms of the Rocq HIR, for the verified interpreter only (`snakehead
   interp`): every function and method, with what the typed slice leaves out (floats,
   containers, exceptions as objects, closures, comprehensions...) as the interpreter-only
   node X (Syntax.v). Nothing here is checked: the interpreter's definition (Semantics.v,
   Prims.v) is what runs, and the corpus test compares its output with CPython's. A program
   using something this translation does not cover yet (generators, with, bytes, enums...) is
   not run. *)

module F = Formal_hir
open Hir

exception Outside of string

let outside fmt = Printf.ksprintf (fun s -> raise (Outside s)) fmt

let cps = Runtime.code_points
let zint n = Z.of_int n

(* -- the program's tables -------------------------------------------------------------- *)

let canon (c : cls) = match c.origin with Some o -> o | None -> c

let exc_index name =
  let rec go i = function [] -> None | (n, _) :: r -> if n = name then Some i else go (i + 1) r in
  go 0 Semantic.Exceptions.classes

let exc_no name = match exc_index name with Some i -> i | None -> outside "the built-in exception %s" name
let xb name = F.XB (exc_no name)

(* What a function of the Rocq program is made from. *)
type key =
  | KFunc of func
  | KMeth of meth
  | KCtor of cls * int  (* the class's constructor, by its arity *)
  | KDcInit of cls  (* a dataclass's generated __init__ *)
  | KInvoke of meth  (* a bound method: self first, then the call's arguments, dispatched *)
  | KPerm of int * int list  (* a function called with its arguments in another order *)
  | KDefault of string  (* object's __eq__ or __ne__, for a class without its own *)
  | KDataRepr of cls  (* a dataclass's __repr__ where a field may not be set *)
  | KDataEq of cls  (* its __eq__ *)

let same_key a b =
  match (a, b) with
  | KFunc f, KFunc g -> f == g
  | KMeth m, KMeth n | KInvoke m, KInvoke n -> m == n
  | KCtor (c, n), KCtor (d, k) -> c == d && n = k
  | KDcInit c, KDcInit d -> c == d
  | KPerm (f, p), KPerm (g, q) -> f = g && p = q
  | KDefault a, KDefault b -> a = b
  | KDataRepr c, KDataRepr d | KDataEq c, KDataEq d -> c == d
  | _ -> false

type env = {
  classes : cls list;  (* the user classes, by index *)
  mutable guards : (string * int) list;  (* each module initialisation's flag: a global *)
  mutable keys : (key * int) list;
  mutable funcs : (int * F.func) list;
  mutable todo : (key * int) list;
  mutable next : int;
  globals : (string * string, int) Hashtbl.t;
  mnames : (string, int) Hashtbl.t;  (* method names: __str__ 0, __repr__ 1 *)
}

let index_of eq x l =
  let rec go i = function [] -> None | y :: r -> if eq x y then Some i else go (i + 1) r in
  go 0 l

let cls_index env (c : cls) =
  let c = canon c in
  match index_of ( == ) c env.classes with Some i -> i | None -> outside "the class %s" c.cname

let rec user_mro (c : cls) = match c.base with Some b when not b.cbuiltin && b.chost = None -> c :: user_mro (canon b) | _ -> [ c ]

(* The nearest built-in base of an exception class. *)
let rec builtin_base (c : cls) = if c.cbuiltin then Some c else match c.base with Some b -> builtin_base (canon b) | None -> None

let is_exc_class (c : cls) = builtin_base (canon c) <> None

(* An object's fields: its bases' then its own; an exception's args first. *)
let rec layout (c : cls) = (match c.base with Some b when not b.cbuiltin -> layout (canon b) | _ -> []) @ c.fields

(* A field that may be read before it is set (Hir.cls.maybe_unset, init_skipped): it starts as a
   mark, which a read checks (CPython's AttributeError). *)
let rec declaring (c : cls) (f : field) =
  if List.exists (fun (g : field) -> g.fname = f.fname) c.fields then Some c
  else match c.base with Some b when not b.cbuiltin -> declaring (canon b) f | _ -> None

let may_be_unset (c : cls) (f : field) =
  match declaring (canon c) f with
  | Some k -> k.init_skipped || List.mem f.fname k.maybe_unset || k.skips_base_init && false
  | None -> false

let hierarchy_unset (c : cls) = List.exists (fun (f : field) -> may_be_unset c f) (layout c)

let field_offset (c : cls) = if is_exc_class c then 1 else 0

let field_index (c : cls) (f : field) =
  let c = canon c in
  match index_of (fun (a : field) (b : field) -> a.fname = b.fname) f (layout c) with
  | Some i -> i + field_offset c
  | None -> outside "the field %s" f.fname

let mname env n =
  match Hashtbl.find_opt env.mnames n with
  | Some i -> i
  | None -> let i = Hashtbl.length env.mnames in Hashtbl.add env.mnames n i; i

let fidx env (k : key) =
  match List.find_opt (fun (k', _) -> same_key k k') env.keys with
  | Some (_, i) -> i
  | None ->
    let i = env.next in
    env.next <- i + 1;
    env.keys <- (k, i) :: env.keys;
    env.todo <- (k, i) :: env.todo;
    i

let global env (v : var) =
  let key = (Option.get v.vglobal, v.vname) in
  match Hashtbl.find_opt env.globals key with
  | Some g -> g
  | None -> let g = Hashtbl.length env.globals in Hashtbl.add env.globals key g; g

let rec subtree (c : cls) = c :: List.concat_map (fun k -> subtree (canon k)) c.subclasses

(* A class (or one deriving from it, or a base) with its own __eq__: CPython's == calls it. *)
let rec user_eq (t : ty) =
  match t with
  | TClass c ->
    let c = canon c in
    List.exists (fun (k : cls) -> List.exists (fun (m : meth) -> List.mem m.mname [ "__eq__"; "__ne__" ] && m.mast.body <> []) k.methods
                                  || (hierarchy_unset k && List.exists (fun (d : cls) -> d.dataclass && d.deq) (user_mro k)))
      (user_mro c @ subtree c)
  | TOptional t -> user_eq t
  | TList t | TSet t | TFrozenSet t | TTupleOf t -> user_eq t
  | TDict (k, v) -> user_eq k || user_eq v
  | TTuple ts | TUnion ts -> List.exists user_eq ts
  | TAny -> true
  | _ -> false

let same_tys a b = List.length a = List.length b && List.for_all2 equal_ty a b
let mono (f : func) tys = match List.find_opt (fun (ts, _) -> same_tys ts tys) f.mono with Some (_, g) -> g | None -> f
let mono_m (m : meth) tys =
  match List.find_opt (fun (ts, _) -> same_tys ts tys) m.mmono with
  | Some (_, n) -> n
  | None -> if m.mmono = [] then m else outside "a constrained method's instance"

let rec find_method (c : cls) name =
  match List.find_opt (fun (m : meth) -> m.mname = name) c.methods with
  | Some m -> Some m
  | None -> match c.base with Some b when not b.cbuiltin -> find_method (canon b) name | _ -> None

(* -- one function --------------------------------------------------------------------- *)

type fctx = {
  tbl : (int, int) Hashtbl.t;
  mutable n : int;
  self : int option;
  mutable handlers : int list;  (* the hidden locals of the handlers we are in: the exception *)
  mutable varargs : int list;  (* the vids of *args parameters: tuples, whatever their type says *)
}

let fresh ctx = let i = ctx.n in ctx.n <- i + 1; i

let local ctx (v : var) =
  match Hashtbl.find_opt ctx.tbl v.vid with
  | Some i -> i
  | None -> let i = fresh ctx in Hashtbl.add ctx.tbl v.vid i; i

let xp op args = F.X (F.XPrim op, args)
let truth e = xp F.PTruth [ e ]
let str s = F.Str (cps s)
let int n = F.Int (zint n)
let raise_ e = F.ExprStmt (F.X (F.XRaise, [ e ]))
let new_exc name args = F.X (F.XExc (xb name), args)

let binop (op : Syntax.Ast.binop) : F.binop =
  match op with
  | Add -> F.Add | Sub -> F.Sub | Mult -> F.Mult | FloorDiv -> F.FloorDiv | Mod -> F.Mod | Pow -> F.Pow
  | LShift -> F.LShift | RShift -> F.RShift | BitAnd -> F.BitAnd | BitOr -> F.BitOr | BitXor -> F.BitXor
  | Div | MatMult -> outside "the operator / or @ here"

let arith op a b = match (op : Syntax.Ast.binop) with Div -> xp F.PTrueDiv [ a; b ] | _ -> xp (F.PBin (binop op)) [ a; b ]

let cmpop (op : Syntax.Ast.cmpop) : F.cmpop option =
  match op with
  | Eq -> Some F.Eq0 | NotEq -> Some F.NotEq | Lt -> Some F.Lt0 | LtE -> Some F.LtE | Gt -> Some F.Gt0 | GtE -> Some F.GtE
  | _ -> None

(* x op= e of a list, set or dict: the object itself changes ([cur] a pure expression) *)
let in_place ctx (t : ty) op (cur : F.expr) (e : F.expr) : F.stmt list option =
  let redo fill =
    let tmp = fresh ctx in
    Some [ F.Assign (tmp, arith op cur e); F.ExprStmt (xp F.PClear [ cur ]); F.ExprStmt (xp fill [ cur; F.Local tmp ]) ] in
  match (t, (op : Syntax.Ast.binop)) with
  | TList _, Add -> Some [ F.ExprStmt (xp F.PExtend [ cur; e ]) ]
  | TList _, Mult -> redo F.PExtend
  | (TSet _ | TDict _), BitOr -> Some [ F.ExprStmt (xp F.PUpdate [ cur; e ]) ]
  | TSet _, (BitAnd | Sub | BitXor) -> redo F.PUpdate
  | _ -> None

let compare op a b =
  match cmpop op with
  | Some o -> xp (F.PCmp o) [ a; b ]
  | None -> (
    match op with
    | Is -> xp F.PIs [ a; b ]
    | IsNot -> xp F.PNot [ xp F.PIs [ a; b ] ]
    | In -> xp F.PContains [ a; b ]
    | NotIn -> xp F.PNot [ xp F.PContains [ a; b ] ]
    | _ -> assert false)

(* An expression whose value cannot change while other code runs before it is used. *)
let pure (e : F.expr) = match e with F.Int _ | F.Bool _ | F.None_ | F.Str _ | F.Local _ | F.X (F.XFloat _, []) -> true | _ -> false

(* The test of a type on a value, a bool. *)
let rec type_test env (t : ty) (v : F.expr) : F.expr =
  match t with
  | TInt -> xp (F.PTypeIs 0) [ v ]
  | TBool -> xp (F.PTypeIs 1) [ v ]
  | TFloat -> xp (F.PTypeIs 2) [ v ]
  | TStr -> xp (F.PTypeIs 3) [ v ]
  | TNone -> xp (F.PTypeIs 4) [ v ]
  | TList _ -> xp (F.PTypeIs 5) [ v ]
  | TDict _ -> xp (F.PTypeIs 6) [ v ]
  | TSet _ -> xp (F.PTypeIs 7) [ v ]
  | TTuple _ | TTupleOf _ -> xp (F.PTypeIs 8) [ v ]
  | TFunc _ -> xp (F.PTypeIs 9) [ v ]
  | TClass c -> class_test env c v
  | TOptional t -> if pure v then F.Or (xp (F.PTypeIs 4) [ v ], type_test env t v) else outside "a test of an optional type"
  | _ -> outside "a test of the type %s" (ty_name t)

and class_test env (c : cls) v =
  let c = canon c in
  if c.cbuiltin then xp (F.PIsExc [ xb c.cname ]) [ v ] else xp (F.PIsInst [ cls_index env c ]) [ v ]

let exc_of_cls env (c : cls) =
  let c = canon c in
  if c.cbuiltin then xb c.cname else F.XUser (cls_index env c)

(* The statements an expression needs first, in order (reversed while built). *)
type pre = F.stmt list ref

let push (pre : pre) s = pre := s :: !pre
let stmts_of (pre : pre) = List.rev !pre

let spill ctx pre e = if pure e then e else (let t = fresh ctx in push pre (F.Assign (t, e)); F.Local t)

(* A method the compiler generates (a dataclass's __repr__, __eq__, the default __str__...):
   no body of its own. *)
let generated (m : meth) = m.mast.body = [] && m.mhost = None

let unset_mark = xp F.PTuple [ str " unset" ]

(* A read of a field that may not be set: CPython's AttributeError where it is not. *)
let checked_field env ctx (pre : pre) (o : F.expr) (c : cls) (f : field) =
  let o = spill ctx pre o in
  let t = fresh ctx in
  push pre (F.Assign (t, F.Field (o, cls_index env c, field_index c f)));
  push pre (F.If (xp (F.PCmp F.Eq0) [ F.Local t; unset_mark ],
                  [ raise_ (new_exc "AttributeError" [ F.Format [ str "'"; xp F.PTypeName [ o ]; str (Printf.sprintf "' object has no attribute '%s'" f.fname) ] ]) ], []));
  F.Local t

let rec expr env ctx (pre : pre) (x : expr) : F.expr =
  match x.e with
  | Int n -> F.Int (Z.of_int64 n)
  | Float (f, _) -> F.X (F.XFloat f, [])
  | Bool b -> F.Bool b
  | Str s -> str s
  | None_ -> F.None_
  | Local v -> read_var env ctx v
  | Const k -> (
    match k.kruntime with
    | Some _ -> outside "the runtime's constant %s" k.kname
    | None -> expr env ctx pre k.kvalue)
  | Self -> (match ctx.self with Some i -> F.Local i | None -> outside "self outside a method")
  | Field (o, c, f) -> (
    let i = field_index c f in
    match exprs env ctx pre [ o ] with
    | [ o ] when may_be_unset c f || (canon c).ckind = CKProtocol -> checked_field env ctx pre o c f
    | [ o ] -> F.Field (o, cls_index env c, i)
    | _ -> assert false)
  | Call (callee, args, order) -> call env ctx pre x callee args order
  | Arith (op, a, b) -> (
    match ((op : Syntax.Ast.binop), a.ty, b.ty) with
    | _, TFixed _, _ | _, _, TFixed _ -> outside "a fixed-width type"
    | Mult, TStr, TInt | Mult, TInt, TStr -> two env ctx pre (fun a b -> xp F.PStrMul [ a; b ]) a b
    | _ -> two env ctx pre (arith op) a b)
  | Neg a -> xp F.PNeg (exprs env ctx pre [ a ])
  | Not a -> xp F.PNot (exprs env ctx pre [ a ])
  | Compare ((In | NotIn) as op, a, b) ->
    (match exprs env ctx pre [ a; b ] with [ a; b ] -> compare op a b | _ -> assert false)
  | Compare (op, { e = TypeOf a; _ }, { e = TypeOf b; _ }) when op = Is || op = Eq || op = IsNot || op = NotEq ->
    (match exprs env ctx pre [ a; b ] with
     | [ a; b ] ->
       let same = xp (F.PCmp F.Eq0) [ xp F.PTypeName [ a ]; xp F.PTypeName [ b ] ] in
       if op = Is || op = Eq then same else xp F.PNot [ same ]
     | _ -> assert false)
  | Compare (op, { e = TypeOf a; _ }, { e = TypeRef (TClass c); _ }) when op = Is || op = Eq || op = IsNot || op = NotEq ->
    let a = expr env ctx pre a in
    let same = xp (F.PCmp F.Eq0) [ xp F.PTypeName [ a ]; str (canon c).cname ] in
    if op = Is || op = Eq then same else xp F.PNot [ same ]
  | Compare (((Eq | NotEq) as op), a, b) when user_eq a.ty || user_eq b.ty -> (
    let direct t = match t with TClass _ | TOptional (TClass _) -> true | _ -> false in
    match exprs env ctx pre [ a; b ] with
    | [ va; vb ] when direct a.ty || direct b.ty ->
      let va, vb = if direct a.ty then (va, vb) else (vb, va) in
      let va = spill ctx pre va in
      let vb = spill ctx pre vb in
      let t = fresh ctx in
      let eq = F.X (F.XInvoke (mname env "__eq__"), [ va; vb ]) in
      let ne = F.X (F.XInvoke (mname env "__ne__"), [ va; vb ]) in
      (* None on the left (or right) of an object: CPython's identity *)
      push pre (F.If (xp F.PIs [ va; F.None_ ], [ F.Assign (t, compare op va vb) ],
                      [ F.Assign (t, if op = Eq then eq else ne) ]));
      F.Local t
    | _ -> outside "== of values with a user __eq__ inside")
  | Compare (op, a, b) ->
    let unf (e : expr) = match e.e with ToFloat i -> i | _ -> e in
    (match exprs env ctx pre [ unf a; unf b ] with [ a; b ] -> compare op a b | _ -> assert false)
  | Chain (es, ops) ->
    (* a < b < c: each operand evaluated once, the comparisons stopping at the first false *)
    let t = fresh ctx in
    let first = let e = List.hd es in expr env ctx pre (match e.e with ToFloat i -> i | _ -> e) in
    let rec go prev es ops =
      match (es, ops) with
      | e :: es', op :: ops' ->
        let sub = ref [] in
        let e = match e.e with ToFloat i -> i | _ -> e in
        let v = spill ctx sub (expr env ctx sub e) in
        let rest = if es' = [] then [] else [ F.If (F.Local t, go v es' ops', []) ] in
        stmts_of sub @ [ F.Assign (t, compare op prev v) ] @ rest
      | _ -> [] in
    let p0 = spill ctx pre first in
    List.iter (push pre) (go p0 (List.tl es) ops);
    F.Local t
  | And l -> andor env ctx pre x true l
  | Or l -> andor env ctx pre x false l
  | IfExp (c, a, b) ->
    let c = cond env ctx pre c in
    let sa = ref [] and sb = ref [] in
    let a = expr env ctx sa a and b = expr env ctx sb b in
    if !sa = [] && !sb = [] then F.IfExp (c, a, b)
    else (
      let t = fresh ctx in
      push pre (F.If (c, stmts_of sa @ [ F.Assign (t, a) ], stmts_of sb @ [ F.Assign (t, b) ]));
      F.Local t)
  | Index (a, i) -> xp F.PGetItem (exprs env ctx pre [ a; i ])
  | ListLit es -> F.ListLit (F.TNone, exprs env ctx pre es)
  | TupleLit es -> xp F.PTuple (exprs env ctx pre es)
  | Pack parts ->
    let es = exprs env ctx pre (List.map fst parts) in
    let pieces = List.map2 (fun e (_, spread) -> if spread then xp F.PTupleOf [ e ] else xp F.PTuple [ e ]) es parts in
    (match pieces with
     | [] -> xp F.PTuple []
     | p :: r -> if List.for_all (fun (_, s) -> not s) parts then xp F.PTuple es
       else List.fold_left (fun acc p -> xp (F.PBin F.Add) [ acc; p ]) p r)
  | Format parts ->
    let vals = List.filter_map (function FValue e | FFixed (e, _) -> Some e | FLit _ -> None) parts in
    let vs = ref (exprs env ctx pre vals) in
    F.Format (List.map (function
        | FLit s -> str s
        | FValue _ ->
          let v = List.hd !vs in
          vs := List.tl !vs;
          F.X (F.XShow false, [ v ])
        | FFixed (_, k) ->
          let v = List.hd !vs in
          vs := List.tl !vs;
          xp F.PFormat [ v; str (Printf.sprintf ".%df" k) ]) parts)
  | ToFloat a -> xp F.PToFloat (exprs env ctx pre [ a ])
  | Widen _ -> outside "a fixed-width type"
  | ToUnion (_, a) | WidenUnion a | UnionCast a | UnionGet (a, _) -> expr env ctx pre a
  | IsInstance (a, k) -> (
    match a.ty with
    | TUnion ts -> let v = spill ctx pre (expr env ctx pre a) in type_test env (List.nth ts k) v
    | _ -> outside "isinstance of a value that is not a union")
  | InstanceOf (a, c) -> class_test env c (expr env ctx pre a)
  | NarrowedAs (a, c, _, use) -> (
    match use with
    | Passed -> expr env ctx pre a
    | Attr n | AttrStore n ->
      (* None, or another object, has no such attribute: CPython's AttributeError *)
      let v = spill ctx pre (expr env ctx pre a) in
      let msg = F.Format ([ str "'"; xp F.PTypeName [ v ]; str (Printf.sprintf "' object has no attribute '%s'" n) ]
                          @ (match use with AttrStore _ -> [ str " and no __dict__ for setting new attributes" ] | _ -> [])) in
      let msg = match use with
        | AttrStore _ -> F.IfExp (xp F.PIs [ v; F.None_ ], msg, F.Format [ str "'"; xp F.PTypeName [ v ]; str (Printf.sprintf "' object has no attribute '%s'" n) ])
        | _ -> msg in
      push pre (F.If (xp F.PNot [ class_test env c v ], [ raise_ (new_exc "AttributeError" [ msg ]) ], []));
      v)
  | TypeOf _ -> outside "a type as a value"
  | TypeRef _ -> outside "a type as a value"
  | Closure f ->
    let caps = List.map (fun (v : var) -> F.Local (local ctx v)) f.captures in
    let caps = if f.captures_self <> None then (match ctx.self with Some s -> F.Local s | None -> outside "self in a closure") :: caps else caps in
    F.X (F.XFn (fidx env (KFunc f)), caps)
  | GenericRef (f, tys) -> expr env ctx pre { x with e = FuncRef (mono f tys) }
  | FuncRef f ->
    if f.extern <> None then outside "a host function";
    F.X (F.XFn (fidx env (KFunc f)), [])
  | BoundMethod (o, m) -> F.X (F.XFn (fidx env (KInvoke m)), exprs env ctx pre [ o ])
  | NotNone (a, Passed) -> expr env ctx pre a  (* CPython passes the None on *)
  | NotNone (a, use) ->
    let v = spill ctx pre (expr env ctx pre a) in
    let what = match use with
      | Passed -> new_exc "TypeError" [ str "an object that is no longer None was expected" ]
      | Attr n -> new_exc "AttributeError" [ str (Printf.sprintf "'NoneType' object has no attribute '%s'" n) ]
      | AttrStore n -> new_exc "AttributeError" [ str (Printf.sprintf "'NoneType' object has no attribute '%s' and no __dict__ for setting new attributes" n) ] in
    push pre (F.If (xp F.PIs [ v; F.None_ ], [ raise_ what ], []));
    v
  | HasField _ -> outside "hasattr"
  | CallValue (f, args, order) ->
    if order <> List.init (List.length order) Fun.id then outside "a function value called with keywords out of order";
    F.X (F.XCallV, exprs env ctx pre (f :: args))
  | Truth a -> truth (expr env ctx pre a)
  | IsNone (a, is_) ->
    let t = xp F.PIs [ expr env ctx pre a; F.None_ ] in
    if is_ then t else xp F.PNot [ t ]
  | Operator (_, _, m, a, b) -> F.Call (F.Func (fidx env (KMeth m)), exprs env ctx pre [ a; b ])
  | Comp (ss, v) ->
    List.iter (push pre) (block env ctx ss);
    read_var env ctx v
  | EnumMember _ -> outside "an enum"
  | Bytes _ -> outside "bytes"

and read_var env ctx (v : var) =
  if v.vglobal <> None then F.Global (global env v)
  else if v.boxed then xp F.PGetItem [ F.Local (local ctx v); int 0 ]
  else F.Local (local ctx v)

and two env ctx pre f a b = match exprs env ctx pre [ a; b ] with [ a; b ] -> f a b | _ -> assert false

(* Expressions evaluated in order: where a later one needs statements first, the earlier ones'
   values are kept in locals before them. *)
and exprs env ctx (pre : pre) (es : expr list) : F.expr list =
  let done_ = ref [] in
  List.iter (fun e ->
      let sub = ref [] in
      let v = expr env ctx sub e in
      if !sub <> [] then begin
        done_ := List.map (spill ctx pre) (List.rev !done_) |> List.rev;
        pre := !sub @ !pre
      end;
      done_ := v :: !done_) es;
  List.rev !done_

(* A condition: a bool. *)
and cond env ctx pre (c : expr) =
  let v = expr env ctx pre c in
  if c.ty = TBool then v else truth v

and andor env ctx pre (x : expr) is_and l =
  match l with
  | [] -> F.Bool is_and
  | [ a ] -> expr env ctx pre a
  | _ when x.ty = TBool && List.for_all (fun (a : expr) -> a.ty = TBool) l ->
    let subs = List.map (fun a -> let sub = ref [] in let v = expr env ctx sub a in (sub, v)) l in
    if List.for_all (fun (s, _) -> !s = []) (List.tl subs) then begin
      List.iter (fun s -> pre := !s @ !pre) [ fst (List.hd subs) ];
      let vs = List.map snd subs in
      List.fold_right (fun a acc -> match acc with None -> Some a | Some b -> Some (if is_and then F.And (a, b) else F.Or (a, b))) vs None |> Option.get
    end else andor_stmts env ctx pre is_and l
  | _ -> andor_stmts env ctx pre is_and l

(* `a and b`, `a or b` of any values: the first operand deciding is the value *)
and andor_stmts env ctx pre is_and l =
  let t = fresh ctx in
  let rec go = function
    | [] -> []
    | a :: r ->
      let sub = ref [] in
      let v = expr env ctx sub a in
      let rest = go r in
      stmts_of sub @ [ F.Assign (t, v) ] @ (if r = [] then [] else
                                             if is_and then [ F.If (truth (F.Local t), rest, []) ] else [ F.If (truth (F.Local t), [], rest) ]) in
  List.iter (push pre) (go l);
  F.Local t

(* A call with its arguments in parameter order, evaluated in the order given (the defaults
   left out of it after). *)
and ordered env ctx pre (mk : F.expr list -> F.expr) (args : expr list) (order : int list) (target : int option) =
  let n = List.length args in
  let rest = List.filter (fun i -> not (List.mem i order)) (List.init n Fun.id) in
  let perm = order @ rest in
  if perm = List.init n Fun.id then mk (exprs env ctx pre args)
  else
    match target with
    | Some f ->
      let xs = exprs env ctx pre (List.map (List.nth args) perm) in
      F.Call (F.Func (fidx env (KPerm (f, perm))), xs)
    | None ->
      (* evaluate in the order given into locals, then call *)
      let xs = exprs env ctx pre (List.map (List.nth args) perm) in
      let ts = List.map (spill ctx pre) xs in
      let by_param = List.init n (fun i -> List.nth ts (Option.get (index_of ( = ) i perm))) in
      mk by_param

and recv_targs (args : expr list) =
  match args with { ty = TClass c | TOptional (TClass c); _ } :: _ -> c.targs | _ -> []

and call env ctx pre (x : expr) callee args order =
  let direct k = let f = fidx env k in ordered env ctx pre (fun xs -> F.Call (F.Func f, xs)) args order (Some f) in
  match callee with
  | Generic (f, tys) -> call env ctx pre x (Func (mono f tys)) args order
  | GenericMethod (m, tys) when m.mmono <> [] -> call env ctx pre x (Method (mono_m m (recv_targs args @ tys))) args order
  | Method m when m.mmono <> [] -> call env ctx pre x (Method (mono_m m (recv_targs args))) args order
  | GenericMethod (m, _) -> call env ctx pre x (Method m) args order
  | Func f ->
    if f.extern <> None then outside "a host function (%s)" f.name;
    direct (KFunc f)
  | Method m ->
    if m.mhost <> None then outside "a host method";
    if generated m then direct (KMeth m)
    else if m.mvirtual || m.moverrides <> [] || (canon m.mcls).subclasses <> [] then
      ordered env ctx pre (fun xs -> F.X (F.XInvoke (mname env m.mname), xs)) args order None
    else direct (KMeth m)
  | Super m -> direct (KMeth m)
  | Ctor (c, _) -> direct (KCtor (canon c, List.length args))
  | Builtin b -> builtin env ctx pre x b args order

and builtin env ctx pre (x : expr) (b : builtin) args order =
  let vs () = ordered env ctx pre (fun xs -> xp F.PTuple xs) args order None |> (function F.X (_, xs) -> xs | _ -> assert false) in
  let p op = xp op (vs ()) in
  match (b.bk, args) with
  | Print (to_err, sepend), _ ->
    let xs = vs () in
    let sep, end_, xs = if sepend then (List.nth xs 0, List.nth xs 1, List.filteri (fun i _ -> i >= 2) xs) else (str " ", str "\n", xs) in
    let shown = List.map (fun v -> F.X (F.XShow false, [ v ])) xs in
    let rec inter = function [] -> [] | [ a ] -> [ a ] | a :: r -> a :: sep :: inter r in
    let text = F.Format (inter shown @ [ end_ ]) in
    push pre (if to_err then F.ExprStmt text else F.Print [ text ]);
    F.None_
  | Len, _ -> p F.PLen
  | ParseInt, _ | FloatToInt, _ -> p F.PIntOf
  | ParseIntBase, _ -> p F.PIntOf
  | ParseFloat, _ -> p F.PFloatOf
  | Abs, _ -> p F.PAbs
  | Append, _ -> p F.PAppend
  | DictView "keys", _ -> p F.PKeys
  | DictView "values", _ -> p F.PValues
  | DictView "items", _ -> p F.PItems
  | Contains _, [ c; _ ] when user_eq c.ty -> outside "in of values with a user __eq__"
  | Contains neg, _ ->
    (* container, x; x evaluated first *)
    let c, v = match args with [ c; v ] -> (c, v) | _ -> outside "in" in
    (match exprs env ctx pre [ v; c ] with
     | [ v; c ] -> let t = xp F.PContains [ v; c ] in if neg then xp F.PNot [ t ] else t
     | _ -> assert false)
  | DictLit, _ -> p F.PDict
  | DictMerge, _ -> (
    match vs () with
    | [ into; other ] -> let t = spill ctx pre into in push pre (F.ExprStmt (xp F.PUpdate [ t; other ])); t
    | _ -> outside "a dict merge")
  | SetLit, _ -> p F.PSet
  | DictSet, [ d; k; v ] -> (
    match exprs env ctx pre [ v; d; k ] with
    | [ v; d; k ] -> let v = if pure d && pure k then v else spill ctx pre v in xp F.PSetItem [ d; k; v ]
    | _ -> assert false)
  | DelItem, _ -> p F.PDelItem
  | Sorted, _ -> xp F.PSorted (vs () @ [ F.Bool false ])
  | StrOf, [ _ ] -> F.X (F.XShow false, vs ())
  | ReprOf, [ _ ] -> F.X (F.XShow true, vs ())
  | Ord, _ -> p F.POrd
  | Chr, _ -> p F.PChr
  | StrSlice, _ -> (match vs () with [ s; a; b ] -> xp F.PSlice [ s; a; b; F.None_ ] | _ -> outside "a str slice")
  | AssertFail, _ -> F.X (F.XRaise, [ new_exc "AssertionError" (vs ()) ])
  | Round, _ -> p F.PRound
  | RoundDigits _, _ -> p F.PRound
  | DivMod _, _ -> p F.PDivmod
  | Hash TInt, _ -> p F.PHash
  | AnyBox, [ a ] -> expr env ctx pre a
  | AnyIs TInt, [ a ] -> let v = spill ctx pre (expr env ctx pre a) in F.Or (type_test env TInt v, type_test env TBool v)
  | AnyIs t, [ a ] -> let v = spill ctx pre (expr env ctx pre a) in type_test env t v
  | AnyGet _, [ a ] -> expr env ctx pre a
  | IterOp "reversed", [ _ ] -> p F.PReversed
  | IterOp "enumerate", _ -> p F.PEnumerate
  | IterOp "zip", _ -> p F.PZip
  | IterOp "iter", [ a ] -> expr env ctx pre a
  | Runtime, _ -> runtime env ctx pre x b args order vs
  | k, _ -> outside "the built-in %s" (match k with
      | GenOp s -> "generator " ^ s | IterOp s -> "iterator " ^ s | Reflect (s, _) -> "reflect " ^ s
      | RangeLast -> "RangeLast" | FrozenSetOf -> "frozenset" | PowMod -> "pow(a, b, m)" | Hash _ -> "hash"
      | JobSubmit | JobOp _ | ExecutorNew -> "a job" | EnumName | EnumValue | EnumOf _ | EnumNamed _ | EnumAll _ -> "an enum's"
      | StoreFixed _ | WrapFixed _ -> "a fixed-width type's" | RandomRandom | RandomSeed -> "random"
      | ThirdPartyNotices -> "notices" | DictView v -> "dict view " ^ v | Sorted -> "sorted" | AnyIs _ -> "AnyIs"
      | Narrow _ -> "narrow" | _ -> "(other)")

and keyed env ctx pre key xs =
  (* the keys of a sort, max or min: key(x) of each x, in a new list *)
  let xs = spill ctx pre xs and key = spill ctx pre key in
  let ks = fresh ctx and it = fresh ctx and k = fresh ctx and tmp = fresh ctx in
  push pre (F.Assign (ks, F.ListLit (F.TNone, [])));
  push pre (F.Assign (tmp, xp F.PListOf [ xs ]));
  push pre (F.Assign (k, int 0));
  push pre (F.ListLoop (it, tmp, k, [ F.ExprStmt (xp F.PAppend [ F.Local ks; F.X (F.XCallV, [ key; F.Local it ]) ]) ]));
  (F.Local ks, xs)

and runtime env ctx pre (x : expr) (b : builtin) args order vs =
  let p op = xp op (vs ()) in
  let recv_ty = match args with a :: _ -> a.ty | [] -> TNone in
  match b.info.bcall with
  | CFunc fn -> (
    let excw = "snakehead::exception_with<snakehead::" in
    if String.starts_with ~prefix:excw fn then
      let name = String.sub fn (String.length excw) (String.length fn - String.length excw - 1) in
      F.X (F.XExc (xb name), vs ())
    else if user_eq recv_ty && List.mem fn [ "snakehead::py_contains"; "snakehead::py_index"; "snakehead::py_count"; "snakehead::py_remove" ] then
      outside "%s of values with a user __eq__" fn
    else if fn = "snakehead::type_attr_name" then
      match args with
      | [ { e = TypeOf a; _ } ] -> xp F.PTypeName [ expr env ctx pre a ]
      | [ { e = TypeRef (TClass c); _ } ] -> str (canon c).cname
      | _ -> outside "a type's name"
    else
      match fn, vs () with
      | ("snakehead::exception_str" | "snakehead::exception_str_or_none"), [ e ] -> F.X (F.XShow false, [ e ])
      | ("snakehead::exception_repr" | "snakehead::exception_repr_or_none"), [ e ] -> F.X (F.XShow true, [ e ])
      | "snakehead::exception_args", [ e ] -> xp F.PExcArgs [ e ]
      | "snakehead::set_exception_args", e :: a -> xp F.PSetArgs [ e; xp F.PTuple a ]
      | "snakehead::type_attr_name", _ -> (
        match args with
        | [ { e = TypeOf a; _ } ] -> xp F.PTypeName [ expr env ctx pre a ]
        | [ { e = TypeRef (TClass c); _ } ] -> str (canon c).cname
        | _ -> outside "a type's name")
      | "snakehead::list_sum", [ a ] -> xp F.PSum [ a; int 0 ]
      | "snakehead::list_sum", [ a; s ] -> xp F.PSum [ a; s ]
      | "snakehead::list_fsum", [ a; s ] -> xp F.PSum [ a; s ]
      | "snakehead::list_fsum", [ a ] -> xp F.PSum [ a; F.X (F.XFloat 0.0, []) ]
      | ("snakehead::list_max" | "snakehead::list_max_or"), [ a ] -> xp F.PMax [ a ]
      | ("snakehead::list_min" | "snakehead::list_min_or"), [ a ] -> xp F.PMin [ a ]
      | "snakehead::sorted", [ a ] -> xp F.PSorted [ a; F.Bool false ]
      | "snakehead::sorted", [ a; r ] -> xp F.PSorted [ a; r ]
      | "snakehead::sorted_by", a :: key :: r ->
        let ks, a = keyed env ctx pre key a in
        xp F.PSortBy [ ks; a; (match r with [ r ] -> r | _ -> F.Bool false) ]
      | "snakehead::list_max_by", [ a; key ] -> let ks, a = keyed env ctx pre key a in xp F.PMaxBy [ ks; a ]
      | "snakehead::list_min_by", [ a; key ] -> let ks, a = keyed env ctx pre key a in xp F.PMinBy [ ks; a ]
      | "snakehead::same_object", [ a; b ] -> xp F.PIs [ a; b ]
      | "snakehead::py_contains", [ c; v ] -> xp F.PContains [ v; c ]
      | "snakehead::abs_int", [ a ] -> xp F.PAbs [ a ]
      | "snakehead::py_index", [ c; v ] -> xp F.PIndexOf [ c; v ]
      | "snakehead::py_count", [ c; v ] -> xp F.PCount [ c; v ]
      | "snakehead::py_remove", [ c; v ] -> xp F.PRemove [ c; v ]
      | "snakehead::to_tuple", [ a ] -> xp F.PTupleOf [ a ]
      | "snakehead::set_of", [ a ] -> xp F.PSetOf [ a ]
      | ("snakehead::format_int" | "snakehead::format_float" | "snakehead::format_str"), [ v; s ] -> xp F.PFormat [ v; s ]
      | "snakehead::system_exit", [ a ] -> F.X (F.XExc (xb "SystemExit"), [ a ])
      | f, xs when String.starts_with ~prefix:"std::get<" f ->
        let k = int_of_string (String.sub f 9 (String.length f - 10)) in
        xp F.PGetItem [ List.hd xs; int k ]
      | f, xs when String.starts_with ~prefix:"snakehead::min_of" f -> xp F.PMin [ xp F.PTuple xs ]
      | f, xs when String.starts_with ~prefix:"snakehead::max_of" f -> xp F.PMax [ xp F.PTuple xs ]
      | f, xs when String.starts_with ~prefix:"snakehead::math::" f -> (
        let n = String.sub f 17 (String.length f - 17) in
        match (n, xs) with
        | ("floor" | "ceil" | "trunc"), [ a ] ->
          let k = match n with "floor" -> 15 | "ceil" -> 16 | _ -> 22 in
          if x.ty = TInt then xp F.PIntOf [ xp (F.PFloatOp k) [ xp F.PToFloat [ a ] ] ] else xp (F.PFloatOp k) [ a ]
        | _ -> (
          match List.assoc_opt n Runtime.float_ops with
          | Some k -> xp (F.PFloatOp k) (List.map (fun a -> xp F.PToFloat [ a ]) xs)
          | None -> outside "math.%s" n))
      | f, _ -> outside "the runtime's %s" f)
  | CMethod m -> (
    let xs = vs () in
    let str_op n = xp (F.PStrOp n) xs in
    if user_eq recv_ty && List.mem m [ "index"; "count"; "remove"; "contains"; "pop"; "get"; "setdefault"; "discard"; "add" ] then
      outside "%s of values with a user __eq__" m;
    match (m, recv_ty, xs) with
    | "pop", TDict _, _ -> xp F.PDPop xs
    | "pop", _, _ -> xp F.PPop xs
    | "join", _, _ -> xp F.PJoin xs
    | "slice", _, [ s; a; b ] -> xp F.PSlice [ s; a; b; F.None_ ]
    | "slice", _, [ s; a; b; st ] -> xp F.PSlice [ s; a; b; st ]
    | "set_slice", _, [ s; a; b; v ] -> xp F.PSetSlice [ s; a; b; v ]
    | "erase_slice", _, [ s; a; b ] -> xp F.PDelSlice [ s; a; b; F.None_ ]
    | "erase_slice", _, [ s; a; b; st ] -> xp F.PDelSlice [ s; a; b; st ]
    | "index", _, [ c; v ] -> xp F.PIndexOf [ c; v ]
    | "find", TStr, [ s; t ] -> xp F.PFind [ s; t; F.Bool false ]
    | "rfind", TStr, [ s; t ] -> xp F.PFind [ s; t; F.Bool true ]
    | "count", _, [ c; v ] -> xp F.PCount [ c; v ]
    | "clear", _, _ -> xp F.PClear xs
    | "add", _, _ -> xp F.PAdd xs
    | "splitlines", _, [ _ ] -> xp F.PSplitLines xs
    | ("split" | "split_whitespace"), _, [ s ] -> xp F.PSplit [ s; F.None_; int (-1) ]
    | "split", _, [ s; t ] -> xp F.PSplit [ s; t; int (-1) ]
    | "split", _, [ s; t; n ] -> xp F.PSplit [ s; t; n ]
    | "rsplit", _, [ s ] -> xp F.PRSplit [ s; F.None_; int (-1) ]
    | "rsplit", _, [ s; t ] -> xp F.PRSplit [ s; t; int (-1) ]
    | "rsplit", _, [ s; t; n ] -> xp F.PRSplit [ s; t; n ]
    | "copy", _, _ -> xp F.PCopy xs
    | "sort", _, [ l ] -> xp F.PSort [ l; F.Bool false ]
    | "sort", _, [ l; r ] -> xp F.PSort [ l; r ]
    | "sort_by", _, l :: key :: r ->
      let ks, l = keyed env ctx pre key l in
      xp F.PSort [ l; ks; (match r with [ r ] -> r | _ -> F.Bool false) ]
    | "get", _, [ d; k; v ] -> xp F.PDGet [ d; k; v ]
    | "get_or_none", _, [ d; k ] -> xp F.PDGet [ d; k; F.None_ ]
    | ("strip" | "lstrip" | "rstrip"), _, s :: r ->
      let side = match m with "strip" -> 0 | "lstrip" -> 1 | _ -> 2 in
      xp F.PStrip [ s; (match r with [ c ] -> c | _ -> F.None_); int side ]
    | ("startswith" | "startswith_any"), _, [ s; t ] -> xp F.PStartsWith [ s; t ]
    | ("endswith" | "endswith_any"), _, [ s; t ] -> xp F.PEndsWith [ s; t ]
    | "insert", _, _ -> xp F.PInsert xs
    | "extend", _, _ -> xp F.PExtend xs
    | "remove", TSet _, _ -> xp F.PSRemove xs
    | "remove", _, _ -> xp F.PRemove xs
    | "discard", _, _ -> xp F.PDiscard xs
    | "update", _, _ -> xp F.PUpdate xs
    | "setdefault", _, _ -> xp F.PSetDefault xs
    | "reverse", _, _ -> xp F.PReverse xs
    | "append", _, _ -> xp F.PAppend xs
    | "contains", _, [ c; v ] -> xp F.PContains [ v; c ]
    | "keys_view", _, _ -> xp F.PKeys xs
    | "values_view", _, _ -> xp F.PValues xs
    | "items_view", _, _ -> xp F.PItems xs
    | "replace", _, [ s; a; b ] -> xp F.PReplace [ s; a; b; F.None_ ]
    | "replace", _, [ s; a; b; n ] -> xp F.PReplace [ s; a; b; n ]
    | "zfill", _, _ -> xp F.PZfill xs
    | "partition", _, [ s; t ] -> xp F.PPartition [ s; t; F.Bool false ]
    | "rpartition", _, [ s; t ] -> xp F.PPartition [ s; t; F.Bool true ]
    | ("ljust" | "rjust" | "center"), _, s :: w :: r ->
      let side = match m with "ljust" -> 0 | "rjust" -> 1 | _ -> 2 in
      xp (F.PJust side) [ s; w; (match r with [ f ] -> f | _ -> str " ") ]
    | "expandtabs", _, [ _ ] -> str_op 7
    | n, TStr, _ -> (
      let n' = if String.length n > 2 && n.[String.length n - 1] = '_' then String.sub n 0 (String.length n - 1) else n in
      match List.assoc_opt n' Runtime.str_ops with
      | Some k when String.length n' > 2 && String.sub n' 0 2 = "is" -> truth (str_op k)
      | Some k -> str_op k
      | None -> outside "the str method %s" n)
    | n, _, _ -> outside "the runtime's method %s" n)
  | CForm -> outside "a built-in the lowering writes"

(* -- statements ----------------------------------------------------------------------- *)

and assign env ctx (v : var) (e : F.expr) : F.stmt =
  if v.vglobal <> None then F.SetGlobal (global env v, e)
  else if v.boxed then F.ExprStmt (xp F.PSetItem [ F.Local (local ctx v); int 0; e ])
  else F.Assign (local ctx v, e)

(* A local the loop statements can count with: the variable's own, or one copied into it. *)
and loop_var env ctx (v : var) =
  if v.vglobal = None && not v.boxed then (local ctx v, [])
  else let t = fresh ctx in (t, [ assign env ctx v (F.Local t) ])

and stmt env ctx (s : stmt) : F.stmt list =
  let pre = ref [] in
  let fin st = stmts_of pre @ st in
  match s.s with
  | Assign (v, x) -> let e = expr env ctx pre x in fin [ assign env ctx v e ]
  | AugLocal (v, op, x) ->
    let cur = read_var env ctx v in
    let e = expr env ctx pre x in
    (match v.vty with
     | TFixed _ -> outside "a fixed-width type"
     | _ ->
       let cur = if pure cur then cur else spill ctx pre cur in
       match in_place ctx v.vty op cur e with
       | Some st -> fin st
       | None -> fin [ assign env ctx v (arith op cur e) ])
  | SetField (o, c, f, x) ->
    let ci = cls_index env c and fi = field_index c f in
    let v = expr env ctx pre x in
    let v = spill ctx pre v in
    let o = expr env ctx pre o in
    fin [ F.SetField (o, ci, fi, v) ]
  | AugField (o, c, f, op, x) ->
    let ci = cls_index env c and fi = field_index c f in
    let o = spill ctx pre (expr env ctx pre o) in
    let cur = F.Field (o, ci, fi) in
    let e = expr env ctx pre x in
    (match in_place ctx f.fty op (spill ctx pre cur) e with
     | Some st -> fin st
     | None -> fin [ F.SetField (o, ci, fi, arith op cur e) ])
  | SetIndex (l, i, x) -> (
    match exprs env ctx pre [ x; l; i ] with
    | [ v; l; i ] ->
      let v = if pure l && pure i then v else spill ctx pre v in
      fin [ F.ExprStmt (xp F.PSetItem [ l; i; v ]) ]
    | _ -> assert false)
  | AugIndex (l0, i, op, x) ->
    let elt = match l0.ty with TList t -> t | TDict (_, t) -> t | _ -> TNone in
    let l = spill ctx pre (expr env ctx pre l0) in
    let i = spill ctx pre (expr env ctx pre i) in
    let e = expr env ctx pre x in
    let cur = xp F.PGetItem [ l; i ] in
    (match elt with
     | TList _ | TSet _ | TDict _ -> (
       let c = spill ctx pre cur in
       match in_place ctx elt op c e with
       | Some st -> fin st
       | None -> fin [ F.ExprStmt (xp F.PSetItem [ l; i; arith op c e ]) ])
     | _ -> fin [ F.ExprStmt (xp F.PSetItem [ l; i; arith op cur e ]) ])
  | Unpack (vs, x) ->
    let t = spill ctx pre (expr env ctx pre x) in
    let n = List.length vs in
    let check = match x.ty with
      | TTuple _ -> []
      | _ ->
        let len = xp F.PLen [ t ] in
        [ F.If (xp (F.PCmp F.Gt0) [ len; int n ], [ raise_ (new_exc "ValueError" [ str (Printf.sprintf "too many values to unpack (expected %d)" n) ]) ], []);
          F.If (xp (F.PCmp F.Lt0) [ len; int n ],
                [ raise_ (new_exc "ValueError" [ F.Format [ str (Printf.sprintf "not enough values to unpack (expected %d, got " n); F.X (F.XShow false, [ len ]); str ")" ] ]) ], []) ] in
    fin (check @ List.mapi (fun k v -> assign env ctx v (xp F.PGetItem [ t; int k ])) vs)
  | ExprStmt x -> let e = expr env ctx pre x in fin (if e = F.None_ then [] else [ F.ExprStmt e ])
  | If (c, a, b) -> let c = cond env ctx pre c in fin [ F.If (c, block env ctx a, block env ctx b) ]
  | While (c, b) ->
    let sub = ref [] in
    let c' = cond env ctx sub c in
    if !sub = [] then [ F.While (c', block env ctx b) ]
    else [ F.While (F.Bool true, stmts_of sub @ [ F.If (c', [], [ F.Break ]) ] @ block env ctx b) ]
  | ForRange (v, a, b, step, body) ->
    let a = expr env ctx pre a in
    let a = spill ctx pre a in
    let b = spill ctx pre (expr env ctx pre b) in
    let i, copy = loop_var env ctx v in
    fin [ F.ForRange (i, a, b, Z.of_int64 step, copy @ block env ctx body) ]
  | ForList (v, x, body) ->
    let e = expr env ctx pre x in
    let lst = match (x.ty, x.e) with
      | TList _, Local v when not (List.mem v.vid ctx.varargs) -> e
      | TList _, (Field _ | Call _ | ListLit _ | Self | Comp _ | Index _) -> e
      | _ -> xp F.PListOf [ e ] in
    let tmp = fresh ctx and k = fresh ctx in
    let i, copy = loop_var env ctx v in
    fin [ F.Assign (tmp, lst); F.Assign (k, int 0); F.ListLoop (i, tmp, k, copy @ block env ctx body) ]
  | ForIter _ -> outside "a for over a generator"
  | Return x -> (
    match x with
    | None -> [ F.Return None ]
    | Some x -> let e = expr env ctx pre x in fin [ F.Return (Some e) ])
  | Break -> [ F.Break ]
  | Continue -> [ F.Continue ]
  | Pass -> []
  | Raise (Some x, _) -> let e = expr env ctx pre x in fin [ raise_ e ]
  | Raise (None, Some v) -> [ raise_ (read_var env ctx v) ]
  | Raise (None, None) -> (
    match ctx.handlers with
    | h :: _ -> [ raise_ (F.Local h) ]
    | [] -> [ raise_ (F.X (F.XCurExc, [])) ])
  | Try (b, hs, o, f) ->
    let handler (h : handler) =
      let hid = fresh ctx in
      let saved = ctx.handlers in
      ctx.handlers <- hid :: saved;
      let bind = match h.hvar with Some v -> [ assign env ctx v (F.Local hid) ] | None -> [] in
      let body = block env ctx h.hbody in
      ctx.handlers <- saved;
      (List.map (exc_of_cls env) h.hclasses, (F.Assign (hid, F.X (F.XCurExc, [])) :: bind) @ body) in
    [ F.Try (block env ctx b, List.map handler hs, block env ctx o, block env ctx f) ]
  | With _ -> outside "a with statement"
  | Yield _ | YieldFrom _ -> outside "a generator"
  | Await _ -> outside "await"
  | SuperInit -> []
  | BaseInit (m, xs, order) ->
    let self = match ctx.self with Some i -> F.Local i | None -> outside "super().__init__ outside a method" in
    let f = init_fn env (canon m.mcls) in
    let call = ordered env ctx pre (fun xs -> F.Call (F.Func f, self :: xs)) xs order None in
    fin [ F.ExprStmt call ]

and block env ctx (ss : stmt list) : F.stmt list = List.concat_map (stmt env ctx) ss

(* The function running a class's __init__ on an object (the object first). *)
and init_fn env (c : cls) =
  match List.find_opt (fun (m : meth) -> m.mname = "__init__") c.methods with
  | Some m -> fidx env (KMeth m)
  | None when c.dataclass && not c.dnoinit -> fidx env (KDcInit c)
  | None -> (
    match c.base with
    | Some b when not b.cbuiltin -> init_fn env (canon b)
    | _ -> outside "a class without __init__ (%s)" c.cname)

(* -- functions -------------------------------------------------------------------------- *)

let new_ctx self = { tbl = Hashtbl.create 16; n = 0; self; handlers = []; varargs = [] }

(* The boxed locals a body assigns that are not parameters: their cells are made on entry. *)
let boxed_locals (params : var list) (body : stmt list) =
  let seen = Hashtbl.create 8 in
  let add (v : var) = if v.boxed && v.vglobal = None && not (List.memq v params) then Hashtbl.replace seen v.vid v in
  let rec in_e (x : expr) = iter_expr (fun (x : expr) -> match x.e with Local v -> add v | Comp (ss, v) -> add v; List.iter in_s ss | _ -> ()) x
  and in_s (s : stmt) =
    iter_stmt (fun (s : stmt) ->
        (match s.s with
         | Assign (v, _) | AugLocal (v, _, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> add v
         | Unpack (vs, _) -> List.iter add vs
         | Try (_, hs, _, _) -> List.iter (fun (h : handler) -> Option.iter add h.hvar) hs
         | _ -> ());
        List.iter in_e (stmt_exprs s)) s in
  List.iter in_s body;
  Hashtbl.fold (fun _ v acc -> v :: acc) seen []

let func_body env ctx ~(caps : var list) (params : var list) (body : stmt list) =
  List.iter (fun v -> ignore (local ctx v)) caps;
  List.iter (fun v -> ignore (local ctx v)) params;
  let nparams = ctx.n in
  let own_boxed = List.filter (fun (v : var) -> v.boxed) params in
  let others = boxed_locals (caps @ params) body in
  List.iter (fun v -> ignore (local ctx v)) others;
  let body = block env ctx body in
  let wrap = List.map (fun (v : var) -> let i = local ctx v in F.Assign (i, F.ListLit (F.TNone, [ F.Local i ]))) own_boxed
             @ List.map (fun (v : var) -> F.Assign (local ctx v, F.ListLit (F.TNone, [ F.None_ ]))) others in
  { F.fparams = List.init nparams (fun _ -> F.TNone); fextra = List.init (ctx.n - nparams) (fun _ -> F.TNone); fret = F.TNone; fbody = wrap @ body }

let generated_body env (m : meth) : F.func =
  let c = canon m.mcls in
  let n = List.length m.msig.params + 1 in
  let fields o = xp F.PTuple (List.map (fun (f : field) -> F.Field (o, cls_index env c, field_index c f)) (List.filter (fun (f : field) -> f.fopts.fcompare) c.dfields)) in
  let ret e = { F.fparams = List.init n (fun _ -> F.TNone); fextra = []; fret = F.TNone; fbody = [ F.Return (Some e) ] } in
  let self = F.Local 0 and other = F.Local 1 in
  match m.mname with
  | "__str__" | "__format__" -> ret (F.X (F.XShow false, [ self ]))
  | "__repr__" -> ret (F.X (F.XShow true, [ self ]))
  | "__eq__" -> ret (xp (F.PCmp F.Eq0) [ self; other ])
  | "__ne__" -> ret (xp (F.PCmp F.NotEq) [ self; other ])
  | "__lt__" -> ret (xp (F.PCmp F.Lt0) [ fields self; fields other ])
  | "__le__" -> ret (xp (F.PCmp F.LtE) [ fields self; fields other ])
  | "__gt__" -> ret (xp (F.PCmp F.Gt0) [ fields self; fields other ])
  | "__ge__" -> ret (xp (F.PCmp F.GtE) [ fields self; fields other ])
  | "__hash__" -> ret (xp F.PHash [ fields self ])
  | n -> outside "the generated method %s" n

let param_vars (sg : signature) = List.map (fun (p : param) -> p.pvar) sg.params
let varargs_of (sg : signature) = List.filter_map (fun (p : param) -> if p.pkind = VarArgs then Some p.pvar.vid else None) sg.params

(* The depth of calls, a global: CPython's RecursionError past its limit. *)
let depth_global env = global env { (Semantic.Check.new_var "$depth" TInt) with vglobal = Some "$" }
let recursion_limit = 1000

let counted env (f : F.func) : F.func =
  let d = depth_global env in
  let dg = F.Global d in
  { f with fbody =
             [ F.SetGlobal (d, xp (F.PBin F.Add) [ dg; int 1 ]);
               F.If (xp (F.PCmp F.Gt0) [ dg; int recursion_limit ],
                     [ F.SetGlobal (d, xp (F.PBin F.Sub) [ dg; int 1 ]);
                       raise_ (new_exc "RecursionError" [ str "maximum recursion depth exceeded" ]) ], []);
               F.Try (f.fbody, [], [], [ F.SetGlobal (d, xp (F.PBin F.Sub) [ dg; int 1 ]) ]) ] }

(* A module's initialisation runs once: an import cycle's second import of it runs nothing. *)
let guarded env (fn : func) (f : F.func) : F.func =
  if fn.name <> "$init" then f
  else
    let g = global env { (Semantic.Check.new_var ("$init_" ^ fn.fmod) TBool) with vglobal = Some "$" } in
    env.guards <- (fn.fmod, g) :: env.guards;
    { f with fbody = F.If (F.Global g, [ F.Return None ], []) :: F.SetGlobal (g, F.Bool true) :: f.fbody }

let rec translate env (k : key) : F.func =
  match k with
  | KFunc f -> counted env (guarded env f (translate_plain env k))
  | KMeth _ | KDcInit _ -> counted env (translate_plain env k)
  | _ -> translate_plain env k

and translate_plain env (k : key) : F.func =
  match k with
  | KFunc f ->
    if f.generator <> None then outside "a generator";
    if f.extern <> None then outside "a host function";
    let ctx = new_ctx (if f.captures_self <> None then Some 0 else None) in
    if f.captures_self <> None then ignore (fresh ctx);
    ctx.varargs <- varargs_of f.fsig;
    func_body env ctx ~caps:f.captures (param_vars f.fsig) f.body
  | KMeth m when generated m -> generated_body env m
  | KMeth m ->
    if m.mhost <> None then outside "a host method";
    let ctx = new_ctx (Some 0) in
    ignore (fresh ctx);
    ctx.varargs <- varargs_of m.msig;
    func_body env ctx ~caps:[] (param_vars m.msig) m.mbody
  | KInvoke m ->
    let n = List.length m.msig.params + 1 in
    { F.fparams = List.init n (fun _ -> F.TNone); fextra = []; fret = F.TNone;
      fbody = [ F.Return (Some (F.X (F.XInvoke (mname env m.mname), List.init n (fun i -> F.Local i)))) ] }
  | KDataRepr c ->
    let ctx = new_ctx (Some 0) in
    ignore (fresh ctx);
    let pre = ref [] in
    let data = List.find (fun (k : cls) -> k.dataclass && k.drepr) (user_mro c) in
    let shown = List.filter (fun (f : field) -> List.exists (fun (g : field) -> g.fname = f.fname && g.fopts.frepr) data.dfields) (layout c) in
    let parts = List.concat (List.mapi (fun i (f : field) ->
        let v = if may_be_unset c f then checked_field env ctx pre (F.Local 0) c f else F.Field (F.Local 0, cls_index env c, field_index c f) in
        (if i > 0 then [ str ", " ] else []) @ [ str (f.fname ^ "="); F.X (F.XShow true, [ v ]) ]) shown) in
    let body = stmts_of pre @ [ F.Return (Some (F.Format ((xp F.PTypeName [ F.Local 0 ] :: str "(" :: parts) @ [ str ")" ]))) ] in
    { F.fparams = [ F.TNone ]; fextra = List.init (ctx.n - 1) (fun _ -> F.TNone); fret = F.TNone; fbody = body }
  | KDataEq c ->
    let ctx = new_ctx (Some 0) in
    ignore (fresh ctx);
    ignore (fresh ctx);
    let pre = ref [] in
    let data = List.find (fun (k : cls) -> k.dataclass && k.deq) (user_mro c) in
    let compared = List.filter (fun (f : field) -> List.exists (fun (g : field) -> g.fname = f.fname && g.fopts.fcompare) data.dfields) (layout c) in
    let read o (f : field) = if may_be_unset c f then checked_field env ctx pre o c f else F.Field (o, cls_index env c, field_index c f) in
    let a = List.map (read (F.Local 0)) compared in
    let b = List.map (read (F.Local 1)) compared in
    let same = xp (F.PCmp F.Eq0) [ xp F.PTypeName [ F.Local 0 ]; xp F.PTypeName [ F.Local 1 ] ] in
    { F.fparams = [ F.TNone; F.TNone ]; fextra = List.init (ctx.n - 2) (fun _ -> F.TNone); fret = F.TNone;
      fbody = [ F.If (same, stmts_of pre @ [ F.Return (Some (xp (F.PCmp F.Eq0) [ xp F.PTuple a; xp F.PTuple b ])) ],
                      [ F.Return (Some (xp F.PIs [ F.Local 0; F.Local 1 ])) ]) ] }
  | KDefault n ->
    let e = if n = "__eq__" then xp (F.PCmp F.Eq0) [ F.Local 0; F.Local 1 ]
      else xp F.PNot [ F.X (F.XInvoke (mname env "__eq__"), [ F.Local 0; F.Local 1 ]) ] in
    { F.fparams = [ F.TNone; F.TNone ]; fextra = []; fret = F.TNone; fbody = [ F.Return (Some e) ] }
  | KPerm (f, perm) ->
    (* called with the arguments in the order given: calls f with them in parameter order *)
    let n = List.length perm in
    let args = List.init n (fun i -> F.Local (Option.get (index_of ( = ) i perm))) in
    { F.fparams = List.init n (fun _ -> F.TNone); fextra = []; fret = F.TNone; fbody = [ F.Return (Some (F.Call (F.Func f, args))) ] }
  | KCtor (c, n) ->
    let ci = cls_index env c in
    let nf = List.length (layout c) + field_offset c in
    let off = field_offset c in
    let lay = Array.of_list (layout c) in
    let fields = List.init nf (fun i ->
        if i < off then xp F.PTuple []
        else if may_be_unset c lay.(i - off) then unset_mark else F.None_) in
    let self = n in
    let args = List.init n (fun i -> F.Local i) in
    let init =
      match (try Some (init_fn env c) with Outside _ -> None) with
      | Some f -> [ F.ExprStmt (F.Call (F.Func f, F.Local self :: args)) ]
      | None when is_exc_class c -> [ F.ExprStmt (xp F.PSetArgs [ F.Local self; xp F.PTuple args ]) ]
      | None -> if n = 0 then [] else outside "a class without __init__ called with arguments (%s)" c.cname in
    { F.fparams = List.init n (fun _ -> F.TNone); fextra = [ F.TNone ]; fret = F.TNone;
      fbody = (F.Assign (self, F.Call (F.Ctor (ci, 0), fields)) :: init) @ [ F.Return (Some (F.Local self)) ] }
  | KDcInit c ->
    let ctx = new_ctx (Some 0) in
    ignore (fresh ctx);
    let params = Semantic.Decl.dc_init_params c in
    let pvars = List.map (fun (p : param) -> (p.pname, fresh ctx)) params in
    let ci = cls_index env c in
    let stores = List.concat_map (fun (f : field) ->
        if f.fopts.finitvar then []
        else match List.assoc_opt f.fname pvars with
          | Some i when f.fopts.finit -> [ F.SetField (F.Local 0, ci, field_index c f, F.Local i) ]
          | _ ->
            let d = match f.fopts.ffactory_x with Some x -> Some x | None -> f.fdefault in
            match d with
            | Some d ->
              let pre = ref [] in
              let e = expr env ctx pre d in
              stmts_of pre @ [ F.SetField (F.Local 0, ci, field_index c f, e) ]
            | None -> []) c.dfields in
    let nparams = List.length pvars + 1 in
    let post = match find_method c "__post_init__" with
      | Some m ->
        let initvars = List.filter_map (fun (f : field) -> if f.fopts.finitvar then Option.map (fun i -> F.Local i) (List.assoc_opt f.fname pvars) else None) c.dfields in
        [ F.ExprStmt (F.X (F.XInvoke (mname env m.mname), F.Local 0 :: initvars)) ]
      | None -> [] in
    { F.fparams = List.init nparams (fun _ -> F.TNone); fextra = List.init (ctx.n - nparams) (fun _ -> F.TNone); fret = F.TNone; fbody = stores @ post }

(* -- the program ---------------------------------------------------------------------- *)

let meta env (c : cls) : F.cmeta =
  let mro = user_mro c in
  (* the methods along the mro, the class's own last (overriding) *)
  let vt = Hashtbl.create 8 in
  List.iter (fun (k : cls) ->
      List.iter (fun (m : meth) ->
          if m.mhost = None && m.mname <> "__init__" && not (generated m) && m.mmono = [] then Hashtbl.replace vt (mname env m.mname) (fidx env (KMeth m))) k.methods;
      (* a dataclass's generated __repr__ replaces an inherited one *)
      if k.dataclass && k.drepr && not (List.exists (fun (m : meth) -> m.mname = "__repr__") k.methods) then Hashtbl.remove vt 1) (List.rev mro);
  if hierarchy_unset c then begin
    if not (Hashtbl.mem vt 1) && List.exists (fun (k : cls) -> k.dataclass && k.drepr) mro then Hashtbl.replace vt 1 (fidx env (KDataRepr c));
    let eqn = mname env "__eq__" in
    if not (Hashtbl.mem vt eqn) && List.exists (fun (k : cls) -> k.dataclass && k.deq) mro then Hashtbl.replace vt eqn (fidx env (KDataEq c))
  end;
  List.iter (fun n -> let k = mname env n in if not (Hashtbl.mem vt k) then Hashtbl.replace vt k (fidx env (KDefault n))) [ "__eq__"; "__ne__" ];
  let xbase = match builtin_base c with Some b -> Some (xb b.cname) | None -> None in
  (* the nearest dataclass making the repr: the fields it shows *)
  let data = List.find_opt (fun (k : cls) -> k.dataclass && k.drepr) mro in
  let shown (f : field) = match data with
    | Some d -> List.exists (fun (g : field) -> g.fname = f.fname && g.fopts.frepr) d.dfields
    | None -> false in
  { F.m_name = cps c.cname;
    m_fields = List.map (fun (f : field) -> if shown f then cps f.fname else []) (layout c);
    m_data = data <> None;
    m_mro = List.map (cls_index env) mro;
    m_xbase = xbase;
    m_vt = Hashtbl.fold (fun k v acc -> (k, v) :: acc) vt [] }

(* -- a dump of the translation (SNAKEHEAD_INTERP_DUMP), for debugging ------------------- *)

let rec dump_e (e : F.expr) : string =
  let l es = String.concat ", " (List.map dump_e es) in
  match e with
  | F.Int n -> Z.to_string n
  | F.Bool b -> string_of_bool b
  | F.None_ -> "None"
  | F.Local i -> Printf.sprintf "l%d" i
  | F.Global g -> Printf.sprintf "g%d" g
  | F.Str s -> Printf.sprintf "%S" (Runtime.utf_8 s)
  | F.Call (F.Func f, es) -> Printf.sprintf "f%d(%s)" f (l es)
  | F.Call (F.Ctor (c, _), es) -> Printf.sprintf "C%d(%s)" c (l es)
  | F.Field (o, _, i) -> Printf.sprintf "%s.%d" (dump_e o) i
  | F.And (a, b) -> Printf.sprintf "(%s and %s)" (dump_e a) (dump_e b)
  | F.Or (a, b) -> Printf.sprintf "(%s or %s)" (dump_e a) (dump_e b)
  | F.IfExp (c, a, b) -> Printf.sprintf "(%s if %s else %s)" (dump_e a) (dump_e c) (dump_e b)
  | F.ListLit (_, es) -> Printf.sprintf "[%s]" (l es)
  | F.Format es -> Printf.sprintf "fmt(%s)" (l es)
  | F.X (op, es) ->
    let o = match op with
      | F.XFloat f -> string_of_float f | F.XPrim _ -> "prim" | F.XInvoke m -> Printf.sprintf "invoke%d" m
      | F.XCurExc -> "curexc" | F.XFn f -> Printf.sprintf "fn%d" f | F.XCallV -> "callv"
      | F.XShow r -> if r then "repr" else "str" | F.XRaise -> "raise" | F.XExc _ -> "exc" in
    Printf.sprintf "%s(%s)" o (l es)
  | _ -> "?"

let rec dump_s ind (s : F.stmt) : string =
  let b ss = String.concat "" (List.map (dump_s (ind ^ "  ")) ss) in
  let line x = ind ^ x ^ "
" in
  match s with
  | F.Assign (i, e) -> line (Printf.sprintf "l%d = %s" i (dump_e e))
  | F.SetField (o, _, i, e) -> line (Printf.sprintf "%s.%d = %s" (dump_e o) i (dump_e e))
  | F.ExprStmt e -> line (dump_e e)
  | F.If (c, a, e) -> line ("if " ^ dump_e c) ^ b a ^ line "else" ^ b e
  | F.While (c, a) -> line ("while " ^ dump_e c) ^ b a
  | F.ForRange (i, a, c, st, body) -> line (Printf.sprintf "for l%d in range(%s, %s, %s)" i (dump_e a) (dump_e c) (Z.to_string st)) ^ b body
  | F.ListLoop (x, t, k, body) -> line (Printf.sprintf "for l%d in l%d (l%d)" x t k) ^ b body
  | F.SetGlobal (g, e) -> line (Printf.sprintf "g%d = %s" g (dump_e e))
  | F.Print es -> line ("print " ^ String.concat ", " (List.map dump_e es))
  | F.Return e -> line ("return " ^ (match e with Some e -> dump_e e | None -> ""))
  | F.Try (body, hs, o, f) -> line "try" ^ b body ^ String.concat "" (List.map (fun (_, h) -> line "except" ^ b h) hs) ^ line "else" ^ b o ^ line "finally" ^ b f
  | F.Break -> line "break" | F.Continue -> line "continue" | F.Pass -> line "pass"
  | F.Raise _ -> line "raise const"
  | F.SetIndex _ -> line "setindex"

type outcome = Finished | Raised of string * int  (* the exception's text (stderr) and the exit status *) | Not_run of string

let run (p : program) : string * outcome =
  let buf = Buffer.create 256 in
  let result =
    try
      let entry = match List.find_opt (fun (f : func) -> f.name = "$start") (program_funcs p) with
        | Some f -> Some f
        | None -> p.root.main in
      let imports_snakehead (m : module_) =
        List.exists (fun l -> let l = String.trim l in
                      String.starts_with ~prefix:"from snakehead" l || String.starts_with ~prefix:"import snakehead" l)
          (String.split_on_char '
' m.source) in
      match entry with
      | _ when List.exists imports_snakehead p.modules -> Not_run "the program imports snakehead, which CPython does not have"
      | None -> Not_run "the program has nothing to run"
      | Some main ->
        let classes = List.filter (fun (c : cls) -> not c.cbuiltin && c.chost = None && c.origin = None) (program_classes p) in
        let env = { classes; guards = []; keys = []; funcs = []; todo = []; next = 0; globals = Hashtbl.create 16; mnames = Hashtbl.create 16 } in
        ignore (mname env "__str__");
        ignore (mname env "__repr__");
        let start = fidx env (KFunc main) in
        let metas = List.map (meta env) classes in
        let rec drain () =
          match env.todo with
          | [] -> ()
          | (k, i) :: r ->
            env.todo <- r;
            env.funcs <- (i, translate env k) :: env.funcs;
            drain () in
        drain ();
        (* the entry: the depth and the initialisations' flags set, then the start *)
        let d = depth_global env in
        let entry = env.next in
        env.next <- entry + 1;
        env.funcs <- (entry, { F.fparams = []; fextra = []; fret = F.TNone;
                               fbody = F.SetGlobal (d, int 0) :: List.map (fun (_, g) -> F.SetGlobal (g, F.Bool false)) env.guards
                                       @ [ F.ExprStmt (F.Call (F.Func start, [])) ] }) :: env.funcs;
        let fp = { F.classes = List.map (fun (c : cls) -> List.init (List.length (layout c) + field_offset c) (fun _ -> F.TNone)) classes;
                   funcs = List.init env.next (fun i -> List.assoc i env.funcs); meta = metas; rt = Runtime.runtime } in
        if Sys.getenv_opt "SNAKEHEAD_INTERP_DUMP" <> None then
          List.iteri (fun i (f : F.func) ->
              prerr_string (Printf.sprintf "f%d(%d params, %d locals):
%s" i (List.length f.fparams) (List.length f.fextra)
                              (String.concat "" (List.map (dump_s "  ") f.fbody)))) fp.funcs;
        let printed (h : F.heap) =
          List.iter (fun vs -> List.iter (fun v -> match F.text v with Some s -> Buffer.add_string buf (Runtime.utf_8 s) | None -> ()) vs) (List.rev h.out) in
        (match F.call fp max_int entry [] F.empty_heap with
         | F.Ok (_, h) -> printed h; Finished
         | F.Exn (x, h) ->
           printed h;
           let v, h = F.exc_value x h in
           let name = Runtime.utf_8 (F.type_name fp h v) in
           let text = match F.show fp max_int false v h with F.Ok (s, _) -> Runtime.utf_8 s | _ -> "" in
           let mro = F.exc_mro x in
           if List.exists (fun e -> e = xb "KeyboardInterrupt") mro then
             Raised ("Traceback (most recent call last):
" ^ name ^ (if text = "" then "" else ": " ^ text),
                     if Sys.win32 then 0xC000013A else 130)
           else if name = "SystemExit" then
             let args = match F.exc_args h v with Some a -> a | None -> [] in
             (match args with
              | [] | [ F.VNone ] -> Raised ("", 0)
              | [ F.VInt n ] -> Raised ("", Z.to_int n)
              | [ F.VBool b ] -> Raised ("", if b then 1 else 0)
              | _ -> Raised (text, 1))
           else Raised ("Traceback (most recent call last):\n" ^ name ^ (if text = "" then "" else ": " ^ text), 1)
         | F.Timeout -> Not_run "out of fuel"
         | F.Stuck -> Not_run "stuck: the interpreter met a value it cannot use here")
    with Outside why -> Not_run why in
  (Buffer.contents buf, result)
