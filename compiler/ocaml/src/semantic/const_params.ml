(* SPDX-License-Identifier: MIT *)
(* Constants through a call (docs/design/dynamic-speed.md, 2): `rows(data, "<hh", 4)` of a function without hints that
   gives its parameter to struct as the format.

   What struct.unpack() gives has a type where the format is known when compiling. Where a function gives one of its
   parameters to struct as the format, or to getattr(o, name) as the name, each constant that a call passes there
   makes a copy of the function with the constant in the parameter's place, which the call calls: an instance of its
   own for each. A call that passes something else keeps the function as it is written. At most [most] copies of a
   function: the calls past them keep it too.

   Of a function of a module's top, called by its name, and of a method whose name one class alone defines. What a
   method is called on is known only once types are: Check calls the method as written where it is of no type that
   has the copy, and where dynamic code may, the program is loaded again without copies of it ([general]).

   The names of a module's imports are known only once all are loaded, and the copies have to be there before that:
   [find] notes what to copy, and the program is loaded again, where [module_] makes the copies. *)
module A = Syntax.Ast
module W = Syntax.Ast_walk
module O = Syntax.Overloads

let most = 8
let in_all = 64
let rounds = 4   (* (a copy's own calls may pass the constant on) *)
let first = A.first_constant_copy

type copy = { k : int; name : string; values : (string * A.expr) list;
              reads : bool  (** getattr() is the builtin there: getattr(o, "x") is o.x *) }

let plain_name x =
  not (String.starts_with ~prefix:"__" x)
  && (match Syntax.Parse.expr_of_string x 0 (String.length x) 1 0 with { desc = A.Name n; _ } -> n = x | _ -> false | exception _ -> false)

(* Lifetime of these: one program (Front.load_program). The copies, by the file and the place of the function's def;
   the calls of one, by the file and the call's place: the name written and the copy's; the names that a module imports
   for its calls, by the file and the name there; how often [find] found some; the methods that dynamic code calls as
   written *)
let copies : (string * A.loc, copy list) Hashtbl.t = Hashtbl.create 8
let calls : (string * A.loc, string * string) Hashtbl.t = Hashtbl.create 16
let imports : (string * string, string) Hashtbl.t = Hashtbl.create 8
let general : (string, unit) Hashtbl.t = Hashtbl.create 4
let round = ref 0
let made = ref 0

let off = ref false   (* the hints found are written into the source, which has one def (snakehead annotate). Lifetime: the process *)
let forgotten = ref false   (* some copies were left out again since the last load *)

let reset () = Hashtbl.reset copies; Hashtbl.reset calls; Hashtbl.reset imports; round := 0; made := 0; Hashtbl.reset general; forgotten := false

let written n = match O.variant_of n with Some (k, name) when k >= first -> Some name | _ -> None
let is_copy n = written n <> None

(* The method [n] is called as written by dynamic code: no copies of it in the next load *)
let keep_general n =
  let of_n c = written c = Some n in
  Hashtbl.replace general n ();
  Hashtbl.filter_map_inplace (fun _ cs -> if List.exists (fun c -> of_n c.name) cs then None else Some cs) copies;
  Hashtbl.filter_map_inplace (fun _ (m, c) -> if of_n c then None else Some (m, c)) calls;
  forgotten := true

(* A module's tree with its copies, each beside its function, and the calls and the imports of them *)
let module_ ~file (m : A.module_) : A.module_ =
  if Hashtbl.length copies = 0 then m
  else begin
    let copy (s : A.stmt) (f : A.funcdef) (c : copy) =
      let body = List.map (Syntax.Ctxmgr.map_stmt (fun (e : A.expr) -> match e.desc with
          | A.Name n when List.mem_assoc n c.values -> { (List.assoc n c.values) with loc = e.loc }
          | A.Call ({ desc = A.Name "getattr"; _ }, [ o; { desc = A.Constant (A.Str x); _ } ], []) when c.reads && plain_name x ->
            { e with desc = A.Attribute (o, x) }
          | _ -> e)) f.body in
      (* (the constant is its default too: no other is looked for) *)
      let a = f.fargs in
      let pos = a.posonlyargs @ a.args in
      let from = List.length pos - List.length a.defaults in
      let own (x : A.arg) (d : A.expr) = match List.assoc_opt x.name c.values with Some v -> { v with loc = d.loc } | None -> d in
      let fargs = { a with defaults = List.mapi (fun i d -> own (List.nth pos (from + i)) d) a.defaults;
                           kw_defaults = List.map2 (fun x d -> Option.map (own x) d) a.kwonlyargs a.kw_defaults } in
      Hashtbl.replace Syntax.Diag.shown_names c.name f.fname;
      let at = A.copied c.k s.sloc in
      Syntax.Ctxmgr.name_source ~file c.name at.line f.fname;
      List.hd (Syntax.Decorate.copy_body c.k [ { s with s = A.FunctionDef { f with fname = c.name; fargs; body } } ]) in
    let beside (s : A.stmt) = match s.s with
      | A.FunctionDef f -> s :: List.map (copy s f) (Option.value (Hashtbl.find_opt copies (file, s.sloc)) ~default:[])
      | _ -> [ s ] in
    let call (e : A.expr) = match e.desc with
      | A.Call (g, args, kws) -> (
        match Hashtbl.find_opt calls (file, e.loc), g.desc with
        | Some (n, c), A.Name m when n = m -> { e with desc = A.Call ({ g with desc = A.Name c }, args, kws) }
        | Some (n, c), A.Attribute (b, m) when n = m -> { e with desc = A.Call ({ g with desc = A.Attribute (b, c) }, args, kws) }
        | _ -> e)
      | _ -> e in
    let top (s : A.stmt) = match s.s with
      | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = List.concat_map beside c.cbody } } ]
      | A.ImportFrom (m, names, level) ->
        let more = List.concat_map (fun (a : A.alias) ->
            List.map (fun c -> { a with aname = c; asname = None }) (Hashtbl.find_all imports (file, Option.value a.asname ~default:a.aname))) names in
        [ { s with s = A.ImportFrom (m, names @ more, level) } ]
      | _ -> beside s in
    { A.body = List.map (Syntax.Ctxmgr.map_stmt call) (List.concat_map top m.body) }
  end

(* The formats of the fields that hold a struct.Struct (`self.s = struct.Struct("<hhi")`), by the field's name, where one
   statement of the whole program stores an attribute of that name, whatever its object. Lifetime: one load *)
let struct_fields : (string, string) Hashtbl.t = Hashtbl.create 4

(* -- what to copy -- *)

type unit_in = {
  name : string;  (** the module's Python name *)
  file : string;  (** its file, as errors name it *)
  ast : A.module_;
  takes_part : bool;  (** its names without hints have types that are looked for *)
  defs : (string, A.stmt) Hashtbl.t;
  imported : string -> (string * string) option;  (** the module and the name there of a name that an import binds, or of "m.x" *)
  by_from : string -> bool;  (** an import from a module at its top names it *)
}

type fn = { u : unit_in; cls : string option; f : A.funcdef; sloc : A.loc; needs : string list }

let rec inside (e : A.expr) = e :: List.concat_map inside (W.children e)
let rec exprs (s : A.stmt) =
  W.own_exprs s @ List.concat_map (List.concat_map exprs) (W.blocks s)
  @ (match s.s with A.FunctionDef f -> List.concat_map exprs f.body | A.Delete ts -> ts | _ -> [])

let rec exprs_all (s : A.stmt) = match s.s with
  | A.ClassDef c -> c.cdecorators @ c.bases @ List.concat_map exprs_all c.cbody
  | A.FunctionDef f -> f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults @ List.concat_map exprs_all f.body
  | _ -> W.own_exprs s @ (match s.s with A.Delete ts -> ts | _ -> []) @ List.concat_map (List.concat_map exprs_all) (W.blocks s)

let formats = [ "unpack"; "unpack_from"; "iter_unpack"; "pack"; "pack_into"; "Struct" ]
let builtin_getattr u = u.imported "getattr" = None && not (Hashtbl.mem u.defs "getattr") && not (Hashtbl.mem (W.assigned_names u.ast.body) "getattr")

(* The parameters of [f] that its body needs to be constants, and gives no other value *)
let needed u ~is_method (f : A.funcdef) =
  let a = match f.fargs with   (* (a method's self is given by no argument) *)
    | { posonlyargs = _ :: rest; _ } as a when is_method -> { a with posonlyargs = rest }
    | { posonlyargs = []; args = _ :: rest; _ } as a when is_method -> { a with args = rest }
    | a -> a in
  let params = List.filter_map (fun (x : A.arg) -> match x.annotation with
      | None | Some { desc = A.Name "Any"; _ } -> Some x.name   (* (an Any that Dynamic wrote, or the source) *)
      | _ -> None) (a.posonlyargs @ a.args @ a.kwonlyargs) in
  let bound = W.assigned_names f.body in
  let inner = O.inner_names f.body in
  let rec nested (s : A.stmt) = (match s.s with A.FunctionDef g -> List.map (fun (x : A.arg) -> x.name) (g.fargs.posonlyargs @ g.fargs.args @ g.fargs.kwonlyargs @ Option.to_list g.fargs.vararg @ Option.to_list g.fargs.kwarg) @ List.concat_map nested g.body | _ -> [])
                                @ List.concat_map (List.concat_map nested) (W.blocks s) in
  let hidden = inner @ List.concat_map nested f.body in
  let rec deletes (s : A.stmt) = (match s.s with A.Delete ts -> List.exists (fun (t : A.expr) -> match t.desc with A.Name n -> List.mem n params | _ -> false) ts | _ -> false)
                                 || List.exists (List.exists deletes) (W.blocks s) in
  let params = if List.exists deletes f.body then [] else List.filter (fun p -> not (Hashtbl.mem bound p || List.mem p hidden)) params in
  if params = [] then []
  else begin
    let found = ref [] in
    let read (e : A.expr) = List.iter (fun (x : A.expr) -> match x.desc with
        | A.Name n when List.mem n params && not (List.mem n !found) -> found := n :: !found
        | _ -> ()) (inside e) in
    List.iter (fun (e : A.expr) -> match e.desc with
        | A.Call ({ desc = A.Name "getattr"; _ }, [ _; { desc = A.Name _; _ } as x ], []) when builtin_getattr u -> read x
        | A.Call (g, x :: _, _) -> (
          match Option.bind (W.dotted_name g) u.imported with
          | Some ("struct", n) when List.mem n formats -> read x
          | _ -> ())
        | _ -> ()) (List.concat_map inside (List.concat_map exprs f.body));
    !found
  end

(* A str or a bytes known when compiling: a literal, a sum of them, or a module variable assigned once *)
let rec constant units u depth (e : A.expr) : A.expr option =
  match e.desc with
  | A.Constant (A.Str _ | A.Bytes _) -> Some e
  | A.BinOp (a, A.Add, b) -> (
    match constant units u depth a, constant units u depth b with
    | Some { desc = A.Constant (A.Str a); _ }, Some { desc = A.Constant (A.Str b); _ } -> Some { e with desc = A.Constant (A.Str (a ^ b)) }
    | _ -> None)
  | A.Name _ | A.Attribute _ when depth < 4 -> (
    let once v n =
      if List.mem n (W.rebound_globals v.ast.body) then None
      else match List.filter (fun s -> Hashtbl.mem (W.assigned_names [ s ]) n) v.ast.body with
        | [ { A.s = A.Assign ([ { desc = A.Name _; _ } ], x) | A.AnnAssign ({ desc = A.Name _; _ }, _, Some x, _); _ } ] ->
          Option.map (fun (c : A.expr) -> { c with loc = e.loc }) (constant units v (depth + 1) x)
        | _ -> None in
    match Option.bind (W.dotted_name e) u.imported, e.desc with
    | Some (m, n), _ -> Option.bind (List.find_opt (fun v -> v.name = m) units) (fun v -> once v n)
    | None, A.Name n -> once u n
    | None, _ -> None)
  | _ -> None

let find_struct_fields (units : unit_in list) =
  Hashtbl.reset struct_fields;
  let stores = Hashtbl.create 64 and by_name = ref false in
  let store ?value x = Hashtbl.add stores x value in
  let rec stmt u ~in_class (s : A.stmt) =
    let target ?value (t : A.expr) = List.iter (fun (e : A.expr) -> match e.desc with
        | A.Attribute (_, x) -> store ?value:(if e == t then value else None) x
        | A.Name x when in_class -> store x
        | _ -> ()) (inside t) in
    (match s.s with
     | A.Assign ([ t ], v) | A.AnnAssign (t, _, Some v, _) -> target ~value:(u, v) t
     | A.Assign (ts, _) | A.Delete ts -> List.iter target ts
     | A.AnnAssign (t, _, None, _) | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> target t
     | A.With (items, _) -> List.iter (fun (i : A.withitem) -> Option.iter target i.optional_vars) items
     | A.FunctionDef f -> if in_class then store f.fname; List.iter (stmt u ~in_class:false) f.body
     | A.ClassDef c -> if in_class then store c.cname; List.iter (stmt u ~in_class:true) c.cbody
     | _ -> ());
    List.iter (List.iter (stmt u ~in_class)) (W.blocks s) in
  List.iter (fun u ->
      List.iter (fun (e : A.expr) -> match e.desc with
          | A.Name ("setattr" | "delattr" | "vars" | "exec" | "eval" | "globals") | A.Attribute (_, ("__dict__" | "__setattr__" | "__delattr__" | "update_from")) -> by_name := true
          | _ -> ()) (List.concat_map inside (List.concat_map exprs_all u.ast.body));
      List.iter (stmt u ~in_class:false) u.ast.body) units;
  if not !by_name then
    Hashtbl.iter (fun x value -> match value with
        | Some (u, { A.desc = A.Call (g, [ f ], []); _ }) when List.length (Hashtbl.find_all stores x) = 1
                                                              && Option.bind (W.dotted_name g) u.imported = Some ("struct", "Struct") ->
          (match constant units u 0 f with
           | Some { desc = A.Constant (A.Str s | A.Bytes s); _ } -> Hashtbl.replace struct_fields x s
           | _ -> ())
        | _ -> ()) stores

let is_static (f : A.funcdef) = List.exists (fun (d : A.expr) -> d.desc = A.Name "staticmethod") f.decorators

(* What the call passes for each parameter that [fn] needs, where it is a constant *)
let given units u fn (args : A.expr list) (kws : A.keyword list) =
  let a = fn.f.fargs in
  let pos = a.posonlyargs @ a.args in
  let skip = if fn.cls <> None && not (is_static fn.f) then 1 else 0 in
  if List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) args || List.exists (fun (k : A.keyword) -> k.arg = None) kws then []
  else
    List.filter_map (fun p ->
        let index = List.find_index (fun (x : A.arg) -> x.name = p) pos in
        let default = match index with
          | Some i ->
            let from = List.length pos - List.length a.defaults in
            if i >= from then List.nth_opt a.defaults (i - from) else None
          | None -> Option.bind (List.find_index (fun (x : A.arg) -> x.name = p) a.kwonlyargs) (fun i -> List.nth a.kw_defaults i) in
        let value = match Option.bind index (fun i -> if i < skip then None else List.nth_opt args (i - skip)) with
          | Some x -> Option.map (fun x -> (u, x)) (Some x)
          | None -> (
            match List.find_opt (fun (k : A.keyword) -> k.arg = Some p) kws with
            | Some k -> Some (u, k.value)
            | None -> Option.map (fun d -> (fn.u, d)) default) in
        Option.bind value (fun (v, x) -> Option.map (fun c -> (p, c)) (constant units v 0 x))) (List.sort compare fn.needs)

let same a b = List.length a = List.length b && List.for_all2 (fun (p, (x : A.expr)) (q, (y : A.expr)) -> p = q && x.desc = y.desc) a b

(* What a call's name may be a local of: the names bound in the function around it *)
let locals_of (f : A.funcdef) =
  let bound = Hashtbl.copy (W.assigned_names f.body) in
  let rec params (f : A.funcdef) =
    let a = f.fargs in
    List.iter (fun (x : A.arg) -> Hashtbl.replace bound x.name ()) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg);
    List.iter inner f.body
  and inner (s : A.stmt) =
    (match s.s with A.FunctionDef g -> Hashtbl.iter (fun n () -> Hashtbl.replace bound n ()) (W.assigned_names g.body); params g | _ -> ());
    List.iter (List.iter inner) (W.blocks s) in
  params f;
  List.iter (fun n -> Hashtbl.replace bound n ()) (O.inner_names f.body);
  List.iter (fun (n, _) -> Hashtbl.remove bound n) (W.global_decls f.body);
  Hashtbl.mem bound

(* Notes the copies to make and the calls of them. Whether there are more than before: the program is to be loaded again. *)
let find (units : unit_in list) : bool =
  let ours = List.filter (fun u -> u.takes_part) units in
  let fns = ref [] and methods : (string, int) Hashtbl.t = Hashtbl.create 64 in
  let candidate u cls (s : A.stmt) (f : A.funcdef) =
    let plain = List.for_all (fun (d : A.expr) -> match d.desc with A.Name ("staticmethod" | "classmethod") -> true | _ -> false) f.decorators in
    if plain && not (f.is_async || String.starts_with ~prefix:"__" f.fname || String.starts_with ~prefix:"$" f.fname) then
      match needed u ~is_method:(cls <> None && not (is_static f)) f with
      | [] -> ()
      | needs -> fns := { u; cls; f; sloc = s.sloc; needs } :: !fns in
  if !round < rounds then
    List.iter (fun u ->
        List.iter (fun (s : A.stmt) -> match s.s with
            | A.FunctionDef f when (match Hashtbl.find_opt u.defs f.fname with Some d -> d.sloc = s.sloc | None -> false) -> if u.takes_part then candidate u None s f
            | A.ClassDef c ->
              List.iter (fun (m : A.stmt) -> match m.s with
                  | A.FunctionDef f ->
                    Hashtbl.replace methods f.fname (1 + Option.value (Hashtbl.find_opt methods f.fname) ~default:0);
                    if u.takes_part then candidate u (Some c.cname) m f
                  | _ -> ()) c.cbody
            | _ -> ()) u.ast.body) units;
  let fns = List.filter (fun fn -> fn.cls = None || (Hashtbl.find_opt methods fn.f.fname = Some 1 && not (Hashtbl.mem general fn.f.fname))) !fns in
  let more = ref false in
  if fns <> [] then begin
    let copy_for fn values =
      let key = (fn.u.file, fn.sloc) in
      let have = Option.value (Hashtbl.find_opt copies key) ~default:[] in
      match List.find_opt (fun c -> same c.values values) have with
      | Some c -> Some c.name
      | None when List.length have >= most || !made >= in_all -> None
      | None ->
        let k = first + (A.constant_copies_apart * List.length have) in
        let c = { k; name = O.variant k fn.f.fname; values; reads = builtin_getattr fn.u } in
        incr made;
        Hashtbl.replace copies key (have @ [ c ]);
        Some c.name in
    let call u local (e : A.expr) = match e.desc with
      | A.Call (g, args, kws) ->
        let note n fn = match given units u fn args kws with
          | [] -> ()
          | values -> (
            match copy_for fn values with
            | Some c ->
              if Hashtbl.find_opt calls (u.file, e.loc) <> Some (n, c) then begin
                more := true;
                Hashtbl.replace calls (u.file, e.loc) (n, c);
                if u.by_from n && not (List.mem c (Hashtbl.find_all imports (u.file, n))) then Hashtbl.add imports (u.file, n) c
              end
            | None -> ()) in
        let top m n = List.find_opt (fun fn -> fn.cls = None && fn.u.name = m && fn.f.fname = n) fns in
        (match g.desc with
         | A.Name n when not (local n) -> (
           match u.imported n with
           | Some (m, x) when u.by_from n -> Option.iter (note n) (top m x)
           | Some (m, x) when String.contains n '.' -> Option.iter (note x) (top m x)   (* (m.x, one name by now) *)
           | Some _ -> ()
           | None -> Option.iter (note n) (top u.name n))
         | A.Attribute (b, n) -> (
           match (match W.dotted_name b with
               | Some d when not (local (List.hd (String.split_on_char '.' d))) -> u.imported (d ^ "." ^ n)
               | _ -> None) with
           | Some (m, x) -> Option.iter (note n) (top m x)
           (* (C.m(o, ...) gives self as an argument) *)
           | None when (match W.dotted_name b with
               | Some d ->
                 let is_class v x = match Hashtbl.find_opt v.defs x with Some { A.s = A.ClassDef _; _ } -> true | _ -> false in
                 is_class u d || (match u.imported d with Some (m, x) -> List.exists (fun v -> v.name = m && is_class v x) units | None -> false)
               | None -> false)
                       && List.exists (fun fn -> fn.cls <> None && fn.f.fname = n && fn.f.decorators = []) fns -> ()
           | None -> Option.iter (note n) (List.find_opt (fun fn -> fn.cls <> None && fn.f.fname = n) fns))
         | _ -> ())
      | _ -> () in
    let each u local es = List.iter (fun e -> List.iter (call u local) (inside e)) es in
    let rec stmt u (s : A.stmt) = match s.s with
      | A.FunctionDef f -> each u (locals_of f) (f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults @ List.concat_map exprs f.body)
      | A.ClassDef c -> List.iter (stmt u) c.cbody
      | _ -> each u (fun n -> List.mem n (O.inner_names [ s ])) (exprs s) in
    List.iter (fun u -> List.iter (stmt u) u.ast.body) ours
  end;
  if !more then incr round;
  !more
