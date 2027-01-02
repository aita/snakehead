(* SPDX-License-Identifier: MIT *)
(* A field of a number read again right after it was read or stored, in a program with threads: the value of then
   is used, not a second read (SPEC.md 5.3 T7). Each read and store of a field is an atomic access, and
   the C++ compiler neither joins two of them nor remembers what the last one stored, which is what it does
   with a plain field: `b.life -= 1`, then `if b.life <= 0`, read the field three times.

   What another thread stored in between is then seen a little later, which an order of the two threads'
   operations gives too, as long as nothing in between orders them. So a value is forgotten at
   - a safe point, where the thread may stop, and a loop's back edge: a flag that a loop polls is read at each turn;
   - a call of anything but the few functions below, which take no lock, wait for nothing and run none of
     the program's code;
   - the read of a reference, a module variable or a closure's cell: what a thread stored before it published
     an object is seen by who reads the object;
   - a store into the same field of any object, which may be the same one, and an assignment of the object's
     name.
   A reference is kept only from its own store: the thread knows that object, and the field keeps it alive to the next
   safe point.
   After the shadow stack's pass, whose safe points are what ends a value's use. *)
module C = Cppgen.Cpp

type kind = Number | Reference | Other

(* The fields that the function being lowered names (Lexpr_values.field_cpp), each as it is written: Other where the
   same text is a field of another kind as well. Lifetime: one function (the pass clears it). *)
let fields : (C.expr, kind) Hashtbl.t = Hashtbl.create 32
let note (place : C.expr) kind =
  match place with
  | C.Id _ | C.Arrow (_, _) ->
    let kind = match Hashtbl.find_opt fields place with Some k when k <> kind -> Other | _ -> kind in
    Hashtbl.replace fields place kind
  | _ -> ()
let is_number p = Hashtbl.find_opt fields p = Some Number
let is_kept_kind p = match Hashtbl.find_opt fields p with Some (Number | Reference) -> true | _ -> false

(* Under racy a field is read as it is (Syntax.Threads.atomic_fields), and the C++ compiler does all this by itself,
   but for one: a store of an int has a way of its own while a cycle marks, after which it reads the field again,
   and forgets that the value was a small one. So there what was stored is kept, and nothing that was only read. *)
let plain_reads () = not (Syntax.Threads.atomic_fields ())

let load_fn = "snakehead::load" and store_fn = "snakehead::store"
let quiet_fn f =
  let starts p = String.starts_with ~prefix:p f in
  f = "snakehead::small" || starts "snakehead::own::" || starts "snakehead::stored<snakehead::Int>"
  || starts "snakehead::shadow::root<"

let literal s = s <> "" && (match s.[0] with '0' .. '9' -> true | _ -> s = "true" || s = "false")

(* Whether e is a number on its face: what an operator of it does is arithmetic, no container's *)
let rec number (e : C.expr) = match e with
  | (C.Id _ | C.Arrow _) when plain_reads () && is_number e -> true
  | C.Id s -> literal s
  | C.Call (C.Id f, [ p ]) when f = load_fn -> is_number p
  | C.Call (C.Id f, _) -> f = "snakehead::small" || String.starts_with ~prefix:"snakehead::own::" f
  | C.Lined (k, e) -> k <> C.mark_bulk && number e
  | C.Un (_, e) -> number e
  | C.Bin (("&&" | "||"), _, _) -> true
  | C.Bin (_, a, b) -> number a || number b
  | C.Cond (_, a, b) -> number a || number b
  | _ -> false

(* Whether nothing in e ends a value's use, with the values known now *)
let rec quiet kept (e : C.expr) =
  let quiet = quiet kept in
  match e with
  | C.Id _ | C.Line _ -> true
  | C.Arrow (C.Id _, _) when plain_reads () && is_number e -> true
  | C.Call (C.Id f, [ p ]) when f = load_fn ->
    List.mem_assoc p kept || is_number p && (match p with C.Id _ | C.Arrow (C.Id _, _) -> true | C.Arrow (C.Call (C.Id g, [ q ]), _) -> g = load_fn && List.mem_assoc q kept | _ -> false)
  | C.Call (C.Id f, xs) -> quiet_fn f && List.for_all quiet xs
  | C.Lined (k, e) -> k <> C.mark_bulk && quiet e
  | C.Un (_, e) -> quiet e
  | C.Bin (("&&" | "||"), a, b) -> quiet a && quiet b
  | C.Bin (_, a, b) -> (number a || number b) && quiet a && quiet b
  | C.Cond (c, a, b) -> quiet c && quiet a && quiet b
  | _ -> false

(* the field a place names, and whether a name or a field is any part of it *)
let field_of (p : C.expr) = match p with C.Arrow (_, f) | C.Id f -> f | _ -> ""
let rec mentions n (p : C.expr) = match p with
  | C.Id s -> s = n
  | C.Arrow (b, f) -> f = n || mentions n b
  | C.Call (_, xs) -> List.exists (mentions n) xs
  | _ -> true

let statements (body : C.stmt list) : C.stmt list =
  let rec has_case (x : C.stmt) = match x.st with C.Case _ -> true | _ -> List.exists has_case (Shadow.sub_stmts x) in
  if Hashtbl.length fields = 0 || List.exists has_case body then (Hashtbl.reset fields; body)
  else begin
    (* Two walks alike: the first counts the uses of each value, the second writes the ones used. *)
    let uses : (int, int) Hashtbl.t = Hashtbl.create 16 in
    let names : (int, string) Hashtbl.t = Hashtbl.create 16 in   (* of the values the second walk wrote *)
    let joined = ref false in
    let walk writing =
      let site = ref 0 in
      let used n = Option.value (Hashtbl.find_opt uses n) ~default:0 in
      let name n = match Hashtbl.find_opt names n with
        | Some s -> s
        | None -> let s = Printf.sprintf "snk_kept_%d" (Hashtbl.length names + 1) in Hashtbl.replace names n s; s in
      (* the expression with the values known in place of the reads *)
      let rec put kept (e : C.expr) = match e with
        | (C.Id _ | C.Arrow _) when plain_reads () ->
          (match List.assoc_opt e kept with
           | Some n when not writing -> Hashtbl.replace uses n (used n + 1); e
           | Some n when Hashtbl.mem names n -> C.Id (name n)
           | _ -> e)
        | C.Call (C.Id f, [ p ]) when f = load_fn ->
          (match List.assoc_opt p kept with
           | Some n when not writing -> Hashtbl.replace uses n (used n + 1); e
           | Some n when Hashtbl.mem names n -> C.Id (name n)
           | Some _ | None -> (match p with C.Arrow (b, m) -> C.Call (C.Id f, [ C.Arrow (put kept b, m) ]) | _ -> e))
        | C.Call (g, xs) -> C.Call (g, List.map (put kept) xs)
        | C.Lined (k, e) -> C.Lined (k, put kept e)
        | C.Un (o, e) -> C.Un (o, put kept e)
        | C.Bin (o, a, b) -> C.Bin (o, put kept a, put kept b)
        | C.Cond (c, a, b) -> C.Cond (put kept c, put kept a, put kept b)
        | e -> e in
      let forget v kept = List.filter (fun (p, _) -> not (mentions v p)) kept in
      let decl (x : C.stmt) ty n e = { x with C.st = C.Decl (ty, name n, C.Eq e) } in
      let kept_ty p = "snakehead::kept_t<decltype(" ^ Cppgen.Emit.expr p ^ ")>" in
      (* the reads of e that are made whatever its tests say, the first of each *)
      let rec always (e : C.expr) = match e with
        | C.Call (C.Id f, [ (C.Id _ | C.Arrow (C.Id _, _)) as p ]) when f = load_fn && is_number p -> [ p ]
        | C.Call (_, xs) -> List.concat_map always xs
        | C.Lined (_, e) | C.Un (_, e) -> always e
        | C.Bin (("&&" | "||"), a, _) | C.Cond (a, _, _) -> always a
        | C.Bin (_, a, b) -> always a @ always b
        | _ -> [] in
      (* what x reads first, given a name: worth it when it is read again *)
      let first_reads (x : C.stmt) kept e =
        List.fold_left (fun (made, kept) p ->
            if List.mem_assoc p kept then (made, kept)
            else begin
              incr site;
              let n = !site in
              ((if writing && used n >= 2 then made @ [ decl x (kept_ty p) n (C.Call (C.Id load_fn, [ p ])) ] else made), (p, n) :: kept)
            end) ([], kept) (always e) in
      let read (x : C.stmt) kept e k =
        if quiet kept e then
          let made, kept = first_reads x kept e in
          made @ [ k (put kept e) ], kept
        else match e with
          (* (what a call is given is read before it) *)
          | C.Call (C.Id f, args) when f <> load_fn && List.for_all (quiet kept) args -> [ k (C.Call (C.Id f, List.map (put kept) args)) ], []
          | _ -> [ k e ], [] in
      let tests = ref 0 in
      (* `b.life -= 1`, the safe point of a big result, and `if b.life <= 0`, one operation (Fuse, of a field that other
         threads may read): the statement for the first two and the rest with the test's answer *)
      let counted kept (x : C.stmt) rest = match x.C.st with
        | C.ExprS (C.Call (C.Id f, [ (C.Id _ as h); p; C.Call (C.Id s, [ _; C.Bin (("+" | "-") as op, C.Lined (k, read), by) ]) ]))
          when f = store_fn && (read = p || read = C.Call (C.Id load_fn, [ p ])) && is_number p && k = C.mark_int && s = "snakehead::stored<snakehead::Int>" && Fuse.literal by ->
          (* (a root's slot given its value may stand between: it goes first) *)
          let rec roots = function
            | ({ C.st = C.ExprS (C.Call (C.Id f, _)); _ } as r) :: tl when String.starts_with ~prefix:"snakehead::shadow::root<" f ->
              let rs, tl = roots tl in r :: rs, tl
            | tl -> [], tl in
          let rooted, rest = roots rest in
          let poll, rest = match rest with
            | { C.st = C.ExprS (C.Call (C.Id f, [ q ])); _ } :: tl when f = Shadow.safe_point_big_fn && (q = read || q = C.Call (C.Id load_fn, [ p ])) -> true, tl
            | _ -> false, rest in
          let rec next seen = function
            | ({ C.st = C.Comment _; _ } as c) :: tl -> next (c :: seen) tl
            | ({ C.st = C.If (c, a, d); _ } as i) :: tl ->
              let made = ref None in
              let test = Printf.sprintf "snk_test_%d" (!tests + 1) in
              let c = Fuse.first_test read (fun cmp m -> made := Some (cmp, m); C.Id test) c in
              (match c, !made with
               | Some c, Some (cmp, m) ->
                 incr tests;
                 joined := true;
                 let kept = forget (field_of p) kept in
                 let again = List.concat_map (fun (p, m) -> if Hashtbl.mem names m then [ C.Id (name m); p ] else []) kept in
                 let fn = Printf.sprintf "snakehead::shadow::update_test_at<%b, snakehead::shadow::Cmp::%s, %b>" (op = "-") cmp poll in
                 Some (rooted @ { x with C.st = C.Decl ("const bool", test, C.Eq (C.Call (C.Id fn, [ h; p; by; m ] @ again))) } :: List.rev seen,
                       kept, { i with C.st = C.If (c, a, d) } :: tl)
               | _ -> None)
            | _ -> None in
          next [] rest
        | _ -> None in
      let rec go kept (xs : C.stmt list) = match xs with
        | [] -> [], kept
        | x :: rest ->
          let ys, kept, rest = match counted kept x rest with
            | Some made -> made
            | None -> let ys, kept = one kept x in ys, kept, rest in
          let zs, kept = go kept rest in
          ys @ zs, kept
      and apart body = fst (go [] body)
      (* after a branch: what was known before it, and still is *)
      and join before after = List.filter (fun k -> List.mem k after) before
      and one kept (x : C.stmt) : C.stmt list * (C.expr * int) list =
        let st d = { x with C.st = d } in
        match x.C.st with
        | C.Comment _ | C.Blank | C.Test (C.TCheck _ | C.TPass) -> [ x ], kept
        | C.ExprS (C.Call (C.Id f, args)) when f = store_fn && (match args with [ p; _ ] | [ C.Id _; p; _ ] -> is_kept_kind p | _ -> false) ->
          let p, v, again = match args with
            | [ p; v ] -> p, v, fun v -> [ p; v ]
            | [ h; p; v ] -> p, v, fun v -> [ h; p; v ]
            | _ -> assert false in
          let made, kept = if quiet kept v then first_reads x kept v else [], [] in
          let v = put kept v in
          incr site;
          let n = !site in
          let kept = forget (field_of p) kept in
          (* (a.next.next = b, where a.next may be a itself: the same text is another place then) *)
          let kept = match p with C.Arrow (b, f) when mentions f b -> kept | _ -> (p, n) :: kept in
          if writing && used n > 0 then
            let bare, again = match v with
              | C.Call ((C.Id s as g), [ h; b ]) when String.starts_with ~prefix:"snakehead::stored<" s -> b, fun v -> again (C.Call (g, [ h; v ]))
              | v -> v, again in
            made @ [ decl x (kept_ty p) n bare; st (C.ExprS (C.Call (C.Id store_fn, again (C.Id (name n))))) ], kept
          else made @ [ st (C.ExprS (C.Call (C.Id store_fn, again v))) ], kept
        (* (nothing where the value is a small int; else a safe point, and each value read again after it) *)
        | C.ExprS (C.Call (C.Id f, [ C.Call (C.Id l, [ p ]) ])) when f = Shadow.safe_point_big_fn && l = load_fn && List.mem_assoc p kept ->
          let n = List.assoc p kept in
          if not writing then Hashtbl.replace uses n (used n + 1);
          let live = List.filter (fun (_, m) -> m <> n && Hashtbl.mem names m) kept in
          let args () = List.concat_map (fun (p, m) -> [ C.Id (name m); p ]) ((p, n) :: live) in
          [ (if writing && Hashtbl.mem names n then st (C.ExprS (C.Call (C.Id "snakehead::shadow::safe_point_kept", args ()))) else x) ], kept
        | C.ExprS (C.Bin (o, (C.Id v as t), e)) when o = "=" || String.length o = 2 && o.[1] = '=' && not (List.mem o [ "=="; "<="; ">="; "!=" ]) ->
          let ys, kept = read x kept e (fun e -> st (C.ExprS (C.Bin (o, t, e)))) in
          ys, forget v kept
        | C.ExprS (C.Post (_, C.Id v)) -> [ x ], forget v kept
        | C.ExprS (C.Bin (o, (C.Arrow _ as t), e)) when o = "=" || String.length o = 2 && o.[1] = '=' && not (List.mem o [ "=="; "<="; ">="; "!=" ]) ->
          let ys, kept = read x kept e (fun e -> st (C.ExprS (C.Bin (o, t, e)))) in
          ys, (if is_number t then forget (field_of t) kept else [])
        | C.ExprS (C.Un (("++" | "--"), _)) -> [ x ], []
        | C.ExprS e -> read x kept e (fun e -> st (C.ExprS e))
        | C.Decl (ty, v, C.Eq e) ->
          let ys, kept = read x kept e (fun e -> st (C.Decl (ty, v, C.Eq e))) in
          ys, forget v kept
        | C.Decl (_, v, C.NoInit) -> [ x ], forget v kept
        | C.Decl (_, v, C.Brace es) when List.for_all (quiet kept) es -> [ x ], forget v kept
        | C.Test (C.TRequire (e, l)) -> read x kept e (fun e -> st (C.Test (C.TRequire (e, l))))
        | C.Test (C.TMissed (e, f)) -> read x kept e (fun e -> st (C.Test (C.TMissed (e, f))))
        | C.Return (Some e) -> fst (read x kept e (fun e -> st (C.Return (Some e)))), []
        | C.If (c, a, d) ->
          let made, kept, c = if quiet kept c then let made, kept = first_reads x kept c in made, kept, put kept c else [], [], c in
          let a, ka = go kept a in
          let d, kd = go kept d in
          let leaves b = match List.rev b with { C.st = C.Return _ | C.Break | C.Continue | C.Test (C.TRaise _ | C.TPass); _ } :: _ -> true | _ -> false in
          let after = if leaves a then join kept kd else if leaves d then join kept ka else join (join kept ka) kd in
          made @ [ st (C.If (c, a, d)) ], after
        | C.Block b -> let b, k = go kept b in [ st (C.Block b) ], join kept k
        | C.While (c, b) -> [ st (C.While (c, apart b)) ], []
        | C.For (h, b) -> [ st (C.For (h, apart b)) ], []
        | C.ForEach (t, v, r, b) -> [ st (C.ForEach (t, v, r, apart b)) ], []
        | _ -> [ x ], [] in
      apart body in
    ignore (walk false);
    let out = if Hashtbl.length uses = 0 && not !joined then body else walk true in
    Hashtbl.reset fields;
    out
  end
