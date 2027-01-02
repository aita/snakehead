(* SPDX-License-Identifier: MIT *)
(* An int literal of typed code is an int or a float by where it goes (docs/types.md, "Numbers"). Where a hint says float the
   checker converts it as it meets it (Types.int_as_float). This is for a name without a hint, whose use says it:

     ys = []
     ys.append(0)
     mean(ys)          # def mean(xs: list[float]): the 0 is 0.0

   The checker takes such a literal as an int, as ever. Only where that ends in an error of types, a list[int] where a list[float]
   is expected or a float put where the ints are, is it asked whether the name holds int literals there and nothing else; then they
   are floats, and the program is checked once more with them written so in its tree. So a program that compiles with its
   literals as ints is not touched, and what runs it is given constants of their type.

   A literal is decided within the function that it is in, or the module for its top; one that no use decides is an int. An int of
   another kind (`ys = [n]`) decides nothing: the error stays. Dynamic code has no part in this: an int there is an int. *)

open Hir
open Context
module A = H1.Tree
module W = H1.Walk

(* -- what is decided ---------------------------------------------------------------------- *)

type key = string * A.loc   (* a module, by its C++ name, and a place in it *)

(* The literals that are floats, by their places (or that of the name, in `c = d = 0`), with the file as errors name it. Lifetime: one program *)
let floats : (key, string) Hashtbl.t = Hashtbl.create 8
(* The names that hold them: the module, the first statement of the body that has the name, the name; the line that decided *)
let names : (string * A.loc * string, int) Hashtbl.t = Hashtbl.create 8

(* What an error would be no more with. [lits]: a name's literals; [others]: what else it is given, which is no int then, or the
   error stays *)
type choice = { lits : key list; file : string; others : key list; error : A.loc * string; name : string * A.loc * string; line : int }

(* By the error's file and place, in this load: taken where the program ends with that error and no other way is found *)
let proposed : (string * A.loc, choice list) Hashtbl.t = Hashtbl.create 8
(* Once one was taken the next are found in as few loads as can be: each is taken as it is met, and the load goes on with the name's
   other type, to find more *)
let eager = ref false
let taken : choice list ref = ref []
exception Again

let reset () = Hashtbl.reset floats; Hashtbl.reset names; Hashtbl.reset Types.only_literals; Hashtbl.reset proposed; eager := false; taken := []
let start_load () = Hashtbl.reset proposed; taken := []

let is_new (c : choice) = List.exists (fun k -> not (Hashtbl.mem floats k)) c.lits

(* The load is done, or ended with the error at a place: whether there is to be another, with more literals that are floats *)
let again (ended : (string * A.loc) option) =
  let cs = match !taken, ended with
    | [], Some at -> Option.value (Hashtbl.find_opt proposed at) ~default:[]
    | cs, _ -> cs in
  List.exists is_new cs && begin
    List.iter (fun c ->
        List.iter (fun k -> Hashtbl.replace floats k c.file) c.lits;
        List.iter (fun (k : key) -> Hashtbl.replace Types.only_literals k (c.file, fst c.error, snd c.error)) c.others;
        Hashtbl.replace names c.name c.line) cs;
    eager := true;
    true
  end

(* The tree of a module with its decided literals as floats *)
let apply cname (m : A.module_) : A.module_ =
  if Hashtbl.fold (fun (c, _) _ any -> any || c = cname) floats false then
    let as_float (e : A.expr) = A.mk (A.Call (A.mk (A.Name (Types.literal_float, A.Made)) e.loc, [ e ], [])) e.loc in
    let expr (e : A.expr) =
      if not (Hashtbl.mem floats (cname, e.loc)) then e
      else match e.desc with
        | A.Constant (A.Int _) | A.UnaryOp _ | A.BinOp _ -> as_float e
        | _ -> e in
    (* `c = d = 0`, where c is a float and d is not: each has a literal of its own *)
    let rec apart (s : A.stmt) : A.stmt list = match s.s with
      | A.Assign ((_ :: _ :: _ as ts), x) when List.exists (fun (t : A.expr) -> Hashtbl.mem floats (cname, t.loc)) ts ->
        List.map (fun (t : A.expr) -> { s with s = A.Assign ([ t ], if Hashtbl.mem floats (cname, t.loc) then as_float x else x) }) ts
      | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with body = block f.body } } ]
      | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = block c.cbody } } ]
      | _ -> [ W.map_blocks block s ]
    and block b = List.concat_map apart b in
    { A.body = block (List.map (W.map_stmt expr) m.body) }
  else m

(* -- a name's literals ---------------------------------------------------------------------- *)

(* Nothing but int literals: 0, -1, 2 * 3 *)
let rec literal (e : A.expr) = match e.desc with
  | A.Constant (A.Int _) -> true
  | A.UnaryOp ((A.USub | A.UAdd), x) -> literal x
  | A.BinOp (x, (A.Add | A.Sub | A.Mult | A.FloorDiv | A.Mod | A.Pow | A.LShift), y) -> literal x && literal y
  | _ -> false

(* [was] with a float for each int where [like] has one; None where the two differ otherwise *)
let rec raised (was : ty) (like : ty) : ty option =
  let one a b k = Option.map k (raised a b) in
  let all xs ys k =
    if List.length xs <> List.length ys then None
    else
      let rs = List.map2 raised xs ys in
      if List.mem None rs then None else Some (k (List.map Option.get rs)) in
  match was, like with
  | TInt, TFloat -> Some TFloat
  | TList a, (TList b | TIter b) -> one a b (fun t -> TList t)
  | TSet a, (TSet b | TIter b) -> one a b (fun t -> TSet t)
  | TFrozenSet a, (TFrozenSet b | TIter b) -> one a b (fun t -> TFrozenSet t)
  | TOptional a, TOptional b -> one a b (fun t -> TOptional t)
  | TDict (a, b), TDict (c, d) -> all [ a; b ] [ c; d ] (function [ a; b ] -> TDict (a, b) | _ -> was)
  | TTuple xs, TTuple ys -> all xs ys (fun ts -> TTuple ts)
  | TTupleOf a, TTupleOf b -> one a b (fun t -> TTupleOf t)
  | (TList _ | TSet _ | TDict _), TOptional b -> raised was b
  | (TList _ | TSet _ | TDict _), TUnion bs -> (match List.filter_map (raised was) bs with [ t ] -> Some t | _ -> None)
  | _ -> if equal_ty was like then Some was else None

(* ... where that is another type than it was *)
let raised_to was like = match raised was like with Some t when not (equal_ty t was) -> Some t | _ -> None

(* What a container of this type holds at an index, and the same type with another there *)
let item = function
  | TList t -> Some (t, fun t -> TList t)
  | TDict (k, v) -> Some (v, fun v -> TDict (k, v))
  | TSet t -> Some (t, fun t -> TSet t)
  | _ -> None
let rec under depth t = if depth = 0 then Some t else Option.bind (item t) (fun (t, _) -> under (depth - 1) t)
let rec replaced depth t by = if depth = 0 then Some by else Option.bind (item t) (fun (i, whole) -> Option.map whole (replaced (depth - 1) i by))

(* x, x[i], x[i][j]: the name, and how many indexes follow it *)
let rec place (e : A.expr) = match e.desc with
  | A.Name (n, _) -> Some (n, 0)
  | A.Subscript (b, { desc = A.Slice _; _ }) -> place b
  | A.Subscript (b, _) -> Option.map (fun (n, d) -> (n, d + 1)) (place b)
  | _ -> None

(* The scope of the module's top, while its initialisation is checked (Check) *)
let top_scope : fscope option ref = ref None

(* The scope that the name [n] is of, as the body where it is bound, and its variable. None where it is a parameter, a
   comprehension's, or another module's *)
let rec home (fs : fscope) n : (var * A.stmt list * (ty -> unit)) option =
  let of_top = List.exists (fun (m, _) -> m = n) (W.global_decls fs.body_ast) in   (* (`global n`) *)
  let own = if of_top then None else Hashtbl.find_opt fs.vars n in
  let module_ set (v : var) = if v.vglobal = Some !cur_mod then Some (v, !W.module_body, set) else None in
  if List.mem_assoc n fs.scoped || List.mem n fs.param_names then None
  else match own, fs.outer with
    | Some v, _ ->
      let set t = Hashtbl.replace fs.vars n { v with vty = t } in
      if v.vglobal = None then Some (v, fs.body_ast, set) else module_ set v
    | None, _ when Hashtbl.mem fs.local_names n && not of_top -> None
    | None, Some o when not of_top -> home o n
    | _ ->
      match Hashtbl.find_opt fs.menv.globals n, !top_scope with
      | Some (GVar v), _ -> module_ (fun t -> Hashtbl.replace fs.menv.globals n (GVar { v with vty = t })) v
      (* (an inference run checks a function in the middle of the top's statements, whose variables are there: Check.typed_by_top) *)
      | None, Some t when t != fs && t.menv.globals == fs.menv.globals -> home t n
      | _ -> None

exception No   (* the name holds more than literals, or is bound in a way that is not followed *)

(* [n], a variable, as a [t]: the literals that make it so, and those of the names that it is given (`rows.append(row)`).
   [asked]: the names looked at already *)
let rec choices ~error ~asked fs n (t : ty) : (choice * (unit -> unit)) list =
  match home fs n with
  | None -> raise No
  | Some (v, _, _) when equal_ty v.vty t -> []
  | Some (v, body, set) ->
    let at = match body with s :: _ -> s.A.sloc | [] -> raise No in
    let key = (!cur_mod, at, n) in
    if List.mem key !asked then []
    else begin
      asked := key :: !asked;
      let lits = ref [] and others = ref [] and more = ref [] in
      let here (e : A.expr) = (!cur_mod, e.loc) in
      (* [e], a value of type [was], where a [now] is to be *)
      let rec given (was : ty) (now : ty) (e : A.expr) =
        if not (equal_ty was now) then
          match was, now, e.desc with
          | _, _, (A.IfExp (_, a, b)) -> given was now a; given was now b
          | _, _, A.BoolOp (_, xs) -> List.iter (given was now) xs
          | _, _, A.NamedExpr (_, x) -> given was now x
          | TInt, TFloat, _ -> if literal e then lits := here e :: !lits else others := here e :: !others
          | TOptional a, TOptional b, _ -> given a b e
          | _, _, A.Name (m, _) ->
            (* (one that has no type yet, or is no variable, is for the next check to tell) *)
            (match home fs m with
             | Some (w, _, _) when equal_ty w.vty was -> more := choices ~error ~asked fs m now @ !more
             | _ -> ())
          | (TList a | TSet a | TFrozenSet a), (TList b | TSet b | TFrozenSet b), (A.List xs | A.Set xs | A.Comp ((`List | `Set), xs, _)) -> List.iter (given a b) xs
          | TList _, TList _, A.BinOp (x, A.Mult, y) -> if sequence x then given was now x else if sequence y then given was now y
          | TList _, TList _, A.BinOp (x, A.Add, y) -> given was now x; given was now y
          | TTuple xs, TTuple ys, A.Tuple es when List.length es = List.length xs -> List.iteri (fun i e -> given (List.nth xs i) (List.nth ys i) e) es
          | TTupleOf a, TTupleOf b, A.Tuple es -> List.iter (given a b) es
          | TDict (a, b), TDict (c, d), A.Dict (ks, vs) -> List.iter (Option.iter (given a c)) ks; List.iter (given b d) vs
          | TDict (a, b), TDict (c, d), A.Comp (`Dict, [ k; v ], _) -> given a c k; given b d v
          | _, _, A.Call ({ desc = A.Name (("list" | "set" | "sorted" | "frozenset"), _); _ }, [ x ], _) ->
            (match x.desc with A.List _ | A.Set _ | A.Tuple _ | A.Comp _ -> items was now x | _ -> ())
          | _ -> ()   (* (what its type is the next check tells) *)
      (* ... of an iterable whose items go into the container *)
      and items was now (e : A.expr) = match was, now, e.desc with
        | (TList a | TSet a | TFrozenSet a), (TList b | TSet b | TFrozenSet b), (A.List xs | A.Set xs | A.Tuple xs | A.Comp ((`List | `Set | `Gen), xs, _)) -> List.iter (given a b) xs
        | _ -> given was now e
      and sequence (e : A.expr) = match e.desc with
        | A.List _ | A.Comp (`List, _, _) -> true
        | A.BinOp (x, (A.Mult | A.Add), y) -> sequence x || sequence y
        | A.Name (m, _) -> (match home fs m with Some ({ vty = TList _; _ }, _, _) -> true | _ -> false)
        | _ -> false in
      let put depth f = match under depth v.vty, under depth t with
        | Some a, Some b -> f a b
        | _ -> () in
      let of_n e = match place e with Some (m, d) when m = n -> Some d | _ -> None in
      let rec expr (e : A.expr) =
        (match e.desc with
         | A.NamedExpr ({ desc = A.Name (m, _); _ }, x) when m = n -> given v.vty t x
         | A.Call ({ desc = A.Attribute (into, what); _ }, args, _) ->
           Option.iter (fun d -> match what, args with
               | ("append" | "add" | "appendleft"), [ x ] | ("insert" | "setdefault"), [ _; x ] -> put (d + 1) (fun a b -> given a b x)
               | ("extend" | "update"), [ x ] -> put d (fun a b -> items a b x)
               | _ -> ()) (of_n into)
         | _ -> ());
        List.iter expr (W.children e) in
      let rec target (into : A.expr) (x : A.expr option) = match into.desc, x with
        | A.Name (m, _), Some x when m = n -> given v.vty t x
        | A.Name (m, _), None when m = n -> raise No
        | A.Subscript (b, { desc = A.Slice _; _ }), Some x -> Option.iter (fun d -> put d (fun a b -> items a b x)) (of_n b)
        | A.Subscript _, Some x -> Option.iter (fun d -> put d (fun a b -> given a b x)) (of_n into)
        | (A.Tuple ts | A.List ts), Some { desc = A.Tuple xs | A.List xs; _ }
          when List.length ts = List.length xs && not (List.exists (fun (e : A.expr) -> match e.desc with A.Starred _ -> true | _ -> false) (ts @ xs)) ->
          List.iter2 (fun t x -> target t (Some x)) ts xs
        | (A.Tuple ts | A.List ts), _ -> List.iter (fun t -> target t None) ts
        | A.Starred t, _ -> target t None
        | _ -> () in
      let rec stmt (s : A.stmt) =
        List.iter expr (W.own_exprs s);
        (match s.s with
         (* (the same number for several names: noted by this one's place, for its alone) *)
         | A.Assign ((_ :: _ :: _ as ts), x) when v.vty = TInt && t = TFloat && literal x ->
           List.iter (fun (t : A.expr) -> match t.desc with A.Name (m, _) when m = n -> lits := here t :: !lits | _ -> ()) ts
         | A.Assign (ts, x) -> List.iter (fun t -> target t (Some x)) ts
         | A.AugAssign (into, op, x) ->
           (match of_n into, op with
            | Some d, (A.Add | A.BitOr) -> put d (fun a b -> match a with TList _ | TSet _ | TDict _ -> items a b x | _ -> ())
            | _ -> ())
         | A.AnnAssign (into, _, _, _) -> target into None
         | A.For (into, _, _, _) -> target into None
         | A.With (its, _) -> List.iter (fun (i : A.withitem) -> Option.iter (fun t -> target t None) i.optional_vars) its
         | A.Try (_, hs, _, _) -> if List.exists (fun (h : A.handler) -> h.hname = Some n) hs then raise No
         | A.Match (_, cases) -> if List.exists (fun (c : A.match_case) -> List.mem n (W.pattern_names c.pattern)) cases then raise No
         | A.ClassDef c when c.cname = n -> raise No
         | A.FunctionDef f when f.fname = n -> raise No
         | A.Import _ | A.ImportFrom _ when List.mem n (W.import_names s) -> raise No
         | _ -> ());
        (match s.s with
         | A.FunctionDef f ->
           (* (a function within: its own name of that spelling is another) *)
           let shares (b : A.stmt list) = List.exists (fun (m, _) -> m = n) (W.global_decls b) || List.mem n (W.nonlocal_names b) in
           let params = List.map (fun (a : A.arg) -> a.name) (f.fargs.posonlyargs @ f.fargs.args @ f.fargs.kwonlyargs @ Option.to_list f.fargs.vararg @ Option.to_list f.fargs.kwarg) in
           if shares f.body || not (List.mem n params || Hashtbl.mem (W.assigned_names f.body) n) then List.iter stmt f.body
         | A.ClassDef c -> List.iter (fun (m : A.stmt) -> match m.s with A.FunctionDef _ -> stmt m | _ -> ()) c.cbody
         | _ -> List.iter (List.iter stmt) (W.blocks s)) in
      List.iter stmt body;
      if !lits = [] && !more = [] then raise No;
      ({ lits = !lits; others = !others; file = !Syntax.Diag.file; name = key; error; line = (fst error).A.line }, fun () -> set t) :: !more
    end

(* -- from an error of types ------------------------------------------------------------------ *)

(* The names whose value [e] is, each with the indexes that follow it: `ys`, `grid[0]`, `ys[:]`, `xs + ys`, `list(ys)` *)
let rec values (e : A.expr) = match e.desc with
  | A.Name _ | A.Subscript _ -> Option.to_list (place e)
  | A.BinOp (a, A.Add, b) -> values a @ values b
  | A.BinOp (a, A.Mult, b) -> values a @ values b
  | A.IfExp (_, a, b) -> values a @ values b
  | A.BoolOp (_, xs) -> List.concat_map values xs
  | A.Call ({ desc = A.Name (("list" | "sorted" | "set"), _); _ }, x :: _, _) -> values x
  | A.Call ({ desc = A.Attribute (x, "copy"); _ }, [], []) -> values x
  | _ -> []

let rec find_at (l : A.loc) (e : A.expr) = if e.loc = l then Some e else List.find_map (find_at l) (W.children e)

let inside l x = find_at l x <> None

(* The type that [part] has to be for the value [x] to go there, whose part at the place [l] is a [got] *)
let rec part_raised (part : ty) (x : A.expr) l got : ty option =
  let one t xs whole = Option.bind (List.find_opt (inside l) xs) (fun x -> Option.map whole (part_raised t x l got)) in
  if x.loc = l then raised_to part got
  else match part, x.desc with
    | _, A.IfExp (_, a, b) -> one part [ a; b ] Fun.id
    | _, A.BoolOp (_, xs) -> one part xs Fun.id
    | TList t, (A.List xs | A.Comp (`List, xs, _)) -> one t xs (fun t -> TList t)
    | TSet t, (A.Set xs | A.Comp (`Set, xs, _)) -> one t xs (fun t -> TSet t)
    | TTupleOf t, A.Tuple xs -> one t xs (fun t -> TTupleOf t)
    | TTuple ts, A.Tuple xs when List.length ts = List.length xs ->
      Option.bind (List.find_index (inside l) xs) (fun i ->
          Option.map (fun t -> TTuple (List.mapi (fun k u -> if k = i then t else u) ts)) (part_raised (List.nth ts i) (List.nth xs i) l got))
    | TDict (k, v), A.Dict (ks, vs) ->
      (match one v vs (fun v -> TDict (k, v)) with Some t -> Some t | None -> one k (List.filter_map Fun.id ks) (fun k -> TDict (k, v)))
    | _ -> None

(* What the statement [st] asks of names, whose error at [l] is a value of type [got] where a [wanted] is expected *)
let asked_of (st : A.stmt) ~(wanted : ty) (e : expr) : (string * (ty -> ty option)) list =
  let got = match e.e with Widen x -> x.ty | _ -> e.ty in
  if raised_to got wanted <> None then
    (* ints where floats are expected *)
    let of_value = match List.find_map (find_at e.loc) (W.own_exprs st) with Some x -> values x | None -> [] in
    List.map (fun (n, d) -> (n, fun was ->
        Option.bind (under d was) (fun part -> Option.bind (raised_to part wanted) (replaced d was)))) of_value
  else
    (* a float put where the ints are: the place, and the value put there *)
    let into = match st.s with
      | A.Expr { desc = A.Call ({ desc = A.Attribute (into, ("append" | "add" | "appendleft" | "insert" | "setdefault")); _ }, args, _); _ } when args <> [] ->
        Option.map (fun (n, d) -> (n, d + 1, List.nth args (List.length args - 1))) (place into)
      | A.Expr { desc = A.Call ({ desc = A.Attribute (into, ("extend" | "update")); _ }, [ x ], _); _ }
      | A.Assign ([ into ], x) | A.AugAssign (into, _, x) -> Option.map (fun (n, d) -> (n, d, x)) (place into)
      | _ -> None in
    match into with
    | None -> []
    | Some (n, d, x) -> [ (n, fun was ->
        Option.bind (under d was) (fun part ->
            let to_ = match part_raised part x e.loc got with
              | Some t -> Some t
              | None when inside e.loc x && e.loc <> x.loc -> None
              | None -> match part, wanted, got with
                (* (xs.extend(...), where an iterable is expected) *)
                | TList a, (TIter _ | TList _), (TList b | TTupleOf b | TSet b | TIter b) -> Option.map (fun t -> TList t) (raised_to a b)
                | _ -> raised_to part got in
            Option.bind to_ (replaced d was))) ]

(* The error at [l] of the statement [st], where a value of one type met another (Types.mismatch): notes what literals as floats would do
   about it, or true where the load goes on with them *)
let on_error fs (st : A.stmt) (l : A.loc) msg : bool =
  match !Types.mismatch with
  | Some (at, wanted, e) when at = l && not (Hashtbl.mem proposed (!Syntax.Diag.file, l)) && not (Implicit.mentions_placeholder wanted || Implicit.mentions_placeholder e.ty) ->
    let asked = ref [] in
    (match List.concat_map (fun (n, to_) ->
         match home fs n with
         | Some (v, _, _) when not (Implicit.mentions_placeholder v.vty) -> (match to_ v.vty with Some t -> choices ~error:(l, msg) ~asked fs n t | None -> raise No)
         | _ -> raise No) (asked_of st ~wanted e) with
     | [] | exception No -> false
     | cs ->
       if !eager && fs.comp_state = None then begin
         taken := List.map fst cs @ !taken;
         List.iter (fun (_, set) -> set ()) cs;
         true
       end else begin
         Hashtbl.replace proposed (!Syntax.Diag.file, l) (List.map fst cs);
         false
       end)
  | _ -> false

(* What is added to an error that a name's literals being floats is the reason of: where that was decided *)
let why fs (st : A.stmt) (l : A.loc) : string =
  match !Types.mismatch with
  | Some (at, wanted, e) when at = l && Hashtbl.length names > 0 && raised_to wanted e.ty <> None ->
    let rec named (x : A.expr) = (match x.desc with A.Name (n, _) -> [ n ] | _ -> []) @ List.concat_map named (W.children x) in
    let decided n = Option.bind (home fs n) (fun ((v : var), body, _) ->
        Option.bind (match body with s :: _ -> Hashtbl.find_opt names (!cur_mod, s.A.sloc, n) | [] -> None) (fun line -> Some (n, v.vty, line))) in
    (match List.find_map decided (List.concat_map named (W.own_exprs st)) with
     | Some (n, t, line) ->
       Types.mismatch := None;
       Printf.sprintf " (%s holds int literals alone, and line %d makes it a %s: give it a hint, and float(x) or int(x) where the other is needed)" n line (ty_name t)
     | None -> "")
  | _ -> ""
