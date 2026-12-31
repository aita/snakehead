(* SPDX-License-Identifier: MIT *)
(* A quick copy of an innermost range() loop, before the loop itself (docs/design/quick-loops.md).

       for x in range(a, b): g[x, y] = g[x - 1, y] * k        (the methods of g over an array of floats)

   The copy computes a round on machine integers and doubles, the bodies of the small methods it calls in place, and what does
   not change in the loop is read and tested once for each block of rounds. It is no proof of anything: it tests all that the
   loop would (an int that is not small, a result past 64 bits, an index out of range, a field not set, an object of another
   class, an exception raised), and at the first that is not as it wants it stops. The loop itself then starts at that round.

       for i in range(a, b): total += x[col[i]] * val[i]      (a float local; col an array of ints)
       for k in range(a, b): m[i][k] -= m[i][j] * m[j][k]     (m's rows in a list of arrays, by an index that stays)

       data[j] = data[i] - w; data[i] += w                    (several stores, and floats and ints kept in names)

   Lemma (a round is done whole or not at all). What a round tests is ints alone: small, in range. All of its tests come first, and
   nothing after them can fail: floats read, computed and stored into arrays or locals, in the order that the program has. So where the copy stops
   in a round, the round has done nothing, and the loop does it from its start: its value, its exception and its traceback are the
   loop's own. A store changes no int, no field, no list and no array's length, so the tests may go before it, and no code of the program's runs in
   the copy but at its safe point, after which all is read again: so what was read for a block holds for all of it. A name that a round
   gives a value has the last round's after the copy, as it has where the loop itself stops there.

   Not in a program with threads, whose arrays and fields other threads may change. *)

open Hir
module C = Cppgen.Cpp
module A = Syntax.Ast
open Cnames
open Lctx

(* -X no-opt=quick, and a build for size. Lifetime: the process; the command sets it *)
let enabled = ref true

(* The body is not one that has a quick copy *)
exception No

(* An int, by how it is computed: [X] is the loop's variable, [Read] a small int read for the block, by the name that has it,
   [Wide] a std::int64_t of the function around, [Item] an item of an array of ints, read in each round, by its name *)
type int_ = X | Read of string | Wide of string | Item of string | Const of int64 | Op of A.binop * int_ * int_

type value =
  | Num of int_
  | Flo of C.expr
  | Obj of C.expr * cls
  | Arr of { items : string; len : string }   (* an array of floats, by the names of its items' place and of its length *)
  | Ints of string   (* an array of ints, by the name of its quick form *)
  | Rows of C.expr   (* a list of arrays of floats *)
  | Tup of value list
  | Boxed of value   (* an Any that holds it *)

(* What a round does *)
type effect_ =
  | Into of { arr : string; index : int_; at : C.expr; value : C.expr }   (* the array, the index, its C++ and the value *)
  | Local_float of C.expr * C.expr   (* the local, and its new value *)

type step =
  | Do of C.stmt   (* a double computed *)
  | Load of { into : string; arr : string; index : int_; at : C.expr }
  | Store of effect_

type state = {
  fx : fctx;
  loop_var : var;
  x : string;   (* the copy's counter *)
  outer : expr -> C.expr * bool;   (* a name of the function around: its C++, and whether that is a std::int64_t *)
  mutable block : C.stmt list;   (* what is done once for a block, the last first *)
  mutable tests : C.stmt list;   (* what is done first in each round, of ints alone, the last first *)
  mutable round : step list;   (* ... and after it, the last first *)
  assigned : int list;   (* the names that a round gives a value *)
  mutable given : (var * value) list;   (* ... the values that they have at its end *)
  ints : (int_, C.expr) Hashtbl.t;
  known : (C.expr, value) Hashtbl.t;   (* the fields read *)
  tested : (C.expr, unit) Hashtbl.t;
  mutable steps : int;
  mutable depth : int;   (* the most activations at once that count *)
}

let most_steps = 200
let most_nested = 4

let rec fixed = function X | Item _ -> false | Read _ | Wide _ | Const _ -> true | Op (_, a, b) -> fixed a && fixed b

let id s = C.Id s
let call f xs = C.Call (id ("snakehead::" ^ f), xs)

let count st =
  st.steps <- st.steps + 1;
  if st.steps > most_steps then raise No

(* an int computed *)
let add st ~once (s : C.stmt) = count st; if once then st.block <- s :: st.block else st.tests <- s :: st.tests
let compute st (s : C.stmt) = count st; st.round <- Do s :: st.round
let effect_ st e = count st; st.round <- Store e :: st.round

(* the copy stops where [c] *)
let stop_if st ~once (c : C.expr) =
  if not (Hashtbl.mem st.tested c) then begin
    Hashtbl.replace st.tested c ();
    count st;
    (* (tests with nothing between them are one) *)
    let stop c = C.s (C.Check (c, C.s C.Break)) in
    if once then
      st.block <- (match st.block with
          | { C.st = C.Check (c', { C.st = C.Break; _ }); _ } :: more -> stop (C.Bin ("||", c', c)) :: more
          | all -> stop c :: all)
    else
      st.tests <- (match st.tests with
          | { C.st = C.Check (c', { C.st = C.Break; _ }); _ } :: more -> stop (C.Bin ("||", c', c)) :: more
          | all -> stop c :: all)
  end

let rec int_cpp st (n : int_) : C.expr =
  match n with
  | X -> id st.x
  | Read s | Wide s | Item s -> id s
  | Const k -> id (int_literal k)
  | Op (op, a, b) ->
    match Hashtbl.find_opt st.ints n with
    | Some c -> c
    | None ->
      let once = fixed n in
      let ca = int_cpp st a in
      let cb = int_cpp st b in
      let small = function X | Read _ -> true | _ -> false in
      let near = function Const k -> Int64.compare (Int64.abs k) 0x40000000L < 0 && k <> Int64.min_int | _ -> false in
      let t = fresh st.fx "n" in
      let sign = match op with A.Add -> "+" | A.Sub -> "-" | A.Mult -> "*" | _ -> raise No in
      if op <> A.Mult && small a && near b then add st ~once (C.s (C.Decl ("const std::int64_t", t, C.Eq (C.Bin (sign, ca, cb)))))
      else begin
        add st ~once (C.s (C.Decl ("std::int64_t", t, C.Eq (id "0"))));
        let f = match op with A.Add -> "quick_add" | A.Sub -> "quick_sub" | _ -> "quick_mul" in
        stop_if st ~once (C.Un ("!", call f [ ca; cb; id t ]))
      end;
      Hashtbl.replace st.ints n (id t);
      id t

(* A small int read once for the block *)
let small_int st stem (c : C.expr) =
  match Hashtbl.find_opt st.known c with
  | Some v -> v
  | None ->
    let t = fresh st.fx stem in
    add st ~once:true (C.s (C.Decl ("std::int64_t", t, C.Eq (id "0"))));
    stop_if st ~once:true (C.Un ("!", call "quick_int" [ c; id t ]));
    let v = Num (Read t) in
    Hashtbl.replace st.known c v;
    v

let array_items st stem (c : C.expr) =
  match Hashtbl.find_opt st.known c with
  | Some v -> v
  | None ->
    let t = fresh st.fx stem in
    let len = fresh st.fx (stem ^ "_len") in
    add st ~once:true (C.s (C.Decl ("double*", t, C.Eq (id "nullptr"))));
    add st ~once:true (C.s (C.Decl ("std::int64_t", len, C.Eq (id "0"))));
    stop_if st ~once:true (C.Un ("!", call "quick_items" [ c; id t; id len ]));
    let v = Arr { items = t; len } in
    Hashtbl.replace st.known c v;
    v

let array_ints st stem (c : C.expr) =
  match Hashtbl.find_opt st.known c with
  | Some v -> v
  | None ->
    let t = fresh st.fx stem in
    add st ~once:true (C.s (C.Decl ("snakehead::QuickInts", t, C.Eq (id "{}"))));
    stop_if st ~once:true (C.Un ("!", call "quick_ints" [ c; id t ]));
    let v = Ints t in
    Hashtbl.replace st.known c v;
    v

(* The array at an index of a list that stays the same in the loop *)
let row st (rows : C.expr) (index : int_) =
  if not (fixed index) then raise No;
  let at = int_cpp st index in
  let c = call "quick_row" [ rows; at ] in
  match Hashtbl.find_opt st.known c with
  | Some v -> v
  | None ->
    let t = fresh st.fx "row" in
    let len = fresh st.fx "row_len" in
    add st ~once:true (C.s (C.Decl ("double*", t, C.Eq (id "nullptr"))));
    add st ~once:true (C.s (C.Decl ("std::int64_t", len, C.Eq (id "0"))));
    stop_if st ~once:true (C.Un ("!", call "quick_row" [ rows; at; id t; id len ]));
    let v = Arr { items = t; len } in
    Hashtbl.replace st.known c v;
    v

let plain_class (c : cls) =
  c.ckind = CKPlain && not c.value && c.chost = None && not c.cbuiltin && c.tparams = [] && c.targs = [] && c.origin = None

let field st (o : C.expr) (k : cls) (f : field) =
  let owner = match field_owner k f.fname with Some g -> g | None -> raise No in
  if not (plain_class k && plain_class owner) || is_defaultable owner f.fname || is_instance_attribute owner f.fname then raise No;
  let n = Semantic.Names.cpp f.fname in
  (match bit_field k f.fname with
   | Some (g, bit) ->
     stop_if st ~once:true (C.Un ("!", call "field_is_set" [ o; id ("&" ^ cls_cpp g ^ "::fields_set_"); id (string_of_int bit) ]))
   | None -> ());
  let c = C.Arrow (o, n) in
  match f.fty with
  | TInt when Semantic.Field_ranges.is_machine k f ->
    (match Hashtbl.find_opt st.known c with
     | Some v -> v
     | None ->
       let t = fresh st.fx n in
       add st ~once:true (C.s (C.Decl ("const std::int64_t", t, C.Eq c)));
       let v = Num (Read t) in
       Hashtbl.replace st.known c v; v)
  | TInt -> small_int st n c
  | TFloat ->
    (match Hashtbl.find_opt st.known c with
     | Some v -> v
     | None ->
       let t = fresh st.fx n in
       add st ~once:true (C.s (C.Decl ("const double", t, C.Eq c)));
       let v = Flo (id t) in
       Hashtbl.replace st.known c v; v)
  | TArray TFloat -> array_items st n c
  | TArray TInt -> array_ints st n c
  | TList (TArray TFloat) -> Rows c
  | _ -> raise No

let load_int st ints index =
  let at = int_cpp st index in
  stop_if st ~once:(fixed index) (C.Un ("!", call "quick_inside" [ at; id (ints ^ ".size") ]));
  let t = fresh st.fx "at" in
  add st ~once:false (C.s (C.Decl ("const std::int64_t", t, C.Eq (call "quick_int_item" [ id ints; at ]))));
  Num (Item t)

let load st ~arr ~len index =
  let once = fixed index in
  let at = int_cpp st index in
  stop_if st ~once (C.Un ("!", call "quick_inside" [ at; id len ]));
  count st;
  let into = fresh st.fx "item" in
  st.round <- Load { into; arr; index; at } :: st.round;
  Flo (id into)

let sign = function A.Add -> "+" | A.Sub -> "-" | A.Mult -> "*" | _ -> raise No

type env = {
  self : value option; vars : (int * value) list; nested : int; counted : int;
  gives : var option;   (* the name whose value is that of statements in the place of a call (Opt.Inline) *)
}

let rec eval st env (x : expr) : value =
  match x.e with
  | Local v when List.mem_assoc v.vid env.vars -> List.assoc v.vid env.vars
  | Self when env.self <> None -> Option.get env.self
  | (Local _ | Self) when env.nested > 0 -> raise No   (* (a module's variable, a local not given a value yet) *)
  | Local v when v.vid = st.loop_var.vid -> Num X
  | Local v when v.boxed || v.vglobal <> None || v.vmaybe || v.vforward <> None || (List.mem v.vid st.assigned && x.ty <> TFloat) -> raise No
  | Local _ | Self -> (
    let c, machine = st.outer x in
    match x.ty with
    | TInt when machine -> (match c with C.Id s -> Num (Wide s) | _ -> raise No)
    | TInt -> small_int st (match x.e with Local v -> v.vname | _ -> "n") c
    (* (one that the round gives a value later: as it is now) *)
    | TFloat when (match x.e with Local v -> List.mem v.vid st.assigned | _ -> false) ->
      let t = fresh st.fx "was" in
      compute st (C.s (C.Decl ("const double", t, C.Eq c)));
      Flo (id t)
    | TFloat -> Flo c
    | TClass k when plain_class k -> Obj (c, k)
    | TArray TFloat -> array_items st "items" c
    | TArray TInt -> array_ints st "ints" c
    | TList (TArray TFloat) -> Rows c
    | _ -> raise No)
  | Int k -> Num (Const k)
  | Float _ -> Flo (fst (st.outer x))
  | Field (o, _, f) -> (match eval st env o with Obj (c, k) -> field st c k f | _ -> raise No)
  | TupleLit xs -> Tup (List.map (eval st env) xs)
  | Arith (((A.Add | A.Sub | A.Mult) as op), a, b) when x.ty = TInt ->
    let a = eval st env a in
    let b = eval st env b in
    (match (a, b) with Num a, Num b -> let n = Op (op, a, b) in ignore (int_cpp st n); Num n | _ -> raise No)
  | Arith (((A.Add | A.Sub | A.Mult) as op), a, b) when x.ty = TFloat ->
    let a = eval st env a in
    let b = eval st env b in
    count st;
    let sign = match op with A.Add -> "+" | A.Sub -> "-" | _ -> "*" in
    (match (a, b) with Flo a, Flo b -> Flo (C.Bin (sign, a, b)) | _ -> raise No)
  | Neg a when x.ty = TFloat -> (match eval st env a with Flo a -> count st; Flo (C.Un ("-", a)) | _ -> raise No)
  | Index (l, i) when l.ty = TArray TFloat && i.ty = TInt ->
    let l = eval st env l in
    let i = eval st env i in
    (match (l, i) with Arr { items; len }, Num i -> load st ~arr:items ~len i | _ -> raise No)
  | Index (l, i) when (l.ty = TArray TInt || l.ty = TList (TArray TFloat)) && i.ty = TInt ->
    let l = eval st env l in
    let i = eval st env i in
    (match (l, i) with
     | Ints t, Num i -> load_int st t i
     | Rows c, Num i -> row st c i
     | _ -> raise No)
  | Call (Builtin { bk = AnyBox; _ }, [ a ], _) -> (match eval st env a with Flo _ as v -> Boxed v | _ -> raise No)
  | Call (Builtin { bk = AnyGet TFloat | DynTo (TFloat, _); _ }, [ a ], _) -> (match eval st env a with Boxed (Flo _ as v) -> v | _ -> raise No)
  | Call (Method m, o :: xs, _) -> (match method_call st env m o xs with Some v -> v | None -> raise No)
  | Comp (b, v) when taken_in v -> (match run st { env with gives = Some v } b with Some v -> v | None -> raise No)
  | _ -> raise No

(* The body of the method in place. One that a class below overrides is this one of an object of just this class *)
and method_call st env (m : meth) (o : expr) xs : value option =
  if env.nested >= most_nested || m.mbody = [] || m.mhost <> None || m.mmono <> [] || not (plain_class m.mcls)
     || List.length xs <> List.length m.msig.params || Semantic.Effects.is_recursive_meth m
     || List.exists (fun (p : param) -> p.pvar.boxed) m.msig.params then raise No;
  let self = eval st env o in
  (match self with
   | Obj (c, k) when m.mvirtual ->
     (match find_method k m.mname with Some own when own == m -> () | _ -> raise No);
     stop_if st ~once:true (C.Bin ("!=", call "type_of" [ c ], id ("&" ^ cls_cpp k ^ "::descriptor")))
   | Obj _ -> ()
   | _ -> raise No);
  (* (a float given is computed once) *)
  let rec named (p : param) v = match v with
    | Flo (C.Id _) -> v
    | Flo c -> let t = fresh st.fx p.pname in compute st (C.s (C.Decl ("const double", t, C.Eq c))); Flo (id t)
    | Boxed v -> Boxed (named p v)
    | _ -> v in
  let args = List.map2 (fun p x -> named p (eval st env x)) m.msig.params xs in
  let counted = env.counted + if Semantic.Effects.counts_meth m then 1 else 0 in
  st.depth <- max st.depth counted;
  run st { self = Some self; vars = List.map2 (fun (p : param) v -> (p.pvar.vid, v)) m.msig.params args; nested = env.nested + 1; counted; gives = None } m.mbody

(* A body whose every way but one raises: what it returns *)
and run st env (body : stmt list) : value option =
  match body with
  | [] -> Option.map (fun (v : var) -> match List.assoc_opt v.vid env.vars with Some value -> value | None -> raise No) env.gives
  | s :: rest ->
    let bind v value = run st { env with vars = (v.vid, value) :: env.vars } rest in
    match s.s with
    | Pass -> run st env rest
    | Return None -> None
    | Return (Some { e = None_; _ }) -> None
    | Return (Some x) -> Some (eval st env x)
    | Assign (v, x) when env.nested = 0 && not (taken_in v) && not v.boxed && v.vglobal = None && v.vid <> st.loop_var.vid && List.mem v.vid st.assigned ->
      let value = match eval st env x with
        | Flo c ->
          let t = fresh st.fx v.vname in
          compute st (C.s (C.Decl ("const double", t, C.Eq c)));
          Flo (id t)
        | Num n -> ignore (int_cpp st n); Num n
        | _ -> raise No in
      st.given <- (v, value) :: List.filter (fun ((w : var), _) -> w.vid <> v.vid) st.given;
      bind v value
    | Assign (v, x) when (env.nested > 0 || taken_in v) && not v.boxed && v.vglobal = None ->
      (match eval st env x with
       | Flo c ->
         let t = fresh st.fx v.vname in
         compute st (C.s (C.Decl ("const double", t, C.Eq c)));
         bind v (Flo (id t))
       | value -> bind v value)
    | Unpack (vs, x) when env.nested > 0 && List.for_all (fun v -> (not v.boxed) && v.vglobal = None) vs ->
      (match eval st env x with
       | Tup values when List.length values = List.length vs ->
         run st { env with vars = List.map2 (fun v value -> (v.vid, value)) vs values @ env.vars } rest
       | _ -> raise No)
    | If (c, a, b) ->
      let raises = function { s = Raise _; _ } :: _ -> true | _ -> false in
      let yes = a @ rest and no = b @ rest in
      if raises no then (hold st env true c; run st env yes)
      else if raises yes then (hold st env false c; run st env no)
      else raise No
    | ExprStmt { e = Call (Method m, o :: xs, _); _ } -> ignore (method_call st env m o xs); run st env rest
    | SetIndex (l, i, x) when l.ty = TArray TFloat && i.ty = TInt ->
      let value = match eval st env x with Flo c -> c | _ -> raise No in
      let l = eval st env l in
      let i = eval st env i in
      (match (l, i) with
       | Arr { items = a; len }, Num i ->
         let at = int_cpp st i in
         stop_if st ~once:(fixed i) (C.Un ("!", call "quick_inside" [ at; id len ]));
         effect_ st (Into { arr = a; index = i; at; value })
       | _ -> raise No);
      run st env rest
    (* (the item is read before the value is computed, as the loop does) *)
    | AugIndex (l, i, ((A.Add | A.Sub | A.Mult) as op), x) when l.ty = TArray TFloat && i.ty = TInt && x.ty = TFloat ->
      let l = eval st env l in
      let i = eval st env i in
      (match (l, i) with
       | Arr { items = a; len }, Num i ->
         let old = match load st ~arr:a ~len i with Flo c -> c | _ -> raise No in
         let value = match eval st env x with Flo c -> c | _ -> raise No in
         effect_ st (Into { arr = a; index = i; at = int_cpp st i; value = C.Bin (sign op, old, value) })
       | _ -> raise No);
      run st env rest
    | AugLocal (v, ((A.Add | A.Sub | A.Mult) as op), x) when env.nested = 0 && v.vty = TFloat && x.ty = TFloat && v.vid <> st.loop_var.vid ->
      let old = match eval st env { x with e = Local v } with Flo c -> c | _ -> raise No in
      let value = match eval st env x with Flo c -> c | _ -> raise No in
      if List.mem v.vid st.assigned then begin
        let t = fresh st.fx v.vname in
        compute st (C.s (C.Decl ("const double", t, C.Eq (C.Bin (sign op, old, value)))));
        st.given <- (v, Flo (id t)) :: List.filter (fun ((w : var), _) -> w.vid <> v.vid) st.given;
        bind v (Flo (id t))
      end
      else (effect_ st (Local_float (old, C.Bin (sign op, old, value))); run st env rest)
    | _ -> raise No

(* The copy goes on only where the condition is [wanted] *)
and hold st env wanted (c : expr) =
  match c.e with
  | And xs when wanted -> List.iter (hold st env true) xs
  | Or xs when not wanted -> List.iter (hold st env false) xs
  | Not a -> hold st env (not wanted) a
  | Truth ({ ty = TBool; _ } as a) -> hold st env wanted a
  | Compare (op, a, b) -> compare st env wanted op a b
  | Chain (xs, ops) when wanted ->
    let rec go xs ops = match (xs, ops) with
      | a :: (b :: _ as more), op :: ops -> compare st env true op a b; go more ops
      | _ -> () in
    go xs ops
  | _ -> raise No

and compare st env wanted op (a : expr) (b : expr) =
  let a = eval st env a in
  let b = eval st env b in
  match (a, b) with
  | Num a, Num b ->
    (* (the test is of what stops the copy) *)
    let sign = match (op, wanted) with
      | A.Lt, true | A.GtE, false -> ">=" | A.LtE, true | A.Gt, false -> ">"
      | A.Gt, true | A.LtE, false -> "<=" | A.GtE, true | A.Lt, false -> "<"
      | A.Eq, true | A.NotEq, false -> "!=" | A.NotEq, true | A.Eq, false -> "=="
      | _ -> raise No in
    let ca = int_cpp st a in
    let cb = int_cpp st b in
    stop_if st ~once:(fixed a && fixed b) (C.Bin (sign, ca, cb))
  | _ -> raise No

(* The variable's value of the round before *)
let rec before = function X -> Op (A.Sub, X, Const 1L) | Item _ -> Item "" | Op (op, a, b) -> Op (op, before a, before b) | n -> n

(* The copy: from [from] to [upto], two locals that hold ints; [from] is then where the loop begins.
   [outer]: a name of the function's, or a float's literal, as C++. [inside]: a name declared in the body, which nothing reads after a round.
   [machine]: the two are std::int64_t. None: the loop has none *)
let copy fx ~(outer : expr -> C.expr * bool) ?(inside = fun (_ : var) -> false) ?(machine = false) (s : stmt) (v : var) ~from ~upto (body : stmt list) : C.stmt list option =
  let one = match body with
    | [ { s = ExprStmt { e = Call (Method _, _, _); _ } | SetIndex _ | AugIndex _ | AugLocal _; _ } ] -> true
    | _ -> false in
  let several =
    List.length body <= 24
    && List.for_all (fun (s : stmt) -> match s.s with Assign _ | SetIndex _ | AugIndex _ | AugLocal _ | Pass -> true | _ -> false) body
    && List.exists (fun (s : stmt) -> match s.s with SetIndex (l, _, _) | AugIndex (l, _, _, _) -> l.ty = TArray TFloat | AugLocal ({ vty = TFloat; _ }, _, _) -> true | _ -> false) body in
  if not (!enabled && (one || several) && !Syntax.Int_mode.bigint) || !Syntax.Threads.on || !Semantic.Relations.host_threads || !host_trace then None
  else begin
    let x = fresh fx (v.cname_ ^ "_quick") in
    let assigned = if one then [] else List.filter_map (fun (s : stmt) -> match s.s with Assign (v, _) | AugLocal (v, _, _) -> Some v.vid | _ -> None) body in
    let st = { fx; loop_var = v; x; outer; block = []; tests = []; round = []; assigned; given = []; ints = Hashtbl.create 16; known = Hashtbl.create 16;
               tested = Hashtbl.create 16; steps = 0; depth = 0 } in
    match run st { self = None; vars = []; nested = 0; counted = 0; gives = None } body with
    | exception No -> None
    | _ ->
      let stores = List.filter (function Store _ -> true | _ -> false) st.round in
      (* what the names of the function are given: floats at each round, ints after the last *)
      let given = List.filter (fun (v, _) -> not (inside v)) (List.rev st.given) in
      let name (v : var) = outer { e = Local v; ty = v.vty; loc = s.sloc } in
      match List.map (fun (v, value) -> (v, value, name v)) given with
      | exception No -> None
      | _ when stores = [] && given = [] -> None
      | given ->
        uses_tests := true;
        need "cstdint";
        let stop = fresh fx (v.cname_ ^ "_stop") and block_end = fresh fx (v.cname_ ^ "_end") in
        (* An item that the round before stored is taken from a register: read back from the store it would hold up every round *)
        let held = match st.round with
          | Store (Into { arr; index; _ }) :: _ when List.length stores = 1 && given = [] ->
            let again = before index in
            fun arr' index' -> arr' = arr && index' = again
          | _ -> fun _ _ -> false in
        let kept = List.exists (function Load l -> held l.arr l.index | Do _ | Store _ -> false) st.round in
        let last = fresh fx "last" in
        let last_at = fresh fx "last_at" in
        let step = function
          | Do s -> [ s ]
          | Load l when held l.arr l.index ->
            [ C.s (C.Decl ("double", l.into, C.Eq (id last)));
              C.s (C.If (C.Bin ("!=", l.at, id last_at), [ C.s (C.ExprS (C.Bin ("=", id l.into, C.Index (id l.arr, l.at)))) ], [])) ]
          | Load l -> [ C.s (C.Decl ("const double", l.into, C.Eq (C.Index (id l.arr, l.at)))) ]
          | Store (Local_float (into, value)) -> [ C.s (C.ExprS (C.Bin ("=", into, value))) ]
          | Store (Into { arr; at; value; _ }) ->
            let named, stored = match value with
              | C.Id n -> ([], n)
              | _ -> let n = fresh fx "value" in ([ C.s (C.Decl ("const double", n, C.Eq value)) ], n) in
            named @ [ C.s (C.ExprS (C.Bin ("=", C.Index (id arr, at), id stored))) ]
            @ if kept then [ C.s (C.ExprS (C.Bin ("=", id last, id stored))); C.s (C.ExprS (C.Bin ("=", id last_at, at))) ] else [] in
        let none = id "" in
        let int0 n = C.s (C.Decl ("std::int64_t", n, C.Eq (id "0"))) in
        let set a b = C.s (C.ExprS (C.Bin ("=", a, b))) in
        let floats = List.filter_map (function (_, Flo c, (into, _)) -> Some (set into c) | _ -> None) given in
        let ints = List.filter_map (function
            | ((v : var), Num n, (into, raw)) -> let kept = fresh fx (v.vname ^ "_last") in Some (kept, int_cpp st n, into, raw)
            | _ -> None) given in
        let begun = fresh fx (v.cname_ ^ "_first") in
        let blocks =
          C.For ({ C.ftype = None; fvar = ""; fstart = none; fcond = C.Bin ("<", id x, id stop); fstep = none },
                 [ { (C.s (C.Test (C.TSafepoint s.sloc.line))) with C.src = Some s.id } ]
                 @ List.rev st.block
                 @ (if kept then [ C.s (C.Decl ("double", last, C.Eq (id "0.0"))); C.s (C.Decl ("std::int64_t", last_at, C.Eq (id "-1"))) ] else [])
                 @ [ C.s (C.Decl ("const std::int64_t", block_end, C.Eq (call "range_block_end" [ id x; id stop; id "1" ])));
                     C.s (C.For ({ C.ftype = None; fvar = ""; fstart = none; fcond = C.Bin ("<", id x, id block_end); fstep = C.Post ("++", id x) },
                                 List.rev st.tests @ List.concat_map step (List.rev st.round) @ floats
                                 @ List.map (fun (kept, n, _, _) -> set (id kept) n) ints));
                     C.s (C.Check (C.Bin ("<", id x, id block_end), C.s C.Break)) ]) in
        let begin_ = if machine then C.Bin ("<", id x, id stop) else C.Bin ("&&", call "quick_int" [ id from; id x ], call "quick_int" [ id upto; id stop ]) in
        let ready = if st.depth = 0 then begin_ else C.Bin ("&&", begin_, call "quick_room" [ id (string_of_int st.depth) ]) in
        let after = set (id from) (if machine then id x else call "Int" [ id x ]) in
        let after_ints =
          if ints = [] then []
          else [ C.s (C.If (C.Bin ("!=", id x, id begun), List.map (fun (kept, _, into, raw) -> set into (if raw then id kept else call "small" [ id kept ])) ints, [])) ] in
        Some ([ C.s (C.Comment [ "The rounds with small ints and indexes in range; the loop below goes on where this one stops." ]) ]
              @ (if machine then [ C.s (C.Decl ("std::int64_t", x, C.Eq (id from))); C.s (C.Decl ("const std::int64_t", stop, C.Eq (id upto))) ] else [ int0 x; int0 stop ])
              @ [ C.s (C.If (ready, (if ints = [] then [] else C.s (C.Decl ("const std::int64_t", begun, C.Eq (id x))) :: List.map (fun (kept, _, _, _) -> int0 kept) ints)
                                    @ [ C.s blocks ] @ after_ints @ [ after ], [])) ])
  end
