(* SPDX-License-Identifier: MIT *)
(* functools.total_ordering, on a class of a module's top: the orders the class lacks are methods written
   from one it has, as Lib/functools.py makes them (the first it has of __lt__, __le__, __gt__, __ge__).

   [take] reads the decorator off a module's classes before their names are resolved; [expand] adds the
   methods to a class's body once its base is known, since an order the base has is not made again. *)

open Hir
module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast
module SW = Syntax.Ast_walk
module Lower = H1.Lower

let error = Syntax.Diag.error

(* The classes that have it, by module and name, and the decorator's place *)
let marked : (string * string, A.loc) Hashtbl.t = Hashtbl.create 8

let take ~md (m : S.module_) : S.module_ =
  Hashtbl.filter_map_inplace (fun (md', _) loc -> if md' = md then None else Some loc) marked;   (* (a program compiled before) *)
  let names = Hashtbl.create 2 in
  let import (s : S.stmt) = match s.s with
    | S.ImportFrom (Some "functools", als, 0) ->
      List.iter (fun (a : S.alias) -> if a.aname = "total_ordering" then Hashtbl.replace names (Option.value a.asname ~default:a.aname) ()) als
    | S.Import als ->
      List.iter (fun (a : S.alias) -> if a.aname = "functools" then Hashtbl.replace names (Option.value a.asname ~default:"functools" ^ ".total_ordering") ()) als
    | _ -> () in
  List.iter import m.body;
  Hashtbl.filter_map_inplace (fun n () -> if SW.binding_sites m.body n > 0 then None else Some ()) names;
  if Hashtbl.length names = 0 then m
  else begin
    let ours (e : S.expr) = match e.desc with
      | S.Name n -> Hashtbl.mem names n
      | S.Attribute ({ desc = S.Name m; _ }, n) -> Hashtbl.mem names (m ^ "." ^ n)
      | _ -> false in
    let class_ (s : S.stmt) = match s.s with
      | S.ClassDef c when List.exists ours c.cdecorators ->
        Hashtbl.replace marked (md, c.cname) (List.find ours c.cdecorators).loc;
        { s with s = S.ClassDef { c with cdecorators = List.filter (fun d -> not (ours d)) c.cdecorators } }
      | S.ImportFrom (Some "functools", als, 0) ->
        (match List.filter (fun (a : S.alias) -> a.aname <> "total_ordering" || not (Hashtbl.mem names (Option.value a.asname ~default:a.aname))) als with
         | [] -> { s with s = S.Pass }
         | kept -> { s with s = S.ImportFrom (Some "functools", kept, 0) })
      | _ -> s in
    let body = List.map class_ m.body in
    let left (e : S.expr) =
      if ours e then error e.loc "functools.total_ordering is supported only as a decorator of a class at the module's top";
      e in
    { S.body = List.map (Syntax.Ctxmgr.map_stmt left) body }
  end

(* In dynamic code the methods are written out where the decorator is, from the first order that the class's own body has *)
let written_out (m : S.module_) : S.module_ =
  let names = ref [] in
  let drop (als : S.alias list) = List.filter (fun (a : S.alias) ->
      if a.aname = "total_ordering" then (names := Option.value a.asname ~default:a.aname :: !names; false) else true) als in
  let rec import (s : S.stmt) = match s.s with
    | S.ImportFrom (Some "functools", als, 0) when List.exists (fun (a : S.alias) -> a.aname = "total_ordering") als ->
      { s with s = (match drop als with [] -> S.Pass | kept -> S.ImportFrom (Some "functools", kept, 0)) }
    | S.FunctionDef _ | S.ClassDef _ -> s
    | _ -> SW.map_blocks (List.map import) s in
  let body = List.map import m.body in
  let ours (e : S.expr) = match e.desc with
    | S.Name n -> List.mem n !names
    | S.Attribute ({ desc = S.Name _; _ }, "total_ordering") -> true
    | _ -> false in
  let made = function   (* each: the order, whether it is the root's answer negated, and the ==  beside it *)
    | "__lt__" -> [ ("__gt__", "not r and self != other"); ("__le__", "r or self == other"); ("__ge__", "not r") ]
    | "__le__" -> [ ("__ge__", "not r or self == other"); ("__lt__", "r and self != other"); ("__gt__", "not r") ]
    | "__gt__" -> [ ("__lt__", "not (r or self == other)"); ("__ge__", "r or self == other"); ("__le__", "not r") ]
    | _ -> [ ("__le__", "not r or self == other"); ("__gt__", "r and self != other"); ("__lt__", "not r") ] in
  let classes = Hashtbl.create 8 in
  let rec note (s : S.stmt) = match s.s with
    | S.ClassDef c -> Hashtbl.replace classes c.cname c; List.iter note c.cbody
    | _ -> List.iter (List.iter note) (SW.blocks s) in
  List.iter note body;
  let ordered (d : S.expr) = match d.desc with
    | S.Call (_, _, kws) -> List.exists (fun (k : S.keyword) -> k.arg = Some "order" && k.value.desc <> S.Constant (S.Bool false)) kws
    | _ -> false in
  let class_ (c : S.classdef) at =
    (* (those of the classes above it too, as CPython: a class of another module has what this one cannot see) *)
    let rec has ?(seen = []) (c : S.classdef) n =
      List.exists (fun (s : S.stmt) -> SW.def_name s = Some n) c.cbody
      || List.exists ordered c.cdecorators
      || (seen <> [] && List.exists ours c.cdecorators)
      || List.exists (fun (b : S.expr) -> match b.desc with
          | S.Name ("object" | "ABC" | "Protocol") | S.Attribute (_, ("ABC" | "Protocol")) -> false
          | S.Subscript ({ desc = S.Name ("Generic" | "Protocol") | S.Attribute (_, ("Generic" | "Protocol")); _ }, _) -> false
          | S.Name k when Hashtbl.mem classes k && not (List.mem k (c.cname :: seen)) -> has ~seen:(c.cname :: seen) (Hashtbl.find classes k) n
          | _ -> error at "functools.total_ordering of a class below one that is not of this module is not supported yet: the orders it has are not known here") c.bases in
    let has n = has c n in
    match List.find_opt has [ "__lt__"; "__le__"; "__gt__"; "__ge__" ] with
    | None -> error at "total_ordering: the class has none of __lt__, __le__, __gt__ and __ge__ (CPython raises ValueError)"
    | Some root ->
      let expr text = Syntax.Parse.expr_of_string text 0 (String.length text) at.S.line (- at.S.col) in
      let st s = { S.s; sloc = at } in
      let arg name = { S.name; annotation = None; aloc = at } in
      let methods = List.filter_map (fun (n, text) ->
          if has n then None
          else
            let e desc = S.mk desc at in
            let asked = e (S.Call (e (S.Call (e (S.Name (Context.Hidden.builtin "getattr")), [ e (S.Name "self"); e (S.Constant (S.Str root)) ], [])), [ e (S.Name "other") ], [])) in
            let fargs = { S.posonlyargs = []; args = [ arg "self"; arg "other" ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
            let body = [ st (S.Assign ([ S.mk (S.Name "r") at ], asked));
                         st (S.If (expr "r is NotImplemented", [ st (S.Return (Some (S.mk (S.Name "NotImplemented") at))) ], []));
                         st (S.Return (Some (expr text))) ] in
            Some (st (S.FunctionDef { S.fname = n; fargs; body; decorators = []; returns = None; type_params = []; is_async = false }))) (made root) in
      { c with cdecorators = List.filter (fun d -> not (ours d)) c.cdecorators; cbody = c.cbody @ methods } in
  let rec stmt (s : S.stmt) = match s.s with
    | S.ClassDef c when List.exists ours c.cdecorators -> { s with s = S.ClassDef (class_ c s.sloc) }
    | _ -> SW.map_blocks (List.map stmt) s in
  { S.body = List.map stmt body }

(* -- the methods ---------------------------------------------------------------------- *)

let orders = [ "__lt__"; "__le__"; "__gt__"; "__ge__" ]   (* (as CPython prefers them) *)

(* The class statements of the classes being declared: their methods are not declared yet *)
let written : (string * string, A.classdef) Hashtbl.t = Hashtbl.create 32
let key (c : cls) = (c.cmod, c.cname)

let own (c : A.classdef) =
  List.filter_map (fun (s : A.stmt) -> match s.s with A.FunctionDef f when List.mem f.fname orders -> Some (f.fname, f) | _ -> None) c.cbody

let rec has (c : cls) name =
  Hashtbl.mem marked (key c)
  || (match Hashtbl.find_opt written (key c) with
      | Some d -> List.mem_assoc name (own d)
      | None -> List.exists (fun (m : meth) -> m.mname = name) c.methods)
  || c.dorder
  || (match c.base with Some b -> has (generic_of b) name | None -> false)

let rec has_eq (c : cls) =
  (c.dataclass && c.deq)
  || (match Hashtbl.find_opt written (key c) with
      | Some d -> List.exists (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> f.fname = "__eq__" | _ -> false) d.cbody
      | None -> List.exists (fun (m : meth) -> m.mname = "__eq__") c.methods)
  || (match c.base with Some b -> has_eq (generic_of b) | None -> false)

(* The parameter the other operand is, as the class or one above it writes it *)
let rec operand (c : cls) name : A.arguments option =
  match Hashtbl.find_opt written (key c) with
  | Some d when List.mem_assoc name (own d) -> Some (List.assoc name (own d)).fargs
  | _ ->
    match List.find_opt (fun (m : meth) -> m.mname = name) c.methods with
    | Some m -> Some m.mast.fargs
    | None -> Option.bind c.base (fun b -> operand (generic_of b) name)

(* What [name] answers by [root], from their texts in Lib/functools.py *)
let answer loc root name (me : string) (other : string) : A.expr =
  let mk d = A.mk d loc in
  let read n = mk (A.Name (n, A.Made)) in
  let asked = mk (A.Call (mk (A.Attribute (read me, root)), [ read other ], [])) in
  let not_ x = mk (A.UnaryOp (A.Not, x)) in
  let equal op = mk (A.Compare (read me, [ op ], [ read other ])) in
  let both a b = mk (A.BoolOp (A.And, [ a; b ])) and either a b = mk (A.BoolOp (A.Or, [ a; b ])) in
  match root, name with
  | "__lt__", "__gt__" | "__gt__", "__lt__" -> both (not_ asked) (equal A.NotEq)
  | "__lt__", "__le__" | "__gt__", "__ge__" -> either asked (equal A.Eq)
  | "__le__", "__ge__" | "__ge__", "__le__" -> either (not_ asked) (equal A.Eq)
  | "__le__", "__lt__" | "__ge__", "__gt__" -> both asked (equal A.NotEq)
  | _ -> not_ asked

(* Whether [m] is one of the methods made here (the call of the order it is made from is the compiler's) *)
let makes (m : meth) = Hashtbl.find_opt marked (key m.mcls) = Some m.mloc

(* The order the class has, which those made here ask *)
let roots : (string * string, string) Hashtbl.t = Hashtbl.create 8
let () = Dunders.order_root := fun m ->
    if makes m then Option.bind (Hashtbl.find_opt roots (key m.mcls)) (find_method m.mcls) else None

(* The classes of a module, before their members are declared *)
let note classes = List.iter (fun ((cls : cls), (c : A.classdef), (_ : A.stmt)) -> Hashtbl.replace written (key cls) c) classes

let expand ~md (ordered : A.stmt list) classes =
  List.iter (fun (s : A.stmt) -> match s.s with
      | A.ClassDef c -> (match Hashtbl.find_opt marked (md, c.cname) with
          | Some loc when not (List.exists (fun ((k : cls), _, _) -> k.cname = c.cname && k.ckind = CKPlain) classes) ->
            error loc "functools.total_ordering of an Enum, a NamedTuple, a TypedDict or a Protocol is not supported"
          | _ -> ())
      | _ -> ()) ordered;
  List.map (fun ((cls : cls), (c : A.classdef), s) ->
      match Hashtbl.find_opt marked (key cls) with
      | None -> (cls, c, s)
      | Some loc ->
        if cls.dorder then error loc "functools.total_ordering of a @dataclass(order=True), which has all four orders: leave one of them out";
        let have n = List.mem_assoc n (own c) || (match cls.base with Some b -> has (generic_of b) n | None -> false) in
        match List.find_opt have orders with
        | None -> error loc "%s must define at least one ordering operation: < > <= >= (CPython raises ValueError)" cls.cname
        | Some root ->
          Hashtbl.replace roots (key cls) root;
          if not (has_eq cls) then
            error loc "functools.total_ordering of %s, which has no __eq__, is not supported yet: the orders it adds compare with ==, so write one" cls.cname;
          match operand cls root with
          | Some ({ posonlyargs; args; _ } as fargs) when List.length (posonlyargs @ args) = 2 ->
            let names = List.map (fun (a : A.arg) -> a.name) (posonlyargs @ args) in
            let made = List.filter_map (fun n ->
                if have n then None
                else
                  let body = [ { A.s = A.Return (Some (answer loc root n (List.nth names 0) (List.nth names 1))); sloc = loc } ] in
                  Some { A.s = A.FunctionDef { fname = n; fargs; body; decorators = []; returns = Some (S.mk (S.Name "bool") loc); type_params = []; is_async = false };
                         sloc = loc }) orders in
            (cls, { c with cbody = c.cbody @ made }, s)
          | _ -> error loc "functools.total_ordering by %s's %s is not supported yet: it needs the parameters (self, other)" cls.cname root) classes
