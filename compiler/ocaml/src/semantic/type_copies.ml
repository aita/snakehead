(* SPDX-License-Identifier: MIT *)
(* Types through a call (docs/design/dynamic-speed.md, 2): `size(3)` and `size("abc")` of a function without hints.

   A parameter of dynamic code that some calls give an int and others a str is an `int | str`, tested wherever it is
   used, or an Any where the body does not check so. Each call whose argument has one built-in type by the solver's sets
   (Flow) calls a copy of the function for that type, in which isinstance() of the parameter is known. A call whose
   argument may be of several types, None or an object of a class calls the function as it is written.

   The copies are those of Const_params: beside their function, with its name in a traceback. Which functions have such a
   parameter is known once the types are found, so the program is then loaded from the start with the copies ([on]), where the
   solver tells more: what a copy passes on has the types of its own parameters. A program without such a function, or
   without a call that has a copy, is loaded no more than before. One that does not pass so, or in which
   another name is an Any that was none, is loaded a last time without them ([barred]).

   A copy is made of a function whose body has nothing that tells the two apart: no def, class or lambda in it, no yield or
   await, no global statement; and that is only ever called, by the one name its def gives it. A parameter that it assigns has in the copy
   whatever types the solver finds from that call on, so isinstance() of it is asked as in the function. *)
module A = Syntax.Ast
module W = Syntax.Ast_walk
module H = H1.Tree
module C = Const_params

let most = 4   (* (of a function; of a program: Const_params.in_all. A call in a copy may have one of its own, C.rounds deep) *)

(* SNAKEHEAD_TYPE_COPIES=off: none. [on]: the program is loaded with them; [barred]: it did not pass so. Lifetime: one program *)
let on = ref false
let barred = ref false
exception Gave_up
let off () = !barred || !C.off || Sys.getenv_opt "SNAKEHEAD_TYPE_COPIES" = Some "off"

(* The functions with a parameter of several types, a union in its hint or an Any that isinstance() tests, by the file and
   the def's place: those parameters. Lifetime: one program *)
let wanted : (string * A.loc, string list) Hashtbl.t = Hashtbl.create 4
let round = ref 0
let reset () = if not !on then (Hashtbl.reset wanted; round := 0)

(* Whether the hint [t] says several types beside None *)
let several t =
  let rec members (e : A.expr) = match e.desc with
    | A.BinOp (a, A.BitOr, b) -> members a @ members b
    | A.Constant A.None_ -> []
    | _ -> [ e ] in
  String.contains t '|' && (match Syntax.Parse.expr_of_string t 0 (String.length t) 1 0 with
      | e -> List.compare_length_with (members e) 1 > 0
      | exception _ -> false)

(* The built-in type of a member of a set, where a copy may be for it (no Counter, which the solver has as a dict) *)
let builtin a = match a with
  | Flow_base.Int | Float | Bool | Str | Bytes | Tup _ -> Some (Flow_solve.type_name a)
  | Lst _ | Dct _ -> (match Flow_solve.type_name a with ("list" | "dict") as n -> Some n | _ -> None)
  | _ -> None

(* [f] of the solver's sets, those by the places of the program among them; [none] where it has none *)
let sets none f = match if !Flow.solved then !Flow_solve.full_state else None with
  | None -> none
  | Some s ->
    let hints = !Flow_base.st in
    Flow_base.st := !Flow_solve.full_state;
    Fun.protect ~finally:(fun () -> Flow_base.st := hints) (fun () -> f s)

(* ... or whether the solver has several for the parameter [n] of the def at [l]. (Asked of an Any that the body tests by isinstance():
   a copy knows the answers. Without that, CD, Havlak and Json had one copy each, still with Anys or of a rare call, for twice the loads.) *)
let several_solved cname (l : A.loc) n = sets false @@ fun s ->
  List.exists (fun id ->
      let f = s.fns.(id) in
      f.orig = id && f.u.cname = cname && f.loc = l
      && match Hashtbl.find_opt s.places (Flow_base.Var (id, n)) with
      | Some { v = Of x; _ } -> List.compare_length_with (List.sort_uniq compare (List.map builtin (Flow_base.S.elements (Flow_base.S.remove None_ x)))) 1 > 0
      | _ -> false) (List.init s.nfns Fun.id)

let note_wanted (r : Infer.result) =
  Hashtbl.reset wanted;
  let note (u : Infer.unit_in) (s : H.stmt) (f : H.funcdef) params =
    if Hashtbl.mem Types.mixed_mods u.cname || Hashtbl.mem Types.marked_mods u.cname then begin
      let a = f.fargs in
      let ps = List.filter_map (fun (x : H.arg) ->
          let is = match List.assoc_opt x.aloc params with
            | Some t -> several t
            | None -> Hashtbl.mem Anys.names (Anys.Local (u.path, Anys.at s.sloc, x.name)) && Infer.narrows f x.name && several_solved u.cname s.sloc x.name in
          if is then Some x.name else None) (a.posonlyargs @ a.args @ a.kwonlyargs) in
      if ps <> [] then Hashtbl.replace wanted (u.display, s.sloc) ps
    end in
  let filled = Hashtbl.create 64 in
  List.iter (fun (ff : Infer.fn_fill) -> match ff.forms with
      | fm :: _ -> Hashtbl.replace filled (ff.fu.cname, ff.fstmt.sloc) fm.params
      | [] -> ()) r.fns;
  List.iter (fun (u : Infer.unit_in) ->
      let def (s : H.stmt) = match s.s with
        | H.FunctionDef f -> note u s f (Option.value (Hashtbl.find_opt filled (u.cname, s.sloc)) ~default:[])
        | _ -> () in
      List.iter (fun (s : H.stmt) -> match s.s with H.ClassDef c -> List.iter def c.cbody | _ -> def s) u.ast.body) r.units

(* The one built-in type that the solver has for the expression at [l]; and for an argument, which in a copy may be one of its
   parameters, [known] *)
let solved cname (l : A.loc) = sets None @@ fun s ->
  match Hashtbl.find_opt s.values (cname, l) with
  | Some (Of x) -> (match List.sort_uniq compare (List.map builtin (Flow_base.S.elements x)) with [ t ] -> t | _ -> None)
  | _ -> None

let type_of cname known (e : A.expr) = match e.desc with
  | A.Name n when List.mem_assoc n known -> List.assoc_opt n known
  | _ -> match C.literal_type e with Some t -> Some t | None -> solved cname e.loc

(* The types of the parameters of the copy that [l] is in, but for those it assigns: the solver has what they are at a call *)
let known_at file (l : A.loc) =
  let k = A.constant_copy l and l' = A.written l in
  if k = 0 then []
  else Hashtbl.fold (fun (f, (def : A.loc)) cs acc ->
      if f <> file || l'.line < def.line || l'.line > def.end_line then acc
      else match List.find_opt (fun (c : C.copy) -> c.types <> [] && A.constant_copy (A.copied c.k def) = k) cs with
        | Some c -> c.known
        | None -> acc) C.copies []

(* The Anys of the program without the copies; and whether some other name is one with them, but for those of the copies and of the
   functions that have some. Lifetime: one program *)
let anys_before : (Anys.key, unit) Hashtbl.t = Hashtbl.create 16
let note_anys () = Hashtbl.reset anys_before; Hashtbl.iter (fun k () -> Hashtbl.replace anys_before k ()) Anys.names
let worse () =
  let copied = Hashtbl.fold (fun ((_, l) : string * A.loc) _ acc -> Anys.at l :: acc) C.copies [] in
  let other (_, col as at) = col < A.copy_columns && not (List.mem at copied) in
  Hashtbl.fold (fun (k : Anys.key) () any ->
      any || not (Hashtbl.mem anys_before k)
             && (let found = (match k with Local (_, at, _) | Result (_, at) -> other at | Global _ | Field _ -> true | Ends _ | Display _ -> false) in
                 if found && !Dynamic.why then prerr_endline ("copies for types: an Any that was none: " ^ Anys.text k);
                 found)) Anys.names false

(* What the call gives those parameters of [fn] whose type is known there *)
let given cname known (fn : C.fn) (args : A.expr list) (kws : A.keyword list) =
  let a = fn.f.fargs in
  let pos = a.posonlyargs @ a.args in
  let skip = if fn.cls <> None && not (C.is_static fn.f) then 1 else 0 in
  if List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) args || List.exists (fun (k : A.keyword) -> k.arg = None) kws then []
  else
    List.filter_map (fun p ->
        let index = List.find_index (fun (x : A.arg) -> x.name = p) pos in
        let default = match index with
          | Some i -> let from = List.length pos - List.length a.defaults in
            if i >= from then List.nth_opt a.defaults (i - from) else None
          | None -> Option.bind (List.find_index (fun (x : A.arg) -> x.name = p) a.kwonlyargs) (List.nth a.kw_defaults) in
        let passed = match Option.bind index (fun i -> if i < skip then None else List.nth_opt args (i - skip)) with
          | Some x -> Some x
          | None -> Option.map (fun (k : A.keyword) -> k.value) (List.find_opt (fun (k : A.keyword) -> k.arg = Some p) kws) in
        let t = match passed with
          | Some x -> type_of cname known x
          | None -> Option.bind default C.literal_type in
        match t, default with
        | Some t, Some d when C.default_of t d = None -> None
        | Some t, _ -> Some (p, t)
        | None, _ -> None) (List.sort compare fn.needs)

(* Whether the function may have copies, whatever the calls *)
let fits (u : C.unit_in) (f : A.funcdef) =
  let rec plain (s : A.stmt) = match s.s with
    | A.FunctionDef _ | A.ClassDef _ | A.Global _ | A.Nonlocal _ | A.Import _ | A.ImportFrom _ -> false
    | _ -> List.for_all (List.for_all plain) (W.blocks s) in
  let own n = u.imported n = None && C.bindings u n = [] && not (List.mem n (W.rebound_globals u.ast.body)) && not (C.bound_in f n) in
  not f.is_async && f.type_params = [] && f.fargs.vararg = None && f.fargs.kwarg = None
  && not (String.starts_with ~prefix:"__" f.fname || String.starts_with ~prefix:"$" f.fname)
  && List.for_all (fun (d : A.expr) -> match d.desc with A.Name ("staticmethod" | "classmethod") -> true | _ -> false) f.decorators
  && List.for_all plain f.body
  && not (List.exists (fun (e : A.expr) -> match e.desc with A.Lambda _ | A.Yield _ | A.YieldFrom _ | A.Await _ -> true | _ -> false)
            (List.concat_map C.inside (List.concat_map C.exprs f.body)))
  && C.plain_defaults f
  && List.for_all own ("isinstance" :: Syntax.Overloads.builtin_types)

(* Whether the body for [types] leaves out no statement that binds a name it still reads: that name would be the module's *)
let keeps_locals (f : A.funcdef) types =
  let body = C.for_types types f.body in
  let before = C.bound_inside f.body and after = C.bound_inside body in
  not (List.exists (fun (e : A.expr) -> match e.desc with A.Name n -> before n && not (after n) | _ -> false)
         (List.concat_map C.inside (List.concat_map C.exprs body)))

(* The names that some expression reads other than to call them: the function may be a value. One that a str of the program is
   counts where something is found by its name, or the names are listed (Unreached): `timed("size", t)` alone says nothing of size() *)
let used_as_values (units : C.unit_in list) =
  let found = Hashtbl.create 64 in
  let texts = Hashtbl.create 64 and by_text = ref false in
  let called n = if List.mem n Unreached.by_name || List.mem n Unreached.listing then by_text := true in
  let name n = called n; Hashtbl.replace found n () in
  let rec expr (e : A.expr) = match e.desc with
    | A.Call ({ desc = A.Name n; _ }, _, _) -> called n; List.iter expr (List.tl (W.children e))
    | A.Call ({ desc = A.Attribute (b, n); _ }, _, _) -> called n; expr b; List.iter expr (List.tl (W.children e))
    | A.Constant (A.Str s) -> List.iter (fun n -> Hashtbl.replace texts n ()) (Unreached.words s)
    | A.Name n -> name n
    | A.Attribute (b, n) -> name n; expr b
    | _ -> List.iter expr (W.children e) in
  List.iter (fun (u : C.unit_in) -> List.iter expr (List.concat_map C.exprs_all u.ast.body)) units;
  fun n -> Hashtbl.mem found n || (!by_text && Hashtbl.mem texts n)

(* Notes the copies of the functions [wanted] and the calls of them, after Const_params.find_stores. [cname]: a module's C++ name by its
   Python one, as the solver has it. Whether there are more than before: the program is to be loaded again. *)
let find ~cname (units : C.unit_in list) : bool =
  if off () || Hashtbl.length wanted = 0 || !round > C.rounds then false
  else begin
    let ours = List.filter (fun (u : C.unit_in) -> u.takes_part) units in
    let value = lazy (used_as_values units) in
    let methods = Hashtbl.create 64 and fns = ref [] in
    let candidate u cls (s : A.stmt) (f : A.funcdef) =
      match Hashtbl.find_opt wanted (u.C.file, s.sloc) with
      | Some needs when fits u f && not (Lazy.force value f.fname) -> fns := { C.u; cls; f; sloc = s.sloc; needs } :: !fns
      | _ -> () in
    List.iter (fun (u : C.unit_in) -> List.iter (fun (s : A.stmt) -> match s.s with
        | A.FunctionDef f -> if u.takes_part then candidate u None s f
        | A.ClassDef c -> List.iter (fun (m : A.stmt) -> match m.s with
            | A.FunctionDef f -> Hashtbl.add methods f.fname (); if u.takes_part then candidate u (Some c.cname) m f
            | _ -> ()) c.cbody
        | _ -> ()) u.ast.body) units;
    let fns = List.filter (fun (fn : C.fn) ->
        let n = fn.f.fname in
        if fn.cls = None then C.bound_once fn.u n
        else List.compare_length_with (Hashtbl.find_all methods n) 1 = 0 && not (Hashtbl.mem C.general n)
             && List.compare_length_with (Hashtbl.find_all C.stores n) 1 = 0 && not !C.by_name) !fns in
    let more = ref false in
    let copy_for (fn : C.fn) types =
      let key = (fn.u.file, fn.sloc) in
      let have = Option.value (Hashtbl.find_opt C.copies key) ~default:[] in
      let bound = C.bound_inside fn.f.body in
      let known = List.filter (fun (p, _) -> not (bound p)) types in
      if List.exists (fun (c : C.copy) -> c.types = []) have then None
      else match List.find_opt (fun (c : C.copy) -> c.types = types) have with
        | Some c -> Some c.name
        | None when List.length have >= most || !C.made >= C.in_all || not (keeps_locals fn.f known) -> None
        | None ->
          let k = List.fold_left (fun k (c : C.copy) -> max k (c.k + A.constant_copies_apart)) C.first have in
          let c = { C.k; name = Syntax.Overloads.variant k fn.f.fname; values = []; types; known; of_ = fn.f; reads = false } in
          incr C.made;
          Hashtbl.replace C.copies key (have @ [ c ]);
          Some c.name in
    if fns <> [] then
      C.calls_of units fns (fun u ~local:_ at n ~dotted fn args kws ->
          match given (cname u.name) (known_at u.file at) fn args kws with
          | [] -> ()
          | types -> Option.iter (fun c -> if C.note u at ~called:n ~dotted c then more := true) (copy_for fn types)) ours;
    if !more then incr round;
    !more
  end
