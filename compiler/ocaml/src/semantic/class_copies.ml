(* SPDX-License-Identifier: MIT *)
(* A container class of dynamic code, once for each kind of what its objects hold (docs/design/flow-types.md, 19).

       class Vector: ...                    class Vector: ...
       def vector_with(x): ...              class Vector$901: ...
       cs = Vector(); cs.append(c)          cs = Vector(); cs.append(c)
       vs = Vector(); vs.append(v)          vs = Vector$901(); vs.append(v)

   The solver keeps the objects of such a class apart by the place that makes them (Flow, section 7 of that page), but a class has
   one type for each of its fields, so all that comes out of a Vector was an Any. Here the places are put together again, those
   whose objects hold the same kinds of things, and each such group but the first gets a copy of the class, of the classes above
   it, and of the functions that make its objects and give them back. The program so written is solved and checked from the start.

   A copy is the class again under another name, so it does what the class does whichever place makes which. What could tell them
   apart is the class itself as a value: none has copies whose name the program uses for more than to call it, to derive from it
   and to import it, and none does in a program that asks objects for their class. So a group that is too large or
   too small costs speed or code, never a result. *)
module A = Syntax.Ast
module W = Syntax.Ast_walk
module C = Const_params
open Flow_base
open Flow_places
open Flow_names
open Flow_solve
open Flow

let off = Sys.getenv_opt "SNAKEHEAD_CLASS_COPIES" = Some "0"
let most = A.most_class_copies   (* (kinds of one class) *)
let first_number = 901

(* What may be copied, by its number *)
type subject = A_class of int | A_function of int

(* Lifetime of these: one program. A copy: its number (0: the class itself), its name, and the bases that it derives from in place of
   those written. By the file as errors name it, and the place of the class or the def *)
type copy = { index : int; name : string; bases : (string * string) list }
let copies : (string * A.loc, copy list) Hashtbl.t = Hashtbl.create 8
(* The names that calls call instead: by the call's place and the copy that it stands in *)
let calls : (string * A.loc * int, string) Hashtbl.t = Hashtbl.create 16
(* What an import of the name brings too *)
let imports : (string, string) Hashtbl.t = Hashtbl.create 8
let decided = ref false
let barred = ref false   (* (the program did not pass with them) *)
let ready = ref false   (* (found, and not in the trees yet) *)
let reset () = Hashtbl.reset copies; Hashtbl.reset calls; Hashtbl.reset imports; decided := false; ready := false
let any () = Hashtbl.length copies > 0
(* Whether the class at a place has copies, or is one *)
let has_copies file (l : A.loc) = match Hashtbl.find_opt copies (file, A.written l) with Some (_ :: _ :: _) -> true | _ -> false

let variant n i = if i = 0 then n else Printf.sprintf "%s$%d" n (first_number + i - 1)

(* -- in the trees -- *)

let module_ ~file (m : A.module_) : A.module_ =
  if not (any ()) then m
  else begin
    let call index (e : A.expr) = match e.desc with
      | A.Call (({ desc = A.Name _; _ } as g), args, kws) -> (
        match Hashtbl.find_opt calls (file, e.loc, index) with
        | Some n -> { e with desc = A.Call ({ g with desc = A.Name n }, args, kws) }
        | None -> e)
      | _ -> e in
    let within index = Syntax.Ctxmgr.map_stmt (call index) in
    let top (s : A.stmt) =
      let of_ n make = match Hashtbl.find_opt copies (file, s.sloc) with
        | None -> [ within 0 s ]
        | Some cs ->
          List.map (fun c ->
              let s' = within c.index (make c) in
              if c.index = 0 then s'
              else begin
                Hashtbl.replace Syntax.Diag.shown_names c.name n;
                Syntax.Ctxmgr.name_source ~file c.name s.sloc.line n;
                List.hd (Syntax.Decorate.copy_body (A.class_copy c.index) [ s' ])
              end) cs in
      match s.s with
      | A.ClassDef c ->
        of_ c.cname (fun k ->
            let base (e : A.expr) = match e.desc with
              | A.Name n when List.mem_assoc n k.bases -> { e with desc = A.Name (List.assoc n k.bases) }
              | _ -> e in
            { s with s = A.ClassDef { c with cname = k.name; bases = List.map base c.bases } })
      | A.FunctionDef f -> of_ f.fname (fun k -> { s with s = A.FunctionDef { f with fname = k.name } })
      | A.ImportFrom (m, names, level) ->
        let more = List.concat_map (fun (a : A.alias) -> List.map (fun n -> { a with A.aname = n; asname = None }) (List.rev (Hashtbl.find_all imports a.aname))) names in
        [ { s with s = A.ImportFrom (m, names @ more, level) } ]
      | _ -> [ within 0 s ] in
    { A.body = List.concat_map top m.body }
  end

(* -- which may have copies -- *)

(* What reads the class of an object, or finds a name by its text *)
let asking = [ "type"; "globals"; "locals"; "vars"; "exec"; "eval"; "dir"; "__import__" ]
let asking_attributes = [ "__class__"; "__mro__"; "__bases__"; "__base__"; "__subclasses__"; "__qualname__"; "__dict__"; "mro"; "__init_subclass__"; "__class_getitem__" ]

(* The methods of an operation on two objects, of which the right one's comes first where its class is below the left one's *)
let ordering =
  [ "__eq__"; "__ne__"; "__lt__"; "__le__"; "__gt__"; "__ge__" ]
  @ List.map (fun n -> "__r" ^ n ^ "__") [ "add"; "sub"; "mul"; "truediv"; "floordiv"; "mod"; "divmod"; "pow"; "matmul"; "lshift"; "rshift"; "and"; "or"; "xor" ]

(* The names that the program uses for more than a call, a base and an import of it from a module; None: it may ask any object for its class *)
let used (units : unit_in list) : (string, unit) Hashtbl.t option =
  let found = Hashtbl.create 64 in
  let asks = ref false in
  let note n = Hashtbl.replace found n () in
  let rec expr (e : A.expr) = match e.desc with
    | A.Call ({ desc = A.Name n; _ }, args, kws) ->
      if List.mem n asking then asks := true;
      List.iter expr args; List.iter (fun (k : A.keyword) -> expr k.value) kws
    | A.Name n -> if List.mem n asking then asks := true; note n
    | A.Attribute (b, n) -> if List.mem n asking_attributes then asks := true; note n; expr b
    (* (a name in quotes: a hint, or what something looks for) *)
    | A.Constant (A.Str s) -> List.iter note (Unreached.words s)
    | _ -> List.iter expr (W.children e) in
  let arg (x : A.arg) = note x.name; Option.iter expr x.annotation in
  let args (a : A.arguments) = List.iter arg (a.posonlyargs @ a.args @ Option.to_list a.vararg @ a.kwonlyargs @ Option.to_list a.kwarg) in
  let rec stmt ~top (s : A.stmt) =
    (match s.s with
     | A.FunctionDef f ->
       if not top then note f.fname;
       args f.fargs; Option.iter expr f.returns; List.iter expr (f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults);
       List.iter (stmt ~top:false) f.body
     | A.ClassDef c ->
       if not top then note c.cname;
       List.iter expr c.cdecorators; List.iter (fun (k : A.keyword) -> expr k.value) c.keywords;
       List.iter (fun (b : A.expr) -> match b.desc with A.Name _ when top -> () | _ -> expr b) c.bases;
       List.iter (stmt ~top:false) c.cbody
     | A.ImportFrom (_, names, _) ->
       List.iter (fun (a : A.alias) -> if a.aname = "*" then asks := true; if not top || a.asname <> None then (note a.aname; Option.iter note a.asname)) names
     | A.Import _ -> List.iter note (W.import_names s)
     | A.Global ns | A.Nonlocal ns -> List.iter note ns
     | A.AnnAssign (_, t, _, _) -> expr t
     | A.Try (_, hs, _, _) -> List.iter (fun (h : A.handler) -> Option.iter note h.hname) hs
     | A.Match _ -> asks := true   (* (a class pattern) *)
     | A.Delete ts -> List.iter expr ts
     | _ -> ());
    (match s.s with
     | A.FunctionDef _ | A.ClassDef _ -> ()
     (* (a docstring says nothing to the program: __doc__ of a copy is the class's) *)
     | A.Expr { desc = A.Constant (A.Str _); _ } -> ()
     | _ -> List.iter expr (W.own_exprs s));
    List.iter (List.iter (stmt ~top:false)) (W.blocks s) in
  List.iter (fun (u : unit_in) -> if not u.std then List.iter (stmt ~top:true) u.ast.body) units;
  if !asks then None else Some found

(* -- which places go together -- *)

(* What a place holds, by kinds: the topmost class of the program above an object's, a built-in type, and for a container the
   same of its items. Of an object that the one asked about has made itself, the entry of a dictionary, or that the same object made, its fields too
   ([own], by the class and the context, where it is one) *)
type kind = Kind of string * kind list list

let rec kinds ~own depth v : kind list = match v with
  | Top -> [ Kind ("any", []) ]
  | Of x ->
    let one a =
      let items ks = if depth > 3 then [] else List.map (fun k -> kinds ~own (depth + 1) (place k).v) ks in
      match a with
      | None_ -> None
      | Obj (c, x) ->
        let parts = match own (c, x) with
          | Some fields when depth <= 3 -> [ List.map (fun n -> Kind ("." ^ n, [ kinds ~own (depth + 1) (place (Field (c, x, n))).v ])) fields ]
          | _ -> [] in
        Some (Kind ("object of " ^ string_of_int (List.fold_left (fun _ d -> d) c (cls_of c).mro), parts))
      | Lst g -> Some (Kind ("list", items [ Elem g ]))
      | St g -> Some (Kind ("set", items [ Elem g ]))
      | Iter g -> Some (Kind ("iterator", items [ Elem g ]))
      | Dct g -> Some (Kind ("dict", items [ Dkey g; Elem g ]))
      | Tup (g, n) -> Some (Kind ("tuple" ^ string_of_int n, items (List.init n (fun i -> Item (g, i)))))
      | Fn _ | Bound _ | Bound_cls _ -> Some (Kind ("function", []))
      | a -> Some (Kind (type_name a, [])) in
    List.fold_left (fun acc a -> match one a with Some k -> joined acc [ k ] | None -> acc) [] (S.elements x)

and joined a b =
  let add acc k = match k with Kind (n, parts) ->
    if List.exists (fun (Kind (m, _)) -> m = n) acc then
      List.map (fun (Kind (m, ps) as k) -> if m = n && ps <> [] && parts <> [] then Kind (m, List.map2 joined ps parts) else k) acc
    else Kind (n, parts) :: acc in
  List.fold_left add a b

(* Whether what holds [a] and what holds [b] are no worse as one: at no place more kinds than one of them has there already *)
let rec alike a b =
  let names ks = List.sort compare (List.map (function Kind (n, _) -> n) ks) in
  let na = names a and nb = names b in
  let field = function Kind (n, _) :: _ -> n.[0] = '.' | [] -> false in
  a = [] || b = []
  || (na = nb || field a && field b) && List.for_all (fun (Kind (n, ps)) -> match List.find_opt (fun (Kind (m, _)) -> m = n) b with
      | Some (Kind (_, qs)) -> ps = [] || qs = [] || List.for_all2 alike ps qs
      | None -> true) a

type node = Of_class of int * int | Of_fn of int * int

let decide (units : unit_in list) used =
  let s = s () in
  let parent : (node, node) Hashtbl.t = Hashtbl.create 64 in
  let rec root n = match Hashtbl.find_opt parent n with Some p when p <> n -> let r = root p in Hashtbl.replace parent n r; r | _ -> n in
  let changed = ref false in
  let unite a b = let a = root a and b = root b in if a <> b then (Hashtbl.replace parent (max a b) (min a b); changed := true) in
  (* the classes that a copy may be of *)
  let plain_body (b : A.stmt) = match b.s with
    | A.Pass | A.Expr { desc = A.Constant _; _ } -> true
    | A.FunctionDef f -> List.for_all (fun (d : A.expr) -> match d.desc with A.Name ("staticmethod" | "property" | "abstractmethod") -> true | A.Attribute (_, "abstractmethod") -> true | _ -> false) f.decorators
    | _ -> false in
  let one_def (u : unit_in) n = List.length (List.filter (fun (x : A.stmt) -> List.mem n (match x.s with
      | A.ClassDef c -> [ c.cname ] | A.FunctionDef f -> [ f.fname ] | A.ImportFrom _ | A.Import _ -> W.import_names x | _ -> [])) u.ast.body) = 1 in
  let one_in_program n = List.length (List.concat_map (fun (u : unit_in) -> if u.std then [] else List.filter (fun (x : A.stmt) -> match x.s with
      | A.ClassDef c -> c.cname = n | A.FunctionDef f -> f.fname = n | _ -> false) u.ast.body) units) = 1 in
  let bound_elsewhere = Hashtbl.create 64 in
  List.iter (fun (u : unit_in) -> if not u.std then List.iter (fun (x : A.stmt) -> match x.s with
      | A.ImportFrom _ -> ()
      | A.FunctionDef f -> Hashtbl.iter (fun n () -> Hashtbl.replace bound_elsewhere n ()) (binds f.body)
      | A.ClassDef c -> List.iter (fun (y : A.stmt) -> match y.s with A.FunctionDef f -> Hashtbl.iter (fun n () -> Hashtbl.replace bound_elsewhere n ()) (binds f.body) | _ -> ()) c.cbody
      | _ -> Hashtbl.iter (fun n () -> Hashtbl.replace bound_elsewhere n ()) (binds [ x ])) u.ast.body) units;
  let named_only (u : unit_in) n =
    not (Hashtbl.mem used n) && not (Hashtbl.mem bound_elsewhere n) && not (String.contains n '$') && one_def u n && one_in_program n && of_dynamic_code u in
  let copyable = Array.init s.ncls (fun c ->
      let k = cls_of c in
      k.top && not (k.opaque || k.enum || k.outside || k.below_list || k.cu.std) && k.excs = []
      && k.cdef.cdecorators = [] && k.cdef.keywords = [] && k.cdef.ctype_params = []
      && List.for_all (fun (b : A.expr) -> match b.desc with A.Name _ -> true | _ -> false) k.cdef.bases
      && List.for_all plain_body k.cdef.cbody && named_only k.cu k.cdef.cname) in
  (* (`a == b` asks b first where its class is below a's, which a copy of a's is not: none has copies with a class below it that has
     such a method) *)
  let orders (k : _) = Hashtbl.fold (fun n () found -> found || List.mem n ordering) (binds k.cdef.cbody) false in
  for d = 0 to s.ncls - 1 do
    let above = (cls_of d).mro in
    if List.exists (fun b -> b <> d) above && List.exists (fun b -> orders (cls_of b)) above then
      List.iter (fun b -> if b <> d then copyable.(b) <- false) above
  done;
  let family c = List.filter (fun b -> copyable.(b)) (cls_of c).mro in
  let objects = Hashtbl.create 64 in   (* the classes and contexts of what is made *)
  for c = 0 to s.ncls - 1 do
    if (cls_of c).split then List.iter (fun x -> Hashtbl.replace objects (c, x) ()) (Hashtbl.find_all s.cls_ctxs c)
  done;
  let all = List.sort compare (Hashtbl.fold (fun o () acc -> o :: acc) objects []) in
  let unite_objects (c, x) (d, y) =
    let above = family d in
    List.iter (fun b -> if List.mem b above then unite (Of_class (b, x)) (Of_class (b, y))) (family c) in
  let rec together = function a :: (b :: _ as rest) -> unite_objects a b; together rest | _ -> () in
  let known os = List.filter (Hashtbl.mem objects) os in
  let objs v = match v with Top -> [] | Of x -> List.filter_map (function Obj (c, x) -> Some (c, x) | _ -> None) (S.elements x) in
  (* (an object of whichever place: all of its class) *)
  let whole = Hashtbl.create 8 in
  let copied_fns = Hashtbl.create 32 in
  Hashtbl.iter (fun (f, _) _ -> Hashtbl.replace copied_fns f ()) s.insts;
  let of_whichever = function
    | Field (c, 0, _) -> (cls_of c).split
    | Elem g | Dkey g | Item (g, _) -> Hashtbl.mem s.site_insts g
    | Var (f, _) | Ret f | Default (f, _) -> Hashtbl.mem copied_fns f && not (fn_of f).reached
    | _ -> false in
  Hashtbl.iter (fun k (p : place) ->
      if not (of_whichever k) then begin
        List.iter (fun (c, x) -> if x = 0 && (cls_of c).split then (if !Dynamic.why && not (Hashtbl.mem whole c) then prerr_endline (Printf.sprintf "class copies: %s of whichever place, in %s" (cls_of c).cdef.cname (key_text k)); Hashtbl.replace whole c ())) (objs p.v);
        let os = known (objs p.v) in
        together os
      end) s.places;
  Hashtbl.iter (fun c () -> together (List.filter (fun (d, _) -> d = c) all)) whole;
  (* the fields of an object *)
  let fields = Hashtbl.create 64 in
  Hashtbl.iter (fun k _ -> match k with Field (c, x, n) when x <> 0 -> Hashtbl.add fields (c, x) n | _ -> ()) s.places;
  let made_by = Hashtbl.create 64 in
  Hashtbl.iter (fun (_, a) y -> Hashtbl.replace made_by y a) s.ctxs;
  let sig_of o =
    let c, x = o in
    let own (d, y) = if d <> c && Hashtbl.mem objects (d, y)
                             && (match Hashtbl.find_opt made_by y with
                                 | None | Some (-1) -> false
                                 | by -> by = Hashtbl.find_opt s.ctx_site x || by = Hashtbl.find_opt made_by x) then Some (List.sort_uniq compare (Hashtbl.find_all fields (d, y))) else None in
    List.sort compare (List.map (fun n -> (n, kinds ~own 0 (place (Field (c, x, n))).v)) (Hashtbl.find_all fields o)) in
  let join_sigs a b =
    List.sort compare (List.map (fun (n, k) -> match List.assoc_opt n b with Some k' -> (n, joined k k') | None -> (n, k)) a @ List.filter (fun (n, _) -> not (List.mem_assoc n a)) b) in
  let sigs_alike a b = List.for_all (fun (n, k) -> match List.assoc_opt n b with Some k' -> alike k k' | None -> true) a in
  (* the members of each group: of a class, what is made of it and of those below it *)
  let groups_of b =
    let found = Hashtbl.create 8 in
    List.iter (fun (c, x) -> if List.mem b (family c) then
                  let r = root (Of_class (b, x)) in Hashtbl.replace found r ((c, x) :: Option.value (Hashtbl.find_opt found r) ~default:[])) all;
    List.sort compare (Hashtbl.fold (fun r os acc -> (r, os) :: acc) found []) in
  let classes = List.filter (fun c -> copyable.(c)) (List.init s.ncls Fun.id) in
  let merge_alike b =
    let gs = List.map (fun (r, os) -> (r, List.fold_left (fun acc o -> join_sigs acc (sig_of o)) [] os)) (groups_of b) in
    let gs = List.stable_sort (fun (_, a) (_, b) -> compare (List.length (List.concat_map snd b)) (List.length (List.concat_map snd a))) gs in
    ignore (List.fold_left (fun taken (r, g) ->
        match List.find_opt (fun (_, t) -> sigs_alike g !t) taken with
        | Some (r', t) -> unite r r'; t := join_sigs !t g; taken
        | None -> taken @ [ (r, ref g) ]) [] gs) in
  (* where each call that makes an object, or that calls a function with copies, stands *)
  let site_at = Hashtbl.create 64 in
  Hashtbl.iter (fun (m, l, _, _) g -> Hashtbl.replace site_at g (m, l)) s.sites;
  let inside (a : A.loc) (b : A.loc) = (b.line, b.col) <= (a.line, a.col) && (a.end_line, a.end_col) <= (b.end_line, b.end_col) in
  let fn_places = List.filter_map (fun ((f, x), _) -> let g = fn_of f in if g.cls = None && g.fsplit then Some (f, x) else None) (List.of_seq (Hashtbl.to_seq s.insts)) in
  let fn_places = List.sort compare fn_places in
  let fn_ok f = let g = fn_of f in
    (match g.body with
     | Def d -> d.decorators = [] && not d.is_async && not (String.contains g.name '$')
     | _ -> false) && named_only g.u g.name in
  let around x = match Hashtbl.fold (fun (at, a) y acc -> if y = x then Some (at, a) else acc) s.ctxs None with Some p -> p | None -> (-1, -1) in
  let places = Hashtbl.create 64 in
  let place_of x = match Hashtbl.find_opt places x with
    | Some p -> p
    | None -> let at, a = around x in let p = (Hashtbl.find_opt site_at at, a) in Hashtbl.replace places x p; p in
  (* what has copies of its own around a place: the class or function of the program that the text stands in, for what each object is there *)
  let enclosing (m, l) out : node list option =
    let made_there = Hashtbl.fold (fun y at acc -> if at = out then y :: acc else acc) s.ctx_site [] in
    match List.find_opt (fun c -> let k = cls_of c in k.top && k.cu.cname = m && inside l k.cloc) (List.init s.ncls Fun.id) with
    | Some c when copyable.(c) -> Some (List.filter_map (fun y -> if List.exists (fun (d, y') -> y' = y && List.mem c (family d)) all then Some (Of_class (c, y)) else None) made_there)
    | Some _ -> None
    | None ->
      (match List.find_opt (fun (f, _) -> let g = fn_of f in g.u.cname = m && inside l g.loc) fn_places with
       | Some (f, _) when fn_ok f -> Some (List.filter_map (fun y -> if List.mem (f, y) fn_places then Some (Of_fn (f, y)) else None) made_there)
       | _ -> None) in
  let stands = Hashtbl.create 64 in
  let stands x = match Hashtbl.find_opt stands x with
    | Some r -> r
    | None -> let r = (match place_of x with (Some p, a) -> Some (p, enclosing p a) | (None, _) -> None) in Hashtbl.replace stands x r; r in
  (* the calls: of a function that is its caller's object's, each place that calls it so (Flow_names.passed), by that object *)
  let stands (t, x) = match t with
    | A_function f when Hashtbl.mem passed (f, x) ->
      List.filter_map (fun at -> match Hashtbl.find_opt site_at at with
          | None -> None
          | Some ((m, l) as p) ->
            let node = match List.find_opt (fun c -> let k = cls_of c in k.top && k.cu.cname = m && inside l k.cloc) (List.init s.ncls Fun.id) with
              | Some c when copyable.(c) -> Some [ Of_class (c, x) ]
              | Some _ -> None
              | None -> (match List.find_opt (fun (g, y) -> y = x && (fn_of g).u.cname = m && inside l (fn_of g).loc) fn_places with
                  | Some (g, _) when fn_ok g -> Some [ Of_fn (g, x) ]
                  | _ -> None) in
            Some (p, node)) (Hashtbl.find_all passed (f, x))
    | _ -> Option.to_list (stands x) in
  let things = List.map (fun (c, x) -> (A_class c, x)) all @ List.map (fun (f, x) -> (A_function f, x)) fn_places in
  let unite_things (a, x) (b, y) = match a, b with
    | A_class c, A_class d -> unite_objects (c, x) (d, y)
    | A_function f, A_function g when f = g -> unite (Of_fn (f, x)) (Of_fn (f, y))
    | _ -> () in
  let paths v =   (* the objects that a value leads to, by the way there *)
    let out = ref [] in
    let rec go depth way v =
      List.iter (fun o -> out := (way, o) :: !out) (known (objs v));
      if depth < 4 then match v with
        | Top -> ()
        | Of x -> S.iter (function
            | Lst g | St g | Iter g -> go (depth + 1) (way ^ "[]") (place (Elem g)).v
            | Dct g -> go (depth + 1) (way ^ "{") (place (Dkey g)).v; go (depth + 1) (way ^ "[]") (place (Elem g)).v
            | Tup (g, n) -> List.iter (fun i -> go (depth + 1) (Printf.sprintf "%s(%d)" way i) (place (Item (g, i))).v) (List.init n Fun.id)
            | _ -> ()) x in
    go 0 "" v; !out in
  (* the objects that the names of each copy of a function hold, and its result ("") *)
  let locals =
    let by_id = Hashtbl.create 64 in
    Hashtbl.iter (fun k (p : place) ->
        let note i n = match known (objs p.v) with [] -> () | os -> Hashtbl.add by_id i (n, os) in
        match k with Var (i, n) -> note i n | Ret i -> note i "" | _ -> ()) s.places;
    List.sort compare (Hashtbl.fold (fun key i acc -> (key, List.sort compare (Hashtbl.find_all by_id i)) :: acc) s.insts []) in
  let first tbl key o = match Hashtbl.find_opt tbl key with Some o' -> Some o' | None -> Hashtbl.replace tbl key o; None in
  let settle () =
    changed := true;
    while !changed do
      changed := false;
      (* a class that cannot have copies, and a copy, derive from one class each *)
      let bases = Hashtbl.create 32 in
      List.iter (fun (c, x) ->
          List.iter (fun b ->
              let key = if copyable.(b) then root (Of_class (b, x)) else Of_class (b, -1) in
              let above = List.filter (fun a -> a <> b && copyable.(a)) (cls_of b).mro in
              List.iter (fun a -> match first bases (key, a) x with Some x' -> unite (Of_class (a, x)) (Of_class (a, x')) | None -> ()) above) (cls_of c).mro) all;
      (* what the objects of one copy hold in one place *)
      let held = Hashtbl.create 64 in
      List.iter (fun (c, x) ->
          List.iter (fun b ->
              let key = if copyable.(b) then root (Of_class (b, x)) else Of_class (b, -1) in
              if b = c || copyable.(b) then
                List.iter (fun n -> List.iter (fun (way, o) -> match first held (key, n, way) o with Some o' -> unite_objects o o' | None -> ()) (paths (place (Field (c, x, n))).v)) (Hashtbl.find_all fields (c, x))) (cls_of c).mro) all;
      (* what the parameters and locals of one copy hold *)
      let named = Hashtbl.create 64 in
      List.iter (fun ((m, x), names) ->
          let f = fn_of m in
          let key = match f.cls with
            | Some d when copyable.(d) -> root (Of_class (d, x))
            | Some d -> Of_class (d, -1)
            | None -> root (Of_fn (m, x)) in
          List.iter (fun (n, os) -> List.iter (fun o -> match first named (key, m, n) o with Some o' -> unite_objects o o' | None -> ()) os) names) locals;
      (* what one call makes, in one copy of what it stands in *)
      let made = Hashtbl.create 64 in
      List.iter (fun t -> List.iter (fun (p, around) ->
          let keys = match around with None | Some [] -> [ None ] | Some ns -> List.map (fun n -> Some (root n)) ns in
          List.iter (fun k -> match first made (p, k) t with Some t' -> unite_things t t' | None -> ()) keys) (stands t)) things
    done in
  (* the functions: those places that call one together for which it makes, and is given, the same *)
  let merge_fns () =
    let inner (f, x) =
      let site = match Hashtbl.find_opt s.ctx_site x with Some g -> g | None -> -2 in
      List.sort_uniq compare (List.filter_map (fun (c, y) -> match place_of y with
          | (Some (m, l), a) when a = site && m = (fn_of f).u.cname && inside l (fn_of f).loc && copyable.(c) -> Some (l, root (Of_class (c, y)))
          | _ -> None) all) in
    let inner ((f, x) as at) =
      (inner at, List.concat_map (fun ((m, y), names) -> if m <> f || y <> x then [] else
                                     List.concat_map (fun (n, os) -> List.concat_map (fun (c, y) -> List.map (fun b -> (n, b, root (Of_class (b, y)))) (family c)) os) names) locals) in
    let as_one (i, a) (j, b) = i = j && List.for_all (fun (n, c, r) -> List.for_all (fun (m, d, q) -> n <> m || c <> d || r = q) b) a in
    ignore (List.fold_left (fun taken (f, x) ->
        let i = inner (f, x) in
        match List.find_opt (fun (g, _, j) -> g = f && (as_one i j || not (fn_ok f))) taken with
        | Some (_, y, _) -> unite (Of_fn (f, x)) (Of_fn (f, y)); taken
        | None -> (f, x, i) :: taken) [] fn_places) in
  settle ();
  List.iter merge_alike classes;
  merge_fns ();
  settle ();
  List.iter merge_alike classes;
  settle ();
  (* (too many kinds: all of them as one) *)
  let many = List.filter (fun c -> List.length (groups_of c) > most) classes in
  List.iter (fun c -> together (List.concat_map snd (groups_of c))) many;
  merge_fns ();
  settle ();
  (* -- the copies: each group a number, the one that is made in the most places the class itself -- *)
  let numbers = Hashtbl.create 32 in
  let display (u : unit_in) = u.display in
  let number n = Option.value (Hashtbl.find_opt numbers (root n)) ~default:0 in
  let ordered gs = List.mapi (fun i (r, os) -> Hashtbl.replace numbers r i; (r, os)) (List.stable_sort (fun (_, a) (_, b) -> compare (List.length b) (List.length a)) gs) in
  let with_copies = List.filter_map (fun c -> match ordered (groups_of c) with _ :: _ :: _ as gs -> Some (c, gs) | _ -> None) classes in
  let fn_copies = List.filter_map (fun f ->
      let found = Hashtbl.create 4 in
      List.iter (fun (g, x) -> if g = f then let r = root (Of_fn (f, x)) in Hashtbl.replace found r ((0, x) :: Option.value (Hashtbl.find_opt found r) ~default:[])) fn_places;
      match ordered (List.sort compare (Hashtbl.fold (fun r xs acc -> (r, xs) :: acc) found [])) with
      | _ :: _ :: _ as gs when fn_ok f && List.length gs <= most -> Some (f, gs)
      | gs -> List.iter (fun (r, _) -> Hashtbl.replace numbers r 0) gs; None) (List.sort_uniq compare (List.map fst fn_places)) in
  if with_copies <> [] then begin
    List.iter (fun (c, gs) ->
        let k = cls_of c in
        let copy i (_, os) =
          let x = snd (List.hd os) in
          let bases = List.filter_map (fun b -> if b <> c && copyable.(b) && List.mem_assoc b with_copies then
                                          let n = (cls_of b).cdef.cname in Some (n, variant n (number (Of_class (b, x)))) else None) k.mro in
          { index = i; name = variant k.cdef.cname i; bases } in
        let cs = List.mapi copy gs in
        Hashtbl.replace copies (display k.cu, k.cloc) cs;
        List.iter (fun (c : copy) -> if c.index > 0 then Hashtbl.add imports k.cdef.cname c.name) cs) with_copies;
    (* (a class without copies that derives from one that has some) *)
    List.iter (fun (c, x) -> List.iter (fun d ->
        let k = cls_of d in
        if not (List.mem_assoc d with_copies) && k.top && not k.cu.std then
          let bases = List.filter_map (fun b -> if b <> d && List.mem_assoc b with_copies then
                                          let n = (cls_of b).cdef.cname in Some (n, variant n (number (Of_class (b, x)))) else None) k.mro in
          if List.exists (fun (a, b) -> a <> b) bases then
            Hashtbl.replace copies (display k.cu, k.cloc) [ { index = 0; name = k.cdef.cname; bases } ]) (cls_of c).mro) all;
    List.iter (fun (f, gs) ->
        let g = fn_of f in
        Hashtbl.replace copies (display g.u, g.loc) (List.mapi (fun i _ -> { index = i; name = variant g.name i; bases = [] }) gs);
        List.iteri (fun i _ -> if i > 0 then Hashtbl.add imports g.name (variant g.name i)) gs) fn_copies;
    List.iter (fun (t, x) -> List.iter (fun ((m, l), around) ->
          let n, node = match t with
            | A_class c -> ((cls_of c).cdef.cname, Of_class (c, x))
            | A_function f -> ((fn_of f).name, Of_fn (f, x)) in
          let name = variant n (match t with
              | A_class c when not (List.mem_assoc c with_copies) -> 0
              | A_function f when not (List.mem_assoc f fn_copies) -> 0
              | _ -> number node) in
          let file = match Hashtbl.find_opt s.by_cname m with Some u -> u.display | None -> "" in
          let ins = match around with None | Some [] -> [ 0 ] | Some ns -> List.sort_uniq compare (List.map number ns) in
          if name <> n then List.iter (fun i -> Hashtbl.replace calls (file, l, i) name) ins) (stands (t, x))) things
  end;
  if !Dynamic.why then begin
    let told (c, gs) = prerr_endline (Printf.sprintf "class copies: %s: %s" (cls_of c).cdef.cname (String.concat "; " (List.mapi (fun i (_, os) ->
        Printf.sprintf "%d made at %s" i (String.concat ", " (List.sort_uniq compare (List.map (fun (_, x) -> match place_of x with (Some (m, l), _) -> Printf.sprintf "%s:%d" m l.A.line | _ -> "?") os)))) gs))) in
    List.iter told with_copies;
    List.iter (fun f -> prerr_endline (Printf.sprintf "class copies: %s(): %s" (fn_of f).name
                                         (match List.assoc_opt f fn_copies with
                                          | Some gs -> string_of_int (List.length gs) ^ " copies"
                                          | None -> if fn_ok f then "one kind" else "its name is used for more than calls"))) (List.sort_uniq compare (List.map fst fn_places));
    List.iter (fun c -> let k = cls_of c in
        if k.split && not (List.mem_assoc c with_copies) then
          prerr_endline (Printf.sprintf "class copies: %s has none: %s" k.cdef.cname
                           (if not copyable.(c) then "its name is used for more than calls, or its body has more than methods"
                            else if Hashtbl.mem whole c then "an object of whichever place" else "one kind"))) (List.init s.ncls Fun.id)
  end

(* Asked with the sets of the solving that keeps the objects apart, before they are put together by the program's names (Flow_solve.solve) *)
let () = Flow_solve.kept_apart := (fun units ->
    if not (off || !barred || !decided || !C.off || not convert || Sys.getenv_opt "SNAKEHEAD_FLOW_SHOW" <> None) then begin
      decided := true;
      match used units with
      | None -> if !Dynamic.why then prerr_endline "class copies: none, the program may ask an object for its class"
      | Some used -> decide units used; ready := any ()
    end)

(* Whether the last solving found copies: the program is to be loaded again *)
let found () = !ready && (ready := false; true)
