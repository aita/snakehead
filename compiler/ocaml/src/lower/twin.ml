(* SPDX-License-Identifier: MIT *)
(* The quick way through a small function of dynamic code, before its body (docs/design/quick-functions.md).

       def dot(self, other):
           return self.x * other.x + self.y * other.y + self.z * other.z

   The quick way computes what the function gives on machine ints and doubles, with the bodies of the functions and methods it calls in
   place, and the objects they make and drop as the values of their fields. It is no proof of anything: it tests all that it takes
   for granted (a value's class, an int that is small, a divisor that is not 0), and where a test fails it leaves, and the function's own body
   runs from its start.

   Lemma (nothing is done before the last test). What the quick way does before its end is to read and to compute in locals of its own; what it
   is to store waits (the [stores]), and is stored after the last test, right before it returns. So where it leaves, nothing has happened, and the
   body gives its own value, exception and traceback. No code of the program's runs in it, no collection and no other thread's: what
   was read once holds to the end.

   A way of the function that is not of this kind (a print, a raise, a call of what is unknown) is where it leaves, too. Not in a
   program with threads, whose fields other threads may change. *)

open Hir
module C = Cppgen.Cpp
module A = Syntax.Ast
open Cnames
open Lctx

(* The function, or this way of it, has no quick one *)
exception No

(* ... whatever its other ways are *)
exception Large

type value =
  | Num of C.expr   (* a small int, as a std::int64_t *)
  | Flo of C.expr
  | Real of C.expr   (* a number of that value, which is an int perhaps: it is computed with, and never given *)
  | Boo of C.expr
  | Nil
  | Ref of { at : C.expr; cls : cls; exact : bool }   (* an object, of just this class or one below too *)
  | Opt of C.expr * cls   (* ... or None *)
  | Class of cls   (* a class, as the receiver of its class methods *)
  | Dyn of C.expr   (* an Any not looked at yet *)
  | Made of int * cls   (* an object made here: its fields are in [heap] *)
  | Tup of value list
  | Omitted   (* an argument left out *)
  | As_is of C.expr * ty   (* a value of another type, passed on *)

type store = { obj : C.expr; owner : cls; fld : field; what : value }

type env = {
  self : value option;
  vars : (int * value) list;
  heap : (int * (string * value) list) list;
  doubles : (C.expr * C.expr) list;   (* Anys whose value was read as a double *)
  facts : (C.expr * value) list;   (* fields read, and Anys whose class or kind was tested *)
  stores : store list;   (* the last first *)
  puts : C.stmt list;   (* what a round is to put in lists (rounds): the last first *)
  counted : int;   (* the activations that count, around this one *)
  nested : int;
  cost : int;   (* what this way has cost so far *)
  leave : C.stmt list;   (* to the function's own body *)
  looping : bool;
  ret : env -> value -> C.stmt list;
  next : (env -> C.stmt list) option;   (* a loop's: the round's end, and out of it *)
  out : (env -> C.stmt list) option;
}

type st = {
  fx : fctx;
  mine : module_;
  ints : bool;   (* every number that is not known is taken as a small int (rounds) *)
  puts_wait : bool;   (* a round of [rounds] puts items in lists, and sets fields *)
  floats : bool;   (* two Anys that are added are floats, or one of them; else of any kind *)
  reals : bool;   (* ... or neither, where only the sum's value matters: Real *)
  global : expr -> C.expr option;
  outer : expr -> (C.expr * bool) option;   (* a local of the function around, whether it is a std::int64_t: for an expression's quick way *)
  most : int;
  mutable total : int;
  mutable depth : int;
  mutable ends : int;   (* the ways that come to an end *)
  mutable worth : bool;   (* it saves something: an operation on an Any, a call *)
  mutable numbers : bool;   (* arithmetic on two Anys *)
  mutable makes : bool;
  mutable ids : int;
  mutable ending : bool;
  mutable placed : int list;   (* the objects made that this end has made: each once *)
}

let most_total = 400
let most_nested = 7
(* The most that a way which leaves may have cost before *)
let most_lost = 30

let id s = C.Id s
let rt f = id ("snakehead::" ^ f)
let dyn f xs = C.Call (id ("snakehead::dyn::" ^ f), xs)
let line s = C.s s

let tick st env n =
  st.total <- st.total + n;
  if st.total > st.most then raise Large;
  { env with cost = env.cost + n }

(* A local of the quick way's *)
let hold st env ty stem (c : C.expr) k =
  let env = tick st env 1 in
  let n = fresh st.fx stem in
  let rest = k env (id n) in
  line (C.Decl ("const " ^ ty, n, C.Eq c)) :: rest

let pointer st env k stem c next =
  let env = tick st env 1 in
  let n = fresh st.fx stem in
  let rest = next env (id n) in
  line (C.Decl (cls_cpp k ^ "* const", n, C.Eq c)) :: rest

(* It leaves where [bad] *)
let test st env (bad : C.expr) k =
  let env = tick st env 1 in
  let rest = k env in
  (match env.leave with [ one ] -> line (C.Check (bad, one)) | several -> line (C.If (bad, several, []))) :: rest

(* What a function of the runtime's gives in its last argument, where it can *)
let given st env ty zero stem f args k =
  let n = fresh st.fx stem in
  let rest = test st env (C.Un ("!", C.Call (f, args @ [ id n ]))) (fun env -> k env (id n)) in
  line (C.Decl (ty, n, C.Eq (id zero))) :: rest

let int_given st env stem f args k = given st env "std::int64_t" "0" stem f args (fun env c -> k env (Num c))
let float_given st env stem f args k = given st env "double" "0.0" stem f args (fun env c -> k env (Flo c))
let bool_given st env stem f args k = given st env "bool" "false" stem f args (fun env c -> k env (Boo c))
let any_given st env stem f args k = given st env "snakehead::Any" "{}" stem f args (fun env c -> k env (Dyn c))

let float_of st env stem c k = hold st env "double" stem c (fun env c -> k env (Flo c))

let is_const = function C.Id s -> s <> "" && ((s.[0] >= '0' && s.[0] <= '9') || s.[0] = '-') | _ -> false

(* The ways of a test: one that has no quick end leaves, where not much was done for it *)
let way env f = match f () with
  | b -> Some b
  | exception No when env.cost <= most_lost && not env.looping -> None

(* It leaves here, whatever the values: where the program raises *)
let leaves env = if env.cost <= most_lost || env.looping then env.leave else raise No

let rec either st env (c : C.expr) ~yes ~no =
  match c with
  | C.Id "true" -> yes env
  | C.Id "false" -> no env
  | C.Un ("!", c) -> either st env c ~yes:no ~no:yes
  | _ -> match List.assoc_opt c env.facts with
  | Some (Boo (C.Id "true")) -> yes env
  | Some (Boo (C.Id "false")) -> no env
  | _ ->
    let env = tick st env 1 in
    let so b does env = does { env with facts = (c, Boo (id (string_of_bool b))) :: env.facts } in
    let yes = so true yes and no = so false no in
    match way env (fun () -> yes env), way env (fun () -> no env) with
    | None, None -> raise No
    | Some a, Some b -> line (C.If (c, a, [])) :: b
    | Some a, None -> line (C.If (c, a, [])) :: env.leave
    | None, Some b -> (match env.leave with [ one ] -> line (C.Check (c, one)) | several -> line (C.If (c, several, []))) :: b

let negated (c : C.expr) = match c with
  | C.Id "true" -> C.Id "false" | C.Id "false" -> C.Id "true"
  | C.Un ("!", c) -> c
  | C.Bin ("==", a, b) -> C.Bin ("!=", a, b)
  | C.Bin ("!=", a, b) -> C.Bin ("==", a, b)
  | c -> C.Un ("!", c)

let plain_class (c : cls) =
  c.ckind = CKPlain && not c.value && c.chost = None && not c.cbuiltin && c.tparams = [] && c.targs = [] && c.origin = None && not (is_protocol c)

(* A class that this module's C++ may name *)
let named st (c : cls) =
  if not (plain_class c && (c.cmod = st.mine.mod_name || (List.mem c.cmod st.mine.imports && not (Syntax.Ast_walk.is_private c.cname)))) then raise No

let rec above (c : cls) = match c.base with Some b -> b :: above b | None -> []
let rec below (c : cls) = List.concat_map (fun (d : cls) -> d :: below d) c.subclasses

let object_ (c : cls) at = Ref { at; cls = c; exact = c.subclasses = [] }

(* A list is read, or how long it is: not after what this round is to put in one, by whatever name *)
let reads_lists env = if env.puts <> [] then raise No
(* ... or its length alone, which an item put in place of another leaves as it is *)
let asks_length env = if List.exists (fun (s : C.stmt) -> match s.C.st with C.ExprS (C.Call (C.Id "snakehead::dyn::quick_put", _)) -> false | _ -> true) env.puts then raise No

let known env v = match v with
  | Dyn c -> Option.value (List.assoc_opt c env.facts) ~default:v
  | v -> v
let learn env c v = { env with facts = (c, v) :: env.facts }

(* The C++ value [c] of the type [t] *)
let rec of_type st env stem (t : ty) (c : C.expr) k =
  match t with
  | TAny -> hold st env "snakehead::Any" stem c (fun env c -> k env (Dyn c))
  | TInt -> int_given st env stem (rt "quick_int") [ c ] k
  | TFloat -> float_of st env stem c k
  | TBool -> hold st env "bool" stem c (fun env c -> k env (Boo c))
  | TNone -> k env Nil
  | TClass q when plain_class q -> named st q; pointer st env q stem c (fun env c -> k env (object_ q c))
  | TOptional (TClass q) when plain_class q -> named st q; pointer st env q stem c (fun env c -> k env (Opt (c, q)))
  | TTuple ts when List.length ts <= 4 ->
    let rec parts env i ts done_ = match ts with
      | [] -> k env (Tup (List.rev done_))
      | t :: ts -> of_type st env stem t (C.Call (id (Printf.sprintf "std::get<%d>" i), [ c ])) (fun env v -> parts env (i + 1) ts (v :: done_)) in
    parts env 0 ts []
  | TStr | TBytes | TList _ -> hold st env (cty t) stem c (fun env c -> k env (As_is (c, t)))
  | _ -> raise No

(* A str, where [c] is a literal of C++ *)
let text (c : C.expr) = match c with C.Id s when s <> "" && (match s.[0] with 'a' .. 'z' | 'A' .. 'Z' | '_' -> String.contains s '"' && not (String.contains s '(') | _ -> true) -> C.Call (rt "str", [ c ]) | _ -> c

(* The value as an Any *)
let rec any st env (v : value) : C.expr =
  let box c = C.Call (rt "box", [ c ]) in
  match v with
  | Dyn c -> c
  | Num c -> box (C.Call (rt "Int", [ c ]))
  | Flo c | Boo c -> box c
  | Nil -> C.Call (rt "Any", [])
  | Ref { at; _ } -> box at
  | Opt (c, _) -> box c
  | As_is (c, TStr) -> box (text c)
  | As_is (c, (TBytes | TList TAny)) -> box c
  | Made (i, c) -> box (made st env i c)
  | Tup vs ->
    if not st.ending then raise No;
    st.makes <- true;
    box (C.Braced (Some (cty (TTuple (List.map (fun _ -> TAny) vs))), List.map (any st env) vs))
  | Omitted -> C.Call (id "snakehead::dyn::omitted_value", [])
  | Class _ | As_is _ | Real _ -> raise No

(* An object made here, at last: only at the very end. Its fields are set as its __init__ sets them; nothing it refers to needs a root, as
   nothing is collected before the function returns *)
and made st env i (c : cls) : C.expr =
  if List.mem i st.placed || not st.ending then raise No;
  st.placed <- i :: st.placed;
  st.makes <- true;
  let values = List.assoc i env.heap in
  let fields = List.concat_map (fun (k : cls) -> k.fields) (List.rev (c :: above c)) in
  if List.exists (fun (k : cls) -> k.maybe_unset <> []) (c :: above c) || List.length fields <> List.length values then raise No;
  let args = List.map (fun (f : field) -> match List.assoc_opt f.fname values with
      | Some (Num n) when f.fty = TInt && Semantic.Field_ranges.is_machine c f -> n
      | Some v -> as_type st env f.fty v
      | None -> raise No) fields in
  C.Call (id (Printf.sprintf "snakehead::quick_made<%s, %s>" (cls_cpp c)
                (String.concat ", " (List.map (fun (f : field) -> Printf.sprintf "&%s::%s" (cls_cpp c) (Semantic.Names.cpp f.fname)) fields))), args)

(* ... as a C++ value of the type [t] *)
and as_type st env (t : ty) (v : value) : C.expr =
  match t, v with
  | TAny, v -> any st env v
  | TInt, Num c -> C.Call (rt "Int", [ c ])
  | TFloat, Flo c -> c
  | TBool, Boo c -> c
  | TClass k, Ref { at; cls; _ } when k == cls || List.memq k (above cls) -> at
  | TOptional (TClass k), Ref { at; cls; _ } when k == cls || List.memq k (above cls) -> at
  | TOptional (TClass k), Opt (at, cls) when k == cls || List.memq k (above cls) -> at
  | TOptional (TClass _), Nil -> id "nullptr"
  | (TClass k | TOptional (TClass k)), Made (i, cls) when k == cls || List.memq k (above cls) -> made st env i cls
  | TTuple ts, Tup vs when List.length ts = List.length vs -> C.Braced (Some (cty t), List.map2 (as_type st env) ts vs)
  | TStr, As_is (c, TStr) -> text c
  | t, As_is (c, u) when equal_ty t u -> c
  | _ -> raise No

(* -- numbers ---------------------------------------------------------------------- *)

let sign = function A.Add -> "+" | A.Sub -> "-" | A.Mult -> "*" | _ -> raise No
let verb = function A.Add -> "quick_add" | A.Sub -> "quick_sub" | A.Mult -> "quick_mul" | _ -> raise No
(* the operations of ints alone *)
let whole = function A.FloorDiv -> Some "quick_floordiv" | A.Mod -> Some "quick_mod" | A.LShift -> Some "quick_lshift" | A.RShift -> Some "quick_rshift" | _ -> None
let bits = function A.BitAnd -> Some "&" | A.BitOr -> Some "|" | A.BitXor -> Some "^" | _ -> None

let as_double st env (v : value) k =
  match v with
  | Flo c | Real c -> k env c
  | Num c when is_const c -> k env (C.Call (id "static_cast<double>", [ c ]))
  | Num c -> given st env "double" "0.0" "real" (id "snakehead::dyn::quick_exact") [ c ] k
  | Dyn c -> (match List.assoc_opt c env.doubles with
      | Some d -> k env d
      | None -> given st env "double" "0.0" "real" (id "snakehead::dyn::quick_real") [ c ] (fun env d -> k { env with doubles = (c, d) :: env.doubles } d))
  | _ -> raise No

let is_number = function Num _ | Flo _ | Real _ | Dyn _ -> true | _ -> false

let rec arith st env (op : A.binop) (a : value) (b : value) k =
  let a = known env a and b = known env b in
  if not (is_number a && is_number b) then raise No;
  match op, a, b with
  | A.Div, _, _ ->
    as_double st env a (fun env a -> as_double st env b (fun env b ->
        let divide env = float_of st env "ratio" (C.Bin ("/", a, b)) k in
        test st env (C.Bin ("==", b, id "0.0")) divide))
  (* x ** 2 *)
  | A.Pow, v, Num (C.Id ("2" | "std::int64_t{2}")) ->
    need "cmath";
    let square env c = float_of st env "square" (C.Call (rt "squared", [ c ])) (fun env v -> match v with
        | Flo r -> test st env (C.Un ("!", dyn "quick_finite" [ r ])) (fun env -> k env v)
        | _ -> raise No) in
    (match v with
     | Flo c -> square env c
     | Num c -> int_given st env "n" (rt "quick_mul") [ c; c ] k
     | Dyn c when st.floats ->
       st.numbers <- true;
       float_given st env "real" (id "snakehead::dyn::quick_float") [ c ] (fun env v -> match v with Flo d -> square (learn env c v) d | _ -> raise No)
     | Dyn c -> st.numbers <- true; any_given st env "square" (id "snakehead::dyn::quick_square") [ c ] k
     | _ -> raise No)
  | _, Num a, Num b when whole op <> None -> int_given st env "n" (rt (Option.get (whole op))) [ a; b ] k
  | _, Num a, Num b when bits op <> None -> hold st env "std::int64_t" "n" (C.Bin (Option.get (bits op), a, b)) (fun env c -> k env (Num c))
  | _, (Num _ | Dyn _), (Num _ | Dyn _) when whole op <> None || bits op <> None ->
    let int env v next = match v with
      | Dyn c -> int_given st env "n" (id "snakehead::dyn::quick_small") [ c ] (fun env v -> next (learn env c v) v)
      | v -> next env v in
    int env a (fun env a -> int env b (fun env b -> arith st env op a b k))
  | (A.Add | A.Sub | A.Mult), Num a, Num b -> int_given st env "n" (rt (verb op)) [ a; b ] k
  (* (exact in doubles where they are ints, as every int on the way is: quick_real; an int's 0 has no sign) *)
  | (A.Add | A.Sub | A.Mult), (Dyn _ | Num _ | Real _), (Dyn _ | Num _ | Real _) when st.reals ->
    st.numbers <- true;
    as_double st env a (fun env x -> as_double st env b (fun env y ->
        hold st env "double" "real" (C.Bin (sign op, x, y)) (fun env c ->
            test st env (C.Un ("!", dyn (if op = A.Mult then "quick_product" else "quick_sum") [ c ])) (fun env -> k env (Real c)))))
  | (A.Add | A.Sub | A.Mult), Dyn x, Dyn y when st.floats ->
    st.numbers <- true;
    let p = fresh st.fx "left" and q = fresh st.fx "right" in
    let rest = test st env (C.Un ("!", dyn "quick_floats" [ x; y; id p; id q ])) (fun env -> float_of st env "real" (C.Bin (sign op, id p, id q)) k) in
    line (C.Decl ("double", p, C.Eq (id "0.0"))) :: line (C.Decl ("double", q, C.Eq (id "0.0"))) :: rest
  | (A.Add | A.Sub | A.Mult), Dyn x, Num y when st.floats ->
    st.numbers <- true;
    float_given st env "real" (id "snakehead::dyn::quick_float") [ x ] (fun env v ->
        as_double st (learn env x v) (Num y) (fun env y -> match v with Flo p -> float_of st env "real" (C.Bin (sign op, p, y)) k | _ -> raise No))
  | (A.Add | A.Sub | A.Mult), Num x, Dyn y when st.floats ->
    st.numbers <- true;
    float_given st env "real" (id "snakehead::dyn::quick_float") [ y ] (fun env v ->
        as_double st (learn env y v) (Num x) (fun env x -> match v with Flo q -> float_of st env "real" (C.Bin (sign op, x, q)) k | _ -> raise No))
  | (A.Add | A.Sub | A.Mult), (Dyn _ | Num _), (Dyn _ | Num _) when st.ints ->
    st.numbers <- true;
    let int env v next = match v with
      | Dyn c -> int_given st env "n" (id "snakehead::dyn::quick_small") [ c ] (fun env v -> next (learn env c v) v)
      | v -> next env v in
    int env a (fun env a -> int env b (fun env b -> arith st env op a b k))
  | (A.Add | A.Sub | A.Mult), (Dyn _ | Num _), (Dyn _ | Num _) ->
    st.numbers <- true;
    any_given st env "sum" (id ("snakehead::dyn::" ^ verb op)) [ any st env a; any st env b ] k
  | (A.Add | A.Sub | A.Mult), _, _ ->
    as_double st env a (fun env a -> as_double st env b (fun env b -> float_of st env "real" (C.Bin (sign op, a, b)) k))
  | _ -> raise No

let symbol = function A.Lt -> "<" | A.LtE -> "<=" | A.Gt -> ">" | A.GtE -> ">=" | A.Eq -> "==" | A.NotEq -> "!=" | _ -> raise No

(* no __eq__ of its own: an object of it is equal to itself alone *)
let plain_equality (c : cls) =
  List.for_all (fun (k : cls) -> plain_class k && not k.dataclass && Known_classes.own_method k "__eq__" = None && Known_classes.own_method k "__ne__" = None
                                 && not (Known_classes.own_attr k "__eq__" || Known_classes.own_attr k "__ne__")) (c :: above c @ below c)

let compare st env (op : A.cmpop) (a : value) (b : value) k =
  let a = known env a and b = known env b in
  let equality = op = A.Eq || op = A.NotEq in
  let same x y = k env (Boo (C.Bin (symbol op, x, y))) in
  let place = function Ref { at; cls; _ } -> Some (at, cls) | Opt (at, cls) -> Some (at, cls) | _ -> None in
  match a, b with
  | Num a, Num b -> k env (Boo (C.Bin (symbol op, a, b)))
  | Flo a, Flo b -> k env (Boo (C.Bin (symbol op, a, b)))
  | ((Flo _ | Real _), (Num _ | Dyn _ | Flo _ | Real _)) | ((Num _ | Dyn _), (Flo _ | Real _)) ->
    as_double st env a (fun env a -> as_double st env b (fun env b -> k env (Boo (C.Bin (symbol op, a, b)))))
  | Boo a, Boo b when equality -> same a b
  | Nil, Nil when equality -> k env (Boo (id (if op = A.Eq then "true" else "false")))
  | (Ref { cls; _ } | Made (_, cls)), Nil | Nil, (Ref { cls; _ } | Made (_, cls)) when equality && plain_equality cls -> k env (Boo (id (if op = A.Eq then "false" else "true")))
  | Opt (at, cls), Nil | Nil, Opt (at, cls) when equality && plain_equality cls -> k env (Boo (C.Bin (symbol op, at, id "nullptr")))
  | (Ref _ | Opt _), (Ref _ | Opt _) when equality ->
    let (x, c), (y, d) = Option.get (place a), Option.get (place b) in
    if not (plain_equality c && plain_equality d) then raise No;
    same (C.Call (id "static_cast<const snakehead::Object*>", [ x ])) (C.Call (id "static_cast<const snakehead::Object*>", [ y ]))
  (* (an object of the family of the other's class: equal to itself alone, whatever its class) *)
  | Dyn x, (Ref { at; cls; _ } | Opt (at, cls)) | (Ref { at; cls; _ } | Opt (at, cls)), Dyn x when equality && plain_equality cls ->
    named st cls;
    st.worth <- true;
    test st env (C.Un ("!", dyn (Printf.sprintf "is_a<%s>" (cls_cpp cls)) [ x ])) (fun env ->
        pointer st env cls "object" (dyn (Printf.sprintf "as_a<%s>" (cls_cpp cls)) [ x ]) (fun env p ->
            k (learn env x (object_ cls p)) (Boo (C.Bin (symbol op, p, at)))))
  | As_is (x, TStr), As_is (y, TStr) -> hold st env "bool" "is" (C.Bin (symbol op, text x, y)) (fun env c -> k env (Boo c))
  | As_is (_, TStr), (Nil | Num _) | (Nil | Num _), As_is (_, TStr) when equality -> k env (Boo (id (if op = A.Eq then "false" else "true")))
  | (Dyn _ | Num _ | Nil | Boo _ | As_is (_, TStr)), (Dyn _ | Num _ | Nil | Boo _ | As_is (_, TStr)) ->
    st.worth <- true;
    let f = match op with A.Lt -> "lt" | A.LtE -> "le" | A.Gt -> "gt" | A.GtE -> "ge" | A.Eq | A.NotEq -> "eq" | _ -> raise No in
    let args = [ any st env a; any st env b ] in
    let asked = C.Call (id ("snakehead::dyn::quick_" ^ f), args) in
    let next env v = k env (match v with Boo c when op = A.NotEq -> Boo (negated c) | v -> v) in
    (match List.assoc_opt asked env.facts with
     | Some v -> next env v
     | None -> bool_given st env "is" (id ("snakehead::dyn::quick_" ^ f)) args (fun env v -> next (learn env asked v) v))
  | _ -> raise No

(* -- objects ---------------------------------------------------------------------- *)

let not_null st env c = fun k -> test st env (C.Bin ("==", c, id "nullptr")) k

let read st env (o : value) name k =
  let rec go env o = match o with
    | Made (i, _) -> (match List.assoc_opt name (List.assoc i env.heap) with Some v -> k env v | None -> raise No)
    | Opt (c, q) -> not_null st env c (fun env -> go env (Ref { at = c; cls = q; exact = q.subclasses = [] }))
    | Ref { at; cls; _ } ->
      let owner = match field_owner cls name with Some g -> g | None -> raise No in
      let f = match Known_classes.own_field owner name with Some f -> f | None -> raise No in
      if not (plain_class owner) || is_defaultable owner name || is_instance_attribute owner name then raise No;
      let c = C.Arrow (at, Semantic.Names.cpp name) in
      (match List.find_opt (fun s -> s.fld.fname = name) env.stores with
       | Some s when s.obj = at -> k env s.what
       (* (perhaps the same object by another name) *)
       | Some _ -> raise No
       | None ->
         match List.assoc_opt c env.facts with
         | Some v -> k env v
         | None ->
           let load env =
             let next env v = k (learn env c v) v in
             if f.fty = TInt && Semantic.Field_ranges.is_machine cls f then hold st env "std::int64_t" name c (fun env c -> next env (Num c))
             else of_type st env name f.fty c next in
           match bit_field cls name with
           | None -> load env
           | Some (g, bit) ->
             named st g;
             test st env (C.Un ("!", C.Call (rt "field_is_set", [ at; id ("&" ^ cls_cpp g ^ "::fields_set_"); id (string_of_int bit) ]))) load)
    | _ -> raise No in
  go env o

(* A value where one of the type [t] is needed: what a conversion of an Any gives, too *)
let rec convert st env (t : ty) (v : value) k =
  match t, known env v with
  | TAny, _ -> k env v
  | TNone, _ -> k env Nil
  | TFloat, (Flo _ as v) | TInt, (Num _ as v) | TBool, (Boo _ as v) -> k env v
  | TFloat, Real c -> k env (Flo c)
  | TFloat, (Num _ as v) -> as_double st env v (fun env c -> k env (Flo c))
  | TFloat, Dyn c -> st.worth <- true; float_given st env "real" (id "snakehead::dyn::quick_real") [ c ] k
  | TInt, Dyn c -> st.worth <- true; int_given st env "n" (id "snakehead::dyn::quick_small") [ c ] (fun env v -> k (learn env c v) v)
  | TBool, Dyn c -> st.worth <- true; bool_given st env "is" (id "snakehead::dyn::quick_bool") [ c ] (fun env v -> k (learn env c v) v)
  | TClass q, (Ref { cls; _ } | Made (_, cls) as v) when q == cls || List.memq q (above cls) -> k env v
  | TOptional (TClass q), (Ref { cls; _ } | Made (_, cls) | Opt (_, cls) as v) when q == cls || List.memq q (above cls) -> k env v
  | TOptional _, Nil -> k env Nil
  | TClass q, Opt (c, cls) when q == cls || List.memq q (above cls) -> not_null st env c (fun env -> k env (object_ cls c))
  | TClass q, Dyn c when plain_class q ->
    named st q;
    st.worth <- true;
    test st env (C.Un ("!", dyn (Printf.sprintf "is_a<%s>" (cls_cpp q)) [ c ])) (fun env ->
        pointer st env q "object" (dyn (Printf.sprintf "as_a<%s>" (cls_cpp q)) [ c ]) (fun env p -> let v = object_ q p in k (learn env c v) v))
  | TTuple ts, Tup vs when List.length ts = List.length vs ->
    let rec each env ts vs done_ = match ts, vs with
      | t :: ts, v :: vs -> convert st env t v (fun env v -> each env ts vs (v :: done_))
      | _ -> k env (Tup (List.rev done_)) in
    each env ts vs []
  | t, (As_is (_, u) as v) when equal_ty t u -> k env v
  | _ -> raise No

(* The object whose class was found to be one of [classes] of one family: their nearest class above *)
let write st env (o : value) name (v : value) k =
  match o with
  | Made (i, _) -> k { env with heap = List.map (fun (j, fs) -> if j = i then (j, (name, v) :: List.remove_assoc name fs) else (j, fs)) env.heap }
  | Ref { at; cls; _ } ->
    let owner = match field_owner cls name with Some g -> g | None -> raise No in
    let f = match Known_classes.own_field owner name with Some f -> f | None -> raise No in
    if not (plain_class owner) || is_defaultable owner name || is_instance_attribute owner name || bit_field cls name <> None
       || List.exists (fun (d : cls) -> d.frozen) (cls :: above cls @ below cls) || Semantic.Field_ranges.is_machine cls f
       (* (two stores to the field: of one object, the last; else in their order, as they are) *)
    then raise No;
    (match f.fty, v with (TClass _ | TOptional (TClass _) | TAny), Made _ -> () | t, v -> ignore (as_type st env t v));
    k (tick st { env with stores = { obj = at; owner; fld = f; what = v } :: env.stores } 1)
  | _ -> raise No

(* -- expressions ------------------------------------------------------------------ *)

let binop = function "add" | "iadd" -> A.Add | "sub" | "isub" -> A.Sub | "mul" | "imul" -> A.Mult | "truediv" | "itruediv" -> A.Div
                   | "pow" | "ipow" -> A.Pow | "floordiv" | "ifloordiv" -> A.FloorDiv | "mod" | "imod" -> A.Mod
                   | "and" | "iand" -> A.BitAnd | "or" | "ior" -> A.BitOr | "xor" | "ixor" -> A.BitXor
                   | "lshift" | "ilshift" -> A.LShift | "rshift" | "irshift" -> A.RShift | _ -> raise No
let binops = [ "add"; "sub"; "mul"; "truediv"; "pow"; "floordiv"; "mod"; "and"; "or"; "xor"; "lshift"; "rshift" ]
let cmpop = function "eq" -> A.Eq | "ne" -> A.NotEq | "lt" -> A.Lt | "le" -> A.LtE | "gt" -> A.Gt | "ge" -> A.GtE | _ -> raise No
let special = function A.Add -> ("__add__", "__radd__", "__iadd__") | A.Sub -> ("__sub__", "__rsub__", "__isub__") | A.Mult -> ("__mul__", "__rmul__", "__imul__")
                     | A.Div -> ("__truediv__", "__rtruediv__", "__itruediv__") | _ -> ("", "", "")

(* The method that an object of just [c] has by the name [name], which nothing else goes before *)
let method_of (c : cls) name =
  if List.exists (fun (k : cls) -> Known_classes.own_field k name <> None || Known_classes.own_attr k name) (c :: above c) then raise No;
  match find_method c name with
  (* (the arguments are given by their places) *)
  | Some m when m.mast.decorators = [] && List.for_all (fun (p : param) -> p.pkind = Positional || p.pkind = PosOnly) m.msig.params -> m
  | _ -> raise No

let rec eval st env (x : expr) (k : env -> value -> C.stmt list) : C.stmt list =
  match x.e with
  | Int n when Int64.compare (Int64.abs n) 0x10000000000000L < 0 && n <> Int64.min_int -> k env (Num (id (int_literal n)))
  | Float _ -> (match st.global x with Some c -> k env (Flo c) | None -> raise No)
  | Bool b -> k env (Boo (id (string_of_bool b)))
  | None_ -> k env Nil
  | Str _ -> (match st.global x with Some c -> k env (As_is (c, TStr)) | None -> raise No)
  | Self -> (match env.self with Some v -> k env v | None -> raise No)
  | Local v when v.vglobal <> None ->
    if v.vglobal <> Some st.mine.mod_name || v.vmaybe || v.vforward <> None then raise No;
    (match st.global x with
     | None -> raise No
     | Some c ->
       match List.assoc_opt c env.facts with
       | Some v -> k env v
       | None -> of_type st env v.vname v.vty c (fun env v -> k (learn env c v) v))
  | Local v when v.boxed || v.vforward <> None -> raise No
  | Local v -> (match List.assoc_opt v.vid env.vars with
      (* (dynamic code's local that perhaps has no value yet) *)
      | Some (Dyn c) when Hashtbl.mem Semantic.Defassign.maybe_unbound (v.vid, x.loc) ->
        test st env (C.Un ("!", dyn "quick_bound" [ c ])) (fun env -> k env (known env (Dyn c)))
      | Some v -> k env (known env v)
      | None ->
        if env.nested > 0 then raise No;
        match st.outer x with
        | None -> raise No
        | Some (c, machine) ->
          let next env value = k { env with vars = (v.vid, value) :: env.vars } value in
          if machine then next env (Num c) else argument st env v.vname v.vty c next)
  | Const { kvalue = { e = Int _ | Float _ | Bool _; _ } as v; kruntime = None; _ } -> eval st env v k
  | Field (o, _, f) -> eval st env o (fun env o -> read st env o f.fname k)
  | TupleLit xs -> each st env xs (fun env vs -> k env (Tup vs))
  | ToFloat a -> eval st env a (fun env v -> match v with
      | Num c when is_const c -> k env (Flo (C.Call (id "static_cast<double>", [ c ])))
      | Num c -> float_of st env "real" (C.Call (id "static_cast<double>", [ c ])) k
      | _ -> raise No)
  | Arith (op, a, b) -> eval st env a (fun env a -> eval st env b (fun env b -> arith st env op a b k))
  | Index (a, i) -> eval st env a (fun env a -> eval st env i (fun env i -> item st env a i x.ty k))
  | Neg a -> eval st env a (fun env a -> match a with
      | Flo c -> float_of st env "real" (C.Un ("-", c)) k
      | Num c -> int_given st env "n" (rt "quick_sub") [ id "0"; c ] k
      | _ -> raise No)
  | NotNone (a, _) -> eval st env a (fun env v -> match v with
      | Opt (c, q) -> not_null st env c (fun env -> k env (object_ q c))
      | (Ref _ | Made _) as v -> k env v
      | _ -> raise No)
  | IfExp (c, a, b) -> cond st env c ~yes:(fun env -> eval st env a k) ~no:(fun env -> eval st env b k)
  | Not _ | And _ | Or _ | Compare _ | Chain _ | Truth _ | IsNone _ when x.ty = TBool -> truth st env x k
  | Call (Ctor (c, _), args, _) -> each st env args (fun env args -> construct st env c args k)
  | Call (Func f, args, _) ->
    if f.extern <> None || f.mono <> [] || f.generator <> None || f.fast.type_params <> [] || f.captures <> [] || Semantic.Effects.is_recursive_func f
       || (f.fmod <> st.mine.mod_name && not (List.mem f.fmod st.mine.imports)) then raise No;
    each st env args (fun env args -> inside st env ~self:None ~counts:(Semantic.Effects.counts_func f) f.fsig f.body args k)
  | Call (Method m, { e = Call (Builtin { bk = ClassObject c; _ }, [], _); _ } :: args, _) ->
    let m = if m.mvirtual then (match find_method c m.mname with Some m -> m | None -> raise No) else m in
    each st env args (fun env args -> call st env m (Class c) args k)
  | Call (Method m, o :: args, _) -> eval st env o (fun env o -> each st env args (fun env args -> typed_call st env m o args k))
  | Call (Super m, o :: args, _) -> eval st env o (fun env o -> each st env args (fun env args -> call st env m o args k))
  | Call (Builtin { bk = Append; _ }, [ l; v ], _) when st.puts_wait ->
    eval st env l (fun env l -> eval st env v (fun env v -> append st env l v (fun env -> k env Nil)))
  | Call (Builtin b, args, _) -> builtin st env x b args k
  | _ -> raise No

(* What is put in a list waits for the round's end (keep of [rounds]). The list may be changed, now: nothing of a round
   changes that. *)
and changed st env (l : value) k =
  match known env l with
  | As_is (c, TList t) ->
    let go env = k env c t in
    if t = TAny then (st.worth <- true; test st env (C.Un ("!", dyn "quick_changing" [ c ])) go) else go env
  | Dyn c -> st.worth <- true; test st env (C.Un ("!", dyn "quick_changing" [ c ])) (fun env -> k env c TAny)
  | _ -> raise No

and put_ env (s : C.expr) k = k { env with puts = line (C.ExprS s) :: env.puts }

(* (a list of floats, in which an int is put, and the like: converted as ever) *)
and append st env l v k =
  changed st env l (fun env c t -> convert st env t v (fun env v ->
      put_ (tick st env 1) (dyn "quick_append" [ c; as_type st env t v ]) k))

(* l[i] = what [value] gives, given what is there *)
and put_item st env (l : value) (i : value) ~value k =
  match known env i with
  | Dyn i -> int_given st env "n" (id "snakehead::dyn::quick_small") [ i ] (fun env n -> put_item st (learn env i n) l n ~value k)
  | Num i ->
    changed st env l (fun env c t ->
        asks_length env;
        size_of st env ~by:"quick_length_of" c (fun env size -> place_of st env i size (fun env at ->
            let at = match at with Num at -> at | _ -> raise No in
            value env (fun env k -> reads_lists env; of_type st env "item" t (dyn "quick_item_of" [ c; at ]) k)
              (fun env v -> convert st env t v (fun env v -> put_ (tick st env 1) (dyn "quick_put" [ c; at; as_type st env t v ]) k)))))
  | _ -> raise No

(* How long a list is, asked once in a round (and before the loop, where no round puts anything) *)
and size_of st env ?(by = "quick_size") c k =
  let asked = dyn by [ c ] in
  match List.assoc_opt asked env.facts with
  | Some (Num size) -> k env size
  | _ -> hold st env "std::int64_t" "size" asked (fun env size -> k (learn env asked (Num size)) size)

(* The place of the index [i] in a list of so many. A round's own counter is not below 0 (rounds) *)
and place_of st env i size k =
  match List.assoc_opt i env.facts with
  | Some (Num zero) when zero = id "0" -> test st env (C.Bin (">=", i, size)) (fun env -> k env (Num i))
  | _ -> int_given st env "at" (rt "quick_index") [ i; size ] k

(* A parameter or another local as it is *)
and argument st env stem (t : ty) c next = match t with
  | TAny -> next env (Dyn c)
  | TFloat -> next env (Flo c)
  | TBool -> next env (Boo c)
  | TClass q when plain_class q -> named st q; next env (object_ q c)
  | TOptional (TClass q) when plain_class q -> named st q; next env (Opt (c, q))
  | TInt -> int_given st env stem (rt "quick_int") [ c ] next
  | t -> next env (As_is (c, t))

and each st env xs k =
  let rec go env xs done_ = match xs with
    | [] -> k env (List.rev done_)
    | x :: xs -> eval st env x (fun env v -> go env xs (v :: done_)) in
  go env xs []

(* The method of the class that the types say, or what a class below has in its place *)
and typed_call st env (m : meth) (o : value) args k =
  let o = match o with Dyn _ -> known env o | o -> o in
  match o with
  | Made (_, c) | Class c | Ref { cls = c; exact = true; _ } -> call st env (if m.mvirtual then (match find_method c m.mname with Some m -> m | None -> raise No) else m) o args k
  | Ref _ when not m.mvirtual -> call st env m o args k
  | Ref { at; cls; _ } ->
    by_class st env (C.Call (rt "type_of", [ at ])) (cls :: below cls) (fun env (c, exact) ->
        let m = match find_method c m.mname with Some m -> m | None -> raise No in
        call st env m (Ref { at = (if c == cls then at else C.Call (id (Printf.sprintf "static_cast<%s*>" (cls_cpp c)), [ at ])); cls = c; exact }) args k)
  | Opt (c, q) -> not_null st env c (fun env -> typed_call st env m (object_ q c) args k)
  | _ -> raise No

(* One way for each class *)
and by_class st env (type_ : C.expr) (classes : cls list) (does : env -> cls * bool -> C.stmt list) =
  if List.length classes > 8 then raise No;
  List.iter (named st) classes;
  hold st env "snakehead::Descriptor*" "type" type_ (fun env type_ ->
      let env = tick st env 1 in
      let ways = List.filter_map (fun (c : cls) -> Option.map (fun b -> (c, b)) (way env (fun () -> does env (c, true)))) classes in
      if ways = [] then raise No;
      List.map (fun ((c : cls), b) -> line (C.If (C.Bin ("==", type_, id ("&" ^ cls_cpp c ^ "::descriptor")), b, []))) ways @ env.leave)

and call st env (m : meth) (self : value) args k =
  (* (no body: it is written elsewhere, as the __init__ that @dataclass generates. One that does nothing has a Pass) *)
  if m.mbody = [] || m.mhost <> None || m.mmono <> [] || m.mast.type_params <> [] || not (plain_class m.mcls) || Semantic.Effects.is_recursive_meth m
     || (m.mcls.cmod <> st.mine.mod_name && not (List.mem m.mcls.cmod st.mine.imports)) then raise No;
  inside st env ~self:(Some self) ~counts:(Semantic.Effects.counts_meth m) m.msig m.mbody args k

(* The body in place *)
and inside st env ~self ~counts (sg : signature) body args k =
  if env.nested >= most_nested || List.length args <> List.length sg.params
     || List.exists (fun (p : param) -> p.pvar.boxed || p.pkind = VarArgs || p.pkind = KwArgs) sg.params then raise No;
  st.worth <- true;
  let counted = env.counted + if counts then 1 else 0 in
  st.depth <- max st.depth counted;
  let rec bind env ps args vars = match ps, args with
    | (p : param) :: ps, v :: args -> convert st env p.pty v (fun env v -> bind env ps args ((p.pvar.vid, v) :: vars))
    | _ ->
      let back e v = convert st { e with self = env.self; vars = env.vars; counted = env.counted; nested = env.nested; ret = env.ret; next = env.next; out = env.out; leave = env.leave } sg.ret v k in
      run st { env with self; vars; counted; nested = env.nested + 1; next = None; out = None; ret = back } body in
  bind (tick st env 1) sg.params args []

and construct st env (c : cls) args k =
  named st c;
  if c.dataclass || find_method c "__del__" <> None || find_method c "__new__" <> None || not (List.for_all plain_class (above c)) then raise No;
  let i = st.ids in
  st.ids <- i + 1;
  let env = { env with heap = (i, []) :: env.heap } in
  let o = Made (i, c) in
  match find_method c "__init__" with
  | Some m -> call st env m o args (fun env _ -> k env o)
  | None -> if args = [] then k env o else raise No

(* o.name(args), looked up by the name *)
and by_name st env (o : value) name args k =
  st.worth <- true;
  match known env o with
  | Made (_, c) -> call st env (method_of c name) (known env o) args k
  | Ref { at; cls; exact } ->
    let plainly env next = test st env (C.Un ("!", dyn "quick_plain" [ at ])) next in
    let all = cls :: if exact then [] else below cls in
    (* (where [cls] has none, and classes below it do: those alone) *)
    let of_class c = match find_method c name with None when not (List.exists (fun k -> Known_classes.has k name) (c :: above c)) -> None | _ -> Some (method_of c name) in
    let known_ = List.filter_map (fun c -> Option.map (fun m -> (c, m)) (of_class c)) all in
    let m = match known_ with (_, m) :: _ -> m | [] -> raise No in
    if List.length known_ = List.length all && List.for_all (fun (_, n) -> n == m) known_ then plainly env (fun env -> call st env m (known env o) args k)
    else plainly env (fun env -> by_class st env (C.Call (rt "type_of", [ at ])) (List.map fst known_) (fun env (c, exact) ->
        call st env (method_of c name) (Ref { at = (if c == cls then at else C.Call (id (Printf.sprintf "static_cast<%s*>" (cls_cpp c)), [ at ])); cls = c; exact }) args k))
  | Dyn d ->
    let families = match Known_classes.families ~most:Known_classes.most_called name with Some (_ :: _ as cs) -> cs | _ -> raise No in
    let classes = List.concat_map (fun c -> c :: below c) families in
    by_class st env (C.Call (C.Dot (d, "type"), [])) classes (fun env (c, exact) ->
        let m = method_of c name in
        pointer st env c "object" (dyn (Printf.sprintf "as_a<%s>" (cls_cpp c)) [ d ]) (fun env p ->
            let o = Ref { at = p; cls = c; exact } in
            test st (learn env d o) (C.Un ("!", dyn "quick_plain" [ p ])) (fun env -> call st env m o args k)))
  | _ -> raise No

(* o.name and o.name = v, looked up by the name: the classes that have it as a field *)
and by_field st env (o : value) name (does : env -> value -> C.stmt list) =
  st.worth <- true;
  let has c = Known_classes.field_of c name <> None in
  match known env o with
  | Made (_, c) as o -> if List.exists has (c :: above c) then does env o else raise No
  | Ref { cls; _ } as o -> if List.exists has (cls :: above cls) then does env o else raise No
  | Dyn d ->
    (match Known_classes.families name with
     | Some [ c ] when has c ->
       named st c;
       let test_ = if c.subclasses = [] then "is_exactly" else "is_a" in
       test st env (C.Un ("!", dyn (Printf.sprintf "%s<%s>" test_ (cls_cpp c)) [ d ])) (fun env ->
           pointer st env c "object" (dyn (Printf.sprintf "as_a<%s>" (cls_cpp c)) [ d ]) (fun env p ->
               let o = object_ c p in
               does (learn env d o) o))
     | Some (_ :: _ as cs) ->
       by_class st env (C.Call (C.Dot (d, "type"), [])) (List.concat_map (fun c -> if has c then c :: below c else []) cs) (fun env (c, exact) ->
           pointer st env c "object" (dyn (Printf.sprintf "as_a<%s>" (cls_cpp c)) [ d ]) (fun env p ->
               let o = Ref { at = p; cls = c; exact } in
               does (learn env d o) o))
     | _ -> raise No)
  | _ -> raise No

(* a op b of dynamic code *)
and operate st env ~inplace (op : A.binop) a b k =
  st.worth <- true;
  let name, reflected, inner = special op in
  let a = known env a and b = known env b in
  let object_of = function Made (_, c) | Ref { cls = c; _ } -> Some c | _ -> None in
  let lacks (c : cls) n = List.for_all (fun k -> not (Known_classes.has k n)) (c :: above c @ below c) in
  let of_object env a (c : cls) exact =
    if inplace && not (lacks c inner) then raise No;
    (* (an operand of a class below, with a reflected method of its own, is asked first) *)
    if List.exists (fun d -> Known_classes.has d reflected) (below c) then raise No;
    let all = c :: if exact then [] else below c in
    let m = method_of c name in
    if not (List.for_all (fun d -> method_of d name == m) all) then raise No;
    call st env m a [ b ] k in
  match object_of a, object_of b with
  | Some c, _ when name <> "" -> of_object env a c (match a with Ref { exact; _ } -> exact | _ -> true)
  | None, Some c when name <> "" && (match a with Num _ | Flo _ -> true | _ -> false) ->
    let m = method_of c reflected in
    if not (List.for_all (fun d -> method_of d reflected == m) (below c)) then raise No;
    call st env m b [ a ] k
  | (Some _, _ | _, Some _) when name = "" -> raise No
  | None, Some _ ->
    (match a, Known_classes.families name with
     | Dyn d, Some [ c ] when c.subclasses = [] ->
       named st c;
       test st env (C.Un ("!", dyn (Printf.sprintf "is_exactly<%s>" (cls_cpp c)) [ d ])) (fun env ->
           pointer st env c "object" (dyn (Printf.sprintf "as_a<%s>" (cls_cpp c)) [ d ]) (fun env p ->
               let o = Ref { at = p; cls = c; exact = true } in
               of_object (learn env d o) o c true))
     | _ -> raise No)
  | None, None -> arith st env op a b k
  | Some _, _ -> raise No

and magnitude st env (a : value) k = match known env a with
  | Flo c -> need "cmath"; float_of st env "real" (C.Call (id "std::fabs", [ c ])) k
  | Num c -> hold st env "std::int64_t" "n" (C.Cond (C.Bin ("<", c, id "0"), C.Bin ("-", id "0", c), c)) (fun env c -> k env (Num c))
  | Dyn c when st.floats ->
    st.numbers <- true;
    st.worth <- true;
    float_given st env "real" (id "snakehead::dyn::quick_float") [ c ] (fun env v -> magnitude st (learn env c v) v k)
  | Dyn c -> int_given st env "n" (id "snakehead::dyn::quick_small") [ c ] (fun env v -> magnitude st (learn env c v) v k)
  | _ -> raise No

(* A special method, which the class has and no attribute of the object goes before *)
and special_call st env (o : value) (c : cls) name args k =
  let m = method_of c name in
  if not (match o with Ref { exact; _ } -> exact | _ -> true) && not (List.for_all (fun d -> method_of d name == m) (below c)) then raise No;
  call st env m o args k

(* a[i], [t] the type that it is given as *)
and item st env (a : value) (i : value) (t : ty) k =
  match known env a, known env i with
  | Tup vs, Num (C.Id n) when (match int_of_string_opt n with Some n -> n >= 0 && n < List.length vs | None -> false) -> k env (List.nth vs (int_of_string n))
  | a, Dyn i -> st.worth <- true; int_given st env "n" (id "snakehead::dyn::quick_small") [ i ] (fun env n -> item st (learn env i n) a n t k)
  | As_is (c, TList e), Num i ->
    reads_lists env;
    size_of st env c (fun env size -> place_of st env i size (fun env at -> match at with
        | Num at -> of_type st env "item" e (dyn "quick_item" [ c; at ]) k
        | _ -> raise No))
  | Dyn c, Num i ->
    reads_lists env;
    st.worth <- true;
    int_given st env "size" (id "snakehead::dyn::quick_length") [ c ] (fun env size -> match size with
        | Num size -> place_of st env i size (fun env at -> match at with
            | Num at -> of_type st env "item" TAny (dyn "quick_part" [ c; at ]) k
            | _ -> raise No)
        | _ -> raise No)
  | ((Made (_, c) | Ref { cls = c; _ }) as o), i -> st.worth <- true; special_call st env o c "__getitem__" [ i ] k
  | _ -> raise No

and builtin st env (x : expr) (b : builtin) args k =
  match b.bk, args with
  | AnyBox, [ a ] -> eval st env a (fun env v -> match v with Class _ -> raise No | v -> k env v)
  | (AnyGet ((TInt | TFloat | TBool | TClass _) as t) | DynTo (((TFloat | TBool | TInt | TClass _) as t), _)), [ a ] ->
    eval st env a (fun env v -> match b.bk, known env v with
        (* (a float is asked for, and no int will do) *)
        | AnyGet TFloat, Dyn c -> float_given st env "real" (id "snakehead::dyn::quick_float") [ c ] (fun env v -> k (learn env c v) v)
        | AnyGet TFloat, (Num _ | Real _) -> raise No
        | _ -> convert st env t v k)
  | AnyIs (TClass q), [ a ] when plain_class q -> eval st env a (fun env v -> match known env v with
      | Dyn c -> named st q; k env (Boo (dyn (Printf.sprintf "is_a<%s>" (cls_cpp q)) [ c ]))
      | Made (_, c) -> k env (Boo (id (string_of_bool (c == q || List.memq q (above c)))))
      | _ -> raise No)
  | Runtime, [ a ] when b.info.bcall = CFunc "snakehead::math::sqrt" ->
    eval st env a (fun env v -> as_double st env v (fun env c ->
        test st env (C.Un ("!", C.Bin (">=", c, id "0.0"))) (fun env -> need "cmath"; float_of st env "root" (C.Call (id "std::sqrt", [ c ])) k)))
  | Abs, [ a ] -> eval st env a (fun env a -> magnitude st env a k)
  | Len, [ a ] -> eval st env a (fun env v -> (match v with As_is _ -> asks_length env | _ -> ()); match v with
      | As_is (c, TList _) -> hold st env "std::int64_t" "size" (dyn "quick_size" [ c ]) (fun env c -> k env (Num c))
      | Tup vs -> k env (Num (id (string_of_int (List.length vs))))
      | _ -> raise No)
  | Dyn spec, _ ->
    let op, rest = match String.index_opt spec ':' with
      | Some i -> (String.sub spec 0 i, String.sub spec (i + 1) (String.length spec - i - 1))
      | None -> (spec, "") in
    (match op, rest, args with
     | _, "", [ a; b ] when List.mem op binops || (op.[0] = 'i' && List.mem (String.sub op 1 (String.length op - 1)) binops) ->
       eval st env a (fun env a -> eval st env b (fun env b -> operate st env ~inplace:(op.[0] = 'i') (binop op) a b k))
     | ("contains" | "notcontains"), "", [ a; c ] ->
       eval st env a (fun env a -> eval st env c (fun env c -> match known env a, known env c with
           | (Num _ | Dyn _ as a), Dyn c ->
             reads_lists env;
             st.worth <- true;
             bool_given st env "in" (id "snakehead::dyn::quick_contains") [ any st env a; c ] (fun env v -> match v with
                 | Boo b when op = "notcontains" -> k env (Boo (negated b))
                 | v -> k env v)
           | _ -> raise No))
     | "abs", "", [ a ] -> eval st env a (fun env a -> magnitude st env a k)
     | "setitem", "", [ a; i; v ] when st.puts_wait ->
       (* (the value first) *)
       eval st env v (fun env v -> eval st env a (fun env a -> eval st env i (fun env i ->
           put_item st env a i ~value:(fun env _ store -> store env v) (fun env -> k env Nil))))
     | "builtin", _, [ a; i; v ] when st.puts_wait && String.starts_with ~prefix:"aug_item+" rest ->
       let number = String.sub rest 9 (String.length rest - 9) in
       let op = match List.find_opt (fun (_, n) -> string_of_int n = number) Semantic.Dynamic.ops with Some (n, _) -> binop n | None -> raise No in
       eval st env a (fun env a -> eval st env i (fun env i -> eval st env v (fun env v ->
           put_item st env a i ~value:(fun env old store -> old env (fun env old -> operate st env ~inplace:true op old v store)) (fun env -> k env Nil))))
     | "callmethod", "append", [ o; v ] when st.puts_wait ->
       eval st env o (fun env o -> eval st env v (fun env v -> match known env o with
           | Dyn _ | As_is (_, TList _) -> append st env o v (fun env -> k env Nil)
           | _ -> by_name st env o "append" [ v ] k))
     | "getitem", "", [ a; i ] -> eval st env a (fun env a -> eval st env i (fun env i -> item st env a i TAny k))
     | "len", "", [ a ] -> eval st env a (fun env a -> (match known env a with Dyn _ | As_is _ -> asks_length env | _ -> ()); match known env a with
         | Dyn c -> st.worth <- true; int_given st env "size" (id "snakehead::dyn::quick_length") [ c ] k
         | As_is (c, TList _) -> hold st env "std::int64_t" "size" (dyn "quick_size" [ c ]) (fun env c -> k env (Num c))
         | Tup vs -> k env (Num (id (string_of_int (List.length vs))))
         | (Made (_, c) | Ref { cls = c; _ }) as o -> special_call st env o c "__len__" [] k
         | _ -> raise No)
     | "call", "", g :: args -> eval st env g (fun env g -> each st env args (fun env args -> match known env g with
         | (Made (_, c) | Ref { cls = c; _ }) as o -> special_call st env o c "__call__" args k
         | _ -> raise No))
     | "builtin", ("min" | "max"), [ a; b ] ->
       (* (the first of two that are equal) *)
       eval st env a (fun env a -> eval st env b (fun env b ->
           compare st env (if rest = "min" then A.Lt else A.Gt) b a (fun env v -> match known env a, known env b, v with
               | Flo a, Flo b, Boo c -> float_of st env "real" (C.Cond (c, b, a)) k
               | Num a, Num b, Boo c -> hold st env "std::int64_t" "n" (C.Cond (c, b, a)) (fun env c -> k env (Num c))
               | a, b, Boo c -> hold st env "snakehead::Any" "one" (C.Cond (c, any st env b, any st env a)) (fun env c -> k env (Dyn c))
               | _ -> raise No)))
     | "builtin", "omitted", [] -> k env Omitted
     | "neg", "", [ a ] -> eval st env a (fun env a -> match known env a with
         | Flo c -> float_of st env "real" (C.Un ("-", c)) k
         | Num c -> int_given st env "n" (rt "quick_sub") [ id "0"; c ] k
         | Dyn c when st.floats -> st.numbers <- true; st.worth <- true;
           float_given st env "real" (id "snakehead::dyn::quick_float") [ c ] (fun env v -> match v with Flo c -> float_of st env "real" (C.Un ("-", c)) k | _ -> raise No)
         | _ -> raise No)
     | ("eq" | "ne" | "lt" | "le" | "gt" | "ge"), "", [ a; b ] ->
       eval st env a (fun env a -> eval st env b (fun env b -> compare st env (cmpop op) a b k))
     | "truth", "", [ _ ] -> truth st env x k
     | ("is" | "isnot"), "", [ a; b ] -> eval st env a (fun env a -> eval st env b (fun env b ->
         let boo c = k env (Boo (if op = "is" then c else negated c)) in
         match known env a, known env b with
         | Nil, Nil -> boo (id "true")
         | Dyn c, Nil | Nil, Dyn c -> st.worth <- true; boo (C.Call (C.Dot (c, "is_none"), []))
         | (Ref _ | Made _ | Num _ | Flo _ | Real _ | Boo _ | Tup _), Nil | Nil, (Ref _ | Made _ | Num _ | Flo _ | Real _ | Boo _ | Tup _) -> boo (id "false")
         | Opt (c, _), Nil | Nil, Opt (c, _) -> boo (C.Bin ("==", c, id "nullptr"))
         | Omitted, Omitted -> boo (id "true")
         | Dyn c, Omitted -> boo (dyn "is_omitted" [ c ])
         | _, Omitted | Omitted, _ -> boo (id "false")
         | _ -> raise No))
     | "callmethod", name, o :: args when not (String.contains name '/') ->
       eval st env o (fun env o -> each st env args (fun env args -> by_name st env o name args k))
     | "getattr", name, [ o ] -> eval st env o (fun env o -> by_field st env o name (fun env o -> read st env o name k))
     | "setattr", name, [ o; v ] ->
       eval st env o (fun env o -> eval st env v (fun env v -> by_field st env o name (fun env o -> set st env o name v (fun env -> k env Nil))))
     (* (looked up before the arguments: the object, whose method is asked for again) *)
     | "builtin", "method_there", [ o; { e = Call (Builtin { bk = AnyBox; _ }, [ { e = Str name; _ } ], _); _ } ] ->
       eval st env o (fun env o -> match known env o with
           | Made (_, c) | Ref { cls = c; _ } -> ignore (method_of c name); k env o
           | Dyn _ -> k env o
           | _ -> raise No)
     | "unpack", n, [ a ] when int_of_string_opt n <> None ->
       let n = int_of_string n in
       eval st env a (fun env v -> match known env v with
           | Tup vs as v when List.length vs = n -> k env v
           | Dyn c when n <= 6 ->
             reads_lists env;
             st.worth <- true;
             int_given st env "size" (id "snakehead::dyn::quick_length") [ c ] (fun env size -> match size with
                 | Num size -> test st env (C.Bin ("!=", size, id (string_of_int n))) (fun env ->
                     let rec parts env i done_ =
                       if i = n then k env (Tup (List.rev done_))
                       else of_type st env "part" TAny (dyn "quick_part" [ c; id (string_of_int i) ]) (fun env v -> parts env (i + 1) (v :: done_)) in
                     parts env 0 [])
                 | _ -> raise No)
           | _ -> raise No)
     | _ -> raise No)
  | _ -> raise No

(* The field [name] set, of an object of a known class *)
and set st env (o : value) name (v : value) k =
  let c = match o with Made (_, c) | Ref { cls = c; _ } -> c | _ -> raise No in
  let f = match Option.bind (field_owner c name) (fun g -> Known_classes.own_field g name) with Some f -> f | None -> raise No in
  convert st env f.fty v (fun env v -> write st env o name v k)

(* A condition's value; [cond] its two ways *)
and truth st env (x : expr) k =
  match x.e with
  | Call (Builtin { bk = Dyn "truth"; _ }, [ a ], _) | Truth a -> eval st env a (fun env v -> match known env v with
      | Boo _ as v -> k env v
      | Nil -> k env (Boo (id "false"))
      | Num c -> k env (Boo (C.Bin ("!=", c, id "0")))
      | Flo c | Real c -> k env (Boo (C.Bin ("!=", c, id "0.0")))
      | Opt (c, q) when plain_truth q -> k env (Boo (C.Bin ("!=", c, id "nullptr")))
      | (Ref { cls = q; _ } | Made (_, q)) when plain_truth q -> k env (Boo (id "true"))
      | Dyn c -> st.worth <- true; bool_given st env "is" (id "snakehead::dyn::quick_truth") [ c ] k
      | _ -> raise No)
  | Compare (op, a, b) -> eval st env a (fun env a -> eval st env b (fun env b -> compare st env op a b k))
  | IsNone (a, yes) -> eval st env a (fun env v ->
      let boo c = k env (Boo (if yes then c else negated c)) in
      match known env v with
      | Nil -> boo (id "true")
      | Opt (c, _) -> boo (C.Bin ("==", c, id "nullptr"))
      | Dyn c -> boo (C.Call (C.Dot (c, "is_none"), []))
      | Ref _ | Made _ | Num _ | Flo _ | Real _ | Boo _ | Tup _ -> boo (id "false")
      | _ -> raise No)
  | _ -> cond st env x ~yes:(fun env -> k env (Boo (id "true"))) ~no:(fun env -> k env (Boo (id "false")))

and plain_truth (c : cls) =
  List.for_all (fun (k : cls) -> plain_class k && not (Known_classes.has k "__bool__" || Known_classes.has k "__len__")) (c :: above c @ below c)

and cond st env (x : expr) ~yes ~no : C.stmt list =
  match x.e with
  | Bool b -> if b then yes env else no env
  | Not a -> cond st env a ~yes:no ~no:yes
  | Truth ({ ty = TBool; _ } as a) -> cond st env a ~yes ~no
  | And xs -> let rec go env = function [] -> yes env | x :: xs -> cond st env x ~yes:(fun env -> go env xs) ~no in go env xs
  | Or xs -> let rec go env = function [] -> no env | x :: xs -> cond st env x ~yes ~no:(fun env -> go env xs) in go env xs
  | Chain (xs, ops) ->
    let rec go env a xs ops = match xs, ops with
      | [], _ | _, [] -> yes env
      | x :: xs, op :: ops -> eval st env x (fun env b -> compare st env op a b (fun env v -> match v with
          | Boo c -> either st env c ~yes:(fun env -> go env b xs ops) ~no
          | _ -> raise No)) in
    eval st env (List.hd xs) (fun env a -> go env a (List.tl xs) ops)
  | Truth _ | Compare _ | IsNone _ | Call (Builtin { bk = Dyn "truth"; _ }, _, _) ->
    truth st env x (fun env v -> match v with Boo c -> either st env c ~yes ~no | _ -> raise No)
  | _ -> eval st env x (fun env v -> match known env v with Boo c -> either st env c ~yes ~no | _ -> raise No)

(* -- statements ------------------------------------------------------------------- *)

and run st env (body : stmt list) : C.stmt list =
  match body with
  | [] -> (match env.next with Some f -> f env | None -> env.ret env Nil)
  | s :: rest ->
    let go env = run st env rest in
    let assign env (v : var) value k =
      if v.boxed || v.vglobal <> None || v.vforward <> None then raise No;
      convert st env v.vty value (fun env value -> k { env with vars = (v.vid, value) :: List.remove_assoc v.vid env.vars }) in
    match s.s with
    | Pass | SuperInit -> go env
    | Return None -> env.ret env Nil
    | Return (Some x) -> eval st env x env.ret
    | Assign (v, x) -> eval st env x (fun env value -> assign env v value go)
    | AugLocal (v, op, x) ->
      let old = match List.assoc_opt v.vid env.vars with Some old -> old | None -> raise No in
      eval st env x (fun env x -> arith st env op old x (fun env value -> assign env v value go))
    | Unpack (vs, x) -> eval st env x (fun env value -> match value with
        | Tup values when List.length values = List.length vs ->
          List.fold_right2 (fun v value next env -> assign env v value next) vs values go env
        | _ -> raise No)
    | ExprStmt { e = Str _ | None_; _ } -> go env
    | ExprStmt x -> eval st env x (fun env _ -> go env)
    | SetField (o, _, f, x) -> eval st env o (fun env o -> eval st env x (fun env v -> set st env o f.fname v go))
    | AugField (o, _, f, op, x) ->
      eval st env o (fun env o -> read st env o f.fname (fun env old -> eval st env x (fun env x -> arith st env op old x (fun env v -> set st env o f.fname v go))))
    | SetIndex (l, i, x) when st.puts_wait ->
      eval st env x (fun env v -> eval st env l (fun env l -> eval st env i (fun env i -> put_item st env l i ~value:(fun env _ store -> store env v) go)))
    | AugIndex (l, i, op, x) when st.puts_wait ->
      eval st env l (fun env l -> eval st env i (fun env i ->
          put_item st env l i ~value:(fun env old store -> old env (fun env old -> eval st env x (fun env x -> arith st env op old x store))) go))
    | BaseInit (m, args, _) -> (match env.self with
        | Some self -> each st env args (fun env args -> call st env m self args (fun env _ -> go env))
        | None -> raise No)
    | If (c, a, b) -> cond st env c ~yes:(fun env -> run st env (a @ rest)) ~no:(fun env -> run st env (b @ rest))
    | Continue -> (match env.next with Some f -> f env | None -> raise No)
    | Break -> (match env.out with Some f -> f env | None -> raise No)
    | Raise _ -> leaves env
    | ForList (v, xs, body) when not v.boxed && v.vglobal = None -> eval st env xs (fun env list ->
        let element = match xs.ty with TList t -> t | _ -> raise No in
        match list with
        | As_is (c, _) -> reads_lists env; over st env v (dyn "quick_size" [ c ]) (fun env i k -> of_type st env v.vname element (dyn "quick_item" [ c; i ]) k) body go
        | _ -> raise No)
    | ForIter (v, xs, body) when not v.boxed && v.vglobal = None && v.vty = TAny ->
      let xs = match xs.e with Call (Builtin { bk = AnyBox | Dyn "iter"; _ }, [ a ], _) -> a | _ -> xs in
      if xs.ty <> TAny && (match xs.ty with TList TAny -> false | _ -> true) then raise No;
      eval st env xs (fun env list -> match known env list with
          | Dyn c ->
            reads_lists env;
            st.worth <- true;
            int_given st env "size" (id "snakehead::dyn::quick_length") [ c ] (fun env size -> match size with
                | Num size -> over st env v size (fun env i k -> of_type st env v.vname TAny (dyn "quick_part" [ c; i ]) k) body go
                | _ -> raise No)
          | As_is (c, TList TAny) -> reads_lists env; over st env v (dyn "quick_size" [ c ]) (fun env i k -> of_type st env v.vname TAny (dyn "quick_item" [ c; i ]) k) body go
          | _ -> raise No)
    | ForRange (v, a, b, step, body) when not v.boxed && v.vglobal = None && step <> 0L && Int64.compare (Int64.abs step) 0x40000000L < 0 ->
      eval st env a (fun env a -> eval st env b (fun env b -> match known env a, known env b with
          | Num a, Num b ->
            loop st env ~var:(Some v) body go (fun i round ->
                C.For ({ C.ftype = Some "std::int64_t"; fvar = i; fstart = a; fcond = C.Bin ((if step > 0L then "<" else ">"), id i, b);
                         fstep = if step = 1L then C.Post ("++", id i) else C.Bin ("+=", id i, id (Int64.to_string step)) }, round))
              (fun env i k -> hold st env "std::int64_t" v.vname i (fun env c -> k env (Some (Num c))))
          | _ -> raise No))
    | While (c, body) ->
      loop st env ~var:None ~test:c body go (fun _ round -> C.While (id "true", round)) (fun env _ k -> k env None)
    | _ -> raise No

(* A loop over so many items, each read by [item] *)
and over st env v size item body go =
  loop st env ~var:(Some v) body go (fun i round ->
      C.For ({ C.ftype = Some "std::int64_t"; fvar = i; fstart = id "0"; fcond = C.Bin ("<", id i, size); fstep = C.Post ("++", id i) }, round))
    (fun env i k -> item env i (fun env v -> k env (Some v)))

(* What the rounds of a loop begin with and find each time anew, before the loop: the tests and the locals that name nothing a round
   changes. Nothing is stored in a round, so what was read is so to the end; and where one of these tests leaves before the loop, nothing
   was done. What such a test guards (a null, a class, a divisor) names the same values as it does: it is moved with it, in its order. *)
and before_rounds ~leave ~out ~changed (round : C.stmt list) =
  let rec names (e : C.expr) = match e with
    | C.Id t -> [ t ]
    | C.Line _ -> []
    | C.Call (f, xs) -> names f @ List.concat_map names xs
    | C.Bin (_, a, b) | C.Index (a, b) -> names a @ names b
    | C.Un (_, a) | C.Dot (a, _) | C.Arrow (a, _) | C.Post (_, a) | C.Lined (_, a) -> names a
    | C.Cond (a, b, c) -> names a @ names b @ names c
    | C.Braced (_, xs) | C.Rows (_, _, xs) -> List.concat_map names xs in
  let changed = ref ("snakehead::quick_poll" :: changed) in
  let fixed e = not (List.exists (fun n -> List.exists (fun c -> n = c || Shadow.mentions c n) !changed) (names e)) in
  (* [set]: the locals that the next test gives a value *)
  let rec go moved kept set = function
    | ({ C.st = C.Decl (ty, n, C.Eq c); _ } as s) :: rest when String.starts_with ~prefix:"const " ty || String.ends_with ~suffix:"* const" ty ->
      if set <> [] then stop moved kept set (s :: rest)
      else if fixed c then go (s :: moved) kept [] rest
      else (changed := n :: !changed; go moved (s :: kept) [] rest)
    | ({ C.st = C.Decl (_, _, C.Eq _); _ } as s) :: rest -> go moved kept (s :: set) rest
    | ({ C.st = (C.Check (c, _) | C.If (c, _, [])); _ } as s) :: rest when leaves s ->
      let own = List.filter_map (fun (d : C.stmt) -> match d.C.st with C.Decl (_, n, _) -> Some n | _ -> None) set in
      if fixed c && List.for_all (fun n -> List.mem n (names c)) own then go (List.concat [ [ line (C.If (c, out, [])) ]; set; moved ]) kept [] rest
      else (changed := own @ !changed; go moved ((s :: set) @ kept) [] rest)
    | rest -> stop moved kept set rest
  and stop moved kept set rest = (List.rev moved, List.rev_append kept (List.rev_append set rest))
  and leaves (s : C.stmt) = match s.C.st with
    | C.If (_, a, []) -> a = leave
    | C.Check (_, one) -> [ one ] = leave
    | _ -> false in
  go [] [] [] round

(* A loop. What a round changes in the names of the function is carried in locals of the loop's own, each of one kind: of the kind that the name's
   value has before the loop, or all of them as Anys. Nothing is made or stored in a round. *)
and loop st env ~var ?test:while_ body go head element =
  st.worth <- true;
  let assigned =
    let all = ref [] in
    let add (v : var) = if not (List.exists (fun (w : var) -> w.vid = v.vid) !all) && Option.fold ~none:true ~some:(fun (w : var) -> w.vid <> v.vid) var then all := v :: !all in
    let rec walk (s : stmt) =
      (match s.s with
       | Assign (v, _) | AugLocal (v, _, _) | ForList (v, _, _) | ForRange (v, _, _, _, _) | ForIter (v, _, _) -> add v
       | Unpack (vs, _) -> List.iter add vs
       | _ -> ());
      List.iter (List.iter walk) (stmt_blocks s) in
    List.iter walk body;
    List.rev !all in
  let attempt ~anys =
    let env = tick st env 4 in
    let left = fresh st.fx "left" and i = fresh st.fx "i" in
    (* (one with no value before the loop is one that nothing reads before it is given one) *)
    let carried = List.filter_map (fun (v : var) ->
        let stem = v.vname in
        let kind = match Option.map (known env) (List.assoc_opt v.vid env.vars) with
          | Some (Num c) when not anys || v.vty = TInt -> Some ("std::int64_t", c, `Num)
          | Some (Flo c) when not anys || v.vty = TFloat -> Some ("double", c, `Flo)
          | Some (Boo c) when not anys || v.vty = TBool -> Some ("bool", c, `Boo)
          | Some value when v.vty = TAny -> Some ("snakehead::Any", any st env value, `Dyn)
          | Some _ -> raise No
          | None -> (match v.vty with
              | TInt -> Some ("std::int64_t", id "0", `Num)
              | TFloat -> Some ("double", id "0.0", `Flo)
              | TBool -> Some ("bool", id "false", `Boo)
              | TAny -> Some ("snakehead::Any", id "{}", `Dyn)
              | _ -> None) in
        Option.map (fun (ty, first, kind) -> (v, fresh st.fx stem, ty, first, kind)) kind) assigned in
    let back kind c = match kind with `Num -> Num c | `Flo -> Flo c | `Boo -> Boo c | `Dyn -> Dyn c in
    let without vars (v : var) = List.remove_assoc v.vid vars in
    (* the names as the locals have them now *)
    let rec current env vs k = match vs with
      | [] -> k env
      | ((v : var), n, ty, _, kind) :: vs -> hold st env ty v.vname (id n) (fun env c -> current { env with vars = (v.vid, back kind c) :: without env.vars v } vs k) in
    let start = { env with vars = List.filter (fun (n, _) -> not (List.exists (fun (v : var) -> v.vid = n) assigned)) env.vars } in
    let start = match var with Some v -> { start with vars = without start.vars v } | None -> start in
    let keep how (before : env) (e : env) =
      if List.length e.stores <> List.length env.stores || List.length e.puts <> List.length env.puts
         || List.exists (fun (n, fields) -> match List.assoc_opt n e.heap with Some now -> now != fields | None -> true) env.heap then raise No;
      List.filter_map (fun ((v : var), n, _, _, kind) ->
          match List.assoc_opt v.vid e.vars with
          | None -> None
          | Some value when (match List.assoc_opt v.vid before.vars with Some old -> old == value | None -> false) -> None
          | Some value ->
            let c = match kind, value with
              | `Num, Num c | `Flo, Flo c | `Boo, Boo c -> c
              | `Dyn, value -> any st e value
              | _ -> raise No in
            Some (line (C.ExprS (C.Bin ("=", id n, c))))) carried
      @ [ line how ] in
    let leave = [ line (C.ExprS (C.Bin ("=", id left, id "true"))); line C.Break ] in
    let round =
      let inner = { start with leave; looping = true } in
      test st inner (C.Call (id "snakehead::quick_poll", [])) (fun env ->
          current env carried (fun env ->
              element env (id i) (fun env value ->
                  let env = match var, value with Some v, Some value -> { env with vars = (v.vid, value) :: env.vars } | _ -> env in
                  let inner = { env with next = Some (keep C.Continue env); out = Some (keep C.Break env) } in
                  match while_ with
                  | None -> run st inner body
                  | Some c -> cond st inner c ~yes:(fun env -> run st env body) ~no:(keep C.Break env)))) in
    let rest = test st { start with next = env.next; out = env.out } (id left) (fun env -> current env carried go) in
    let first, round = before_rounds ~leave ~out:env.leave ~changed:(left :: i :: List.map (fun (_, n, _, _, _) -> n) carried) round in
    first
    @ line (C.Decl ("bool", left, C.Eq (id "false")))
    :: List.map (fun (_, n, ty, first, _) -> line (C.Decl (ty, n, C.Eq first))) carried
    @ [ line (head i round) ] @ rest in
  match attempt ~anys:false with
  | code -> code
  | exception No -> attempt ~anys:true

(* What waits for fields is stored *)
let stored st env =
  (* (a field stored twice in one object: the last alone) *)
  let rec last seen = function
    | [] -> []
    | s :: more when List.exists (fun t -> t.obj = s.obj && t.fld == s.fld) seen -> last seen more
    | s :: more -> s :: last (s :: seen) more in
  List.rev_map (fun s ->
      line (C.ExprS (C.Call (id (Printf.sprintf "snakehead::quick_store<%s>" (cty s.fld.fty)),
                             [ s.obj; C.Arrow (s.obj, Semantic.Names.cpp s.fld.fname); as_type st env s.fld.fty s.what ])))) (last [] env.stores)

(* What waits is stored, and the value given: [how] of its C++, None where [t] is None's type *)
let finish t st env (v : value) ~(how : C.expr option -> C.stmt list) : C.stmt list =
  st.ends <- st.ends + 1;
  st.placed <- [];
  st.ending <- true;
  Fun.protect ~finally:(fun () -> st.ending <- false) @@ fun () ->
  let result = match t, v with
    | TNone, _ -> None
    | t, v -> Some (as_type st env t v) in
  (* (an object made for the result is made after what was stored, and reads none of it) *)
  let stores = stored st env in
  stores @ how result

let allowed () = !Quick.enabled && !Syntax.Int_mode.bigint && not (!Syntax.Threads.on || !Semantic.Relations.host_threads || !host_trace)

(* How numbers are taken: their values as doubles, whatever they are; floats; any *)
type kinds = Reals | Floats | Ints | Any_numbers

let state ?(puts_wait = false) fx (m : module_) ~global ~outer ~most ~kinds ~counted =
  { fx; mine = m; ints = kinds = Ints; puts_wait; floats = (kinds = Reals || kinds = Floats); reals = kinds = Reals; global; outer; most; total = 0; depth = counted; ends = 0; worth = false; numbers = false; makes = false; ids = 0; ending = false; placed = [] }

let around ?self ~counted ret =
  { self; vars = []; heap = []; doubles = []; facts = []; stores = []; puts = []; counted; nested = 0; cost = 0; leave = [ line C.Break ]; looping = false; ret; next = None; out = None }

(* The code for floats, and that for any numbers where there are any; each runs while [unfinished] *)
let ways ~unfinished (one : kinds -> (st * C.stmt list) option) : C.stmt list =
  (* (numbers that ints perhaps are, where no way gives one: it would leave there) *)
  let first = match one Reals with
    | Some (st, _) as reals when st.numbers -> (match one Floats with Some (other, _) as floats when other.ends > st.ends -> floats | _ -> reals)
    | None -> one Floats
    | first -> first in
  let ways = match first with
    | Some (st, _) as first when st.numbers -> [ first; one Any_numbers ]
    | Some _ as first -> [ first ]
    | None -> [ one Any_numbers ] in
  match List.filter_map Fun.id ways with
  | [] -> []
  | ways ->
    uses_tests := true;
    need "cstdint";
    let depth = List.fold_left (fun n (st, _) -> max n st.depth) 0 ways in
    let makes = List.exists (fun (st, _) -> st.makes) ways in
    let ready = List.filter_map Fun.id
        [ (if depth > 0 then Some (C.Call (rt "quick_room", [ id (string_of_int depth) ])) else None);
          (if makes then Some (C.Un ("!", C.Call (id "snakehead::shadow::step_due", []))) else None) ] in
    let code = List.map (fun (_, code) -> line (C.While (unfinished, code))) ways in
    match ready with
    | [] -> code
    | c :: cs -> [ line (C.If (List.fold_left (fun a b -> C.Bin ("&&", a, b)) c cs, code, [])) ]

let attempt st code = match code () with
  | code when st.worth && st.ends > 0 -> Some (st, code)
  | _ -> None
  | exception (No | Large) -> None

(* The quick way through the function whose body is [body], to be before it; [] where there is none *)
let before fx (m : module_) ~(global : expr -> C.expr option) ~(self : cls option) ~static ~counts ~recursive (sg : signature) (body : stmt list) : C.stmt list =
  if not (allowed ()) || recursive || not (Hashtbl.mem Semantic.Types.dynamic_mods m.mod_name) || body = []
     || List.exists (fun (p : param) -> p.pvar.boxed || p.pvar.vglobal <> None) sg.params
     || (match self with Some c -> not (plain_class c) | None -> false) then []
  else begin
    let counted = if counts then 1 else 0 in
    let self = match self with Some c when not static -> Some (object_ c (id "this")) | Some c -> Some (Class c) | None -> None in
    let one kinds =
      let st = state fx m ~global ~outer:(fun _ -> None) ~most:most_total ~kinds ~counted in
      let ret env v = finish sg.ret st env v ~how:(fun c -> [ line (C.Return c) ]) in
      attempt st (fun () ->
          let rec bind env ps vars = match ps with
            | [] -> run st { env with vars } body
            | (p : param) :: ps -> argument st env p.pname p.pty (id p.pvar.cname_) (fun env v -> bind env ps ((p.pvar.vid, v) :: vars)) in
          bind (around ?self ~counted ret) sg.params []) in
    match ways ~unfinished:(id "true") one with
    | [] -> []
    | code -> line (C.Comment [ "The quick way, which leaves for the body below where a value is not what it takes." ]) :: code
  end

(* -- the quick way of one expression ----------------------------------------------- *)

(* Whether the expressions of the function being lowered have one: where the function has none. Lifetime: a function's lowering *)
let expressions = ref false

(* Their code, which the passes over the function's body do not see: each stands there as a call that gives the value. Lifetime: as above *)
let codes : (string, C.stmt list) Hashtbl.t = Hashtbl.create 8
let mark = "@quick:"

(* The operations of dynamic code in [x], and the calls of the program's methods *)
let rec weight (x : expr) =
  let own = match x.e with
    | Call (Builtin { bk = Dyn spec; _ }, _, _) ->
      let op = List.hd (String.split_on_char ':' spec) in
      if List.mem op binops || List.mem op [ "callmethod"; "eq"; "ne"; "lt"; "le"; "gt"; "ge"; "neg"; "abs"; "getitem" ] then 1 else 0
    | Call ((Method _ | Super _ | Func _ | Ctor _), _, _) -> 1
    | _ -> 0 in
  List.fold_left (fun n y -> n + weight y) own (children x)

(* The statement that gives [into] the value of [x] and sets [finished], where the quick way comes to its end; [into] None: what [x] gives
   is dropped *)
let expression fx (m : module_) ~global ~outer ~(self : cls option) (x : expr) ~into ~finished : C.stmt option =
  if not (!expressions && allowed ()) || weight x < (if into = None then 1 else 2) then None
  else begin
    let self = Option.bind self (fun c -> if plain_class c then Some (object_ c (id "this")) else None) in
    let one kinds =
      let st = state fx m ~global ~outer ~most:200 ~kinds ~counted:0 in
      let ret env v = finish (if into = None then TNone else x.ty) st env v ~how:(fun c ->
          (match into, c with Some n, Some c -> [ line (C.ExprS (C.Bin ("=", id n, c))) ] | _ -> [])
          @ [ line (C.ExprS (C.Bin ("=", id finished, id "true"))); line C.Break ]) in
      attempt st (fun () -> eval st (around ?self ~counted:0 ret) x ret) in
    match ways ~unfinished:(C.Un ("!", id finished)) one with
    | [] -> None
    | code ->
      let name = mark ^ finished in
      Hashtbl.replace codes name code;
      Some (line (C.ExprS (C.Bin ("=", id (Option.value into ~default:finished), C.Call (id name, [])))))
  end

(* -- the quick rounds of a loop ------------------------------------------------------ *)

(* The functions of the runtime's that a quick way reads a list's items by, and its length *)
let item_readers = List.map (fun f -> "snakehead::dyn::" ^ f) [ "quick_item"; "quick_item_of"; "quick_part"; "quick_contains" ]
let length_readers = List.map (fun f -> "snakehead::dyn::" ^ f) [ "quick_size"; "quick_length"; "quick_length_of" ]

(* What a name of the function's is carried as by the rounds *)
type carried = [ `Num | `Flo | `Boo | `Dyn ]

(* What a loop goes over *)
type source =
  | Items of C.expr * ty   (* a list, and its items' type *)
  | Looped of C.expr   (* a snakehead::dyn::Loop over a list or a tuple *)
  | Counted   (* a range() by 1 *)

(* The rounds of an innermost loop that go as they nearly always do, to be before it (docs/design/any-lists.md): from [at], a std::int64_t
   of the function's, to the end of a block of rounds, or to the first that does not. That one the loop itself does, and what follows.

   Lemma (a round is done whole or not at all). A round reads, and computes in locals of its own; what it gives the function's names, fields and lists is
   given after its last test. So where it leaves, by a test, a break or a return, nothing of that round has happened.

   [inside]: a local that nothing reads after a round. [stop]: the end of all rounds, asked at the beginning of a block. [more]: set where the block was
   done to its end. The result: the statement that stands for the code (codes), and the locals of the function that may hold an
   object now, which the caller writes where Shadow sees it. *)
let rounds fx (m : module_) ~global ~outer ~(self : cls option) ~(inside : var -> bool) (source : source) (v : var) ~at ~stop ~more (body : stmt list) =
  let innermost = ref true and assigned = ref [] in
  let add (v : var) = if not (List.exists (fun (w : var) -> w.vid = v.vid) !assigned) then assigned := v :: !assigned in
  List.iter (iter_own_stmt (fun s -> match s.s with
      | While _ | ForRange _ | ForList _ | ForIter _ | Try _ | With _ -> innermost := false
      | Assign (v, _) | AugLocal (v, _, _) -> add v
      | Unpack (vs, _) -> List.iter add vs
      | _ -> ())) body;
  if not (!expressions && allowed () && !innermost) then None
  else begin
    if source <> Counted then add v;
    let carried = List.filter (fun v -> not (inside v)) (List.rev !assigned) in
    let read_in (v : var) (x : expr) = let found = ref false in iter_expr (fun y -> match y.e with Local w when w.vid = v.vid -> found := true | _ -> ()) x; !found in
    let rec reads v (s : stmt) =
      (match s.s with AugLocal (w, _, _) -> w.vid = v.vid | _ -> false) || List.exists (read_in v) (stmt_exprs s) || List.exists (List.exists (reads v)) (stmt_blocks s) in
    (* given a value by each round, before any is read *)
    let given (w : var) =
      w.vid = v.vid
      || let rec go = function
          | s :: rest -> (match s.s with
              | Assign (u, x) when u.vid = w.vid -> not (read_in w x)
              | Unpack (us, x) when List.exists (fun (u : var) -> u.vid = w.vid) us -> not (read_in w x)
              | Assign _ | AugLocal _ | Unpack _ | SetField _ | AugField _ | SetIndex _ | AugIndex _ | ExprStmt _ | Pass -> not (reads w s) && go rest
              | _ -> false)
          | [] -> false in
        go body in
    let place (v : var) = match outer { e = Local v; ty = v.vty; loc = Syntax.Ast.no_loc } with Some c -> c | None -> raise No in
    let self = Option.bind self (fun c -> if plain_class c then Some (object_ c (id "this")) else None) in
    let one kinds =
      let st = state ~puts_wait:true fx m ~global ~outer:(fun x -> match x.e with Local w when List.exists (fun (u : var) -> u.vid = w.vid) !assigned -> None | _ -> outer x) ~most:200 ~kinds ~counted:0 in
      attempt st (fun () ->
          let quiet = [ line C.Break ] in
          let env = { (around ?self ~counted:0 (fun _ _ -> quiet)) with leave = quiet } in
          (* (what a name begins with, what it is given in the end: an int of 64 bits, which is a big one past 62) *)
          let names = List.map (fun (v : var) ->
              let into, machine = place v in
              let n = fresh fx v.vname in
              let fresh_ = given v in
              let decl ty zero = line (C.Decl (ty, n, C.Eq zero)) in
              let tested ty zero f = if fresh_ then [ decl ty zero ] else [ decl ty zero; line (C.Check (C.Un ("!", C.Call (id f, [ into; id n ])), line C.Break)) ] in
              let plain ty zero = [ decl ty (if fresh_ then zero else into) ] in
              let (kind : carried), first, last = match v.vty with
                | TAny when st.ints && not fresh_ && List.exists (reads v) body -> `Num, tested "std::int64_t" (id "0") "snakehead::dyn::quick_small", C.Call (rt "box", [ C.Call (rt "Int", [ id n ]) ])
                | TAny -> `Dyn, plain "snakehead::Any" (id "{}"), id n
                | TInt when machine -> `Num, plain "std::int64_t" (id "0"), id n
                | TInt -> `Num, tested "std::int64_t" (id "0") "snakehead::quick_int", C.Call (rt "Int", [ id n ])
                | TFloat -> `Flo, plain "double" (id "0.0"), id n
                | TBool -> `Boo, plain "bool" (id "false"), id n
                | _ -> raise No in
              (v, n, kind, first, line (C.ExprS (C.Bin ("=", into, last))), fresh_)) carried in
          let k = fresh fx "i" and stop_ = fresh fx "end" in
          let effects = ref [] in   (* what reads what a round changes, which is then not moved before the loop *)
          let fields = ref false in
          (* a round's end: the names' values, of the kind that each is carried as, and then all at once *)
          let keep (before : env) (e : env) =
            st.ends <- st.ends + 1;
            let rec go e vs sets = match vs with
              | [] ->
                let sets = List.rev sets in
                if e.stores <> [] then fields := true;
                if e.puts <> [] then effects := item_readers @ !effects;
                (match asks_length e with () -> () | exception No -> effects := length_readers @ !effects);
                let set_fields = stored st e in
                set_fields @ List.rev e.puts @ sets @ [ line C.Continue ]
              | ((v : var), n, kind, _, _, _) :: vs ->
                let set env c = go env vs (line (C.ExprS (C.Bin ("=", id n, c))) :: sets) in
                match List.assoc_opt v.vid e.vars, (kind : carried) with
                | None, _ -> raise No
                | Some value, _ when (match List.assoc_opt v.vid before.vars with Some old -> old == value | None -> false) -> go e vs sets
                | Some value, `Dyn -> set e (any st e value)
                | Some value, `Num -> convert st e TInt value (fun e v -> match v with Num c -> set e c | _ -> raise No)
                | Some value, `Flo -> convert st e TFloat value (fun e v -> match v with Flo c -> set e c | _ -> raise No)
                | Some value, `Boo -> convert st e TBool value (fun e v -> match v with Boo c -> set e c | _ -> raise No) in
            go e names [] in
          (* the names as they are at the round's start. (A name that a round gives a value first has none.) *)
          let rec current env vs next = match vs with
            | [] -> next env
            | (_, _, _, _, _, true) :: vs -> current env vs next
            | ((v : var), n, kind, _, _, false) :: vs ->
              let ty = match kind with `Num -> "std::int64_t" | `Flo -> "double" | `Boo -> "bool" | `Dyn -> "snakehead::Any" in
              hold st env ty v.vname (id n) (fun env c ->
                  let value = match kind with `Num -> Num c | `Flo -> Flo c | `Boo -> Boo c | `Dyn -> Dyn c in
                  current { env with vars = (v.vid, value) :: env.vars } vs next) in
          let element env next = match source with
            (* (it begins at 0 or above: [first]) *)
            | Counted -> hold st env "std::int64_t" v.vname (id k) (fun env c -> next (learn env c (Num (id "0"))) (Num c))
            | Items (c, t) -> of_type st env v.vname t (dyn "quick_item" [ c; id k ]) next
            | Looped c -> st.worth <- true; hold st env "snakehead::Any" v.vname (C.Call (C.Dot (c, "quick_item"), [ id k ])) (fun env c -> next env (Dyn c)) in
          let round = current { env with out = Some (fun _ -> quiet) } names (fun env -> element { env with next = Some (keep env) } (fun env value -> run st { env with vars = (v.vid, value) :: env.vars } body)) in
          let moved, round =
            if !fields then ([], round)
            else before_rounds ~leave:quiet ~out:quiet ~changed:(!effects @ k :: List.map (fun (_, n, _, _, _, _) -> n) names) round in
          let first = List.concat_map (fun (_, _, _, first, _, _) -> first) names in
          let always = List.filter_map (fun (_, _, _, _, set, fresh_) -> if fresh_ then None else Some set) names
          and after_one = List.filter_map (fun (_, _, _, _, set, fresh_) -> if fresh_ then Some set else None) names in
          [ line (C.Decl ("const std::int64_t", stop_, C.Eq (C.Call (rt "range_block_end", [ id at; stop; id "1" ])))) ]
          @ (if source = Counted then [ line (C.Check (C.Bin ("<", id at, id "0"), line C.Break)) ] else [])
          @ first
          @ [ line (C.Decl ("std::int64_t", k, C.Eq (id at))) ]
          @ moved
          @ [ line (C.For ({ C.ftype = None; fvar = ""; fstart = id ""; fcond = C.Bin ("<", id k, id stop_); fstep = C.Post ("++", id k) }, round)) ]
          @ always
          @ (if after_one = [] then [] else [ line (C.If (C.Bin ("!=", id k, id at), after_one, [])) ])
          @ [ line (C.ExprS (C.Bin ("=", id at, id k))); line (C.ExprS (C.Bin ("=", id more, C.Bin ("==", id k, id stop_)))); line C.Break ]) in
    let ways = match one Floats with
      | Some (st, _) as floats when st.numbers -> [ one Ints; floats; one Any_numbers ]
      | _ -> [ one Any_numbers ] in
    match List.filter_map Fun.id ways with
    | [] -> None
    | ways ->
      uses_tests := true;
      need "cstdint";
      let depth = List.fold_left (fun n (st, _) -> max n st.depth) 0 ways in
      let code = List.map (fun (_, code) -> line (C.While (C.Un ("!", id more), code))) ways in
      let code = if depth = 0 then code else [ line (C.If (C.Call (rt "quick_room", [ id (string_of_int depth) ]), code, [])) ] in
      let name = mark ^ more in
      Hashtbl.replace codes name code;
      let kept = List.filter_map (fun (v : var) -> if v.vty = TAny then Some (fst (place v)) else None) carried in
      Some (line (C.ExprS (C.Bin ("=", id more, C.Call (id name, [])))), kept)
  end
let rounds fx m ~global ~outer ~self ~inside source v ~at ~stop ~more body =
  try rounds fx m ~global ~outer ~self ~inside source v ~at ~stop ~more body with No -> None

(* The body with the code in its places *)
let rec put (b : C.stmt list) : C.stmt list =
  if Hashtbl.length codes = 0 then b
  else List.concat_map (fun (x : C.stmt) ->
      let be st = [ { x with C.st = st } ] in
      match x.C.st with
      | C.ExprS (C.Bin ("=", _, C.Call (C.Id name, []))) when Hashtbl.mem codes name -> Hashtbl.find codes name
      (* (kept in its root where it is assigned: Shadow) *)
      | C.ExprS (C.Call (keep, [ slot; C.Bin ("=", v, C.Call (C.Id name, [])) ])) when Hashtbl.mem codes name ->
        Hashtbl.find codes name @ be (C.ExprS (C.Call (keep, [ slot; v ])))
      | C.TryGuard (a, hs, o, f) -> be (C.TryGuard (put a, List.map (fun (t, v, h) -> (t, v, put h)) hs, Option.map put o, Option.map put f))
      | C.WithGuard (m, t, v, a, after, l) -> be (C.WithGuard (m, t, v, put a, put after, l))
      | C.If (c, a, d) -> be (C.If (c, put a, put d))
      | C.While (c, a) -> be (C.While (c, put a))
      | C.For (h, a) -> be (C.For (h, put a))
      | C.ForEach (t, n, r, a) -> be (C.ForEach (t, n, r, put a))
      | C.Block a -> be (C.Block (put a))
      | C.Switch (c, a) -> be (C.Switch (c, put a))
      | C.Check (c, one) -> (match put [ one ] with [ one ] -> be (C.Check (c, one)) | several -> be (C.If (c, several, [])))
      | _ -> [ x ]) b
