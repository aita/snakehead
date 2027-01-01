(* SPDX-License-Identifier: MIT *)
(* Attributes of dynamic code's objects that no __init__ gives a value (docs/design/dynamic-speed.md, 3): `self.color = c` in another
   method, `square.used = True` in a function. An object keeps such a one in a dictionary of its own. Where every value that a run of
   the checker sees stored has one type, the next load declares it a field of the class, as `color: int` in the class's body does: one
   that may be read before it is set.

   A guess, which the check of the next load judges: a statement that speaks of the attribute and fails takes the declaration away
   before anything else is made an Any for it (rejects), and the attribute is what it was. *)
open Hir

(* A type that outlives a load: a class by its name *)
type kept =
  | Nothing                                  (** None alone *)
  | Plain of ty                              (** int, float, bool, str, bytes, bytearray, an array *)
  | Many of [ `List | `Set | `Tuple ] * kept
  | Dict of kept * kept
  | Row of kept list
  | Object of string * string                (** the class's C++ module and name *)
  | Maybe of kept
  | Unsaid                                   (** the items of an empty list, set or dict: what is put into it says *)

type key = string * string * string          (** the class's module and name, the attribute *)

(* Lifetime: one program (reset); [stored] holds the types themselves, whose unfilled parts a run may yet fill *)
let stored : (key, ty list) Hashtbl.t = Hashtbl.create 16
let seen : (key, kept list) Hashtbl.t = Hashtbl.create 16
let given : (key, kept) Hashtbl.t = Hashtbl.create 16
let rejected : (string, unit) Hashtbl.t = Hashtbl.create 16

(* The attributes that some module deletes (del o.x, delattr(o, "x")), and whether one is deleted by a computed name: no field *)
let deleted : (string, unit) Hashtbl.t = Hashtbl.create 4
let any_deleted = ref false
let enabled = Sys.getenv_opt "SNAKEHEAD_LATE_FIELDS" <> Some "0"

let why = Sys.getenv_opt "SNAKEHEAD_DYNAMIC_WHY" <> None
let say what (_, n, f) = if why then prerr_endline (Printf.sprintf "  %s.%s: %s" n f what)

(* A program that asks an object for all its attributes (vars(o), o.__dict__) sees the order in which they were set, which only the
   dictionary has: none of its attributes is declared *)
let asked_whole (m : Syntax.Ast.module_) =
  let module A = Syntax.Ast in
  let module W = Syntax.Ast_walk in
  let rec expr (e : A.expr) = match e.desc with
    | A.Name ("vars" | "_dyn_vars_of" | "_dyn_vars_to_sort") (* (Dynamic.vars_name: the calls it wrote) *) | A.Attribute (_, "__dict__") | A.Constant (A.Str "__dict__") -> true
    | A.Lambda (_, b) -> expr b
    | _ -> List.exists expr (W.children e) in
  let rec stmt (s : A.stmt) = List.exists expr (W.own_exprs s) || List.exists stmt (match s.s with
      | A.FunctionDef d -> d.body
      | A.ClassDef c -> c.cbody
      | _ -> List.concat (W.blocks s)) in
  List.exists stmt m.body
let shown = ref false

(* The names that a class, or one above or below it, sets in its __init__ or has in its body, by the class's name in the source:
   none of them is an attribute to declare, as what they are given there was not noted *)
let set_by_family trees : string -> string -> bool =
  let module A = Syntax.Ast in
  let module W = Syntax.Ast_walk in
  let classes = Hashtbl.create 16 in   (* name -> the names of its bases, what it sets *)
  let rec stores (s : A.stmt) =
    let target (t : A.expr) = match t.desc with A.Attribute (_, n) -> [ n ] | A.Tuple ts | A.List ts -> List.concat_map (fun (t : A.expr) -> match t.desc with A.Attribute (_, n) -> [ n ] | _ -> []) ts | _ -> [] in
    (match s.s with
     | A.Assign (ts, _) -> List.concat_map target ts
     | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> target t
     | _ -> []) @ List.concat_map (List.concat_map stores) (W.blocks s) in
  let rec stmt (s : A.stmt) = match s.s with
    | A.ClassDef c ->
      let bases = List.filter_map (fun (b : A.expr) -> match b.desc with A.Name n | A.Attribute (_, n) -> Some n | _ -> None) c.bases in
      let own = List.concat_map (fun (s : A.stmt) -> match s.s with
          | A.FunctionDef f when f.fname = "__init__" -> List.concat_map stores f.body
          | A.FunctionDef f -> [ f.fname ]
          | _ -> Hashtbl.fold (fun n () acc -> n :: acc) (W.assigned_names [ s ]) []) c.cbody in
      let bs, os = Option.value (Hashtbl.find_opt classes c.cname) ~default:([], []) in
      Hashtbl.replace classes c.cname (bases @ bs, own @ os);
      List.iter stmt c.cbody
    | A.FunctionDef f -> List.iter stmt f.body
    | _ -> List.iter (List.iter stmt) (W.blocks s) in
  Hashtbl.iter (fun _ (_, (m : A.module_)) -> List.iter stmt m.body) trees;
  fun name f ->
    let seen = Hashtbl.create 8 in
    let rec sets n =
      not (Hashtbl.mem seen n) && begin
        Hashtbl.replace seen n ();
        match Hashtbl.find_opt classes n with
        | None -> false
        | Some (bases, own) -> List.mem f own || List.exists sets bases || Hashtbl.fold (fun d (bs, _) any -> any || (List.mem n bs && sets d)) classes false
      end in
    sets name

(* What is known of them now, to be known again in another program with the same classes (Front.go_on_from) *)
let kept () =
  let again t = let old = Hashtbl.copy t in fun () -> Hashtbl.reset t; Hashtbl.iter (Hashtbl.replace t) old in
  let seen = again seen and given = again given and rejected = again rejected and was = !shown in
  fun () -> seen (); given (); rejected (); shown := was
let reset () = shown := false; Hashtbl.reset stored; Hashtbl.reset seen; Hashtbl.reset given; Hashtbl.reset rejected; Hashtbl.reset deleted; any_deleted := false
let start_run () = Hashtbl.reset stored

(* What is put into the container in the attribute: a type of its own, so that it is joined with what is stored *)
let items_of = function
  | `Of (`List, t) -> TList t
  | `Of (`Set, t) -> TSet t
  | `Under (k, t) -> TDict (k, t)

(* A value of type [t] stored into the attribute [f] of an object of [c], which has no such field *)
let note (c : cls) f (t : ty) =
  if enabled && t <> TAny && not (!any_deleted || Hashtbl.mem deleted f) && not (Hashtbl.mem rejected f) then begin
    let k = (c.cmod, c.cname, f) in
    let ts = Option.value (Hashtbl.find_opt stored k) ~default:[] in
    if not (List.exists (Hir.equal_ty t) ts) then Hashtbl.replace stored k (t :: ts)
  end

let note_items c f = function
  | `Of (_, TAny) | `Under (_, TAny) | `Under (TAny, _) | `Under (TInt, _) -> ()
  | items -> note c f (items_of items)

exception Not_kept

let rec item (t : ty) = match keep t with Nothing -> Nothing | k -> k | exception Not_kept -> Unsaid
and keep (t : ty) = match t with
  | TNone -> Nothing
  | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ -> Plain t
  | TLiteral (t, _) -> keep t
  | TList t -> Many (`List, item t)
  | TSet t -> Many (`Set, item t)
  | TTupleOf t -> Many (`Tuple, keep t)
  | TDict (k, v) -> Dict (item k, item v)
  | TTuple ts -> Row (List.map keep ts)
  | TOptional t -> Maybe (keep t)
  | TUnion ([ TNone; t ] | [ t; TNone ]) -> Maybe (keep t)
  | TClass c when c.tparams = [] && c.targs = [] && not c.cbuiltin && c.chost = None -> Object (c.cmod, c.cname)
  | _ -> raise Not_kept

(* The one type of the values of two, or none *)
let rec join a b = match (a, b) with
  | a, b when a = b -> a
  | Unsaid, t | t, Unsaid -> t
  | Many (k, t), Many (l, u) when k = l && (t = Unsaid || u = Unsaid) -> Many (k, join t u)
  | Dict (k, v), Dict (l, w) when k = Unsaid || l = Unsaid -> Dict (join k l, join v w)
  | Nothing, Maybe t | Maybe t, Nothing -> Maybe t
  | Nothing, t | t, Nothing -> Maybe t
  | Maybe t, u when t = u -> Maybe t
  | u, Maybe t when t = u -> Maybe t
  | _ -> raise Not_kept

(* Whether a type says enough to be a hint *)
let rec said = function
  | Nothing | Unsaid -> false
  | Plain _ | Object _ -> true
  | Many (_, t) | Maybe t -> said t
  | Dict (k, v) -> said k && said v
  | Row ts -> List.for_all said ts

(* What the run saw, added to what is known: whether an attribute has a declaration that it had not, or another *)
let found_now : string list ref = ref []   (* (the attributes of the last call of [more] that changed) *)
let more trees =
  found_now := [];
  if Hashtbl.length stored > 0 && Hashtbl.fold (fun _ (_, m) any -> any || asked_whole m) trees false then shown := true;
  let found = ref false in
  let in_family = lazy (set_by_family trees) in
  if not !shown then
  Hashtbl.iter (fun ((_, n, f) as k) ts ->
      match List.map keep ts with
      | _ when Lazy.force in_family n f -> ()
      | exception Not_kept -> ()
      | ts when not (Hashtbl.mem rejected f) ->
        let ts = List.sort_uniq compare (ts @ Option.value (Hashtbl.find_opt seen k) ~default:[]) in
        Hashtbl.replace seen k ts;
        (match List.fold_left join (List.hd ts) (List.tl ts) with
         | exception Not_kept -> Hashtbl.replace rejected f (); if Hashtbl.mem given k then (Hashtbl.remove given k; found_now := f :: !found_now; found := true)
         | t when not (said t) -> ()
         | t -> if Hashtbl.find_opt given k <> Some t then (say "a field" k; Hashtbl.replace given k t; found_now := f :: !found_now; found := true))
      | _ -> ()) (Hashtbl.copy stored);
  !found

(* The declarations that failing statements speak of go: whether any did. [speaks (file, loc, message) f]: whether one does of .f *)
let rejects speaks failures =
  let gone = Hashtbl.fold (fun ((_, _, f) as k) _ acc -> if List.exists (fun x -> speaks x f) failures then (k, f) :: acc else acc) given [] in
  List.iter (fun (k, f) -> say "an attribute again" k; Hashtbl.remove given k; Hashtbl.replace rejected f ()) gone;
  gone <> []

(* The attributes to declare in [c], with their types; one of a class that is not loaded yet is left out *)
let of_class ~(find : string -> string -> cls option) (c : cls) : (string * ty) list =
  let rec made = function
    | Nothing -> TNone
    | Unsaid -> raise Not_kept
    | Plain t -> t
    | Many (`List, t) -> TList (made t)
    | Many (`Set, t) -> TSet (made t)
    | Many (`Tuple, t) -> TTupleOf (made t)
    | Dict (k, v) -> TDict (made k, made v)
    | Row ts -> TTuple (List.map made ts)
    | Maybe t -> or_none (made t)
    | Object (m, n) -> (match find m n with Some c -> TClass c | None -> raise Not_kept) in
  Hashtbl.fold (fun (m, n, f) t acc ->
      (* (one that something may store any value into, a computed setattr(), is an Any: Anys.close) *)
      if m = c.cmod && n = c.cname && not (Hashtbl.mem Anys.names (Anys.Field f)) then (match made t with t -> (f, t) :: acc | exception Not_kept -> acc) else acc) given []
  |> List.sort (fun (a, _) (b, _) -> compare a b)

(* Whether the innermost statement of a module at [l] names an attribute `.f` *)
let statement_speaks (m : Syntax.Ast.module_) (l : Syntax.Ast.loc) f =
  let module A = Syntax.Ast in
  let module W = Syntax.Ast_walk in
  let rec names (e : A.expr) = (match e.desc with A.Attribute (_, n) -> n = f | _ -> false) || List.exists names (W.children e) in
  let holds (s : A.stmt) = s.sloc.line <= l.line && l.line <= s.sloc.end_line in
  let inner (s : A.stmt) = match s.s with
    | A.FunctionDef d -> d.body
    | A.ClassDef c -> c.cbody
    | _ -> List.concat (W.blocks s) in
  let rec at (s : A.stmt) = match List.filter holds (inner s) with
    | [] -> List.exists names (W.own_exprs s)
    | within -> List.exists at within in
  List.exists at (List.filter holds m.body)

(* Whether a message has `.f` as a word *)
let text_speaks m f =
  let w = "." ^ f in
  let n = String.length w and len = String.length m in
  let part = function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false in
  let rec from i = i + n <= len && ((String.sub m i n = w && (i + n = len || not (part m.[i + n]))) || from (i + 1)) in
  from 0
