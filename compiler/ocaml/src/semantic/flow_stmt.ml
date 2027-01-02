(* SPDX-License-Identifier: MIT *)
(* The flow of types (Flow): statements. *)

open Flow_base
open Flow_places
open Flow_names
open Flow_std
open Flow_attributes
open Flow_expr
module A = Syntax.Ast
module W = Syntax.Ast_walk

(* Whether a body may come to its end *)
let falls (body : A.stmt list) = Bare_hints.falls body

let decorator_kind (ds : A.expr list) =
  match List.filter (fun d -> not (transparent d || is_cpp d)) ds with
  | [] -> Some Plain
  | [ { desc = A.Name "staticmethod"; _ } ] -> Some Static
  | [ { desc = A.Name "classmethod"; _ } ] -> Some Class_method
  | [ { desc = A.Name "property"; _ } ] -> Some Getter
  | [ { desc = A.Attribute (_, "setter"); _ } ] -> Some Setter
  | _ -> None

(* Whether a body leaves the block it is in at its end: what follows an `if` of such a body is under the test's
   other side *)
let rec leaves (body : A.stmt list) =
  match List.rev body with
  | [] -> false
  | (s : A.stmt) :: _ -> (match s.s with
      | A.Return _ | A.Raise _ | A.Break | A.Continue -> true
      | A.If (_, a, b) -> leaves a && leaves b
      | _ -> false)

(* What a clause that names the exceptions [x] may catch: the built-in ones and the libraries', by the name alone, and the
   objects of the program's classes *)
let rec caught (ctx : ctx) (x : A.expr) =
  let s = s () in
  let of_program p =
    ignore (get (Shape (-1)));
    let ks = List.init s.ncls (fun i -> s.classes.(i)) in
    if List.exists (fun k -> k.raised_) ks then Top
    else of_list (List.filter_map (fun k -> if k.made && not k.opaque && p k then Some (Obj (k.cid, 0)) else None) ks) in
  match x.desc with
  | A.Tuple xs -> joins (List.map (caught ctx) xs)
  | A.Name n when Hashtbl.mem (Lazy.force exceptions) n && (match resolve ctx n with Builtin _ -> true | _ -> false) ->
    join (one (Exc n)) (of_program (fun k -> List.exists (fun m -> exc_below m n) k.excs))
  | _ ->
    (match eval ctx x with
     | Of cs when not (S.is_empty cs) && S.for_all (function Cls c -> not (cls_of c).opaque | _ -> false) cs ->
       of_program (fun k -> S.exists (function Cls c -> List.mem c k.mro | _ -> false) cs)
     | Of cs when S.is_empty cs -> none
     | _ -> Top)

(* What a statement beside a class gives the variable that Dynamic has made of an attribute of the body (Dynamic.class_attrs and, for a
   method under a decorator in an Enum, Dynamic.enums): the class and its objects have it as the attribute *)
let class_attribute (u : unit_in) (t : A.expr) v =
  match t.desc with
  | A.Name n -> (match Syntax.Made.parts n with
      | Some (kind, [ c; attr ]) when kind = Syntax.Made.class_attr ->
        let s = s () in
        for i = 0 to s.ncls - 1 do
          let k = s.classes.(i) in
          if k.cdef.cname = c && k.cu.cname = u.cname then add (Cattr (i, attr)) v
        done
      | _ -> ())
  | _ -> ()

(* A function or a class goes to the decorators [ds]: to the standard modules that they are of, or to what may be anything *)
let decorated (ctx : ctx) (ds : A.expr list) v =
  List.iter (fun (d : A.expr) ->
      let f = match d.desc with A.Call (f, _, _) -> f | _ -> d in
      match f.desc with
      | A.Name n -> (match resolve ctx n with
          | Place (Glob (m, _)) -> (match Hashtbl.find_opt (s ()).by_cname m with Some u when u.std -> given_to u.py v; put_out u.py | _ -> to_any v)
          | Builtin _ -> ()
          | _ -> to_any v)
      | _ -> to_any v) ds

(* Whether a NamedTuple's body, or that of a class below one, leaves its objects the tuples that they are: its methods are of names of its own *)
let named_body ~fs (c : A.classdef) =
  let fine n = (not (special n) || List.mem n named_special) && not (List.mem n named_own) in
  List.for_all (fun (x : A.stmt) -> match x.s with
      | A.FunctionDef d -> fine d.fname && not (List.mem d.fname fs)
      | A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) -> List.mem n fs
      | A.Assign ([ { desc = A.Name n; _ } ], _) -> fine n && not (List.mem n fs)
      | A.Pass | A.Expr { desc = A.Constant _; _ } -> true
      | _ -> false) c.cbody

let rec stmts (ctx : ctx) (b : A.stmt list) =
  match b with
  | [] -> ()
  | st :: rest ->
      let after = stmt_then ctx st in
      (* (`if x.is_point(): return ...`, where every x is one: nothing comes past it) *)
      let on = match st.s with
        | A.If (c, a, b) when rest <> [] && leaves a <> leaves b ->
          (match settled ctx c with
           | Some answers -> side ctx (List.mem (leaves b) answers) rest
           | None -> side ctx true rest)
        | _ -> true in
      if on then stmts after rest

(* A statement; what is known past it *)
and stmt_then (ctx : ctx) (st : A.stmt) =
      (* (what a test said of a name holds up to the statement that assigns it: in a statement with bodies, the
         assignment may come before a use, in a round of a loop) *)
      let bound = lazy (binds [ st ]) in
      let without ctx =
        let kept (n, _) = not (Hashtbl.mem (Lazy.force bound) n) in
        if ctx.narrow = [] && ctx.last = [] then ctx else { ctx with narrow = List.filter kept ctx.narrow; last = List.filter kept ctx.last } in
      let compound = match st.s with A.If _ | A.While _ | A.For _ | A.Try _ | A.With _ | A.Match _ -> true | _ -> false in
      let ctx = if compound then without ctx else ctx in
      stmt ctx st;
      let before = ctx in
      let ctx = without ctx in
      let ctx = match st.s with A.Assign ([ { desc = A.Name n; _ } ], x) -> { ctx with last = (n, (ctx.in_cls = None && lone ctx.f n st.sloc, lazy (eval before x))) :: ctx.last } | _ -> ctx in
      match st.s with
      | A.If (c, a, b) when leaves a <> leaves b ->
        let yes, no = cond ctx c in
        let l = List.filter (fun (n, _) -> not (Hashtbl.mem (Lazy.force bound) n)) (if leaves a then no else yes) in
        under_ ctx l
      (* (`x.name` first of all in a statement: what follows is reached where x was no None, which has no such name) *)
      | A.Expr e | A.Assign (_, e) | A.AugAssign (_, _, e) ->
        let object_of (e : A.expr) = match e.desc with
          | A.Call ({ desc = A.Attribute ({ desc = A.Name n; _ }, a); _ }, _, _) | A.Attribute ({ desc = A.Name n; _ }, a)
            when not (special a) && narrowable ctx n && not (Hashtbl.mem (Lazy.force bound) n) -> [ (n, fun a -> a <> None_) ]
          | _ -> [] in
        under_ ctx (object_of e)
      | _ -> ctx

and stmt (ctx : ctx) (st : A.stmt) =
  let ev = eval ctx in
  let u = (fn_of ctx.f).u in
  if !why then at_line := st.sloc.line;
  if A.in_loop_copy st.sloc then ()   (* (a loop written twice: the loop itself is beside it) *)
  else match st.s with
    | A.Expr { desc = A.Call ({ desc = A.Name n; _ }, _, _); _ } when n = Names.copied -> ()   (* (the classes go nowhere by it) *)
    | A.Expr x -> (match x.desc with A.Call _ -> Hashtbl.replace (s ()).inert (u.cname, x.loc) () | _ -> ()); ignore (ev x)
    | A.Assign ([ { desc = A.Name n; _ } ], x) when ctx.in_cls = None && lone ctx.f n st.sloc ->
      let v = ev x in
      (match resolve ctx n with Place k -> Hashtbl.add (s ()).lone_given k v | Builtin _ -> ())
    | A.Assign (ts, x) ->
      let v = ev x in
      List.iter (fun t -> class_attribute u t v) ts;
      (match ctx.in_cls with
       | Some c when (cls_of c).enum && List.for_all (fun (t : A.expr) -> match t.desc with A.Name n -> not (special n) && n <> "_ignore_" | _ -> false) ts
                     && (match v with Of s -> not (S.exists (function Fn _ | Bound _ | Bound_cls _ | Cls _ -> true | _ -> false) s) | Top -> true) ->
         (* (an Enum's member: its value, or the items of a tuple, go to the class's __init__) *)
         leave v; made c;
         Option.iter (List.iter (fun m -> ignore (call_fn (inst m 0) [ one (Obj (c, 0)) ] [] ~star:true))) (static_binding c "__init__");
         List.iter (fun t -> assign ctx t (one (Obj (c, 0)))) ts
       | _ -> List.iter (fun t -> assign ctx t v) ts)
    | A.AnnAssign ({ desc = A.Name _; loc }, { desc = A.Name "Any"; _ }, Some { desc = A.Constant A.None_; loc = l }, _) when l = loc -> ()   (* (Dynamic's declaration) *)
    | A.AnnAssign (t, ann, x, _) ->
      Option.iter (fun x ->
          (* (a value of a class's body, which Class_consts has put beside the class, reads the body's functions) *)
          let of_body = match t.desc with
            | A.Name n -> (match Syntax.Made.parts n with
                | Some (kind, [ c; _ ]) when kind = Syntax.Made.class_const ->
                  let s = s () in
                  List.find_opt (fun i -> s.classes.(i).cdef.cname = c && s.classes.(i).cu.cname = u.cname) (List.init s.ncls Fun.id)
                | _ -> None)
            | _ -> None in
          let v = match of_body with Some _ when ctx.in_cls = None -> eval { ctx with in_cls = of_body } x | _ -> ev x in
          class_attribute u t (if annotation u (Some ann) = Unknown then Top else v);
          let a = annotation u (Some ann) in
          if lost a v then leave v;
          assign ctx t (under a v)) x
    | A.AugAssign (t, op, x) ->
      let l = ev t in
      let r = ev x in
      (* (a list, a set or a dict is changed where it is) *)
      let held = function Lst _ | St _ | Dct _ -> true | Obj (c, _) -> (cls_of c).below_list && (op = A.Add || op = A.Mult) | _ -> false in
      (match l with
       | Top -> asked_by_name (op_name op); to_any r; leave r; gives ctx st.sloc Top; assign ctx t Top
       | Of s ->
         S.iter (function
             | Obj (c, x) when (cls_of c).below_list && op = A.Add -> add (Elem (own_items c x)) (items r)
             | Lst g | St g as a -> if op <> A.Add then moved_items (one a); add (Elem g) (items r)
             | Dct g -> add (Dkey g) Top; add (Elem g) Top; leave r
             | _ -> ()) s;
         let rest = S.filter (fun a -> not (held a)) s in
         (* (an object's __radd__ is asked before the list's own +=) *)
         let reflected = (match r with
             | Top -> if S.exists held s then asked_by_name (op_name op); none
             | Of y -> let objects = S.filter (function Obj _ -> true | _ -> false) y in
               if S.is_empty objects || not (S.exists held s) then none
               else joins (List.map (function
                   | Obj (c, x) as b -> (match own_method c x ("__r" ^ op_name op ^ "__") [ one b; Of (S.filter held s) ] with
                       | Some (Of s) -> Of (S.remove Not_impl s) | Some Top -> Top | None -> none)
                   | _ -> none) (S.elements objects))) in
         (* (of an object it is __iadd__ and the like, else the operator's method) *)
         let own = joins (List.map (function
             | Obj (c, x) as a -> (match own_method c x ("__i" ^ op_name op ^ "__") [ one a; r ] with
                 | Some (Of s) -> Of (S.remove Not_impl s) | Some Top -> Top | None -> none)
             | _ -> none) (S.elements rest)) in
         let v = joins [ Of (S.filter held s); reflected; (if S.is_empty rest then none else match joined u st.sloc op (Of rest) r with Some v -> v | None -> binop op (Of rest) r); own ] in
         let v = power u st.sloc op (Of s) r v in
         gives ctx st.sloc v;
         assign ctx t v)
    | A.Return x -> add (Ret ctx.f) (match x with Some x -> ev x | None -> one None_)
    | A.If (c, a, b) ->
      ignore (ev c);
      let yes, no = cond ctx c in
      let on answer body = match settled ctx c with Some answers -> side ctx (List.mem answer answers) body | None -> side ctx true body in
      if on true a then stmts (under_ ctx yes) a;
      if on false b then stmts (under_ ctx no) b
    | A.While (c, a, b) -> ignore (ev c); let yes, no = cond ctx c in stmts (under_ ctx yes) a; stmts (under_ ctx no) b
    | A.For (t, it, a, b) ->
      let v = items (ev it) in
      note_target ctx t; assign ctx t v;
      let v = match t.desc with A.Tuple _ | A.List _ -> as_tuples v | _ -> v in
      (* (in the body its targets hold what this loop gives them, not what other loops of the function give the same names) *)
      let part = match t.desc, v with
        | A.Name _, _ -> [ (t, v) ]
        | (A.Tuple ts | A.List ts), Of x when not (List.exists (fun (t : A.expr) -> match t.desc with A.Starred _ -> true | _ -> false) ts) ->
          let n = List.length ts in
          List.mapi (fun i t -> (t, joins (List.map (function
              | Tup (g, m) -> if m = n then get (Item (g, i)) else none
              | Lst g -> at_place g i
              | x -> items (one x)) (S.elements x)))) ts
        | _ -> [] in
      let held = List.filter_map (fun ((t : A.expr), v) -> match t.desc, v with
          | A.Name n, Of x when narrowable ctx n && W.binding_sites a n = 0 -> Some (n, among x)
          | _ -> None) part in
      stmts (under_ { ctx with loops = (t, it, a) :: ctx.loops } held) a; stmts ctx b
    | A.With (its, b) ->
      List.iter (fun (w : A.withitem) -> let v = ev w.context_expr in
                  Option.iter (fun t ->
                      (* (what its __enter__ gives, which runs with the first object of the class: made) *)
                      assign ctx t (match v with
                          | Top -> Top
                          | Of x -> joins (List.map (function
                              | Std (m, c) -> std_member ~called:true m c "__enter__"
                              | Obj (c, x) as a -> Option.value (own_method c x "__enter__" [ one a ]) ~default:(if (cls_of c).outside then Top else none)
                              | None_ | Int | Float | Bool | Str | Bytes -> none   (* (a TypeError) *)
                              | a -> leave_atom a; Top) (S.elements x)))) w.optional_vars) its;
      stmts ctx b
    | A.Raise (x, y) -> List.iter (Option.iter (fun x -> let v = ev x in note_gone (s ()).raised v; leave v)) [ x; y ]
    | A.Try (b, hs, o, f) ->
      stmts ctx b;
      List.iter (fun (h : A.handler) ->
          Option.iter (fun x -> ignore (ev x)) h.htype;
          if h.hname <> None then (s ()).catches <- true;
          Option.iter (fun n -> match resolve ctx n with Place k -> add k (match h.htype with Some x -> caught ctx x | None -> Top) | Builtin _ -> ()) h.hname;
          stmts ctx h.hbody) hs;
      stmts ctx o; stmts ctx f
    | A.Assert (x, y) -> ignore (ev x); Option.iter (fun x -> ignore (ev x)) y
    | A.Delete ts ->
      List.iter (fun (t : A.expr) ->
          List.iter (fun x -> ignore (ev x)) (W.children t);
          match t.desc with
          | A.Subscript (o, i) -> moved_items (ev o); goes ~star:false [ ev i ]   (* (a __delitem__'s parameter) *)
          | A.Attribute (_, n) -> deletes n
          | _ -> ()) ts
    | A.Import als | A.ImportFrom (_, als, _) ->
      (* (a name that the module's imports bind is the other module's variable: resolve) *)
      List.iter (fun (a : A.alias) ->
          let n = match a.asname with Some n -> n | None -> List.hd (String.split_on_char '.' a.aname) in
          match resolve ctx n with
          | Place (Glob (m, x) as k) when m = u.cname && x = n ->
            add k (match List.assoc_opt n u.imports with
                | Some (m, x) -> (match Hashtbl.find_opt (s ()).units m with Some v -> (match global v x 0 with Place k -> get k | Builtin _ -> Top) | None -> Top)
                | None -> Top)
          | Place (Var _ as k) -> add k Top
          | _ -> ()) als
    | A.Global _ | A.Nonlocal _ | A.Pass | A.Break | A.Continue -> ()
    | A.Match (x, cases) ->
      leave (ev x);
      List.iter (fun (c : A.match_case) ->
          List.iter (fun x -> ignore (ev x)) (W.pattern_exprs c.pattern);
          List.iter (fun n -> match resolve ctx n with Place k -> add k Top | Builtin _ -> ()) (W.pattern_names c.pattern);
          Option.iter (fun x -> ignore (ev x)) c.guard;
          stmts ctx c.mbody) cases
    | A.FunctionDef d ->
      List.iter (fun x -> ignore (ev x)) d.decorators;
      let kind = decorator_kind d.decorators in
      let id = new_fn u st.sloc (Def d) d.fname ~parent:(match (fn_of ctx.f).body with Module _ -> None | _ -> Some ctx.f)
          ~cls:ctx.in_cls ~kind:(Option.value kind ~default:Plain) in
      defaults ctx id d.fargs;
      let s = s () in
      (match ctx.in_cls, kind with
       | Some c, Some k ->
         let k_ = cls_of c in
         let table = if k = Setter then k_.setters else k_.methods in
         if not (List.mem id (Hashtbl.find_all table d.fname)) then begin
           Hashtbl.add table d.fname id;
           Hashtbl.add s.methods_named d.fname id;
           !new_named ();
           (* (the enum module calls these of an Enum's) *)
           let of_enum = k_.enum && List.mem d.fname [ "_generate_next_value_"; "_missing_" ] in
           if Hashtbl.mem s.wild_read d.fname || k_.opaque || of_enum || (k = Setter && Hashtbl.mem s.wild_stored d.fname) then open_fn ~self:true id;
           (* (an object of the class is there already: an Enum's members, which its body makes before its methods) *)
           if k_.made then made ~again:true c;
           if Hashtbl.mem s.left c || Hashtbl.mem s.strange c then (lib_uses c; operated c) else if k_.action || Hashtbl.mem s.lib_of c then lib_uses c;
           if in_any c then read_computed c
         end
       | _, None ->
         (* (each decorator is called with what the one below it gives; the name holds anything all the same) *)
         ignore (List.fold_left (fun v (x : A.expr) -> match x.desc with
             | A.Name ("staticmethod" | "classmethod" | "property") | A.Attribute (_, ("setter" | "getter" | "deleter")) -> v
             | _ -> join Top (call_value (ev x) [ v ] [] ~star:false)) (one (Fn id)) (List.rev d.decorators));
         decorated ctx d.decorators (one (Fn id)); given_any (); open_fn ~self:true id; (match resolve ctx d.fname with Place k -> add k Top | Builtin _ -> ())
       | None, Some _ -> (match resolve ctx d.fname with Place k -> add ~def:true k (one (Fn id)) | Builtin _ -> ()))
    | A.ClassDef c -> class_def ctx st c

and class_def (ctx : ctx) (st : A.stmt) (c : A.classdef) =
  let s = s () in
  let maker_read () = s.replaces || List.exists (Hashtbl.mem s.wild_read) named_makers in
  let f = fn_of ctx.f in
  let u = f.u in
  let cid = match Hashtbl.find_opt s.cls_at (u.cname, st.sloc) with
    | Some cid -> cid
    | None ->
      let cid = s.ncls in
      let k = { cid; cu = u; cdef = c; cloc = st.sloc; top = (match f.body with Module _ -> ctx.in_cls = None | _ -> false);
                bases = []; outside = false; excs = []; raised_ = false; opaque = false; mro = [ cid ]; methods = Hashtbl.create 8; setters = Hashtbl.create 1;
                binds = binds c.cbody; made = false; any_makes = false; below_list = false; tuple_of = None; enum = false; action = false; above_std = []; split = Hashtbl.mem split_classes (u.cname, st.sloc) } in
      if cid >= Array.length s.classes then s.classes <- Array.append s.classes (Array.make (max 16 cid) k);
      s.classes.(cid) <- k; s.ncls <- cid + 1;
      Hashtbl.replace s.cls_at (u.cname, st.sloc) cid;
      cid in
  let k = cls_of cid in
  let was = (k.mro, k.outside, k.opaque, k.action) in
  List.iter (fun b -> ignore (get (Shape b))) k.bases;
  (* abc's ABC, which leaves a class's objects as they are; not in a program that registers classes *)
  let is_abc (e : A.expr) = (match e.desc with
      | A.Name n -> (match global u n 0 with
          | Place (Glob (m, x)) -> x = "ABC" && (match Hashtbl.find_opt s.by_cname m with Some v -> v.std && v.py = "abc" | None -> false)
          | _ -> false)
      | A.Attribute ({ desc = A.Name "abc"; _ }, x) ->
        x = "ABC" && W.binding_sites u.ast.body "abc" = 0
        && List.exists (fun (st : A.stmt) -> match st.s with A.Import als -> List.exists (fun (a : A.alias) -> a.aname = "abc" && a.asname = None) als | _ -> false) u.ast.body
      | _ -> false) && not (registers ()) in
  let opaque = ref (List.exists (fun d -> not (transparent d)) c.cdecorators || c.keywords <> []
                    || List.exists (fun n -> Hashtbl.mem k.binds n && not (n = "__slots__" && slots c <> None)) unfollowed) in
  List.iter (fun x -> ignore (eval ctx x)) c.cdecorators;
  if List.exists (fun d -> not (transparent d)) c.cdecorators then decorated ctx c.cdecorators (one (Cls cid));
  let above m = if not (List.mem m k.above_std) then (k.above_std <- m :: k.above_std; put_out m) in
  (* (a parser or an action of the program's own does what it does) *)
  let plain_action = not !opaque && List.length c.bases = 1 in
  let below_parser (b : A.expr) =
    if Hashtbl.mem s.uses "argparse" then match of_argparse ctx b with
      | Some n when String.ends_with ~suffix:"Formatter" n || String.ends_with ~suffix:"Error" n -> ()
      | Some "Action" when plain_action -> ()
      | Some _ -> unparsed ()
      | None -> if List.mem "*" k.above_std then unparsed () in
  List.iter below_parser c.bases;
  (* (an object of the class is no object of argparse's that is not followed) *)
  List.iter (fun (b : A.expr) -> if plain_action && Hashtbl.mem s.uses "argparse" && of_argparse ctx b = Some "Action" then Hashtbl.replace s.inert (u.cname, b.loc) ()) c.bases;
  List.iter (fun (b : A.expr) ->
      match b.desc, eval ctx b with
      | A.Name "object", _ -> ()
      | _ when is_abc b -> ()
      | _, Top when plain_action && of_argparse ctx b = Some "Action" ->
        k.action <- true;
        if not (List.mem "argparse" k.above_std) then k.above_std <- "argparse" :: k.above_std
      (* (a class below list that adds methods of its own names: what a list does is done with its items) *)
      | A.Name "list", _ when (match resolve ctx "list" with Builtin _ -> true | _ -> false)
                              && not (List.exists (fun (st : A.stmt) -> match st.s with A.FunctionDef d -> special d.fname || List.mem d.fname list_names | _ -> false) c.cbody)
                              && not (Hashtbl.fold (fun n () any -> any || special n && n <> "__slots__" && n <> "__doc__" || List.mem n list_names) k.binds false) ->
        k.below_list <- true
      | A.Name n, Top when Hashtbl.mem (Lazy.force exceptions) n && (match resolve ctx n with Builtin _ -> true | _ -> false) ->
        k.outside <- true;
        if not (List.mem n k.excs) then k.excs <- n :: k.excs
      (* (the enum module's classes: what they give an Enum beside its members is not followed) *)
      (* (typing.NamedTuple: the fields are the names that the body declares. What its body gives another meaning is not followed) *)
      | A.Name n, _ when List.length c.bases = 1 && c.keywords = [] && c.cdecorators = [] && (match global u n 0 with
          | Place (Glob (m, "NamedTuple")) -> (match Hashtbl.find_opt s.by_cname m with Some v -> v.std && v.py = "typing" | None -> false)
          | Builtin n -> n = "NamedTuple"
          | _ -> false) && not (registers ()) ->
        let fs = List.filter_map (fun (x : A.stmt) -> match x.s with A.AnnAssign ({ desc = A.Name f; _ }, _, _, _) -> Some f | _ -> None) c.cbody in
        let any (x : A.stmt) = match x.s with A.AnnAssign (_, h, _, _) -> h.desc = A.Name "Any" | _ -> true in
        if not (named_body ~fs c) || List.length (List.sort_uniq compare fs) <> List.length fs || not (List.for_all any c.cbody) then opaque := true
        else begin
          k.tuple_of <- Some fs;
          if not !opaque && maker_read () then named_open cid
        end
      | A.Name n, Top when (match global u n 0 with
          | Place (Glob (m, x)) -> List.mem x [ "Enum"; "IntEnum"; "StrEnum"; "Flag"; "IntFlag" ]
                                   && (match Hashtbl.find_opt s.by_cname m with Some v -> v.std && (v.py = "enum" || v.py = "_enum" || v.py = "_flags") | None -> false)
          | Builtin _ -> List.mem n [ "Enum"; "IntEnum"; "StrEnum" ]   (* (the compiler's own enum) *)
          | _ -> false) -> k.outside <- true; k.enum <- true
      | _, Of s when S.cardinal s = 1 && (match S.choose s with Cls _ -> true | _ -> false) ->
        let b = (match S.choose s with Cls b -> b | _ -> assert false) in
        if not (List.mem b k.bases) then k.bases <- k.bases @ [ b ];
        if (cls_of b).opaque then opaque := true;
        if (cls_of b).below_list then begin
          k.below_list <- true;
          if List.exists (fun (st : A.stmt) -> match st.s with A.FunctionDef d -> special d.fname || List.mem d.fname list_names | _ -> false) c.cbody then opaque := true
        end;
        Option.iter (fun fs ->
            k.tuple_of <- Some fs;
            if List.length c.bases > 1 || not (named_body ~fs:[] c) || List.exists (Hashtbl.mem k.binds) fs || List.exists (fun f -> Hashtbl.mem k.methods f) fs then opaque := true
            else if maker_read () then named_open cid) (cls_of b).tuple_of;
        if (cls_of b).outside then k.outside <- true;
        if (cls_of b).raised_ then k.raised_ <- true;
        List.iter (fun n -> if not (List.mem n k.excs) then k.excs <- n :: k.excs) (cls_of b).excs;
        if (cls_of b).action then begin
          if !opaque || List.length c.bases > 1 then (opaque := true; unparsed ());
          k.action <- true; k.above_std <- (cls_of b).above_std
        end
        else List.iter above (cls_of b).above_std;
        if (cls_of b).enum then k.enum <- true
      | _, Of s when S.is_empty s -> ()   (* (not known yet) *)
      | _, v ->
        (let b = match b.desc with A.Subscript (b, _) -> b | _ -> b in
         match (match b.desc with A.Name n -> resolve ctx n | _ -> Builtin "") with
         | Place (Glob (m, _)) when (match Hashtbl.find_opt s.by_cname m with Some v -> v.std | None -> false) -> above (Hashtbl.find s.by_cname m).py
         (* (a built-in, or a class of collections.abc, which are the compiler's) *)
         | Builtin n when n <> "" -> ()
         (* (a class of the program's that is not followed) *)
         | Place (Glob (m, n)) when (match get (Glob (m, n)) with Top -> true | Of x -> S.cardinal x = 1) ->
           let named = List.filter (fun (d : cls) -> d.top && d.cu.cname = m && d.cdef.cname = n) (List.init s.ncls (fun i -> s.classes.(i))) in
           let once = match Hashtbl.find_opt s.by_cname m with
             | Some v -> (match List.filter (fun x -> Hashtbl.mem (binds [ x ]) n) v.ast.body with [ { s = A.ClassDef _; _ } ] -> true | _ -> false)
             | None -> false in
           if named = [] || not once then above "*" else List.iter (fun (d : cls) -> List.iter above d.above_std) named
         | _ -> above "*");
        leave v; opaque := true; k.raised_ <- true) c.bases;
  (match linearise cid k.bases with Some m -> k.mro <- m | None -> opaque := true);
  (* (what @dataclass writes does nothing but with the objects' own fields, which hold what has gone; and it gives the class itself) *)
  let of_dataclass (d : A.expr) =
    let rec named (d : A.expr) = match d.desc with
      | A.Call (f, _, _) -> named f
      | A.Name n -> (match resolve ctx n with
          | Builtin x -> x = "dataclass"   (* (the compiler's own module) *)
          | Place (Glob (m, x)) -> (x = "dataclass" || String.ends_with ~suffix:".dataclass" x) && (match Hashtbl.find_opt s.by_cname m with Some v -> v.std && List.mem v.py [ "dataclasses"; "_dyn_dataclasses" ] | None -> false)
          | _ -> false)
      | A.Attribute ({ desc = A.Name "dataclasses"; _ }, "dataclass") -> resolve ctx "dataclasses" <> Builtin "dataclasses" || W.binding_sites u.ast.body "dataclasses" = 0
      | _ -> false in
    transparent d || named d in
  let data = (c.keywords = [] && c.cdecorators <> [] && List.for_all of_dataclass c.cdecorators && k.bases = [] && not k.outside
             && List.for_all (fun (b : A.expr) -> b.desc = A.Name "object") c.bases
             && not (List.exists (fun n -> Hashtbl.mem k.binds n && not (n = "__slots__" && slots c <> None)) unfollowed)) in
  if !opaque && not k.opaque then begin
    if not data then given_any ();   (* (its base's or its decorator's code has its objects) *)
    if k.excs <> [] then k.raised_ <- true;
    k.opaque <- true;
    k.mro <- [ cid ];
    Hashtbl.iter (fun _ m -> open_fn ~self:true m) k.methods;
    Hashtbl.iter (fun _ m -> open_fn ~self:true m) k.setters;
    (* (a special method that the class body gives as a value: `__setattr__ = refuse`) *)
    Hashtbl.iter (fun n () -> if special n then dict_shows cid n) k.binds;
    read_computed cid
  end;
  (* (the objects of a class that is not followed run the methods of the classes above it) *)
  if k.opaque then List.iter open_cls k.bases;
  (* (what looked a name up in the class as it was is looked at again) *)
  if was <> (k.mro, k.outside, k.opaque, k.action) then begin
    touch (Shape cid); touch (Shape (-1));
    if k.made then made ~again:true cid;
    if Hashtbl.mem s.left cid || Hashtbl.mem s.strange cid then (lib_uses cid; operated cid) else if Hashtbl.mem s.lib_of cid then lib_uses cid;
    if k.any_makes then open_cls cid;
    if in_any cid then read_computed cid
  end;
  let inner = { ctx with in_cls = Some cid } in
  stmts inner c.cbody;
  List.iter (fun n -> if Hashtbl.mem k.binds n && (Hashtbl.find_all k.methods n = [] || not (empty (get1 (Cattr (cid, n))))) then add (compared n) Top) comparisons;
  (match resolve ctx c.cname with Place p -> add p (if k.opaque && not data then Top else one (Cls cid)) | Builtin _ -> ())

(* The top of a standard module: its functions by their hints, its classes and variables unknown *)
let rec std_top (ctx : ctx) (b : A.stmt list) =
  let u = (fn_of ctx.f).u in
  let bind n v = match resolve ctx n with Place k -> add ~def:true k v | Builtin _ -> () in
  List.iter (fun (st : A.stmt) -> match st.s with
      | A.FunctionDef d ->
        let id = new_fn u st.sloc (Def d) d.fname ~parent:None ~cls:None ~kind:Plain in
        bind d.fname (if List.for_all (fun x -> transparent x || is_cpp x) d.decorators then one (Fn id) else Top)
      | A.ClassDef c -> bind c.cname Top
      (* (`pi: Final = 3.14...`, `inf: Final = float("inf")`: the hint leaves the type to the value) *)
      | A.AnnAssign ({ desc = A.Name n; _ }, { desc = A.Name "Final"; _ }, Some ({ desc = A.Constant (A.Int _ | A.Float _ | A.Str _ | A.Bool _); _ } as x), _) -> bind n (eval ctx x)
      | A.AnnAssign ({ desc = A.Name n; _ }, { desc = A.Name "Final"; _ }, Some { desc = A.Call ({ desc = A.Name "float"; _ }, [ { desc = A.Constant _; _ } ], []); _ }, _) -> bind n (one Float)
      | A.AnnAssign (t, ann, Some _, _) -> List.iter (fun n -> bind n (match annotation ~ext:true u (Some ann) with Prims p -> p | _ -> Top)) (W.target_names t)
      | A.Assign ([ { desc = A.Name n; _ } ], ({ desc = A.Constant (A.Int _ | A.Float _ | A.Str _ | A.Bool _); _ } as x)) -> bind n (eval ctx x)
      | A.Assign (ts, _) -> List.iter (fun t -> List.iter (fun n -> bind n Top) (W.target_names t)) ts
      | A.Import _ | A.ImportFrom _ -> stmt ctx st
      | _ -> List.iter (std_top ctx) (W.blocks st)) b
