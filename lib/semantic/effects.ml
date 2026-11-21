(* Effects (specification 7.3, 7.4): which user exceptions a function may raise
   and whether it may fault, as a fixed point over the call graph. The raise set
   decides where the error lowering checks after a call; the fault flag rejects
   `except Exception` around code that can fault (4.1). *)

open Hir

(* Functions and methods on a cycle of the call graph ("f:name", "m:Class.name"):
   they count their depth (snakehead::recursion_guard) and can fault with RecursionError. *)
let recursive : (string, unit) Hashtbl.t = Hashtbl.create 8

let is_recursive_func (f : func) = Hashtbl.mem recursive ("f:" ^ f.name)
let is_recursive_meth (m : meth) = Hashtbl.mem recursive ("m:" ^ m.mcls.cname ^ "." ^ m.mname)

let union a b = List.fold_left (fun acc c -> if List.memq c acc then acc else acc @ [ c ]) a b

let rec callee_raises = function
  | Func f -> f.raises
  | Method m -> List.fold_left (fun acc o -> union acc (callee_raises (Method o))) m.mraises m.moverrides
  | Ctor c -> ( match find_method c "__init__" with Some m -> m.mraises | None -> [])
  | Builtin _ -> []

let callee_faults = function
  | Func f -> f.faults || f.extern <> None
  | Method m -> m.mfaults || List.exists (fun o -> o.mfaults) m.moverrides
  | Ctor c -> ( match find_method c "__init__" with Some m -> m.mfaults | None -> false)
  | Builtin (ParseInt | FloatToInt | MathSqrt | Ord | Chr | ParseFloat | DelItem) -> true
  | Builtin (BMethod (_, _, faults)) -> faults
  | Builtin _ -> false

let rec expr_raises (e : expr) =
  let sub = List.fold_left (fun acc x -> union acc (expr_raises x)) [] in
  match e.e with
  | Call (c, xs, _) -> union (sub xs) (callee_raises c)
  | Field (x, _, _) | Neg x | Not x | ToFloat x | Truth x | IsNone (x, _) -> expr_raises x
  | And xs | Or xs | ListLit xs | TupleLit xs | Chain (xs, _) -> sub xs
  | Arith (_, a, b) | Compare (_, a, b) | Index (a, b) -> sub [ a; b ]
  | Operator (_, _, m, a, b) -> union (sub [ a; b ]) m.mraises
  | IfExp (a, b, c) -> sub [ a; b; c ]
  | Format parts -> sub (List.filter_map (function FLit _ -> None | FValue x | FFixed (x, _) -> Some x) parts)
  | _ -> []

(* A divisor known not to be zero (a constant). *)
let rec nonzero (e : expr) =
  match e.e with
  | Float (f, _) -> f <> 0.0
  | Int n -> n <> 0L
  | Const { kvalue; _ } -> nonzero kvalue
  | Neg x | ToFloat x -> nonzero x
  | _ -> false

let rec expr_faults (e : expr) =
  let any = List.exists expr_faults in
  match e.e with
  | Call (c, xs, _) -> callee_faults c || any xs
  | Index _ -> true
  | Arith ((Syntax.Ast.Add | Sub | Mult | FloorDiv | Mod), a, _) when a.ty = TInt -> true
  | Arith (Syntax.Ast.Div, a, b) -> expr_faults a || not (nonzero b)   (* by zero: a fault *)
  | Neg x -> x.ty = TInt || expr_faults x
  | Field (x, _, _) | Not x | ToFloat x | Truth x | IsNone (x, _) -> expr_faults x
  | And xs | Or xs | ListLit xs | TupleLit xs | Chain (xs, _) -> any xs
  | Arith (_, a, b) | Compare (_, a, b) -> any [ a; b ]
  | Operator (_, _, m, a, b) -> m.mfaults || any [ a; b ]
  | IfExp (a, b, c) -> any [ a; b; c ]
  | Format parts -> any (List.filter_map (function FLit _ -> None | FValue x | FFixed (x, _) -> Some x) parts)
  | _ -> false

let exprs_of_stmt (s : stmt) =
  match s.s with
  | Assign (_, x) | AugLocal (_, _, x) | Unpack (_, x) | ExprStmt x | Yield x -> [ x ]
  | SetField (o, _, _, x) | AugField (o, _, _, _, x) -> [ o; x ]
  | SetIndex (l, i, x) | AugIndex (l, i, _, x) -> [ l; i; x ]
  | If (c, _, _) | While (c, _) -> [ c ]
  | ForRange (_, a, b, _, _) -> [ a; b ]
  | ForList (_, x, _) | ForIter (_, x, _) -> [ x ]
  | Return x | Raise (x, _) -> Option.to_list x
  | With (m, _, _, _, _) -> [ m ]
  | _ -> []

let rec block_raises body = List.fold_left (fun acc s -> union acc (stmt_raises s)) [] body

and stmt_raises (s : stmt) =
  let own = List.fold_left (fun acc x -> union acc (expr_raises x)) [] (exprs_of_stmt s) in
  match s.s with
  | Raise (Some { ty = TClass c; _ }, _) -> union own [ c ]
  | Raise (None, Some { vty = TClass c; _ }) -> [ c ]
  | If (_, b, o) -> union own (union (block_raises b) (block_raises o))
  | While (_, b) | ForRange (_, _, _, _, b) | ForList (_, _, b) | ForIter (_, _, b) -> union own (block_raises b)
  | Try (b, hs, o, f) ->
    let escaping = List.filter (fun c -> not (List.exists (fun h -> subclass c h.htype) hs)) (block_raises b) in
    List.fold_left union escaping (List.map (fun h -> block_raises h.hbody) hs @ [ block_raises o; block_raises f ])
  | With (_, _, enter, exit, body) -> union own (union enter.mraises (union exit.mraises (block_raises body)))
  | _ -> own

let rec block_faults body = List.exists stmt_faults body

and stmt_faults (s : stmt) =
  List.exists expr_faults (exprs_of_stmt s)
  ||
  match s.s with
  | If (_, b, o) -> block_faults b || block_faults o
  | While (_, b) | ForRange (_, _, _, _, b) | ForList (_, _, b) | ForIter (_, _, b) -> block_faults b
  | Try (b, hs, o, f) -> block_faults b || List.exists (fun h -> block_faults h.hbody) hs || block_faults o || block_faults f
  | With (_, _, enter, exit, body) -> enter.mfaults || exit.mfaults || block_faults body
  | _ -> false

(* `except Exception` (or BaseException) around a body that can fault: rejected. *)
let rec reject_broad_handlers body =
  List.iter (fun (s : stmt) ->
      match s.s with
      | Try (b, hs, o, f) ->
        List.iter (fun h ->
            if h.htype.cbuiltin && block_faults b then
              Syntax.Diag.error h.hloc
                "except %s around code that can fault: faults cannot be caught, so name the user exception instead"
                h.htype.cname) hs;
        reject_broad_handlers b;
        List.iter (fun h -> reject_broad_handlers h.hbody) hs;
        reject_broad_handlers o;
        reject_broad_handlers f
      | If (_, b, o) -> reject_broad_handlers b; reject_broad_handlers o
      | While (_, b) | ForRange (_, _, _, _, b) | ForList (_, _, b) | ForIter (_, _, b) | With (_, _, _, _, b) ->
        reject_broad_handlers b
      | _ -> ()) body

let run (m : module_) =
  let funcs = List.filter_map (function IFunc f -> Some f | _ -> None) m.items in
  let meths = List.concat_map (function IClass c -> c.methods | _ -> []) m.items in
  (* functions on a cycle of the call graph count their depth (4.3) *)
  let callees_of body =
    let acc = ref [] in
    let rec e (x : expr) =
      (match x.e with
       | Call (Func f, _, _) when f.extern = None -> acc := `F f :: !acc
       | Call (Method m, _, _) -> acc := `M m :: !acc; List.iter (fun o -> acc := `M o :: !acc) m.moverrides
       | Call (Ctor c, _, _) -> (match find_method c "__init__" with Some m -> acc := `M m :: !acc | None -> ())
       | Operator (_, _, m, _, _) -> acc := `M m :: !acc
       | _ -> ());
      List.iter e (match x.e with
          | Call (_, xs, _) | And xs | Or xs | ListLit xs | TupleLit xs | Chain (xs, _) -> xs
          | Field (y, _, _) | Neg y | Not y | ToFloat y | Truth y | IsNone (y, _) -> [ y ]
          | Arith (_, a, b) | Compare (_, a, b) | Index (a, b) | Operator (_, _, _, a, b) -> [ a; b ]
          | IfExp (a, b, c) -> [ a; b; c ]
          | Format ps -> List.filter_map (function FLit _ -> None | FValue y | FFixed (y, _) -> Some y) ps
          | _ -> [])
    in
    let rec st (s : stmt) =
      List.iter e (exprs_of_stmt s);
      List.iter (List.iter st) (match s.s with
          | If (_, a, b) -> [ a; b ]
          | While (_, b) | ForRange (_, _, _, _, b) | ForList (_, _, b) | ForIter (_, _, b) | With (_, _, _, _, b) -> [ b ]
          | Try (b, hs, o, f) -> (b :: List.map (fun h -> h.hbody) hs) @ [ o; f ]
          | _ -> [])
    in
    List.iter st body;
    !acc
  in
  let key = function `F (f : func) -> "f:" ^ f.name | `M (m : meth) -> "m:" ^ m.mcls.cname ^ "." ^ m.mname in
  let body_of = function `F (f : func) -> f.body | `M (m : meth) -> m.mbody in
  let loc_of = function `F (f : func) -> f.floc_ | `M (m : meth) -> m.mloc in
  let nodes = List.map (fun f -> `F f) funcs @ List.map (fun m -> `M m) meths in
  Hashtbl.reset recursive;
  List.iter (fun n ->
      (* n is on a cycle when it is reachable from its own callees *)
      let seen = Hashtbl.create 16 in
      let rec reach x = if not (Hashtbl.mem seen (key x)) then begin
          Hashtbl.replace seen (key x) ();
          List.iter reach (callees_of (body_of x))
        end in
      List.iter reach (callees_of (body_of n));
      if Hashtbl.mem seen (key n) then begin
        (match n with
         | `F f when f.generator <> None -> Syntax.Diag.error (loc_of n) "recursion through a generator is not supported yet"
         | _ -> ());
        Hashtbl.replace recursive (key n) ()
      end) nodes;
  let rec_f (f : func) = Hashtbl.mem recursive ("f:" ^ f.name) in
  let rec_m (me : meth) = Hashtbl.mem recursive ("m:" ^ me.mcls.cname ^ "." ^ me.mname) in
  let changed = ref true in
  while !changed do
    changed := false;
    List.iter (fun (f : func) ->
        let r = block_raises f.body and fl = block_faults f.body || rec_f f in
        if List.length r <> List.length f.raises || fl <> f.faults then (f.raises <- r; f.faults <- fl; changed := true)) funcs;
    List.iter (fun (me : meth) ->
        let r = block_raises me.mbody and fl = block_faults me.mbody || rec_m me in
        if List.length r <> List.length me.mraises || fl <> me.mfaults then (me.mraises <- r; me.mfaults <- fl; changed := true)) meths
  done;
  (* an override may not raise what the method it overrides does not (4.2) *)
  List.iter (fun (me : meth) ->
      List.iter (fun (o : meth) ->
          List.iter (fun c ->
              if not (List.exists (fun d -> subclass c d) me.mraises) then
                Syntax.Diag.error o.mloc "%s.%s may raise %s, which %s.%s does not" o.mcls.cname o.mname c.cname me.mcls.cname me.mname)
            o.mraises) me.moverrides) meths;
  List.iter (fun (f : func) -> reject_broad_handlers f.body) funcs;
  List.iter (fun (me : meth) -> reject_broad_handlers me.mbody) meths;
  (* user operators called from runtime templates may not raise (4.2) *)
  List.iter (fun (me : meth) ->
      if me.mraises <> [] && List.mem me.mname [ "__add__"; "__sub__"; "__mul__"; "__truediv__"; "__eq__"; "__lt__"; "__repr__" ]
      then Syntax.Diag.error me.mloc "%s may not raise user exceptions" me.mname) meths
