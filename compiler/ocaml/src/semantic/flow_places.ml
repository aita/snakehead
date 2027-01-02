(* SPDX-License-Identifier: MIT *)
(* The flow of types (Flow): the sets that places hold, read, joined and added to, and what has left: gone where it is
   not followed. *)

open Flow_base
module A = Syntax.Ast

(* -- places ------------------------------------------------------------------------------- *)

let new_named : (unit -> unit) ref = ref (fun () -> ())   (* (a name of an attribute that was not known before: what goes by computed names looks again) *)
let place k =
  let s = s () in
  match Hashtbl.find_opt s.places k with
  | Some p -> p
  | None ->
    let p = { v = none; readers = Hashtbl.create 2 } in
    Hashtbl.replace s.places k p;
    (match k with
     | Field (_, _, n) | Cattr (_, n) ->
       let fresh = not (Hashtbl.mem s.named n) in
       Hashtbl.add s.named n k; if fresh || (match k with Field (_, x, _) -> x = 0 | _ -> true) then !new_named ()
     | _ -> ());
    p

let get1 k =
  let p = place k in
  let s = s () in
  if s.cur >= 0 && not (Hashtbl.mem p.readers s.cur) then Hashtbl.replace p.readers s.cur ();
  p.v

(* Contexts. An object of a class that is kept apart has the place that made it, and so have the lists, dicts,
   sets and tuples that a method makes for it. Context 0 of a class, and the place itself of a copy's, stand for
   whichever of them: what is read there is what any of them holds, what is stored there any of them may hold. *)
let whichever k =
  let s = s () in
  match k with
  | Field (c, x, n) when x <> 0 -> Some (Field (c, 0, n))
  | Elem g -> (match Hashtbl.find_opt s.site_orig g with Some o -> Some (Elem o) | None -> None)
  | Dkey g -> (match Hashtbl.find_opt s.site_orig g with Some o -> Some (Dkey o) | None -> None)
  | Item (g, i) -> (match Hashtbl.find_opt s.site_orig g with Some o -> Some (Item (o, i)) | None -> None)
  | _ -> None
let each_of k =
  let s = s () in
  if Hashtbl.length s.ctxs = 0 then None
  else match k with
    | Field (c, 0, n) -> Some (Ctxs c, List.map (fun x -> Field (c, x, n)) (Hashtbl.find_all s.cls_ctxs c))
    | Elem g when not (Hashtbl.mem s.site_orig g) -> Some (Sites g, List.map (fun i -> Elem i) (Hashtbl.find_all s.site_insts g))
    | Dkey g when not (Hashtbl.mem s.site_orig g) -> Some (Sites g, List.map (fun i -> Dkey i) (Hashtbl.find_all s.site_insts g))
    | Item (g, j) when not (Hashtbl.mem s.site_orig g) -> Some (Sites g, List.map (fun i -> Item (i, j)) (Hashtbl.find_all s.site_insts g))
    | _ -> None

let enqueue id =
  let s = s () in
  let f = s.fns.(id) in
  if not f.queued then (f.queued <- true; Queue.add id s.todo)

let reach id = let f = fn_of id in if not f.reached && not f.ext then (f.reached <- true; enqueue id)

let params (a : A.arguments) = a.posonlyargs @ a.args
let all_params (a : A.arguments) = params a @ Option.to_list a.vararg @ a.kwonlyargs @ Option.to_list a.kwarg
let args_of (f : fn) = match f.body with Def d -> d.fargs | Lam (a, _) -> a
                                 | Module _ -> { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] }

let special n = String.length n > 4 && String.starts_with ~prefix:"__" n && String.ends_with ~suffix:"__" n

(* SNAKEHEAD_FLOW_WHY=1: each place that comes to hold anything, as it does, with the function looked at then *)
let why = ref false
let at_line = ref 0
let shown_atom : (atom -> string) ref = ref (fun _ -> "?")
let anything_in = ref false   (* whether an expression inside the one looked at gave anything *)
let told_places : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 16
let key_text = function
  | Var (id, n) -> Printf.sprintf "%s of %s:%d" n (fn_of id).name (fn_of id).loc.line
  | Glob (m, n) -> m ^ "." ^ n
  | Field (c, x, n) -> Printf.sprintf "%s.%s%s" (s ()).classes.(c).cdef.cname n (if x = 0 then "" else Printf.sprintf " (made at %d)" x)
  | Cattr (c, n) -> Printf.sprintf "class %s.%s" (s ()).classes.(c).cdef.cname n
  | Ret id -> Printf.sprintf "result of %s:%d" (fn_of id).name (fn_of id).loc.line
  | Default (id, n) -> Printf.sprintf "default of %s of %s" n (fn_of id).name
  | Elem g -> Printf.sprintf "items of %d" g | Dkey g -> Printf.sprintf "keys of %d" g | Item (g, i) -> Printf.sprintf "item %d of %d" i g
  | Named (g, n) -> Printf.sprintf "%s of the keywords of %d" n g | Rest g -> Printf.sprintf "other keywords of %d" g | Names g -> Printf.sprintf "names of %d" g
  | Paired (g, n) -> Printf.sprintf "%s beside the arguments of %d" n g | Foreign (m, n) -> Printf.sprintf "%s.%s from elsewhere" m n
  | Parsed n -> "argparse's " ^ n
  | Wild n -> "any ." ^ n | Shape c -> Printf.sprintf "shape of %d" c | Ctxs c -> Printf.sprintf "contexts of %d" c | Sites g -> Printf.sprintf "copies of %d" g
let told k =
  let s = s () in
  prerr_endline (Printf.sprintf "flow: anything in %s (at %s)" (key_text k)
                   (if s.cur < 0 then "-" else Printf.sprintf "%s:%d, in %s" (Filename.basename (fn_of s.cur).u.path) !at_line (fn_of s.cur).name))

let touch k = Hashtbl.iter (fun id () -> enqueue id) (place k).readers

(* The members of a set that is over the cap, each as whichever of its kind *)
let rec whole_atom a =
  let st = s () in
  let o g = match Hashtbl.find_opt st.site_orig g with Some o -> o | None -> g in
  match a with
  | Obj (c, _) -> Obj (c, 0) | Bound (c, _, f) -> Bound (c, 0, f)
  | Lst g -> Lst (o g) | Dct g -> Dct (o g) | St g -> St (o g) | Tup (g, n) -> Tup (o g, n) | Tups g -> Tups (o g) | Iter g -> Iter (o g)
  | Meth (a, n) -> Meth (whole_atom a, n)
  | a -> a
let squeeze (x : S.t) = if Hashtbl.length (s ()).ctxs = 0 then x else S.map whole_atom x
(* Whether a value is one of [x], a name's set may have it without its context *)
let among (x : S.t) = let x = S.map whole_atom x in fun a -> S.mem (whole_atom a) x
(* A set of tuples, lists and the like and a few others beside, or of named functions and classes, as the entries of a table are, may have a few more *)
let too_many s =
  let n = S.cardinal s in
  n > cap && (n > 4 * cap || not (S.cardinal (S.filter (function Tup _ | Lst _ | Dct _ | St _ -> false | _ -> true) s) <= 4
                                  || S.for_all (function Fn f -> (match (fn_of f).body with Def _ -> true | _ -> false) | Cls _ -> true | _ -> false) s))
let union a b = match a, b with
  | Top, _ | _, Top -> Top
  | Of x, Of y ->
    if S.is_empty y then a else if S.is_empty x then b
    else let s = S.union x y in
      if not (too_many s) then Of s else let s = squeeze s in if too_many s then Top else Of s

(* The place of a container itself, of a copy's *)
let whole_site g = Option.value (Hashtbl.find_opt (s ()).site_orig g) ~default:g
(* the class of collections that a list's or a dict's place makes: such an object holds and gives its items as they do, and is no hint's list or dict *)
let made_as g = Hashtbl.find_opt (s ()).made_as (whole_site g)

(* Types.proved; SNAKEHEAD_FLOW_CONVERT=0: without it *)
let convert = Sys.getenv_opt "SNAKEHEAD_FLOW_CONVERT" <> Some "0"
(* (what is not known may be None, as any other value: Wider_hints) *)
let may_hold_none = function Of v -> S.mem None_ v | Top -> !Wider_hints.level = All
let site_ : (unit_in -> A.loc -> int -> int) ref = ref (fun _ _ _ -> assert false)

(* The list that an object of a class below list is, for what is done with it as one: of the object's context, if it has one *)
let own_items c x = let k = cls_of c in !site_ k.cu k.cloc x
let as_list = function
  | Obj (c, x) when (cls_of c).below_list && not (cls_of c).opaque -> Lst (own_items c x)
  | Obj (c, _) when (cls_of c).tuple_of <> None && not (cls_of c).opaque -> Tup (own_items c 0, List.length (Option.get (cls_of c).tuple_of))
  | a -> a
(* The fields of a NamedTuple that is followed *)
let named_fields c = let k = cls_of c in if k.opaque then None else k.tuple_of
let is_named = function Obj (c, _) -> named_fields c <> None | _ -> false
let as_tuple a = if is_named a then as_list a else a
let as_tuples = function Top -> Top | Of x when S.exists is_named x -> Of (S.map as_tuple x) | v -> v
let field_at c n = match named_fields c with None -> None | Some fs -> Option.map (fun i -> Item (own_items c 0, i)) (List.find_index (( = ) n) fs)
let as_lists = function Top -> Top | Of x -> Of (S.map as_list x)
let number_methods = [ "bit_length"; "bit_count"; "to_bytes"; "from_bytes"; "as_integer_ratio"; "conjugate"; "is_integer"; "hex"; "fromhex"; "from_number" ]
(* Solving for Hint_conflicts alone (doubted) *)
let doubt = ref false
(* getattr, setattr and hasattr where the program has one as a value: it is called with what may be anything *)
let by_value : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 8
(* The vars(x) and x.__dict__ of the program that nothing is stored into: `sorted(vars(x))`, `vars(x).items()`, `**vars(x)` (note_only_read) *)
let only_read : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 8
(* (what stands for the module that is given what the program has copied by copy.deepcopy: given) *)
let deep_copied = "copy.deepcopy"
let list_names = [ "append"; "extend"; "insert"; "remove"; "pop"; "clear"; "index"; "count"; "sort"; "reverse"; "copy" ]

(* What a computed name begins with; one that is known whole among them is written with a mark at its end (exactly) *)
let exactly n = n ^ "\000"
let whole_name p = let l = String.length p in if l > 0 && p.[l - 1] = '\000' then Some (String.sub p 0 (l - 1)) else None
let begins_with prefix n = match whole_name prefix with Some m -> m = n | None -> String.starts_with ~prefix n
(* Whether a name may begin with both *)
let meet p q = match whole_name p, whole_name q with
  | Some m, _ -> begins_with q m | _, Some m -> begins_with p m
  | None, None -> String.starts_with ~prefix:p q || String.starts_with ~prefix:q p

(* The attributes that argparse.Action's own code gives its objects, and its methods *)
let action_names = [ "option_strings"; "dest"; "nargs"; "const"; "default"; "type"; "choices"; "required"; "help"; "metavar"; "deprecated"; "container";
                     "format_usage"; "_get_kwargs"; "_get_args" ]

(* ... and those that its module's code reads of one *)
let read_of_action n = match Hashtbl.find_opt (s ()).uses "argparse" with Some x -> Hashtbl.mem x.reads n | None -> false

(* What the standard modules do with the objects of the class *)
let libs_of c = let s = s () in List.filter_map (fun m -> Hashtbl.find_opt s.uses m) (Option.value (Hashtbl.find_opt s.lib_of c) ~default:[])
let any_lib c = let s = s () in Hashtbl.mem s.left c || Hashtbl.mem s.strange c
let read_by_lib c n =
  let s = s () in
  (s.lib_read_any || Hashtbl.mem s.lib_reads n) && any_lib c || List.exists (fun (x : uses) -> x.reads_any || Hashtbl.mem x.reads n) (libs_of c)

(* A class in the body of the class [b] has a name of the module's top, `B.n` *)
let nested b n =
  let k = cls_of b in
  let q = k.cdef.cname ^ "." ^ n in
  match Hashtbl.find_opt (s ()).tops k.cu.cname with
  | Some t when Hashtbl.mem t q -> Some (Glob (k.cu.cname, q))
  | _ -> None

let asked_by_any () = (s ()).any_reads <> [] || (s ()).only_reads <> []

let note_gone (g : gone) v = match v with
  | Top -> g.any <- true
  | Of x -> S.iter (fun a -> match a with
      | Int | Float | Bool | Str | Bytes | Barr | Arr _ | None_ | Range | Not_impl | Exc _ | Std _ -> ()
      | a -> g.what <- S.add (whole_atom a) g.what) x

let parsed_goes m v = match v with
  | Of x when S.mem (Std ("argparse", "Namespace")) x -> Hashtbl.replace (s ()).parsed_to m ()
  | _ -> ()

let given_to m v =
  let s = s () in
  parsed_goes m v;
  note_gone (match Hashtbl.find_opt s.given m with Some g -> g | None -> let g = { what = S.empty; any = false } in Hashtbl.replace s.given m g; g) v

let self_name (f : fn) = match params (args_of f) with x :: _ -> x.name | [] -> ""

(* ... and those of an index *)
let item_methods = [ "__getitem__"; "__setitem__" ]
let operator_methods = lazy (List.concat_map (fun n -> [ "__" ^ n ^ "__"; "__r" ^ n ^ "__"; "__i" ^ n ^ "__" ])
                               [ "add"; "sub"; "mul"; "matmul"; "truediv"; "mod"; "pow"; "lshift"; "rshift"; "or"; "xor"; "and"; "floordiv" ])

(* What is done by a computed name to what is surely of a class is done to [c]: where [only] is that class, or one above [c] *)
let is_only c only = only = "" || (let own = Syntax.Nested.own_name (cls_of c).cdef.cname in only = own || Dynamic.derives own only)

let begins_so n prefixes = List.exists (fun prefix -> begins_with prefix n) prefixes

let read_so c n = begins_so n (s ()).any_reads || List.exists (fun (only, p) -> begins_with p n && is_only c only) (s ()).only_reads

(* The copy of a class's method for the objects of one context *)
let inst m x =
  let f = fn_of m in
  if x = 0 || f.cls = None || f.ictx <> 0 || f.orig <> m then m
  else begin
    let s = s () in
    match Hashtbl.find_opt s.insts (m, x) with
    | Some i -> i
    | None ->
      let id = s.nfns in
      let g = { f with id; ictx = x; reached = false; queued = false; opened = false; result_leaves = false; as_value = false } in
      if id >= Array.length s.fns then s.fns <- Array.append s.fns (Array.make (max 64 id) g);
      s.fns.(id) <- g; s.nfns <- id + 1;
      Hashtbl.replace s.insts (m, x) id;
      id
  end

(* A parser's parse_args is where it is not followed: what it is called with may be anything, and is filled *)
let parse_goes () =
  let s = s () in
  if not s.parse_out then begin s.parse_out <- true; touch (Parsed "=out") end

(* The program has an object of the standard module [m] that is not followed: what it does with one that may be anything may give it to that module *)
let put_out m =
  let s = s () in
  if m = "argparse" then s.parser_out <- true;
  if not (Hashtbl.mem s.outs m) then begin
    Hashtbl.replace s.outs m ();
    if !why then prerr_endline (Printf.sprintf "flow: an object of %s may be anything (at %s)" m (if s.cur < 0 then "-" else Printf.sprintf "%s:%d" (Filename.basename (fn_of s.cur).u.path) !at_line))
  end

(* Whether an object of the class may be in a place that holds anything *)
let in_any c =
  let s = s () in
  let k = cls_of c in
  k.opaque || k.any_makes || Hashtbl.mem s.left c || Hashtbl.mem s.mixed c || Hashtbl.mem s.strange c

(* [add k v]: the place holds [v] too. What comes into a place that holds anything has left. *)
(* ([quiet]: a container is opened, which puts no value of the program's into it) *)
let rec add ?(def = false) ?(quiet = false) ?(by_name = false) ?(placed = false) k v =
  (* (at a place of a list that is not told: at any) *)
  (match k with Elem g when not placed && Hashtbl.mem (s ()).positioned (whole_site g) -> add ~quiet:true (Item (g, -1)) v | _ -> ());
  (match k with
   | Glob (m, _) when (s ()).cur >= 0 && not (fn_of (s ()).cur).u.std && (match Hashtbl.find_opt (s ()).by_cname m with Some u -> u.std | None -> true) ->
     Hashtbl.replace (s ()).replaced k ()
   | _ -> ());
  (match k with
   | Glob (m, n) when (s ()).cur >= 0 && (let f = fn_of (s ()).cur in f.u.cname <> m || (match f.body with Module _ -> false | _ -> true)) -> add ~quiet:true (Foreign (m, n)) Top
   | _ -> ());
  (match k with Elem g when not by_name && Hashtbl.mem (s ()).spread g -> add ~quiet:true (Rest g) v | _ -> ());
  (match k with
   | Field (c, _, n) when not quiet ->
     let s = s () and k = Field (c, 0, n) in
     note_gone (match Hashtbl.find_opt s.put k with Some g -> g | None -> let g = { what = S.empty; any = false } in Hashtbl.replace s.put k g; g) v
   | (Elem g | Dkey g | Item (g, _)) when not quiet ->
     let s = s () in
     let o = whole_site g in
     let k = match k with Elem _ -> Elem o | Dkey _ -> Dkey o | Item (_, i) -> Item (o, i) | k -> k in
     note_gone (match Hashtbl.find_opt s.put k with Some g -> g | None -> let g = { what = S.empty; any = false } in Hashtbl.replace s.put k g; g) v
   | _ -> ());
  let p = place k in
  if not def then List.iter (function Fn f | Bound (_, _, f) | Bound_cls (_, f) -> (fn_of f).as_value <- true | _ -> ()) (atoms v);
  let old = p.v in
  let v = match k with
    | (Field (_, _, n) | Cattr (_, n)) when Hashtbl.mem (s ()).wild_read n -> leave v; v
    | Field (c, _, _) when Hashtbl.mem (s ()).any_dict c -> leave v; v
    | Field (c, _, n) when read_by_lib c n -> leave v; v
    | Field (c, _, n) when (cls_of c).action && read_of_action n -> leave v; v
    | Field (c, _, n) when asked_by_any () && read_so c n && in_any c -> mix v; v
    | Cattr _ when Hashtbl.mem (s ()).leaky k -> leave v; v
    | Glob (m, _) when Hashtbl.length (s ()).globals_out > 0 && Hashtbl.mem (s ()).globals_out m -> leave v; v
    | Elem g when Hashtbl.mem (s ()).leaky (Elem (Option.value (Hashtbl.find_opt (s ()).site_orig g) ~default:g)) -> leave v; v
    | (Elem g | Dkey g | Item (g, _)) when Hashtbl.mem (s ()).leaky (Sites (whole_site g)) -> if not quiet then (if not (plain v) then given_any (); leave v); v
    | _ -> v in
  (* (what whichever of them holds as anything, each holds as anything) *)
  let v = match whichever k with Some w when (place w).v = Top -> mix v; Top | _ -> v in
  let now = union old v in
  if not (same now old) then begin
    p.v <- now;
    if now = Top && !why then begin
      told k;
      match old, v with
      | Of x, Of y -> prerr_endline ("flow: too many there: " ^ String.concat "," (List.map (function Tup (g, n) -> Printf.sprintf "tuple of %d at %d" n g | a -> !shown_atom a) (S.elements (S.union x y))))
      | _ -> ()
    end;
    if now = Top then begin
      mix old; mix v;
      (match whichever k with Some w -> add ~quiet:true w Top | None -> ());
      (match each_of k with Some (_, ks) -> List.iter (fun i -> add ~quiet:true i Top) ks | None -> ())
    end;
    Hashtbl.iter (fun id () -> enqueue id) p.readers
  end
  else if now = Top then mix v

and get k =
  let v = get1 k in
  match whichever k with
  | Some w -> join v (get1 w)
  | None -> (match each_of k with
      | Some (n, ks) -> ignore (get1 n); List.fold_left (fun a i -> join a (get1 i)) v ks
      | None -> v)

(* What may be either: where that is anything, the members that are known are among it, and have left *)
and join a b =
  let r = union a b in
  if r = Top then (mix a; mix b);
  r

(* A parameter takes a value: what its hint makes of it *)
and give id n v =
  match List.assoc_opt n (fn_of id).anns with
  | None | Some As_given -> add (Var (id, n)) v
  | Some (Prims p) -> add (Var (id, n)) (join p v)
  | Some Of_param -> let held = in_param v in if held = Top then leave v; add (Var (id, n)) held
  | Some Unknown -> leave v; add (Var (id, n)) Top

(* A value that goes where it is not followed: what may be done with it there is taken as done *)
and leave v = List.iter leave_atom (atoms v)

(* An object of the NamedTuple [c] may be made of anything, in code that is not followed or by a _replace() or _make() that is not seen *)
and named_open c =
  Option.iter (fun fs -> List.iteri (fun i _ -> add ~quiet:true (Item (own_items c 0, i)) Top) fs) (named_fields c)

(* An object of the class [c] may be anything's now: what the program does with such by names that it computes *)
and read_computed c =
  let s = s () in
  if asked_by_any () && not (cls_of c).opaque then begin
    if named_fields c <> None then (named_open c; items_leave (own_items c 0));
    let read_so = read_so c in
    Hashtbl.iter (fun (k : key) (p : place) -> match k with Field (d, _, n) when d = c && read_so n -> mix p.v | _ -> ()) (Hashtbl.copy s.places);
    List.iter (fun b ->
        let k = cls_of b in
        Hashtbl.iter (fun n m -> if read_so n then begin
            let f = fn_of m in
            if f.kind <> Static then give m (self_name f) (one (match f.kind with Class_method -> Cls c | _ -> Obj (c, 0)));
            open_fn ~self:false m end) k.methods;
        Hashtbl.iter (fun n () -> if read_so n then (mix (place (Cattr (b, n))).v; Option.iter (fun k -> mix (get k)) (nested b n))) k.binds) (cls_of c).mro
  end;
  List.iter (fun (only, p) -> if is_only c only then begin
      star c p Top;
      List.iter (fun b -> Hashtbl.iter (fun n m -> if begins_with p n then open_fn ~self:true m) (cls_of b).setters) (cls_of c).mro end) s.only_stores;
  if List.exists (is_only c) s.only_dicts then begin
    dict_read c;
    (* (the class itself, whose dict nothing is stored into) *)
    if (cls_of c).any_makes && List.mem "" s.only_dicts then
      Hashtbl.iter (fun n () ->
          dict_shows c n) (cls_of c).binds
  end

and dict_shows c n =
  let s = s () in
  let key = Cattr (c, n) in
  if not (Hashtbl.mem s.leaky key) then (Hashtbl.replace s.leaky key (); leave (place key).v);
  Option.iter (fun k -> leave (get k)) (nested c n)

(* A dict of the attributes of the objects of [c] is asked for *)
and dict_read c =
  let s = s () in
  if not (Hashtbl.mem s.any_dict c) then begin
    Hashtbl.replace s.any_dict c ();
    List.iter leave (Hashtbl.fold (fun k (p : place) acc -> match k with Field (d, _, _) when d = c -> p.v :: acc | _ -> acc) s.places []);
    star c "" Top
  end

(* A value in a place that holds anything, among the code that is followed. What that code does with an object of the program
   there is taken as done by the names it uses (wild_read and the like); it is as one that has left only where what may be
   anything goes on to code that is not followed *)
and mix v = List.iter (function
    | (Lst g | St g | Dct g | Tup (g, _) | Tups g) as a -> Hashtbl.replace (s ()).aliased (whole_site g) (); if (s ()).any_given then leave_atom a else opened_items a
    | Obj (c, _) as a ->
      let s = s () in
      if (cls_of c).below_list then opened_items (as_list a)
      (* (nothing is put into a tuple; what it holds may be reached from there) *)
      else if is_named a then items_leave (own_items c 0);
      if s.any_given then leave_atom a
      else if not (Hashtbl.mem s.left c || Hashtbl.mem s.mixed c) then (Hashtbl.replace s.mixed c (); read_computed c; if s.any_called then made_by_any c; if s.any_index then operated ~items_alone:true c)
    | a -> leave_atom a) (atoms v)

and leave_atom = function
  | Fn f -> open_fn ~self:true f
  | Bound (c, x, f) -> let f = inst f x in give f (self_name (fn_of f)) (one (Obj (c, x))); open_fn ~self:false f
  | Bound_cls (c, f) -> give f (self_name (fn_of f)) (one (Cls c)); open_fn ~self:false f
  | Cls c -> open_cls c
  | (Lst g | St g | Dct g | Tup (g, _) | Tups g) as a -> items_leave g; opened_items a
  (* (it can only be asked for the next: what it gives leaves, nothing is put in) *)
  | Iter g ->
    let s = s () in
    let g = Option.value (Hashtbl.find_opt s.site_orig g) ~default:g in
    if not (Hashtbl.mem s.leaky (Elem g)) then begin
      Hashtbl.replace s.leaky (Elem g) ();
      List.iter (fun g -> leave (place (Elem g)).v) (g :: Hashtbl.find_all s.site_insts g)
    end
  | Obj (c, _) ->
    let s = s () in
    if !why && not (Hashtbl.mem s.left c) then
      prerr_endline (Printf.sprintf "flow: an object of %s has left (at %s)" (cls_of c).cdef.cname
                       (if s.cur < 0 then "-" else Printf.sprintf "%s:%d, in %s" (Filename.basename (fn_of s.cur).u.path) !at_line (fn_of s.cur).name));
    if not (Hashtbl.mem s.left c) then (Hashtbl.replace s.left c (); if (cls_of c).below_list then leave_atom (as_list (Obj (c, 0))) else if named_fields c <> None then items_leave (own_items c 0); lib_uses c; read_computed c; operated c; if s.any_called then made_by_any c)
  | Std ("argparse", "Namespace") -> (s ()).parsed_out <- true
  | Std (m, _) -> put_out m
  | Meth (a, _) -> (match a with Std ("argparse", _) -> parse_goes () | _ -> ()); leave_atom a
  | Int | Float | Bool | Str | Bytes | Barr | Arr _ | None_ | Range | Exc _ | Not_impl -> ()

(* What is done to a container may put anything into it *)
and opened_items = function
  | Lst g | St g | Tups g -> add ~quiet:true (Elem g) Top
  | Dct g -> add ~quiet:true (Dkey g) Top; add ~quiet:true (Elem g) Top
  | Tup (g, n) -> for i = 0 to n - 1 do add ~quiet:true (Item (g, i)) Top done
  | _ -> ()

(* A value that leads to nothing but itself: a number, a str and the like, a container of those. (One that has left was judged then, and
   what comes into it is as it comes: add) *)
and plain ?(depth = 0) = function
  | Top -> false
  | Of x -> S.for_all (function
      | Int | Float | Bool | Str | Bytes | Barr | Arr _ | None_ | Range | Not_impl -> true
      | Lst g | St g | Dct g | Tup (g, _) | Tups g when Hashtbl.mem (s ()).leaky (Sites (whole_site g)) -> true
      | Lst g | St g | Tups g -> depth < 3 && plain ~depth:(depth + 1) (get (Elem g))
      | Dct g -> depth < 3 && plain ~depth:(depth + 1) (get (Dkey g)) && plain ~depth:(depth + 1) (get (Elem g))
      | Tup (g, n) -> depth < 3 && List.for_all (fun i -> plain ~depth:(depth + 1) (get (Item (g, i)))) (List.init n Fun.id)
      | _ -> false) x

(* The container goes to code that is not followed, and what it holds with it: what it holds now, in whichever copy, and what comes
   into it later (add) *)
and items_leave g =
  let s = s () in
  let o = whole_site g in
  if not (Hashtbl.mem s.leaky (Sites o)) then begin
    Hashtbl.replace s.leaky (Sites o) ();
    let all = o :: Hashtbl.find_all s.site_insts o in
    let held k = match Hashtbl.find_opt s.places k with
      | Some p -> if not (plain p.v) then given_any (); leave p.v
      | None -> () in
    List.iter (fun g ->
        held (Elem g); held (Dkey g);
        let rec from i = if Hashtbl.mem s.places (Item (g, i)) then (held (Item (g, i)); from (i + 1)) in
        from 0) all
  end

(* copy.replace() is called, or may be: it makes an object of a NamedTuple of anything *)
and any_replaced () =
  let s = s () in
  if not s.replaces then (s.replaces <- true; for c = 0 to s.ncls - 1 do named_open c done)

(* A function that anything may call: its parameters hold anything ([self]: the first too) *)
and open_fn ~self id =
  let f = fn_of id in
  (* (one of a standard module, or in C++: its body is not looked at, and what it is given has left) *)
  if f.ext then begin
    f.opened <- true;
    if f.u.std && f.u.py = "copy" then ((s ()).copied <- true; if f.name = "deepcopy" then ((s ()).deep_copies <- true; given_to deep_copied Top); if f.name = "replace" then any_replaced ())
  end
  else if not f.opened || self then begin
    let first = not f.opened in
    f.opened <- true;
    let ps = all_params (args_of f) in
    let ps = if self || f.cls = None || f.kind = Static then ps else (match ps with _ :: r -> r | [] -> []) in
    if !why && first && not f.u.std then
      prerr_endline (Printf.sprintf "flow: called by anything: %s:%d %s (at %s)" f.u.path f.loc.line f.name
                       (if (s ()).cur < 0 then "-" else Printf.sprintf "%s:%d" (Filename.basename (fn_of (s ()).cur).u.path) !at_line));
    if first || self then List.iter (fun (x : A.arg) -> give id x.name Top) ps;
    if first then enqueue id;   (* (its result goes to what calls it) *)
    reach id
  end

(* A class that anything may make an object of, or derive a class from that is not followed: every method of
   its order may run, for any object *)
and open_cls c =
  let k = cls_of c in
  if not k.any_makes then (k.any_makes <- true; read_computed c);
  named_open c;
  if not k.opaque then begin
    made c;
    List.iter (fun b -> Hashtbl.iter (fun _ m -> open_fn ~self:true m) (cls_of b).methods;
                Hashtbl.iter (fun _ m -> open_fn ~self:true m) (cls_of b).setters) k.mro
  end

(* An object of the class [c] may be a standard module's to use: that module's code calls the methods and reads and
   stores the attributes that it names (a Handler's filter(record), a file's seek(0)) *)
and operated ?(items_alone = false) c =
  let k = cls_of c in
  if not k.opaque then
    List.iter (fun b -> Hashtbl.iter (fun n m ->
        if (List.mem n item_methods || not items_alone && (n = "__call__" || List.mem n (Lazy.force operator_methods) || List.mem n order_methods || n = "__iter__" || n = "__next__")) && (fn_of m).kind = Plain then (give m (self_name (fn_of m)) (one (Obj (c, 0))); open_fn ~self:false m))
        (cls_of b).methods) k.mro

(* Something that may lead to anything is given to code that is not followed (goes): the objects that are in a place that holds
   anything have left. Where the program's own comparisons run, whose other operand is
   anything, that may be an object that has not left: then every object counts as one that has *)
and given_any () =
  let s = s () in
  if not s.any_given then begin
    s.any_given <- true;
    if !why then prerr_endline (Printf.sprintf "flow: what may be anything goes where it is not followed (at %s)"
                                  (if s.cur < 0 then "-" else Printf.sprintf "%s:%d" (Filename.basename (fn_of s.cur).u.path) !at_line));
    Hashtbl.iter (fun c () -> leave_atom (Obj (c, 0))) (Hashtbl.copy s.mixed);
    strangers_leave ()
  end

and strangers_leave () =
  let s = s () in
  (* (its class is called only by what asks for the class) *)
  if s.strangers && (s.any_given || s.any_types) then
    for c = 0 to s.ncls - 1 do
      if s.classes.(c).made then begin
        if s.any_types then leave_atom (Obj (c, 0))
        else if not (Hashtbl.mem s.strange c || Hashtbl.mem s.left c) then (Hashtbl.replace s.strange c (); lib_uses c; read_computed c; operated c)
      end
    done

and lib_uses c =
  let s = s () in
  let k = cls_of c in
  let action = k.action in
  let libs = libs_of c and anywhere = any_lib c in
  let reads n = read_by_lib c n || action && read_of_action n in
  let store_any = anywhere && s.lib_store_any || List.exists (fun (x : uses) -> x.stores_any) libs in
  let stores = (if anywhere then [ s.lib_stores ] else []) @ List.map (fun (x : uses) -> x.stores) libs in
  if not k.opaque && (action || libs <> [] || s.lib_read_any || s.lib_store_any || Hashtbl.length s.lib_reads > 0) then
    List.iter (fun b ->
        let k = cls_of b in
        let run n m = let f = fn_of m in
          if f.kind <> Static then give m (self_name f) (one (match f.kind with Class_method -> Cls c | _ -> Obj (c, 0)));
          ignore n; open_fn ~self:false m in
        Hashtbl.iter (fun n m -> if reads n then run n m) k.methods;
        Hashtbl.iter (fun n m -> if store_any || List.exists (fun t -> Hashtbl.mem t n) stores then run n m) k.setters;
        Hashtbl.iter (fun n () ->
            let key = Cattr (b, n) in
            if reads n && not (Hashtbl.mem s.leaky key) then (Hashtbl.replace s.leaky key (); leave (place key).v)) k.binds;
        if b = c then begin
          (* (what argparse gives an action is anything as it is: not_followed) *)
          List.iter (Hashtbl.iter (fun n () -> if not (k.action && List.mem n action_names) then add ~quiet:true (Field (c, 0, n)) Top)) stores;
          Hashtbl.iter (fun key (p : place) -> match key with Field (d, _, n) when d = c && reads n -> leave p.v | _ -> ()) (Hashtbl.copy s.places);
          if store_any then star ~quiet:true c "" Top
        end) k.mro

(* A class whose object is not followed any more, in a program that calls what may be anything: that may be the
   object, or its class, called to make another *)
and made_by_any c =
  let k = cls_of c in
  named_open c;
  if not k.opaque then
    List.iter (fun b -> List.iter (fun m -> give m (self_name (fn_of m)) (one (Obj (c, 0))); open_fn ~self:false m)
                  (Hashtbl.find_all (cls_of b).methods "__init__" @ List.filter (fun m -> (fn_of m).kind = Plain) (Hashtbl.find_all (cls_of b).methods "__call__"))) k.mro

(* Of the objects of the class [c] attributes are stored by names that are computed, each of which begins with [prefix]: a field of any such name holds [v] too *)
and star ?(quiet = false) c prefix v =
  let s = s () in
  let known = Option.value (Hashtbl.find_opt s.stars c) ~default:[] in
  let key p = if c < 0 then Wild ("*" ^ p) else Field (c, 0, "*" ^ p) in
  if not (List.mem prefix known) then (Hashtbl.replace s.stars c (prefix :: known); Hashtbl.iter (fun id () -> enqueue id) (place (key "*")).readers);
  add ~quiet (key prefix) v

(* The first object of a class is made: the methods that the runtime calls of itself may run, with anything *)
and made ?(again = false) c =
  let k = cls_of c in
  if again || not k.made then begin
    k.made <- true;
    if k.excs <> [] then touch (Shape (-1));
    List.iter (fun b ->
        Hashtbl.iter (fun n m ->
            (* (an operator's own is called where an operator is, with what is there: binop) *)
            if List.mem n (Lazy.force operator_methods) then ()
            (* (an order's where a comparison is, or what sorts: compare_, ordered) *)
            else if List.mem n order_methods && (fn_of m).kind = Plain && not k.outside then ()
            (* (an index's is called where an index is: eval, assign; and with ints by what goes through the object: items, walked) *)
            else if List.mem n item_methods && (fn_of m).kind = Plain && not k.outside && not (s ()).all_index then ()
            (* (one of a call where the object is called: call_value, or anything that may be the object: made_by_any, operated) *)
            else if n = "__call__" && (fn_of m).kind = Plain && not k.outside then ()
            (* (what they give goes to what iterates: items) *)
            else if (n = "__iter__" || n = "__next__") && (fn_of m).kind = Plain && List.length (params (args_of (fn_of m))) = 1 then (give m (self_name (fn_of m)) (one (Obj (c, 0))); reach m)
            else if (special n && n <> "__init__") || List.mem n Unreached.called_by_runtime then begin
              let f = fn_of m in
              if f.kind <> Static then give m (self_name f) (one (Obj (c, 0)));
              (* (run() of a thread, keys() of what dict() is given and the like are called without arguments) *)
              if List.mem n [ "run"; "keys"; "flush"; "close"; "fileno"; "mro" ] then (reach m; f.result_leaves <- true; enqueue m)
              else begin
                open_fn ~self:false m;
                if not (s ()).strangers && List.mem n ("__contains__" :: comparisons) then ((s ()).strangers <- true; strangers_leave ())
              end
            end) (cls_of b).methods;
        (* (a special method that the class body gives as a value: `__eq__ = same`) *)
        Hashtbl.iter (fun n () ->
            let key = Cattr (b, n) in
            if (special n || List.mem n Unreached.called_by_runtime) && not (Hashtbl.mem (s ()).leaky key) then begin
              Hashtbl.replace (s ()).leaky key ();
              leave (place key).v
            end) (cls_of b).binds) k.mro;
    strangers_leave ();
    if Hashtbl.mem (s ()).left c then operated c
  end

let moved g = add ~quiet:true (Item (whole_site g, -2)) (one Int)

(* A list as a record, `t = [x, y, name]` and later `t[0]`: its items by their places, beside all of them together. Item (g, i) is what the
   display gave the place [i] and what `t[i] = v` stores there with a constant; Item (g, -1) what came by any other way, at whatever
   place. What moves items to other places (`del t[i]`, `insert`, `sort`, `t * 2`) ends that for good: Item (g, -2) holds something then *)
let put_at g i v =
  let s = s () in
  let o = whole_site g in
  if not (Hashtbl.mem s.positioned o) then begin
    if not (empty (place (Elem g)).v && empty (place (Elem o)).v) then moved g;
    Hashtbl.replace s.positioned o ()
  end;
  add ~quiet:true (Item (g, i)) v;
  add ~placed:true (Elem g) v

let at_place g i =
  if Hashtbl.mem (s ()).positioned (whole_site g) && empty (get (Item (whole_site g, -2))) then join (get (Item (g, i))) (get (Item (g, -1)))
  else get (Elem g)
(* The items of the list at other places than they had: a list of its own *)
let moved_items v = List.iter (function Lst g when Hashtbl.mem (s ()).positioned (whole_site g) -> moved g | _ -> ()) (atoms v)

let joins l = List.fold_left join none l

let all_computed () =
  for c = 0 to (s ()).ncls - 1 do if in_any c then read_computed c done

let to_any v = parsed_goes "" v; note_gone (s ()).to_any v
let to_named n v =
  let s = s () in
  parsed_goes "" v;
  note_gone (match Hashtbl.find_opt s.to_named n with Some g -> g | None -> let g = { what = S.empty; any = false } in Hashtbl.replace s.to_named n g; g) v

(* What may be anything is indexed: it may be an object that is in such a place and has not left *)
let any_indexed () =
  let s = s () in
  if not s.any_index then begin
    s.any_index <- true;
    Hashtbl.iter (fun c () -> operated ~items_alone:true c) (Hashtbl.copy s.mixed)
  end

(* What [v] may be is indexed by code that is not followed, with anything (`"%(key)s" % v`) *)
let indexed_by_any v = match v with
  | Top -> any_indexed ()
  | Of s -> S.iter (function Obj (c, _) -> operated ~items_alone:true c | _ -> ()) s

(* Any object of the program's may be indexed so, whatever leads to it *)
let all_indexed () =
  let s = s () in
  if not s.all_index then begin
    s.all_index <- true;
    for c = 0 to s.ncls - 1 do if s.classes.(c).made then operated ~items_alone:true c done
  end

let types_asked () =
  let s = s () in
  if not s.any_types then (s.any_types <- true; strangers_leave ())

(* ... what such a store may have put there under the name [n] *)
let named_later c n =
  let s = s () in
  let of_ c key = match ignore (get1 (key "*")); Hashtbl.find_opt s.stars c with
    | Some prefixes -> joins (List.filter_map (fun p -> if begins_with p n then Some (get (key p)) else None) prefixes)
    | None -> none in
  join (of_ c (fun p -> Field (c, 0, "*" ^ p)))
    (match of_ (-1) (fun p -> Wild ("*" ^ p)) with Of x when S.is_empty x -> none | v -> if List.exists in_any (cls_of c).mro || in_any c then v else none)

(* setattr(C, n, v): an attribute of the class, which its objects have too, and the classes below it *)
let class_star c prefix v =
  let s = s () in
  let known = Option.value (Hashtbl.find_opt s.class_stars c) ~default:[] in
  if not (List.mem prefix known) then (Hashtbl.replace s.class_stars c (prefix :: known); touch (Cattr (c, "*")));
  add (Cattr (c, "*" ^ prefix)) v;
  (* (what reads the name of what may be anything has it) *)
  leave v
let class_later c n =
  let s = s () in
  joins (List.concat_map (fun b ->
      ignore (get1 (Cattr (b, "*")));
      List.filter_map (fun p -> if begins_with p n then Some (get (Cattr (b, "*" ^ p))) else None) (Option.value (Hashtbl.find_opt s.class_stars b) ~default:[])) (cls_of c).mro)

(* -- what argparse's parse_args() gives ------------------------------------------------------

   An object that holds under each name what some add_argument() of the program says: `type`, `default`, `action`, `nargs`, `const`. Which parser it is of
   is not asked: a name holds what any of the program's parsers may put there, subcommands and groups too, and what the program stores there itself
   (Parsed). Where the program does something else to a parser or an action, every name holds anything (unparsed); what the parsers' text says of
   that is asked at the start (plain_parsers), what becomes of them at the end (parsers_astray). Numbers, texts, bools and None alone are told: a
   list that argparse makes is one of dynamic code's. *)
let unparsed ?(known = false) () =
  (* (an action that is not followed has what parse_args() fills; [known]: only a name or a value is not known) *)
  if not known then add (Parsed "=*") Top;
  if !why && empty (get (Parsed "*")) then prerr_endline (Printf.sprintf "flow: what argparse gives is not known (at %s)" (if (s ()).cur < 0 then "-" else Printf.sprintf "%s:%d" (Filename.basename (fn_of (s ()).cur).u.path) !at_line));
  add (Parsed "*") Top

let parsed n =
  let s = s () in
  ignore (get1 (Wild "*"));
  let later = match Hashtbl.find_opt s.stars (-1) with Some ps -> begins_so n ps | None -> false in
  if later || not (empty (get (Parsed "*"))) then Top else get (Parsed n)

(* A call of a parser's parse_args() and the like: what it gives is the object that it fills, its own where the program gives none *)
let parses n = List.mem n [ "parse_args"; "parse_known_args"; "parse_intermixed_args"; "parse_known_intermixed_args" ]

(* For the report (reach_lines) *)
let computes (ctx : ctx) (e : A.expr) (f : A.expr) v only prefixes =
  let s = s () in
  let k = ((fn_of ctx.f).u.display, (A.written e.loc).line, (match f.desc with A.Name n -> n | _ -> "")) in
  let _, classes, any = match Hashtbl.find_opt s.computed_at k with
    | Some x -> x
    | None -> let x = (prefixes, Hashtbl.create 2, ref []) in Hashtbl.replace s.computed_at k x; x in
  match v with Top -> if not (List.mem only !any) then any := only :: !any | Of x -> S.iter (function Obj (c, _) | Cls c -> Hashtbl.replace classes c () | _ -> ()) x

let named g n v =
  let s = s () in
  let names = Hashtbl.find s.spread g in
  if not (List.mem n names) then (Hashtbl.replace s.spread g (n :: names); touch (Names g));
  add (Named (g, n)) v;
  add ~by_name:true (Elem g) v

(* What is given to code that is not followed. What is no number, str and the like, nor a container of those (plain), may lead there to more than its set tells: an
   iterator, a container or an object to what may be anything, a function to what it gives. So one of those is enough for all
   that is in a place that holds anything to count as given (given_any); of a spread argument it is not known what it is *)
let goes ~star vs =
  if star || not (List.for_all (fun v -> plain v) vs) then given_any ();
  List.iter leave vs

let made_array ~star (args : A.expr list) pos kw =
  goes ~star (pos @ List.map snd kw);
  match args with
  | { A.desc = A.Constant (A.Str code); _ } :: _ when String.length code = 1 && not star ->
    if code = "f" || code = "d" then one (Arr true) else if String.contains "bBhHiIlLqQ" code.[0] then one (Arr false) else Top
  | _ -> Top

let is_rest g = Hashtbl.mem (s ()).rests (whole_site g)
