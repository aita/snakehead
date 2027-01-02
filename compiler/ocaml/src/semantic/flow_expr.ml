(* SPDX-License-Identifier: MIT *)
(* The flow of types (Flow): what an expression can be worth, with what a test tells of it, and what goes into the
   places that it is assigned to. What argparse's parsers give is here too, for a call fills it. *)

open Flow_base
open Flow_places
open Flow_names
open Flow_std
open Flow_attributes
module A = Syntax.Ast
module W = Syntax.Ast_walk

let as_parsed v = match v with
  | Of x when S.for_all (function Int | Float | Bool | Str | None_ -> true | _ -> false) x -> v
  | _ -> Top

(* argparse puts [v] under the name [n] into what parse_args() fills *)
(* ([there]: into an object that has the name already, where the default is not) *)
let puts ?(kind = Put) ?there n v =
  let s = s () in
  (match Hashtbl.find_opt s.dests n with
   | Some k when k >= kind -> ()
   | _ -> Hashtbl.replace s.dests n kind; touch (Parsed "="));
  add (Parsed ("=" ^ n)) v;
  add (Parsed ("+" ^ n)) (Option.value there ~default:v)

(* Whether each object of the class has an attribute [n] before anything but its own __init__ has the object: a name of a class body, or one that
   __init__ stores before it does anything with `self` but store into it and read from it *)
let has_surely c n =
  let s = s () in
  let mro = (cls_of c).mro in
  let rec leaks me (e : A.expr) = match e.desc with
    | A.Name x -> x = me
    | A.Call ({ desc = A.Attribute ({ desc = A.Name x; _ }, _); _ }, _, _) when x = me -> true
    | A.Attribute ({ desc = A.Name _; _ }, _) -> false
    | A.Lambda _ | A.Yield _ | A.YieldFrom _ | A.Await _ -> true
    | _ -> List.exists (leaks me) (W.children e) in
  (* (the order of the classes from [order] on: what its first __init__ does. Some true: it stores the name; Some false: it has ended without; None: it does not say) *)
  let rec init order = match order with
    | [] -> Some false
    | b :: rest -> (match Hashtbl.find_all (cls_of b).methods "__init__" with
        | [] -> if Hashtbl.mem (cls_of b).binds "__init__" then None else init rest
        | [ m ] -> (match (fn_of m).body with Def d when not (fn_of m).gen -> body (self_name (fn_of m)) rest d.body | _ -> None)
        | _ -> None)
  and body me rest = function
    | [] -> Some false
    | (x : A.stmt) :: more ->
      let itself (t : A.expr) = t.desc = A.Attribute (A.mk (A.Name me) t.loc, n) || (match t.desc with A.Attribute ({ desc = A.Name y; _ }, m) -> y = me && m = n | _ -> false) in
      let plain (t : A.expr) = match t.desc with A.Attribute ({ desc = A.Name _; _ }, _) | A.Name _ -> true | _ -> false in
      (match x.s with
       | A.Assign (ts, v) when not (leaks me v) && List.for_all plain ts && not (List.exists (fun (t : A.expr) -> t.desc = A.Name me) ts) ->
         if List.exists itself ts then Some true else body me rest more
       | A.AnnAssign (t, _, Some v, _) when not (leaks me v) && plain t && t.desc <> A.Name me -> if itself t then Some true else body me rest more
       | A.Expr { desc = A.Constant _; _ } | A.Pass -> body me rest more
       | A.Expr { desc = A.Call ({ desc = A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, [], []); _ }, "__init__"); _ }, xs, ks); _ }
         when not (List.exists (leaks me) xs || List.exists (fun (k : A.keyword) -> leaks me k.value) ks) ->
         (match init rest with Some false -> body me rest more | r -> r)
       | _ -> None) in
  ignore (get (Shape c)); ignore (get1 (Field (c, 0, "*")));
  (* (a property may raise the AttributeError that says there is none) *)
  let in_body b = List.exists (fun (x : A.stmt) -> match x.s with
      | A.Assign (ts, _) -> List.exists (fun (t : A.expr) -> t.desc = A.Name n) ts
      | A.AnnAssign (t, _, Some _, _) -> t.desc = A.Name n
      | A.FunctionDef d -> d.fname = n && d.decorators = []
      | _ -> false) (cls_of b).cdef.cbody in
  let getter = List.exists (fun b -> List.exists (fun m -> (fn_of m).kind = Getter) (Hashtbl.find_all (cls_of b).methods n)) mro in
  not (getter || Hashtbl.mem s.deleted n || Hashtbl.mem s.any_dict c || Lazy.force s.made_bare)
  && empty (joins (class_later c "__init__" :: List.map (fun b -> get (Cattr (b, "__init__"))) mro))
  && (List.exists in_body mro || init mro = Some true)

let store v n x =
  if v = Top then begin
    let s = s () in
    if not (Hashtbl.mem s.wild_stored n) then begin
      Hashtbl.replace s.wild_stored n ();
      List.iter (fun m -> if (fn_of m).kind = Setter then open_fn ~self:true m) (Hashtbl.find_all s.methods_named n)
    end;
    (* (the object may be a library's, whose own code reads it: a defaultdict calls its default_factory) *)
    add (Wild n) x; to_named n x; goes ~star:false [ x ]
  end
  else List.iter (function
      | Std ("argparse", "Namespace") ->
        add (Parsed n) (as_parsed x); leave x;
        (* (a subcommand's results, which an action of the program's may have put there, are copied into what parse_args() fills) *)
        if not (empty (get (Parsed "=<parsers>"))) then puts n (as_parsed x)
      | Std (m, _) ->
        if m = "argparse" && not (List.mem n [ "description"; "epilog"; "usage"; "prog"; "help"; "metavar"; "title"; "choices"; "formatter_class" ]) then unparsed ();
        given_to m x; leave x
      | Obj (c, o) ->
        let k = cls_of c in
        if k.opaque then (add (Wild n) x; goes ~star:false [ x ])
        else (match List.find_map (fun b -> match Hashtbl.find_all (cls_of b).setters n with [] -> None | ms -> Some ms) k.mro with
            | Some ms ->
              List.iter (fun m -> ignore (call_fn (inst m o) [ one (Obj (c, o)); x ] [] ~star:false)) ms;
              (* (a class attribute over the property, `C.n = v`: then the object has its own) *)
              if List.exists (fun b -> not (empty (get (Cattr (b, n))))) k.mro then add (Field (c, o, n)) x
            | None -> add (Field (c, o, n)) x)
      | Cls c -> if (cls_of c).opaque then (add (Wild n) x; goes ~star:false [ x ]) else add (Cattr (c, n)) x
      | _ -> leave x) (atoms v)

(* setattr(o, n, x) of such a name *)
let store_named v only prefixes x =
  let s = s () in
  ignore (get1 (Wild "*"));
  let setters c = List.concat_map (fun b -> Hashtbl.fold (fun n m l -> if begins_so n prefixes then m :: l else l) (cls_of b).setters []) (cls_of c).mro in
  match v with
  | Top when only <> "" ->
    let fresh = List.filter (fun p -> not (List.mem (only, p) s.only_stores)) prefixes in
    if fresh <> [] then (s.only_stores <- List.map (fun p -> (only, p)) fresh @ s.only_stores; all_computed ());
    to_any x; goes ~star:false [ x ]
  | Top ->
    List.iter (fun p -> star (-1) p x) prefixes;
    for c = 0 to s.ncls - 1 do List.iter (fun m -> open_fn ~self:true m) (Hashtbl.fold (fun n m l -> if begins_so n prefixes then m :: l else l) (cls_of c).setters []) done;
    to_any x; goes ~star:false [ x ]
  | Of os -> S.iter (function
      | Obj (c, o) when not (cls_of c).opaque ->
        ignore (get (Shape c));
        List.iter (fun m -> ignore (call_fn (inst m o) [ one (Obj (c, o)); x ] [] ~star:false)) (setters c);
        List.iter (fun p -> star c p x) prefixes
      | Obj _ -> List.iter (fun p -> star (-1) p x) prefixes; to_any x; goes ~star:false [ x ]
      | Std (m, c) -> if m = "argparse" then unparsed ~known:(c = "Namespace") (); given_to m x; leave x
      | Cls c when not (cls_of c).opaque ->
        ignore (get (Shape c));
        List.iter (fun p -> class_star c p x) prefixes;
        Hashtbl.iter (fun n () -> if begins_so n prefixes then add (Cattr (c, n)) x) (cls_of c).binds
      | Cls _ -> List.iter (fun p -> star (-1) p x) prefixes; to_any x; goes ~star:false [ x ]
      | a -> leave x; leave_atom a) os

(* parse_args() stores into [v], an object that the program gives it, each of those names. It asks first whether the object has one *)
let fills v =
  let s = s () in
  let apart = match v with Top -> v | Of x -> Of (S.filter (function None_ | Std ("argparse", "Namespace") -> false | _ -> true) x) in
  (* (one of argparse's own that the program made: what the first defaults are, as a wrong command line leaves them) *)
  (match v with
   | Of x when S.mem (Std ("argparse", "Namespace")) x ->
     ignore (get1 (Parsed "="));
     Hashtbl.iter (fun n _ -> add (Parsed n) (get (Parsed ("=" ^ n)))) (Hashtbl.copy s.dests)
   | _ -> ());
  if not (empty apart) then begin
    ignore (get1 (Wild "*")); ignore (get1 (Parsed "="));
    add (Parsed "=<objects>") apart;
    List.iter (fun c -> if not (Hashtbl.mem s.filled c) then Hashtbl.replace s.filled c ())
      (match apart with Top -> [ -1 ] | Of x -> List.filter_map (function Obj (c, _) | Cls c -> Some c | _ -> Some (-1)) (S.elements x));
    if not (empty (get (Parsed "=*"))) then (leave apart; store_named apart "" [ "" ] Top)
    else if not (empty (get (Parsed "*"))) then store_named apart "" [ "" ] Top
    else
      Hashtbl.iter (fun n kind ->
          List.iter (fun (apart, given) ->
          let old = match kind with Put -> ignore (attribute apart n); none | One_more | Longer -> attribute apart n in
          let more = match kind, old with
            | Put, _ -> none
            | One_more, Of x when S.for_all (function Int | Bool | None_ -> true | _ -> false) x -> if S.is_empty x then none else one Int
            | One_more, Of x when S.for_all (function Int | Bool | None_ | Float -> true | _ -> false) x -> Of (S.of_list [ Int; Float ])
            | _ -> leave old; Top in
          Hashtbl.replace s.by_name n ();
          let v = join more (get (Parsed (given ^ n))) in
          store apart n v;
          store_named apart "" [ exactly n ] v)
            (match apart with
             | Top -> [ (Top, "=") ]
             | Of x -> List.map (fun a -> (one a, match a with Obj (c, _) when not (cls_of c).opaque && empty (get (Parsed "=<parsers>")) && has_surely c n -> "+" | _ -> "=")) (S.elements x)))
        (Hashtbl.copy s.dests)
  end

(* An operator's method runs that may be of any class *)
let asked_by_name name = List.iter wild_read [ "__" ^ name ^ "__"; "__r" ^ name ^ "__"; "__i" ^ name ^ "__" ]

(* Whether a standard module's class has the method *)
let std_gives_any m c n =
  List.exists (fun (m, c) -> match std_class m c with Some (u, d) -> std_gives u d.cbody n <> None | None -> true) (fst (std_line m c))

(* An operator of two values. Of an object it is its class's special method, which is called with anything
   (made), so the other operand leaves; what it gives is the method's result *)
let binop (op : A.binop) l r =
  (* (a list + or * anything is a new list, of a class below it too) *)
  let l, r = if op = A.Add || op = A.Mult then as_lists l, as_lists r else l, r in
  let name = op_name op in
  (* (NotImplemented is no result: the other operand's method is asked) *)
  let special_ (c, x) n other =
    let r = match own_method c x n [ one (Obj (c, x)); other ] with
      | Some r -> r
      | None -> if (cls_of c).outside then (leave other; Top) else none in
    match r with Top -> leave other; Top | Of s -> Of (S.remove Not_impl s) in
  (* (a text with `%(key)s` asks the other operand for the key) *)
  if op = A.Mod && (match l with Top -> true | Of s -> S.exists (function Str | Bytes | Barr -> true | _ -> false) s) then indexed_by_any r;
  moved_items l; moved_items r;
  match l, r with
  (* (the other may be an object of any class, whose method runs) *)
  | Top, x | x, Top -> asked_by_name name; to_any x; leave x; Top
  | Of x, Of y ->
    joins (List.concat_map (fun a -> List.map (fun b ->
        match a, b, op with
        | (Int | Bool), (Int | Bool), A.Div -> one Float
        | (Int | Bool), (Int | Bool), A.Pow -> of_list [ Int; Float ]
        | Bool, Bool, (A.BitAnd | A.BitOr | A.BitXor) -> one Bool
        | (Int | Bool), (Int | Bool), _ -> one Int
        | (Int | Bool | Float), (Int | Bool | Float), _ -> one Float
        | Str, Str, A.Add | Str, (Int | Bool), A.Mult | (Int | Bool), Str, A.Mult | Str, _, A.Mod -> one Str
        | Bytes, (Bytes | Barr), A.Add | Bytes, (Int | Bool), A.Mult | (Int | Bool), Bytes, A.Mult | Bytes, _, A.Mod -> one Bytes
        | Barr, (Bytes | Barr), A.Add | Barr, (Int | Bool), A.Mult | (Int | Bool), Barr, A.Mult | Barr, _, A.Mod -> one Barr
        | Arr f, Arr g, A.Add when f = g -> one a
        | Arr _, (Int | Bool), A.Mult -> one a
        | (Int | Bool), Arr _, A.Mult -> one b
        | Lst g, Lst h, A.Add -> of_list [ Lst g; Lst h ]   (* (a new list, of either's items) *)
        | Lst g, (Int | Bool), A.Mult | (Int | Bool), Lst g, A.Mult -> one (Lst g)
        | Dct g, Dct h, A.BitOr when made_as g = None && made_as h = None -> of_list [ Dct g; Dct h ]
        | St g, St h, (A.BitOr | A.BitAnd | A.Sub | A.BitXor) -> of_list [ St g; St h ]
        (* (a number of times that the object's __index__ gives) *)
        | ((Lst _ | Str | Bytes) as x), Obj (d, y), A.Mult | Obj (d, y), ((Lst _ | Str | Bytes) as x), A.Mult ->
          join (one x) (join (special_ (d, y) "__rmul__" (one x)) (special_ (d, y) "__mul__" (one x)))
        | Tups g, (Int | Bool), A.Mult | (Int | Bool), Tups g, A.Mult -> one (Tups g)
        | Tup _, Obj _, A.Mult | Obj _, Tup _, A.Mult -> leave_atom a; leave_atom b; Top
        | Obj (c, x), Obj (d, y), _ -> join (special_ (c, x) ("__" ^ name ^ "__") (one b)) (special_ (d, y) ("__r" ^ name ^ "__") (one a))
        | Obj (c, x), _, _ -> special_ (c, x) ("__" ^ name ^ "__") (one b)
        | _, Obj (d, y), _ -> special_ (d, y) ("__r" ^ name ^ "__") (one a)
        | Std (m, c), Std (n, d), _ ->
          let l = std_member ~called:true m c ("__" ^ name ^ "__") and r = std_member ~called:true n d ("__r" ^ name ^ "__") in
          if l = Top then Top else (match r with Top when (match std_gives_any n d ("__r" ^ name ^ "__") with false -> true | true -> false) -> l | r -> join l r)
        | Std (m, c), _, _ -> given_to m (one b); leave_atom b; std_member ~called:true m c ("__" ^ name ^ "__")
        | _, Std (n, d), _ -> given_to n (one a); leave_atom a; std_member ~called:true n d ("__r" ^ name ^ "__")
        | Cls _, _, _ | _, Cls _, _ -> Top   (* (a union of types) *)
        | None_, _, _ | _, None_, _ -> none   (* (a TypeError) *)
        (* (so is that of any two of the built-in types that the rules above do not have: b"a" + 1, what `t[i] + 1` is for the names in a record) *)
        | (Int | Bool | Float | Str | Bytes | Barr | Lst _ | Tup _ | Tups _), (Int | Bool | Float | Str | Bytes | Barr | Lst _ | Tup _ | Tups _), _
          when not (match a, b with (Tup _ | Tups _), (Tup _ | Tups _ | Int | Bool) | (Int | Bool), (Tup _ | Tups _) -> true | _ -> false) -> none
        | _ -> leave_atom a; leave_atom b; Top) (S.elements y)) (S.elements x))

(* getattr(o, n) of a name that is computed, each of which it may be begins with one of [prefixes]: what the attributes of those names hold. One that
   may begin with "_" may be what every object has (`__class__`, `__dict__`, `__init__`) *)
let read_named v only prefixes =
  let s = s () in
  ignore (get1 (Wild "*"));
  let every = List.exists (fun p -> p = "" || String.starts_with ~prefix:"_" p && String.length p < 3 && String.starts_with ~prefix:p "__" || String.starts_with ~prefix:"__" p) prefixes in
  let of_atom a = match a with
    | Obj (c, _) | Cls c when not (cls_of c).opaque ->
      let k = cls_of c in
      Hashtbl.replace s.named_reads c ();
      ignore (get (Shape c));
      let names = Hashtbl.create 16 in
      let note n = if begins_so n prefixes then Hashtbl.replace names n () in
      List.iter (fun b -> let k = cls_of b in
                  Hashtbl.iter (fun n _ -> note n) k.methods; Hashtbl.iter (fun n () -> note n) k.binds) k.mro;
      Hashtbl.iter (fun n keys -> match keys with Field (d, _, _) when d = c -> note n | _ -> ()) s.named;
      (* (a NamedTuple's fields, and what every one has: `getattr(P, "_ma" + "ke")` makes one of anything) *)
      Option.iter (fun fs -> List.iter note (fs @ named_own)) (named_fields c);
      let star = Option.value (Hashtbl.find_opt s.stars c) ~default:[] in
      let stored = joins (List.map (fun p -> if List.exists (meet p) prefixes then get (Field (c, 0, "*" ^ p)) else none) star) in
      joins (stored :: (if (k.outside || k.action) then Top else none) :: Hashtbl.fold (fun n () l -> if String.starts_with ~prefix:"*" n then l else attribute (one a) n :: l) names [])
    | None_ when not every -> none
    | Std (m, c) -> if not (List.mem (m, c) only_holds) then put_out m; Top
    | (Int | Float | Bool | Str | Bytes | Barr | Range) when not every -> Top
    | a -> leave_atom a; Top in
  match v with
  | Of x -> let r = joins (List.map of_atom (S.elements x)) in if every && not (S.is_empty x) then join r Top else r
  | Top ->
    let fresh = List.filter (fun p -> not (List.mem p s.any_reads || List.mem (only, p) s.only_reads)) prefixes in
    if fresh <> [] then begin
      if only = "" then s.any_reads <- fresh @ s.any_reads else s.only_reads <- List.map (fun p -> (only, p)) fresh @ s.only_reads;
      types_asked ();
      all_computed ()
    end;
    Top

(* object.__setattr__ and the like as a value, which is called with who knows what *)
let by_any_name (ctx : ctx) (f : A.expr) = match f.desc with
  | A.Attribute (_, m) when Hashtbl.length by_value > 0 && Hashtbl.mem by_value ((fn_of ctx.f).u.cname, f.loc) ->
    (match m with
     | "__getattribute__" -> ignore (read_named Top "" [ "" ])
     | "__setattr__" -> store_named Top "" [ "" ] Top
     | _ -> store_named Top "" [ "" ] none; List.iter deletes (Hashtbl.fold (fun n _ l -> n :: l) (s ()).named []))
  | _ -> ()

let rec call_value ?at ?way v pos kw ~star =
  (* (the context of what the call makes, for the class [c], or for a function: -1) *)
  let made_at c = match at with Some g -> context c g | None -> 0 in
  if v = Top then begin
    let s = s () in
    List.iter to_any (pos @ List.map snd kw);
    goes ~star (pos @ List.map snd kw);
    if not s.any_called then (s.any_called <- true; Hashtbl.iter (fun c () -> made_by_any c) (Hashtbl.copy s.left); Hashtbl.iter (fun c () -> made_by_any c) (Hashtbl.copy s.mixed));
    Top
  end
  else joins (List.map (function
      | Fn f ->
        let g = fn_of f and st = s () in
        let caller = if st.cur >= 0 then st.fns.(st.cur).ictx else 0 in
        call_fn ?way (if not g.fsplit then f
                      else match at with
                        | Some p when caller <> 0 && Hashtbl.mem split_passes (g.u.cname, g.loc) ->
                          if not (List.mem p (Hashtbl.find_all passed (f, caller))) then Hashtbl.add passed (f, caller) p;
                          inst_at f caller
                        | _ -> inst_at f (made_at (-1))) pos kw ~star
      | Bound (c, x, f) -> call_fn ?way (inst f x) (one (Obj (c, x)) :: pos) kw ~star
      | Bound_cls (c, f) -> call_fn ?way (if (fn_of f).fsplit then inst_at f (made_at (-1)) else f) (one (Cls c) :: pos) kw ~star
      | Cls c ->
        let k = cls_of c in
        if k.opaque then (List.iter to_any (pos @ List.map snd kw); List.iter (fun m -> List.iter (given_to m) (pos @ List.map snd kw)) k.above_std; goes ~star (pos @ List.map snd kw); Top)
        (* (a class with a __new__: what that gives, Syntax.New_method) *)
        else if static_binding c Syntax.New_method.make <> None then begin
          made c;
          joins (List.map (fun m -> call_fn m (one (Cls c) :: pos) kw ~star) (Option.get (static_binding c Syntax.New_method.make)))
        end
        else if named_fields c <> None then begin
          let st = s () in
          if st.cur >= 0 && at <> None then Hashtbl.replace st.makes ((fn_of st.cur).orig, c) ();
          named_made c pos kw ~star
        end
        (* (Loud("Animal", "ant bee") is a class below the Enum, whose members its methods get) *)
        else if k.enum && (star || List.length pos + List.length kw > 1) then (made c; goes ~star (pos @ List.map snd kw); open_cls c; Top)
        else begin
          made c;
          let st = s () in
          if st.cur >= 0 && at <> None then Hashtbl.replace st.makes ((fn_of st.cur).orig, c) ();
          let x = if k.split then made_at c else 0 in
          (* (an exception's args keep them all, whatever its __init__ does) *)
          if k.excs <> [] then goes ~star (pos @ List.map snd kw);
          (match static_binding c "__init__" with
           | Some ms -> List.iter (fun m -> ignore (call_fn ?way (inst m x) (one (Obj (c, x)) :: pos) kw ~star)) ms
           | None ->
             (* (given as a value in a class body, or by none: object's, a built-in exception's) *)
             if List.exists (fun b -> Hashtbl.mem (cls_of b).binds "__init__") k.mro then ignore (call_value ?way (class_values ~through:(Some (c, x)) c "__init__") pos kw ~star)
             else if k.below_list && not star && kw = [] then List.iter (fun v -> add (Elem (own_items c x)) (items v)) pos
             else (List.iter leave pos; List.iter (fun (_, x) -> leave x) kw));
          one (Obj (c, x))
        end
      | Obj (c, x) when not (cls_of c).opaque && not (cls_of c).outside
                        && (match static_binding c "__call__" with Some ms -> List.for_all (fun m -> (fn_of m).kind = Plain) ms | None -> false) ->
        joins (List.map (fun m -> call_fn ?way (inst m x) (one (Obj (c, x)) :: pos) kw ~star) (Option.get (static_binding c "__call__")))
      | Obj (c, _) ->
        List.iter leave pos; List.iter (fun (_, x) -> leave x) kw;
        (match static_binding c "__call__" with
         | Some ms when not (cls_of c).opaque -> joins (List.map ret ms)
         | _ -> Top)
      | Std (m, _) -> List.iter (given_to m) (pos @ List.map snd kw); put_out m; goes ~star (pos @ List.map snd kw); Top
      (* (called where its place is not known: map(out.append, xs); a call that is written is call_with's) *)
      | Meth (Std ("argparse", _), n) when parses n && not star ->
        (* (where the call is not known: what it gives is anything) *)
        Option.iter fills (match pos with _ :: x :: _ -> Some x | _ -> List.assoc_opt "namespace" kw);
        List.iter (given_to "argparse") (match pos with x :: _ -> [ x ] | [] -> []); put_out "argparse"; goes ~star pos; Top
      | Meth (a, _) as m -> leave_atom m; leave_atom a; goes ~star (pos @ List.map snd kw); Top
      | _ -> none) (atoms v))

(* What the dicts [v] hold is put into the dict [g]; false where [v] may be something else *)
let into_dict g v = match v with
  | Of s when S.for_all (function Dct _ -> true | _ -> false) s ->
    S.iter (function Dct h -> add (Dkey g) (get (Dkey h)); add (Elem g) (get (Elem h)) | _ -> ()) s; true
  | _ -> false

(* The values [v] are put in order (sorted(), min()): each may be compared with each *)
let ordered v =
  match as_tuples v with
  | Top -> List.iter wild_read [ "__lt__"; "__gt__" ]
  | Of s ->
    let objects = S.filter (function Obj _ -> true | _ -> false) s in
    (* (their items may be compared: what has a method that this asks for has left, plain values have none) *)
    let rec plain depth a = match a with
      | Int | Float | Bool | Str | Bytes | Barr | None_ | Arr _ -> true
      | Lst _ | Tup _ | Tups _ when depth < 4 -> (match items (one a) with Top -> false | Of s -> S.for_all (plain (depth + 1)) s)
      | _ -> false in
    S.iter (function Lst _ | Tup _ | Tups _ as a when not (plain 0 a) -> leave_atom a | _ -> ()) s;
    if not (S.is_empty objects) then
      S.iter (fun a -> match a with
          | Obj (c, x) -> List.iter (fun n -> ignore (own_method c x n [ one a; v ])) [ "__lt__"; "__gt__" ]
          | _ -> ()) objects

let builtin (ctx : ctx) (e : A.expr) n (pos : v list) (kw : (string * v) list) =
  if n = Dynamic.wraps_mark || n = Dynamic.partial_mark then begin
    let given = List.hd (if n = Dynamic.wraps_mark then List.rev pos else pos) in
    if not (looked_into ()) && (match given with Of x -> S.for_all (function Fn f -> not (fn_of f).ext | _ -> false) x | Top -> false) then given
    else begin
      List.iter (fun v -> given_to "_dyn_functools" v; to_any v) pos; goes ~star:false pos;
      (* (update_wrapper() gives an object what the function has) *)
      if given <> Top then store_named given "" [ "" ] Top;
      Top
    end
  end else
  let u = (fn_of ctx.f).u in
  (* (a library's function, or what may be one, that the built-in calls with what it is given beside it) *)
  let by_itself = List.mem n [ "len"; "str"; "repr"; "ascii"; "type"; "isinstance"; "id"; "hash"; "bool"; "int"; "float"; "callable"; "list"; "tuple"; "range"; "chr"; "ord"; "enumerate"; "zip" ]
                  || n = "print" && List.for_all (fun (k, _) -> k = "sep" || k = "end" || k = "flush") kw in
  if not by_itself && List.exists (function Top -> true | Of x -> S.exists (function Std _ -> true | Fn f -> (fn_of f).ext | _ -> false) x) (pos @ List.map snd kw) then
    List.iter (fun v -> to_any v; to_any (match v with Of x when S.exists (function Lst _ | St _ | Dct _ | Tup _ | Tups _ | Iter _ | Obj _ -> true | _ -> false) x -> items v | _ -> none)) (pos @ List.map snd kw);
  let pos = if List.mem n [ "len"; "sorted"; "sum"; "list"; "tuple"; "set"; "frozenset"; "enumerate"; "reversed"; "zip"; "any"; "all"; "min"; "max"; "iter"; "map"; "filter"; "dict" ]
    && List.length pos = List.length (match e.desc with A.Call (_, xs, _) -> xs | _ -> []) && not (List.mem n [ "min"; "max" ] && List.length pos > 1) then List.map as_lists pos else pos in
  let arg i = match List.nth_opt pos i with Some x -> x | None -> none in
  let numbers v = match v with Top -> Top | Of s -> Of (S.map (function Bool -> Int | a -> a) (S.filter number s)) in
  let fresh mk from = let g = site u e.loc 0 in add (Elem g) from; one (mk g) in
  let called f xs = ignore (call_value f xs [] ~star:false) in
  let given k = List.assoc_opt k kw in
  let by_key xs = match given "key" with
    | None -> ordered xs
    | Some k ->
      if (match k with Of s -> S.mem None_ s | Top -> true) then ordered xs;
      ordered (call_value k [ xs ] [] ~star:false) in
  (* (a call with a keyword or a number of arguments that the rules below do not know is not followed) *)
  let takes least most names =
    let k = List.length pos in
    k >= least && k <= most && List.for_all (fun (x, _) -> List.mem x names) kw in
  let known = match n with
    | "print" -> takes 0 max_int [ "sep"; "end"; "file"; "flush" ]
    | "min" | "max" -> takes 1 max_int [ "key"; "default" ]
    | "sum" -> takes 1 2 [ "start" ] | "sorted" -> takes 1 1 [ "key"; "reverse" ] | "enumerate" -> takes 1 2 [ "start" ]
    | "zip" -> takes 0 max_int [ "strict" ] | "map" -> takes 2 max_int [ "strict" ]
    | "round" -> takes 1 2 [ "ndigits" ] | "iter" | "next" -> takes 1 2 [] | "filter" -> takes 2 2 []
    | "abs" | "reversed" -> takes 1 1 [] | "list" | "set" | "frozenset" -> takes 0 1 []
    | _ -> true in
  match if known then n else "" with
  | "len" | "ord" | "hash" | "id" -> one Int
  | "print" ->
    (* (its file is the program's own object perhaps, whose write and flush are called) *)
    Option.iter (fun f -> List.iter (fun m -> match attribute f m with Of s when S.is_empty s -> () | w -> called w [ one Str ]) [ "write" ];
                  (match attribute f "flush" with Of s when S.is_empty s -> () | w -> called w [])) (given "file");
    List.iter (fun k -> Option.iter leave (given k)) [ "sep"; "end"; "file"; "flush" ];
    one None_
  (* (a property is asked) *)
  | "hasattr" -> List.iter leave pos; one Bool
  | "all" | "any" -> List.iter walked pos; one Bool
  | "isinstance" | "issubclass" | "callable" | "bool" -> one Bool
  | "int" -> one Int
  | "float" -> one Float
  (* (an object's own __str__ or __repr__ may give one of a class below str: Syntax.Str_results) *)
  | "str" | "repr" | "ascii" when Syntax.Str_results.active ()
                                  && (match arg 0 with Of s -> S.exists (function Int | Float | Bool | Str | Bytes | None_ -> false | _ -> true) s | Top -> true) -> Top
  | "str" | "repr" | "chr" | "hex" | "bin" | "oct" | "ascii" | "format" | "input" -> one Str
  | "bytes" -> List.iter walked pos; one Bytes
  | "bytearray" -> List.iter leave pos; List.iter (fun (_, x) -> leave x) kw; one Barr
  | "range" -> one Range
  | "abs" -> (match arg 0 with Of s when S.for_all number s -> numbers (arg 0) | v -> leave v; Top)
  | "round" ->
    (* (round(x) and round(x, None) are an int, round(x, n) is of x's type) *)
    let digits = match given "ndigits" with Some d -> d | None -> arg 1 in
    (match arg 0 with
     | Of s when S.for_all number s ->
       let none_ = digits = Of S.empty || (match digits with Top -> true | Of d -> S.mem None_ d)
       and some = (match digits with Top -> true | Of d -> S.exists (fun a -> a <> None_) d) in
       (match digits with Of d when S.for_all (fun a -> number a || a = None_) d -> () | d -> leave d);
       join (if none_ then one Int else none) (if some then numbers (arg 0) else none)
     | _ -> List.iter leave pos; leave digits; Top)
  | "min" | "max" ->
    let xs = (match pos with [ x ] -> items x | xs -> joins xs) in
    by_key xs;
    join xs (match given "default" with Some d -> d | None -> none)
  | "sum" ->
    (* (of no items it is the start itself, a bool as well) *)
    let start = match given "start" with Some d -> d | None -> if List.length pos > 1 then arg 1 else one Int in
    (match items (arg 0), start with
     | Of s, Of t when S.for_all number s && S.for_all number t -> join (numbers (Of (S.union s t))) start
     | a, b -> asked_by_name "add"; leave a; leave b; Top)
  | "sorted" -> let xs = items (arg 0) in by_key xs; fresh (fun g -> Lst g) xs
  (* (of a tuple, its items at their places) *)
  | "list" when (match arg 0 with Of x -> not (S.is_empty x) && S.for_all (function Tup (g, n) -> n > 0 && n <= 64 && not (is_rest g) | _ -> false) x | Top -> false) ->
    let g = site u e.loc 0 in
    S.iter (function Tup (t, n) -> for i = 0 to n - 1 do put_at g i (get (Item (t, i))) done | _ -> ()) (match arg 0 with Of x -> x | Top -> S.empty);
    one (Lst g)
  | "list" -> fresh (fun g -> Lst g) (items (arg 0))
  | "set" | "frozenset" -> fresh (fun g -> St g) (items (arg 0))
  (* (iter(f, sentinel): what f gives) *)
  | "iter" when List.length pos = 2 -> leave (arg 1); fresh (fun g -> Iter g) (call_value (arg 0) [] [] ~star:false)
  | "iter" when (match arg 0 with Of s -> S.exists (function Obj _ -> true | _ -> false) s | Top -> false) ->
    (* (of an object, what its __iter__ gives) *)
    joins (List.map (function
        | Obj (c, x) as a when not (cls_of c).outside -> (match own_method c x "__iter__" [ one a ] with Some r -> r | None -> fresh (fun g -> Iter g) (items (one a)))
        | a -> fresh (fun g -> Iter g) (items (one a))) (atoms (arg 0)))
  | "iter" -> fresh (fun g -> Iter g) (items (arg 0))
  | "reversed" when (match arg 0 with Of s -> S.exists (function Obj _ -> true | _ -> false) s | Top -> false) -> leave (arg 0); Top
  | "reversed" -> fresh (fun g -> Iter g) (items (arg 0))
  | "next" -> join (nexts (arg 0)) (arg 1)
  | "pow" -> asked_by_name "pow"; List.iter leave pos; List.iter (fun (_, x) -> leave x) kw; Top
  | _ when Hashtbl.mem (Lazy.force exceptions) n && not (List.mem n [ "BaseExceptionGroup"; "ExceptionGroup" ]) -> List.iter leave pos; List.iter (fun (_, x) -> leave x) kw; one (Exc n)
  | "enumerate" ->
    let t = site u e.loc 1 in
    add (Item (t, 0)) (one Int); add (Item (t, 1)) (items (arg 0)); fresh (fun g -> Iter g) (one (Tup (t, 2)))
  | "zip" ->
    let t = site u e.loc 1 in
    List.iteri (fun i x -> add (Item (t, i)) (items x)) pos; fresh (fun g -> Iter g) (one (Tup (t, List.length pos)))
  | "map" -> (match pos with f :: xs -> fresh (fun g -> Iter g) (call_value f (List.map items xs) [] ~star:false) | [] -> Top)
  | "filter" -> let xs = items (arg 1) in called (arg 0) [ xs ]; fresh (fun g -> Iter g) xs
  | "dict" when pos = [] && kw = [] -> let g = site u e.loc 0 in one (Dct g)
  | "dict" when List.length pos <= 1 ->
    let g = site u e.loc 0 in
    let pairs = function
      | Of s when S.for_all (function Lst _ | St _ | Iter _ | Tup _ -> true | _ -> false) s ->
        (match items (Of s) with
         | Of ts when S.for_all (function Tup (_, 2) -> true | _ -> false) ts ->
           S.iter (function Tup (t, _) -> add (Dkey g) (get (Item (t, 0))); add (Elem g) (get (Item (t, 1))) | _ -> ()) ts; true
         | _ -> false)
      | _ -> false in
    if List.for_all (fun x -> into_dict g x || pairs x) pos then begin
      List.iter (fun (_, x) -> add (Dkey g) (one Str); add (Elem g) x) kw;
      one (Dct g)
    end
    else (List.iter leave pos; List.iter (fun (_, x) -> leave x) kw; Top)
  (* (of a tuple, itself) *)
  | "tuple" when List.length pos <= 1 && kw = [] ->
    if pos = [] then one (Tup (site u e.loc 0, 0))
    else begin
      let tuples, others = match arg 0 with Of x -> S.partition (function Tup (g, _) -> not (is_rest g) | Tups _ -> true | _ -> false) x | Top -> S.empty, S.empty in
      if arg 0 <> Top && S.is_empty others then Of tuples else join (Of tuples) (fresh (fun g -> Tups g) (items (if arg 0 = Top then Top else Of others)))
    end
  | "tuple" -> List.iter (fun x -> leave (items x)) pos; Top
  | "type" when List.length pos = 1 -> (match arg 0 with
      | Of s when not (S.is_empty s) && S.for_all (function Obj _ -> true | _ -> false) s -> Of (S.map (function Obj (c, _) -> Cls c | a -> a) s)
      | v -> if v = Top then types_asked (); leave v; Top)
  | _ -> List.iter leave pos; List.iter (fun (_, x) -> leave x) kw; Top

(* Whether the objects of the class have the [n] that add_argument() is given (`dest`, `default`), as far as the program goes: each __init__ hands it on once, and nothing stores another *)
let keeps_given c n =
  let s = s () in
  let hands (d : A.funcdef) =
    let calls = ref [] and spread = ref 0 and uses = ref 0 in
    let kwarg = match d.fargs.kwarg with Some k -> k.name | None -> "" in
    exprs_in (fun e -> match e.desc with
        | A.Call ({ desc = A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, [], []); _ }, "__init__"); _ }, xs, ks) -> calls := (xs, ks) :: !calls
        | A.Name x when x = kwarg && x <> "" -> incr uses
        | _ -> ()) d.body;
    let own = List.exists (fun (a : A.arg) -> a.name = n) (all_params d.fargs) and bound = Hashtbl.mem (W.assigned_names d.body) in
    match !calls with
    | [ (xs, ks) ] when List.for_all (fun (x : A.expr) -> match x.desc with A.Starred _ -> false | _ -> true) xs ->
      let itself (x : A.expr) = x.desc = A.Name n && own && not (bound n) in
      List.iter (fun (k : A.keyword) -> if k.arg = None then (if k.value.desc = A.Name kwarg then incr spread else spread := 10)) ks;
      let order = [ "option_strings"; "dest"; "nargs"; "const"; "default" ] in
      (match List.find_opt (fun (m, _) -> m = n) (List.filteri (fun i _ -> i < List.length xs) (List.mapi (fun i m -> (m, i)) order)) with
       | Some (_, i) -> itself (List.nth xs i)
       | None -> List.length xs <= List.length order
                 && (match List.find_opt (fun (k : A.keyword) -> k.arg = Some n) ks with
                     | Some k -> itself k.value
                     | None -> not own && !spread = 1 && !uses = 1 && not (bound kwarg)))
    | _ -> false in
  let inits = List.concat_map (fun b -> Hashtbl.find_all (cls_of b).methods "__init__") (cls_of c).mro in
  let other = joins (get (Wild n) :: named_later c n :: List.map (fun b -> get (Field (b, 0, n))) (cls_of c).mro) in
  ignore (get (Shape c)); ignore s;
  empty other && List.for_all (fun m -> match (fn_of m).body with Def d -> hands d | _ -> false) inits
  && not (List.exists (fun b -> let k = cls_of b in Hashtbl.mem k.binds "__init__" && Hashtbl.find_all k.methods "__init__" = []) (cls_of c).mro)

(* The names that `self.dest` of such a class's method may be *)
let dests_of (ctx : ctx) (e : A.expr) = match e.desc with
  | A.Attribute ({ desc = A.Name x; _ }, "dest") ->
    let f = fn_of ctx.f in
    (match f.cls with
     | Some c when (cls_of c).action && f.kind = Plain && x = self_name f && not (Hashtbl.mem (match f.body with Def d -> W.assigned_names d.body | _ -> Hashtbl.create 1) x) ->
       (match get (Var (ctx.f, x)) with
        | Of o when S.for_all (function Obj (c, _) -> (cls_of c).action && not (cls_of c).opaque | _ -> false) o ->
          let cs = List.filter_map (function Obj (c, _) -> Some c | _ -> None) (S.elements o) in
          if List.for_all (fun c -> empty (get (Parsed ("=<dests>" ^ string_of_int c))) && keeps_given c "dest") cs
          then Some (List.sort_uniq compare (List.concat_map (fun c -> Option.value (Hashtbl.find_opt (s ()).act_dests c) ~default:[]) cs))
          else None
        | _ -> None)
     | _ -> None)
  | _ -> None

(* hasattr(o, n) of such a name: the properties run, and nothing gets what the object holds *)
let has_named v prefixes =
  let s = s () in
  ignore (get1 (Wild "*"));
  let getters c = Hashtbl.fold (fun n m l -> if (fn_of m).kind = Getter && begins_so n prefixes then m :: l else l) (cls_of c).methods [] in
  match v with
  | Top -> for c = 0 to s.ncls - 1 do List.iter (fun m -> open_fn ~self:true m) (getters c) done
  | Of os -> S.iter (function
      | Obj (c, o) when not (cls_of c).opaque ->
        ignore (get (Shape c));
        List.iter (fun b -> List.iter (fun m -> ignore (call_fn (inst m o) [ one (Obj (c, o)) ] [] ~star:false)) (getters b)) (cls_of c).mro
      | a -> leave_atom a) os

(* What the expression at [loc] gives, or the operation of an augmented assignment there *)
let gives (ctx : ctx) (loc : A.loc) v =
  if convert then begin
    (* (a list that is taken as a tuple proves no tuple) *)
    let v = match v with Of x when S.exists (function Tup (g, _) -> is_rest g | _ -> false) x -> Top | _ -> v in
    let t = (s ()).values and k = ((fn_of ctx.f).u.cname, loc) in
    Hashtbl.replace t k (match Hashtbl.find_opt t k with Some old -> union old v | None -> v)
  end

(* -- tests -------------------------------------------------------------------------------- *)

(* A local of the function looked at that only its own body binds: what a test said of it holds until the body
   assigns it *)
let narrowable (ctx : ctx) n =
  not (List.mem_assoc n ctx.comp)
  && (match resolve ctx n with Place (Var (f, m)) -> f = ctx.f && m = n | _ -> false)
  && not (Hashtbl.mem (rebound (fn_of ctx.f).orig) n)

let narrowed (ctx : ctx) n v =
  if ctx.narrow = [] then v
  else match v with
    | Top -> Top
    | Of s -> Of (List.fold_left (fun s (m, p) -> if m = n then S.filter p s else s) s ctx.narrow)

(* A call of a standard module's class, or of a function of one whose hints say more than a built-in type (its result is anything to
   call_fn): an object of that class, or what the hints say *)
let library (ctx : ctx) (f : A.expr) (args : A.expr list) (kws : A.keyword list) : v option =
  let own (v : unit_in) x =
    let in_twins = match List.assoc_opt v.py Syntax.Twins.names with Some l -> List.mem x l | None -> false in
    if in_twins || List.mem v.py [ "typing"; "copy"; "dataclasses" ] then None
    else if std_class v.py x <> None then (match std_object v.py x with Top -> None | o -> Some o)
    else match std_gives v v.ast.body x with
      | None | Some Top -> None
      (* (open(): the kind of file that the mode says) *)
      | Some all when v.py = "io" && x = "open" ->
        let mode = match args, List.find_opt (fun (k : A.keyword) -> k.arg = Some "mode") kws with
          | _ :: m :: _, _ | _, Some { value = m; _ } -> (match m.desc with A.Constant (A.Str m) -> Some m | _ -> None)
          | _ -> Some "r" in
        let whole = List.compare_length_with args 2 > 0 || List.exists (fun (k : A.keyword) -> k.arg = Some "buffering") kws in
        (match mode with
         | Some m ->
           let binary = String.contains m 'b' in
           Some (match all with Of a -> Of (S.filter (function
               | Std (_, "TextIOWrapper") -> not binary
               | Std (_, "FileIO") -> binary && whole
               | _ -> binary) a) | Top -> Top)
         | None -> Some all)
      | Some (Of a) when S.for_all (function Std _ | None_ | Int | Float | Bool | Str | Bytes | Barr -> true | _ -> false) a && S.exists (function Std _ -> true | _ -> false) a -> Some (Of a)
      | _ -> None in
  match f.desc with
  | A.Name n -> (match resolve ctx n with
      | Place (Glob (m, x) as k) when not (Hashtbl.mem (s ()).replaced k) && empty (match get (Foreign (m, x)) with Top -> one Int | v -> v) ->
        (match Hashtbl.find_opt (s ()).by_cname m with Some v when v.std -> own v x | _ -> None)
      | _ -> None)
  | _ -> None

(* locals(): a dict of what the variables of the function and of those around it hold *)
let locals_of (ctx : ctx) (e : A.expr) =
  let f = fn_of ctx.f in
  let rec around (f : fn) = Hashtbl.fold (fun n () l -> (f.id, n) :: l) f.locals [] @ (match f.parent with Some p -> around (fn_of p) | None -> []) in
  match f.body with
  | Def _ when ctx.in_cls = None ->
    let g = site f.u e.loc 0 in
    add (Dkey g) (one Str);
    List.iter (fun (id, n) -> match (fn_of id).body with Module _ -> () | _ -> add (Elem g) (get (Var (id, n)))) (around f);
    one (Dct g)
  | _ -> raise (Unreached.Open (Printf.sprintf "%s:%d: locals() outside a function" (Filename.basename f.u.path) !at_line))

(* Counter(xs), defaultdict(list), OrderedDict(), deque(xs, maxlen): a dict or a list of its own place *)
let made_collection (ctx : ctx) (e : A.expr) cls (args : A.expr list) pos kw =
  let u = (fn_of ctx.f).u in
  let g = site u e.loc 0 in
  Hashtbl.replace (s ()).made_as (whole_site g) cls;
  let arg i = List.nth_opt pos i in
  match cls with
  | "deque" ->
    List.iter (fun (n, x) -> if n = "iterable" then add (Elem g) (items x) else leave x) kw;
    Option.iter (fun x -> add (Elem g) (items x)) (arg 0); Option.iter leave (arg 1);
    one (Lst g)
  | _ ->
    let rest = if cls <> "defaultdict" then pos else begin
        (match args, pos with
         | a :: _, v :: _ ->
           let own k = site u a.A.loc k in
           let builtin n = match resolve ctx n with Builtin _ -> true | _ -> false in
           add (Elem g) (match a.desc with
               | A.Constant A.None_ -> none
               | A.Name "list" when builtin "list" -> one (Lst (own 1))
               | A.Name "dict" when builtin "dict" -> one (Dct (own 1))
               | A.Name "set" when builtin "set" -> one (St (own 1))
               | A.Name "int" when builtin "int" -> one Int
               | A.Name "float" when builtin "float" -> one Float
               | A.Name "str" when builtin "str" -> one Str
               | A.Name "bool" when builtin "bool" -> one Bool
               | _ -> (match v with
                   | Of x when S.for_all (function Fn _ | Bound _ | Bound_cls _ | Cls _ -> true | _ -> false) x -> call_value ~at:(site ~here:false u e.loc 7) v [] [] ~star:false
                   | _ -> leave v; Top))
         | _ -> ());
        match pos with _ :: r -> r | [] -> []
      end in
    put_into g ~counts:(cls = "Counter") rest kw;
    one (Dct g)

let parse_called (ctx : ctx) (e : A.expr) n (pos : v list) (kw : (string * v) list) =
  let u = (fn_of ctx.f).u in
  let line = match pos with x :: _ -> Some x | [] -> List.assoc_opt "args" kw in
  Option.iter (fun v -> given_to "argparse" v; goes ~star:false [ v ]) line;
  let given = match pos with _ :: x :: _ -> Some x | _ -> List.assoc_opt "namespace" kw in
  Option.iter fills given;
  let own = std_object "argparse" "Namespace" in
  let result = match given with
    | None -> own
    | Some Top -> Top
    | Some (Of x) when S.mem None_ x -> join own (Of (S.remove None_ x))
    | Some v -> v in
  if List.mem n [ "parse_known_args"; "parse_known_intermixed_args" ] then begin
    let t = site u e.loc 0 and l = site u e.loc 1 in
    add (Elem l) (one Str); add (Item (t, 0)) result; add (Item (t, 1)) (one (Lst l));
    one (Tup (t, 2))
  end else result

(* The items of the dict [g] that [key] reads, where it is a constant *)
let under_key g (key : A.expr option) =
  match key with
  | Some { desc = A.Constant (A.Str n); _ } when Hashtbl.mem (s ()).spread g -> join (get (Named (g, n))) (get (Rest g))
  | _ -> get (Elem g)

(* A method of a list, dict, set, tuple or str, called *)
let method_call (ctx : ctx) (e : A.expr) a n (pos : v list) kw =
  let arg i = match List.nth_opt pos i with Some x -> x | None -> none in
  let last () = match List.rev pos with x :: _ -> x | [] -> none in
  let first = match e.desc with A.Call (_, x :: _, _) -> Some x | _ -> None in
  let unknown groups = List.iter (fun k -> add k Top) groups; List.iter leave pos; List.iter (fun (_, x) -> leave x) kw; Top in
  let items_ () = match a with Lst g -> get (Elem g) | _ -> Top in
  let key () = match List.assoc_opt "key" kw with
    | None -> ordered (items_ ())
    | Some k ->
      if (match k with Of s -> S.mem None_ s | Top -> true) then ordered (items_ ());
      ordered (call_value k [ items_ () ] [] ~star:false) in
  match a, n with
  | Std ("argparse", _), _ when parses n -> parse_called ctx e n pos kw
  (* (a call that spreads what is not known) *)
  | Std ("argparse", _), _ -> fills Top; List.iter leave pos; List.iter (fun (_, x) -> leave x) kw; put_out "argparse"; Top
  (* (an int | list[int] whose list is appended to: the int has no such method, so that call is an AttributeError and takes nothing) *)
  | (Int | Float | Bool | None_), _ when not (List.mem n number_methods || String.starts_with ~prefix:"__" n) -> none
  | (Str | Bytes), ("append" | "extend" | "insert" | "remove" | "pop" | "clear" | "sort" | "reverse" | "copy" | "add" | "update" | "keys" | "values" | "items" | "get") -> none
  (* (of an object of collections: what its class has beside a list's or a dict's) *)
  | Lst g, "appendleft" when made_as g <> None -> add (Elem g) (last ()); one None_
  | Lst g, "extendleft" when made_as g <> None -> add (Elem g) (items (arg 0)); one None_
  | Lst g, "popleft" when made_as g <> None -> get (Elem g)
  | Lst g, "rotate" when made_as g <> None -> List.iter leave pos; one None_
  | Dct g, "update" when made_as g <> None -> put_into g ~counts:(made_as g = Some "Counter") pos kw; one None_
  | Dct g, "subtract" when made_as g = Some "Counter" -> put_into g ~counts:true pos kw; one None_
  | Dct g, "elements" when made_as g = Some "Counter" -> let i = site (fn_of ctx.f).u e.loc 0 in add (Elem i) (get (Dkey g)); one (Iter i)
  | Dct g, "most_common" when made_as g = Some "Counter" ->
    let u = (fn_of ctx.f).u in
    let i = site u e.loc 0 and t = site u e.loc 1 in
    List.iter leave pos;
    add (Item (t, 0)) (get (Dkey g)); add (Item (t, 1)) (get (Elem g)); add (Elem i) (one (Tup (t, 2))); one (Lst i)
  | Dct g, "move_to_end" when made_as g = Some "OrderedDict" -> List.iter leave pos; List.iter (fun (_, x) -> leave x) kw; one None_
  | Lst g, ("append" | "insert") -> if n = "insert" then moved_items (one a); add (Elem g) (last ()); one None_
  | Lst g, "extend" -> add (Elem g) (items (arg 0)); one None_
  | Lst g, "pop" -> if pos <> [] then moved_items (one a); get (Elem g)
  | Lst _, "sort" -> moved_items (one a); key (); one None_
  | (Lst _ | St _ | Dct _), ("remove" | "clear" | "reverse" | "discard") -> moved_items (one a); one None_
  | (Lst _ | Tup _ | Tups _), ("index" | "count") -> one Int
  | (Lst _ | St _ | Dct _), "copy" -> one a
  | St g, "add" -> add (Elem g) (arg 0); one None_
  | St g, "pop" -> get (Elem g)
  | St g, "update" -> List.iter (fun x -> add (Elem g) (items x)) pos; one None_
  | Dct g, "get" -> joins [ under_key g first; (if List.length pos > 1 then arg 1 else one None_) ]
  | Dct g, "pop" -> join (under_key g first) (arg 1)
  | Dct g, "setdefault" -> add (Dkey g) (arg 0); add (Elem g) (if List.length pos > 1 then arg 1 else one None_); get (Elem g)
  | Dct g, "keys" -> let i = site (fn_of ctx.f).u e.loc 0 in add (Elem i) (get (Dkey g)); one (Iter i)
  | Dct g, "values" -> let i = site (fn_of ctx.f).u e.loc 0 in add (Elem i) (get (Elem g)); one (Iter i)
  | Dct g, "items" ->
    let u = (fn_of ctx.f).u in
    let i = site u e.loc 0 and t = site u e.loc 1 in
    add (Item (t, 0)) (get (Dkey g)); add (Item (t, 1)) (get (Elem g)); add (Elem i) (one (Tup (t, 2))); one (Iter i)
  | Dct g, "update" ->
    List.iter (fun x -> if x = Top then (add (Dkey g) Top; add (Elem g) Top)
                else List.iter (function Dct h -> add (Dkey g) (get (Dkey h)); add (Elem g) (get (Elem h)) | a -> leave_atom a; add (Dkey g) Top; add (Elem g) Top) (atoms x)) pos;
    List.iter (fun (_, x) -> add (Dkey g) (one Str); add (Elem g) x) kw; one None_
  | Str, ("split" | "rsplit" | "splitlines") -> let g = site (fn_of ctx.f).u e.loc 0 in add (Elem g) (one Str); one (Lst g)
  | Str, _ -> if n = "join" then List.iter walked pos; (match Hashtbl.find_opt str_methods n with Some r -> r | None -> List.iter leave pos; Top)
  | Iter g, "__next__" -> get (Elem g)
  | Iter g, "send" -> List.iter leave pos; get (Elem g)
  | Barr, ("append" | "extend" | "insert" | "clear" | "reverse" | "remove") -> one None_
  | Barr, "pop" -> one Int
  | Barr, "copy" -> one Barr
  | Arr _, ("append" | "extend" | "insert" | "reverse" | "remove" | "byteswap" | "frombytes" | "fromlist") -> List.iter leave pos; one None_
  | Arr floats, "pop" -> array_item floats
  | Arr _, ("index" | "count") -> List.iter leave pos; one Int
  | Arr floats, "tolist" -> let g = site (fn_of ctx.f).u e.loc 0 in add (Elem g) (array_item floats); one (Lst g)
  | Arr _, "tobytes" -> one Bytes
  | (Bytes | Barr), ("split" | "rsplit" | "splitlines") -> let g = site (fn_of ctx.f).u e.loc 0 in add (Elem g) (one a); one (Lst g)
  | (Bytes | Barr), _ when List.mem n same_bytes -> List.iter leave pos; one a
  | (Bytes | Barr), _ -> List.iter leave pos; List.iter (fun (_, x) -> leave x) kw; (match Hashtbl.find_opt (Lazy.force bytes_methods) n with Some r -> r | None -> Top)
  | Int, ("bit_length" | "bit_count") -> one Int
  | (Int | Float), "is_integer" -> one Bool
  | St g, ("union" | "intersection" | "difference" | "symmetric_difference") ->
    let h = site (fn_of ctx.f).u e.loc 0 in
    add (Elem h) (get (Elem g)); List.iter (fun x -> add (Elem h) (items x)) pos; one (St h)
  | (Lst g | St g | Iter g | Tups g), _ -> unknown [ Elem g ]
  | Dct g, _ -> unknown [ Dkey g; Elem g ]
  | Tup (g, k), _ -> unknown (List.init k (fun i -> Item (g, i)))
  | _ -> unknown []

(* The value of the one statement that binds the name [n], a local of the function or a variable of its module: none where
   anything else may. The names in it are the same scope's *)
let only_value (ctx : ctx) n =
  let plain (body : A.stmt list) =
    let rec binds_it (x : A.stmt) = Hashtbl.mem (W.assigned_names [ x ]) n || (match x.s with A.Delete ts -> List.exists (fun t -> List.mem n (W.target_names t)) ts | _ -> false)
                                    || List.exists (List.exists binds_it) (W.blocks x) in
    match List.filter binds_it body with
    | [ { A.s = A.Assign ([ { desc = A.Name m; _ } ], x); _ } ] when m = n -> Some x
    | _ -> None in
  match resolve ctx n with
  | Place (Var (id, _)) when id = ctx.f && not (List.mem_assoc n ctx.comp || Hashtbl.mem (rebound (fn_of id).orig) n) -> (match (fn_of id).body with
      | Def d when not (List.exists (fun (x : A.arg) -> x.name = n) (all_params d.fargs)) -> plain d.body
      | _ -> None)
  | Place (Glob (m, x)) when x = n && (fn_of ctx.f).u.cname = m && empty (get (Foreign (m, n))) -> plain (fn_of ctx.f).u.ast.body
  | _ -> None

(* What the names that an expression gives begin with: each whole name where they are all known *)
let names_of (ctx : ctx) (e : A.expr) : names_known =
  let both (a : names_known) (b : names_known) : names_known = match a, b with
    | Texts a, Texts b -> Texts (a @ b)
    | (Texts a | Begin a), (Texts b | Begin b) -> Begin (a @ b) in
  let consts (xs : A.expr list) = let ts = List.filter_map (fun (x : A.expr) -> match x.desc with A.Constant (A.Str t) -> Some t | _ -> None) xs in
    if xs <> [] && List.length ts = List.length xs then Some ts else None in
  let rec display depth (x : A.expr) = match x.desc with
    | A.Tuple xs | A.List xs -> consts xs
    (* (a tuple's items are for good; a list that has a name may be given others) *)
    | A.Name n when depth < 4 -> (match only_value ctx n with Some ({ A.desc = A.Tuple _ | A.Name _; _ } as x) -> display (depth + 1) x | _ -> None)
    | _ -> None in
  (* (a variable of the module in the module's own statements, which nothing else binds) *)
  let at_top n = match resolve ctx n with
    | Place (Glob (m, k)) -> let f = fn_of ctx.f in k = n && f.u.cname = m && (match f.body with Module _ -> true | _ -> false) && not (Hashtbl.mem (rebound f.orig) n) && empty (get (Foreign (m, n)))
    | _ -> false in
  let rec go depth (e : A.expr) = match e.desc with
    | A.Constant (A.Str t) -> Texts [ t ]
    | A.IfExp (_, a, b) when depth < 6 -> both (go (depth + 1) a) (go (depth + 1) b)
    | A.Name n when depth < 6 ->
      (match only_value ctx n with
       | Some x -> go (depth + 1) x
       | None ->
         (match List.find_opt (fun ((t : A.expr), _, body) -> t.desc = A.Name n && (narrowable ctx n || at_top n) && W.binding_sites body n = 0) ctx.loops with
          | Some (_, it, _) -> (match display 0 it with Some ts -> Texts ts | None -> Begin [ "" ])
          | None -> Begin [ "" ]))
    | _ -> Begin [ Unreached.begins e ] in
  go 0 e

(* argparse's own name that the expression is: SUPPRESS *)
let of_argparse (ctx : ctx) (e : A.expr) = match e.desc with
  | A.Name n -> (match resolve ctx n with
      | Place (Glob (m, x)) -> (match Hashtbl.find_opt (s ()).by_cname m with Some u when u.py = "argparse" -> Some (match String.rindex_opt x '.' with Some i -> String.sub x (i + 1) (String.length x - i - 1) | None -> x) | _ -> None)
      | _ -> None)
  | _ -> None

(* (over the copies of a function, and the times it is looked at) *)
let receives (u : unit_in) (l : A.loc) v =
  let t = (s ()).receivers in
  Hashtbl.replace t (u.cname, l) (match Hashtbl.find_opt t (u.cname, l) with Some old -> union old v | None -> v)

(* The function of the standard module struct that an expression names *)
let struct_name (ctx : ctx) (f : A.expr) =
  match f.desc with
  | A.Name n -> (match resolve ctx n with
      | Place (Glob (m, x) as k) when not (Hashtbl.mem (s ()).replaced k) && (match Hashtbl.find_opt (s ()).by_cname m with Some u -> u.std && u.py = "struct" | None -> false) -> Some x
      | _ -> None)
  | _ -> None

let under_ (ctx : ctx) l = if l = [] then ctx else { ctx with narrow = l @ ctx.narrow }

let compare_ (ops : A.cmpop list) (vs : v list) =
  (* (`xs.append == xs.append`: a method is equal to another read of it, where the list is the one object that an Any holds) *)
  List.iter (function Of x -> S.iter (function Meth _ as a -> leave_atom a | _ -> ()) x | Top -> ()) vs;
  List.iteri (fun i v -> match v with
      | Top -> List.iteri (fun j x -> if abs (i - j) = 1 then to_any x) vs
      | Of x -> S.iter (function Std (m, _) -> List.iteri (fun j x -> if abs (i - j) = 1 then given_to m x) vs | _ -> ()) x) vs;
  let vs = List.map as_lists vs in
  (* (two lists or tuples in order give what the items that differ first give) *)
  let equal = List.for_all (function A.Eq | A.NotEq -> true | _ -> false) ops in
  let rec plain_ d = function
    | Obj _ | Cls _ -> false
    | Lst g when not equal -> d < 3 && deep d (get (Elem g))
    | Tups g when not equal -> d < 3 && deep d (get (Elem g))
    | Tup (g, n) when not equal -> d < 3 && List.for_all (fun i -> deep d (get (Item (g, i)))) (List.init n Fun.id)
    | _ -> true
  and deep d = function Top -> false | Of s -> S.for_all (plain_ (d + 1)) s in
  let plain = plain_ 0 in
  (* (each two neighbours: a chain gives what one of its comparisons does) *)
  let special_ n a b = match a with
    | Obj (c, x) -> own_method c x n [ one a; one b ]
    | _ -> None in
  let ask a n b m =
    let l = special_ n a b and r = special_ m b a in
    let of_ = function Some (Of s) -> Of (S.remove Not_impl s) | Some Top -> Top | None -> none in
    (* (where neither says anything, identity decides; a method that does not answer leaves it to the other) *)
    let silent = function None -> true | Some (Of s) -> S.mem Not_impl s | Some Top -> false in
    joins [ of_ l; of_ r; (if silent l || silent r then one Bool else none) ] in
  let two (op : A.cmpop) l r =
    match op, l, r with
    | (A.Is | A.IsNot), _, _ -> one Bool
    | (A.In | A.NotIn), _, _ -> walked r; one Bool
    | _, Of x, Of y when S.for_all plain x && S.for_all plain y -> one Bool
    | _, Of x, Of y when S.for_all (function Lst _ | Tup _ | Tups _ -> true | _ -> false) (S.filter (fun a -> not (plain a)) (S.union x y)) -> leave l; leave r; Top
    | _, Of x, Of y ->
      joins (List.concat_map (fun a -> List.map (fun b ->
          match op, a, b with
          | _, (Lst _ | Tup _ | Tups _), (Lst _ | Tup _ | Tups _) when not (plain a && plain b) -> leave_atom a; leave_atom b; Top
          | A.Eq, _, _ -> ask a "__eq__" b "__eq__"
          (* (without a __ne__ it is the other of what __eq__ says, a bool) *)
          | A.NotEq, _, _ -> join (ask a "__ne__" b "__ne__") (one Bool)
          | A.Lt, _, _ -> ask a "__lt__" b "__gt__"
          | A.LtE, _, _ -> ask a "__le__" b "__ge__"
          | A.Gt, _, _ -> ask a "__gt__" b "__lt__"
          | A.GtE, _, _ -> ask a "__ge__" b "__le__"
          | _ -> one Bool) (S.elements y)) (S.elements x))
    (* (what may be anything: a bool, or what a comparison of the program's classes gives; the libraries' give bools) *)
    | _ ->
      leave l; leave r;
      (match op with A.Eq | A.NotEq -> () | A.Lt | A.Gt -> List.iter wild_read [ "__lt__"; "__gt__" ] | _ -> List.iter wild_read [ "__le__"; "__ge__" ]);
      let names = match op with
        | A.Eq -> [ "__eq__" ] | A.NotEq -> [ "__ne__" ] | A.Lt | A.Gt -> [ "__lt__"; "__gt__" ] | _ -> [ "__le__"; "__ge__" ] in
      joins (one Bool :: List.map (fun n -> get (compared n)) names) in
  let rec go ops vs = match ops, vs with
    | op :: ops, a :: (b :: _ as rest) -> join (two op a b) (if ops = [] then none else go ops rest)
    | _ -> none in
  go ops vs

(* (a str or an int that is written: an int's text begins with what no text of a str's tag does here) *)
let tag_text (x : A.expr) = match x.desc with
  | A.Constant (A.Str t) -> Some ("s" ^ t)
  | A.Constant (A.Int t) -> Option.map (fun n -> "i" ^ string_of_int n) (int_of_string_opt t)
  | _ -> None

(* The name and the place that an expression reads of a tuple in it: `op[0]`, or k of `for op in ops: k = op[0]`, where nothing else in the
   loop binds either *)
let tagged (ctx : ctx) (x : A.expr) =
  let place (x : A.expr) = match x.desc with
    | A.Subscript ({ desc = A.Name n; _ }, { desc = A.Constant (A.Int i); _ }) when narrowable ctx n -> Option.map (fun i -> (n, i)) (int_of_string_opt i)
    | _ -> None in
  match x.desc with
  | A.Name k when narrowable ctx k ->
    (* (`k = op[0]` at the top of the loop's own body, or of the function's for a parameter) *)
    let given (b : A.stmt list) = List.find_map (fun (st : A.stmt) -> match st.s with
        | A.Assign ([ { desc = A.Name m; _ } ], v) when m = k -> place v
        | _ -> None) b in
    let in_loop = List.find_map (fun ((t : A.expr), _, body) ->
        if W.binding_sites body k = 0 then None
        else Some (match given body with
            | Some (n, i) when W.binding_sites body k = 1 && List.mem n (W.target_names t) && W.binding_sites body n = 0 -> Some (n, i)
            | _ -> None)) ctx.loops in
    (match in_loop, (fn_of ctx.f).body with
     | Some found, _ -> found
     | None, Def d when W.binding_sites d.body k = 1 -> (match given d.body with Some (n, i) when fixed ctx.f n -> Some (n, i) | _ -> None)
     | _ -> None)
  | _ -> place x

(* t + (x,), t * n of tuples: a tuple of the items of both, by their places where each side is one tuple alone *)
let joined (u : unit_in) (loc : A.loc) op l r =
  let tuples = function Of x when not (S.is_empty x) -> S.for_all (function Tup (g, _) -> not (is_rest g) | Tups _ -> true | _ -> false) x | _ -> false in
  let number = function Of x when not (S.is_empty x) -> S.for_all (fun a -> a = Int || a = Bool) x | _ -> false in
  let of_any vs = let g = site u loc 17 in List.iter (fun v -> add (Elem g) (items v)) vs; Some (one (Tups g)) in
  match op, l, r with
  | A.Add, Of x, Of y when tuples l && tuples r ->
    let g = site u loc 18 in
    (match S.elements x, S.elements y with
     | [ Tup (a, n) ], [ Tup (b, m) ] when a <> g && b <> g && n + m <= 32 ->
       List.iteri (fun i k -> add (Item (g, i)) (get k)) (List.init n (fun i -> Item (a, i)) @ List.init m (fun i -> Item (b, i)));
       Some (one (Tup (g, n + m)))
     | _ -> of_any [ l; r ])
  | A.Mult, _, _ when tuples l && number r -> of_any [ l ]
  | A.Mult, _, _ when tuples r && number l -> of_any [ r ]
  | _ -> None

(* What a power gives, [v] but for this: of a float it may be a complex number (Syntax.Complex_forms) *)
let power (u : unit_in) loc (op : A.binop) l r v =
  let float = function Top -> true | Of s -> S.mem Float s in
  if op = A.Pow && Hashtbl.mem Syntax.Complex_forms.open_powers (u.display, Syntax.Complex_forms.place loc) && float r then Top else v

(* The displays inside a long one, `TABLE = {1: (b"a", 0), 2: (b"b", 1), ...}`: those of one shape are one place, or the set of what the table
   holds would be past what is told apart (too_many) *)
let rec share_sites (u : unit_in) (xs : A.expr list) =
  let s = s () in
  let x = if s.cur >= 0 then s.fns.(s.cur).ictx else 0 in
  let shape (e : A.expr) = match e.desc with
    | A.Tuple xs when not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) xs) -> Some (0, List.length xs)
    | A.List _ -> Some (1, 0) | A.Dict _ -> Some (2, 0) | A.Set _ -> Some (3, 0)
    | _ -> None in
  let shapes = List.sort_uniq compare (List.filter_map shape xs) in
  List.iter (fun k ->
      match List.filter (fun e -> shape e = Some k) xs with
      | (first : A.expr) :: (second :: _ as rest) when not (Hashtbl.mem s.sites (u.cname, second.loc, 0, x)) ->
        let g = site u first.loc 0 in
        List.iter (fun (e : A.expr) ->
            Hashtbl.replace s.sites (u.cname, e.loc, 0, x) g;
            if x <> 0 then Hashtbl.replace s.sites (u.cname, e.loc, 0, 0) (whole_site g)) rest;
        let all = first :: rest in
        let items (e : A.expr) = match e.desc with A.Tuple xs | A.List xs | A.Set xs -> xs | A.Dict (_, vs) -> vs | _ -> [] in
        if fst k = 0 then List.iter (fun i -> share_sites u (List.map (fun e -> List.nth (items e) i) all)) (List.init (snd k) Fun.id)
        else share_sites u (List.concat_map items all)
      | _ -> ()) shapes

(* A slice becomes a value that the program can index with: slice(...), what an object's __getitem__ is given *)
let sliced () = add slices Top

let type_of (ctx : ctx) (e : A.expr) = match e.desc with
  | A.Call ({ desc = A.Name "type"; _ }, [ ({ desc; _ } as x) ], []) when (match desc with A.Starred _ -> false | _ -> true)
                                                                       && (match resolve ctx "type" with Builtin _ -> true | _ -> false) -> Some x
  | _ -> None

(* A slice's bound that is written there: Some None where it has none, None where it is no constant *)
let written_bound (x : A.expr option) = match x with
  | None | Some { desc = A.Constant A.None_; _ } -> Some None
  | Some { desc = A.Constant (A.Int k); _ } -> Option.map Option.some (int_of_string_opt k)
  | Some { desc = A.UnaryOp (A.USub, { desc = A.Constant (A.Int k); _ }); _ } -> Option.map (fun k -> Some (- k)) (int_of_string_opt k)
  | Some _ -> None

(* -- an action of the program's own, `class Up(argparse.Action)` --

   argparse makes its object with what add_argument() is given, and calls it with the parser, what it fills, the values and the option as it is on the
   command line. The names that it stores by `self.dest` are those of the arguments that have it for an action. *)

(* The classes that `action=...` gives: None where it may be another thing *)
let rec own_actions (ctx : ctx) (kws : A.keyword list) =
  match List.find_opt (fun (k : A.keyword) -> k.arg = Some "action") kws with
  | None | Some { value = { desc = A.Constant _; _ }; _ } -> None
  | Some k -> (match eval ctx k.value with
      | Of x when S.for_all (function Cls c -> (cls_of c).action && not (cls_of c).opaque | _ -> false) x -> Some (List.filter_map (function Cls c -> Some c | _ -> None) (S.elements x))
      | _ -> None)

(* add_argument(..., action=C): argparse makes an object of [c], and calls it *)
and acts (ctx : ctx) (e : A.expr option) c dest values (kws : A.keyword list) =
  let s = s () in
  let u = (fn_of ctx.f).u in
  let self = one (Obj (c, 0)) in
  let key = Parsed ("=<dests>" ^ string_of_int c) in
  (match dest with
   | Some d ->
     let known = Option.value (Hashtbl.find_opt s.act_dests c) ~default:[] in
     if not (List.mem d known) then (Hashtbl.replace s.act_dests c (d :: known); touch key)
   | None -> add key Top);
  made c; lib_uses c;
  let at = match e with Some e -> e.loc | None -> (cls_of c).cloc in
  (* (a list that argparse makes: one of dynamic code's) *)
  let strings = let g = site u at 21 in Hashtbl.replace s.leaky (Sites (whole_site g)) (); add ~quiet:true (Elem g) Top; one (Lst g) in
  let given = List.filter_map (fun (k : A.keyword) -> match k.arg with
      | Some n when not (List.mem n [ "action"; "dest" ]) -> Some (n, eval ctx k.value) | _ -> None) kws in
  (* (set_defaults() says another, argument_default one for all: unparsed) *)
  let given = if empty (get (Parsed "=<defaults>")) then given else ("default", Top) :: List.remove_assoc "default" given in
  let given = if List.mem_assoc "required" given then given else ("required", one Bool) :: given in
  List.iter (fun m ->
      let takes n = (args_of (fn_of m)).kwarg <> None || List.exists (fun (a : A.arg) -> a.name = n) (all_params (args_of (fn_of m))) in
      ignore (call_fn m [ self ] (("option_strings", strings) :: ("dest", one Str) :: List.filter (fun (n, _) -> n <> "required" || takes n) given) ~star:false))
    (Option.value (static_binding c "__init__") ~default:[]);
  let values = if static_binding c "__init__" = None && List.for_all (keeps_given c) [ "nargs"; "type"; "const"; "default"; "choices" ] then values else Top in
  let parser_ = std_object "argparse" "ArgumentParser" in
  let filled = join (std_object "argparse" "Namespace") (get (Parsed "=<objects>")) in
  let call = attribute self "__call__" in
  ignore (call_value call [ parser_; filled; values; Of (S.of_list [ Str; None_ ]) ] [] ~star:false)

(* add_argument(...) *)
and adds_argument ?at (ctx : ctx) (args : A.expr list) (kws : A.keyword list) =
  let text (e : A.expr) = match e.desc with A.Constant (A.Str t) -> Some t | _ -> None in
  let kw n = List.find_map (fun (k : A.keyword) -> if k.arg = Some n then Some k.value else None) kws in
  let names = List.filter_map text args in
  let suppressed e = of_argparse ctx e = Some "SUPPRESS" in
  let action = match kw "action" with
    | None -> Some "store"
    | Some e -> (match text e with Some t -> Some t | None ->
        if of_argparse ctx e = Some "BooleanOptionalAction" then Some "optional" else if own_actions ctx kws <> None then Some "own" else None) in
  let own = Option.value (own_actions ctx kws) ~default:[] in
  let nothing_known () = List.iter (fun c -> acts ctx at c None Top kws) own in
  let optional = List.exists (String.starts_with ~prefix:"-") names in
  let bare n =
    let rec from i = if i < String.length n && n.[i] = '-' then from (i + 1) else i in
    let i = from 0 in
    String.map (fun c -> if c = '-' then '_' else c) (String.sub n i (String.length n - i)) in
  let dest = match kw "dest" with
    | Some e when suppressed e -> Some None
    | Some e -> Option.map Option.some (text e)
    | None when not optional -> (match names with [ n ] -> Some (Some n) | _ -> None)
    | None -> let long = List.filter (String.starts_with ~prefix:"--") names in
      Some (Some (bare (match long with n :: _ -> n | [] -> List.hd names))) in
  if List.length names <> List.length args || List.exists (fun (k : A.keyword) -> k.arg = None) kws then begin
    nothing_known ();
    unparsed ~known:(action <> None && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws
                     && List.for_all (fun (x : A.expr) -> match x.desc with A.Starred _ -> false | _ -> true) args) ()
  end
  else match action, dest with
    | Some ("help" | "version"), _ -> ()
    | _, Some None -> nothing_known ()
    | None, _ -> unparsed ()
    | _, None -> nothing_known (); unparsed ~known:true ()
    | Some action, Some (Some dest) ->
      let ev e = eval ctx e in
      let typed = lazy (match kw "type" with
          | None | Some { desc = A.Constant A.None_; _ } -> one Str
          | Some { desc = A.Name n; _ } when (match resolve ctx n with Builtin _ -> true | _ -> false) ->
            (match n with "int" -> one Int | "float" -> one Float | "str" -> one Str | "bool" -> one Bool | _ -> Top)
          | Some e -> (match ev e with
              | Of x as f when not (S.is_empty x) && S.for_all (function Fn f -> not (fn_of f).ext && not (fn_of f).is_async | Bound _ | Bound_cls _ -> true | _ -> false) x -> as_parsed (call_value f [ one Str ] [] ~star:false)
              | Of x when S.is_empty x -> none
              | _ -> Top)) in
      (* (a text that is a default is converted as one that is given) *)
      let converted v = match v with
        | Of x when S.mem Str x -> join0 (Of (S.remove Str x)) (Lazy.force typed)
        | v -> v in
      let given ~absent n = match kw n with
        | None -> absent
        | Some e when suppressed e -> none
        | Some e -> converted (as_parsed (ev e)) in
      let required = match kw "required" with Some { desc = A.Constant (A.Bool true); _ } -> true | _ -> false in
      let default ~absent () = if required then none else given ~absent "default" in
      let v = match action with
        | "own" when own = [] -> none   (* (the class is not known yet) *)
        | "own" ->
          let values = match kw "nargs" with
            | None -> Lazy.force typed
            | Some e when text e = Some "?" -> join0 (Lazy.force typed) (join0 (given ~absent:(one None_) "const") (default ~absent:(one None_) ()))
            | _ -> Top in
          List.iter (fun c -> acts ctx at c (Some dest) values kws) own;
          if List.for_all (fun c -> keeps_given c "default") own then given ~absent:(one None_) "default" else Top
        | "store" ->
          let nargs = match kw "nargs" with None | Some { desc = A.Constant A.None_; _ } -> `One | Some e -> (match text e with Some "?" -> `Maybe | _ -> `Several) in
          (match nargs with
           | `One -> join0 (Lazy.force typed) (if optional then default ~absent:(one None_) () else none)
           | `Maybe -> join0 (Lazy.force typed) (join0 (given ~absent:(one None_) "const") (default ~absent:(one None_) ()))
           | `Several -> Top)
        | "store_true" | "store_false" -> join0 (one Bool) (default ~absent:(one Bool) ())
        | "optional" -> join0 (one Bool) (default ~absent:(one None_) ())
        | "store_const" -> join0 (given ~absent:(one None_) "const") (default ~absent:(one None_) ())
        | "count" -> (match given ~absent:(one None_) "default" with
            | Of x when S.for_all (function Int | Bool | None_ -> true | _ -> false) x -> join0 (one Int) (default ~absent:(one None_) ())
            | _ -> Top)
        | _ -> Top in
      if action <> "own" || own <> [] then add (Parsed dest) v;
      (* (the default is there first as it is written, whatever follows, and stays where the command line is wrong) *)
      let first = match kw "default" with
        | Some e when suppressed e -> none
        | Some e -> as_parsed (ev e)
        | None -> if action = "store_true" || action = "store_false" then one Bool else one None_ in
      if action <> "own" || own <> [] then
      puts ~kind:(match action with "count" -> One_more | "append" | "append_const" | "extend" -> Longer | _ -> Put)
          ~there:(match action with
              (* (a default that is a text is converted where the object holds that very text) *)
              | "store" -> (match kw "nargs" with
                  | None | Some { desc = A.Constant A.None_; _ } -> Lazy.force typed
                  | Some e when text e = Some "?" -> join0 (Lazy.force typed) (join0 (given ~absent:(one None_) "const") (if optional then none else default ~absent:(one None_) ()))
                  | _ -> Top)
              | "store_true" | "store_false" | "optional" -> one Bool
              | "store_const" -> given ~absent:(one None_) "const"
              | "own" when kw "type" <> None -> Lazy.force typed
              | "count" | "own" -> none
              | _ -> Top) dest (join first v);
      if not (List.mem action [ "store"; "store_true"; "store_false"; "optional"; "store_const"; "count"; "append"; "append_const"; "extend"; "own" ]) then unparsed ()

(* What is called of a parser, a group of its or the like, or of what may be one *)
and parser_called ?at (ctx : ctx) n (args : A.expr list) (kws : A.keyword list) =
  match n with
  | "add_argument" -> adds_argument ?at ctx args kws
  | "set_defaults" ->
    add (Parsed "=<defaults>") (one Int);
    List.iter (fun (k : A.keyword) -> match k.arg with
        | Some n -> let v = as_parsed (eval ctx k.value) in add (Parsed n) v; puts ~there:none n v
        | None -> unparsed ~known:true ()) kws
  | "add_subparsers" ->
    add (Parsed "=<parsers>") (one Int);
    (match List.find_opt (fun (k : A.keyword) -> k.arg = Some "dest") kws with
     | None when args = [] && List.for_all (fun (k : A.keyword) -> k.arg <> None && k.arg <> Some "action") kws -> ()
     | Some { value = { desc = A.Constant (A.Str d); _ }; _ } when args = [] && List.for_all (fun (k : A.keyword) -> k.arg <> None && k.arg <> Some "action") kws ->
       let required = List.exists (fun (k : A.keyword) -> k.arg = Some "required" && k.value.desc = A.Constant (A.Bool true)) kws in
       add (Parsed d) (if required then one Str else Of (S.of_list [ Str; None_ ]));
       puts d (Of (S.of_list [ Str; None_ ]))
     | _ -> unparsed ())
  | "register" -> unparsed ()
  | _ -> ()

(* `for depth, kind, thing in seen:`: in the loop, the tuples of which [k] is an item, the place there, and the other names with theirs, where
   nothing in the body binds them: they are of one tuple there *)
and unpacked_with (ctx : ctx) (x : A.expr) =
  match x.desc with
  | A.Name k when narrowable ctx k ->
    (match List.find_opt (fun ((t : A.expr), _, _) -> List.mem k (W.target_names t)) ctx.loops with
     | Some ({ desc = (A.Tuple ts | A.List ts); _ }, it, body)
       when W.binding_sites body k = 0 && List.exists (fun (t : A.expr) -> t.desc = A.Name k) ts
            && not (List.exists (fun (t : A.expr) -> match t.desc with A.Starred _ -> true | _ -> false) ts) ->
       let own n = narrowable ctx n && W.binding_sites body n = 0 in
       let places = List.filter_map Fun.id (List.mapi (fun i (t : A.expr) -> match t.desc with A.Name n when own n -> Some (n, i) | _ -> None) ts) in
       let n = List.length ts in
       (match items (eval ctx it) with
        | Of v when S.for_all (function Tup (g, m) -> m = n && not (is_rest g) | None_ -> true | _ -> false) v ->
          Some (List.assoc k places, List.remove_assoc k places, List.filter_map (function Tup (g, _) -> Some g | _ -> None) (S.elements v))
        | _ -> None)
     | _ -> None)
  | _ -> None

(* What a condition lets through of the locals it tests, where it is true and where it is false: `x is None`,
   `x is not None`, `x` (no None where true), isinstance(x, C), `not`, `and`, `or` *)
and cond (ctx : ctx) (c : A.expr) : (string * (atom -> bool)) list * (string * (atom -> bool)) list =
  let name (x : A.expr) = match x.desc with A.Name n when narrowable ctx n -> Some n | _ -> None in
  let is_none = function None_ -> true | _ -> false in
  match c.desc with
  | A.Compare (x, [ (A.Is | A.IsNot) as op ], [ { desc = A.Constant A.None_; _ } ]) ->
    (match name x with
     | Some n ->
       let yes = [ (n, is_none) ] and no = [ (n, fun a -> not (is_none a)) ] in
       if op = A.Is then (yes, no) else (no, yes)
     | None -> ([], []))
  | A.Name _ -> (match name c with Some n -> ([ (n, fun a -> not (is_none a)) ], []) | None -> ([], []))
  (* (`op[0] == "line"` of a tuple whose displays say what is there) *)
  | A.Compare ({ desc = A.Constant (A.Str _ | A.Int _); _ } as t, [ (A.Eq | A.NotEq) as op ], [ x ]) when (match x.desc with A.Constant _ -> false | _ -> true) ->
    cond ctx { c with desc = A.Compare (x, [ op ], [ t ]) }
  | A.Compare (x, [ (A.Eq | A.NotEq | A.In | A.NotIn) as op ], [ t ]) ->
    let texts = match op, t.desc with
      | (A.Eq | A.NotEq), A.Constant (A.Str _ | A.Int _) -> Option.map (fun t -> [ t ]) (tag_text t)
      | (A.In | A.NotIn), (A.Tuple ts | A.List ts | A.Set ts) ->
        let texts = List.filter_map tag_text ts in
        if List.compare_lengths texts ts = 0 then Some texts else None
      | _ -> None in
    let is_ = function Some t -> List.mem t (Option.value texts ~default:[]) | None -> false in
    let tags_at (g, i) = Hashtbl.find_opt (s ()).tags (whole_site g, i) in
    let may (g, i) = match tags_at (g, i) with Some ts -> List.exists (fun t -> t = None || is_ t) ts | None -> true
    and may_not (g, i) = match tags_at (g, i) with Some ts -> not (List.for_all is_ ts) | None -> true in
    let turned (yes, no) = if op = A.Eq || op = A.In then (yes, no) else (no, yes) in
    (match (if texts = None then None else unpacked_with ctx x) with
    | Some (i, beside, gs) ->
      (* (what the other names hold where it is so: the items of the tuples that have it) *)
      let side which = List.map (fun (m, j) ->
          match joins (List.filter_map (fun g -> if which (g, i) then Some (get (Item (g, j))) else None) gs) with
          | Top -> (m, fun _ -> true)
          | Of held -> (m, among held)) beside in
      turned (side may, side may_not)
    | None ->
    (match texts, (if texts = None then None else tagged ctx x) with
     | Some _, Some (n, i) ->
       let at which = function Tup (g, k) when i < k && not (is_rest g) -> which (g, i) | _ -> true in
       turned ([ (n, at may) ], [ (n, at may_not) ])
     | _ -> ([], [])))
  | A.UnaryOp (A.Not, x) -> let yes, no = cond ctx x in (no, yes)
  | A.BoolOp (A.And, xs) -> (List.concat_map (fun x -> fst (cond ctx x)) xs, [])
  | A.BoolOp (A.Or, xs) -> ([], List.concat_map (fun x -> snd (cond ctx x)) xs)
  | A.Call ({ desc = A.Name "isinstance"; _ }, [ x; t ], []) when (match resolve ctx "isinstance" with Builtin _ -> true | _ -> false) ->
    (match name x, instance_of ctx t with
     | Some n, Some (surely, maybe) -> ([ (n, maybe) ], [ (n, fun a -> not (surely a)) ])
     | _ -> ([], []))
  | _ -> ([], [])

(* isinstance with [t]: the values that surely are instances, and those that may be. An object of a class that
   is not followed, or with a base outside the program, may be one of anything. *)
and instance_of (ctx : ctx) (t : A.expr) : ((atom -> bool) * (atom -> bool)) option =
  let unknown = function Obj (c, _) -> let k = cls_of c in ignore (get1 (Shape c)); k.opaque || (k.outside || k.action) | Std _ -> true | _ -> false in
  let builtin_ pm = Some (pm, fun a -> pm a || unknown a) in
  match t.desc with
  | A.Tuple ts ->
    let parts = List.map (instance_of ctx) ts in
    if parts = [] || List.exists (fun x -> x = None) parts then None
    else (let parts = List.filter_map Fun.id parts in
          Some ((fun a -> List.exists (fun (s, _) -> s a) parts), fun a -> List.exists (fun (_, m) -> m a) parts))
  | A.Name n when (match resolve ctx n with Builtin _ -> true | _ -> false) ->
    (match n with
     | "int" -> builtin_ (function Int | Bool -> true | _ -> false)
     | "float" -> builtin_ (function Float -> true | _ -> false)
     | "bool" -> builtin_ (function Bool -> true | _ -> false)
     | "str" -> builtin_ (function Str -> true | _ -> false)
     | "bytes" -> builtin_ (function Bytes -> true | _ -> false)
     | "list" -> (fun pm -> Some (pm, fun a -> pm a || unknown a || (match a with Lst _ -> true | _ -> false))) (function Lst g -> made_as g = None | Obj (c, _) -> (cls_of c).below_list | _ -> false)
     | "dict" -> builtin_ (function Dct _ -> true | _ -> false)
     | "tuple" -> builtin_ (function Tup _ | Tups _ -> true | a -> is_named a)
     | "bytearray" -> builtin_ (function Barr -> true | _ -> false)
     | _ when Hashtbl.mem (Lazy.force exceptions) n ->
       let below = function Exc m -> exc_below m n | Obj (c, _) -> List.exists (fun m -> exc_below m n) (cls_of c).excs | _ -> false in
       Some (below, fun a -> below a || unknown a || (match a with Exc _ -> true | _ -> false))
     | "set" | "frozenset" -> Some ((fun _ -> false), fun a -> (match a with St _ -> true | _ -> false) || unknown a)
     | _ -> None)
  | _ ->
    (match eval ctx t with
     | Of s when S.cardinal s = 1 ->
       (match S.choose s with
        | Cls c when not (cls_of c).opaque ->
          let below d = ignore (get1 (Shape d)); List.mem c (cls_of d).mro in
          Some ((function Obj (d, _) -> not (cls_of d).opaque && below d | _ -> false),
                (function Obj (d, _) -> (cls_of d).opaque || below d | _ -> false))
        | _ -> None)
     | _ -> None)

and eval (ctx : ctx) (e : A.expr) : v =
  if not convert then eval_ ctx e
  else begin
    let above = !anything_in in
    anything_in := false;
    let v = eval_ ctx e in
    if !why then begin
      (* (an expression that gives anything, where nothing in it does: what no rule follows) *)
      let u = (fn_of ctx.f).u in
      let read = match e.desc with
        | A.Name _ | A.Attribute _ | A.Subscript _ -> true
        | A.Call (f, _, _) -> (match Hashtbl.find_opt (s ()).values (u.cname, f.loc) with
            | Some (Of x) -> S.exists (function Fn f | Bound (_, _, f) | Bound_cls (_, f) -> not (fn_of f).ext | _ -> false) x
            | _ -> false)
        | _ -> false in
      if v = Top && not !anything_in && not read && not u.std && not (Hashtbl.mem told_places (u.cname, e.loc)) then begin
        Hashtbl.replace told_places (u.cname, e.loc) ();
        prerr_endline (Printf.sprintf "flow: not followed: %s:%d:%d-%d:%d" u.path e.loc.line e.loc.col e.loc.end_line e.loc.end_col)
      end
    end;
    anything_in := above || v = Top;
    gives ctx e.loc v;
    v
  end

(* (str(x), f"{x}" and the like of an object whose __str__ may give one of a class below str: that object) *)
and eval_ (ctx : ctx) (e : A.expr) : v =
  let v = eval_written ctx e in
  if not (Syntax.Str_results.active ()) || v = Top then v
  else match Syntax.Str_results.text_of e with
    | None -> v
    | Some x -> (match eval_written ctx x with
        | Of xs when S.for_all (function Int | Float | Bool | Str | Bytes | Barr | None_ | Range | Arr _ | Lst _ | Dct _ | St _ | Tup _ | Tups _ -> true | _ -> false) xs -> v
        | _ -> Top)

and eval_written (ctx : ctx) (e : A.expr) : v =
  let u = (fn_of ctx.f).u in
  let ev = eval ctx in
  match e.desc with
  | A.Constant c -> (match c with
      | A.Int _ -> one Int | A.Float _ -> one Float | A.Str _ -> one Str | A.Bytes _ -> one Bytes | A.Bool _ -> one Bool | A.None_ -> one None_
      | A.Imag _ | A.Ellipsis -> Top)
  | A.JoinedStr xs -> List.iter (fun x -> ignore (ev x)) xs; one Str
  | A.FormattedValue (x, _, spec) -> ignore (ev x); Option.iter (fun x -> ignore (ev x)) spec; one Str
  (* (the mark of a variable without a value yet: no program reads it) *)
  | A.Name n when n = Dynamic.unbound_name -> none
  | A.Name "slice" when (match resolve ctx "slice" with Builtin _ -> true | _ -> false) -> sliced (); Top
  | A.Name "NotImplemented" when (match resolve ctx "NotImplemented" with Builtin _ -> true | _ -> false) -> one Not_impl
  | A.Name n when (match List.assoc_opt n ctx.last with Some (alone, _) -> alone | None -> false) -> narrowed ctx n (Lazy.force (snd (List.assoc n ctx.last)))
  | A.Name n -> (match resolve ctx n with
      | Place (Cattr (c, _) as k) ->
        (* (a class body reads the name of the scope around it until it binds its own) *)
        joins [ get k; of_list (List.map (fun m -> Fn m) (Hashtbl.find_all (cls_of c).methods n)); eval { ctx with in_cls = None } e ]
      | Place (Glob (m, _) as k) when Hashtbl.mem (Lazy.force builtin_names) n ->
        (* (a module's name that is a built-in's too is the built-in until the module binds it) *)
        let cur = fn_of ctx.f in
        let before = match Hashtbl.find_opt (s ()).first_bound (m, n) with
          | None -> true
          | Some line -> (match cur.body with Module _ -> cur.u.cname = m && e.loc.line <= line | _ -> false) in
        if before then join (get k) Top else get k
      | Place (Var (id, _) as k) ->
        (match ctx.beside with
         | Some (f, g) when f = id && fixed id n && not (List.mem_assoc n (fn_of id).anns)
                            && (let a = args_of (fn_of id) in List.exists (fun (x : A.arg) -> x.name = n) (params a @ a.kwonlyargs)) ->
           narrowed ctx n (get (Paired (g, n)))
         | _ -> narrowed ctx n (get k))
      | Place (Glob (m, _) as k) ->
        let v = get k in
        (match Hashtbl.find_opt (s ()).by_cname m with
         | Some v' when v'.std && v = Top && u.cname <> m && not (Hashtbl.mem (s ()).inert (u.cname, e.loc)) -> put_out v'.py
         | _ -> ());
        narrowed ctx n v
      | Place k -> narrowed ctx n (get k)
      | Builtin b ->
        if Hashtbl.mem by_value (u.cname, e.loc) then begin
          computes ctx e e Top "" [ "" ];
          match b with
          | "getattr" -> ignore (read_named Top "" [ "" ])
          | "hasattr" -> has_named Top [ "" ]
          | "setattr" -> store_named Top "" [ "" ] Top
          | _ -> ()
        end;
        Top)
  | A.NamedExpr (t, x) -> let v = ev x in assign ctx t v; v
  | A.Lambda (a, b) ->
    let id = new_fn u e.loc (Lam (a, b)) "<lambda>" ~parent:(Some ctx.f) ~cls:None ~kind:Plain in
    defaults ctx id a;
    one (Fn id)
  | A.IfExp (c, a, b) -> ignore (ev c); let yes, no = cond ctx c in join (eval (under_ ctx yes) a) (eval (under_ ctx no) b)
  | A.BoolOp (op, xs) ->
    (* (an operand is reached where those before it were true, of `and`, or false; `or` gives none of them but
       the last where it is None) *)
    let rec go ctx = function
      | [] -> none
      | [ x ] -> eval ctx x
      | x :: rest ->
        let v = eval ctx x in
        let yes, no = cond ctx x in
        let v = if op = A.Or then (match v with Of s -> Of (S.remove None_ s) | Top -> Top) else v in
        join v (go (under_ ctx (if op = A.And then yes else no)) rest) in
    go ctx xs
  | A.UnaryOp (A.Not, x) -> ignore (ev x); one Bool
  | A.UnaryOp (_, x) -> (match ev x with
      | Of s when S.for_all (fun a -> number a || a = None_) s -> Of (S.map (function Bool -> Int | a -> a) (S.remove None_ s))
      | v -> leave v; Top)
  (* (an int to the power of a constant that is not negative is an int) *)
  | A.BinOp (a, A.Pow, { desc = A.Constant (A.Int _); _ }) when (match ev a with Of s -> not (S.is_empty s) && S.for_all (fun a -> a = Int || a = Bool) s | Top -> false) -> one Int
  | A.BinOp (a, op, b) -> let l = ev a in let r = ev b in power u e.loc op l r (match joined u e.loc op l r with Some v -> v | None -> binop op l r)
  (* (the class of a value, compared or named: no object of it is made) *)
  | A.Compare (a, ops, bs) -> compare_ ops (List.map (fun x -> match type_of ctx x with Some y -> ignore (ev y); one Range | None -> ev x) (a :: bs))
  | A.Attribute (x, ("__name__" | "__qualname__" | "__module__")) when type_of ctx x <> None -> ignore (ev (Option.get (type_of ctx x))); one Str
  | A.Attribute (x, "__dict__") -> let xv = latest ctx x in receives u x.loc xv; dict_of ctx e x xv; Top
  | A.Attribute (x, ("__setattr__" | "__getattribute__" | "__delattr__")) when Hashtbl.length by_value > 0 && Hashtbl.mem by_value (u.cname, e.loc) ->
    leave (ev x); by_any_name ctx e; Top
  | A.Attribute (x, n) -> let xv = latest ctx x in receives u x.loc xv; attribute xv n
  | (A.List xs | A.Dict (_, xs) | A.Set xs) when (if List.compare_length_with xs 16 > 0 then share_sites u xs; false) -> Top
  | A.List xs when xs <> [] && List.compare_length_with xs 64 <= 0 && not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) xs) ->
    let g = site u e.loc 0 in
    List.iteri (fun i x -> put_at g i (ev x)) xs;
    one (Lst g)
  | A.List xs | A.Set xs ->
    let g = site u e.loc 0 in
    List.iter (fun (x : A.expr) -> match x.desc with A.Starred y -> add (Elem g) (items (ev y)) | _ -> add (Elem g) (ev x)) xs;
    one (match e.desc with A.List _ -> Lst g | _ -> St g)
  | A.Tuple xs ->
    if List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) xs then (List.iter (fun x -> leave (ev x)) xs; Top)
    else begin
      let g = site u e.loc 0 in
      List.iteri (fun i (x : A.expr) ->
          let tag = tag_text x in
          let known = Option.value (Hashtbl.find_opt (s ()).tags (whole_site g, i)) ~default:[] in
          if not (List.mem tag known) then Hashtbl.replace (s ()).tags (whole_site g, i) (tag :: known);
          add (Item (g, i)) (ev x)) xs;
      one (Tup (g, List.length xs))
    end
  | A.Dict (ks, vs) ->
    let g = site u e.loc 0 in
    List.iter2 (fun k x -> match k with
        | Some k -> add (Dkey g) (ev k); add (Elem g) (ev x)
        | None ->
          let v = ev x in
          if not (into_dict g v) then (leave v; add (Dkey g) Top; add (Elem g) Top)) ks vs;
    one (Dct g)
  | A.ListComp (x, gs) | A.SetComp (x, gs) | A.GeneratorExp (x, gs) ->
    (* (a generator runs later, when a test may hold no more) *)
    let ctx = match e.desc with A.GeneratorExp _ -> { ctx with narrow = []; last = []; beside = None } | _ -> ctx in
    let ctx = comprehension ctx gs in
    let g = site u e.loc 0 in
    add (Elem g) (eval ctx x);
    one (match e.desc with A.ListComp _ -> Lst g | A.SetComp _ -> St g | _ -> Iter g)
  | A.DictComp (k, x, gs) ->
    let ctx = comprehension ctx gs in
    let g = site u e.loc 0 in
    add (Dkey g) (eval ctx k); add (Elem g) (eval ctx x);
    one (Dct g)
  | A.Subscript (x, { desc = A.Slice (a, b, c); _ }) ->
    List.iter (fun x -> Option.iter (fun x -> ignore (ev x)) x) [ a; b; c ];
    (match as_tuples (ev x) with
     | Top -> any_indexed (); sliced (); Top
     | Of s' -> joins (List.map (function
         (* (from another place than the first: a list of its own) *)
         | Lst g when a <> None || c <> None && Hashtbl.mem (s ()).positioned (whole_site g) ->
           let h = site u e.loc 15 in
           add (Elem h) (get (Elem g)); one (Lst h)
         | (Lst _ | Str | Bytes | Barr | Arr _) as a -> one a
         | None_ | Int | Float | Bool -> none   (* (a TypeError) *)
         (* (of a tuple between bounds that are written: the items there, in a tuple of its own) *)
         | Tup (g, n) when c = None && written_bound a <> None && written_bound b <> None ->
           let at d x = match Option.get (written_bound x) with None -> d | Some k -> max 0 (min n (if k < 0 then k + n else k)) in
           let from = at 0 a in
           let m = max 0 (at n b - from) and h = site u e.loc 0 in
           for i = 0 to m - 1 do add (Item (h, i)) (get (Item (g, from + i))) done;
           one (Tup (h, m))
         | Tups g -> one (Tups g)
         | Tup _ as a -> let h = site u e.loc 16 in add (Elem h) (items (one a)); one (Tups h)
         | a -> sliced (); leave_atom a; Top) (S.elements s')))
  | A.Subscript (x, i) ->
    let iv = ev i in
    (* (an index that may be anything may be a slice, where the program has them as values) *)
    let part a = if iv = Top && get slices = Top then one a else none in
    (match as_tuples (ev x) with
     | Top -> any_indexed (); leave iv; Top
     | Of s -> joins (List.map (function
         | Lst g -> join (match i.desc with
             | A.Constant (A.Int k) when (match int_of_string_opt k with Some k -> k < 64 | None -> false) -> at_place g (int_of_string k)
             | _ -> get (Elem g)) (part (Lst g))
         (* (a defaultdict puts a key into itself that it is asked for) *)
         | Dct g -> if made_as g = Some "defaultdict" then add (Dkey g) iv; under_key g (Some i)
         | (Tup _ | Tups _) as a when part a <> none -> leave_atom a; Top
         | Tups g -> get (Elem g)
         | Tup (g, n) -> (match i.desc with
             | A.Constant (A.Int k) when (match int_of_string_opt k with Some k -> k < n | None -> false) -> get (Item (g, int_of_string k))
             | _ -> joins (List.init n (fun k -> get (Item (g, k)))))
         | Str -> one Str
         | (Bytes | Barr) as a -> join (one Int) (part a)
         | Arr floats as a -> join (array_item floats) (part a)
         | Obj (c, x) when (cls_of c).below_list ->
           let g = own_items c x in
           (match i.desc with A.Slice _ -> one (Lst g) | _ -> join (get (Elem g)) (part (Lst g)))
         | Obj (c, x) when not (cls_of c).outside -> Option.value (own_method c x "__getitem__" [ one (Obj (c, x)); iv ]) ~default:none
         | None_ | Int | Float | Bool -> none   (* (a TypeError) *)
         | Std (m, c) -> given_to m iv; leave iv; (match std_member ~called:true m c "__getitem__" with Top -> put_out m; Top | v -> v)
         | Cls c when (cls_of c).enum -> leave iv; one (Obj (c, 0))   (* (a member by its name) *)
         | Cls c -> one (Cls c)   (* (a generic class with its arguments) *)
         | a -> leave iv; leave_atom a; Top) (S.elements s)))
  | A.Call (f, args, kws) -> call ctx e f args kws
  | A.Starred x -> leave (ev x); Top
  (* (what send() gives it is not followed) *)
  | A.Yield x ->
    let v = (match x with Some x -> ev x | None -> one None_) in
    let f = fn_of ctx.f in
    if f.is_async then goes ~star:false [ v ] else add (Elem (given_by f)) v;
    Top
  | A.YieldFrom x -> let v = ev x in add (Elem (given_by (fn_of ctx.f))) (items v); Top
  | A.Await x -> let v = ev x in to_any v; goes ~star:false [ v ]; Top
  | A.Slice (a, b, c) -> List.iter (fun x -> Option.iter (fun x -> ignore (ev x)) x) [ a; b; c ]; Top

and comprehension (ctx : ctx) (gs : A.comprehension list) =
  List.fold_left (fun ctx (g : A.comprehension) ->
      let it = items (eval ctx g.iter) in
      let ctx = { ctx with comp = List.map (fun n -> (n, Var (ctx.f, Printf.sprintf "%s@%d:%d" n g.target.loc.line g.target.loc.col))) (W.target_names g.target) @ ctx.comp } in
      assign ctx g.target it;
      List.iter (fun x -> ignore (eval ctx x)) g.ifs;
      ctx) ctx gs

and defaults (ctx : ctx) id (a : A.arguments) =
  let ps = params a in
  let n = List.length ps - List.length a.defaults in
  let id = (fn_of id).orig in
  List.iteri (fun i (p : A.arg) -> if i >= n then add (Default (id, p.name)) (eval ctx (List.nth a.defaults (i - n)))) ps;
  List.iter2 (fun (p : A.arg) d -> Option.iter (fun d -> add (Default (id, p.name)) (eval ctx d)) d) a.kwonlyargs a.kw_defaults

(* A call that passes on (`f( **kwargs)`) a function's own `**kwargs`, whose names are known: each may be given or not, so the call is looked at with all
   of them and with none *)
and call (ctx : ctx) (e : A.expr) (f : A.expr) (args : A.expr list) (kws : A.keyword list) =
  (* (f( *t) of a tuple: its items, for each tuple it may be; of a call among the arguments of such a one, for each length alone) *)
  let spread = match List.filter (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) args with
    | [ { desc = A.Starred y; _ } ] ->
      (match as_tuples (latest ctx y) with
       (* (none yet: no call yet) *)
       | Of x when S.for_all (function Tup _ | None_ -> true | _ -> false) x ->
         let tuples = List.filter_map (function Tup (g, n) -> Some (g, n) | _ -> None) (S.elements x) in
         let item i (g, _) = get (Item (g, i)) in
         let u = (fn_of ctx.f).u in
         if ctx.spreading then
           Some (List.map (fun n -> (ctx, site ~here:false u e.loc 13, List.init n (fun i -> joins (List.map (item i) (List.filter (fun (_, m) -> m = n) tuples)))))
                   (List.sort_uniq compare (List.map snd tuples)))
         else
           (* (the function's own `*args`: with each tuple go the parameters of the calls that made it) *)
           let own = match y.desc with
             | A.Name n -> (match resolve ctx n with
                 | Place (Var (f, m)) when m = n && fixed f n && (match (args_of (fn_of f)).vararg with Some a -> a.name = n | None -> false) -> Some f
                 | _ -> None)
             | _ -> None in
           (* (of `f, *args = t`, f is the one of the tuple that args is of) *)
           let with_it g = match Hashtbl.find_opt (s ()).rests g with
             | Some (t, beside) when Hashtbl.mem (s ()).site_insts g = false ->
               under_ ctx (List.filter_map (fun (m, j) -> match get (Item (t, j)) with
                   | Of x when S.for_all (function Fn _ | Cls _ -> true | _ -> false) x -> Some (m, fun a -> S.mem a x)
                   | _ -> None) beside)
             | _ -> ctx in
           Some (List.map (fun (g, n) ->
               ({ (with_it g) with spreading = true; beside = Option.map (fun f -> (f, g)) own }, site ~here:false u e.loc (100 + g), List.init n (fun i -> item i (g, n)))) tuples)
       | _ -> None)
    | _ -> None in
  let call_with ctx e f args kws more = match spread with
    | Some ways -> joins (List.map (fun (ctx, way, items) -> call_with ctx e f args kws more ~way ~items:(Some items)) ways)
    | None -> call_with ctx e f args kws more ~way:(site ~here:false (fn_of ctx.f).u e.loc 13) ~items:None in
  let passed_on (k : A.keyword) =
    k.arg <> None
    || (match eval ctx k.value with
        | Of x ->
          S.for_all (function Dct g when Hashtbl.mem (s ()).spread g -> ignore (get1 (Names g)); empty (get (Rest g)) | _ -> false) x
        | _ -> false) in
  if List.exists (fun (k : A.keyword) -> k.arg = None) kws && List.for_all passed_on kws then
    let given = List.concat_map (fun (k : A.keyword) -> if k.arg <> None then [] else
                                     List.concat_map (function
                                         | Dct g -> List.map (fun n -> (n, get (Named (g, n)))) (Hashtbl.find (s ()).spread g)
                                         | _ -> []) (atoms (eval ctx k.value))) kws in
    let kws = List.filter (fun (k : A.keyword) -> k.arg <> None) kws in
    let without = call_with ctx e f args kws [] in
    if given = [] then without else join without (call_with ctx e f args kws given)
  else call_with ctx e f args kws []

(* What `*x` of a call spreads, or the object of `x.name`. Of a name that holds several things it is what the statement that bound it
   last gave, where no other can have come between (`args = parse(); ... args.name ...; args = TABLE[name]; f( *args)`) *)
and latest (ctx : ctx) (x : A.expr) =
  match x.desc with
  | A.Name n when (match List.assoc_opt n ctx.last with Some (alone, _) -> not alone | None -> false) && not (List.mem_assoc n ctx.comp) ->
    let alone = match resolve ctx n with
      | Place (Var _) -> narrowable ctx n
      | Place (Glob (m, k)) ->
        let f = fn_of ctx.f in
        k = n && f.u.cname = m && (match f.body with Module _ -> true | _ -> false) && not (Hashtbl.mem (Lazy.force builtin_names) n || Hashtbl.mem (rebound f.orig) n)
        && empty (get (Foreign (m, n)))
      | _ -> false in
    let several = lazy (match resolve ctx n with Place k -> (match get k with Of s -> S.cardinal s > 1 | Top -> true) | Builtin _ -> false) in
    if alone && Lazy.force several then (let v = narrowed ctx n (Lazy.force (snd (List.assoc n ctx.last))) in gives ctx x.loc v; v) else eval ctx x
  | _ -> eval ctx x

and call_with (ctx : ctx) (e : A.expr) (f : A.expr) (args : A.expr list) (kws : A.keyword list) (more : (string * v) list) ~way ~(items : v list option) =
  match as_built_in f args kws with
  | Some (n, args) ->
    (* (what the class itself may have under the name) *)
    (match f.desc with A.Attribute (o, _) when List.compare_lengths args (match e.desc with A.Call (_, l, _) -> l | _ -> []) = 0 -> ignore (eval ctx o) | _ -> ());
    if resolve ctx "object" <> Builtin "object" || resolve ctx n <> Builtin n then raise (Unreached.Open (Printf.sprintf "%s:%d: %s, where the program has an `object` or a `%s` of its own" (Filename.basename (fn_of ctx.f).u.path) !at_line n n));
    (* (`super().__setattr__(n, v)`: of the method's own object) *)
    let args = match args with
      | { desc = A.Call ({ desc = A.Name "super"; _ }, [], []); loc } :: r when (fn_of ctx.f).cls <> None -> A.mk (A.Name (self_name (fn_of ctx.f))) loc :: r
      | _ -> args in
    (* (the program's stores by a whole name are known by its text where setattr() is called: Dynamic.note_stores. What a method stores is known by this) *)
    (match args with
     | o :: name :: rest when n = "setattr" || n = "delattr" ->
       (match names_of ctx name with
        | Texts ts -> let ov = eval ctx o in store_named ov (surely ctx o ov) (List.map exactly ts) (match rest with v :: _ -> eval ctx v | [] -> none)
        | Begin _ -> ())
     | _ -> ());
    call_built_in ctx e (A.mk (A.Name n) f.loc) args [] [] ~way ~items
  | None -> by_any_name ctx f; call_built_in ctx e f args kws more ~way ~items

and call_built_in (ctx : ctx) (e : A.expr) (f : A.expr) (args : A.expr list) (kws : A.keyword list) (more : (string * v) list) ~way ~(items : v list option) =
  let ev = eval ctx in
  let inert (x : A.expr) = match x.desc with
    | A.Name n -> (match resolve ctx n with
        | Builtin b -> Hashtbl.mem (Lazy.force builtin_names) b
        | Place (Glob (m, _) as k) -> (match Hashtbl.find_opt (s ()).by_cname m with
            | Some v -> v.std && not (Hashtbl.mem (s ()).replaced k)
                        && List.exists (fun (st : A.stmt) -> match st.s with A.FunctionDef { fname = x; _ } | A.ClassDef { cname = x; _ } -> Glob (m, x) = k | _ -> false) v.ast.body
            | None -> false)
        | Place _ -> false)
    | _ -> false in
  let own_args = args @ List.map (fun (k : A.keyword) -> k.value) kws in
  let u = (fn_of ctx.f).u in
  List.iter (fun (x : A.expr) -> if inert x then Hashtbl.replace (s ()).inert (u.cname, x.loc) ()) own_args;
  (* (what is given to the standard module [m]: not a built-in or a library's function or class that is an argument, `type=int`) *)
  let given_all to_ pos kw =
    if List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) args || List.exists (fun (k : A.keyword) -> k.arg = None) kws || List.length pos <> List.length args || List.length kw <> List.length kws
    then (List.iter to_ pos; List.iter (fun (_, v) -> to_ v) kw; if List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) args || List.exists (fun (k : A.keyword) -> k.arg = None) kws then to_ Top)
    else (List.iter2 (fun x v -> if not (inert x) then to_ v) args pos; List.iter2 (fun (k : A.keyword) (_, v) -> if not (inert k.value) then to_ v) kws kw) in
  (* (a built-in leads to nothing of the program's) *)
  let goes_on pos kw =
    let but (x : A.expr) v = if v = Top && inert x then none else v in
    let pos = if List.length pos = List.length args then List.map2 but args pos else pos
    and kw = if List.length kw = List.length kws then List.map2 (fun (k : A.keyword) (_, v) -> but k.value v) kws kw else List.map snd kw in
    goes ~star:(List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> items = None | _ -> false) args || List.exists (fun (k : A.keyword) -> k.arg = None) kws) (pos @ kw) in
  (* (what it gives back may be an object of its own; not where nothing takes it) *)
  let from m v = if v = Top && not (Hashtbl.mem (s ()).inert (u.cname, e.loc)) then put_out m; v in
  let starred = List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) args in
  let star = (starred && items = None) || List.exists (fun (k : A.keyword) -> k.arg = None) kws in
  let pos () = List.concat_map (fun (x : A.expr) -> match x.desc, items with
      | A.Starred _, Some items -> items
      | A.Starred y, None -> leave (ev y); []
      | _ -> [ ev x ]) args in
  let kw () = List.filter_map (fun (k : A.keyword) -> match k.arg with Some n -> Some (n, ev k.value) | None -> leave (ev k.value); None) kws @ more in
  let cur = fn_of ctx.f in
  let local n = match resolve ctx n with Place (Glob _) | Builtin _ -> false | _ -> true in
  match if star || starred then None else match f.desc with
      | A.Subscript ({ desc = A.Name n; _ }, _) | A.Name n | A.Attribute ({ desc = A.Name n; _ }, _) when local n -> None
      | _ -> collection_name u f with
  | Some cls -> made_collection ctx e cls args (pos ()) (kw ())
  | None ->
  match if star || starred then None else match unpacked ctx e f args with Some v -> Some v | None -> library ctx f args kws with
  | Some v ->
    let pos = pos () and kw = kw () in
    (match f.desc with
     | A.Name n -> (match resolve ctx n with
         | Place (Glob (m, _)) -> (match Hashtbl.find_opt (s ()).by_cname m with Some v when v.std -> given_all (given_to v.py) pos kw | _ -> ())
         | _ -> ())
     | _ -> ());
    (match v with
     | Of x when S.mem (Std ("argparse", "Namespace")) x -> if args <> [] then unparsed ~known:true (); List.iter (fun (n, v) -> add (Parsed n) (as_parsed v)) kw
     | _ -> ());
    goes_on pos kw; v
  | None ->
  match f.desc with
  (* super().name(...): the next class's after the method's own, for each class of self *)
  | A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, [], []); _ }, n) when cur.cls <> None && (match resolve ctx "super" with Builtin _ -> true | _ -> false) ->
    let own = Option.get cur.cls in
    let pos = pos ()
    and kw =
      if n = "__init__" && (cls_of own).action then
        (* (`**kwargs` of the method's own, which holds what add_argument() is given) *)
        List.filter_map (fun (k : A.keyword) -> match k.arg with
            | Some n -> Some (n, ev k.value)
            | None ->
              (match ev k.value with
               | Of x when S.for_all (function Dct g -> Hashtbl.mem (s ()).spread g && empty (get (Rest g)) | _ -> false) x -> ()
               | v -> leave v); None) kws
      else kw () in
    (match get (Var (ctx.f, self_name cur)) with
     | Top -> goes_on pos kw; Top
     | Of s -> joins (List.map (fun a ->
         let c = match a with Obj (c, x) -> Some (c, x) | Cls c -> Some (c, 0) | _ -> None in
         match c with
         | None -> none
         | Some (c, x) ->
           let rec after = function x :: r -> if x = own then r else after r | [] -> [] in
           (match List.find_map (fun b -> match Hashtbl.find_all (cls_of b).methods n with [] -> None | ms -> Some ms) (after (cls_of c).mro) with
            | Some ms -> joins (List.map (fun m -> if (fn_of m).kind = Static then call_fn ~way m pos kw ~star else call_fn ~way (inst m x) (one a :: pos) kw ~star) ms)
            | None when (cls_of c).below_list && List.mem n list_names -> method_call ctx e (Lst (own_items c x)) (if star || starred then "" else n) pos kw
            (* (argparse.Action's own: it keeps what add_argument() was given, which has gone there already) *)
            | None when (cls_of c).action && n = "__init__" -> List.iter (given_to "argparse") (pos @ List.map snd kw); List.iter leave (pos @ List.map snd kw); one None_
            | None ->
              goes_on pos kw;
              if n = "__init__" then one None_ else if (cls_of c).outside || special n then Top else none)) (S.elements s)))
  (* array(typecode, items) *)
  | A.Name n when array_name u n && (match resolve ctx n with Builtin _ -> true | Place _ -> false) -> made_array ~star:(star || starred) args (pos ()) (kw ())
  | A.Attribute ({ desc = A.Name m; _ }, ("array" | "ArrayType")) when array_name ~modul:true u m && (match resolve ctx m with Builtin _ -> true | Place _ -> false) ->
    made_array ~star:(star || starred) args (pos ()) (kw ())
  | A.Name n when (match resolve ctx n with Builtin _ -> true | _ -> false) ->
    (match n, args with
       | ("getattr" | "setattr" | "hasattr" | "delattr"), _ :: { desc = A.Constant (A.Str x); _ } :: _ -> Hashtbl.replace (s ()).by_name x ()
       | _ -> ());
    (match n, args with
     (* (`getattr( *a)`: of what may be anything, by any name) *)
     | ("getattr" | "hasattr" | "setattr" | "delattr"), _ when star || starred || kws <> [] ->
       let vs = pos () @ List.map snd (kw ()) in
       let o = match vs with o :: _ :: _ when not star -> o | _ -> Top in
       (match n with
        | "getattr" -> ignore (read_named o "" [ "" ])
        | "hasattr" -> has_named o [ "" ]
        | "setattr" -> store_named o "" [ "" ] Top
        | _ -> store_named o "" [ "" ] none; List.iter deletes (Hashtbl.fold (fun n _ l -> n :: l) (s ()).named []));
       goes ~star vs;
       if n = "getattr" then Top else if n = "hasattr" then one Bool else one None_
     | "locals", [] when kws = [] -> locals_of ctx e
     | "getattr", o :: ({ desc = A.Constant (A.Str "__dict__"); _ } :: _ as rest) -> let ov = ev o in List.iter (fun x -> leave (ev x)) rest; dict_of ctx e o ov; Top
     | "getattr", [ o; { desc = A.Constant (A.Str x); _ } ] -> attribute (ev o) x
     | "getattr", [ o; { desc = A.Constant (A.Str x); _ }; d ] -> join (attribute (ev o) x) (ev d)
     (* (a property runs) *)
     | "hasattr", [ o; { desc = A.Constant (A.Str x); _ } ] -> ignore (attribute (ev o) x); one Bool
     | "setattr", [ o; { desc = A.Constant (A.Str x); _ }; v ] -> store (ev o) x (ev v); one None_
     (* (of a name that is computed) *)
     | ("getattr" | "hasattr"), o :: n :: rest when not (star || starred) && kws = [] && List.compare_length_with rest 2 < 0 ->
       let ov = ev o in
       ignore (ev n);
       let v = match (match dests_of ctx n with Some ts -> Texts ts | None -> names_of ctx n) with
         | Texts ts -> List.iter (fun t -> Hashtbl.replace (s ()).by_name t ()) ts; joins (List.map (attribute ov) ts)
         | Begin prefixes when f.desc = A.Name "hasattr" -> has_named ov prefixes; one Bool
         | Begin prefixes -> let only = surely ctx o ov in computes ctx e f ov only prefixes; read_named ov only prefixes in
       let v = List.fold_left (fun v d -> join v (ev d)) v rest in
       if f.desc = A.Name "hasattr" then one Bool else v
     | "setattr", [ o; n; v ] when not (star || starred) && kws = [] ->
       let ov = ev o in
       ignore (ev n);
       (match names_of ctx n with
        | _ when dests_of ctx n <> None ->
          let v = ev v in
          let apart = match ov with Top -> ov | Of x -> Of (S.remove (Std ("argparse", "Namespace")) x) in
          List.iter (fun t -> Hashtbl.replace (s ()).by_name t (); store ov t v; if not (empty apart) then store_named apart (surely ctx o apart) [ exactly t ] v) (Option.get (dests_of ctx n))
        | Texts ts -> List.iter (fun t -> Hashtbl.replace (s ()).by_name t (); store ov t (ev v)) ts
        | Begin prefixes -> let only = surely ctx o ov in computes ctx e f ov only prefixes; store_named ov only prefixes (ev v));
       one None_
     | "delattr", [ o; n ] when not (star || starred) && kws = [] ->
       let ov = ev o in
       ignore (ev n);
       (match names_of ctx n with
        | Texts ts -> List.iter (fun t -> Hashtbl.replace (s ()).by_name t (); deletes t) ts
        | Begin prefixes -> computes ctx e f ov (surely ctx o ov) prefixes; store_named ov (surely ctx o ov) prefixes none;
          ignore (get1 (Wild "*"));
          let of_it k = match k, ov with
            | (Field (c, _, _) | Cattr (c, _)), Of x -> S.exists (function Obj (d, _) -> c = d || List.mem c (cls_of d).mro | Cls d -> c = d | _ -> false) x
            | _ -> true in
          List.iter deletes (Hashtbl.fold (fun n k l -> if begins_so n prefixes && of_it k then n :: l else l) (s ()).named []));
       one None_
     | "globals", [] when kws = [] -> all_globals u; Top
     | "dir", ([] | [ _ ]) when not (star || starred) && kws = [] -> List.iter (fun x -> ignore (ev x)) args; fresh_list ctx e (one Str)
     | "vars", [ o ] when not (star || starred) && kws = [] -> ignore n; let ov = ev o in dict_of ctx e o ov; Top
     | _ -> if star || starred then builtin ctx e "" (pos ()) (kw ()) else builtin ctx e n (pos ()) (kw ()))
  (* object.__setattr__(o, "x", v), as a frozen dataclass's method writes it *)
  | A.Attribute _ when stores_by_object f && kws = [] && not starred && List.length args = 3 ->
    (match args with
     | _ when resolve ctx "object" <> Builtin "object" -> raise (Unreached.Open (Printf.sprintf "%s:%d: __setattr__" (Filename.basename u.path) !at_line))
     | [ o; n; v ] ->
       let ov = ev o in
       ignore (ev n);
       (match names_of ctx n with
        (* (a standard module does it: its store may be of any name) *)
        | Texts ts -> let v = ev v in List.iter (fun t -> Hashtbl.replace (s ()).by_name t (); store ov t v) ts; store_named ov (surely ctx o ov) ts v
        | Begin prefixes -> let only = surely ctx o ov in computes ctx e { f with desc = A.Name "object.__setattr__" } ov only prefixes; store_named ov only prefixes (ev v));
       one None_
     | _ -> Top)
  | A.Attribute (o, n) ->
    let ov = latest ctx o in
    receives u o.loc ov;
    let pos = pos () and kw = kw () in
    (* (what a format's text says is indexed is not known but of a text that is written there and says nothing of it) *)
    if List.mem n [ "format"; "vformat"; "format_map" ]
       && (match ov with Top -> true | Of s -> S.mem Str s)
       && (match o.desc with A.Constant (A.Str t) -> String.contains t '[' | _ -> true) then all_indexed ();
    if List.mem n [ "add_argument"; "set_defaults"; "add_subparsers"; "register" ] && Hashtbl.mem (s ()).uses "argparse"
       && (match ov with Top -> true | Of s -> S.exists (function Std ("argparse", c) -> c <> "Namespace" | _ -> false) s) then parser_called ~at:e ctx n args kws;
    (match ov with
     | Top ->
       if parses n && Hashtbl.mem (s ()).uses "argparse" then fills (if star || starred then Top else joins (pos @ List.map snd kw));
       List.iter (to_named n) (pos @ List.map snd kw); goes_on pos kw; wild_read n; Top
     | Of s -> joins (List.map (fun a -> match a with
         | Obj (c, _) when n = "_replace" && named_fields c <> None -> named_made ~replaced:true c pos kw ~star:(star || starred)
         | Cls c when n = "_make" && named_fields c <> None && List.length pos = 1 && kw = [] && not (star || starred) -> named_from c (List.hd pos)
         | Obj (c, _) when (n = "count" || n = "index") && named_fields c <> None -> List.iter leave pos; items_leave (own_items c 0); one Int
         | Obj (c, x) when (cls_of c).below_list && List.mem n list_names && not (cls_of c).opaque ->
           (* (a value of its own may be there from a store on: before it the list's method is called) *)
           let r = joins [ get (Field (c, x, n)); get (Wild n); named_later c n; class_values ~through:(Some (c, x)) c n ] in
           let own = method_call ctx e (as_list a) (if star || starred then "" else n) pos kw in
           if empty r then own else join own (call_value ~at:(site ~here:false u e.loc 7) ~way r pos kw ~star)
         | Obj _ | Cls _ -> call_value ~at:(site ~here:false u e.loc 7) ~way (attribute (one a) n) pos kw ~star
         | Std ("argparse", c) when parses n && c <> "Namespace" && not (star || starred) && empty (get (Wild n)) -> parse_called ctx e n pos kw
         | Std (m, c) ->
           (* (the class of an action goes where it is followed: acts) *)
           let kw = if m = "argparse" && n = "add_argument" && own_actions ctx kws <> None then List.map (fun (k, v) -> (k, if k = "action" then none else v)) kw else kw in
           if m = "argparse" && parses n then (if star || starred then fills Top else Option.iter fills (match pos with _ :: x :: _ -> Some x | _ -> List.assoc_opt "namespace" kw));
           if not (List.mem (m, c) only_holds) then given_all (given_to m) pos kw;
           goes_on pos kw;
           (match get (Wild n) with
            | Of w when S.is_empty w ->
              (match std_known ctx e m c n with
               | Some v -> v
               | None -> match std_member ~called:true m c n with Top when List.mem (m, c) only_holds -> Top | v -> from m v)
            | _ -> from m Top)
         | Lst _ | Dct _ | St _ | Tup _ | Tups _ | Str | Iter _ | Bytes | Barr | Arr _ | Int | Float -> method_call ctx e a (if star || starred then "" else n) pos kw
         | None_ when not (special n) -> none
         | _ -> List.iter leave pos; List.iter (fun (_, x) -> leave x) kw; Top) (S.elements s)))
  (* (a standard module's function whose name is all that is known: open(name). It is no class or object of the program) *)
  | A.Name n when (match resolve ctx n with
      | Place (Glob (m, _) as k) -> (match Hashtbl.find_opt (s ()).by_cname m with Some u -> u.std | None -> false) && not (Hashtbl.mem (s ()).replaced k) && get k = Top
      | _ -> false) ->
    let pos = pos () and kw = kw () in
    (match resolve ctx n with
     | Place (Glob (m, _)) -> let m = (Hashtbl.find (s ()).by_cname m).py in given_all (given_to m) pos kw; goes_on pos kw; from m Top
     | _ -> Top)
  (* (a standard module's function, whose hints say what it gives) *)
  | A.Name n when (match resolve ctx n with
      | Place (Glob (m, _) as k) -> (match Hashtbl.find_opt (s ()).by_cname m with Some v -> v.std && not (Hashtbl.mem (s ()).replaced k) && v.py <> "copy" | None -> false)
                                    && (match get k with Of x -> S.cardinal x = 1 && S.for_all (function Fn f -> (fn_of f).ext | _ -> false) x | Top -> false)
      | _ -> false) ->
    let id = match ev f with Of x -> (match S.choose x with Fn f -> f | _ -> assert false) | Top -> assert false in
    let pos = pos () and kw = kw () in
    let m = (fn_of id).u.py in
    let v = call_fn ~noted:true id pos kw ~star in
    given_all (given_to m) pos kw;
    from m v
  | _ ->
    let fv = ev f in
    let at = site ~here:false u e.loc 7 in
    match fv with
    | Of x when S.exists (function Meth _ -> true | _ -> false) x ->
      let ms, rest = S.partition (function Meth _ -> true | _ -> false) x in
      let pos = pos () and kw = kw () in
      let v = joins (List.map (function Meth (a, n) -> method_call ctx e a (if star || starred then "" else n) pos kw | _ -> none) (S.elements ms)) in
      if S.is_empty rest then v else join v (call_value ~at ~way (Of rest) pos kw ~star)
    | _ -> call_value ~at ~way fv (pos ()) (kw ()) ~star

(* What the methods of a standard module give that is written without hints, as its code says: they are objects of its classes, whose calls and
   attributes are its own (given_to) *)
and std_known (ctx : ctx) (e : A.expr) m c n : v option =
  let u = (fn_of ctx.f).u in
  let own x = match std_object m x with Top -> None | v -> Some v in
  if m <> "argparse" || c = "Namespace" then None
  else match n with
    | "parse_args" | "parse_intermixed_args" -> own "Namespace"
    | "parse_known_args" | "parse_known_intermixed_args" ->
      Option.map (fun ns ->
          let t = site u e.loc 0 and l = site u e.loc 1 in
          add (Elem l) (one Str); add (Item (t, 0)) ns; add (Item (t, 1)) (one (Lst l));
          one (Tup (t, 2))) (own "Namespace")
    | "add_argument" ->
      let kws = match e.desc with A.Call (_, _, kws) -> kws | _ -> [] in
      (match own_actions ctx kws with
       | Some cs -> Some (of_list (List.map (fun c -> Obj (c, 0)) cs))
       (* (one of argparse's own) *)
       | None ->
         let class_of = [ ("store", "_StoreAction"); ("store_const", "_StoreConstAction"); ("store_true", "_StoreTrueAction"); ("store_false", "_StoreFalseAction"); ("append", "_AppendAction");
                          ("append_const", "_AppendConstAction"); ("count", "_CountAction"); ("help", "_HelpAction"); ("version", "_VersionAction"); ("extend", "_ExtendAction") ] in
         let action = if List.exists (fun (k : A.keyword) -> k.arg = None) kws then None else
             match List.find_opt (fun (k : A.keyword) -> k.arg = Some "action") kws with
             | None -> Some "store"
             | Some { value = { desc = A.Constant (A.Str t); _ }; _ } -> Some t
             | Some _ -> None in
         match Option.bind action (fun a -> List.assoc_opt a class_of) with
         | Some c when std_class "argparse" c <> None -> Some (one (Std ("argparse", c)))
         | _ -> own "Action")
    | "add_argument_group" -> own "_ArgumentGroup"
    | "add_mutually_exclusive_group" -> own "_MutuallyExclusiveGroup"
    | "add_subparsers" -> own "_SubParsersAction"
    | "add_parser" -> own "ArgumentParser"
    | "set_defaults" | "print_help" | "print_usage" | "register" | "exit" | "error" -> Some (one None_)
    | "format_help" | "format_usage" -> Some (one Str)
    | _ -> None

(* What the format given to struct may be, as Check_text.struct_texts has it: each text, and whether it is that very one or has a 2 for each count that
   is computed *)
and format_texts ?(depth = 0) (ctx : ctx) (e : A.expr) : (string * bool) list option =
  let texts = format_texts ~depth:(depth + 1) ctx in
  let both a b = match a, b with
    | Some xs, Some ys when List.length xs * List.length ys <= 16 -> Some (List.concat_map (fun (x, p) -> List.map (fun (y, q) -> (x ^ y, p && q)) ys) xs)
    | _ -> None in
  let count (x : A.expr) = match eval ctx x with
    | Of v when S.equal v (S.singleton Int) -> Some [ ("2", false) ]
    | _ -> texts x in
  if depth > 6 then None else
    match e.desc with
    | A.Constant (A.Str t | A.Bytes t) -> Some [ (t, true) ]
    | A.BinOp (a, A.Add, b) -> both (texts a) (texts b)
    | A.BinOp ({ desc = A.Constant (A.Str t); _ }, A.Mod, given) ->
      let rec go i (given : A.expr list) = match String.index_from_opt t i '%', given with
        | None, [] -> Some [ (String.sub t i (String.length t - i), true) ]
        | Some k, x :: rest when k + 1 < String.length t && (t.[k + 1] = 'd' || t.[k + 1] = 's') -> both (Some [ (String.sub t i (k - i), true) ]) (both (count x) (go (k + 2) rest))
        | _ -> None in
      go 0 (match given.desc with A.Tuple xs -> xs | _ -> [ given ])
    | A.JoinedStr parts ->
      List.fold_left (fun before (p : A.expr) -> match p.desc with
          | A.Constant (A.Str t) -> both before (Some [ (t, true) ])
          | A.FormattedValue (x, conversion, None) when conversion = -1 -> both before (count x)
          | _ -> None) (Some [ ("", true) ]) parts
    | A.IfExp (_, a, b) -> (match texts a, texts b with Some a, Some b -> Some (a @ b) | _ -> None)
    | A.Name n -> Option.bind (only_value ctx n) texts
    | _ -> None

(* struct.unpack("<hh", d), unpack_from(), iter_unpack(), and those of a struct.Struct whose format is known: a tuple of what the format says *)
and unpacked (ctx : ctx) (e : A.expr) (f : A.expr) (args : A.expr list) : v option =
  let names = [ "unpack"; "unpack_from"; "iter_unpack" ] in
  let rec format_of depth (o : A.expr) = match o.desc with
    | A.Call (g, [ x ], []) when struct_name ctx g = Some "Struct" -> format_texts ctx x
    | A.Name n when depth < 4 -> Option.bind (only_value ctx n) (format_of (depth + 1))
    | A.Attribute (_, x) -> Option.map (fun t -> [ (t, true) ]) (Hashtbl.find_opt Const_params.struct_fields x)
    | _ -> None in
  let called = match struct_name ctx f, args, f.desc with
    | Some n, x :: _, _ when List.mem n names -> Option.map (fun t -> (n, t)) (format_texts ctx x)
    | _, _, A.Attribute (o, n) when List.mem n names -> Option.map (fun t -> (n, t)) (format_of 0 o)
    | _ -> None in
  Option.bind called (fun (n, texts) ->
      let atoms_ (t, _) = match Struct_expand.layout t with
        | l -> List.map (fun (i : Struct_expand.item) -> match Struct_expand.item_ty i.code with
            | Hir.TBool -> Bool | Hir.TFloat -> Float | Hir.TBytes -> Bytes | _ -> Int) l.items
        | exception Struct_expand.Bad _ -> [] in
      let all = List.sort_uniq compare (List.map atoms_ texts) in
      if all = [] || List.mem [] all || List.length all > 8 then None
      else if not (List.for_all snd texts) then
        match List.sort_uniq compare (List.concat all), n with
        | [ a ], ("unpack" | "unpack_from") -> let g = site (fn_of ctx.f).u e.loc 40 in add (Elem g) (one a); Some (one (Tups g))
        | _ -> None
      else begin
        let u = (fn_of ctx.f).u in
        let v = of_list (List.mapi (fun k items ->
            let g = site u e.loc (40 + k) in
            List.iteri (fun i a -> add (Item (g, i)) (one a)) items;
            Tup (g, List.length items)) all) in
        Some (if n = "iter_unpack" then (let g = site u e.loc 0 in add (Elem g) v; one (Iter g)) else v)
      end)

and assign (ctx : ctx) (t : A.expr) v =
  match t.desc with
  | A.Name n -> (match resolve ctx n with Place k -> add k v | Builtin _ -> goes ~star:false [ v ])
  | A.Attribute (o, n) -> store (eval ctx o) n v
  (* globals()["x"] = v *)
  | A.Subscript ({ desc = A.Call ({ desc = A.Name "globals"; _ }, [], []); _ }, i) when resolve ctx "globals" = Builtin "globals" ->
    (match i.desc with
     | A.Constant (A.Str n) -> (match global (fn_of ctx.f).u n 0 with Place k -> add k v | Builtin _ -> leave v)
     | _ -> raise (Unreached.Open (Printf.sprintf "%s:%d: a store into globals()" (Filename.basename (fn_of ctx.f).u.path) !at_line)))
  | A.Subscript (o, i) ->
    let iv = (match i.desc with A.Slice _ -> ignore (eval ctx i); none | _ -> eval ctx i) in
    let sliced = (match i.desc with A.Slice _ -> true | _ -> false) in
    (match eval ctx o with
     | Top -> any_indexed (); to_any v; to_any iv; goes ~star:false [ v; iv ]
     | Of os -> S.iter (function
         | Obj (c, x) when (cls_of c).below_list ->
           let g = own_items c x in
           add (Elem g) (if sliced then items v else v); if iv = Top && get slices = Top then add (Elem g) (items v)
         | Obj (c, x) as a when not (sliced || (cls_of c).outside) -> ignore (own_method c x "__setitem__" [ one a; iv; v ])
         | Obj _ as a -> leave_atom a; leave v; leave iv
         | Lst g ->
           (match i.desc with
            | A.Constant (A.Int k) when Hashtbl.mem (s ()).positioned (whole_site g) && (match int_of_string_opt k with Some k -> k < 64 | None -> false) -> put_at g (int_of_string k) v
            | _ -> if sliced || iv = Top && get slices = Top then moved_items (one (Lst g)); add (Elem g) (if sliced then items v else v));
           if iv = Top && get slices = Top then add (Elem g) (items v)
         | Dct g -> add (Dkey g) iv; add (Elem g) v
         | None_ | Int | Float | Bool | Str | Bytes | Tup _ | Tups _ -> ()   (* (a TypeError) *)
         | Std (m, _) -> given_to m v; given_to m iv; leave v; leave iv
         | _ -> leave v; leave iv) os)
  | A.Tuple ts | A.List ts ->
    let n = List.length ts in
    let star = List.find_index (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) ts in
    (* (the place among a tuple's [k] items that the target [i] takes; the starred one takes those from its own on) *)
    let at k i = match star with Some j when i > j -> k - n + i | _ -> i in
    let fits k = if star = None then k = n else k >= n - 1 in
    let v = as_tuples v in
    let part i = match v with
      | Top -> Top
      | Of s -> joins (List.map (function
          | Tup (g, k) when fits k -> get (Item (g, at k i))
          | Tup _ when star <> None -> none   (* (a ValueError) *)
          | Lst g when star = None -> at_place g i
          | a -> items (one a)) (S.elements s)) in
    List.iteri (fun i (x : A.expr) ->
        match x.desc with
        | A.Starred y ->
          let u = (fn_of ctx.f).u in
          let rests = (s ()).rests in
          let rest = match v with
            | Top -> Top
            | Of s when only_spread ctx y && S.for_all (function Tup _ -> true | _ -> false) s ->
              let beside = List.concat (List.mapi (fun j (x : A.expr) -> match x.desc with A.Name m when j <> i && bound_once ctx m -> [ (m, j) ] | _ -> []) ts) in
              joins (List.map (function
                  | Tup (g, k) when fits k ->
                    let r = site u y.loc (1000 + g) in
                    let m = k - n + 1 in
                    List.iter (fun r -> Hashtbl.replace rests r (g, List.map (fun (m, j) -> (m, at k j)) beside)) [ r; whole_site r ];
                    List.iter (fun j -> add (Item (r, j)) (get (Item (g, i + j)))) (List.init m Fun.id);
                    one (Tup (r, m))
                  | _ -> none) (S.elements s))
            | Of s ->
              let r = site u y.loc 14 in
              S.iter (function
                  | Tup (g, k) when fits k -> List.iter (fun j -> add (Elem r) (get (Item (g, i + j)))) (List.init (k - n + 1) Fun.id)
                  | Tup _ -> ()
                  | a -> add (Elem r) (items (one a))) s;
              one (Lst r) in
          assign ctx y rest
        | _ -> note_target ctx x; assign ctx x (part i)) ts
  | A.Starred y -> leave v; assign ctx y Top
  | _ -> goes ~star:false [ v ]

(* What a method always answers: `return True` or `return False` is all its body *)
let answer m =
  let f = fn_of m in
  match f.body with
  | Def d when f.kind = Plain && not (f.gen || f.is_async || f.ext) ->
    (match List.filter (fun (x : A.stmt) -> match x.s with A.Expr { desc = A.Constant (A.Str _); _ } -> false | _ -> true) d.body with
     | [ { s = A.Return (Some { desc = A.Constant (A.Bool b); _ }); _ } ] -> Some b
     | _ -> None)
  | _ -> None

(* `x.is_point()`, a method that each class answers with a constant, and `x is None`: what the condition is for the objects x holds, true or false or either,
   and nothing before x holds one. None: another condition, or not known. (What is found grows with the set of x.) *)
let rec settled (ctx : ctx) (c : A.expr) : bool list option =
  match c.desc with
  (* (`if data is not None` of a parameter that no call gives anything: what the side would call is not called) *)
  | A.Compare (({ desc = A.Name n; _ } as x), [ (A.Is | A.IsNot) as op ], [ { desc = A.Constant A.None_; _ } ]) when narrowable ctx n ->
    (match eval ctx x with
     | Top -> None
     | Of s -> Some (List.sort_uniq compare (List.map (fun a -> (a = None_) = (op = A.Is)) (S.elements s))))
  | A.UnaryOp (A.Not, x) -> Option.map (List.map not) (settled ctx x)
  | A.Call ({ desc = A.Attribute (o, n); _ }, [], []) when not (special n) && List.exists (fun m -> answer m <> None) (Hashtbl.find_all (s ()).methods_named n) ->
    (match eval ctx o with
     | Top -> None
     | Of os ->
       let answers = List.map (function
           | None_ -> Some []   (* (an AttributeError) *)
           | Obj _ as a ->
             (match attribute (one a) n with
              | Of ms when S.for_all (function Bound (_, _, m) -> answer m <> None | _ -> false) ms ->
                Some (List.filter_map (function Bound (_, _, m) -> answer m | _ -> None) (S.elements ms))
              | _ -> None)
           | _ -> None) (S.elements os) in
       if List.mem None answers then None else Some (List.sort_uniq compare (List.concat (List.filter_map Fun.id answers))))
  | _ -> None

(* Whether a side of an `if` is looked at; the first of its statements says so for never_runs *)
let side (ctx : ctx) (live : bool) (body : A.stmt list) =
  (match body with
   | [] -> ()
   | st :: _ ->
     let t = (s ()).sides and k = ((fn_of ctx.f).u.cname, st.sloc) in
     if live || not (Hashtbl.mem t k) then Hashtbl.replace t k live);
  live
