(* SPDX-License-Identifier: MIT *)
(* The flow of types (Flow): the program's functions and classes, and what its names and hints mean. *)

open Flow_base
open Flow_places
module A = Syntax.Ast
module W = Syntax.Ast_walk

(* -- the program's functions and classes --------------------------------------------------- *)

let rec site ?(here = true) ?ictx (u : unit_in) (l : A.loc) n =
  let s = s () in
  let x = match ictx with Some x -> x | None -> if here && s.cur >= 0 then s.fns.(s.cur).ictx else 0 in
  match Hashtbl.find_opt s.sites (u.cname, l, n, x) with
  | Some g -> g
  | None ->
    let o = if x <> 0 then Some (site ~here:false u l n) else None in
    let g = s.nsites in
    s.nsites <- g + 1; Hashtbl.replace s.sites (u.cname, l, n, x) g;
    Option.iter (fun o ->
        Hashtbl.replace s.site_orig g o; Hashtbl.add s.site_insts o g;
        (* (what whichever of them holds as anything, the new one does) *)
        touch (Sites o)) o;
    g

let () = site_ := (fun u l x -> site ~ictx:x u l 12)

(* The classes and functions whose objects are kept apart, by their places: found by a first solving without *)
let split_classes : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 16
let split_fns : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 16
(* ... and of these the functions that are given such an object and give one back: one that a method of an object calls is the object's, as
   its methods are. The places that call each copy so *)
let split_passes : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 16
let passed : (int * int, int) Hashtbl.t = Hashtbl.create 16
let max_contexts = 1024
 let max_of_class = 48

(* The context of what the call at [at] makes, in the function looked at: the call's place and that of the
   context around it. 0 where there are too many. *)
let context c (at : int) =
  let s = s () in
  let around = if s.cur < 0 then -1 else match Hashtbl.find_opt s.ctx_site s.fns.(s.cur).ictx with Some p -> p | None -> -1 in
  let x = match Hashtbl.find_opt s.ctxs (at, around) with
    | Some x -> x
    | None ->
      if Hashtbl.length s.ctxs >= max_contexts then 0
      else (let x = Hashtbl.length s.ctxs + 1 in Hashtbl.replace s.ctxs (at, around) x; Hashtbl.replace s.ctx_site x at; x) in
  if x = 0 || c < 0 then x
  else if List.mem x (Hashtbl.find_all s.cls_ctxs c) then x
  else begin
    let n = Option.value (Hashtbl.find_opt s.per_cls c) ~default:0 in
    if n >= max_of_class then 0
    else begin
      Hashtbl.replace s.per_cls c (n + 1); Hashtbl.add s.cls_ctxs c x;
      touch (Ctxs c);
      x
    end
  end

(* The names a body binds as a scope: assigned, defined, imported, caught, less those it says are of another *)
let binds ?(imports = true) (body : A.stmt list) =
  let names = W.assigned_names body in
  Hashtbl.iter (fun n () -> Hashtbl.replace names n ()) (W.handler_names body);
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.ClassDef c -> Hashtbl.replace names c.cname ()
     | (A.Import als | A.ImportFrom (_, als, _)) when imports ->
       List.iter (fun (a : A.alias) -> Hashtbl.replace names (match a.asname with Some n -> n | None -> List.hd (String.split_on_char '.' a.aname)) ()) als
     | A.Delete ts -> List.iter (fun (t : A.expr) -> match t.desc with A.Name n -> Hashtbl.replace names n () | _ -> ()) ts
     | _ -> ());
    List.iter (fun (e : A.expr) -> List.iter (fun n -> Hashtbl.replace names n ()) (W.walrus_in e)) (W.own_exprs s);
    List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt body;
  names

let rec yields (body : A.stmt list) =
  List.exists (fun (s : A.stmt) ->
      List.exists (W.exists_expr (fun (e : A.expr) -> match e.desc with A.Yield _ | A.YieldFrom _ | A.Await _ -> true | _ -> false))
        (List.filter (fun (e : A.expr) -> match e.desc with A.Lambda _ -> false | _ -> true) (W.own_exprs s))
      || List.exists yields (W.blocks s)) body

(* Whether what becomes of the value is not followed *)
let lost a v = match a with Unknown -> true | Of_param -> in_param v = Top | Prims _ | As_given -> false
let annotation_of : (?ext:bool -> unit_in -> A.expr option -> ann) ref = ref (fun ?ext:_ _ _ -> As_given)
let transparent (d : A.expr) = match d.desc with A.Name ("abstractmethod" | "final" | "override") | A.Attribute (_, ("abstractmethod" | "final" | "override")) -> true | _ -> false
let is_cpp (d : A.expr) = match d.desc with A.Call ({ desc = A.Name "cpp" | A.Attribute (_, "cpp"); _ }, _, _) | A.Name "cpp" -> true | _ -> false

(* What a generator gives, one after the other *)
let given_by (f : fn) = site ~ictx:f.ictx f.u f.loc 9

let rec new_fn (u : unit_in) loc body name ~parent ~cls ~kind =
  let s = s () in
  (* (a function of a copy's body is of the copy) *)
  let ictx = match parent with Some p -> (fn_of p).ictx | None -> 0 in
  match Hashtbl.find_opt s.fn_at (u.cname, loc, ictx) with
  | Some id -> id
  | None ->
    let orig = if ictx = 0 then None else Some (new_fn u loc body name ~parent:(Option.map (fun p -> (fn_of p).orig) parent) ~cls ~kind) in
    let id = s.nfns in
    let locals, gen = match body with
      | Def d ->
        let l = binds d.body in
        List.iter (fun n -> Hashtbl.remove l n) (W.nonlocal_names d.body);
        List.iter (fun (n, _) -> Hashtbl.remove l n) (W.global_decls d.body);
        List.iter (fun (x : A.arg) -> Hashtbl.replace l x.name ()) (all_params d.fargs);
        (l, d.is_async || yields d.body)
      | Lam (a, _) -> let l = Hashtbl.create 4 in List.iter (fun (x : A.arg) -> Hashtbl.replace l x.name ()) (all_params a); (l, false)
      | Module _ -> (Hashtbl.create 1, false) in
    let ext, ret_ann, anns = match body with
      | Def d ->
        let ext = u.std || List.exists is_cpp d.decorators in
        (ext, (if d.fname = "__init__" then As_given else !annotation_of ~ext u d.returns),
         List.filter_map (fun (x : A.arg) -> match x.annotation with Some _ -> Some (x.name, !annotation_of u x.annotation) | None -> None) (all_params d.fargs))
      | _ -> (false, As_given, []) in
    let fsplit = ictx = 0 && parent = None && Hashtbl.mem split_fns (u.cname, loc) in
    let f = { id; u; loc; body; name; parent; cls; kind; locals; gen; is_async = (match body with Def d -> d.is_async | _ -> false); ext; ret_ann; anns; reached = false; queued = false; opened = false; result_leaves = false; as_value = false;
              ictx; orig = Option.value orig ~default:id; fsplit } in
    if id >= Array.length s.fns then s.fns <- Array.append s.fns (Array.make (max 64 id) f);
    s.fns.(id) <- f; s.nfns <- id + 1;
    Hashtbl.replace s.fn_at (u.cname, loc, ictx) id;
    id

(* The copy of a function for the place that calls it *)
let inst_at id x =
  let f = fn_of id in
  if x = 0 || not f.fsplit then id
  else begin
    let s = s () in
    match Hashtbl.find_opt s.insts (id, x) with
    | Some i -> i
    | None ->
      let i = s.nfns in
      let g = { f with id = i; ictx = x; fsplit = false; reached = false; queued = false; opened = false; result_leaves = false; as_value = false } in
      if i >= Array.length s.fns then s.fns <- Array.append s.fns (Array.make (max 64 i) g);
      s.fns.(i) <- g; s.nfns <- i + 1;
      Hashtbl.replace s.insts (id, x) i;
      i
  end

(* C3's order of a class and those above it; none where the bases allow no such order *)
let linearise c bases =
  let rec merge seqs =
    let seqs = List.filter (fun l -> l <> []) seqs in
    if seqs = [] then Some []
    else
      match List.find_opt (fun h -> not (List.exists (fun l -> List.mem h (List.tl l)) seqs)) (List.map List.hd seqs) with
      | None -> None
      | Some h -> Option.map (fun r -> h :: r) (merge (List.map (fun l -> if List.hd l = h then List.tl l else l) seqs)) in
  Option.map (fun r -> c :: r) (merge (List.map (fun b -> (cls_of b).mro) bases @ [ bases ]))

(* What of a class body's is not followed: the class is then one of which nothing is known *)
let unfollowed = [ "__new__"; "__getattr__"; "__getattribute__"; "__setattr__"; "__delattr__"; "__init_subclass__"; "__set_name__"; "__class_getitem__";
                   "__get__"; "__set__"; "__delete__"; "__slots__"; "__match_args__"; "__instancecheck__"; "__subclasscheck__"; "__prepare__" ]
(* The names of a class's `__slots__`, which its body says with constants: its objects have those fields and no others, and the class has an object of its
   own for each (slot_of) *)
let slots (c : A.classdef) =
  (* (a private name is another in the class) *)
  let text (x : A.expr) = match x.desc with A.Constant (A.Str t) when not (String.starts_with ~prefix:"__" t) -> Some t | _ -> None in
  match List.filter (fun (x : A.stmt) -> Hashtbl.mem (W.assigned_names [ x ]) "__slots__") c.cbody with
  | [ { s = A.Assign ([ { desc = A.Name _; _ } ], x) | A.AnnAssign ({ desc = A.Name _; _ }, _, Some x, _); _ } ] ->
    (match x.desc with
     | A.Constant (A.Str _) -> Option.map (fun t -> [ t ]) (text x)
     | A.Tuple xs | A.List xs -> let ts = List.filter_map text xs in if List.compare_lengths ts xs = 0 then Some ts else None
     | _ -> None)
  | _ -> None
let exceptions = lazy (let t = Hashtbl.create 64 in List.iter (fun (n, _) -> Hashtbl.replace t n ()) Exceptions.classes; t)
(* (what CPython 3.14's built-in exceptions have beside the special names) *)
let exception_names = [ "add_note"; "args"; "characters_written"; "code"; "derive"; "encoding"; "end"; "end_lineno"; "end_offset"; "errno"; "exceptions";
                        "filename"; "filename2"; "lineno"; "message"; "msg"; "name"; "name_from"; "obj"; "object"; "offset"; "path"; "print_file_and_line";
                        "reason"; "split"; "start"; "strerror"; "subgroup"; "text"; "value"; "with_traceback" ]

(* Whether the built-in exception [m] is [n] or below it *)
let exc_below m n =
  let rec up (c : Hir.cls) = c.cname = n || (match c.base with Some b -> up b | None -> false) in
  match List.assoc_opt m Exceptions.classes with Some c -> up c | None -> m = n

(* -- names -------------------------------------------------------------------------------- *)

(* The locals of a function that a function or class inside it binds too (nonlocal), and those that a := binds: what a
   test said of one may hold no more in the same expression (`x is not None and ((x := x.next) is None or f(x))`) *)
let rebound_of : (int, (string, unit) Hashtbl.t) Hashtbl.t = Hashtbl.create 64
let rebound id =
  match Hashtbl.find_opt rebound_of id with
  | Some t -> t
  | None ->
    let t = Hashtbl.create 2 in
    let rec inner (b : A.stmt list) = List.iter (fun (x : A.stmt) -> match x.s with
        | A.Nonlocal ns -> List.iter (fun n -> Hashtbl.replace t n ()) ns
        | A.FunctionDef d -> inner d.body
        | A.ClassDef c -> inner c.cbody
        | _ -> List.iter inner (W.blocks x)) b in
    let rec outer (b : A.stmt list) = List.iter (fun (x : A.stmt) -> match x.s with
        | A.FunctionDef d -> inner d.body
        | A.ClassDef c -> inner c.cbody
        | _ -> List.iter outer (W.blocks x)) b in
    let rec walrus (e : A.expr) =
      (match e.desc with A.NamedExpr ({ desc = A.Name n; _ }, _) -> Hashtbl.replace t n () | _ -> ());
      List.iter walrus (W.children e) in
    let rec exprs (b : A.stmt list) = List.iter (fun (x : A.stmt) -> List.iter walrus (W.own_exprs x); match x.s with
        | A.FunctionDef _ | A.ClassDef _ -> ()
        | _ -> List.iter exprs (W.blocks x)) b in
    (match (fn_of id).body with Def d -> outer d.body; exprs d.body | Lam (_, e) -> walrus e | Module b -> exprs b);
    Hashtbl.replace rebound_of id t;
    t

(* A name that a body assigns more than once, each time for a use of its own (`args = parse(); ...; args = TABLE[name]; f( *args)`):
   the assignments whose value no statement reads but those after it in its own block, up to the next assignment there. What such
   a one gives is not in the name's place while the program is solved (it is put there at the end), and what reads the name there
   reads that alone. Not a name that is bound in another way too, that a function, a class or a generator expression inside the
   body reads, or that another module imports. *)
let rec free_names (d : A.arguments) (body : A.stmt list) =
  let own = binds body and out = Hashtbl.create 16 in
  List.iter (fun n -> Hashtbl.remove own n) (W.nonlocal_names body @ List.map fst (W.global_decls body));
  List.iter (fun (x : A.arg) -> Hashtbl.replace own x.name ()) (all_params d);
  let note n = if not (Hashtbl.mem own n) then Hashtbl.replace out n () in
  List.iter note (W.nonlocal_names body @ List.map fst (W.global_decls body));
  names_read ~note body;
  out

and names_read ~note (body : A.stmt list) =
  let rec expr (e : A.expr) = (match e.desc with A.Name n -> note n | _ -> ()); List.iter expr (W.children e) in
  let rec stmt (st : A.stmt) =
    List.iter expr (W.own_exprs st);
    (match st.s with
     | A.FunctionDef d ->
       List.iter expr (d.decorators @ Unreached.defaults d);
       Hashtbl.iter (fun n () -> note n) (free_names d.fargs d.body)
     | A.ClassDef c -> List.iter expr (c.bases @ List.map (fun (k : A.keyword) -> k.value) c.keywords @ c.cdecorators); names_read ~note c.cbody
     | A.Delete ts -> List.iter expr ts
     | _ -> ());
    List.iter (List.iter stmt) (W.blocks st) in
  List.iter stmt body

let lone_values ~barred (body : A.stmt list) : (A.loc * string, unit) Hashtbl.t =
  let out = Hashtbl.create 2 in
  let times = Hashtbl.create 16 and bad = Hashtbl.create 16 in
  let ban n = Hashtbl.replace bad n () in
  let rec inner (e : A.expr) =
    (match e.desc with
     | A.Lambda _ | A.GeneratorExp _ -> ignore (W.exists_expr (fun (x : A.expr) -> (match x.desc with A.Name n -> ban n | _ -> ()); false) e)
     | A.ListComp (_, gs) | A.SetComp (_, gs) | A.DictComp (_, _, gs) -> List.iter (fun (g : A.comprehension) -> List.iter ban (W.target_names g.target)) gs
     | A.NamedExpr (t, _) -> List.iter ban (W.target_names t)
     | _ -> ());
    List.iter inner (W.children e) in
  let rec stmt (st : A.stmt) =
    List.iter inner (W.own_exprs st);
    (match st.s with
     | A.Assign ([ { desc = A.Name n; _ } ], _) -> Hashtbl.replace times n (1 + Option.value (Hashtbl.find_opt times n) ~default:0)
     | A.FunctionDef d -> names_read ~note:ban [ st ]; ban d.fname
     | A.ClassDef c -> names_read ~note:ban [ st ]; ban c.cname
     | A.If _ | A.While _ | A.Try _ | A.Match _ | A.For _ | A.With _ ->
       (* (what the statement itself binds, not those in its blocks) *)
       let bare = match st.s with
         | A.For (t, _, _, _) -> W.target_names t
         | A.With (its, _) -> List.concat_map (fun (w : A.withitem) -> List.concat_map W.target_names (Option.to_list w.optional_vars)) its
         | A.Try (_, hs, _, _) -> List.filter_map (fun (h : A.handler) -> h.hname) hs
         | A.Match (_, cases) -> List.concat_map (fun (c : A.match_case) -> W.pattern_names c.pattern) cases
         | _ -> [] in
       List.iter ban bare
     | _ -> Hashtbl.iter (fun n () -> ban n) (binds [ st ]));
    List.iter (List.iter stmt) (W.blocks st) in
  List.iter stmt body;
  List.iter ban (W.nonlocal_names body @ List.map fst (W.global_decls body));
  let names = Hashtbl.fold (fun n k acc -> if k > 1 && not (Hashtbl.mem bad n || barred n) then n :: acc else acc) times [] in
  let of_name n =
    let reads (e : A.expr) = W.exists_expr (fun (x : A.expr) -> x.desc = A.Name n) e in
    let rec deep (st : A.stmt) = (match st.s with
        | A.Assign ([ { desc = A.Name m; _ } ], x) when m = n -> reads x
        | A.FunctionDef d -> List.exists reads (d.decorators @ Unreached.defaults d)
        | _ -> List.exists reads (W.own_exprs st)) || List.exists (List.exists deep) (W.blocks st) in
    let rec binds_it (st : A.stmt) = (match st.s with A.Assign ([ { desc = A.Name m; _ } ], _) -> m = n | _ -> false) || List.exists (List.exists binds_it) (W.blocks st) in
    (* (whether what the name holds before the block may be read in it) *)
    let rec entry (b : A.stmt list) = match b with
      | [] -> `Passes
      | st :: rest -> (match one_ st with `Passes -> entry rest | r -> r)
    and one_ (st : A.stmt) =
      let all l = if List.mem `Read l then `Read else `Passes in
      match st.s with
      | A.Assign ([ { desc = A.Name m; _ } ], x) when m = n -> if reads x then `Read else `Bound
      | A.If (c, a, b) -> if reads c then `Read else (match entry a, entry b with `Read, _ | _, `Read -> `Read | `Bound, `Bound -> `Bound | _ -> `Passes)
      | A.While (c, a, b) -> if reads c then `Read else all [ entry a; entry b ]
      | A.For (t, it, a, b) -> if reads t || reads it then `Read else all [ entry a; entry b ]
      | A.With (_, b) -> if List.exists reads (W.own_exprs st) then `Read else entry b
      | _ -> if deep st then `Read else `Passes in
    (* ([past]: that nothing the block's end or a jump out of it leads to reads the name before it is bound) *)
    let rec block ~past (b : A.stmt list) = match b with
      | [] -> ()
      | st :: rest ->
        let past_here = past && entry rest <> `Read in
        (match st.s with
         | A.Assign ([ { desc = A.Name m; _ } ], _) when m = n ->
           let rec seen = function
             | (x : A.stmt) :: rest -> (match x.s with A.Assign ([ { desc = A.Name m; _ } ], _) when m = n -> true | _ -> not (binds_it x) && seen rest)
             | [] -> true in
           if past && seen rest then Hashtbl.replace out (st.sloc, n) ()
         | A.While (c, a, b) -> let past = past_here && not (reads c) && entry a <> `Read && entry b <> `Read in block ~past a; block ~past:past_here b
         | A.For (_, _, a, b) -> let past = past_here && entry a <> `Read && entry b <> `Read in block ~past a; block ~past:past_here b
         | A.Try _ -> ()
         | _ -> List.iter (block ~past:past_here) (W.blocks st));
        block ~past rest in
    block ~past:true body in
  List.iter of_name names;
  out

(* (by the name too: what is written out of one statement, an `async for`, has assignments of several names at its place) *)
let lone_of : (int, (A.loc * string, unit) Hashtbl.t) Hashtbl.t = Hashtbl.create 64
let lone id n (l : A.loc) =
  let f = fn_of id in
  let found = match Hashtbl.find_opt lone_of f.orig with
    | Some t -> t
    | None ->
      let t = match f.body with
        | Def d -> lone_values ~barred:(fun _ -> false) d.body
        | Module b when not f.u.std ->
          let taken = Hashtbl.fold (fun _ (u : unit_in) acc -> List.filter_map (fun (_, (m, x)) -> if m = f.u.py then Some x else None) u.imports @ acc) (s ()).units [] in
          lone_values ~barred:(fun n -> List.mem n taken) b
        | _ -> Hashtbl.create 1 in
      Hashtbl.replace lone_of f.orig t; t in
  Hashtbl.mem found (l, n)

(* A parameter that nothing in the function binds again, nor a function inside it *)
let fixed_params : (int, (string, unit) Hashtbl.t) Hashtbl.t = Hashtbl.create 16
let fixed id n =
  let f = fn_of id in
  match f.body with
  | Def d ->
    let bound = match Hashtbl.find_opt fixed_params f.orig with
      | Some t -> t
      | None -> let t = binds d.body in Hashtbl.replace fixed_params f.orig t; t in
    List.exists (fun (x : A.arg) -> x.name = n) (all_params d.fargs) && not (Hashtbl.mem bound n || Hashtbl.mem (rebound f.orig) n)
  | Lam _ | Module _ -> false

(* The variable of another module that a module's name is, through the imports *)
let rec global (u : unit_in) n depth =
  let s = s () in
  if (match Hashtbl.find_opt s.tops u.cname with Some t -> Hashtbl.mem t n | None -> false) then Place (Glob (u.cname, n))
  else match List.assoc_opt n u.imports with
    | Some (m, x) when depth < 20 -> (match Hashtbl.find_opt s.units m with Some v -> global v x (depth + 1) | None -> Builtin "")
    | _ -> Builtin n

(* Whether the module's name [n], which it binds by no other statement, is array.array; or the module array *)
let array_imports : (string, (string * bool) list) Hashtbl.t = Hashtbl.create 8
let array_name ?(modul = false) (u : unit_in) n =
  let known = match Hashtbl.find_opt array_imports u.cname with
    | Some l -> l
    | None ->
      let l = List.concat_map (fun (x : A.stmt) -> match x.s with
          | A.ImportFrom (Some "array", names, _) ->
            List.filter_map (fun (a : A.alias) -> if a.aname = "array" || a.aname = "ArrayType" then Some (Option.value a.asname ~default:a.aname, false) else None) names
          | A.Import names -> List.filter_map (fun (a : A.alias) -> if a.aname = "array" then Some (Option.value a.asname ~default:"array", true) else None) names
          | _ -> []) u.ast.body in
      Hashtbl.replace array_imports u.cname l; l in
  List.mem (n, modul) known && not (List.mem (n, not modul) known) && (match global u n 0 with Builtin _ -> true | Place _ -> false)

(* The class of collections that the module's name (or its `collections.Counter`) is, one whose objects are followed as lists and dicts *)
let collection_imports : (string, string list) Hashtbl.t = Hashtbl.create 8
let collection_name (u : unit_in) (f : A.expr) =
  let f = match f.desc with A.Subscript (f, _) -> f | _ -> f in
  let followed x = if List.mem x [ "Counter"; "defaultdict"; "OrderedDict"; "deque" ] then Some x else None in
  let named n = match global u n 0 with
    | Place (Glob (m, x)) -> (match Hashtbl.find_opt (s ()).by_cname m with Some v when v.std && v.py = "collections" -> followed x | _ -> None)
    | _ -> None in
  match f.desc with
  | A.Name n -> named n
  | A.Attribute ({ desc = A.Name m; _ }, x) ->
    let modules = match Hashtbl.find_opt collection_imports u.cname with
      | Some l -> l
      | None ->
        let l = List.concat_map (fun (x : A.stmt) -> match x.s with
            | A.Import names -> List.filter_map (fun (a : A.alias) -> if a.aname = "collections" then Some (Option.value a.asname ~default:"collections") else None) names
            | _ -> []) u.ast.body in
        Hashtbl.replace collection_imports u.cname l; l in
    if List.mem m modules && not (match Hashtbl.find_opt (s ()).tops u.cname with Some t -> Hashtbl.mem t m | None -> false) then followed x else None
  | _ -> None

(* Whether a class or a function of the module has a type parameter of the name *)
let type_parameters : (string, A.module_ * (string, unit) Hashtbl.t) Hashtbl.t = Hashtbl.create 8
let type_parameter (u : unit_in) n =
  not u.std && begin
    let found = match Hashtbl.find_opt type_parameters u.cname with
      | Some (m, t) when m == u.ast -> t
      | _ ->
        let t = Hashtbl.create 4 in
        let rec stmt (x : A.stmt) =
          (match x.s with
           | A.ClassDef c -> List.iter (fun (p : A.type_param) -> if p.tbound = None then Hashtbl.replace t p.tname ()) c.ctype_params; List.iter stmt c.cbody
           | A.FunctionDef d -> List.iter (fun (p : A.type_param) -> if p.tbound = None then Hashtbl.replace t p.tname ()) d.type_params; List.iter stmt d.body
           | _ -> List.iter (List.iter stmt) (W.blocks x)) in
        List.iter stmt u.ast.body;
        Hashtbl.replace type_parameters u.cname (u.ast, t); t in
    Hashtbl.mem found n
  end

(* What a written hint says (ann) *)
let rec annotation ?(ext = false) (u : unit_in) (e : A.expr option) =
  let annotation = annotation ~ext in
  let library n = match global u n 0 with Builtin _ -> true | Place (Glob (m, _)) -> (match Hashtbl.find_opt (s ()).by_cname m with Some v -> v.std && v.py = "typing" | None -> false) | Place _ -> false in
  (* (a list of ints and the like: in a place of its own, whose items are what the hint says. What typed code that is not
     followed gives so is as its hint says; elsewhere only where the hint says all of it) *)
  let holds (e : A.expr) n mk (parts : (key * A.expr) list) =
    let rec boxes (x : A.expr) = (match x.desc with A.Name ("Any" | "object" | "Callable" | "type" | "Self") -> true | _ -> false) || List.exists boxes (W.children x) in
    let boxed = List.exists (fun (_, x) -> boxes x) parts in
    let parts = List.map (fun (k, x) -> (k, annotation u (Some x))) parts in
    (* (of classes, with nothing in it that a hint converts, an int to a float: what comes is what is there. A `list[Any]` of typed code
       holds boxes, which a list of ints does not) *)
    let kept = function As_given -> true | Prims (Of x) -> not (S.mem Float x) && S.for_all (function Lst _ | Dct _ | St _ | Tup _ | Iter _ -> false | _ -> true) x | _ -> false in
    if not ext && not boxed && List.exists (fun (_, a) -> a = As_given) parts && List.for_all (fun (_, a) -> kept a) parts then As_given
    else if not ext && List.exists (fun (_, a) -> match a with Prims _ -> false | _ -> true) parts then Unknown
    else (ignore n; ignore e; List.iter (fun (k, a) -> add k (match a with Prims p -> p | _ -> Top)) parts; Prims (one mk)) in
  match e with
  | None -> As_given
  | Some e ->
    match e.desc with
    | A.Name "bytearray" -> Prims (one Barr)
    | A.Subscript ({ desc = A.Name n; _ }, { desc = A.Name ("int" | "float" as x); _ }) when array_name u n -> Prims (one (Arr (x = "float")))
    | A.Subscript ({ desc = A.Name (("list" | "set" | "frozenset" | "List" | "Set") as n); _ }, x) when library n ->
      let g = site ~here:false u e.loc (if n = "list" || n = "List" then 10 else 11) in
      holds e n (if n = "list" || n = "List" then Lst g else St g) [ (Elem g, x) ]
    | A.Subscript ({ desc = A.Name (("Iterator" | "Generator") as n); _ }, x) when library n ->
      let g = site ~here:false u e.loc 12 in
      holds e n (Iter g) [ (Elem g, match x.desc with A.Tuple (x :: _) -> x | _ -> x) ]
    | A.Subscript ({ desc = A.Name (("dict" | "Dict") as n); _ }, { desc = A.Tuple [ k; x ]; _ }) when library n ->
      let g = site ~here:false u e.loc 13 in
      holds e n (Dct g) [ (Dkey g, k); (Elem g, x) ]
    | A.Subscript ({ desc = A.Name (("tuple" | "Tuple") as n); _ }, { desc = A.Tuple xs; _ })
      when library n && not (List.exists (fun (x : A.expr) -> match x.desc with A.Constant A.Ellipsis | A.Starred _ -> true | _ -> false) xs) ->
      let g = site ~here:false u e.loc 14 in
      holds e n (Tup (g, List.length xs)) (List.mapi (fun i x -> (Item (g, i), x)) xs)
    | A.Name "int" -> Prims (one Int) | A.Name "float" -> Prims (one Float) | A.Name "str" -> Prims (one Str)
    | A.Name "bool" -> Prims (one Bool) | A.Name "bytes" -> Prims (one Bytes)
    | A.Constant A.None_ -> Prims (one None_)
    (* (the mark that a class's constant has: Class_consts) *)
    | _ when Class_consts.mark_of e <> None -> (match Class_consts.mark_of e with Some (_, Some t) -> annotation u (Some t) | _ -> As_given)
    | A.Name ("Final" | "ClassVar" as n) when library n -> As_given
    | A.Subscript ({ desc = A.Name ("Final" | "ClassVar" as n); _ }, x) when library n -> annotation u (Some x)
    | A.Name ("Any" | "object" | "Callable" | "Self") | A.Subscript ({ desc = A.Name ("Callable" | "type"); _ }, _) -> As_given
    | A.Constant (A.Str text) ->   (* (a hint in quotes says what it says without them) *)
      (match W.parse_string_annotation e.loc text with
       | { desc = A.Constant (A.Str _); _ } -> Unknown
       | x -> annotation u (Some x)
       | exception _ -> Unknown)
    | A.Subscript ({ desc = A.Name "Optional"; _ }, x) when (match global u "Optional" 0 with Builtin _ -> true | Place _ -> false) ->
      (match annotation u (Some x) with
       | Prims p -> Prims (join p (one None_))
       | (As_given | Of_param | Unknown) as a -> a)
    | A.Name n when type_parameter u n && (match global u n 0 with Place (Glob (m, x)) -> not (Hashtbl.mem (s ()).class_names (m, x)) | _ -> true) -> Of_param
    | A.Name n | A.Subscript ({ desc = A.Name n; _ }, _) ->
      (match global u n 0 with
       | Place (Glob (m, x)) when Hashtbl.mem (s ()).class_names (m, x)
                                  && (match e.desc, Hashtbl.find_opt (s ()).by_cname m with A.Name _, Some v when v.std -> v.py <> "typing" | _, Some v -> not v.std | _ -> true) -> As_given
       | Place (Glob (m, ("BinaryIO" | "TextIO"))) when (match Hashtbl.find_opt (s ()).by_cname m with Some v -> v.std | None -> false) -> As_given
       | Builtin ("BinaryIO" | "TextIO") -> As_given
       | _ -> Unknown)
    | A.BinOp (a, A.BitOr, b) -> (match annotation u (Some a), annotation u (Some b) with
        | Prims x, Prims y -> Prims (join x y)
        | (As_given | Of_param as a), Prims (Of y) when S.equal y (S.singleton None_) -> a
        | Prims (Of x), (As_given | Of_param as a) when S.equal x (S.singleton None_) -> a
        | _ -> Unknown)
    | _ -> Unknown

let under a v = match a with Prims p -> join p v | As_given -> v | Of_param -> in_param v | Unknown -> Top

(* Whether the program names `register`, by which a class of abc's takes in one that is not below it. Kept for the state it is of *)
let registering : (state * bool) option ref = ref None
let registers () =
  let s = s () in
  match !registering with
  | Some (t, b) when t == s -> b
  | _ ->
    let named = Hashtbl.fold (fun _ (u : unit_in) any -> any || not u.std && (
        let found = ref false in
        let rec expr (e : A.expr) =
          (match e.desc with A.Attribute (_, "register") | A.Constant (A.Str "register") -> found := true | _ -> ());
          List.iter expr (W.children e) in
        let rec stmt (st : A.stmt) =
          List.iter expr (W.stmt_exprs st); List.iter (List.iter stmt) (W.blocks st);
          match st.s with
          | A.FunctionDef d -> List.iter expr d.decorators; List.iter stmt d.body
          | A.ClassDef c -> List.iter expr c.cdecorators; List.iter stmt c.cbody
          | _ -> () in
        List.iter stmt u.ast.body; !found)) s.by_cname false in
    registering := Some (s, named); named

let resolve (ctx : ctx) n =
  match List.assoc_opt n ctx.comp with
  | Some k -> Place k
  | None ->
    let own_cls = match ctx.in_cls with Some c when Hashtbl.mem (cls_of c).binds n -> Some (Place (Cattr (c, n))) | _ -> None in
    match own_cls with
    | Some p -> p
    | None ->
      let rec up id =
        let f = fn_of id in
        if Hashtbl.mem f.locals n then Place (Var (id, n))
        else match f.parent with Some p -> up p | None -> global f.u n 0 in
      up ctx.f

(* The dict that `**kwargs` of the function is: one for all of its calls *)
let keywords (f : fn) =
  let g = site ~ictx:0 f.u f.loc 8 in
  if not (Hashtbl.mem (s ()).spread g) then (Hashtbl.replace (s ()).spread g []; add (Dkey g) (one Str));
  g

(* -- statements ---------------------------------------------------------------------------- *)

(* (a local bound with no value of its own beside it, where no hint can be written: Types.target_objects) *)
let note_target (ctx : ctx) (t : A.expr) =
  match t.desc with
  | A.Name n when convert -> (match resolve ctx n with
      | Place (Var (f, n)) -> Hashtbl.replace (s ()).targets ((fn_of ctx.f).u.cname, t.loc) (Var ((fn_of f).orig, n))
      | _ -> ())
  | _ -> ()

(* A name that one statement alone binds, of a function whose inner functions leave it, or of a module's top *)
let bound_once (ctx : ctx) n =
  not (List.mem_assoc n ctx.comp) && ctx.in_cls = None
  && (let f = fn_of ctx.f in
      let body, own = match resolve ctx n, f.body with
        | Place (Var (g, m)), Def d -> d.body, g = ctx.f && m = n && not (List.exists (fun (x : A.arg) -> x.name = n) (all_params d.fargs))
        | Place (Glob (m, k)), Module b -> b, k = n && f.u.cname = m && empty (get (Foreign (m, n)))
        | _ -> [], false in
      own && not (Hashtbl.mem (rebound f.orig) n) && W.binding_sites body n = 1)
