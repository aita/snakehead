(* SPDX-License-Identifier: MIT *)
(* The flow of types (Flow): the items of a container, the attributes of an object, and the calls of its methods. *)

open Flow_base
open Flow_places
open Flow_names
open Flow_std
module A = Syntax.Ast
module W = Syntax.Ast_walk

(* -- expressions --------------------------------------------------------------------------- *)

let rec every_expr f (e : A.expr) = f e; List.iter (every_expr f) (W.children e)
let rec every_stmt f (b : A.stmt list) = List.iter (fun (x : A.stmt) -> f x;
    match x.s with
    | A.FunctionDef d -> every_stmt f d.body
    | A.ClassDef c -> every_stmt f c.cbody
    | _ -> List.iter (every_stmt f) (W.blocks x)) b
let exprs_of (x : A.stmt) = match x.s with
  | A.FunctionDef d -> d.decorators @ Unreached.defaults d
  | A.ClassDef c -> c.bases @ List.map (fun (k : A.keyword) -> k.value) c.keywords @ c.cdecorators
  | A.Delete ts -> ts
  | _ -> W.own_exprs x
let exprs_in f (b : A.stmt list) = every_stmt (fun x -> List.iter (every_expr f) (exprs_of x)) b

let array_item floats = one (if floats then Float else Int)

let wild_read n =
  let s = s () in
  if not (Hashtbl.mem s.wild_read n) then begin
    Hashtbl.replace s.wild_read n ();
    if List.mem n named_makers then for c = 0 to s.ncls - 1 do named_open c done;
    List.iter (fun c -> Option.iter (fun k -> leave (get k)) (field_at c n)) (List.init s.ncls Fun.id);
    List.iter (fun k -> leave (place k).v) (Hashtbl.find_all s.named n);
    List.iter (fun m -> open_fn ~self:true m) (Hashtbl.find_all s.methods_named n)
  end

(* An object of any class is iterated: what its methods give may be anywhere *)
let iterated () =
  wild_read "__iter__"; wild_read "__next__"; any_indexed ()

(* What a call of the function gives *)
let ret m =
  let f = fn_of m in
  if f.is_async then Top
  else match f.ret_ann with
    | Prims p when f.gen && not f.ext -> join p (one (Iter (given_by f)))
    | As_given when f.gen && not f.ext -> one (Iter (given_by f))
    | Prims p -> if f.ext then p else join p (get (Ret m))
    | As_given when not f.ext -> get (Ret m)
    | Of_param when not (f.ext || f.gen) -> in_param (get (Ret m))
    | _ -> Top

(* How the class [c]'s objects answer the name [n]: what the classes of its order define, the nearest first *)
let static_binding c n =
  ignore (get (Shape c));
  let rec go = function
    | [] -> None
    | b :: r -> (match Hashtbl.find_all (cls_of b).methods n with [] -> if nested b n <> None then None else go r | ms -> Some ms) in
  go (cls_of c).mro

let rec items v = joins (List.map (function
    | Lst g | St g | Iter g | Tups g -> get (Elem g)
    | Dct g -> get (Dkey g)
    | Tup (g, n) -> joins (List.init n (fun i -> get (Item (g, i))))
    | Str -> one Str
    | Bytes | Barr | Range -> one Int
    | Arr floats -> array_item floats
    | Cls c when (cls_of c).enum -> one (Obj (c, 0))
    | Obj _ as a when is_named a -> items (one (as_list a))
    | Obj (c, x) as a when as_list a <> a -> get (Elem (own_items c x))
    | Obj (c, x) as a ->
      (match own_method c x "__iter__" [ one a ] with
       | Some r -> nexts r
       | None ->
         if ((cls_of c).outside || (cls_of c).action) then Top
         else (Hashtbl.replace (s ()).gone_through c (); match own_method c x "__getitem__" [ one a; one Int ] with Some r -> r | None -> none))
    | Std (m, c) -> (match std_member ~called:true m c "__iter__" with Top -> Top | r -> nexts r)
    | _ -> none) (atoms v))
  |> fun r -> if v = Top then (iterated (); Top) else r

(* What next() gives of a value: of an object, what its __next__ does *)
and nexts v = if v = Top then (iterated (); Top) else joins (List.map (function
    | Iter g -> get (Elem g)
    | Std (m, c) -> std_member ~called:true m c "__next__"
    | Obj (c, x) as a -> Option.value (own_method c x "__next__" [ one a ]) ~default:none
    | _ -> Top) (atoms v))

(* The special method [n] of the class [c], called by the runtime for an object of it; none where no class of its order
   has one. One that is no plain method, or of a class that is not followed, is anything *)
and own_method c x n (args : v list) : v option =
  let unknown () = List.iter leave args; Some Top in
  if (cls_of c).opaque then unknown ()
  else match static_binding c n with
    | Some ms when List.for_all (fun m -> (fn_of m).kind = Plain) ms -> Some (joins (List.map (fun m -> call_fn (inst m x) args [] ~star:false) ms))
    | Some _ -> unknown ()
    | None ->
      if List.exists (fun b -> Hashtbl.mem (cls_of b).binds n || nested b n <> None) (cls_of c).mro then unknown ()
      else if List.mem n order_methods && List.exists (fun b -> let k = cls_of b in Hashtbl.mem Total_ordering.marked (k.cu.cname, k.cdef.cname)) (cls_of c).mro then
        (* (functools.total_ordering makes it: it asks the first that the class has, and gives that or a bool) *)
        Option.bind (List.find_opt (fun m -> static_binding c m <> None) order_methods) (fun m -> Option.map (fun r -> join r (one Bool)) (own_method c x m args))
      else None

(* A call of the function [id]: its parameters take the arguments, by place and by name; one that is not
   given takes its default. [star]: the call spreads a sequence or a dict, so any parameter may take anything.
   [way]: the place of a call that is written in the program, with the tuple that it spreads, if it does (call). Such a call
   with more arguments than the function takes, or without one that it needs, is a TypeError and runs nothing: of the functions and
   the tuples that meet in a call `f( *args)`, only those that fit are followed *)
and call_fn ?way ?(noted = false) id (pos : v list) (kw : (string * v) list) ~star =
  let f = fn_of id in
  if f.ext && f.u.std && f.u.py = "copy" then ((s ()).copied <- true; if f.name = "deepcopy" then ((s ()).deep_copies <- true; List.iter (given_to deep_copied) (pos @ List.map snd kw)); if f.name = "replace" then any_replaced ());
  let copyable = function Top -> false | Of x -> S.for_all (function Bound _ | Bound_cls _ | Iter _ -> false | _ -> true) x in
  match pos with
  (* (a copy holds what the thing itself holds: the same place) *)
  | x :: memo when f.ext && f.u.std && f.u.py = "copy" && (f.name = "copy" || f.name = "deepcopy") && kw = [] && not star
                   && (s ()).copies_plainly && copyable x -> List.iter leave memo; x
  | _ ->
  let a = args_of f in
  let ps = params a in
  let given = List.length pos and own = List.length ps in
  let needed i (p : A.arg) = i >= given && i < own - List.length a.defaults && not (List.mem_assoc p.name kw) in
  if way <> None && not (star || f.ext) && (given > own && a.vararg = None || List.exists Fun.id (List.mapi needed ps)) then none
  else begin
  if f.ext then (if f.u.std && not noted then List.iter (given_to f.u.py) (pos @ List.map snd kw); goes ~star (pos @ List.map snd kw));
  (* (the tuple that `*args` is, of each place that calls the function: what else the call gives is kept beside it) *)
  let gathered = match a.vararg with
    | Some { annotation = None; _ } when not (star || f.ext) -> Some (site ~ictx:f.ictx f.u f.loc (match way with Some w -> - 2 - w | None -> - 1))
    | _ -> None in
  let give id n v = give id n v; Option.iter (fun g -> add (Paired (g, n)) v) gathered in
  let default (p : A.arg) = match List.assoc_opt p.name kw with
    | Some x -> give id p.name x
    | None -> give id p.name (get (Default (f.orig, p.name))) in
  let rec bind (ps : A.arg list) pos =
    match ps, pos with
    | p :: ps, x :: pos -> give id p.name x; bind ps pos
    | [], rest ->
      (match gathered, a.vararg with
       | Some g, Some x -> List.iteri (fun i v -> add (Item (g, i)) v) rest; add (Var (id, x.name)) (one (Tup (g, List.length rest)))
       | _ -> List.iter leave rest)
    | ps, [] ->
      List.iter default ps;
      (match gathered, a.vararg with Some g, Some x -> add (Var (id, x.name)) (one (Tup (g, 0))) | _ -> ()) in
  bind ps pos;
  List.iter default a.kwonlyargs;
  let known = List.map (fun (p : A.arg) -> p.name) (ps @ a.kwonlyargs) in
  (match a.kwarg with
   | Some x when not (star || f.ext || x.annotation <> None) ->
     let g = keywords f in
     add (Var (id, x.name)) (one (Dct g));
     let taken = List.map (fun (p : A.arg) -> p.name) (a.args @ a.kwonlyargs) in
     List.iter (fun (n, v) -> if not (List.mem n taken) then named g n v) kw
   | _ ->
     List.iter (fun (n, x) -> if not (List.mem n known) then leave x) kw;
     List.iter (fun (x : A.arg) -> add (Var (id, x.name)) Top) (Option.to_list a.kwarg));
  if gathered = None then List.iter (fun (x : A.arg) -> add (Var (id, x.name)) Top) (Option.to_list a.vararg);
  if star then List.iter (fun (p : A.arg) -> give id p.name Top) (ps @ a.kwonlyargs);
  reach id;
  (* (the hint says a float, and dynamic code has another form of it, whose result takes the type of the data: the mean of
     [1, 2, 3] is 2; Check_generics.result_by_values) *)
  if f.ext && f.u.std && f.u.py = "statistics" && List.mem f.name (Option.value (List.assoc_opt f.u.py Syntax.Twins.names) ~default:[]) then
    (match pos, kw with
     | [ x ], [] when not star && f.name <> "harmonic_mean" && (match items x with Of y -> S.for_all (fun a -> a = Float) y | Top -> false) -> ret id
     | _ -> Top)
  else ret id
  end

(* What goes through an object of the class [c], which has no __iter__, asks its __getitem__ for 0, 1, 2 and so on *)
let by_index c =
  let k = cls_of c in
  if not (k.opaque || k.outside) && static_binding c "__iter__" = None then
    (Hashtbl.replace (s ()).gone_through c (); Option.iter leave (own_method c 0 "__getitem__" [ one (Obj (c, 0)); one Int ]))

(* A built-in goes through [v], and what the items are is not asked: `x in v`, any(v) *)
let walked v = match v with
  | Top -> iterated ()
  | Of s -> S.iter (function Obj (c, _) as a when as_list a = a -> by_index c | _ -> ()) s

(* What the classes of [c]'s order hold as the attribute [n]: those down to the first whose body binds it *)
let class_values ~through c n =
  let rec upto = function
    | [] -> []
    | b :: r -> if (Hashtbl.mem (cls_of b).binds n || nested b n <> None) && not (Hashtbl.mem (s ()).deleted n) then [ b ] else b :: upto r in
  joins (List.map (fun b ->
      let v = join (get (Cattr (b, n))) (match nested b n with Some k -> get k | None -> none) in
      match through with
      | None -> v
      | Some (o, x) -> (match v with Top -> Top | Of s -> Of (S.map (function Fn f when (fn_of f).cls = None -> Bound (o, x, f) | a -> a) s)))
      (upto (cls_of c).mro))

(* What an Enum gives its members, where the class's body says it: a name is a str, the values' type is that of the constants *)
let enum_gives (k : cls) n =
  match n with
  | "name" | "_name_" -> Some Str
  | "value" -> Option.map (function `Int -> Int | `Float -> Float | `Str -> Str) (List.find_map (fun b -> Enum_twins.value_kind (cls_of b).cdef) k.mro)
  | _ -> None
(* (whether nothing stores an attribute of the name) *)
let empty_named n = Hashtbl.find_all (s ()).named n <> [] && not (List.for_all (fun k -> empty (get k)) (Hashtbl.find_all (s ()).named n))

(* A name that an object or a class answers in a way that is not followed: a special name that no class of
   its order binds, or one that a built-in exception has *)
let not_followed (k : cls) n =
  ignore (get (Shape k.cid));
  let bound () = List.exists (fun b -> Hashtbl.mem (cls_of b).binds n) k.mro in
  (special n || (k.outside && (k.enum || List.mem n exception_names))) && not (bound ())
  || k.action && List.mem n action_names

(* An object of the NamedTuple [c] is made of what the iterable [v] gives *)
let named_from c v =
  let g = own_items c 0 in
  Option.iter (fun fs ->
      let n = List.length fs in
      List.iteri (fun i _ -> add (Item (g, i)) (match as_tuples v with
          | Of x when S.for_all (function Tup (h, m) -> m = n && not (is_rest h) | _ -> false) x -> joins (List.map (function Tup (h, _) -> get (Item (h, i)) | _ -> none) (S.elements x))
          | v -> items v)) fs) (named_fields c);
  made c; one (Obj (c, 0))
(* ... of these arguments, over [before] where it is a _replace() *)
let named_made ?(replaced = false) c (pos : v list) kw ~star =
  let fs = Option.get (named_fields c) and g = own_items c 0 in
  if star || replaced && pos <> [] then (named_open c; goes ~star (pos @ List.map snd kw))
  else begin
    List.iteri (fun i f -> match List.nth_opt pos i, List.assoc_opt f kw with
        | Some v, _ | None, Some v -> add (Item (g, i)) v
        | None, None -> if not replaced then add (Item (g, i)) (class_values ~through:None c f)) fs;
    (* (one that is no field: a TypeError) *)
    List.iter (fun (k, v) -> if not (List.mem k fs) then leave v) kw
  end;
  made c; one (Obj (c, 0))

let attribute v n =
  if v = Top then (if n = "__class__" then types_asked (); wild_read n; Top)
  else joins (List.map (fun a -> match a with
      | Obj (c, x) ->
        let k = cls_of c in
        if k.opaque then (wild_read n; Top)
        else if field_at c n <> None then get (Option.get (field_at c n))
        else if named_fields c <> None && List.mem n named_own then (if List.mem n named_makers then named_open c; items_leave (own_items c 0); Top)
        else begin
          let found = match static_binding c n with
            | Some ms -> joins (List.map (fun m -> let f = fn_of m in match f.kind with
                | Getter -> call_fn (inst m x) [ one a ] [] ~star:false
                | Plain | Setter -> one (Bound (c, x, m))
                | Static -> one (Fn m)
                | Class_method -> one (Bound_cls (c, m))) ms)
            | None -> none in
          let r = joins [ found; get (Field (c, x, n)); get (Wild n); named_later c n; class_later c n; class_values ~through:(Some (c, x)) c n ] in
          (* (a list's method as a value) *)
          if k.below_list && (List.mem n list_names || special n && empty r) then (leave_atom a; Top) else
          (match if k.enum && empty r && not (empty_named "_value_") then enum_gives k n else None with
           | Some a -> one a
           | None -> if not_followed k n then (leave r; Top) else r)
        end
      | Cls c ->
        let k = cls_of c in
        if k.opaque then (wild_read n; Top)
        else if field_at c n <> None || named_fields c <> None && List.mem n named_own then (if List.mem n named_makers then named_open c; Top)
        else begin
          let found = match static_binding c n with
            | Some ms -> joins (List.map (fun m -> let f = fn_of m in match f.kind with
                | Class_method -> one (Bound_cls (c, m))
                | Getter | Setter -> Top
                | Plain | Static -> one (Fn m)) ms)
            | None -> none in
          let slot = List.exists (fun b -> let b = (cls_of b).cdef in match slots b with Some l -> List.mem n l | None -> false) k.mro in
          let found = if slot then Top else found in
          let r = joins [ found; get (Wild n); class_later c n; (if k.any_makes then named_later c n else none); class_values ~through:None c n ] in
          if not_followed k n then (leave r; Top) else r
        end
      | None_ when not (special n) -> none   (* (an AttributeError) *)
      | Std (m, c) ->
        (match (match get (Wild n) with
             | Of w when S.is_empty w ->
               if (m, c) = ("argparse", "Namespace") && not (special n) then parsed n
               else if m = "argparse" && parses n then one (Meth (Std (m, c), n))
               else std_member ~called:false m c n
             | _ -> Top) with
         | Top -> if not (List.mem (m, c) only_holds) then put_out m; Top
         | v -> v)
      | Fn _ | Bound _ | Bound_cls _ when n = "__name__" || n = "__qualname__" -> one Str   (* (that nothing but a str is stored into) *)
      | (Lst _ | Dct _ | St _ | Str | Bytes) as a when not (special n) -> one (Meth (a, n))
      | a -> leave_atom a; Top   (* (a method of a built-in type as a value: it may change a list as it is called) *)) (atoms v))

(* -- names that are computed: setattr(o, n, v), getattr(o, n), vars(o) --

   Of an object of a known class, any attribute of that class's objects. Of what may be anything, of each class of which an object
   is where it is not followed, or comes there later (read_computed): the others' are followed, so that none of them is there. *)

(* The class of the program that the expression [e] is surely an object of, or of one below it, though what it holds is not followed: a parameter with
   the class as its hint, which the program checks, a method's own object, a local that is made once, by a call of the class *)
let class_of_object (ctx : ctx) (e : A.expr) : string option =
  let s = s () in
  (* (not a Protocol, which an object of any class may be: its bases say it) *)
  let of_program ?(made = false) u (h : A.expr) = match h.desc with
    | A.Name n | A.Constant (A.Str n) -> (match global u n 0 with
        | Place (Glob (m, x)) -> (match Hashtbl.find_opt s.by_cname m with
            | Some v when not v.std ->
              let same (d : A.expr) = transparent d || (match d.desc with
                  | A.Name ("dataclass" | "total_ordering") | A.Call ({ desc = A.Name "dataclass"; _ }, _, _) -> true | _ -> false) in
              let protocol (b : A.expr) = W.exists_expr (fun (e : A.expr) -> match e.desc with A.Name "Protocol" | A.Attribute (_, "Protocol") -> true | _ -> false) b in
              let one = List.filter_map (fun (st : A.stmt) -> match st.s with A.ClassDef k when k.cname = x -> Some k | _ -> None) v.ast.body in
              (match one with
               | [ k ] when not (List.exists protocol k.bases) && (not made || List.for_all same k.cdecorators) -> Some (Syntax.Nested.own_name x)
               | _ -> None)
            | _ -> None)
        | _ -> None)
    | _ -> None in
  match e.desc with
  | A.Name n -> (match resolve ctx n with
      | Place (Var (id, n)) ->
        let f = fn_of id in
        (match f.body with
         | Def d when fixed id n ->
           (match List.find_opt (fun (x : A.arg) -> x.name = n) (params d.fargs @ d.fargs.kwonlyargs), f.cls with
            | Some { annotation = Some h; _ }, _ -> of_program f.u h
            | Some x, Some c when (f.kind = Plain || f.kind = Getter || f.kind = Setter) && (match params d.fargs with p :: _ -> p == x | [] -> false) ->
              Some (Syntax.Nested.own_name (cls_of c).cdef.cname)
            | _ -> None)
         | Def d when not (Hashtbl.mem (rebound f.orig) n) && not (List.exists (fun (x : A.arg) -> x.name = n) (all_params d.fargs)) ->
           let given = ref [] and others = ref false in
           every_stmt (fun x -> match x.s with
               | A.Assign ([ { desc = A.Name m; _ } ], { desc = A.Call (c, _, _); _ }) when m = n -> given := c :: !given
               | _ -> if Hashtbl.mem (binds [ { x with s = (match x.s with
                   | A.FunctionDef d -> A.FunctionDef { d with body = [] }
                   | A.If (c, _, _) -> A.If (c, [], []) | A.For (t, i, _, _) -> A.For (t, i, [], []) | A.While (c, _, _) -> A.While (c, [], [])
                   | A.With (i, _) -> A.With (i, [])
                   | A.Try (_, hs, _, _) -> A.Try ([], List.map (fun (h : A.handler) -> { h with hbody = [] }) hs, [], [])
                   | s -> s) } ]) n then others := true) d.body;
           (match !given with
            (* (what the class gives is its object: no __new__, and no decorator that gives another thing) *)
            | [ ({ desc = A.Name _; _ } as c) ] when not !others && not (Hashtbl.mem s.methods_named "__new__") -> of_program ~made:true f.u c
            | _ -> None)
         | _ -> None)
      | _ -> None)
  | _ -> None

(* ... "" where that is not known, of what [e] gives, [v] *)
let surely (ctx : ctx) (e : A.expr) v = if v = Top then Option.value (class_of_object ctx e) ~default:"" else ""

(* An attribute of the name [n] may be taken away: what a class above has under it may show again *)
let deletes n =
  if not (Hashtbl.mem (s ()).deleted n) then begin
    Hashtbl.replace (s ()).deleted n ();
    List.iter touch (Hashtbl.find_all (s ()).named n)
  end
let fresh_list (ctx : ctx) (e : A.expr) v = let g = site (fn_of ctx.f).u e.loc 0 in add (Elem g) v; one (Lst g)

(* globals() of the module [u]: each of its variables goes where it is not followed *)
let all_globals (u : unit_in) =
  let s = s () in
  if not (Hashtbl.mem s.globals_out u.cname) then begin
    Hashtbl.replace s.globals_out u.cname ();
    List.iter leave (Hashtbl.fold (fun k (p : place) l -> match k with Glob (m, _) when m = u.cname -> p.v :: l | _ -> l) s.places [])
  end

(* vars(o), o.__dict__ *)
let dict_of (ctx : ctx) (e : A.expr) (o : A.expr) (v : v) =
  let s = s () in
  let only = surely ctx o v in
  computes ctx e { e with desc = A.Name "vars" } v only [ "" ];
  match v with
  | Top -> if not (List.mem only s.only_dicts) then (s.only_dicts <- only :: s.only_dicts; all_computed ())
  | Of l -> S.iter (function
      | Obj (c, _) -> ignore (get (Shape c)); dict_read c
      | Std ("argparse", "Namespace") as a -> if not (Hashtbl.mem only_read ((fn_of ctx.f).u.cname, e.loc)) then (unparsed ~known:true (); leave_atom a)
      (* (which nothing stores into) *)
      | Cls c when not (cls_of c).opaque ->
        ignore (get (Shape c));
        Hashtbl.replace s.named_reads c ();
        leave_atom (Cls c);
        Hashtbl.iter (fun n () -> dict_shows c n) (cls_of c).binds
      | a -> leave_atom a) l

(* A mapping, an iterable (of pairs, or for a Counter of what it counts) and keywords put into the dict of the place [g] *)
let put_into g ~counts pos kw =
  if counts then add (Elem g) (one Int);
  List.iter (fun v -> match v with
      | Top -> leave v; add (Dkey g) Top; add (Elem g) Top
      | Of x -> S.iter (function
          | Dct h -> add (Dkey g) (get (Dkey h)); add (Elem g) (get (Elem h))
          | None_ -> ()
          | Obj _ | Cls _ as a -> leave_atom a; add (Dkey g) Top; add (Elem g) Top
          | a when counts -> add (Dkey g) (items (one a))
          | a -> (match items (one a) with
              | Of y when S.for_all (function Tup (_, 2) -> true | _ -> false) y ->
                S.iter (function Tup (t, _) -> add (Dkey g) (get (Item (t, 0))); add (Elem g) (get (Item (t, 1))) | _ -> ()) y
              | y -> leave y; add (Dkey g) Top; add (Elem g) Top)) x) pos;
  List.iter (fun (_, v) -> add (Dkey g) (one Str); add (Elem g) v) kw

(* The list that `*args` of a target makes, where nothing sees it but calls that spread it, `f( *args)`: it is taken as the tuple
   of the items it was made of, each with its own type. (No hint and no proof is of it: only_spread's callers) *)
let only_spread (ctx : ctx) (y : A.expr) =
  match y.desc with
  | A.Name n when bound_once ctx n ->
    let f = fn_of ctx.f in
    let body = match f.body with Def d -> d.body | Module b -> b | Lam _ -> [] in
    let ok = ref true in
    let rec expr (e : A.expr) = match e.desc with
      | A.Name m when m = n && e.loc <> y.loc -> ok := false
      | A.Call (g, args, kws) ->
        expr g;
        List.iter (fun (x : A.expr) -> match x.desc with A.Starred { desc = A.Name m; _ } when m = n -> () | _ -> expr x) args;
        List.iter (fun (k : A.keyword) -> expr k.value) kws
      | A.Lambda (a, _) when own a -> List.iter expr (a.defaults @ List.filter_map Fun.id a.kw_defaults)
      | _ -> List.iter expr (W.children e)
    (* (a function's own name of the same text is another) *)
    and own a = List.exists (fun (x : A.arg) -> x.name = n) (all_params a) in
    let rec stmt (x : A.stmt) =
      List.iter expr (exprs_of x);
      match x.s with
      | A.FunctionDef d -> if not (own d.fargs || Hashtbl.mem (binds d.body) n && not (List.mem_assoc n (W.global_decls d.body))) then List.iter stmt d.body
      | A.ClassDef c -> List.iter stmt c.cbody
      | _ -> List.iter (List.iter stmt) (W.blocks x) in
    List.iter stmt body;
    !ok && (match f.body with
        | Module _ ->
          Hashtbl.fold (fun _ (u : unit_in) ok -> ok && (u.std || begin
              let ok = ref true in
              let rec expr (e : A.expr) = (match e.desc with A.Attribute (_, m) when m = n -> ok := false | _ -> ()); List.iter expr (W.children e) in
              every_stmt (fun (x : A.stmt) ->
                  List.iter expr (exprs_of x);
                  match x.s with A.ImportFrom (_, l, _) when u.cname <> f.u.cname && List.exists (fun (a : A.alias) -> a.aname = n || a.aname = "*") l -> ok := false | _ -> ()) u.ast.body;
              !ok end)) (s ()).by_cname true
        | _ -> true)
  | _ -> false
