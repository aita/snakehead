(* SPDX-License-Identifier: MIT *)
(* The flow of types over the whole program (docs/design/flow-types.md).

   For every place of a program (a parameter, a local, a result, a field by its object's own class, a module variable,
   a class attribute, the elements of a list, dict, set or tuple by the place that makes it) the set of what it can
   hold as the program runs: the least sets that the program's assignments, calls, stores and returns allow, found
   without regard to the order of the definitions. Only what a call reaches is looked at.

   A set is an upper bound, so every way a value can come to a place is followed, or the place is [Top]: anything.
   What goes into a [Top] place, or into code that is not followed, has left: a function among it may be called with
   anything from then on, a container be given anything (leave).

   The sets are written as hints where the type inference would be asked (Infer): the checker stays the judge, and a
   hint that it does not take is left out of the next load (reject).

   This file has the hints and the answers for the other passes. The sets are found by Flow_base, Flow_places,
   Flow_names, Flow_std, Flow_attributes, Flow_expr, Flow_stmt and Flow_solve, each of which uses only those before
   it. *)

open Flow_base
open Flow_places
open Flow_names
open Flow_std
open Flow_attributes
open Flow_stmt
open Flow_solve
module A = Syntax.Ast
module W = Syntax.Ast_walk

let () = new_named := (fun () -> match Hashtbl.find_opt (s ()).places (Wild "*") with Some p -> Hashtbl.iter (fun id () -> enqueue id) p.readers | None -> ())

let () = annotation_of := (fun ?(ext = false) u e -> annotation ~ext u e)

let () = shown_atom := type_name

(* -- the hints (docs/design/flow-types.md, 4) ------------------------------------------------ *)

(* The present inference runs as it did. When it is done, each name that it left an Any and for which the sets
   give one type is tried with that type as its hint, in one more load of the program: the names that the checker
   takes so stay, the others are Anys again (Front.load_program). The sets are of the program as it is written, so
   they are found once, on the trees of the first load, and hold for every load after it. *)

type fn_hint = { fu : string; floc : A.loc; params : (A.loc * string) list; ret : string option }
type var_hint = { vu : string; vloc : A.loc; target : string; hint : string }

(* Whether the program's sets are there: found in its first load, where it is seen whole and computes no name *)
let solved = ref false
(* (or found to be none that can be followed: Unreached.Open) *)
let open_ = ref false
(* A program whose first load ends before the solver has its turn (a name that only dynamic code has, a decorator without hints) is loaded once
   more for the solver alone: its modules are dynamic code's, which have those names, and their trees are as the program is written, without what
   Dynamic.module_ makes of them for the checker. The load ends when the solver is done or where it cannot go on (Front.load_program).
   [own_load]: this is that load; [had_turn]: it was made, or a load came so far and the program is not seen whole. Lifetime: a program *)
let own_load = ref false
let had_turn = ref false
(* SNAKEHEAD_FLOW_LATE=1, for the tests: so for every program, whose sets may then hold no less than what its runs show *)
let always_late = Sys.getenv_opt "SNAKEHEAD_FLOW_LATE" = Some "1"
(* The names tried without their Any in this load *)
let live : (Anys.key, unit) Hashtbl.t = Hashtbl.create 64
(* The names whose hint the checker did not take: Anys, as they were *)
let rejected : (Anys.key, unit) Hashtbl.t = Hashtbl.create 16
(* The names that keep their hint, the loads it took to try them, and the solver's time: SNAKEHEAD_FLOW_STATS=1 *)
let loads = ref 0
(* The solver comes first (docs/design/flow-types.md, 9; SNAKEHEAD_FLOW_FIRST=0: after the inference). Its types are the hints of the first
   load, for every name that it has one type for, and the inference finds what is left; a name whose hint the
   checker does not take loses it in the next load. [all_names]: while the loads of that order go on, [live] is
   every name that has its hint in the load *)
(* ([gave_up]: the program is loaded in the present order after all, as the turned one ended with every name of a
   module an Any) *)
let gave_up = ref false
(* SNAKEHEAD_FLOW_WAVES: how many loads may take hints away before the present order is taken after all *)
let waves = match Option.bind (Sys.getenv_opt "SNAKEHEAD_FLOW_WAVES") int_of_string_opt with Some n -> n | None -> 1000
let first () = Sys.getenv_opt "SNAKEHEAD_FLOW_FIRST" <> Some "0" && not !gave_up
let all_names = ref false
(* (every load of the program, whichever asked for it: SNAKEHEAD_FLOW_STATS=1) *)
let every_load = ref 0
(* (names that lost their hint because an Any reached them, not for an error about it: tried again at the end) *)
let postponed : (Anys.key, unit) Hashtbl.t = Hashtbl.create 16

(* What the object of the attribute or method call at [loc] of the module [cname] can be, as CPython names the
   types ("int", "NoneType", a class by its name): for the passes that test an Any's class where it is used. None:
   anything, or the place is not reached, or the program is not solved. *)
let receiver cname (loc : A.loc) : string list option =
  match !full_state with
  | None -> None
  | Some s -> (match Hashtbl.find_opt s.receivers (cname, loc) with
      | Some (Of x) when not (S.is_empty x) ->
        let hints = !st in
        st := !full_state;
        let names = List.sort_uniq compare (List.map type_name (S.elements x)) in
        st := hints;
        Some names
      | _ -> None)

(* ... the classes of the program among them, each by its module and its name: None where the object may be
   anything, or an object of a class that has no such name (one inside a function, one that is not followed) *)
let receiver_classes cname (loc : A.loc) : (string * string) list option =
  match !full_state with
  | None -> None
  | Some s -> (match Hashtbl.find_opt s.receivers (cname, loc) with
      | Some (Of x) ->
        let cs = List.sort_uniq compare (List.filter_map (function Obj (c, _) -> Some c | _ -> None) (S.elements x)) in
        let ks = List.map (fun c -> s.classes.(c)) cs in
        if ks = [] || List.exists (fun (k : cls) -> k.opaque || not k.top || String.contains k.cdef.cname '.') ks then None
        else Some (List.map (fun (k : cls) -> (k.cu.cname, k.cdef.cname)) ks)
      | _ -> None)

(* The classes that the hints of a module name and that it does not import, by its path: imported for the types alone (Anys.ask_import)
   when such a hint is written ([hints]) *)
let foreign : (string, string * string) Hashtbl.t = Hashtbl.create 8

let reset_hook : (unit -> unit) ref = ref ignore
let reset () = solved := false; open_ := false; why_open := None; Hashtbl.reset foreign; Hashtbl.reset array_imports; Hashtbl.reset collection_imports; st := None; plain_state := None; full_state := None; Hashtbl.reset live; Hashtbl.reset rejected; Hashtbl.reset postponed; loads := 0; !reset_hook ()

(* The rounds of tries at the end of the loads (Front.typed_more: the names that are Anys and have a type here are checked without their Any)
   after the first, SNAKEHEAD_FLOW_ROUNDS; -1: not the first either. They are what types a function called by name out of a table (tests/table_calls_test.py), and
   what the rounds past the second typed ran no faster (docs/design/flow-types.md, 4) *)
let rounds = match Option.bind (Sys.getenv_opt "SNAKEHEAD_FLOW_ROUNDS") int_of_string_opt with Some n -> n | None -> 1

(* SNAKEHEAD_FLOW=off: without the pass *)
let off () = Sys.getenv_opt "SNAKEHEAD_FLOW" = Some "off"

let plain_hint : (Anys.key -> bool) ref = ref (fun _ -> false)
let () =
  Anys.flow_plain := (fun k -> !plain_hint k);
  Anys.flow_live := (fun k -> Hashtbl.mem live k);
  (* (the names tried that are among those an error is about, or whose value goes to one of them as it is) *)
  Anys.flow_blame := (fun steps ->
      if Hashtbl.length live = 0 then []
      else
        (* (of the first step that is about any of them) *)
        List.fold_left (fun found about ->
            if found <> [] || about = [] then found
            else begin
              let hit = Hashtbl.create 16 in
              List.iter (fun k -> Hashtbl.replace hit k ()) about;
              Hashtbl.fold (fun h () acc ->
                  let seen = Hashtbl.create 8 in
                  let rec reaches k = Hashtbl.mem hit k || (not (Hashtbl.mem seen k) && (Hashtbl.replace seen k (); List.exists reaches (!Anys.goes_to k))) in
                  if reaches h then h :: acc else acc) live []
            end) [] steps)

(* The name in the module [u] of a class of a module's top: its own, or the one an import gives it *)
let class_name (u : unit_in) c =
  let k = cls_of c in
  if not k.top || k.opaque || String.contains k.cdef.cname '.' then None
  else if k.cu.cname = u.cname then Some k.cdef.cname
  else match List.find_map (fun (n, (m, x)) -> if m = k.cu.py && x = k.cdef.cname && not (String.contains n '.') then Some n else None) u.imports with
    | None when not k.cu.std && not u.std && not k.cu.root && (Hashtbl.mem Types.marked_mods u.cname || Hashtbl.mem Types.mixed_mods u.cname) ->
      let from = (k.cu.py, k.cdef.cname) in
      if not (List.mem from (Hashtbl.find_all foreign u.path)) then Hashtbl.add foreign u.path from;
      Some (Anys.type_name from)
    | n -> n

(* The functions that meet in one place are a group, with one signature *)
let groups : (int, int) Hashtbl.t = Hashtbl.create 64
let rec group id = match Hashtbl.find_opt groups id with Some p when p <> id -> let r = group p in Hashtbl.replace groups id r; r | _ -> id
let members : (int, int list) Hashtbl.t = Hashtbl.create 64
let tabled : (int, unit) Hashtbl.t = Hashtbl.create 16   (* the groups of which a function is in a tuple, beside what it is called with *)
let held_in : (int, unit_in) Hashtbl.t = Hashtbl.create 16   (* the modules whose names hold a function of the group *)
let fn_of_atom = function Fn f | Bound (_, _, f) | Bound_cls (_, f) -> Some f | _ -> None

let forget_signatures : (unit -> unit) ref = ref ignore
let find_groups () =
  let s = s () in
  Hashtbl.reset groups; Hashtbl.reset members; !forget_signatures ();
  Hashtbl.iter (fun _ (p : place) ->
      match List.filter_map fn_of_atom (atoms p.v) with
      | f :: rest -> List.iter (fun g -> let a = group f and b = group g in if a <> b then Hashtbl.replace groups a b) rest
      | [] -> ()) s.places;
  Hashtbl.reset tabled; Hashtbl.reset held_in;
  Hashtbl.iter (fun k (p : place) ->
      let u = match k with
        | Var (id, _) | Ret id -> Some (fn_of id).u
        | Field (c, _, _) | Cattr (c, _) -> Some (cls_of c).cu
        | Glob (m, _) -> Hashtbl.find_opt s.by_cname m
        | _ -> None in
      Option.iter (fun (u : unit_in) -> List.iter (fun f ->
          let g = group f in
          if not u.std && not (List.memq u (Hashtbl.find_all held_in g)) then Hashtbl.add held_in g u) (List.filter_map fn_of_atom (atoms p.v))) u) s.places;
  Hashtbl.iter (fun k (p : place) -> match k with
      | Item _ -> List.iter (fun f -> Hashtbl.replace tabled (group f) ()) (List.filter_map fn_of_atom (atoms p.v))
      | _ -> ()) s.places;
  for id = 0 to s.nfns - 1 do
    if s.fns.(id).as_value && s.fns.(id).orig = id then Hashtbl.replace members (group id) (id :: Option.value (Hashtbl.find_opt members (group id)) ~default:[])
  done

(* A function's parameters as a caller of its value gives them: not the object of a method *)
let own_params id =
  let f = fn_of id in
  let ps = params (args_of f) in
  if f.cls <> None && f.kind <> Static then (match ps with _ :: r -> r | [] -> []) else ps

(* Whether the functions of a group can have one signature: as many parameters, all by place and without a default. (A lambda, which
   has no hints of its own, takes the types that are expected where it is given) *)
let plain_group g =
  let ms = Option.value (Hashtbl.find_opt members g) ~default:[] in
  let shape id =
    let f = fn_of id and a = args_of (fn_of id) in
    if a.vararg <> None || a.kwarg <> None || a.kwonlyargs <> [] || a.defaults <> [] || f.gen || f.ext || f.opened || f.u.std
       || (match f.body with Module _ -> true | Def _ | Lam _ -> false) || (match f.cls with Some c -> (cls_of c).opaque | None -> false) then None
    else Some (List.length (own_params id)) in
  match List.map shape ms with
  | Some n :: rest when List.for_all (fun x -> x = Some n) rest -> Some (n, ms)
  | _ -> None

(* Whether the functions of a group have a signature that a hint can say (below) *)
let signed : (int -> bool) ref = ref (fun _ -> true)

(* The set of the [i]-th parameter of the function, or of its result ([i] < 0): over its group, if it is used as a value *)
let slot_set id i =
  let one_ id = if i < 0 then (place (Ret id)).v else match List.nth_opt (own_params id) i with Some (x : A.arg) -> (place (Var (id, x.name))).v | None -> Top in
  if not (fn_of id).as_value then one_ id
  else begin
    let g = group id in
    match plain_group g with
    (* (where a module that holds them cannot write the type, a class of the main module in it, what is called there is an Any) *)
    | Some _ when not (Hashtbl.mem tabled g) && not (!signed g)
           && List.exists (fun m -> match (fn_of m).body with Lam _ -> true | _ -> false) (Option.value (Hashtbl.find_opt members g) ~default:[]) -> Top
    | Some (_, ms) when !signed g || not (Hashtbl.mem tabled g) -> List.fold_left (fun acc m -> union acc (one_ m)) none ms
    (* (no Callable holds the functions of a table: each is an Any there, and converts what it is called with to its own types. All that
       calls it was seen, or it was opened) *)
    | _ when Hashtbl.mem tabled g -> one_ id
    | _ -> Top
  end

(* Whether the default of the parameter is of a type that the parameter's set has not: then no call takes it *)
let unfit_default id n =
  let f = fn_of id in
  match Hashtbl.find_opt (s ()).places (Default (f.orig, n)) with
  | Some { v = Of d; _ } -> (match (place (Var (id, n))).v with Of x -> not (S.subset d x) | Top -> false)
  | _ -> false

(* ... and whether the parameter can be written without it: those before it have none by then *)
let can_go id n =
  let a = args_of (fn_of id) in
  let ps = params a in
  let first = List.length ps - List.length a.defaults in
  let rec go i = function
    | (p : A.arg) :: rest when i < first -> p.name <> n && go (i + 1) rest
    | p :: rest -> unfit_default id p.name && (p.name = n || go (i + 1) rest)
    | [] -> false in
  unfit_default id n && (go 0 ps || List.exists (fun (p : A.arg) -> p.name = n) a.kwonlyargs)

(* Classes with no class above them all: the union of the topmost of them, up to four, each the nearest to its own *)
let classes_text (u : unit_in) cs =
  let tops = List.filter (fun c -> not (List.exists (fun d -> d <> c && List.mem d (cls_of c).mro) cs)) (List.sort_uniq compare cs) in
  let names = List.map (fun c -> let k = cls_of c in if k.cdef.ctype_params <> [] || k.excs <> [] || k.enum || k.opaque then None else class_name u c) tops in
  if List.length tops <= 4 && List.for_all (fun n -> n <> None) names then Some (String.concat " | " (List.filter_map Fun.id names)) else None

(* (the groups are those of the sets without contexts) *)
let with_contexts = ref false

(* SNAKEHEAD_UNIONS=0: a name that holds an int or a str is an Any, as before *)
let unions_kept = Types.numbers_kept && Sys.getenv_opt "SNAKEHEAD_UNIONS" <> Some "0"

(* (typed code beside dynamic code writes its unions itself: a name of an int and a str is an error there) *)
let of_dynamic_code (u : unit_in) = Hashtbl.mem Types.marked_mods u.cname || Hashtbl.mem Types.mixed_mods u.cname || Hashtbl.mem Types.dynamic_mods u.cname

(* The hint for a set in the module [u]; none where no one type says it *)
let rec text ?(bare_none = false) (u : unit_in) depth (v : v) : string option =
  match v with
  | Top -> None
  | Of s when S.is_empty s || S.exists (function Tup (g, _) -> is_rest g | _ -> false) s -> None
  | Of s ->
    let rest = S.remove None_ s in
    if S.is_empty rest then (if bare_none then Some "None" else None)
    else Option.map (fun t -> if S.mem None_ s then t ^ " | None" else t) (members_text u depth (S.elements rest))

and members_text (u : unit_in) depth (l : atom list) =
  let all f = List.for_all (fun a -> f a <> None) l in
  let same (ts : string option list) = match ts with Some t :: rest when List.for_all (fun x -> x = Some t) rest -> Some t | _ -> None in
  match l with
  | [ Int ] -> Some "int" | [ Float ] -> Some "float" | [ Bool ] -> Some "bool" | [ Str ] -> Some "str" | [ Bytes ] -> Some "bytes" | [ Barr ] -> Some "bytearray"
  | [ Int; Float ] | [ Float; Int ] when Types.numbers_kept && of_dynamic_code u -> Some "int | float"
  | [ Arr floats ] -> Some (if floats then "array[float]" else "array[int]")
  | [ Exc n ] -> if (match global u n 0 with Builtin _ -> true | Place _ -> false) then Some n else None
  | _ when depth > 3 -> None
  | _ when all (function Obj (c, _) -> Some c | _ -> None) ->
    let cs = List.filter_map (function Obj (c, _) -> Some c | _ -> None) l in
    (* (the nearest class that all of them are, or are below) *)
    (* (a generic one needs its type arguments, which the sets do not tell) *)
    (match List.find_opt (fun b -> List.for_all (fun c -> List.mem b (cls_of c).mro) cs) (cls_of (List.hd cs)).mro with
     | Some b -> if (cls_of b).cdef.ctype_params <> [] then None else class_name u b
     (* (of what comes out of a container, a union of classes costs more to read than the Any that it is there) *)
     | None when Types.numbers_kept && of_dynamic_code u && not !with_contexts -> classes_text u cs
     | None -> None)
  (* (a few built-in types, or some and objects: an int | str) *)
  (* (a bool is an int to isinstance(): no union of the two) *)
  | _ when unions_kept && of_dynamic_code u && not !with_contexts && not (List.mem Bool l && List.mem Int l)
           && List.length (List.filter (function Lst _ -> false | _ -> true) l) <= (if List.exists (function Lst _ -> true | _ -> false) l then 3 else 4)
           && List.exists (function Lst _ -> false | _ -> true) l
           && List.for_all (function
      | Int | Float | Bool | Str | Bytes | Obj _ -> true
      (* (a list that everything put into is seen of: an Any made of the union holds that one, Types.held_as_it_is) *)
      | Lst g -> depth = 0 && made_as g = None && not (Hashtbl.mem (s ()).leaky (Sites (whole_site g)))
      | _ -> false) l ->
    let lists, rest = List.partition (function Lst _ -> true | _ -> false) l in
    let objects, plain = List.partition (function Obj _ -> true | _ -> false) rest in
    (* (of values that are no containers, or of tuples of such) *)
    let flat = function
      | Some t ->
        let from = if String.starts_with ~prefix:"list[tuple[" t then 11 else 5 in
        String.starts_with ~prefix:"list[" t && not (String.contains_from t from '[') && not (String.contains t '|')
      | None -> false in
    let texts = List.map (fun a -> members_text u depth [ a ]) plain @ (if objects = [] then [] else [ members_text u depth objects ])
                @ (if lists = [] then [] else let t = members_text u depth lists in [ (if flat t then t else None) ]) in
    if List.for_all (fun t -> t <> None) texts then Some (String.concat " | " (List.filter_map Fun.id texts)) else None
  | _ when all fn_of_atom ->
    let fs = List.filter_map fn_of_atom l in
    if !with_contexts || List.exists of_partial fs then None else
    (match plain_group (group (List.hd fs)) with
     | Some (n, ms) when List.for_all (fun m -> List.for_all (fun (x : A.arg) -> x.annotation = None) (own_params m)
                                                 && (match (fn_of m).body with Def d -> d.returns = None | Lam _ -> true | Module _ -> false)) ms ->
       let ps = List.init n (fun i -> text u (depth + 1) (slot_set (List.hd fs) i)) in
       let r = text ~bare_none:true u (depth + 1) (slot_set (List.hd fs) (-1)) in
       if List.for_all (fun x -> x <> None) ps && r <> None then
         Some (Printf.sprintf "Callable[[%s], %s]" (String.concat ", " (List.filter_map Fun.id ps)) (Option.get r))
       else None
     | _ -> None)
  | _ when List.exists (function Lst g | Dct g -> made_as g <> None | _ -> false) l -> None   (* (no hint says its class) *)
  | _ when all (function Lst g -> Some g | _ -> None) ->
    let items = List.map (function Lst g -> (place (Elem g)).v | _ -> none) l in
    (match same (List.map (text u (depth + 1)) items) with
     (* (lists of ints and of floats that one name has, `u = [1] * n` and then what a function makes of it: each is made as one of both) *)
     | None when Types.numbers_kept && of_dynamic_code u && List.for_all (function Of x -> not (S.is_empty x) && S.for_all (fun a -> a = Int || a = Float) x | Top -> false) items ->
       Some "list[int | float]"
     | t -> Option.map (fun t -> "list[" ^ t ^ "]") t)
  | _ when all (function St g -> Some g | _ -> None) ->
    Option.map (fun t -> "set[" ^ t ^ "]") (same (List.map (function St g -> text u (depth + 1) (place (Elem g)).v | _ -> None) l))
  | _ when all (function Dct g -> Some g | _ -> None) ->
    (match same (List.map (function Dct g -> text u (depth + 1) (place (Dkey g)).v | _ -> None) l),
           same (List.map (function Dct g -> text u (depth + 1) (place (Elem g)).v | _ -> None) l) with
     | Some k, Some x -> Some (Printf.sprintf "dict[%s, %s]" k x)
     | _ -> None)
  | _ when List.exists (function Tups _ -> true | _ -> false) l && all (function Tups g -> Some g | Tup (g, _) -> Some g | _ -> None) ->
    let item = List.fold_left (fun v a -> match a with
        | Tups g -> union v (place (Elem g)).v
        | Tup (g, n) -> List.fold_left (fun v i -> union v (place (Item (g, i))).v) v (List.init n Fun.id)
        | _ -> v) none l in
    Option.map (fun t -> "tuple[" ^ t ^ ", ...]") (text u (depth + 1) item)
  | Tup (_, n) :: _ when n > 0 && List.for_all (function Tup (_, m) -> m = n | _ -> false) l ->
    (* (the items of each place together: (0, 0) and (0.5, 1.5) are tuple[int | float, int | float]) *)
    let joined i = text u (depth + 1) (List.fold_left (fun v a -> match a with Tup (g, _) -> union v (place (Item (g, i))).v | _ -> v) none l) in
    let parts = List.init n (fun i -> match same (List.map (function Tup (g, _) -> text u (depth + 1) (place (Item (g, i))).v | _ -> None) l) with
        | None when Types.numbers_kept -> joined i
        | t -> t) in
    if List.for_all (fun x -> x <> None) parts then Some ("tuple[" ^ String.concat ", " (List.filter_map Fun.id parts) ^ "]") else None
  | _ -> None

let signatures : (int, bool) Hashtbl.t = Hashtbl.create 16
let () = signed := (fun g ->
    match Hashtbl.find_opt signatures g with
    | Some known -> known
    | None ->
      (* (while it is asked: a function that is given functions of its own group) *)
      Hashtbl.replace signatures g true;
      let known = match Hashtbl.find_opt members g with
        | Some (id :: _) -> members_text (fn_of id).u 0 [ Fn id ] <> None && List.for_all (fun u -> members_text u 0 [ Fn id ] <> None) (Hashtbl.find_all held_in g)
        | _ -> false in
      Hashtbl.replace signatures g known;
      known)
let () = forget_signatures := (fun () -> Hashtbl.reset signatures)

(* The first statement of an __init__ that sets each field of self, where the hint of a field goes *)
let field_sites (k : cls) : (string * A.stmt) list =
  if k.tuple_of <> None then (if k.opaque then [] else List.filter_map (fun (x : A.stmt) -> match x.s with A.AnnAssign ({ desc = A.Name f; _ }, _, _, _) -> Some (f, x) | _ -> None) k.cdef.cbody) else
  let found = ref [] in
  List.iter (fun m ->
      let f = fn_of m in
      match f.body with
      | Def d when f.kind = Plain ->
        let self = self_name f in
        let rec go (b : A.stmt list) = List.iter (fun (x : A.stmt) -> match x.s with
            | A.Assign ([ { desc = A.Attribute ({ desc = A.Name n; _ }, a); _ } ], _) when n = self && not (List.mem_assoc a !found) -> found := (a, x) :: !found
            | A.FunctionDef _ | A.ClassDef _ -> ()
            | _ -> List.iter go (W.blocks x)) b in
        go d.body
      | _ -> ()) (Hashtbl.find_all k.methods "__init__");
  List.rev !found

(* The function at a def's place in a module, by the module's path *)
let fn_at_place : (string * (int * int), int) Hashtbl.t = Hashtbl.create 64
let full_at_place : (string * (int * int), int) Hashtbl.t = Hashtbl.create 64   (* ... in the sets with contexts *)

(* The sets of the program [units], for the loads that follow *)
let solved_units : unit_in list ref = ref []

let solve_once (units : unit_in list) =
  let stop what = open_ := true; why_open := Some what; plain_state := None; full_state := None; st := None; false in
  if not !solved && not !open_ && not (off ()) && units <> [] && not (names_computed units)
     && (match solve units with () -> true | exception Unreached.Open what -> stop what) then begin
    solved_units := units;
    st := !plain_state;
    find_groups ();
    let fill table s =
      Hashtbl.reset table;
      for id = 0 to s.nfns - 1 do
        let f = s.fns.(id) in
        if f.orig = id then Hashtbl.replace table (f.u.path, Anys.at f.loc) id
      done in
    fill fn_at_place (s ());
    Option.iter (fill full_at_place) !full_state;
    solved := true
  end

(* Whether nothing reached the function at [loc] of the module at [path] *)
let never_reached path loc =
  !solved && List.for_all (fun (st, table) -> match st with
      | Some s -> (match Hashtbl.find_opt table (path, Anys.at loc) with
          | Some id -> let f = s.fns.(id) in not (f.reached || f.opened || f.as_value)
          | None -> false)
      | None -> false) [ (!plain_state, fn_at_place); (!full_state, full_at_place) ]

(* Of a program that is not solved: the standard modules that an object of the program may come to, by what the program's text says. One that no
   module of the program imports, nor one that shares with it, is given none; so is argparse where all that the program gives it is constants,
   built-ins and classes of its own *)
let loaded : unit_in list Lazy.t ref = ref (lazy [])
let come_to : (unit_in list * (string, unit) Hashtbl.t) option ref = ref None
let plain_parser (units : unit_in list) =
  match List.find_opt (fun u -> u.std && u.py = "argparse") units with
  | None -> true
  | Some parser_ ->
    let methods = Hashtbl.create 64 and classes = Hashtbl.create 32 in
    List.iter (fun (x : A.stmt) -> match x.s with
        | A.ClassDef c -> Hashtbl.replace classes c.cname (); List.iter (fun (x : A.stmt) -> match x.s with A.FunctionDef d when not (String.starts_with ~prefix:"_" d.fname) -> Hashtbl.replace methods d.fname () | _ -> ()) c.cbody
        | _ -> ()) parser_.ast.body;
    let last n = match String.rindex_opt n '.' with Some i -> String.sub n (i + 1) (String.length n - i - 1) | None -> n in
    List.for_all (fun u -> u.std || not (gives_namespace u.ast) && begin
        let named (e : A.expr) = match e.desc with
          | A.Name n -> (match List.assoc_opt n u.imports with Some ("argparse", x) -> Some x | _ -> if String.starts_with ~prefix:"argparse." n then Some (last n) else None)
          | A.Attribute ({ desc = A.Name "argparse"; _ }, x) -> Some x
          | _ -> None in
        let tops = binds u.ast.body in
        let rec plain (e : A.expr) = match e.desc with
          | A.Constant _ -> true
          | A.Name n -> n = "__doc__" || n = "__name__" || (Hashtbl.mem (Lazy.force builtin_names) n && not (Hashtbl.mem tops n)) || named e <> None
          | A.JoinedStr _ | A.FormattedValue _ -> true
          | A.Tuple _ | A.List _ | A.Set _ | A.Dict _ | A.BinOp _ | A.UnaryOp _ -> List.for_all plain (W.children e)
          | _ -> named e <> None in
        let ok = ref true in
        exprs_in (fun e -> match e.desc with
            | A.Call (f, args, kws) when (match f.desc with A.Attribute (_, n) -> Hashtbl.mem methods n && not (Hashtbl.mem str_methods n) | _ -> named f <> None) ->
              if not (List.for_all plain args && List.for_all (fun (k : A.keyword) -> k.arg <> None && plain k.value) kws) then begin
                  if Sys.getenv_opt "SNAKEHEAD_FLOW_WHY" <> None then prerr_endline (Printf.sprintf "flow: argparse may be given an object: %s:%d" (Filename.basename u.path) e.loc.line);
                  ok := false end
            | _ -> ()) u.ast.body;
        every_stmt (fun x -> match x.s with A.ClassDef c when List.exists (fun b -> named b <> None) c.bases -> ok := false | _ -> ()) u.ast.body;
        !ok end) units
let may_come m =
  let units = Lazy.force !loaded in
  let table = match !come_to with
    | Some (us, t) when us == units -> t
    | _ ->
      let t = Hashtbl.create 16 in
      let uses = Hashtbl.create 16 in
      List.iter (fun u -> if u.std then Hashtbl.replace uses u.py (uses_once u)) units;
      let feeders = feeders units uses in
      let by_program n = List.exists (fun u -> not u.std && List.mem n u.deps) units in
      let plain = lazy (plain_parser units) in
      let given n = by_program n && not (n = "argparse" && Lazy.force plain) in
      List.iter (fun u -> if u.std && List.exists given (Option.value (Hashtbl.find_opt feeders u.py) ~default:[ u.py ]) then Hashtbl.replace t u.cname ()) units;
      come_to := Some (units, t); t in
  units = [] || Hashtbl.mem table m

(* Whether a dynamic operation of the module [origin] (its C++ name; "" of the program) may be given an object of the class [name] of the module at
   [path] (Anys.reaches). [computed]: getattr() or setattr() of a name that is computed *)
let reach_known : (state * (string, (int, unit) Hashtbl.t option) Hashtbl.t) option ref = ref None
let may_reach ~origin ~(computed : [ `Reads | `Stores ] option) path name =
  match !full_state with
  | Some s when !solved ->
    let was = !st in
    st := Some s;
    Fun.protect ~finally:(fun () -> st := was) @@ fun () ->
    let all = List.init s.ncls (fun i -> s.classes.(i)) in
    let named = List.filter (fun k -> k.cu.path = path && k.cdef.cname = name) all in
    let rec below seen (k : cls) = List.exists (fun (n : cls) -> n.cid = k.cid || List.mem n.cid k.mro) named
                                   || List.exists (fun b -> not (List.mem b seen) && below (b :: seen) (cls_of b)) k.bases in
    (* (a class that the compiler has made a copy of, by another name: whichever of the program's) *)
    let some p = if named = [] then List.exists p all else List.exists (fun k -> p k && below [ k.cid ] k) all in
    let anywhere (k : cls) = k.opaque || (k.outside || k.action) || k.enum || in_any k.cid in
    if origin = "" || computed <> None && origin = "_dyn_builtins" then
      (* (a dict of the attributes reads and stores each) *)
      some (fun k -> Hashtbl.mem s.any_dict k.cid || match computed with
          | Some `Stores -> Hashtbl.mem s.stars k.cid || Hashtbl.mem s.stars (-1) && anywhere k
          | _ -> Hashtbl.mem s.named_reads k.cid || (s.any_reads <> [] || List.exists (fun (only, _) -> is_only k.cid only) s.only_reads) && anywhere k)
    else begin
      let table = match !reach_known with Some (t, table) when t == s -> table | _ -> let t = Hashtbl.create 8 in reach_known := Some (s, t); t in
      let py = match Hashtbl.find_opt s.by_cname origin with Some u -> u.py | None -> origin in
      let found = match Hashtbl.find_opt table py with Some f -> f | None -> let f = reach_of py in Hashtbl.replace table py f; f in
      (* (what it reads so of an object that it fills, it compares and copies: no method of it is called) *)
      if computed <> None && py = "argparse" then
        some (fun k -> List.exists (fun m -> m = "argparse" || m = "*") k.above_std
                       || computed = Some `Stores && (Hashtbl.mem s.filled k.cid || Hashtbl.mem s.filled (-1) && anywhere k))
      else match found with
        (* (what is copied has not left by that) *)
        | None when origin = deep_copied ->
          let found = Option.get (reach_of ~through:true py) in
          some (fun k -> anywhere k || Hashtbl.mem found k.cid)
        | None -> some anywhere
        | Some found -> some (fun k -> Hashtbl.mem found k.cid)
    end
  | _ -> origin = "" || may_come (if origin = deep_copied then "copy" else origin)
(* Whether the names by which the code of [origin] stores into the objects of that class are known as those that the program computes are
   (Dynamic.stores_so, holds_only): the program's own, and argparse's into an object that it fills *)
let names_known ~origin path name = origin = "" || match !full_state with
  | Some s when !solved ->
    (match Hashtbl.find_opt s.by_cname origin with Some u -> u.py = "argparse" | None -> false)
    && not (List.exists (fun (k : cls) -> k.cu.path = path && k.cdef.cname = name && k.above_std <> []) (List.init s.ncls (fun i -> s.classes.(i))))
  | _ -> false
let () = Anys.held_as_any := (fun path name -> match !full_state with
    (* (only what is called makes an object, and `type(x).__name__` asks for no class) *)
    | Some s when !solved && not (s.any_types && s.any_called) -> false
    | Some s when !solved ->
      let was = !st in
      st := Some s;
      Fun.protect ~finally:(fun () -> st := was) (fun () ->
          let all = List.init s.ncls (fun i -> s.classes.(i)) in
          let held = List.filter (fun (k : cls) -> k.opaque || (k.outside || k.action) || k.enum || in_any k.cid) all in
          let is_it (k : cls) = k.cu.path = path && k.cdef.cname = name in
          (* (the __init__ of a class above runs for one of its below) *)
          if not (List.exists is_it all) then held <> []
          else List.exists (fun (k : cls) -> is_it k || List.exists (fun b -> is_it s.classes.(b)) (k.mro @ k.bases)) held)
    | _ -> true)
let () = Anys.reaches := may_reach

(* (Anys.stored_so, Dynamic.stores_so) *)
let starred_so (s : state) c n = match Hashtbl.find_opt s.stars c with Some ps -> begins_so n ps | None -> false
(* ... to an object of a class for which [p] is true; what may be anything is an object of those that are in such a place *)
let star_reaches (s : state) n p =
  let free c = let k = s.classes.(c) in k.opaque || (k.outside || k.action) || k.enum || k.any_makes || Hashtbl.mem s.left c || Hashtbl.mem s.mixed c || Hashtbl.mem s.strange c in
  Hashtbl.fold (fun c _ any -> any || starred_so s c n && (if c >= 0 then p c else List.exists (fun d -> free d && p d) (List.init s.ncls Fun.id))) s.stars false
let () =
  (* (io's objects come from open() too, and those of a module of the compiler's own from what it makes of the program's code) *)
  Anys.std_objects := (fun m -> match !full_state with
      | Some s when !solved ->
        (match Hashtbl.find_opt s.by_cname m with
         | Some u -> u.py = "io" || unseen_calls u || List.exists (Hashtbl.mem s.outs) (Option.value (Hashtbl.find_opt s.feeders u.py) ~default:[ u.py ])
         | None -> true)
      | _ -> true);
  Anys.std_raised := (fun () -> match !full_state with Some s when !solved -> s.catches | _ -> true);
  Anys.stored_so := (fun ~origin n -> match !full_state with
      | Some s when !solved ->
        if origin = "" || origin = "_dyn_vars" then Hashtbl.fold (fun c _ any -> any || starred_so s c n) s.stars false
        else begin
          (* (an object of the module's own, that the program has where it may be anything; or one of the program's that came to the module) *)
          let py = match Hashtbl.find_opt s.by_cname origin with Some u -> u.py | None -> origin in
          let was = !st in
          st := Some s;
          Fun.protect ~finally:(fun () -> st := was) (fun () ->
              (* (a result of argparse holds the names of the arguments) *)
              let holds n = match Hashtbl.find_opt s.places (Parsed n) with Some p -> not (empty p.v) | None -> false in
              py = "argparse" && (holds "*" || holds n)
              || List.exists (Hashtbl.mem s.outs) (Option.value (Hashtbl.find_opt s.feeders py) ~default:[ py ])
              || (match reach_of py with Some found -> Hashtbl.length found > 0 | None -> true))
        end
      | _ -> true);
  Dynamic.stores_so := (fun ?cname n -> match !full_state with
      | Some s when !solved ->
        (match cname with
         | None -> Hashtbl.fold (fun c _ any -> any || starred_so s c n) s.stars false
         | Some name ->
           (* (an object of the class, of one below it or above) *)
           let named (k : cls) = Syntax.Nested.own_name k.cdef.cname = name || short k.cdef.cname = name in
           (* (a class that the solver has not seen: a standard module's; not stdlib/_dyn_vars.py's, whose objects are dicts, which take no attribute) *)
           if name <> "ObjectDict" && starred_so s (-1) n && not (Array.exists named (Array.sub s.classes 0 s.ncls)) then true
           else star_reaches s n (fun c ->
               let k = s.classes.(c) in
               let own = Syntax.Nested.own_name k.cdef.cname in
               Dynamic.derives own name || Dynamic.derives name own || List.exists (fun b -> named s.classes.(b)) k.mro
               || Array.exists (fun (d : cls) -> named d && List.mem c d.mro) (Array.sub s.classes 0 s.ncls)))
      | _ -> true)

(* The places of the expressions of the functions that nothing reaches: what an expression there gives is read as whatever
   type is wanted, with the test that such a read has *)
let idle : (state * (string * A.loc, bool) Hashtbl.t) option ref = ref None
let never_runs s cname loc =
  let table = match !idle with
    | Some (t, table) when t == s -> table
    | _ ->
      let table = Hashtbl.create 256 in
      for id = 0 to s.nfns - 1 do
        let f = s.fns.(id) in
        match f.body with
        | Def d when not f.u.std ->
          exprs_in (fun (e : A.expr) ->
              let k = (f.u.cname, e.loc) in
              Hashtbl.replace table k ((not f.reached) && Option.value (Hashtbl.find_opt table k) ~default:true)) d.body
        | _ -> ()
      done;
      (* (and the sides of an `if` that no object comes to) *)
      if Hashtbl.fold (fun _ live any -> any || not live) s.sides false then
        for id = 0 to s.nfns - 1 do
          let f = s.fns.(id) in
          let rec block (b : A.stmt list) = match b with
            | [] -> ()
            | st :: rest when Hashtbl.find_opt s.sides (f.u.cname, st.sloc) = Some false ->
              ignore rest; exprs_in (fun (e : A.expr) -> Hashtbl.replace table (f.u.cname, e.loc) true) b
            | st :: rest -> (match st.s with A.FunctionDef _ | A.ClassDef _ -> () | _ -> List.iter block (W.blocks st)); block rest in
          match f.body with Def d when f.reached && not f.u.std -> block d.body | _ -> ()
        done;
      idle := Some (s, table);
      table in
  Option.value (Hashtbl.find_opt table (cname, loc)) ~default:false

(* Whether the field [x] of the class, as the program is solved, holds values of the type alone, what computed names store too: a number, a text and the
   like, an object of a class *)
let holds_only path name x (t : Hir.ty) =
  match !full_state with
  | Some s when !solved ->
    let rec ok (t : Hir.ty) a = match t, a with
      | TInt, Int | TFloat, Float | TBool, Bool | TStr, Str | TBytes, Bytes | TNone, None_ -> true
      | TOptional t, a -> a = None_ || ok t a
      | TUnion ts, a -> List.exists (fun t -> ok t a) ts
      | TClass c, Obj (k, _) -> List.exists (fun b -> let b = s.classes.(b) in b.top && b.cu.cname = c.cmod && b.cdef.cname = c.cname) s.classes.(k).mro
      | _ -> false in
    let ks = List.filter (fun (k : cls) -> k.cu.path = path && k.cdef.cname = name) (List.init s.ncls (fun i -> s.classes.(i))) in
    let fits v = match v with Of a -> S.for_all (ok t) a | Top -> false in
    ks <> [] && List.for_all (fun (k : cls) -> not k.opaque && k.top) ks
    && Hashtbl.fold (fun key (p : place) all -> all && match key with
        | Field (c, _, n) when n = x || (n <> "" && n.[0] = '*' && begins_so x [ String.sub n 1 (String.length n - 1) ]) ->
          let d = s.classes.(c) in
          not (List.exists (fun (k : cls) -> List.mem k.cid d.mro || List.mem c k.mro) ks) || fits p.v
        | Wild n when n = x || (n <> "" && n.[0] = '*' && begins_so x [ String.sub n 1 (String.length n - 1) ]) -> fits p.v
        | _ -> true) s.places true
  | _ -> false

(* Whether the expression at [loc] of the module [cname] gives values of the type [t] alone (Types.proved). [contents]: a list too,
   where all that any list there ever holds is of its items' type, and none has gone where that is not followed (Types.contents_proved) *)
let proves ~contents = (fun cname loc t ->
    !solved && (match !full_state with
        | None -> false
        | Some s ->
          match Hashtbl.find_opt s.values (cname, loc) with
          | None -> never_runs s cname loc
          | Some Top -> false
          | Some (Of x) ->
            let is_a (c : Hir.cls) = function
              | Obj (k, _) -> List.exists (fun b -> let b = s.classes.(b) in b.top && b.cu.cname = c.cmod && b.cdef.cname = c.cname) s.classes.(k).mro
              | _ -> false in
            let rec of_type t a = match t with
              | Hir.TInt -> a = Int | TFloat -> a = Float | TBool -> a = Bool | TStr -> a = Str | TBytes -> a = Bytes | TByteArray -> a = Barr
              | TArray TFloat -> a = Arr true | TArray TInt -> a = Arr false
              | TNone -> a = None_
              | TTuple ts when List.for_all Types.num_union ts -> (match a with
                  | Tup (g, n) -> n = List.length ts && List.for_all (fun i -> match Hashtbl.find_opt s.places (Item (g, i)) with
                      | Some { v = Of x; _ } -> S.for_all (fun a -> a = Int || a = Float) x | _ -> false) (List.init n Fun.id)
                  | _ -> false)
              | TUnion ts -> List.exists (fun t -> of_type t a) ts
              | TClass c -> is_a c a | TOptional (TClass c) -> a = None_ || is_a c a
              | TTuple ts when Types.plain_tuple t && not !Types.identity_asked ->
                (* (a tuple in a list that an Any holds: each read of it there makes one anew, which nothing asks of) *)
                (match a with
                  | Tup (g, n) -> n = List.length ts && List.for_all Fun.id (List.mapi (fun i t -> match Hashtbl.find_opt s.places (Item (g, i)) with
                      | Some { v = Of x; _ } -> S.for_all (of_type t) x | _ -> false) ts) && (Types.tuples_made := true; true)
                  | _ -> false)
              | TOptional t when contents || Types.plain_tuple t -> a = None_ || of_type t a
              | TList e when contents -> (match a with
                  | Lst g ->
                    (* (the sets are merged by the places of the source: project; a value may still name a copy's) *)
                    let g = Option.value (Hashtbl.find_opt s.site_orig g) ~default:g in
                    not (Hashtbl.mem s.leaky (Sites g))
                    && (match Hashtbl.find_opt s.places (Elem g) with
                        | None -> true
                        | Some { v = Top; _ } -> false
                        | Some { v = Of x; _ } -> S.for_all (of_type e) x)
                  | _ -> false)
              | (TDict _ | TSet _ | TFrozenSet _) when contents ->
                let holds place t = match Hashtbl.find_opt s.places place with
                  | None -> true
                  | Some { v = Top; _ } -> false
                  | Some { v = Of x; _ } -> S.for_all (of_type t) x in
                let whole g = Option.value (Hashtbl.find_opt s.site_orig g) ~default:g in
                let seen g = made_as g = None && not (Hashtbl.mem s.leaky (Sites g)) && not (Hashtbl.mem s.spread g) in
                (match a with
                  | Dct g -> let g = whole g in seen g && (match t with TDict (k, v) -> holds (Dkey g) k && holds (Elem g) v | _ -> false)
                  | St g -> let g = whole g in seen g && (match t with TSet e | TFrozenSet e -> holds (Elem g) e | _ -> false)
                  | _ -> false)
              | _ -> false in
            not (S.is_empty x) && S.for_all (of_type t) x))

(* (an object of a class that is in no place that holds anything, and has gone nowhere, is not what may be anything) *)
let () = Types.stored_to_by_names := (fun cname loc attr ->
    match if !solved then !full_state else None with
    | None -> true
    | Some s ->
      Hashtbl.fold (fun c _ any -> any || starred_so s c attr) s.stars false
      && (match Hashtbl.find_opt s.values (cname, loc) with
          | Some (Of x) -> S.exists (function Cls _ -> true | _ -> false) x || star_reaches s attr (fun c -> S.exists (function Obj (d, _) -> c = d | _ -> false) x)
          | Some Top ->
            star_reaches s attr (fun c -> Hashtbl.mem s.left c || Hashtbl.mem s.mixed c || Hashtbl.mem s.strange c || s.classes.(c).any_makes || s.classes.(c).opaque)
          | None -> true))

let () = Types.other_keys := (fun cname loc ->
    match if !solved then !full_state else None with
    | None -> false
    | Some s -> match Hashtbl.find_opt s.values (cname, loc) with
      | Some (Of x) -> S.exists (function
          | Dct g -> (match Hashtbl.find_opt s.places (Dkey (Option.value (Hashtbl.find_opt s.site_orig g) ~default:g)) with
              | Some { v = Of k; _ } -> S.exists (fun a -> a <> Str) k
              | _ -> false)
          | _ -> false) x
      | _ -> false)

let () = Types.holds_tuple := (fun cname loc ->
    match if !solved then !full_state else None with
    | None -> true
    | Some s -> match Hashtbl.find_opt s.values (cname, loc) with
      | Some (Of x) -> S.exists (function Tup _ | Tups _ -> true | _ -> false) x
      | Some Top | None -> true)

let () = if convert then begin
    Types.proved := proves ~contents:false;
    Types.contents_proved := proves ~contents:true
  end

let () = if convert then
    Types.only_none := (fun m n -> !solved && (match !st with
        | Some s ->
          (match Hashtbl.find_opt s.places (Glob (m, n)) with Some { v = Of x; _ } -> S.equal x (S.singleton None_) | _ -> false)
          && (match Hashtbl.find_opt s.places (Foreign (m, n)) with Some p -> empty p.v | None -> true)
        | None -> false))

let () = if convert then begin
    Types.target_objects := (fun cname loc -> match if !solved then !full_state else None with
      | None -> None
      | Some s -> (match if Hashtbl.mem s.targets (cname, loc) then Hashtbl.find_opt s.values (cname, loc) else None with
          | Some (Of x) ->
            let named = List.filter_map (function
                | Obj (c, _) -> let k = s.classes.(c) in if k.top && not (k.opaque || k.enum || (k.outside || k.action)) then Some (k.cu.cname, k.cdef.cname) else None
                | _ -> None) (S.elements (S.remove None_ x)) in
            if named = [] || List.length named < S.cardinal (S.remove None_ x) then None else Some (List.sort_uniq compare named, S.mem None_ x)
          | _ -> None))
  end

let () = if convert then Types.never_comes := (fun cname loc -> !solved && (match !full_state with
    | Some s -> not (Hashtbl.mem s.values (cname, loc)) && never_runs s cname loc
    | None -> false))
let () = if convert then Types.proved_why := (fun cname loc -> match !full_state with
    | None -> "not solved"
    | Some s -> match Hashtbl.find_opt s.values (cname, loc) with
      | None -> "nothing at that place" | Some Top -> "anything"
      | Some (Of x) -> String.concat ", " (List.sort_uniq compare (List.map (function Obj (c, _) -> s.classes.(c).cdef.cname | a -> (match a with Int -> "int" | Float -> "float" | Str -> "str" | None_ -> "None" | Bool -> "bool" | Bytes -> "bytes" | Lst _ -> "list" | Dct _ -> "dict" | Tup _ | Tups _ -> "tuple" | _ -> "another")) (S.elements x))))

(* What the expression at [loc] of the module [cname] gives, as the names of its types, where none of it can be a value
   of the type [t]: such an expression raises where a [t] is needed, whenever it is evaluated (Hint_conflicts). None where
   something of it may fit, or is not known to be no [t]: a class that is not followed, an Enum's member (of an int, a str),
   a target that is not looked at here (a union by each member, a fixed width and a Protocol not at all). *)
let misfits cname (loc : A.loc) (t : Hir.ty) : string list option =
  match if !solved then !full_state else None with
  | None -> None
  | Some s ->
    let plain = function Int | Float | Bool | Str | Bytes | None_ -> true | _ -> false in
    let no_value k = let k = s.classes.(k) in List.for_all (fun b -> let b = s.classes.(b) in not (b.opaque || b.outside || b.action || b.enum)) (if k.mro = [] then [ k.cid ] else k.mro) in
    (* whether an [a] is surely no [t] *)
    let rec never (t : Hir.ty) a =
      let but fits = not (fits a) && (match a with Obj (k, _) -> no_value k | Std _ -> false | _ -> true) in
      match t with
      | TInt -> but (fun a -> a = Int || a = Bool)
      | TFloat -> but (fun a -> a = Int || a = Float || a = Bool)
      | TStr -> but (fun a -> a = Str)
      | TBool -> but (fun a -> a = Bool)
      | TBytes -> but (fun a -> a = Bytes)
      | TNone -> but (fun a -> a = None_)
      | TOptional t -> a <> None_ && never t a
      | TUnion ts -> List.for_all (fun t -> never t a) ts
      | TList _ | TDict _ | TSet _ | TTuple _ | TTupleOf _ -> plain a
      | TClass c when c.ckind = CKPlain && c.chost = None && c.tparams = [] && c.targs = [] && not c.cbuiltin ->
        let is_c (k : cls) = k.top && k.cu.cname = c.cmod && k.cdef.cname = c.cname in
        let known = ref false in
        for i = 0 to s.ncls - 1 do if is_c s.classes.(i) then known := not s.classes.(i).enum done;
        !known && (plain a || (match a with Obj (k, _) -> no_value k && not (List.exists (fun b -> is_c s.classes.(b)) s.classes.(k).mro) | _ -> false))
      | _ -> false in
    match Hashtbl.find_opt s.values (cname, loc) with
    | Some (Of x) when not (S.is_empty x) && S.for_all (never t) x ->
      let hints = !st in
      st := !full_state;
      let names = List.sort_uniq compare (List.map type_name (S.elements (if S.cardinal x > 1 then S.remove None_ x else x))) in   (* (None is let through: Wider_hints) *)
      st := hints;
      Some names
    | _ -> None

(* The classes that the objects of the expression at [loc] of the module [cname] are of, each by its module and its name:
   none where it may be anything else, or of a class that is not followed. *)
let objects cname (loc : A.loc) : (string * string) list =
  match if !solved then !full_state else None with
  | None -> []
  | Some s -> (match Hashtbl.find_opt s.values (cname, loc) with
      | Some (Of x) when S.for_all (function Obj (c, _) -> let k = s.classes.(c) in k.top && not (k.opaque || k.enum) | _ -> false) x ->
        List.sort_uniq compare (List.filter_map (function Obj (c, _) -> let k = s.classes.(c) in Some (k.cu.cname, k.cdef.cname) | _ -> None) (S.elements x))
      | _ -> [])

(* [f ()] with the sets that are found when each name in doubt (doubt_names) may be anything *)
let doubted f =
  let states = (!st, !plain_state, !full_state) and classes = Hashtbl.copy split_classes and fns = Hashtbl.copy split_fns in
  let put t was = Hashtbl.reset t; Hashtbl.iter (Hashtbl.replace t) was in
  Fun.protect ~finally:(fun () ->
      doubt := false;
      let a, b, c = states in
      st := a; plain_state := b; full_state := c;
      put split_classes classes; put split_fns fns) (fun () ->
      Hashtbl.reset split_classes; Hashtbl.reset split_fns; Hashtbl.reset split_passes; Hashtbl.reset passed;
      doubt := true;
      solve1 !solved_units;
      full_state := !st;
      f ())

(* Whether something may be stored under the name [n] over a method of the class at the top of the module [cname]: in an object of
   it, of a class above or below it, in one of those classes, or in what may be any object (`o.m = f`, `m = str` in a class body) *)
let stored_over (cname, name) n =
  match if !solved then !full_state else None with
  | None -> true
  | Some s ->
    let holds k = match Hashtbl.find_opt s.places k with Some p -> not (empty p.v) | None -> false in
    let is_c c = let k = s.classes.(c) in k.top && k.cu.cname = cname && k.cdef.cname = name in
    let related c = List.exists is_c (c :: s.classes.(c).mro)
                    || (let found = ref false in
                        for i = 0 to s.ncls - 1 do if is_c i && List.mem c s.classes.(i).mro then found := true done;
                        !found) in
    holds (Wild n) || star_reaches s n related || List.exists (function (Field (c, _, _) | Cattr (c, _)) as k -> holds k && related c | _ -> false) (Hashtbl.find_all s.named n)

let () = if convert then
    Types.lists_own := (fun cname c n -> !solved && (match !full_state with
        | None -> false
        | Some s ->
          let is_it (k : cls) = k.top && k.cu.cname = cname && k.cdef.cname = c in
          let ks = List.init s.ncls (fun i -> s.classes.(i)) in
          (* (one that is not followed has none above it in its mro) *)
          let rec line (k : cls) = k :: List.concat_map (fun b -> line s.classes.(b)) k.bases in
          List.exists (fun k -> is_it k && k.below_list) ks
          && not (Hashtbl.mem s.by_name n) && not (stored_over (cname, c) n)
          && List.for_all (fun (k : cls) -> let ks = line k in
                            not (List.exists is_it ks) || k.below_list && not k.opaque && not (List.exists (fun (b : cls) -> Hashtbl.mem b.binds n) ks)) ks))

(* The hint for a function's parameter, local or result, and for a module's variable; none where the sets do not
   give one type, or the function is one that the solver does not follow *)
let fn_ok (f : fn) =
  f.reached && not f.ext && not f.u.std && not f.is_async && not f.opened && (match f.cls with Some c -> not (cls_of c).opaque | None -> true)

(* The methods that stand for one that nothing reaches: those of its name in the classes below. It is typed as they are,
   or the inference makes anything of it, and then of them (an override agrees with what it overrides). While no name of
   the program is an Any it is not looked at, and needs no type, but where they give several *)
let overrides id =
  let s = s () in
  let f = s.fns.(id) in
  match f.cls with
  | Some c when not f.reached && f.kind = Plain && not f.is_async && not (cls_of c).opaque && not f.u.std && f.name <> "__init__" ->
    let below = List.filter (fun d -> d <> c && List.mem c (cls_of d).mro) (List.init s.ncls Fun.id) in
    let ms = List.concat_map (fun d -> Hashtbl.find_all (cls_of d).methods f.name) below in
    let ms = List.sort_uniq compare (List.filter (fun m -> s.fns.(m).reached) ms) in
    if ms <> [] && List.for_all (fun m -> fn_ok s.fns.(m) && s.fns.(m).kind = Plain && not s.fns.(m).gen) ms
       && (Hashtbl.length Anys.names > 0 || List.exists (fun m -> not (same (slot_set m (-1)) (slot_set (List.hd ms) (-1)))) ms) then ms else []
  | _ -> []

(* What the result of a function is typed by: its set, or for a method that classes below or above have too, with the same parameters'
   sets and results of several types, those of all of them, as an override has the signature of what it overrides. (Objects of the
   program's classes alone: each its own, a narrower result is an override's to have. With other parameters each is a method of its
   own: Decl.loosely.) Of objects, what the methods of the classes below give is among it *)
let result_set id =
  let s = s () in
  let v = slot_set id (-1) in
  let f = s.fns.(id) in
  match f.cls with
  | Some c when f.kind = Plain && not f.gen && not (String.starts_with ~prefix:"__" f.name) ->
    let has d = Hashtbl.mem (cls_of d).methods f.name in
    (match List.rev (List.filter has (cls_of c).mro) with
     | [] -> v
     | top :: _ ->
       let family = List.filter (fun d -> has d && List.mem top (cls_of d).mro) (List.init s.ncls Fun.id) in
       let ms = List.filter (fun m -> s.fns.(m).reached) (List.concat_map (fun d -> Hashtbl.find_all (cls_of d).methods f.name) family) in
       let alike m = let g = s.fns.(m) in fn_ok g && g.kind = Plain && not g.gen && List.length (own_params m) = List.length (own_params id) in
       let given m i = same (slot_set m i) (slot_set id i) in
       if List.length ms < 2 || not (List.for_all alike ms)
          || not (List.for_all (fun m -> List.for_all (given m) (List.init (List.length (own_params id)) Fun.id)) ms) then v
       else
         let all = List.fold_left (fun acc m -> union acc (slot_set m (-1))) none ms in
         if same all v then v
         else if List.for_all (function Obj _ | None_ -> true | _ -> false) (atoms all) then
           (* (what those below give, a call through this one may: `return None` here, an object there) *)
           List.fold_left (fun v m -> match s.fns.(m).cls with Some d when d <> c && List.mem c (cls_of d).mro -> union v (slot_set m (-1)) | _ -> v) v ms
         else all)
  | _ -> v

(* A function that dynamic code calls unseen, or a field that it sets: the hints of its parameters, or the field's, that None comes to and that
   say nothing of it (Wider_hints) *)
let () =
  Anys.given_unseen := (fun path loc (f : A.funcdef) ->
      let id = if !solved && !st <> None then Hashtbl.find_opt fn_at_place (path, Anys.at loc) else None in
      let widen md i (x : A.arg) = match x.annotation with
        | Some h when not (Wider_hints.says_none h) && (match id with Some id -> may_hold_none (slot_set id i) | None -> !Wider_hints.level = All) ->
          Option.iter (fun h -> ignore (Wider_hints.add h)) (Wider_hints.of_hint md h)
        | _ -> () in
      match id, Hashtbl.find_opt Wider_hints.modules path with
      | Some id, _ -> List.iteri (widen (fn_of id).u.cname) (own_params id)
      | None, Some md -> List.iteri (widen md) (f.fargs.posonlyargs @ f.fargs.args @ f.fargs.kwonlyargs)
      | None, None -> ());
  Anys.set_unseen := (fun x ->
      let none md = match if !solved then !st else None with
        | None -> !Wider_hints.level = All
        | Some s ->
          let any = ref (may_hold_none (place (Wild x)).v) in
          for c = 0 to s.ncls - 1 do
            if s.classes.(c).cu.cname = md && List.mem_assoc x (field_sites s.classes.(c)) && may_hold_none (place (Field (c, 0, x))).v then any := true
          done;
          !any in
      Hashtbl.iter (fun (md, _, y) (h : Wider_hints.hint) ->
          if x = y && (Hashtbl.mem Types.dynamic_mods md || Hashtbl.mem Types.marked_mods md) && not (Wider_hints.says_none h.part) && none md then ignore (Wider_hints.add h))
        Types.field_hints)

let plain_hint_of (k : Anys.key) : string option =
  let s = s () in
  let gathers id n =   (* `*args`, `**kwargs`: a hint there is of one item *)
    let a = args_of s.fns.(id) in
    List.exists (fun (x : A.arg) -> x.name = n) (Option.to_list a.vararg @ Option.to_list a.kwarg) in
  match k with
  | Anys.Local (path, at, n) when (match Hashtbl.find_opt fn_at_place (path, at) with Some id -> gathers id n | None -> false) -> None
  | Anys.Local (path, at, n) -> (
    match Hashtbl.find_opt fn_at_place (path, at) with
    | Some id when fn_ok s.fns.(id) ->
      let f = s.fns.(id) in
      (match List.find_index (fun (x : A.arg) -> x.name = n) (own_params id) with
       | Some i ->
         let v = slot_set id i in
         text f.u 0 (if unfit_default id n && not (can_go id n) then union v (place (Default (f.orig, n))).v else v)
       | None -> if Hashtbl.mem f.locals n then text f.u 0 (place (Var (id, n))).v else None)
    | Some id when overrides id <> [] ->
      (match List.find_index (fun (x : A.arg) -> x.name = n) (own_params id) with
       | Some i -> text s.fns.(id).u 0 (List.fold_left (fun v m -> union v (slot_set m i)) none (overrides id))
       | None -> None)
    | _ -> None)
  | Anys.Result (path, at) -> (
    match Hashtbl.find_opt fn_at_place (path, at) with
    | Some id when fn_ok s.fns.(id) && not s.fns.(id).gen -> text ~bare_none:true s.fns.(id).u 0 (result_set id)
    | Some id when overrides id <> [] ->
      let f = s.fns.(id) in
      let abstract = match f.body with
        | Def d -> not (falls d.body) || List.exists (fun (d : A.expr) -> match d.desc with A.Name "abstractmethod" | A.Attribute (_, "abstractmethod") -> true | _ -> false) d.decorators
        | _ -> true in
      text ~bare_none:true f.u 0 (List.fold_left (fun v m -> union v (slot_set m (-1))) (if abstract then none else one None_) (overrides id))
    | _ -> None)
  | Anys.Global (path, n) -> (
    match Hashtbl.fold (fun _ (u : unit_in) acc -> if u.path = path then Some u else acc) s.units None with
    (* (one that is None and nothing else: in the turned order no other name is left to tell its type) *)
    | Some u when not u.std -> text ~bare_none:(!all_names && convert) u 0 (place (Glob (u.cname, n))).v
    | _ -> None)
  | Anys.Field _ | Anys.Display _ | Anys.Ends _ -> None

(* Anys.holders: what holds the containers that the expression at [l] of [file] may give, and those that hold these in turn (a list
   of lists is one of Anys where an inner one is) *)
let () = Anys.holders := (fun file (l : A.loc) ->
    match !st, Hashtbl.fold (fun _ (u : unit_in) acc -> if u.display = file then Some u else acc) (match !st with Some s -> s.units | None -> Hashtbl.create 1) None with
    | Some s, Some u when !solved ->
      let inside = Hashtbl.create 8 in
      let todo = Queue.create () in
      let note g = let g = whole_site g in if not (Hashtbl.mem inside g) then (Hashtbl.replace inside g (); Queue.add g todo) in
      let containers = function Top -> [] | Of x -> List.filter_map (function (Lst g | St g | Dct g | Tup (g, _) | Tups g | Meth ((Lst g | St g | Dct g), _)) -> Some (whole_site g) | _ -> None) (S.elements x) in
      Hashtbl.iter (fun (c, (at : A.loc)) v -> if c = u.cname && Anys.at at = Anys.at l then List.iter note (containers v)) s.values;
      (* (the places by what they hold) *)
      let held = Hashtbl.create 64 in
      if not (Queue.is_empty todo) then Hashtbl.iter (fun k p -> List.iter (fun g -> Hashtbl.add held g k) (containers p.v)) s.places;
      let found = ref [] in
      let path_of m = Hashtbl.fold (fun _ (u : unit_in) acc -> if u.cname = m && not u.std then Some u.path else acc) s.units None in
      while not (Queue.is_empty todo) do
        let g = Queue.pop todo in
        List.iter (function
            | Elem h | Dkey h | Item (h, _) -> note h
            | Var (id, n) | Default (id, n) -> let f = s.fns.(id) in if not f.u.std then found := Anys.Local (f.u.path, Anys.at f.loc, n) :: !found
            | Ret id -> let f = s.fns.(id) in if not f.u.std then found := Anys.Result (f.u.path, Anys.at f.loc) :: !found
            | Glob (m, n) -> Option.iter (fun p -> found := Anys.Global (p, n) :: !found) (path_of m)
            | Field (_, _, n) -> found := Anys.Field n :: !found
            | _ -> ()) (Hashtbl.find_all held g)
      done;
      Hashtbl.iter (fun (c, at, _, _) g -> if Hashtbl.mem inside (whole_site g) then
                       Hashtbl.iter (fun _ (u : unit_in) -> if u.cname = c && not u.std then found := Anys.Display (u.display, Anys.at (A.written_there at)) :: !found) s.units) s.sites;
      if !Dynamic.why && !found <> [] then
        prerr_endline (Printf.sprintf "flow: the container at %s:%d:%d is held by: %s" file l.line (l.col + 1) (String.concat ", " (List.map Anys.text (List.sort_uniq compare !found))));
      List.sort_uniq compare !found
    | _ -> [])

(* The hint of a name whose set is of one type only where the objects are kept apart (section 7): what comes out of one of
   the program's containers. None for a function used as a value, whose group has one signature *)
let apart_hint_of (k : Anys.key) : string option =
  match !full_state, !st with
  | Some s, Some plain when s != plain && !all_names && convert ->
    st := Some s; with_contexts := true;
    Fun.protect ~finally:(fun () -> st := Some plain; with_contexts := false) (fun () ->
        let found path at = match Hashtbl.find_opt full_at_place (path, at) with
          | Some id when (let f = s.fns.(id) in fn_ok f && f.reached && not f.as_value) -> Some id
          | _ -> None in
        match k with
        | Anys.Local (path, at, n) ->
          Option.bind (found path at) (fun id ->
              let f = s.fns.(id) in
              let a = args_of f in
              if List.exists (fun (x : A.arg) -> x.name = n) (Option.to_list a.vararg @ Option.to_list a.kwarg) || Hashtbl.mem s.places (Default (id, n))
                 || not (Hashtbl.mem f.locals n || List.exists (fun (x : A.arg) -> x.name = n) (own_params id)) then None
              else text f.u 0 (place (Var (id, n))).v)
        | Anys.Result (path, at) ->
          Option.bind (found path at) (fun id -> if s.fns.(id).gen then None else text ~bare_none:true s.fns.(id).u 0 (place (Ret id)).v)
        | _ -> None)
  | _ -> None

let hint_of k = match plain_hint_of k with None -> apart_hint_of k | t -> t

(* The hint of the field [x] of the class [c], where the class's __init__ sets it first: over the class and
   those below it. None where a class above sets it (the hint is there), or the name is a method's too *)
let field_hint c x : string option =
  let s = s () in
  let k = s.classes.(c) in
  let tuple = k.tuple_of <> None in
  let named b = not tuple && Hashtbl.mem (cls_of b).binds x in
  (* (`self.x = x` of an `x: T`: the field is a T, whatever this program's T's are) *)
  let of_parameter () = match List.assoc_opt x (field_sites k) with
    | Some { s = A.Assign (_, { desc = A.Name n; _ }); _ } ->
      List.exists (fun m -> List.exists (fun (p : A.arg) ->
          p.name = n && (match p.annotation with Some h -> W.exists_expr (fun e -> match e.desc with A.Name t -> type_parameter k.cu t | _ -> false) h | None -> false))
          (own_params m)) (Hashtbl.find_all k.methods "__init__")
    | _ -> false in
  if k.opaque || k.cu.std || not k.top || List.exists named k.mro || of_parameter ()
     || List.exists (fun b -> b <> c && List.mem_assoc x (field_sites (cls_of b))) k.mro then None
  else begin
    let v = ref (if tuple then none else (place (Wild x)).v) and lost = ref false in
    for d = 0 to s.ncls - 1 do
      if List.mem c s.classes.(d).mro then begin
        v := union !v (place (match field_at d x with Some k -> k | None -> Field (d, 0, x))).v;
        if s.classes.(d).opaque || named d then lost := true
      end
    done;
    (* (copy.deepcopy puts a dict of its own making into the field, which the VM does not turn into a typed one, and a list, of which a typed
       one is a copy that refuses a change) *)
    let copied () = !Anys.reaches ~origin:deep_copied ~computed:None k.cu.path k.cdef.cname in
    let rec put depth v = match v with
      | Top -> true
      | Of x -> depth > 3 || S.for_all (function
          | Dct _ | Lst _ -> false
          | St g | Tups g -> put (depth + 1) (place (Elem g)).v
          | Tup (g, n) -> List.for_all (fun i -> put (depth + 1) (place (Item (g, i))).v) (List.init n Fun.id)
          | _ -> true) x in
    if !lost || (s.deep_copies && not (put 0 !v) && copied ()) then None else text k.cu 0 !v
  end

let () = plain_hint := (fun k -> match hint_of k with Some t -> not (String.contains t '[') | None -> false)

(* Where an error of a try is about no name tried, the names of one kind go back together, these first: a function
   used as a value gives its type to what takes it, which no name tells *)
let rank (k : Anys.key) =
  match k with
  | Anys.Local (path, at, _) | Anys.Result (path, at) ->
    (match Hashtbl.find_opt fn_at_place (path, at) with
     | Some id when (fn_of id).as_value -> 0
     | _ -> (match k with Anys.Result _ -> 2 | _ -> 3))
  | Anys.Field _ -> 1
  | _ -> 3

(* (a field: of every class that has it) *)
let () = Bare_hints.no_type := (fun k -> !solved && (match k with
    | Anys.Field x ->
      let s = s () in
      let any = ref false in
      for c = 0 to s.ncls - 1 do if List.mem_assoc x (field_sites s.classes.(c)) && field_hint c x <> None then any := true done;
      not !any
    | k -> hint_of k = None))

(* Whether the name has a hint to try: an Any of the present inference for which the sets give one type *)
let candidate (k : Anys.key) =
  not (Hashtbl.mem rejected k)
  (* (the source has a hint for it, `list`, whose arguments alone are to be found: Bare_hints) *)
  && (match Hashtbl.find_opt Bare_hints.left_out k, k with
      | None, _ -> true
      | Some _, Anys.Field _ -> false
      | Some { kind = Anything; _ }, _ -> true
      | Some b, _ -> (match hint_of k with
          | Some t ->
            let kind, _ = List.find (fun (_, x) -> x = b.kind) Bare_hints.kinds in
            String.starts_with ~prefix:(kind ^ if b.str_keys then "[str," else "[") t && (b.optional || not (String.ends_with ~suffix:"| None" t))
          | None -> false))
  (* (not of a module whose every name is an Any, whatever its tree says) *)
  && (match k with
      | Anys.Local (path, _, _) | Anys.Result (path, _) | Anys.Global (path, _) -> not (Hashtbl.mem Anys.whole path)
      | Anys.Field _ | Anys.Display _ | Anys.Ends _ -> Hashtbl.fold (fun path () ok -> ok && Stdmods.in_dir path) Anys.whole true)
  && match k with
  (* (a field that the program reads or sets by its name as a str is the runtime's to find, as an Any) *)
  | Anys.Field x when Hashtbl.mem (s ()).by_name x || Hashtbl.mem (s ()).deleted x -> false
  | Anys.Field x ->
    let s = s () in
    let any = ref false in
    for c = 0 to s.ncls - 1 do if List.mem_assoc x (field_sites s.classes.(c)) && field_hint c x <> None then any := true done;
    !any
  | k -> hint_of k <> None

(* The hints that the name is given in the turned order, as the sets are now: a field's in each class that sets it *)
let texts_of (k : Anys.key) =
  let was = !all_names in
  all_names := true;
  Fun.protect ~finally:(fun () -> all_names := was) (fun () ->
      match k with
      | Anys.Field x ->
        let s = s () in
        List.filter_map (fun c -> if List.mem_assoc x (field_sites s.classes.(c)) then field_hint c x else None) (List.init s.ncls Fun.id)
      | k -> Option.to_list (hint_of k))

(* The parameters of the operators' methods, and of the __init__ of the program's classes that are no Anys and have no hint: tried with the
   others, so that the checker knows a class's fields where it meets an object of it before a call that makes one
   ("the type of C.x is not known yet here"). One that is not taken loses its hint, and is what it was. *)
let support : (Anys.key, unit) Hashtbl.t = Hashtbl.create 16
let () = reset_hook := (fun () -> Hashtbl.reset support)
let followed_operand fname = fname = "__call__" || List.mem fname (Lazy.force operator_methods) || List.mem fname item_methods || List.mem fname order_methods
let supporting () =
  let s = s () in
  let out = ref [] in
  for id = 0 to s.nfns - 1 do
    let f = s.fns.(id) in
    if (f.name = "__init__" || followed_operand f.name) && f.cls <> None && f.orig = id && fn_ok f then
      List.iter (fun (x : A.arg) ->
          let k = Anys.Local (f.u.path, Anys.at f.loc, x.name) in
          if x.annotation = None && not (Hashtbl.mem Anys.names k) && not (Hashtbl.mem rejected k) && not (Hashtbl.mem Anys.whole f.u.path) && hint_of k <> None then
            out := k :: !out) (own_params id)
  done;
  !out

(* The fields of the namedtuples that have a type: they are Anys by their class statement and not by an error, so they are tried with the others *)
let tuple_fields () =
  let s = s () in
  List.concat_map (fun c -> let k = s.classes.(c) in
                    if k.tuple_of = None || k.cu.std then []
                    else List.filter (fun k -> not (Hashtbl.mem Anys.names k) && candidate k) (List.map (fun (x, _) -> Anys.Field x) (field_sites k))) (List.init s.ncls Fun.id)
  |> List.sort_uniq compare

(* The hints of the names that are tried in this load, for the trees [units] as they are in it *)
let hints (units : unit_in list) : fn_hint list * var_hint list =
  if not !solved || (Hashtbl.length live = 0 && not !all_names) then ([], [])
  else begin
    let s = s () in
    let fns = ref [] and vars = ref [] in
    Hashtbl.reset Anys.unused_defaults;
    if !all_names then Hashtbl.reset live;
    let is_live k =
      if not !all_names then Hashtbl.mem live k
      else if Hashtbl.mem Anys.names k || Hashtbl.mem postponed k || not (candidate k) then false
      else (Hashtbl.replace live k (); true) in
    (* the first plain assignment of each name in a body, its nested functions and classes left out *)
    let firsts (body : A.stmt list) =
      let found = Hashtbl.create 8 in
      let rec go (b : A.stmt list) = List.iter (fun (x : A.stmt) -> match x.s with
          | A.Assign ([ { desc = A.Name n; _ } ], _) -> if not (Hashtbl.mem found n) then Hashtbl.replace found n x
          | A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) -> if not (Hashtbl.mem found n) then Hashtbl.replace found n { x with s = A.Pass }   (* (it has a hint) *)
          | A.FunctionDef _ | A.ClassDef _ -> ()
          | _ -> List.iter go (W.blocks x)) b in
      go body;
      Hashtbl.fold (fun n (x : A.stmt) acc -> match x.s with A.Assign _ -> (n, x) :: acc | _ -> acc) found [] in
    List.iter (fun (u : unit_in) ->
        if not u.std then begin
          let var key n (x : A.stmt) = if is_live key then Option.iter (fun t -> vars := { vu = u.cname; vloc = x.sloc; target = n; hint = t } :: !vars) (hint_of key) in
          let rec walk (b : A.stmt list) = List.iter (fun (x : A.stmt) -> match x.s with
              | A.FunctionDef d ->
                let at = Anys.at x.sloc in
                let params = List.filter_map (fun (a : A.arg) ->
                    let key = Anys.Local (u.path, at, a.name) in
                    if a.annotation = None && is_live key then begin
                      (match Hashtbl.find_opt fn_at_place (u.path, at) with
                       | Some id when can_go id a.name -> Hashtbl.replace Anys.unused_defaults (u.cname, a.aloc) ()
                       | _ -> ());
                      Option.map (fun t -> (a.aloc, t)) (hint_of key)
                    end else None) (all_params d.fargs) in
                let ret = let key = Anys.Result (u.path, at) in
                  if d.returns = None && d.fname <> "__init__" && is_live key then hint_of key else None in
                if params <> [] || ret <> None then fns := { fu = u.cname; floc = x.sloc; params; ret } :: !fns;
                List.iter (fun (n, st) -> if not (List.exists (fun (a : A.arg) -> a.name = n) (all_params d.fargs)) then var (Anys.Local (u.path, at, n)) n st) (firsts d.body);
                walk d.body
              | A.ClassDef c -> walk c.cbody
              | _ -> List.iter walk (W.blocks x)) b in
          walk u.ast.body;
          List.iter (fun (n, st) -> var (Anys.Global (u.path, n)) n st) (firsts u.ast.body)
        end) units;
    (* the fields *)
    for c = 0 to s.ncls - 1 do
      let k = s.classes.(c) in
      List.iter (fun (x, (st : A.stmt)) ->
          (* (a namedtuple's is in its class statement: tuple_type) *)
          if is_live (Anys.Field x) && k.tuple_of = None then
            Option.iter (fun t -> vars := { vu = k.cu.cname; vloc = st.sloc; target = "self." ^ x; hint = t } :: !vars) (field_hint c x))
        (if k.opaque || k.cu.std then [] else field_sites k)
    done;
    List.iter (fun (u : unit_in) ->
        List.iter (fun from ->
            let name = Anys.type_name from in
            let names t = Anys.names_word name t in
            if List.exists (fun (h : fn_hint) -> h.fu = u.cname && (List.exists (fun (_, t) -> names t) h.params || Option.fold ~none:false ~some:names h.ret)) !fns
            || List.exists (fun (h : var_hint) -> h.vu = u.cname && names h.hint) !vars then Anys.ask_import u.path from)
          (List.sort_uniq compare (Hashtbl.find_all foreign u.path))) units;
    (!fns, !vars)
  end

(* The type of the field [x] of the namedtuple whose statement is at [loc] of the module at [path], for the class that stands for it (Dynamic.named_tuples) *)
let () = Dynamic.field_type := (fun path loc x ->
    if not !solved || Hashtbl.mem Anys.whole path then None
    else begin
      let s = s () in
      let k = Anys.Field x in
      let live = if !all_names then not (Hashtbl.mem Anys.names k || Hashtbl.mem postponed k) && candidate k else Hashtbl.mem live k in
      if not live then None
      else match List.find_opt (fun c -> let k = s.classes.(c) in k.tuple_of <> None && k.cu.path = path && k.cloc = loc) (List.init s.ncls Fun.id) with
        (* (a class of another module has no name there) *)
        | Some c -> (match field_hint c x with Some t when not (Hashtbl.fold (fun _ from any -> any || Anys.names_word (Anys.type_name from) t) foreign false) -> Some t | _ -> None)
        | None -> None
    end)

(* Whether the solver has hints enough for the turned order: with few of them it ends as the present one, whose loads come on top
   (Front.load_program; docs/design/flow-types.md, 11) *)
let worth () =
  let s = s () in
  let all = ref 0 and hinted = ref 0 in
  let count k = incr all; if hint_of k <> None then incr hinted in
  for id = 0 to s.nfns - 1 do
    let f = s.fns.(id) in
    match f.body with
    | Def d when f.reached && not f.u.std && f.orig = id && Hashtbl.mem fn_at_place (f.u.path, Anys.at f.loc) ->
      let at = Anys.at f.loc in
      let own = own_params id in
      let written n = List.exists (fun (x : A.arg) -> x.name = n && (x.annotation <> None || not (List.memq x own))) (all_params d.fargs) in
      Hashtbl.iter (fun n () -> if not (written n) then count (Anys.Local (f.u.path, at, n))) f.locals;
      if d.returns = None && f.name <> "__init__" then count (Anys.Result (f.u.path, at))
    | _ -> ()
  done;
  Hashtbl.iter (fun k _ -> match k with
      | Glob (m, n) -> (match Hashtbl.find_opt s.by_cname m with
          | Some u when not u.std && (match (place k).v with
              | Of x -> not (S.exists (function Fn _ | Cls _ -> true | _ -> false) x
                             || not (S.is_empty x) && S.for_all (function Std _ -> true | _ -> false) x)   (* (a library's object, which the solver knows all the same) *)
              | Top -> true) -> count (Anys.Global (u.path, n))
          | _ -> ())
      | _ -> ()) (Hashtbl.copy s.places);
  let share = if !all = 0 then 100 else 100 * !hinted / !all in
  share >= 30 && (share >= 50 || !hinted >= 10)

let () = Anys.flow_untyped := (fun k -> !solved && hint_of k = None)
let () = Anys.flow_operand := (fun k fname ->
    !solved && followed_operand fname
    && (if !all_names then not (Hashtbl.mem Anys.names k || Hashtbl.mem postponed k) && candidate k else Hashtbl.mem live k))

(* The names among [tried] that the checked program [p] only ever makes Anys of: a parameter or a local, a field,
   the result of a function, each use of which is boxed. That costs more than the Any it was, so they are Anys
   again (Front.load_program). *)
let only_boxed (p : Hir.program) (tried : Anys.key list) : Anys.key list =
  let s = s () in
  let out = ref [] in
  let uses = Hashtbl.create 64 and boxed = Hashtbl.create 64 in
  let count t k = Hashtbl.replace t k (1 + Option.value (Hashtbl.find_opt t k) ~default:0) in
  let path md = Option.map (fun (u : unit_in) -> u.path) (Hashtbl.find_opt s.by_cname md) in
  let body md (loc : A.loc) (stmts : Hir.stmt list) =
    match path md with
    | None -> ()
    | Some here ->
      (* (what an expression is a use of: a local of this function, a field by its name, a function's result) *)
      let key (x : Hir.expr) = match x.e with
        | Hir.Local v -> Some (Anys.Local (here, Anys.at loc, v.vname))
        | Hir.Field (_, _, f) -> Some (Anys.Field f.fname)
        | Hir.Call ((Hir.Func f | Hir.Generic (f, _)), _, _) -> Option.map (fun p -> Anys.Result (p, Anys.at f.floc_)) (path f.fmod)
        | Hir.Call ((Hir.Method m | Hir.GenericMethod (m, _) | Hir.Super m), _, _) -> Option.map (fun p -> Anys.Result (p, Anys.at m.mloc)) (path m.mcls.cmod)
        | _ -> None in
      let rec expr (x : Hir.expr) =
        (match x.e with
         (* (an operand of its arithmetic is boxed in the tree alone: Lexpr_values.number_operation) *)
         | Hir.Call (Hir.Builtin { bk = Hir.AnyBox; _ }, [ y ], _) when y.ty = Hir.TInt || y.ty = Hir.TFloat || not (Types.number_or_none y.ty) -> Option.iter (count boxed) (key y)
         | _ -> ());
        Option.iter (count uses) (key x);
        List.iter expr (Hir.children x) in
      List.iter (Hir.iter_stmt (fun st -> List.iter expr (Hir.stmt_exprs st))) stmts in
  List.iter (fun (f : Hir.func) -> body f.fmod f.floc_ f.body) (Hir.program_funcs p);
  List.iter (fun (c : Hir.cls) -> List.iter (fun (m : Hir.meth) -> body c.cmod m.mloc m.mbody) c.methods) (Hir.program_classes p);
  Hashtbl.iter (fun k n -> if n = Hashtbl.find uses k && List.mem k tried && not (Hashtbl.mem support k) then out := k :: !out) boxed;
  List.sort_uniq compare !out

(* (where something else comes too and no type of it fits the hint, the program is refused: Hint_conflicts) *)
let () = if convert then Types.none_comes := (fun cname loc target ->
    if not !solved then !Wider_hints.level = All else (match !full_state with
        | Some s -> (match Hashtbl.find_opt s.values (cname, loc) with
            | Some (Of v) when S.equal v (S.singleton None_) -> true
            | _ when misfits cname loc target <> None -> false
            | Some v -> may_hold_none v | None -> !Wider_hints.level = All)
        | None -> false))

(* For `check --report=types`: where the program computes a name of an attribute, and the classes whose objects that reaches, whose types it
   loses; or why the program is not followed at all *)
let reach_lines () : string list =
  match !full_state with
  | Some s when !solved ->
    let name c = Syntax.Redefined.written_name (short s.classes.(c).cdef.cname) in
    let was = !st in
    st := Some s;
    Fun.protect ~finally:(fun () -> st := was) @@ fun () ->
    Hashtbl.fold (fun (file, line, n) (prefixes, classes, any) out ->
        let held = List.filter (fun c -> in_any c && List.exists (is_only c) !any) (List.init s.ncls Fun.id) in
        let reached = List.sort_uniq compare (List.map name (Hashtbl.fold (fun c () l -> c :: l) classes [] @ held)) in
        let which = match List.filter (fun p -> p <> "") prefixes with
          | ps when List.compare_lengths ps prefixes = 0 && ps <> [] -> Printf.sprintf "the attributes that begin with %s" (String.concat " or " ps)
          | _ -> "any attribute" in
        ((file, line, n), if reached = [] then Printf.sprintf "%s:%d: %s() computes a name: it reaches no class of the program" file line n
         else Printf.sprintf "%s:%d: %s() computes a name: it reaches %s of %s%s" file line n which (String.concat ", " reached)
             (if List.mem "" !any then ", as the object may be anything there" else "")) :: out) s.computed_at [] |> List.sort compare |> List.map snd
  | _ -> match !why_open with
    | Some why -> [ "the types are not followed from place to place: " ^ why ]
    | None -> []
