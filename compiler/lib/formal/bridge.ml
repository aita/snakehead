(* The compiler's HIR in the terms of the HIR the Rocq proofs are about (formal/theories), and the
   verified checker and interpreter run on it: `snakehead check --formal`, `snakehead interp`.

   The Rocq HIR is a slice of the compiler's: int, bool, None, dataclasses of those fields with
   `C | None`, module functions, if / while / try and the built-in exceptions it models. A
   function wholly inside the slice is translated, its locals numbered as the proofs number them
   (its parameters, then the other locals in the order they appear); one that uses anything
   else, or calls a function outside the slice, is left out with the reason. The translated
   functions are checked together: a function the verified checker rejects is one the
   compiler accepted that the proofs do not cover (the checker is stricter in places, e.g. a
   handler starts with no narrowing). *)

module F = Formal_hir
open Hir

exception Outside of string

let outside fmt = Printf.ksprintf (fun s -> raise (Outside s)) fmt

(* The built-in exceptions the slice models, with their bases as the proofs give them. *)
let excs =
  [ ("BaseException", F.BaseException, []);
    ("Exception", F.Exception, [ "BaseException" ]);
    ("ArithmeticError", F.ArithmeticError, [ "Exception"; "BaseException" ]);
    ("ZeroDivisionError", F.ZeroDivisionError, [ "ArithmeticError"; "Exception"; "BaseException" ]);
    ("NameError", F.NameError, [ "Exception"; "BaseException" ]);
    ("UnboundLocalError", F.UnboundLocalError, [ "NameError"; "Exception"; "BaseException" ]);
    ("TypeError", F.TypeError, [ "Exception"; "BaseException" ]);
    ("ValueError", F.ValueError, [ "Exception"; "BaseException" ]) ]

let rec bases (c : cls) = match c.base with Some b -> b.cname :: bases b | None -> []

let exc_of (c : cls) =
  match List.find_opt (fun (n, _, _) -> n = c.cname) excs with
  | Some (_, x, bs) when c.cbuiltin && bases c = bs -> x
  | _ -> outside "the exception class %s" c.cname

(* A class of the compiler's raise set, if the slice has it (the others, RecursionError and so
   on, the slice never raises: leaving them out of a claim only makes the check stricter). *)
let exc_opt (c : cls) = match exc_of c with x -> Some x | exception Outside _ -> None

let index_of eq x l =
  let rec go i = function [] -> None | y :: r -> if eq x y then Some i else go (i + 1) r in
  go 0 l

(* The classes inside the slice: plain dataclasses (no base, no methods, not generic, not a
   host's, not a NamedTuple or a TypedDict) whose fields are all initialised by the generated __init__, in order. *)
let class_fits (c : cls) =
  (* (physical comparisons only: a class's records are cyclic) *)
  c.dataclass && c.ckind = CKPlain && Option.is_none c.base && c.methods = [] && c.tparams = [] && c.targs = []
  && Option.is_none c.chost
  && (not c.cbuiltin)
  && List.length c.fields = List.length c.dfields && List.for_all2 ( == ) c.fields c.dfields
  && List.for_all (fun (f : field) -> f.fopts.finit && f.fdefault = None) c.fields

type env = { classes : cls list; funcs : func list }

let cls_index env (c : cls) =
  match index_of ( == ) c env.classes with Some i -> i | None -> outside "the class %s" c.cname

let ty env (t : ty) : F.ty =
  match t with
  | TInt -> F.TInt
  | TBool -> F.TBool
  | TNone -> F.TNone
  | TStr -> F.TStr
  | TClass c -> F.TClass (cls_index env c)
  | TOptional (TClass c) -> F.TOptional (cls_index env c)
  | TFloat -> outside "the type float"
  | TList _ -> outside "a list type"
  | TDict _ -> outside "a dict type"
  | TTuple _ | TTupleOf _ -> outside "a tuple type"
  | TClass c -> outside "the class %s" c.cname
  | _ -> outside "a type outside the slice"

let field_index env (c : cls) (f : field) =
  ignore (cls_index env c);
  match index_of ( == ) f c.fields with Some i -> i | None -> outside "the field %s" f.fname

let builtin_name (b : bkind) =
  match b with
  | Print _ -> "print with sep, end or file"
  | Len -> "len"
  | Append -> "append"
  | StrOf | ReprOf -> "str"
  | Abs -> "abs"
  | AssertFail -> "assert"
  | Runtime -> "a runtime function"
  | _ -> "another built-in"

(* One function's locals: vid -> number. *)
type locals = { tbl : (int, int) Hashtbl.t; mutable tys : ty list (* reversed *) }

let local env (ls : locals) (v : var) =
  if v.vglobal <> None then outside "the module variable %s" v.vname;
  if v.boxed then outside "the local %s shared with a closure" v.vname;
  match Hashtbl.find_opt ls.tbl v.vid with
  | Some i -> i
  | None ->
    ignore (ty env v.vty);
    let i = Hashtbl.length ls.tbl in
    Hashtbl.add ls.tbl v.vid i;
    ls.tys <- v.vty :: ls.tys;
    i

let binop (op : Syntax.Ast.binop) : F.binop =
  match op with
  | Add -> F.Add
  | Sub -> F.Sub
  | Mult -> F.Mult
  | FloorDiv -> F.FloorDiv
  | Mod -> F.Mod
  | _ -> outside "an operator outside the slice"

let cmpop (op : Syntax.Ast.cmpop) : F.cmpop =
  match op with
  | Eq -> F.Eq0  (* (the extraction renames Eq, Lt, Gt: they are also Stdlib's comparison) *)
  | NotEq -> F.NotEq
  | Lt -> F.Lt0
  | LtE -> F.LtE
  | Gt -> F.Gt0
  | GtE -> F.GtE
  | _ -> outside "a comparison outside the slice"

(* A str's code points (the HIR keeps its UTF-8). *)
let code_points (s : string) : int list =
  let rec go i acc =
    if i >= String.length s then List.rev acc
    else
      let d = String.get_utf_8_uchar s i in
      go (i + Uchar.utf_decode_length d) (Uchar.to_int (Uchar.utf_decode_uchar d) :: acc)
  in
  go 0 []

let utf_8 (cps : int list) : string =
  let b = Buffer.create 16 in
  List.iter (fun c -> Buffer.add_utf_8_uchar b (Uchar.of_int c)) cps;
  Buffer.contents b

(* What print and an f-string take here: their text is str()'s. *)
let printable (t : ty) = match t with TInt | TBool | TNone | TStr -> true | _ -> false

(* The arguments of a call: the slice evaluates them in parameter order. *)
let in_order order = order = List.init (List.length order) Fun.id

let rec expr env ls (x : expr) : F.expr =
  match x.e with
  | Int n -> F.Int (Big_int_Z.big_int_of_int64 n)
  | Bool b -> F.Bool b
  | None_ -> F.None_
  | Local v -> F.Local (local env ls v)
  | Field (o, c, f) -> F.Field (expr env ls o, cls_index env c, field_index env c f)
  | Call (Func f, args, order) ->
    if not (in_order order) then outside "arguments evaluated out of parameter order";
    (match index_of ( == ) f env.funcs with
     | Some i -> F.Call (F.Func i, List.map (expr env ls) args)
     | None -> outside "a call of %s, outside the slice" f.name)
  | Call (Ctor (c, site), args, order) ->
    if not (in_order order) then outside "arguments evaluated out of parameter order";
    F.Call (F.Ctor (cls_index env c, site), List.map (expr env ls) args)
  | Arith (op, a, b) when x.ty = TInt -> F.Arith (binop op, expr env ls a, expr env ls b)
  | Neg a when x.ty = TInt -> F.Neg (expr env ls a)
  | Not a -> F.Not (expr env ls a)
  | Compare (op, a, b) when a.ty = TInt && b.ty = TInt -> F.Compare (cmpop op, expr env ls a, expr env ls b)
  | Compare (op, a, b) when a.ty = TStr && b.ty = TStr -> F.StrCompare (cmpop op, expr env ls a, expr env ls b)
  | Str s -> F.Str (code_points s)
  | Arith (Add, a, b) when x.ty = TStr && a.ty = TStr && b.ty = TStr -> F.Concat (expr env ls a, expr env ls b)
  | Call (Builtin { bk = Len; _ }, [ a ], _) when a.ty = TStr -> F.Len (expr env ls a)
  | Call (Builtin { bk = StrOf; _ }, [ a ], _) when printable a.ty -> F.Format [ expr env ls a ]
  | Format parts ->
    F.Format (List.map (function
        | FLit s -> F.Str (code_points s)
        | FValue a when printable a.ty -> expr env ls a
        | FValue _ -> outside "an f-string of a value other than an int, a bool, None or a str"
        | FFixed _ -> outside "an f-string with a format spec") parts)
  | And l when x.ty = TBool -> chain env ls (fun a b -> F.And (a, b)) l
  | Or l when x.ty = TBool -> chain env ls (fun a b -> F.Or (a, b)) l
  | IfExp (c, a, b) -> F.IfExp (expr env ls c, expr env ls a, expr env ls b)
  | IsNone (a, is_) -> F.IsNone (expr env ls a, is_)
  | NotNone (a, _) -> F.NotNone (expr env ls a)
  (* a condition that is not a bool: an int is true unless 0; an object (a plain dataclass,
     without __bool__ or __len__) is true unless None *)
  | Truth a when a.ty = TInt -> F.Compare (F.NotEq, expr env ls a, F.Int Big_int_Z.zero_big_int)
  | Truth a when a.ty = TStr -> F.StrCompare (F.NotEq, expr env ls a, F.Str [])
  | Truth ({ ty = TClass _ | TOptional (TClass _); _ } as a) -> F.IsNone (expr env ls a, false)
  | Call (Builtin b, _, _) -> outside "a built-in call (%s)" (builtin_name b.bk)
  | Call ((Method _ | GenericMethod _ | Super _), _, _) -> outside "a method call"
  | Float _ | ToFloat _ -> outside "a float"
  | ListLit _ | Index _ -> outside "a list"
  | TupleLit _ -> outside "a tuple"
  | Self -> outside "self"
  | Closure _ | FuncRef _ | CallValue _ -> outside "a function value"
  | Comp _ -> outside "a comprehension"
  | _ -> outside "an expression outside the slice"

and chain env ls mk = function
  | [] -> outside "an empty and/or"
  | [ a ] -> expr env ls a
  | a :: r -> mk (expr env ls a) (chain env ls mk r)

(* The slice evaluates `o.f = e` object first, CPython value first: only an object that is a
   local (so the order cannot show) is taken. *)
let target env ls (o : expr) =
  match o.e with Local _ -> expr env ls o | _ -> outside "a field store on an object that is not a local"

let rec stmt env ls (s : stmt) : F.stmt =
  match s.s with
  | Assign (v, x) -> F.Assign (local env ls v, expr env ls x)
  | AugLocal (v, op, x) when v.vty = TInt ->
    let i = local env ls v in
    F.Assign (i, F.Arith (binop op, F.Local i, expr env ls x))
  | SetField (o, c, f, x) -> F.SetField (target env ls o, cls_index env c, field_index env c f, expr env ls x)
  | AugField (o, c, f, op, x) when f.fty = TInt ->
    let o' = target env ls o and ci = cls_index env c and fi = field_index env c f in
    F.SetField (o', ci, fi, F.Arith (binop op, F.Field (o', ci, fi), expr env ls x))
  | ExprStmt { e = Call (Builtin { bk = Print (false, false); _ }, args, order); _ } ->
    if not (in_order order) then outside "arguments evaluated out of parameter order";
    List.iter (fun (a : expr) ->
        if not (printable a.ty) then outside "a print of a value other than an int, a bool, None or a str") args;
    F.Print (List.map (expr env ls) args)
  | ExprStmt x -> F.ExprStmt (expr env ls x)
  | If (c, a, b) -> F.If (expr env ls c, block env ls a, block env ls b)
  | While (c, b) -> F.While (expr env ls c, block env ls b)
  | ForRange (v, a, b, step, body) when v.vty = TInt ->
    let i = local env ls v in
    F.ForRange (i, expr env ls a, expr env ls b, Big_int_Z.big_int_of_int64 step, block env ls body)
  | Return x -> F.Return (Option.map (expr env ls) x)
  | Break -> F.Break
  | Continue -> F.Continue
  | Pass -> F.Pass
  (* `raise ValueError` / `raise ValueError()`: the runtime makes a built-in exception *)
  | Raise (Some { e = Call (Builtin { bk = Runtime; info = { bcall = CFunc fn; _ } }, [], _); ty = TClass c; _ }, None)
    when fn = "snakehead::exception_with<snakehead::" ^ c.cname ^ ">" -> F.Raise (exc_of c)
  (* `raise ValueError("...")`: a literal message, which only a handler binding the exception
     (outside the slice) or the traceback (stderr) reads *)
  | Raise (Some { e = Call (Builtin { bk = Runtime; info = { bcall = CFunc fn; _ } }, [ { e = Str _; _ } ], _); ty = TClass c; _ }, None)
    when fn = "snakehead::exception_with<snakehead::" ^ c.cname ^ ">" -> F.Raise (exc_of c)
  | Raise (Some { e = Call (Builtin { bk = Runtime; _ }, _ :: _, _); _ }, None) -> outside "an exception with arguments"
  | Raise (None, _) -> outside "a re-raise"
  | Raise (_, Some _) -> outside "a raise from"
  | Raise _ -> outside "a raise outside the slice"
  | Try (b, hs, o, f) ->
    let handler (h : handler) =
      if h.hvar <> None then outside "a handler binding the exception";
      (List.map exc_of h.hclasses, block env ls h.hbody)
    in
    F.Try (block env ls b, List.map handler hs, block env ls o, block env ls f)
  | ForList _ -> outside "a for over a list"
  | ForIter _ -> outside "a for over a generator"
  | SetIndex _ | AugIndex _ -> outside "an index store"
  | Unpack _ -> outside "an unpacking assignment"
  | With _ -> outside "a with statement"
  | _ -> outside "a statement outside the slice"

and block env ls l = List.map (stmt env ls) l

let func env (f : func) : F.func =
  if f.generator <> None then outside "a generator";
  if f.extern <> None then outside "a host function";
  if f.captures <> [] || f.captures_self <> None then outside "a closure";
  if f.mono <> [] then outside "a generic function";
  let ls = { tbl = Hashtbl.create 8; tys = [] } in
  let params =
    List.map (fun (p : param) ->
        if p.pkind = VarArgs then outside "a *args parameter";
        ignore (local env ls p.pvar);
        ty env p.pty) f.fsig.params
  in
  let ret = ty env f.fsig.ret in
  let body = block env ls f.body in
  let extra = List.filteri (fun i _ -> i >= List.length params) (List.rev ls.tys) in
  { F.fparams = params; fextra = List.map (ty env) extra; fret = ret; fbody = body }

let exc_name (x : F.exc) = match List.find_opt (fun (_, y, _) -> y = x) excs with Some (n, _, _) -> n | None -> "?"

(* An accepted function's raise set: the compiler's, checked by the verified analysis of what
   it may raise (Raises.v), or the classes the analysis finds beyond it. *)
type raises = Raises_verified | Raises_beyond of string list

(* The allocation sites of a translated body. *)
let rec sites_e acc (e : F.expr) =
  match e with
  | F.Call (F.Ctor (_, s), args) -> List.fold_left sites_e (s :: acc) args
  | F.Call (F.Func _, args) -> List.fold_left sites_e acc args
  | F.Arith (_, a, b) | F.Compare (_, a, b) | F.And (a, b) | F.Or (a, b) -> sites_e (sites_e acc a) b
  | F.Concat (a, b) | F.StrCompare (_, a, b) -> sites_e (sites_e acc a) b
  | F.Neg a | F.Not a | F.Field (a, _, _) | F.IsNone (a, _) | F.NotNone a | F.Len a -> sites_e acc a
  | F.IfExp (c, a, b) -> sites_e (sites_e (sites_e acc c) a) b
  | F.Format parts -> List.fold_left sites_e acc parts
  | F.Int _ | F.Bool _ | F.None_ | F.Local _ | F.Str _ -> acc

let rec sites_s acc (s : F.stmt) =
  let block = List.fold_left sites_s in
  match s with
  | F.Assign (_, e) | F.ExprStmt e | F.Return (Some e) -> sites_e acc e
  | F.SetField (o, _, _, e) -> sites_e (sites_e acc o) e
  | F.If (c, a, b) -> block (block (sites_e acc c) a) b
  | F.While (c, b) -> block (sites_e acc c) b
  | F.ForRange (_, a, b, _, body) -> block (sites_e (sites_e acc a) b) body
  | F.Print args -> List.fold_left sites_e acc args
  | F.Try (b, hs, o, f) -> block (block (List.fold_left (fun acc (_, h) -> block acc h) (block acc b) hs) o) f
  | F.Return None | F.Raise _ | F.Break | F.Continue | F.Pass -> acc

(* An accepted function's: its raise set, and whether the compiler's frame placement is safe in
   it (Escape.v: no object it places in a frame, or lends to it, escapes through it). *)
type verdict = Accepted of raises * bool | Rejected | Left_out of string

(* The program in the slice: the classes and functions inside it, and the translation. *)
type sliced = { all : func list; env : env; inside : func list; fp : F.program }

let slice (p : program) : sliced =
  let all = program_funcs p in
  (* the classes whose fields' types are inside the slice, given the classes kept *)
  let rec settle_classes cs =
    let env = { classes = cs; funcs = [] } in
    let ok (c : cls) = List.for_all (fun (f : field) -> match ty env f.fty with _ -> true | exception Outside _ -> false) c.fields in
    let cs' = List.filter ok cs in
    if List.length cs' = List.length cs then cs else settle_classes cs'
  in
  let classes = settle_classes (List.filter class_fits (program_classes p)) in
  (* drop the functions outside the slice until the rest only call each other *)
  let rec settle funcs =
    let env = { classes; funcs } in
    let bad = List.filter_map (fun f -> match func env f with _ -> None | exception Outside why -> Some (f, why)) funcs in
    if bad = [] then (env, funcs) else settle (List.filter (fun f -> not (List.mem_assq f bad)) funcs)
  in
  let env, inside = settle all in
  let translated = List.map (func env) inside in
  let fp = { F.classes = List.map (fun (c : cls) -> List.map (fun (f : field) -> ty env f.fty) c.fields) classes;
             funcs = translated } in
  { all; env; inside; fp }

(* Each function of the program with its verdict, in the program's order. *)
let check (p : program) : (func * verdict) list =
  let { all; env; inside; fp } = slice p in
  let translated = fp.funcs in
  let sg = F.sigs fp in
  let claims = List.map (fun (f : func) -> List.filter_map exc_opt f.raises) inside in
  (* the compiler's placement: the sites it puts in a frame, the parameters it lets borrow *)
  let frame = List.filter Semantic.Escape.is_frame
      (List.sort_uniq compare (List.fold_left (fun acc (fn : F.func) -> List.fold_left sites_s acc fn.fbody) [] translated)) in
  let borrowed = List.map (fun (f : func) ->
      List.mapi (fun i _ -> not (Semantic.Escape.arg_escapes (Func f) i)) f.fsig.params) inside in
  let raises i (fn : F.func) =
    if F.func_raises_ok claims i fn then Raises_verified
    else
      let own = snd (F.rss claims (List.init (List.length fn.fparams) Fun.id) fn.fbody) in
      let beyond = List.filter (fun x -> not (F.handles (List.nth claims i) x)) own in
      Raises_beyond (List.sort_uniq compare (List.map exc_name beyond)) in
  List.map (fun f ->
      match index_of ( == ) f inside with
      | Some i ->
        let fn = List.nth translated i in
        (f, if F.check_func fp.classes sg fn then Accepted (raises i fn, F.func_esc_ok frame borrowed i fn)
            else Rejected)
      | None ->
        let why = match func env f with _ -> "?" | exception Outside why -> why in
        (f, Left_out why)) all

let report (p : program) : string list * bool =
  let vs = check p in
  let line ((f : func), v) = match v with
    | Accepted (r, frame) ->
      f.name ^ ": accepted"
      ^ (match r with
          | Raises_verified -> ", raise set verified"
          | Raises_beyond xs -> ", but RAISES " ^ String.concat ", " xs ^ " beyond the compiler's raise set")
      ^ (if frame then "" else ", and a FRAME OBJECT MAY ESCAPE (the compiler's placement)")
    | Rejected -> f.name ^ ": REJECTED by the verified checker"
    | Left_out why -> f.name ^ ": outside the slice (" ^ why ^ ")" in
  let n k = List.length (List.filter (fun (_, v) -> k v) vs) in
  let bad = n (function Accepted (Raises_beyond _, _) | Accepted (_, false) | Rejected -> true | _ -> false) in
  let summary = Printf.sprintf "formal: %d accepted (%d raise sets, %d frame placements verified), %d rejected, %d outside the slice"
      (n (function Accepted _ -> true | _ -> false)) (n (function Accepted (Raises_verified, _) -> true | _ -> false))
      (n (function Accepted (_, true) -> true | _ -> false))
      (n (( = ) Rejected)) (n (function Left_out _ -> true | _ -> false)) in
  (List.map line vs @ [ summary ], bad = 0)

(* -- the interpreter ----------------------------------------------------------------- *)

(* A printed value's text: str()'s, as the verified interpreter defines it (Semantics.text). *)
let show (v : F.value) = match F.text v with Some cps -> utf_8 cps | None -> "<object>"


(* What the program printed, newest last. *)
let printed (h : F.heap) = List.rev_map (fun vs -> String.concat " " (List.map show vs)) h.out

type run = Finished of string list | Raised of string list * string | Not_run of string

(* Runs the program's start (its initialisation and main), or its main, through the verified
   interpreter: what it printed, and the exception it ended with. The functions inside the
   slice are checked first, so the interpreter cannot get stuck. *)
let run (p : program) : run =
  let entry = match List.find_opt (fun (f : func) -> f.name = "$start") (program_funcs p) with
    | Some f -> Some f
    | None -> p.root.main in
  match entry with
  | None -> Not_run "the program has nothing to run"
  | Some f ->
    let sl = slice p in
    (match index_of ( == ) f sl.inside with
     | None ->
       let why = match func sl.env f with _ -> "?" | exception Outside why -> why in
       Not_run (Printf.sprintf "%s is outside the slice (%s)" f.name why)
     | Some i ->
       if not (F.check_program sl.fp) then Not_run "the verified checker rejects a function"
       else
         match F.call sl.fp max_int i [] F.empty_heap with
         | F.Ok (_, h) -> Finished (printed h)
         | F.Exn (x, h) -> Raised (printed h, exc_name x)
         | F.Timeout -> Not_run "out of fuel"
         | F.Stuck -> Not_run "stuck (a bug: the checker accepted the program)")
