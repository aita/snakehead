(* SPDX-License-Identifier: MIT *)
(* The loader (Front): the modules that import one another, and which reads of a module's names are checked when the
   program runs, as that module may be initialising still. *)

module A = Syntax.Ast
module W = Syntax.Ast_walk
open Hir
open Front_find
open Front_scopes
open Front_load

(* The import cycles: the strongly connected components of the modules' imports (at their top
   and inside functions, Front_load.require's [deps]) that hold more than one module or a module
   importing itself, each in the modules' order of loading (CPython's order of finishing their
   tops). *)
let cycles (order : unit_ list) : unit_ list list =
  let index = Hashtbl.create 16 in
  List.iteri (fun i (u : unit_) -> Hashtbl.replace index u.pyname i) order;
  let units = Array.of_list order in
  let succ = Array.map (fun (u : unit_) -> Array.of_list (List.filter_map (Hashtbl.find_opt index) u.deps)) units in
  List.filter_map (fun comp ->
      let comp = List.sort compare comp in
      match comp with
      | [ i ] when not (Array.mem i succ.(i)) -> None
      | _ -> Some (List.map (fun i -> units.(i)) comp)) (Callgraph.sccs_of succ)

(* -- reads of a module still initialising (PR 4b, 4c) ------------------------- *)

(* A read of a name of a module of an import cycle that may run while that module is still
   initialising (CPython's partly initialised module) gets a run-time check (Guards), which
   raises CPython's error where the name is not bound yet. What cpp and build still reject of a
   cycle (Build): its file, place and message. snakehead check accepts it. *)
let cycle_rejected : (string * A.loc * string) option ref = ref None

type init_state = Running of int  (** at the top-level statement of this line *) | Finished

(* The earliest state a module of a cycle was in where code ran while it was still initialising
   (not started, at a statement, or never). *)
type earliest = ENot | EAt of int | EDone

let earlier a b =
  match (a, b) with
  | ENot, _ | _, ENot -> ENot
  | EAt x, EAt y -> EAt (min x y)
  | (EAt _ as w), EDone | EDone, (EAt _ as w) -> w
  | EDone, EDone -> EDone

(* A read a top-level statement makes itself: `m.x` (in the statement's HIR, or only in its
   source: a class's bases, a def's decorators and defaults), or `from m import x`. *)
type top_read = TRead of A.loc | TSource of A.loc | TImport of int  (** the import's line *)

(* a function or a method, for its body *)
type bodied = Of_func of func | Of_meth of meth

(* Each such read raises CPython's NameError where it runs: the HIR expression made of it (the
   first, innermost, at its place) in a temporary after an unconditional raise (Guards); a read
   with no expression of its own left (folded, or a class's base, a decorator or a default the
   def or class statement evaluates) raises before the statement holding it. *)
let type_only_guards (checked : (unit_ * module_) list) =
  List.iter (fun ((u : unit_), (m : module_)) ->
      match Hashtbl.find_opt type_only_reads u.cname with
      | None | Some [] -> ()
      | Some reads ->
        let saved = !Syntax.Diag.file in
        Syntax.Diag.file := u.display;
        List.iter (fun (n, loc) ->
            Syntax.Diag.warn Syntax.Diag.Raises loc
              ~hint:(Printf.sprintf "import %s outside the `if TYPE_CHECKING:` block, or name it in annotations only" n)
              "%s is only imported for type checking (in `if TYPE_CHECKING:`): this read raises NameError (name '%s' is not defined) when it runs, as in CPython" n n) reads;
        Syntax.Diag.file := saved;
        let at = Hashtbl.create 8 in
        List.iter (fun (n, (l : A.loc)) -> Hashtbl.replace at (l.line, l.col) n) reads;
        let read n : Guards.read = { md = u.cname; bound = Guards.Never; err = "NameError"; message = Printf.sprintf "name '%s' is not defined" n } in
        let found = Hashtbl.create 8 in
        let guard_body (b : stmt list) =
          let seen = Hashtbl.create 4 in
          fst (Guards.guard_block ~need:(fun (e : expr) ->
              let k = (e.loc.line, e.loc.col) in
              match Hashtbl.find_opt at k with
              | Some n when not (Hashtbl.mem seen k) -> Hashtbl.replace seen k (); Hashtbl.replace found k (); [ read n ]
              | _ -> []) b) in
        let funcs = List.filter_map (function IFunc f -> Some f | _ -> None) m.items in
        let meths = List.concat_map (function IClass c -> c.methods | _ -> []) m.items in
        List.iter (fun ((f : func), _) -> f.body <- guard_body f.body) m.closures;
        List.iter (fun ((f : func), _) -> f.body <- guard_body f.body) m.method_closures;
        List.iter (fun (mt : meth) -> mt.mbody <- guard_body mt.mbody) meths;
        List.iter (fun (f : func) -> f.body <- guard_body f.body) funcs;
        (* the rest: before the innermost statement holding the read, in the innermost body *)
        let left = List.filter (fun (_, (l : A.loc)) -> not (Hashtbl.mem found (l.line, l.col))) reads in
        let rec place line g (b : stmt list) : stmt list option =
          let holds (s : stmt) = s.sloc.line <= line && line <= max s.sloc.line s.sloc.end_line in
          if not (List.exists holds b) then None
          else
            Some (List.concat_map (fun (s : stmt) ->
                if not (holds s) then [ s ]
                else
                  let inner = ref false in
                  let sub (x : stmt list) = match (if !inner then None else place line g x) with
                    | Some y -> inner := true; y
                    | None -> x in
                  let s' = { s with s = (match s.s with
                      | If (c, a, o) -> let a = sub a in If (c, a, sub o)
                      | While (c, x) -> While (c, sub x)
                      | ForRange (v, a, z, st, x) -> ForRange (v, a, z, st, sub x)
                      | ForList (v, x, y) -> ForList (v, x, sub y)
                      | ForIter (v, x, y) -> ForIter (v, x, sub y)
                      | With (a, v, en, ex, x) -> With (a, v, en, ex, sub x)
                      | Try (x, hs, o, f) ->
                        let x = sub x in
                        let hs = List.map (fun (h : handler) -> { h with hbody = sub h.hbody }) hs in
                        let o = sub o in
                        Try (x, hs, o, sub f)
                      | d -> d) } in
                  if !inner then [ s' ] else [ g; s' ]) b) in
        let bodies = List.map (fun ((f : func), _) -> Of_func f) m.closures @ List.map (fun ((f : func), _) -> Of_func f) m.method_closures
                     @ List.map (fun mt -> Of_meth mt) meths @ List.map (fun f -> Of_func f) funcs in
        (* whether a line is inside a def's body (not its decorators or defaults) *)
        let rec in_body line (b : H1.Tree.stmt list) =
          List.exists (fun (s : H1.Tree.stmt) ->
              match s.s with
              | H1.Tree.FunctionDef { body = first :: _ as body; _ } ->
                (first.sloc.line <= line && line <= s.sloc.end_line) || in_body line body
              | H1.Tree.ClassDef c -> in_body line c.cbody
              | _ -> List.exists (in_body line) (H1.Walk.blocks s)) b in
        let top = ref [] in
        List.iter (fun (n, (l : A.loc)) ->
            let g = Guards.guard (read n) l in
            let rec go = function
              | of_ :: rest ->
                (match place l.line g (match of_ with Of_func f -> f.body | Of_meth mt -> mt.mbody) with
                 | Some b -> (match of_ with Of_func f -> f.body <- b | Of_meth mt -> mt.mbody <- b)
                 | None -> go rest)
              | [] ->
                (* a class's base, a def's decorator or default, an alias's value: the def or
                   class statement has none of its own; the read raises before the first
                   statement after it *)
                if not (in_body l.line u.h1.body) then top := (l.line, [ g ]) :: !top in
            go bodies) left;
        if !top <> [] then
          match List.find_opt (fun (f : func) -> f.name = Names.hidden "init" && f.extern = None) funcs with
          | Some f -> f.body <- Guards.before_lines (List.rev !top) f.body
          | None -> ()) checked

(* Whether a value of type [a] may be passed where [b] is expected, or the reverse: false
   only for shapes that cannot meet (an int and a str, a list and a dict...) *)
let rec may_match (a : ty) (b : ty) =
  let shape = function
    | TInt | TFloat | TBool | TFixed _ -> Some 0 | TStr -> Some 1 | TBytes -> Some 2 | TNone -> Some 3
    | TList _ -> Some 4 | TDict _ -> Some 5 | TSet _ -> Some 6 | TTuple _ | TTupleOf _ -> Some 7
    | TFunc _ -> Some 8 | TFrozenSet _ -> Some 9 | TByteArray -> Some 10 | TArray TInt -> Some 11 | TArray _ -> Some 12
    | _ -> None in
  match (a, b) with
  | TList x, TList y | TSet x, TSet y | TFrozenSet x, TFrozenSet y -> may_match x y
  | TDict (k, v), TDict (k', v') -> may_match k k' && may_match v v'
  | TTuple xs, TTuple ys -> List.length xs = List.length ys && List.for_all2 may_match xs ys
  | TFunc (ps, r), TFunc (qs, r') -> List.length ps = List.length qs && List.for_all2 may_match ps qs && may_match r r'
  | TOptional x, TOptional y -> may_match x y
  | (TOptional _, TNone) | (TNone, TOptional _) -> true
  | (TOptional x, y) | (y, TOptional x) -> may_match x y
  | _ -> (match (shape a, shape b) with Some s, Some s' -> s = s' | _ -> true)

(* The dotted reads ([A.Attribute]s, by place) a statement of a module's top makes before
   anything in it may run code (a call) or branch, in the order it makes them *)
let sure_reads (t : A.stmt) =
  let acc = ref [] in
  let rec walk sure (e : A.expr) =
    let rest_unsure xs = List.iter (fun x -> ignore (walk false x)) xs in
    match e.desc with
    | A.Attribute (o, _) ->
      if sure then acc := e.loc :: !acc;
      walk sure o
    | A.Name _ | A.Constant _ | A.Lambda _ -> sure
    | A.Call (f, args, kws) ->
      let s = List.fold_left walk (walk sure f) args in
      ignore (List.fold_left (fun s (k : A.keyword) -> walk s k.value) s kws);
      false
    | A.IfExp (c, a, b) -> ignore (walk sure c); rest_unsure [ a; b ]; false
    | A.BoolOp (_, v :: rest) -> ignore (walk sure v); rest_unsure rest; false
    | A.Compare (l, _, c :: rest) ->
      let s = walk (walk sure l) c in
      rest_unsure rest;
      if rest = [] then s else false
    | A.ListComp (x, g :: gs) | A.SetComp (x, g :: gs) | A.GeneratorExp (x, g :: gs) ->
      ignore (walk sure g.iter); rest_unsure (x :: g.ifs @ List.concat_map (fun (c : A.comprehension) -> c.iter :: c.ifs) gs); false
    | A.DictComp (k, v, g :: gs) ->
      ignore (walk sure g.iter); rest_unsure (k :: v :: g.ifs @ List.concat_map (fun (c : A.comprehension) -> c.iter :: c.ifs) gs); false
    | A.Dict (ks, vs) ->
      List.fold_left2 (fun s k v -> walk (match k with Some k -> walk s k | None -> s) v) sure ks vs
    | A.Yield _ | A.YieldFrom _ | A.Await _ -> rest_unsure (W.children e); false
    | A.BinOp _ | A.UnaryOp _ | A.Set _ | A.List _ | A.Tuple _ | A.Subscript _ | A.Starred _ | A.Slice _ | A.JoinedStr _
    | A.FormattedValue _ | A.NamedExpr _ ->
      List.fold_left walk sure (W.children e)
    | _ -> rest_unsure (W.children e); false in
  let walk_all xs = ignore (List.fold_left walk true xs) in
  (match t.s with
   | A.Assign (ts, v) -> walk_all (v :: ts)
   | A.AugAssign (x, _, v) -> walk_all [ x; v ]
   | A.AnnAssign (x, _, Some v, _) -> walk_all [ v; x ]
   | A.Expr e -> walk_all [ e ]
   | A.FunctionDef f -> walk_all (f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults)
   | A.ClassDef c -> walk_all (c.cdecorators @ c.bases @ List.map (fun (k : A.keyword) -> k.value) c.keywords)
   | _ -> ());
  List.rev !acc

(* Where [u]'s top binds [x]: the first def, class, constant or import binding it, or an
   assignment outside compound statements; none: only once its top has run. [assigned_at]: each module's
   first assignments, by its name, filled as they are asked *)
let bound_line assigned_at (u : unit_) x =
  let a = Option.map fst (Hashtbl.find_opt u.top_lines x) in
  let lines = match Hashtbl.find_opt assigned_at u.cname with
    | Some t -> t
    | None ->
      (* each name's first assignment at the top, once per module *)
      let t = Hashtbl.create 64 in
      let add n line = if not (Hashtbl.mem t n) then Hashtbl.replace t n line in
      List.iter (fun (s : A.stmt) ->
          List.iter (fun n -> add n s.sloc.line) (List.concat_map W.walrus_in (W.own_exprs s));
          match s.s with
          | A.Assign (ts, _) -> List.iter (fun n -> add n s.sloc.line) (List.concat_map W.target_names ts)
          (* (the line of ours that says that a variable of dynamic code is unbound binds nothing) *)
          | A.AnnAssign (_, _, Some { desc = A.Name v; _ }, _) when v = Dynamic.unbound_name -> ()
          | A.AnnAssign ({ desc = A.Name n; _ }, _, Some _, _) -> add n s.sloc.line
          | _ -> ()) u.parsed.body;
      Hashtbl.replace assigned_at u.cname t;
      t in
  let b = Hashtbl.find_opt lines x in
  match (a, b) with Some a, Some b -> Some (min a b) | (Some _ as l), None | None, l -> l

(* -- the program's code, as a statement's run may follow it -- *)

(* A function, a class (any method of it), or the calls of values of one type *)
type node = [ `F of func | `C of cls | `V of ty ]

type code = {
  st : state;
  checked : (unit_ * module_) list;
  scc : (string, string list) Hashtbl.t;  (** the modules of a module's cycle; modules by their C++ names here *)
  by_cname : (string, unit_) Hashtbl.t;
  hir_of : (string, module_) Hashtbl.t;
  module_funcs : string -> func list;  (** the functions of a module's top *)
  init_of : string -> func option;  (** ... its initialisation *)
  assigned_at : (string, (string, int) Hashtbl.t) Hashtbl.t;  (** bound_line's *)
  node_of : (int, node) Hashtbl.t;  (** the nodes met so far, by their numbers *)
  reads_of : expr -> (string * string) list;  (** the names of a cycle's modules that an expression reads itself: the module, the name *)
  scan : top:bool -> reader:string -> stmt list list -> (string * string) list * string list * int list;
  (** what statements do themselves, in the module [reader]: the names read, the cycle's modules imported, the nodes that they may run *)
  direct : int -> string list * int list  (** a node's imports and the nodes that it may run *)
}

(* A module's initialisation *)
let is_init (f : func) = f.name = Names.hidden "init" && f.extern = None

(* The code of a program checked, whose import cycles are [cycles] *)
let code_of (st : state) (cycles : unit_ list list) (checked : (unit_ * module_) list) : code =
  let scc = Hashtbl.create 16 in
  List.iter (fun (c : unit_ list) ->
      let names = List.map (fun (u : unit_) -> u.cname) c in
      List.iter (fun (u : unit_) -> Hashtbl.replace scc u.cname names) c) cycles;
  let by_cname = Hashtbl.create 16 in
  List.iter (fun (u : unit_) -> Hashtbl.replace by_cname u.cname u) st.order;
  let hir_of = Hashtbl.create 16 in
  List.iter (fun ((u : unit_), (m : module_)) -> Hashtbl.replace hir_of u.cname m) checked;
  let funcs_of = Hashtbl.create 16 in
  let module_funcs c =
    match Hashtbl.find_opt funcs_of c with
    | Some l -> l
    | None ->
      let l = match Hashtbl.find_opt hir_of c with
        | Some m -> List.filter_map (function IFunc f -> Some f | _ -> None) m.items
        | None -> [] in
      Hashtbl.replace funcs_of c l;
      l in
  let init_of c = List.find_opt is_init (module_funcs c) in
  (* whether [f] is a function of its module's top (by name, then identity) *)
  let by_name = Hashtbl.create 16 in
  let is_module_func (f : func) =
    let t = match Hashtbl.find_opt by_name f.fmod with
      | Some t -> t
      | None ->
        let t = Hashtbl.create 64 in
        List.iter (fun (g : func) -> Hashtbl.add t g.name g) (module_funcs f.fmod);
        Hashtbl.replace by_name f.fmod t;
        t in
    List.memq f (Hashtbl.find_all t f.name) in
  let assigned_at = Hashtbl.create 16 in
  let take n l = List.filteri (fun i _ -> i < n) l in
  (* whether a call of a value of type Callable[[args], r] may run [f] *)
  let func_matches (f : func) args r =
    let pos = List.filter (fun (p : param) -> p.pkind = Positional || p.pkind = PosOnly) f.fsig.params in
    let required = List.length (List.filter (fun (p : param) -> p.pdefault = None) pos) in
    let var = List.exists (fun (p : param) -> p.pkind = VarArgs) f.fsig.params in
    let n = List.length args in
    let k = min n (List.length pos) in
    n >= required && (var || n <= List.length pos)
    && List.for_all2 (fun (p : param) a -> may_match p.pty a) (take k pos) (take k args)
    && (f.generator <> None || f.fast.is_async || may_match f.fsig.ret r) in
  (* the functions, classes and bound methods' classes the program uses as values *)
  let escaped = lazy (
    let fs = ref [] and cs = ref [] in
    let add_c c = if not (List.memq c !cs) then cs := c :: !cs in
    List.iter (fun ((_ : unit_), (m : module_)) ->
        let funcs = List.filter_map (function IFunc f -> Some f | _ -> None) m.items
                    @ List.map fst m.closures @ List.map fst m.method_closures in
        let bodies = List.map (fun (f : func) -> f.body) funcs
                     @ List.concat_map (function IClass c -> List.map (fun (me : meth) -> me.mbody) c.methods | _ -> []) m.items in
        List.iter (fun b ->
            List.iter (Hir.iter_expr (fun (e : expr) ->
                match e.e with
                | FuncRef f | GenericRef (f, _) | Closure f -> if not (List.memq f !fs) then fs := f :: !fs
                | TypeRef ty -> List.iter add_c (classes_in_ty [] ty)
                | BoundMethod (_, me) -> add_c me.mcls
                | _ -> ())) (Hir.block_exprs b)) bodies) checked;
    (!fs, !cs)) in
  (* the nodes: functions and classes (by name, then identity: a structural compare could loop
     on cyclic records), and the calls of values of one type *)
  let ids_f = Hashtbl.create 256 and ids_c = Hashtbl.create 64 and ids_v = Hashtbl.create 16 in
  let node_of = Hashtbl.create 256 in
  let count = ref 0 in
  let id_of tbl key v mk =
    let l = Option.value ~default:[] (Hashtbl.find_opt tbl key) in
    match List.find_opt (fun (v', _) -> v' == v) l with
    | Some (_, i) -> i
    | None ->
      let i = !count in
      incr count;
      Hashtbl.replace tbl key ((v, i) :: l);
      Hashtbl.replace node_of i (mk v);
      i in
  let id_f (f : func) = id_of ids_f (f.fmod, f.name) f (fun f -> `F f) in
  let id_c (c : cls) = let c = generic_of c in id_of ids_c (c.cmod, c.cname) c (fun c -> `C c) in
  let id_v (t : ty) = let k = ty_name t in
    match Hashtbl.find_opt ids_v k with
    | Some i -> i
    | None -> let i = !count in incr count; Hashtbl.replace ids_v k i; Hashtbl.replace node_of i (`V t); i in
  (* the names of modules a read finds (module, name): a module variable, a constant, an enum,
     a function of a module's top, a class *)
  let reads_of (e : expr) =
    match e.e with
    | Local { vglobal = Some md; vname; _ } when Hashtbl.mem Class_consts.constant_of vname ->
      [ (md, fst (Hashtbl.find Class_consts.constant_of vname)) ]   (* a class's attribute: the class *)
    | Const { kcls = Some c; _ } | Call (Builtin { bk = ClassObject c; _ }, _, _) -> let g = generic_of c in [ (g.cmod, g.cname) ]
    | Const k when Hashtbl.mem Class_consts.constant_of k.kname -> [ (k.kmod, fst (Hashtbl.find Class_consts.constant_of k.kname)) ]
    | Local { vglobal = Some md; vname; _ } when vname <> "" && vname.[0] <> '$' -> [ (md, vname) ]
    | Const k when k.kcls = None -> [ (k.kmod, k.kname) ]
    | EnumMember (en, _) | Call (Builtin { bk = EnumOf en | EnumNamed en | EnumAll en; _ }, _, _) -> [ (en.emod, en.ename) ]
    | Call ((Func f | Generic (f, _)), _, _) | FuncRef f | GenericRef (f, _) when (not (is_init f)) && is_module_func f -> [ (f.fmod, f.name) ]
    | Call (Ctor (c, _), _, _) -> let g = generic_of c in [ (g.cmod, g.cname) ]
    | TypeRef ty -> List.map (fun (c : cls) -> (c.cmod, c.cname)) (classes_in_ty [] ty)
    | _ -> [] in
  (* what code reads and runs directly: the reads of names of modules of cycles (module,
     name), the imports inside functions of modules of cycles, and the nodes it reaches; [top]:
     the statement itself (its own module's names are the checker's) *)
  let scan ~top ~reader (bodies : stmt list list) =
    let reads = ref [] and imports = ref [] and succ = ref [] in
    let cls c = succ := id_c c :: !succ in
    let rec expr (e : expr) =
      List.iter cls (classes_in_ty [] e.ty);
      List.iter (fun ((md, _) as r) -> if Hashtbl.mem scc md && not (top && md = reader) then reads := r :: !reads) (reads_of e);
      (match e.e with
       | Call (Func f, _, _) when is_init f ->
         (* an import inside a function: it runs a module's top that has not started there *)
         if (not top) && Hashtbl.mem scc f.fmod then imports := f.fmod :: !imports
       | Call ((Func f | Generic (f, _)), _, _) | FuncRef f | GenericRef (f, _) -> if f.extern = None then succ := id_f f :: !succ
       | Closure f -> succ := id_f f :: !succ
       | CallValue (c, _, _) -> succ := id_v c.ty :: !succ
       | Call (Ctor (c, _), _, _) -> cls (generic_of c)
       | Call ((Method m | GenericMethod (m, _) | Super m), _, _) | BoundMethod (_, m) | Operator (_, _, m, _, _) -> cls m.mcls
       | TypeRef ty -> List.iter cls (classes_in_ty [] ty)
       | _ -> ());   (* (a Comp's statements: [body]) *)
      List.iter expr (Hir.children e)
    and body (b : stmt list) =
      List.iter (Hir.iter_stmt (fun (s : stmt) ->
          match s.s with
          | With (_, _, enter, exit, _) -> cls enter.mcls; cls exit.mcls
          | BaseInit (m, _, _) -> cls m.mcls
          | _ -> ())) b;
      List.iter expr (Hir.block_exprs b) in
    List.iter body bodies;
    (!reads, !imports, !succ) in
  (* a node's imports and successors, once *)
  let edges = Hashtbl.create 256 in
  let direct i =
    match Hashtbl.find_opt edges i with
    | Some r -> r
    | None ->
      let r = match Hashtbl.find node_of i with
        | `F (f : func) ->
          let _, im, s = scan ~top:false ~reader:f.fmod [ f.body ] in
          (im, s @ List.map (fun (_, g) -> id_f g) f.mono)
        | `C (c : cls) ->
          let _, im, s = scan ~top:false ~reader:c.cmod (List.map (fun (m : meth) -> m.mbody) c.methods) in
          (im, s @ Option.to_list (Option.map id_c c.base) @ List.map id_c c.subclasses)
        | `V t ->
          (* a callback: a function used as a value whose type may match, or a class *)
          let fs, cs = Lazy.force escaped in
          let fs = match t with
            | TFunc (args, r) -> List.filter (fun f -> func_matches f args r) fs
            | _ -> fs in
          let cs = match t with
            | TFunc (_, r) -> List.filter (fun (c : cls) -> may_match (TClass c) r) cs
            | _ -> cs in
          ([], List.map id_f fs @ List.map id_c cs) in
      Hashtbl.replace edges i r;
      r in
  { st; checked; scc; by_cname; hir_of; module_funcs; init_of; assigned_at; node_of; reads_of; scan; direct }

(* The markers of [u]'s imports at its top (not inside functions): their lines and modules *)
let markers (u : unit_) =
  let acc = ref [] in
  let rec go (s : H1.Tree.stmt) =
    match H1.Walk.marker_module s with
    | Some c -> acc := (s.sloc.line, c) :: !acc
    | None -> (match s.s with H1.Tree.FunctionDef _ | H1.Tree.ClassDef _ -> () | _ -> List.iter (List.iter go) (H1.Walk.blocks s)) in
  List.iter go u.h1.body;
  List.rev !acc

(* Whether `from v import x` imports the submodule v.x: CPython finds it in sys.modules, however
   far v and it are initialised *)
let own_submodule (v : unit_) x = match resolve v x with Some (Mod m) -> m = v.pyname ^ "." ^ x | _ -> false

(* -- the tops run as CPython runs them -- *)

(* What running them finds *)
type found = {
  earliest : (string, earliest) Hashtbl.t;  (** the earliest state each module was in where code ran *)
  solo : (string, int) Hashtbl.t;
  (** where a module's top runs code while the other modules of its cycle are finished: the
      earliest such statement's line; that code's reads of the module's names, from another
      module's code, are CPython's AttributeError (the checker takes the module's own) *)
  top_reads : (string * int, (string * string * top_read) list) Hashtbl.t;
  (** the reads each top-level statement makes itself that need a check: (module, statement's
      line) -> (module read, name, where) *)
  certain : (string * int, unit_ * A.loc * string * string * int * bool) Hashtbl.t;
  (** the reads certain to fail: (reader, place, module read, name, its order in the statement), and whether it is a
      `from m import x`; by the reader's name and the statement's line *)
  reached : int list;  (** the nodes of the code that the tops may run while a module of a cycle is still initialising *)
  dynamic : (string, unit) Hashtbl.t  (** the cycles whose order is not followed, by the first module of each *)
}

(* The tops run, from the first module's and from each import of a cycle's module inside a function *)
let run_tops { st; checked; scc; by_cname; init_of; assigned_at; scan; direct; _ } : found =
  (* the HIR of the top-level statement [t] of module [c]: its initialisation's statements on
     its lines (grouped once per module) *)
  let tops = Hashtbl.create 16 in
  let here_of c (t : A.stmt) =
    let by_line = match Hashtbl.find_opt tops c with
      | Some h -> h
      | None ->
        let h = Hashtbl.create 64 in
        (match init_of c with
         | Some f -> List.iter (fun (s : stmt) -> Hashtbl.add h s.sloc.line s) f.body
         | None -> ());
        Hashtbl.replace tops c h;
        h in
    List.concat_map (fun l -> List.rev (Hashtbl.find_all by_line l)) (List.init (t.sloc.end_line - t.sloc.line + 1) (fun i -> t.sloc.line + i)) in
  let reject (u : unit_) loc msg = if !cycle_rejected = None then cycle_rejected := Some (u.display, loc, msg) in
  (* -- D1: a read the order of initialisation shows always fails stays
     CPython's run-time error, and is also warned of when compiling ([certain]). Only where it is
     sure: in the simulation from the first module's top while every statement run so far (in
     any module) is inert, so that the imports at the tops are all that decides the order; the
     read made by a statement at its module's top itself, before anything in that statement may
     run code or branch; the module read running at a statement, and the name bound in it only
     later (at its top, outside compound statements), not by any statement up to the running
     one, nor by a function (`global`), nor as a submodule; and its cycle not dynamic. -- *)
  let plain_decorator (d : A.expr) =
    match d.desc with
    | A.Name ("dataclass" | "staticmethod" | "classmethod" | "property" | "abstractmethod" | "final" | "override" | "overload" | "noalloc" | "noraise") -> true
    | _ -> false in
  (* whether [u] binds `print` itself *)
  let print_bound = Hashtbl.create 8 in
  let own_print (u : unit_) =
    match Hashtbl.find_opt print_bound u.cname with
    | Some b -> b
    | None ->
      let b = Hashtbl.mem u.top_lines "print" || List.mem "print" (fst (scope_names u.parsed.body))
              || List.exists (fun (s : A.stmt) -> match s.s with
                  | A.ImportFrom (_, aliases, _) -> List.exists (fun (a : A.alias) -> Option.value a.asname ~default:a.aname = "print" || a.aname = "*") aliases
                  | _ -> false) u.parsed.body in
      Hashtbl.replace print_bound u.cname b;
      b in
  (* no call, but of the built-in print *)
  let rec no_call (u : unit_) (e : A.expr) =
    match e.desc with
    | A.Call ({ desc = A.Name "print"; _ }, args, kws) when not (own_print u) ->
      List.for_all (no_call u) (args @ List.map (fun (k : A.keyword) -> k.value) kws)
    | A.Call _ | A.Yield _ | A.YieldFrom _ | A.Await _ -> false
    | _ -> List.for_all (no_call u) (W.children e) in
  (* a statement of [u]'s top that runs no code of the program and imports nothing but by its own
     import markers: with no call (but print), no object of a class of the program exists for an
     operator or an attribute to run code of *)
  let rec inert (u : unit_) ~in_class (t : A.stmt) =
    let no_call = no_call u in
    match t.s with
    | A.Import _ | A.ImportFrom _ -> not in_class   (* (a class's body imports where no marker is) *)
    | A.Pass | A.Global _ -> true
    | A.Assign (ts, v) -> List.for_all no_call (v :: ts)
    | A.AugAssign (x, _, v) -> no_call x && no_call v
    | A.AnnAssign (x, _, v, _) -> no_call x && Option.fold ~none:true ~some:no_call v
    | A.Expr e -> no_call e
    | A.FunctionDef f ->
      List.for_all plain_decorator f.decorators && List.for_all no_call (f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults)
    | A.ClassDef c ->
      List.for_all plain_decorator c.cdecorators
      && List.for_all no_call (c.bases @ List.map (fun (k : A.keyword) -> k.value) c.keywords)
      && List.for_all (inert u ~in_class:true) c.cbody
    | _ -> false in
  (* the names [v]'s top binds in its statements up to line [at] (in their blocks too) *)
  let bound_by (v : unit_) at =
    let stmts = List.filter (fun (s : A.stmt) -> s.sloc.line <= at) v.parsed.body in
    let rec imported (s : A.stmt) =
      (match s.s with
       | A.Import aliases ->
         List.map (fun (a : A.alias) -> match a.asname with Some x -> x | None -> List.hd (String.split_on_char '.' a.aname)) aliases
       | A.ImportFrom (_, aliases, _) -> List.map (fun (a : A.alias) -> Option.value a.asname ~default:a.aname) aliases
       | _ -> [])
      @ List.concat_map (List.concat_map imported) (W.blocks s) in
    fst (scope_names stmts) @ List.concat_map imported stmts in
  let sure = ref false in
  let certain = Hashtbl.create 8 in
  let certain_unbound state md x =
    match Hashtbl.find_opt state md with
    | Some (Running at) -> (
      let v = Hashtbl.find by_cname md in
      match bound_line assigned_at v x with
      | Some l when l >= at ->
        (* (a module-level __getattr__ is rejected:) *)
        (not (List.mem x (bound_by v at))) && (not (List.mem x (W.rebound_globals v.parsed.body)))
        && (not (Hashtbl.mem st.units (v.pyname ^ "." ^ x))) && not (rebound st v.pyname x)
      | _ -> false)
    | _ -> false in
  let note_certain (u : unit_) (t : A.stmt) loc md x order import =
    let k = (u.cname, t.sloc.line) in
    match Hashtbl.find_opt certain k with
    | Some (_, _, _, _, o, _) when o <= order -> ()
    | _ -> Hashtbl.replace certain k (u, loc, md, x, order, import) in
  let earliest = Hashtbl.create 16 in
  let lower md w = Hashtbl.replace earliest md (earlier w (Option.value (Hashtbl.find_opt earliest md) ~default:EDone)) in
  let roots = ref [] in
  let solo = Hashtbl.create 8 in
  let top_reads = Hashtbl.create 16 in
  let add_top (u : unit_) (t : A.stmt) md x where =
    let k = (u.cname, t.sloc.line) in
    let l = Option.value ~default:[] (Hashtbl.find_opt top_reads k) in
    if not (List.mem (md, x, where) l) then Hashtbl.replace top_reads k ((md, x, where) :: l) in
  (* the statement [t] of [u]'s top, run with the modules in [state]; [force]: in any state *)
  let check_stmt ~force state (u : unit_) members (t : A.stmt) =
    let mine c = List.mem c members in
    let sure_locs = if !sure && not force then sure_reads t else [] in
    let sure_at loc = List.find_index (( = ) loc) sure_locs in
    let unsafe m x =
      force
      || match Hashtbl.find_opt state m with
      | Some Finished -> false
      | Some (Running at) -> not (match bound_line assigned_at (Hashtbl.find by_cname m) x with Some l -> l < at | None -> false)
      | None -> true in
    let unit_of py = Hashtbl.find_opt st.units py in
    (* a dotted name naming a module of the cycle's name: m.x, pkg.m.x (the module found
       through the names the top's imports make usable) *)
    let dotted_read (e : A.expr) =
      match W.dotted_parts e with
      | Some parts when List.length parts >= 2 ->
        let n = List.length parts in
        let rec longest k =
          if k = 0 then None
          else
            let prefix = String.concat "." (List.filteri (fun i _ -> i < k) parts) in
            match Hashtbl.find_opt u.aliases prefix with
            | Some m when k < n -> Some (m, List.nth parts k)
            | _ -> longest (k - 1) in
        (match longest (n - 1) with
         | Some (m, x) -> (
           match unit_of m with
           | Some v when mine v.cname && resolve v x <> None ->
             if unsafe v.cname x then begin
               add_top u t v.cname x (TSource e.loc);
               match sure_at e.loc with
               | Some order when certain_unbound state v.cname x -> note_certain u t e.loc v.cname x order false
               | _ -> ()
             end;
             true
           | Some _ -> true
           | None -> true)
         | None -> false)
      | _ -> false in
    let others_open () = force || List.exists (fun c -> c <> u.cname && Hashtbl.find_opt state c <> Some Finished) members in
    let rec expr (e : A.expr) = if not (dotted_read e) then List.iter expr (children e) in
    let rec stmt (s : A.stmt) =
      match s.s with
      | A.FunctionDef f -> List.iter expr (f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults)
      | A.ClassDef c ->
        List.iter expr (c.cdecorators @ c.bases @ List.map (fun (k : A.keyword) -> k.value) c.keywords);
        List.iter stmt c.cbody
      | A.ImportFrom (modname, names, level) -> (
        match unit_of (from_module u s modname level) with
        | Some v when mine v.cname ->
          List.iteri (fun order (a : A.alias) ->
              if a.aname = "*" then begin
                if force || Hashtbl.find_opt state v.cname <> Some Finished then
                  reject u s.sloc (Printf.sprintf "from %s import * while module %s is still initialising (an import cycle): CPython binds only the names %s has bound so far, which Snakehead does not follow; not supported (a compile-time difference): import the names one by one" v.pyname v.pyname v.pyname)
              end
              else if not (own_submodule v a.aname) && resolve v a.aname <> None && unsafe v.cname a.aname then begin
                add_top u t v.cname a.aname (TImport s.sloc.line);
                if s == t && !sure && (not force) && certain_unbound state v.cname a.aname then
                  note_certain u t a.alias_loc v.cname a.aname order true
              end) names
        | _ -> ())
      | _ ->
        List.iter expr (W.stmt_exprs s);
        (* the defs, classes and from-imports in its blocks (their expressions are its own) *)
        let rec nested (b : A.stmt) =
          match b.s with
          | A.FunctionDef _ | A.ClassDef _ | A.ImportFrom _ -> stmt b
          | _ -> List.iter (List.iter nested) (W.blocks b) in
        List.iter (List.iter nested) (W.blocks s) in
    stmt t;
    (* where the statement runs code: [u] is running; the other members each running (R),
       finished (F) or not started (N). What records the reads of names that code makes:
         others            the others' names         u's names
         some R            lowered (R: EAt, F: EDone, N: ENot)
                                                     lowered (EAt): read by any code
         no R, some N      lowered (F: EDone, N: ENot)
                                                     solo: read by another module's code
                                                     (u's own code: the checker's)
         all F             -                         solo
       force (a dynamic cycle): every member lowered to ENot. *)
    let solo_at () =
      match Hashtbl.find_opt state u.cname with
      | Some (Running at) ->
        if not (match Hashtbl.find_opt solo u.cname with Some a -> a <= at | None -> false) then Hashtbl.replace solo u.cname at
      | _ -> () in
    (* the reads in the statement's HIR, and the code it runs, while another module of the
       cycle is not finished *)
    if others_open () then begin
      let r, _, s = scan ~top:true ~reader:u.cname [ here_of u.cname t ] in
      List.iter (fun (md, x) -> if mine md && unsafe md x then add_top u t md x (TRead t.sloc)) r;
      if s <> [] then begin
        roots := s @ !roots;
        let other_running = force || List.exists (fun c -> c <> u.cname && (match Hashtbl.find_opt state c with Some (Running _) -> true | _ -> false)) members in
        List.iter (fun c ->
            if c <> u.cname || other_running then
              lower c (if force then ENot else match Hashtbl.find_opt state c with
                  | Some Finished -> EDone | Some (Running at) -> EAt at | None -> ENot)) members;
        if not other_running then solo_at ()
      end
    end
    else begin
      let _, _, s = scan ~top:true ~reader:u.cname [ here_of u.cname t ] in
      if s <> [] then begin
        roots := s @ !roots;
        solo_at ()
      end
    end in
  (* [c]'s top, run where its import is *)
  let rec run state c =
    if not (Hashtbl.mem state c) then
      match Hashtbl.find_opt by_cname c with
      | None -> ()
      | Some u ->
        let pending = ref (markers u) in
        let take upto =
          let now, later = List.partition (fun (l, _) -> l <= upto) !pending in
          pending := later;
          List.iter (fun (_, m) -> run state m) now in
        List.iter (fun (t : A.stmt) ->
            Hashtbl.replace state c (Running t.sloc.line);
            (* a compound statement may run its imports or not: the order is not sure from it on *)
            if W.blocks t <> [] then sure := false;
            take t.sloc.end_line;
            (match Hashtbl.find_opt scc c with
             | Some members -> check_stmt ~force:false state u members t
             | None -> ());
            (* (a statement certain to raise ends the top: nothing after it is sure) *)
            if Hashtbl.mem certain (c, t.sloc.line) || not (inert u ~in_class:false t) then sure := false) u.parsed.body;
        take max_int;
        Hashtbl.replace state c Finished in
  (match List.rev st.order with
   | root :: _ ->
     sure := true;
     run (Hashtbl.create 16) root.cname;
     sure := false
   | [] -> ());
  (* the cycles entered by an import inside a function *)
  let entries = ref [] in
  List.iter (fun ((_ : unit_), (m : module_)) ->
      (* (not the initialisations, whose markers are the imports at the tops) *)
      let funcs = List.filter_map (function IFunc f when not (String.starts_with ~prefix:"$" f.name) -> Some f | _ -> None) m.items
                  @ List.map fst m.closures @ List.map fst m.method_closures in
      let bodies = List.map (fun (f : func) -> f.body) funcs
                   @ List.concat_map (function IClass c -> List.map (fun (me : meth) -> me.mbody) c.methods | _ -> []) m.items in
      List.iter (fun b ->
          List.iter (Hir.iter_expr (fun (e : expr) ->
              match e.e with
              | Call (Func f, _, _) when is_init f && Hashtbl.mem scc f.fmod && not (List.mem f.fmod !entries) -> entries := f.fmod :: !entries
              | _ -> ())) (Hir.block_exprs b)) bodies) checked;
  List.iter (fun c -> run (Hashtbl.create 16) c) (List.rev !entries);
  (* the code reached while a module of a cycle is still initialising; an import of a module of
     a cycle in it makes that cycle dynamic: each statement of its tops checked in any state *)
  let reached = Hashtbl.create 256 and order = ref [] in
  let dynamic = Hashtbl.create 4 in
  let rec reach () =
    match !roots with
    | [] -> ()
    | i :: rest ->
      roots := rest;
      if not (Hashtbl.mem reached i) then begin
        Hashtbl.replace reached i ();
        order := i :: !order;
        let im, s = direct i in
        roots := s @ !roots;
        List.iter (fun md ->
            let members = Hashtbl.find scc md in
            let first = List.hd members in
            (* only an import that may start the module changes the order: one of a module
               every statement running code has seen started does not *)
            let may_start = match Hashtbl.find_opt earliest md with Some (EAt _ | EDone) -> false | Some ENot | None -> true in
            if may_start && not (Hashtbl.mem dynamic first) then begin
              Hashtbl.replace dynamic first ();
              List.iter (fun c ->
                  match Hashtbl.find_opt by_cname c with
                  | Some u -> List.iter (check_stmt ~force:true (Hashtbl.create 1) u members) u.parsed.body
                  | None -> ()) members
            end) im
      end;
      reach () in
  reach ();
  { earliest; solo; top_reads; certain; reached = !order; dynamic }

(* D1's warnings: the reads certain to fail, in a cycle the simulation follows *)
let warn_certain { scc; by_cname; assigned_at; _ } { certain; dynamic; _ } =
  let saved_file = !Syntax.Diag.file in
  Hashtbl.iter (fun _ ((u : unit_), loc, md, x, _, import) ->
      let members = Hashtbl.find scc md in
      let v = Hashtbl.find by_cname md in
      match bound_line assigned_at v x with
      | Some l when not (Hashtbl.mem dynamic (List.hd members)) ->
        Syntax.Diag.file := u.display;
        let hint = Printf.sprintf "bind %s in %s before the import that leads here, or import %s and read %s.%s where its top has run" x v.pyname v.pyname v.pyname x in
        if import then
          Syntax.Diag.warn Syntax.Diag.Raises loc ~hint
            "`from %s import %s` runs while module %s is still initialising (an import cycle), before line %d of %s binds %s: ImportError when it runs, as in CPython"
            v.pyname x v.pyname l v.rel x
        else
          Syntax.Diag.warn Syntax.Diag.Raises loc ~hint
            "%s of module %s is read while %s is still initialising (an import cycle), before line %d of %s binds it: AttributeError when it runs, as in CPython"
            x v.pyname v.pyname l v.rel
      | _ -> ()) certain;
  Syntax.Diag.file := saved_file

(* -- the checks -- *)

(* Whether CPython takes [u]'s file for one that may hide a library's *)
let shadowing (st : state) (u : unit_) =
  (* a top-level module or package in the first directory of the search path: CPython 3.13+
     names it as a module that may hide a library *)
  (not (String.contains u.pyname '.'))
  && (match st.dirs with first :: _ -> find_in [ first ] u.pyname <> None | [] -> false)

(* CPython's messages of a read of [x], a name that [u] does not have yet: as an attribute, and by `from u import x` *)
let attr_message (st : state) (u : unit_) x =
  if shadowing st u then
    Printf.sprintf "module '%s' has no attribute '%s' (consider renaming '%s' if it has the same name as a library you intended to import)" u.pyname x u.rel
  else Printf.sprintf "partially initialized module '%s' from '%s' has no attribute '%s' (most likely due to a circular import)" u.pyname u.rel x

let import_message (st : state) (u : unit_) x =
  if shadowing st u then
    Printf.sprintf "cannot import name '%s' from '%s' (consider renaming '%s' if it has the same name as a library you intended to import)" x u.pyname u.rel
  else Printf.sprintf "cannot import name '%s' from partially initialized module '%s' (most likely due to a circular import) (%s)" x u.pyname u.rel

(* The checks put into the modules' code *)
let place_guards { st; scc; by_cname; hir_of; module_funcs; init_of; assigned_at; node_of; reads_of; _ } { earliest; solo; top_reads; reached; _ } =
  (* each module's variables, by name (what its initialisation assigns) *)
  let vars = Hashtbl.create 16 in
  let var_of md x =
    let t = match Hashtbl.find_opt vars md with
      | Some t -> t
      | None ->
        let t = Hashtbl.create 32 in
        let add (v : var) = if v.vglobal = Some md && not (Hashtbl.mem t v.vname) then Hashtbl.replace t v.vname v in
        (match init_of md with
         | Some f ->
           List.iter (Hir.iter_stmt (fun (s : stmt) ->
               match s.s with
               | Assign (v, _) | AugLocal (v, _, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> add v
               | Unpack (vs, _) -> List.iter add vs
               | With (_, Some v, _, _, _) -> add v
               | Try (_, hs, _, _) -> List.iter (fun (h : handler) -> Option.iter add h.hvar) hs
               | _ -> ())) f.body
         | None -> ());
        Hashtbl.replace vars md t;
        t in
    Hashtbl.find_opt t x in
  (* the top-level statements of [u]'s top: their first and last lines, and the one holding a
     line (once per module) *)
  let spans (u : unit_) = List.map (fun (s : A.stmt) -> (s.sloc.line, s.sloc.end_line)) u.parsed.body in
  let holders = Hashtbl.create 16 in
  let holding (u : unit_) line =
    let h = match Hashtbl.find_opt holders u.cname with
      | Some h -> h
      | None -> let h = Guards.holding (spans u) in Hashtbl.replace holders u.cname h; h in
    h line in
  let flagged = Hashtbl.create 8 in
  let marked = Hashtbl.create 8 in
  (* what says that [x] of [md] is bound *)
  let bound md x : Guards.bound =
    let u = Hashtbl.find by_cname md in
    let flag () =
      match var_of md x with
      | Some v ->
        if not v.vmaybe then Hashtbl.replace flagged (md, v.vid) v;
        Some (Guards.Flag (Check.flag_var v))
      | None -> None in
    let b = match bound_line assigned_at u x with
      | _ when rebound st u.pyname x -> Option.value (flag ()) ~default:Guards.Finished
      | Some l -> (
        match holding u l with
        | Some (a, _) when a = l -> Guards.Line l
        | Some (a, _) -> Option.value (flag ()) ~default:(Guards.Line a)
        | None -> Guards.Line l)
      | None -> Option.value (flag ()) ~default:Guards.Finished in
    (match b with Guards.Line _ | Guards.Finished -> Hashtbl.replace marked md () | Guards.Flag _ | Guards.Never -> ());
    b in
  let read_of ~reader md x : Guards.read =
    let u = Hashtbl.find by_cname md in
    if md = reader then { md; bound = bound md x; err = "NameError"; message = Printf.sprintf "name '%s' is not defined" x }
    else { md; bound = bound md x; err = "AttributeError"; message = attr_message st u x } in
  (* in the code reached: the reads of names of modules found still initialising there *)
  let needs ~reader md x =
    let late at = not (match bound_line assigned_at (Hashtbl.find by_cname md) x with Some l -> l < at | None -> false) in
    (match Hashtbl.find_opt earliest md with
     | None | Some EDone -> false
     | Some (EAt at) -> late at
     | Some ENot -> true)
    || (reader <> md && match Hashtbl.find_opt solo md with Some at -> late at | None -> false) in
  let need reader (e : expr) =
    List.filter_map (fun (md, x) -> if Hashtbl.mem scc md && needs ~reader md x then Some (read_of ~reader md x) else None) (reads_of e) in
  (* the imports inside functions of names of modules of cycles: (module, the def's line) ->
     (the import's line, module imported, name) *)
  let fn_imports = Hashtbl.create 8 in
  List.iter (fun (u : unit_) ->
      let rec go ~def (s : A.stmt) =
        match s.s with
        | A.FunctionDef f -> List.iter (go ~def:(Some s.sloc.line)) f.body
        | A.ClassDef c -> List.iter (go ~def) c.cbody
        | A.ImportFrom (modname, names, level) when def <> None -> (
          let k = (u.cname, Option.get def) in
          match Hashtbl.find_opt st.units (from_module u s modname level) with
          | Some v when Hashtbl.mem scc v.cname ->
            List.iter (fun (a : A.alias) ->
                if a.aname <> "*" && not (own_submodule v a.aname) && resolve v a.aname <> None then
                  Hashtbl.replace fn_imports k ((s.sloc.line, v.cname, a.aname) :: Option.value ~default:[] (Hashtbl.find_opt fn_imports k))) names
          | _ -> ())
        | _ -> List.iter (List.iter (go ~def)) (W.blocks s) in
      List.iter (go ~def:None) u.parsed.body) st.order;
  let is_marker (s : stmt) = match s.s with ExprStmt { e = Call (Func f, _, _); _ } -> is_init f | _ -> false in
  (* the checks of `from m import x` ([imports]: by the import's line) placed in [b] after the
     markers of their line, or, where the line has none (m imported before, its marker left
     out), before the first statement after it *)
  let place_imports imports b =
    if Hashtbl.length imports = 0 then b
    else
      let b = Guards.after_markers ~is_marker b ~take:(fun line ->
          let gs = Hashtbl.find_opt imports line in
          Hashtbl.remove imports line;
          gs) in
      Guards.before_lines (Hashtbl.fold (fun l gs acc -> (l, gs) :: acc) imports []) b in
  (* a function's body with its reads checked, and its imports' `from m import x` after their
     markers *)
  let guard_fn reader (def : A.loc) (b : stmt list) =
    let b = fst (Guards.guard_block ~need:(need reader) b) in
    let imports = Hashtbl.create 4 in
    List.iter (fun (line, md, x) ->
        if needs ~reader md x then begin
          let r = read_of ~reader md x in
          let loc = { Syntax.Ast.line; col = 0; end_line = line; end_col = 0 } in
          let g = Guards.guard { r with err = "ImportError"; message = import_message st (Hashtbl.find by_cname md) x } loc in
          Hashtbl.replace imports line (Option.value ~default:[] (Hashtbl.find_opt imports line) @ [ g ])
        end) (List.rev (Option.value ~default:[] (Hashtbl.find_opt fn_imports (reader, def.line))));
    place_imports imports b in
  List.iter (fun i ->
      match Hashtbl.find node_of i with
      | `F (f : func) -> f.body <- guard_fn f.fmod f.floc_ f.body
      | `C (c : cls) -> List.iter (fun (m : meth) -> m.mbody <- guard_fn c.cmod m.mloc m.mbody) c.methods
      | `V _ -> ()) (List.rev reached);
  (* in the tops: each statement's own reads *)
  List.iter (fun (u : unit_) ->
      match init_of u.cname with
      | None -> ()   (* (a module of a cycle has one: its imports of the others run there) *)
      | Some f ->
        let reads_at line = Option.value ~default:[] (Hashtbl.find_opt top_reads (u.cname, line)) in
        if List.exists (fun (t : A.stmt) -> reads_at t.sloc.line <> []) u.parsed.body then begin
          (* the reads in the statement's HIR: each in a temporary after its check *)
          let found = Hashtbl.create 8 in
          let body = List.concat_map (fun (s : stmt) ->
              match holding u s.sloc.line with
              | None -> [ s ]
              | Some (a, _) ->
                let want = List.filter_map (fun (md, x, w) -> match w with TImport _ -> None | _ -> Some (md, x)) (reads_at a) in
                if want = [] then [ s ]
                else
                  fst (Guards.guard_block ~need:(fun e ->
                      List.filter_map (fun ((md, x) as r) ->
                          if List.mem r want then (Hashtbl.replace found (a, md, x) (); Some (read_of ~reader:u.cname md x)) else None) (reads_of e)) [ s ])) f.body in
          (* the reads only in the source (a class's bases, a def's decorators and defaults),
             before the first statement at their line; each `from m import x` after the
             markers of its line *)
          let sources = ref [] and imports = Hashtbl.create 8 in
          List.iter (fun (t : A.stmt) ->
              List.iter (fun (md, x, w) ->
                  match w with
                  | TSource loc when not (Hashtbl.mem found (t.sloc.line, md, x)) ->
                    Hashtbl.replace found (t.sloc.line, md, x) ();
                    sources := (loc.line, [ Guards.guard (read_of ~reader:u.cname md x) loc ]) :: !sources
                  | TImport line ->
                    let r = read_of ~reader:u.cname md x in
                    let loc = { t.sloc with line; end_line = line } in
                    let g = Guards.guard { r with err = "ImportError"; message = import_message st (Hashtbl.find by_cname md) x } loc in
                    Hashtbl.replace imports line (Option.value ~default:[] (Hashtbl.find_opt imports line) @ [ g ])
                  | _ -> ()) (List.rev (reads_at t.sloc.line))) u.parsed.body;
          f.body <- place_imports imports (Guards.before_lines (List.rev !sources) body)
        end) st.order;
  (* the flags of the variables bound inside compound statements, and the progress marks *)
  Hashtbl.iter (fun md () ->
      match (init_of md, Hashtbl.find_opt by_cname md) with
      | Some f, Some u -> f.body <- Guards.mark_progress md (spans u) f.body
      | _ -> ()) marked;
  let by_module = Hashtbl.create 8 in
  Hashtbl.iter (fun (md, _) v -> Hashtbl.replace by_module md (v :: Option.value ~default:[] (Hashtbl.find_opt by_module md))) flagged;
  (* set where the top assigns them, and where a function assigns them (`global x`) *)
  Hashtbl.iter (fun md vs ->
      let set b = Check.set_flags ~want:(fun v -> List.exists (fun (w : var) -> w.vid = v.vid) vs) b in
      List.iter (fun (f : func) -> f.body <- set f.body) (module_funcs md);
      match Hashtbl.find_opt hir_of md with
      | Some m ->
        List.iter (function IClass c -> List.iter (fun (mt : meth) -> mt.mbody <- set mt.mbody) c.methods | _ -> ()) m.items;
        List.iter (fun ((f : func), _) -> f.body <- set f.body) m.closures;
        List.iter (fun ((f : func), _) -> f.body <- set f.body) m.method_closures
      | None -> ()) by_module

(* Which reads need a check, found by running the tops as CPython does, from the first module's
   top (the import markers, depth first: a module not started runs its top in place, one running
   or finished does nothing), and from each import inside a function of a module of a cycle (the
   cycle entered there, its modules not started). At each top-level statement of a module of a
   cycle, the modules of the cycle are running (at a statement), finished or not started, and:
   - a read the statement makes itself of a name of a module of the cycle (`from m import x`,
     `m.x`, at its top, in a def's decorators and defaults, a class's bases, decorators and
     body; not in annotations, which CPython 3.14 evaluates lazily) is checked unless that
     module is finished, or running past the statement binding the name (a def, a class, a
     constant, an import, or an assignment outside compound statements);
   - while another module of the cycle is not finished, the code the statement runs (the
     functions and methods it calls or makes values of, every method of the classes whose values
     it handles, and so on through their bodies, into every module: a function of another
     module may call back into the cycle, a class's methods with those of its subclasses, and a
     call of a value may run any function or class the program uses as a value) is reached: a
     read in it of a name of a module of a cycle is checked unless that module was finished, or
     past the statement binding it, everywhere code ran while it was still initialising. The
     module's own names count only there (in code its own top runs, they are the checker's:
     Check.check_init_order).
   An import inside that code of a module of a cycle (its top may run there, in an order the
   simulation does not follow) makes the cycle dynamic: every read of its names in its tops and
   in the code they reach is checked. A check costs a test where it runs; code the tops do not
   reach (main() and what it calls, usually) has none.

   `from m import *` of a module still initialising stays a compile-time rejection: CPython binds
   the names bound so far, which the program's names do not follow. *)
let cycle_guards (st : state) (cycles : unit_ list list) (checked : (unit_ * module_) list) =
  let code = code_of st cycles checked in
  let found = run_tops code in
  warn_certain code found;
  place_guards code found
