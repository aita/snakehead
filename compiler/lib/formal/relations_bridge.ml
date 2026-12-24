(* SPDX-License-Identifier: MIT *)
(* The check of what the compiler proves by relations between values (Semantic.Relations): that an index is inside
   its container, a divisor not 0, a shift's count not negative, a list not empty where pop() takes from it, an int between
   two bounds. Each function is stated as a statement of formal/theories/Relations.v, over its int locals and the lengths of
   the objects its locals name, with each such answer as a claim; the verified walk says which of them it cannot prove.
   Nothing of the compiler's proofs is read: [Oracle] finds the walk's own, and the walk checks them.

   A call runs the body of the function it may be of (any, where it may be of several), on the same objects. Which functions
   leave every length as it was is found here and checked by the walk.

   Trusted: that the statement does what the function does with those, and that a call's bodies are all it can run (this file). What is not
   in it is any value: fields, elements, module variables a function rebinds, locals a closure assigns. *)

open Hir
open Semantic
module A = Syntax.Ast
module F = Formal_hir
module L = Linear
module Z = Big_int_Z

let z = Z.big_int_of_int
let maxlen = 1 lsl Relations.len_bits

(* -- the oracle --------------------------------------------------------------------------- *)

module Oracle = struct
  (* a term both ways; None where the compiler's prover has no number for it *)
  let small limit n = if Z.is_int_big_int n then let i = Z.int_of_big_int n in if abs i <= limit && i <> min_int then Some i else None else None
  let term (t : F.lterm) : L.term option =
    match small (L.max_const - 1) t.lconst with
    | None -> None
    | Some k -> (
      match List.map (fun (a, c) -> match small (L.max_factor - 1) c with Some c -> (a, c) | None -> raise Exit) t.lparts with
      | cs -> Some { L.k; cs }
      | exception Exit -> None)
  let back_ (t : L.term) : F.lterm = { F.lconst = z t.k; lparts = List.map (fun (a, c) -> (a, z c)) t.cs }

  (* The facts of a state as the prover has them, and the answers about them. The list is the walk's own, so the same
     facts are the same list. *)
  type known = { from : F.lterm list; terms : L.term option array; about : (int, int list) Hashtbl.t; answers : (L.term option, F.proof option) Hashtbl.t }

  let recent : known list ref = ref []

  let known (fs : F.lterm list) =
    match List.find_opt (fun k -> k.from == fs) !recent with
    | Some k -> k
    | None ->
      let terms = Array.of_list (List.map term fs) in
      let about = Hashtbl.create 64 in
      for i = Array.length terms - 1 downto 0 do
        Option.iter (fun (t : L.term) -> List.iter (fun (a, _) -> Hashtbl.replace about a (i :: Option.value (Hashtbl.find_opt about a) ~default:[])) t.cs) terms.(i)
      done;
      let k = { from = fs; terms; about; answers = Hashtbl.create 32 } in
      recent := k :: List.filteri (fun i _ -> i < 11) !recent;
      k

  let width (t : L.term) = List.length t.cs

  (* the facts that can cancel an atom of [from], or of one taken already, nearest first (as Relations.hypotheses) *)
  let near k ~most (from : L.term list) =
    let out = ref [] and n = ref 0 and taken = Hashtbl.create 32 and reached = Hashtbl.create 32 in
    let queue = Queue.create () in
    let reach (t : L.term) = List.iter (fun (a, c) -> if not (Hashtbl.mem reached (a, c > 0)) then begin Hashtbl.replace reached (a, c > 0) (); Queue.add (a, c > 0) queue end) t.cs in
    List.iter reach from;
    while !n < most && not (Queue.is_empty queue) do
      let a, above = Queue.pop queue in
      let fits i = match k.terms.(i) with
        | Some t when not (Hashtbl.mem taken i) && (L.factor a t < 0) = above -> Some (i, t)
        | _ -> None in
      let all = List.filter_map fits (Option.value (Hashtbl.find_opt k.about a) ~default:[]) in
      let all = List.stable_sort (fun (_, x) (_, y) -> Int.compare (min 3 (width x)) (min 3 (width y))) all in
      List.iter (fun (i, t) -> if !n < most then begin incr n; Hashtbl.replace taken i (); out := (i, t) :: !out; reach t end) all
    done;
    List.rev !out

  let proof (goal : L.term option) (hyps : (int * L.term) list) (c : L.cert) : F.proof option =
    let negated = Option.map L.negated goal in
    let why h =
      match List.find_opt (fun (_, t) -> t == h) hyps with
      | Some (i, _) -> F.WFact i
      | None -> (match negated with Some n when L.equal n h -> F.WGoal | _ -> (match List.find_opt (fun (_, t) -> L.equal t h) hyps with Some (i, _) -> F.WFact i | None -> raise Exit)) in
    match List.map why (Array.to_list c.hyps) with
    | starts -> Some { F.goal = Option.map back_ goal; starts; steps = List.map (fun (s : L.step) -> { F.from = List.map (fun (i, m) -> (i, z m)) s.parts; by_ = z s.div }) c.steps }
    | exception Exit -> None

  let find k (goal : L.term option) : F.proof option =
    match goal with
    | None ->
      let start = List.filter_map Fun.id (List.filteri (fun i _ -> i < 4) (Array.to_list k.terms)) in
      let hyps = near k ~most:12 (start @ List.filter_map (fun t -> match L.neg t with n -> Some n | exception L.Big -> None) start) in
      Option.bind (L.impossible (List.map snd hyps)) (proof None hyps)
    | Some g when L.is_const g -> Option.bind (L.prove [] g) (proof goal [])
    | Some g -> (
      let neg = match L.neg g with n -> [ n ] | exception L.Big -> [] in
      (* a fact that says it, or more *)
      let said = match g.cs with
        | (a, _) :: _ -> List.find_map (fun i -> match k.terms.(i) with Some t when t.L.k <= g.k && L.same_atoms t.cs g.cs -> Some (i, t) | _ -> None) (Option.value (Hashtbl.find_opt k.about a) ~default:[])
        | [] -> None in
      let attempt most =
        let hyps = near k ~most neg in
        (Option.bind (L.prove (List.map snd hyps) g) (proof goal hyps), List.length hyps) in
      match (match said with Some (i, t) -> Option.bind (L.prove [ t ] g) (proof goal [ (i, t) ]) | None -> None) with
      | Some _ as p -> p
      | None ->
      match attempt Relations.few_hyps with
      | (Some _ as p), _ -> p
      | None, n when n < Relations.few_hyps -> None
      | _ -> fst (attempt Relations.max_hyps))

  let answer k goal =
    match Hashtbl.find_opt k.answers goal with
    | Some p -> p
    | None -> let p = find k goal in Hashtbl.replace k.answers goal p; p

  (* the bounds asked for in place of a 64-bit type's, which the prover has no number for: one above any sum of a few
     lengths and far from where its numbers end, then the last it can use *)
  let far = [ 1 lsl 52; 1 lsl 61 ]

  let ask fs (goal : F.lterm option) : F.proof option =
    match goal with
    | None -> answer (known fs) None
    | Some { F.lconst; lparts = [] } -> if Z.sign_big_int lconst >= 0 then Some { F.goal; starts = [ F.WGoal ]; steps = [ { F.from = [ (0, Z.unit_big_int) ]; by_ = Z.unit_big_int } ] } else None
    | Some g -> (
      match term g with
      | Some g -> answer (known fs) (Some g)
      | None when Z.sign_big_int g.lconst > 0 ->
        (* the bound of a 64-bit type: a nearer one is asked for. Its certificate is one of this goal too, whose
           negation is the less by a constant, and so is each line made of it *)
        List.find_map (fun far -> Option.bind (term { g with F.lconst = z far }) (fun near ->
            Option.map (fun (p : F.proof) -> { p with F.goal }) (answer (known fs) (Some near)))) far
      | None -> None)

  let seems (s : F.st) (t : L.term) = answer (known s.facts) (Some t) <> None

  (* the least number of bits that holds both *)
  let bits_of fs x y =
    let k = known fs in
    let top t = match term t with
      | Some t -> (match L.neg t with n -> ignore n; Option.map (fun (b : L.bound) -> b.at) (L.bound ~low:false (List.map snd (near k ~most:Relations.max_hyps [ t ])) t) | exception (L.Big | L.Impossible) -> None)
      | None -> None in
    match (top x, top y) with
    | Some a, Some b when max a b < 1 lsl 60 -> let rec go n = if max a b < 1 lsl n then n else go (n + 1) in go 0
    | _ -> 65

  (* -- what holds where paths meet *)

  (* the locals of the program's own, and the counters of its loops: the slots something is guessed of *)
  type slots = { ints_named : (int, unit) Hashtbl.t; refs_named : (int, unit) Hashtbl.t }

  let got l i = match List.nth_opt l i with Some x -> x | None -> None
  let terms fs = List.filter_map (fun f -> match f () with t when not (L.is_const t) -> Some t | _ -> None | exception L.Big -> None) fs

  let dedupe ts =
    let seen = Hashtbl.create 32 in
    List.filter (fun (t : L.term) -> if Hashtbl.mem seen t then false else (Hashtbl.replace seen t (); true)) ts

  (* of terms with the same atoms the least, which says the most *)
  let strongest (ts : L.term list) =
    let best = Hashtbl.create 32 in
    List.iter (fun (t : L.term) -> match Hashtbl.find_opt best t.cs with Some k when k <= t.k -> () | _ -> Hashtbl.replace best t.cs t.k) ts;
    List.filter (fun (t : L.term) -> Hashtbl.find best t.cs = t.k) ts

  (* the facts of [s] about the value [old], written with [p] *)
  let restated (s : F.st) (old : L.term) (p : L.term) =
    match old.cs with
    | [] -> []
    | (a, c) :: _ ->
      let k = known s.facts in
      List.filter_map (fun i -> match k.terms.(i) with
          | Some f ->
            let d = L.factor a f in
            if d mod c <> 0 then None else (match L.add f (L.scale (d / c) (L.sub p old)) with t -> Some t | exception L.Big -> None)
          | None -> None) (Option.value (Hashtbl.find_opt k.about a) ~default:[])

  let subst (sub : (int * F.lterm) list) (t : L.term) : L.term option =
    match L.subst (fun a -> match List.assoc_opt a sub with Some u -> (match term u with Some u -> Some u | None -> raise L.Big) | None -> None) t with
    | t -> Some t
    | exception L.Big -> None

  let holds_with s sub t = match subst sub t with Some g -> (if L.is_const g then g.k >= 0 else seems s g) | None -> false

  let take n xs = List.filteri (fun i _ -> i < n) xs

  (* the facts of [fs] that say something of the atoms the state's terms have *)
  let of_use (s : F.st) (fs : F.lterm list) =
    let fs = if List.for_all (fun t -> term t <> None) fs then fs else List.filter (fun t -> term t <> None) fs in
    let atoms = Hashtbl.create 64 in
    let add (t : F.lterm) = List.iter (fun (a, _) -> Hashtbl.replace atoms a ()) t.lparts in
    List.iter (Option.iter add) s.sints;
    List.iter (Option.iter add) s.slens;
    let grew = ref true and left = ref fs in
    while !grew do
      grew := false;
      left := List.filter (fun (t : F.lterm) ->
          if List.exists (fun (a, _) -> Hashtbl.mem atoms a) t.lparts then begin add t; grew := true; false end else true) !left
    done;
    if !left = [] then fs else List.filter (fun t -> not (List.memq t !left)) fs

  (* the facts of the first that the second has too *)
  let common (a : F.lterm list) (b : F.lterm list) =
    if a == b then a
    else begin
      let there = Hashtbl.create 64 in
      List.iter (fun t -> match term t with Some t -> Hashtbl.replace there t () | None -> ()) b;
      List.filter (fun t -> match term t with Some t -> Hashtbl.mem there t | None -> false) a
    end

  let meet (slots : slots) (a : F.st) (b : F.st) =
    let next = ref (max a.next b.next) and made = Hashtbl.create 16 and nums = ref [] and sa = ref [] and sb = ref [] in
    let one named i x y = match (x, y) with
      | Some x, Some y when x = y -> Some x
      | Some x, Some y -> (
        match Hashtbl.find_opt made (x, y) with
        | Some p -> Some (F.latom p)
        | None ->
          let p = !next in
          incr next;
          Hashtbl.replace made (x, y) p;
          sa := (p, x) :: !sa;
          sb := (p, y) :: !sb;
          if Hashtbl.mem named i then (match (term x, term y) with Some x, Some y -> nums := (p, x, y) :: !nums | _ -> ());
          Some (F.latom p))
      | _ -> None in
    let rec both named i x y = match (x, y) with p :: x, q :: y -> let r = one named i p q in r :: both named (i + 1) x y | _ -> [] in
    let sints = both slots.ints_named 0 a.sints b.sints in
    let slens = both slots.refs_named 0 a.slens b.slens in
    let apart0 = List.filter (fun (p, q) -> F.are_apart b.apart0 p q) a.apart0 in
    let shared = common a.facts b.facts in
    let nums = List.rev !nums in
    let near = List.concat_map (fun (p, ta, tb) ->
        let p = L.atom p in
        terms [ (fun () -> L.sub p ta); (fun () -> L.sub ta p); (fun () -> L.sub p tb); (fun () -> L.sub tb p); (fun () -> p) ]) nums in
    let sides = List.concat_map (fun (p, ta, tb) -> let p = L.atom p in strongest (restated a ta p) @ strongest (restated b tb p)) nums in
    let pairs = if List.length nums > 6 then [] else
        List.concat_map (fun (p, _, _) -> List.concat_map (fun (q, _, _) -> if p = q then [] else terms [ (fun () -> L.sub (L.atom p) (L.atom q)) ]) nums) nums in
    let own (s : F.st) = take 8 (List.filter_map term (List.filter (fun t -> not (List.memq t shared)) s.facts)) in
    let cands = take 200 (dedupe (near @ sides @ pairs @ own a @ own b)) in
    let n = ref 0 in
    let kept = strongest (List.filter (fun c -> !n < 64 && holds_with a !sa c && holds_with b !sb c && (incr n; true)) cands) in
    let j = { F.sints; slens; apart0; facts = []; next = !next } in
    let shared' = of_use j shared in
    ({ j with F.facts = List.map back_ (List.filter (fun t -> not (List.exists (fun u -> term u = Some t) shared')) kept) @ shared' }, (!sa, !sb))

  (* The value at [s] of each atom that is by itself the term of a slot of [h] *)
  let values (h : F.st) (s : F.st) =
    let out = Hashtbl.create 16 in
    let rec see x y = match x with
      | [] -> ()
      | t :: x ->
        let u, y = match y with u :: y -> (u, y) | [] -> (None, []) in
        (match (t, u) with
         | Some { F.lconst; lparts = [ (p, c) ] }, Some u when Z.sign_big_int lconst = 0 && Z.eq_big_int c Z.unit_big_int && not (Hashtbl.mem out p) -> Hashtbl.replace out p u
         | _ -> ());
        see x y in
    see h.sints s.sints;
    see h.slens s.slens;
    Hashtbl.fold (fun p u acc -> (p, u) :: acc) out []

  (* the comparisons and claims written in a loop *)
  let written (c : F.rcnd) (b : F.rstm) =
    let out = ref [] in
    let add x y = out := (x, y) :: !out in
    let rec s (x : F.rstm) = match x with
      | F.TClaim (_, F.ClLe (a, b)) -> add a b
      | F.TClaim (_, F.ClNonzero _) | F.TSkip | F.TInt0 _ | F.TRef _ | F.TLen _ | F.THavoc | F.TCall _ | F.TExit _ -> ()
      | F.TSeq (a, b) -> s a; s b
      | F.TIf (d, a, b) -> t d; s a; s b
      | F.TLoop (d, a) -> t d; s a
      | F.TTry (a, b, c, d) -> s a; s b; s c; s d
    and t (x : F.rcnd) = match x with
      | F.DCmp (_, a, b) -> add a b
      | F.DAny -> ()
      | F.DNot c -> t c
      | F.DAnd (c, d) | F.DOr (c, d) -> t c; t d
      | F.DDo (a, c) -> s a; t c in
    t c;
    s b;
    List.rev !out

  (* the temporaries of a loop's body that are computed once from its locals: a comparison may speak of them *)
  let computed (c : F.rcnd) (b : F.rstm) =
    let out = Hashtbl.create 16 in
    let rec s (x : F.rstm) = match x with
      | F.TInt0 (i, e) -> Hashtbl.replace out i (if Hashtbl.mem out i then None else Some e)
      | F.TSeq (a, b) -> s a; s b
      | F.TIf (d, a, b) -> t d; s a; s b
      | F.TLoop (d, a) -> t d; s a
      | F.TTry (a, b, c, d) -> s a; s b; s c; s d
      | F.TClaim _ | F.TSkip | F.TRef _ | F.TLen _ | F.THavoc | F.TCall _ | F.TExit _ -> ()
    and t (x : F.rcnd) = match x with
      | F.DCmp _ | F.DAny -> ()
      | F.DNot c -> t c
      | F.DAnd (c, d) | F.DOr (c, d) -> t c; t d
      | F.DDo (a, c) -> s a; t c in
    t c;
    s b;
    out

  let rec peek (named : (int, unit) Hashtbl.t) defs depth (h : F.st) (e : F.rexp) : L.term option =
    let peek = peek named defs (depth - 1) h in
    if depth = 0 then None else
    match e with
    | F.XConst n -> term (F.lnum n)
    | F.XVar i when not (Hashtbl.mem named i) && Hashtbl.mem defs i -> Option.bind (Hashtbl.find defs i) peek
    | F.XVar i -> Option.bind (got h.sints i) term
    | F.XLen r -> Option.bind (got h.slens r) term
    | F.XOp (((F.OAdd | F.OSub) as o), a, b) -> (
      match (peek a, peek b) with
      | Some a, Some b -> (match if o = F.OAdd then L.add a b else L.sub a b with t -> Some t | exception L.Big -> None)
      | _ -> None)
    | F.XOp (F.OMul, a, b) -> (
      match (peek a, peek b) with
      | Some a, Some b when L.is_const a && abs a.k < 1024 -> (match L.scale a.k b with t -> Some t | exception L.Big -> None)
      | Some a, Some b when L.is_const b && abs b.k < 1024 -> (match L.scale b.k a with t -> Some t | exception L.Big -> None)
      | _ -> None)
    | F.XFit (_, _, a) -> peek a
    | F.XOp _ | F.XUn _ | F.XAny _ -> None

  (* the loops walked, a loop inside another at each of its passes: past the limit nothing is guessed, so that each is
     walked once. Lifetime: a function. *)
  let walked = ref 0
  let max_walked = 300

  (* the locals whose object a loop changes the length of; [None]: any object's *)
  let resizes keeps (c : F.rcnd) (b : F.rstm) =
    let out = ref [] in
    let rec s (x : F.rstm) = match x with
      | F.TLen (r, _, _) -> out := r :: !out
      | F.THavoc -> raise Exit
      | F.TCall f -> if not (keeps f) then raise Exit
      | F.TSeq (a, b) -> s a; s b
      | F.TIf (d, a, b) -> t d; s a; s b
      | F.TLoop (d, a) -> t d; s a
      | F.TTry (a, b, c, d) -> s a; s b; s c; s d
      | F.TInt0 _ | F.TClaim _ | F.TSkip | F.TRef _ | F.TExit _ -> ()
    and t (x : F.rcnd) = match x with
      | F.DCmp _ | F.DAny -> ()
      | F.DNot c -> t c
      | F.DAnd (c, d) | F.DOr (c, d) -> t c; t d
      | F.DDo (a, c) -> s a; t c in
    match t c; s b with () -> Some !out | exception Exit -> None

  let guess keeps (slots : slots) (a : F.st) (c : F.rcnd) (b : F.rstm) =
    incr walked;
    if !walked > max_walked then (F.top0, []) else
    let ch = F.and_ (F.cchanged keeps c) (F.changed keeps b) in
    let next = ref a.next and nums = ref [] and lengths = ref [] in
    let fresh ?(length = false) named i t =
      let p = !next in
      incr next;
      if length then lengths := L.atom p :: !lengths;
      (if Hashtbl.mem named i then match term t with Some b -> nums := (L.atom p, b) :: !nums | None -> ());
      Some (F.latom p) in
    (* (an object named inside the loop is most often one made there; where not, the next guess knows) *)
    let grows = match resizes keeps c b with
      | None -> fun _ -> true
      | Some rs -> let rs = List.filter (fun q -> not (List.mem q ch.crefs)) rs in fun r -> List.exists (fun q -> q = r || not (F.are_apart a.apart0 q r)) rs in
    let sints = List.mapi (fun i t -> match t with Some t when List.mem i ch.cints -> if Hashtbl.mem slots.ints_named i then fresh slots.ints_named i t else None | t -> t) a.sints in
    let slens = List.mapi (fun r t -> match t with
        | Some _ when List.mem r ch.crefs && not (Hashtbl.mem slots.refs_named r) -> None
        | Some t when (ch.clens && grows r) || List.mem r ch.crefs -> fresh ~length:true slots.refs_named r t
        | t -> t) a.slens in
    let named r = Hashtbl.mem slots.refs_named r || not (List.mem r ch.crefs) in
    let apart0 = List.filter (fun (p, q) -> named p && named q) a.apart0 in
    let h = { F.sints; slens; apart0; facts = []; next = !next } in
    let sub = values h a in
    let ns = List.rev !nums in
    let moved = List.concat_map (fun (p, b) -> terms [ (fun () -> p); (fun () -> L.sub p b); (fun () -> L.sub b p) ]) ns in
    let longest = terms (List.map (fun p () -> L.sub (L.const maxlen) p) !lengths) in
    let own = List.concat_map (fun (p, b) -> restated a b p) ns in
    let defs = computed c b in
    (* (a bound near a length's own follows from it, and is no guess of its own) *)
    let said = List.filter (fun (t : L.term) -> abs t.k < 1 lsl 40) @@ List.concat_map (fun (x, y) ->
        match (peek slots.ints_named defs 8 h x, peek slots.ints_named defs 8 h y) with
        | Some x, Some y -> terms [ (fun () -> L.sub y x); (fun () -> L.sub x y); (fun () -> L.plus (L.sub y x) 1); (fun () -> L.plus (L.sub x y) 1) ]
        | _ -> []) (take 48 (written c b)) in
    let pairs f = List.concat_map (fun (p, bp) -> List.concat_map (fun (q, bq) -> if L.equal p q then [] else terms (f (p, bp) (q, bq))) ns) ns in
    let ordered = if List.length ns > 6 then [] else pairs (fun (p, _) (q, _) -> [ (fun () -> L.sub q p) ]) in
    let together = if List.length ns > 6 then [] else pairs (fun (p, bp) (q, bq) ->
        let d () = L.sub p bp and e () = L.sub q bq in
        [ (fun () -> L.sub (d ()) (e ())); (fun () -> L.add (d ()) (e ())); (fun () -> L.neg (L.add (d ()) (e ()))) ]) in
    let summed = if List.length ns > 5 || List.length ns < 3 then [] else
        List.concat_map (fun (p, bp) -> List.concat_map (fun (q, bq) -> List.concat_map (fun (r, br) ->
            if L.equal p q || L.equal p r || L.compare q r >= 0 then []
            else
              let d () = L.sub (L.sub p bp) (L.add (L.sub q bq) (L.sub r br)) in
              terms [ d; (fun () -> L.neg (d ())) ]) ns) ns) ns in
    let changes (t : L.term) = List.exists (fun (x, _) -> x >= a.next) t.cs in
    let n = ref 0 in
    let cands = List.filter (fun t -> !n < 48 && changes t && holds_with a sub t && (incr n; true)) (dedupe (moved @ own @ said @ ordered @ together @ summed)) in
    ({ h with F.facts = List.map back_ (cands @ List.filter (holds_with a sub) longest) @ of_use h a.facts }, sub)

  let weaken n (a : F.st) (h : F.st) (ends : F.st list) =
    if n = 0 || ends = [] || !walked > max_walked then (F.top0, [])
    else begin
      let subs = List.map (fun e -> (e, values h e)) ends in
      (* a slot an end leaves with nothing, or with another term where the head has none of its own *)
      let stays get i t = match t with
        | None -> true
        | Some t -> List.for_all (fun (e, sub) -> match got (get e) i with Some u -> F.lterm_eqb (F.lsubst (F.sub_of sub) t) u | None -> false) subs in
      let next = ref h.next in
      let again get before i t =
        if stays get i t then t
        else if List.for_all (fun (e, _) -> got (get e) i <> None) subs && got before i <> None then begin let p = !next in incr next; Some (F.latom p) end
        else None in
      let sints = List.mapi (again (fun (s : F.st) -> s.sints) a.sints) h.sints in
      let slens = List.mapi (again (fun (s : F.st) -> s.slens) a.slens) h.slens in
      let apart0 = List.filter (fun (p, q) -> List.for_all (fun (e : F.st) -> F.are_apart e.apart0 p q) ends) h.apart0 in
      let kept = List.filter (fun f -> match term f with
          | Some t -> List.for_all (fun (e, sub) -> holds_with e sub t) subs
          | None -> List.for_all (fun ((e : F.st), sub) -> List.exists (F.lterm_eqb (F.lsubst (F.sub_of sub) f)) e.facts) subs) h.facts in
      if List.compare_lengths kept h.facts = 0 && sints = h.sints && slens = h.slens && apart0 = h.apart0 then (F.top0, [])
      else
        let h' = { F.sints; slens; apart0; facts = []; next = !next } in
        let sub = values h' a in
        (* (of an atom no slot has any more nothing can be said before the loop) *)
        let said (t : F.lterm) = List.for_all (fun (p, _) -> p < a.next || List.mem_assoc p sub) t.lparts in
        ({ h' with F.facts = List.filter said kept }, sub)
    end

  let make keeps slots : F.oracle =
    recent := [];
    walked := 0;
    { F.ask; bits_of; meet1 = meet slots; guess = guess keeps slots; back0 = values; weaken }
end

(* -- the function -------------------------------------------------------------------------- *)

type kind = Index | Divisor | Count | Filled | Bound | Extra
type said = { kind : kind; at : loc; text : string; about : Range_bridge.bounded }

(* The other way round, for a look at this file: each index the compiler proves nothing of is claimed too. One the walk
   proves is one the compiler's limits left out, or a mistake here *)
let extras = ref false

(* The control: every claim taken narrower by one at one end, and nothing said of the other: the walk must refuse it but
   where that is so too *)
type ends = Both | Low_by_one | High_by_one

let ends = ref Both

(* a claim's two ends, each given what it is narrower by *)
let at_ends (low : int -> F.claim list) (high : int -> F.claim list) = match !ends with
  | Both -> low 0 @ high 0
  | Low_by_one -> low 1
  | High_by_one -> high 1

type env = {
  slots : Oracle.slots;
  ints : (int, int) Hashtbl.t;  (** a local's int slot, or that of its length where that does not change, by vid *)
  refs : (int, int) Hashtbl.t;  (** a local's object, by vid *)
  mutable nints : int;
  mutable nrefs : int;
  mutable out : F.rstm list;  (** the statements so far, last first *)
  mutable claims : said list;  (** by number, last first *)
  mutable nclaims : int;
  globals : var list;  (** the module variables it mentions *)
  mutable copies : bool;  (** the statement assigns inside an expression: what a local held is copied where it is read *)
}

(* what a value is to the walk *)
type value =
  | Num of F.rexp  (** a constant or an int slot *)
  | Ref of int  (** an object whose length may change, by its slot *)
  | Sized of F.rexp  (** one whose length does not: that *)
  | Tup of value list
  | Other

let emit st s = st.out <- s :: st.out

let seq (xs : F.rstm list) = match xs with [] -> F.TSkip | last :: before -> List.fold_left (fun r x -> F.TSeq (x, r)) last before

(* the statements [k] emits, by themselves *)
let apart st k =
  let before = st.out in
  st.out <- [];
  let r = k () in
  let s = seq st.out in
  st.out <- before;
  (s, r)

let new_int st = let i = st.nints in st.nints <- i + 1; i
let new_ref st = let r = st.nrefs in st.nrefs <- r + 1; r

let is_num = Relations.is_num

type what = WNum | WRef | WSized | WNone

let rec what (t : ty) = match t with
  | _ when is_num t -> WNum
  | TList _ | TByteArray | TDict _ | TSet _ -> WRef
  | TStr | TBytes | TTupleOf _ | TFrozenSet _ -> WSized
  | TOptional t -> (match what t with WNum -> WNone | w -> w)
  | _ -> WNone

(* A local the walk follows, or a module variable no function rebinds: only the module's own statements do, which run
   while a function does only where it is suspended (Yield) *)
let followed (v : var) = not v.boxed && not (is_rebound v)

let int_slot st (v : var) =
  match Hashtbl.find_opt st.ints v.vid with
  | Some i -> i
  | None -> let i = new_int st in Hashtbl.replace st.ints v.vid i; Hashtbl.replace st.slots.ints_named i (); i
let ref_slot st (v : var) =
  match Hashtbl.find_opt st.refs v.vid with
  | Some r -> r
  | None -> let r = new_ref st in Hashtbl.replace st.refs v.vid r; Hashtbl.replace st.slots.refs_named r (); r

let const n = F.XConst (z n)
let big n = Z.power_int_positive_int 2 n
let type_bounds (t : ty) = match t with
  | TBool | TLiteral (TBool, _) -> (Some Z.zero_big_int, Some Z.unit_big_int)
  | TFixed f -> (
    let signed n = (Some (Z.minus_big_int (big (n - 1))), Some (Z.pred_big_int (big (n - 1)))) and unsigned n = (Some Z.zero_big_int, Some (Z.pred_big_int (big n))) in
    match f with
    | I8 -> signed 8 | I16 -> signed 16 | I32 -> signed 32 | I64 -> signed 64
    | U8 -> unsigned 8 | U16 -> unsigned 16 | U32 -> unsigned 32 | U64 -> unsigned 64
    | F32 | F64 -> (None, None))
  | TInt when not !Syntax.Int_mode.bigint ->
    let half = big (Syntax.Int_mode.word_bits () - 1) in
    (Some (Z.minus_big_int half), Some (Z.pred_big_int half))
  | _ -> (None, None)

(* a value to be read more than once *)
let atom st (e : F.rexp) = match e with F.XConst _ | F.XVar _ -> e | _ -> let t = new_int st in emit st (F.TInt0 (t, e)); F.XVar t

let bounded st lo hi = Num (atom st (F.XAny (Option.map z lo, Option.map z hi)))
let a_length st = atom st (F.XAny (Some Z.zero_big_int, Some (z maxlen)))

let any st (t : ty) = match what t with
  | WNum -> let lo, hi = type_bounds t in Num (atom st (F.XAny (lo, hi)))
  | WRef -> let r = new_ref st in emit st (F.TRef (r, F.FromAny)); Ref r
  | WSized -> Sized (a_length st)
  | WNone -> Other

let made st (t : ty) (n : F.rexp option) = match (what t, n) with
  | WRef, Some n -> let r = new_ref st in emit st (F.TRef (r, F.FromNew n)); Ref r
  | WSized, Some n -> Sized (atom st n)
  | _ -> any st t

(* the value of an operation of type [t]: the mathematical one where the type holds it *)
let fit (t : ty) (e : F.rexp) = match type_bounds t with Some lo, Some hi -> F.XFit (lo, hi, e) | _ -> e

let havoc st = emit st F.THavoc

(* The bodies a call may run: the functions of the program by Hir.func_key or meth_key, a generic one's instances under one
   key. Lifetime: a program (check). *)
let bodies_of : (string, int list) Hashtbl.t = Hashtbl.create 64

(* One of them, any; a function with no body here changes every length. *)
let call_any st (keys : string list) =
  let some k = match Hashtbl.find_opt bodies_of k with Some (_ :: _ as is) -> is | _ -> raise Exit in
  match List.sort_uniq compare (List.concat_map some keys) with
  | exception Exit -> havoc st
  | [] -> ()
  | i :: is -> emit st (List.fold_left (fun s i -> F.TIf (F.DAny, F.TCall i, s)) (F.TCall i) is)

(* (a generator's call makes it and runs nothing of it) *)
let call_func st (f : func) = if f.extern <> None then havoc st else if f.generator = None then call_any st [ func_key f ]
let call_meth ?(virt = true) st (m : meth) =
  let ms = m :: if virt then Touches.overrides m else [] in
  if List.exists (fun (m : meth) -> m.mhost <> None || is_default_text m) ms then havoc st else call_any st (List.map meth_key ms)

let claim ?(text = "") ?about st kind (x : expr) (cs : F.claim list) =
  let about = Option.value about ~default:(Range_bridge.Of_place x) in
  let n = st.nclaims in
  st.nclaims <- n + 1;
  st.claims <- { kind; at = x.loc; text; about } :: st.claims;
  (* (nothing is known of the value: it fails) *)
  let cs = if cs = [] then [ F.ClLe (const 1, const 0) ] else cs in
  List.iter (fun c -> emit st (F.TClaim (n, c))) cs

let length st = function
  | Ref r -> Some (atom st (F.XLen r))
  | Sized e -> Some e
  | Num _ | Tup _ | Other -> None

let iop : A.binop -> F.iop option = Range_bridge.iop

let bound_claims st about (x : expr) (e : F.rexp) (lo, hi) =
  let cs = at_ends (fun by -> match lo with Some n -> [ F.ClLe (const (n + by), e) ] | None -> [])
      (fun by -> match hi with Some n -> [ F.ClLe (e, const (n - by)) ] | None -> []) in
  let text = (match lo with Some n -> string_of_int n | None -> "") ^ " to " ^ (match hi with Some n -> string_of_int n | None -> "") in
  if cs <> [] then claim ~text ~about st Bound x cs

(* an operation of the runtime that changes what [t] says *)
let changes st (t : Touches.t) = if t.all || t.lens then havoc st

let divides (op : A.binop) = match op with A.FloorDiv | A.Mod | A.Div -> true | _ -> false
let shifts (op : A.binop) = match op with A.LShift | A.RShift -> true | _ -> false

let rec ev st (x : expr) : value =
  let v = ev_ st x in
  (match (v, Relations.Phys.find_opt Relations.expr_bounds x) with
   | Num e, Some b when x.ty = TInt -> bound_claims st (Range_bridge.Of_expr x) x e b
   | _ -> ());
  v

and num st x = match ev st x with Num e -> Some e | _ -> None

(* what the compiler says of an operation's second operand *)
and operand st op (b : expr) (vb : value) =
  let is k (f : F.rexp -> F.claim) = claim st k b (match vb with Num e -> [ f e ] | _ -> []) in
  if is_num b.ty && Types.const_value b = None then begin
    if divides op && Relations.nonzero b then is Divisor (fun e -> F.ClNonzero e);
    if shifts op && Relations.nonnegative b then is Count (fun e -> F.ClLe (const (if !ends = Low_by_one then 1 else 0), e));
    match vb with
    | Num e when divides op -> unless st (F.DCmp (F.CNe, e, const 0))
    | Num e when shifts op -> unless st (F.DCmp (F.CLe, const 0, e))
    | _ -> ()
  end

and arith st (t : ty) op (a : F.rexp option) (b : F.rexp option) =
  match (iop op, a, b) with
  | Some o, Some a, Some b -> Num (atom st (fit t (F.XOp (o, a, b))))
  | _ -> any st t

(* [l[i]], with its claim; the values are those of the container and the index *)
and indexed st (l : expr) (vl : value) (vi : value) =
  let inside ?(kind = Index) low =
    let cs = match (length st vl, vi) with
      | Some n, Num i ->
        let from = if low then F.XUn (F.UNeg, n) else const 0 in
        at_ends (fun by -> [ F.ClLe (F.XOp (F.OAdd, from, const by), i) ]) (fun by -> [ F.ClLe (F.XOp (F.OAdd, i, const (1 + by)), n) ])
      | _ -> [] in
    claim st kind l cs in
  (match Relations.index l with Inside -> inside false | Safe -> inside true | Kept _ -> if !extras then inside ~kind:Extra true);
  (* what comes after runs only where it did not raise *)
  match (length st vl, vi) with
  | Some n, Num i -> unless st (F.DAnd (F.DCmp (F.CLt, i, n), F.DCmp (F.CLe, F.XUn (F.UNeg, n), i)))
  | _ -> ()

(* raises where the test does not hold *)
and unless st c = emit st (F.TIf (c, F.TSkip, F.TExit F.XRaise0))

and item st (l : ty) (t : ty) = match l with TBytes | TByteArray when is_num t -> bounded st (Some 0) (Some 255) | _ -> any st t

and ev_ st (x : expr) : value =
  match x.e with
  | _ when is_num x.ty && Types.const_exact x && Types.const_value x <> None && (match x.e with Comp _ -> false | _ -> true) ->
    (match x.e with Int _ | Bool _ | Const _ -> () | _ -> List.iter (fun y -> ignore (ev st y)) (children x));
    Num (F.XConst (Z.big_int_of_int64 (Option.get (Types.const_value x))))
  | Local v when followed v -> (
    match (what x.ty, what v.vty) with
    | WNum, WNum -> let e = F.XVar (int_slot st v) in Num (if st.copies then (let t = new_int st in emit st (F.TInt0 (t, e)); F.XVar t) else e)
    | WRef, WRef -> let r = ref_slot st v in Ref (if st.copies then (let t = new_ref st in emit st (F.TRef (t, F.FromLocal r)); t) else r)
    | WSized, WSized -> Sized (F.XVar (int_slot st v))
    (* a tuple[T, ...] read as a list is (Check.as_seq): it does not change *)
    | WRef, WSized when (match v.vty with TTupleOf _ -> true | _ -> false) -> Sized (F.XVar (int_slot st v))
    | _ -> any st x.ty)
  | Bytes s -> Sized (const (String.length s))
  | Arith (op, a, b) -> (
    let va = ev st a in
    let vb = ev st b in
    match (op, va, vb) with
    | _, Num na, Num nb -> operand st op b vb; if is_num x.ty then arith st x.ty op (Some na) (Some nb) else any st x.ty
    | A.Add, _, _ when (what x.ty = WRef || what x.ty = WSized) && Touches.plain x.ty -> (
      match (length st va, length st vb) with
      | Some n, Some m -> made st x.ty (Some (F.XOp (F.OAdd, n, m)))
      | _ -> made st x.ty None)
    | A.Mult, _, _ -> (
      let n, k = match (va, vb) with Num k, l -> (length st l, Some k) | l, Num k -> (length st l, Some k) | _ -> (None, None) in
      match (n, k) with
      | Some n, Some k -> made st x.ty (Some (F.XOp (F.OMul, n, F.XOp (F.OMax, k, const 0))))
      | _ -> made st x.ty None)
    | _ ->
      operand st op b vb;
      (match a.ty with TSet t | TFrozenSet t when not (Touches.plain t) -> havoc st | _ -> ());
      made st x.ty None)
  | Neg a when is_num x.ty -> (match num st a with Some e -> Num (atom st (fit x.ty (F.XUn (F.UNeg, e)))) | None -> any st x.ty)
  | Widen y when is_num x.ty -> (match ev st y with Num e -> Num e | _ -> any st x.ty)
  | IfExp (c, a, b) -> (
    let c = cond st c in
    match what x.ty with
    | WNum | WSized ->
      let t = new_int st in
      let side y = fst (apart st (fun () -> match ev st y with
          | Num e | Sized e -> emit st (F.TInt0 (t, e))
          | _ -> (match any st x.ty with Num e | Sized e -> emit st (F.TInt0 (t, e)) | _ -> ()))) in
      let a = side a in
      let b = side b in
      emit st (F.TIf (c, a, b));
      Hashtbl.replace st.slots.ints_named t ();
      if what x.ty = WNum then Num (F.XVar t) else Sized (F.XVar t)
    | WRef ->
      let t = new_ref st in
      let side y = fst (apart st (fun () -> match ev st y with Ref r -> emit st (F.TRef (t, F.FromLocal r)) | _ -> emit st (F.TRef (t, F.FromAny)))) in
      let a = side a in
      let b = side b in
      emit st (F.TIf (c, a, b));
      Hashtbl.replace st.slots.refs_named t ();
      Ref t
    | WNone ->
      let side y = fst (apart st (fun () -> ignore (ev st y))) in
      let a = side a in
      let b = side b in
      emit st (F.TIf (c, a, b));
      Other)
  | And _ | Or _ | Not _ | Compare _ | Chain _ ->
    (* its value is what a test of it says *)
    let c = cond st x in
    let t = new_int st in
    emit st (F.TIf (c, F.TInt0 (t, const 1), F.TInt0 (t, const 0)));
    if is_num x.ty then Num (F.XVar t) else any st x.ty
  | Index (l, i) -> (
    let vl = ev st l in
    let vi = ev st i in
    match l.ty with
    | t when Relations.indexable t -> indexed st l vl vi; item st l.ty x.ty
    | TDict (k, _) -> if not (Touches.plain k) then havoc st; any st x.ty
    | TTuple _ -> (match (vl, vi) with
        | Tup vs, Num (F.XConst n) when Z.is_int_big_int n && Z.int_of_big_int n >= 0 && Z.int_of_big_int n < List.length vs -> List.nth vs (Z.int_of_big_int n)
        | _ -> any st x.ty)
    | _ -> havoc st; any st x.ty)
  | ListLit xs -> List.iter (fun y -> ignore (ev st y)) xs; made st x.ty (Some (const (List.length xs)))
  | TupleLit xs -> Tup (List.map (ev st) xs)
  | Pack items ->
    List.iter (fun (y, _) -> ignore (ev st y)) items;
    made st x.ty (if List.exists snd items then None else Some (const (List.length items)))
  | Int n when is_num x.ty -> Num (F.XConst (match x.ty with TFixed U64 when Int64.compare n 0L < 0 -> Z.add_big_int (Z.big_int_of_int64 n) (big 64) | _ -> Z.big_int_of_int64 n))
  | Comp (b, v) ->
    let copies = st.copies in
    block st b;
    st.copies <- copies;
    ev_ st { e = Local v; ty = x.ty; loc = x.loc }
  | Call (c, xs, order) -> call st x c xs order
  | Truth y -> ignore (ev st y); changes st (Touches.truth y.ty); any st x.ty
  | Format ps ->
    List.iter (function
        | FValue y | FFixed (y, _) -> ignore (ev st y); if not (Touches.plain y.ty) then havoc st
        | FLit _ -> ()) ps;
    any st x.ty
  | Operator (_, _, m, _, _) -> List.iter (fun y -> ignore (ev st y)) (children x); call_meth st m; any st x.ty
  | CallValue _ -> List.iter (fun y -> ignore (ev st y)) (children x); havoc st; any st x.ty
  | _ -> List.iter (fun y -> ignore (ev st y)) (children x); any st x.ty

and call st (x : expr) c (xs : expr list) order : value =
  let arr = Array.of_list xs in
  let vals = Array.make (Array.length arr) Other in
  let given = List.sort_uniq compare order in
  List.iter (fun i -> if i < Array.length arr then vals.(i) <- ev st arr.(i)) order;
  Array.iteri (fun i y -> if not (List.mem i given) then vals.(i) <- ev st y) arr;
  let value i = if i < Array.length vals then vals.(i) else Other in
  let any () = any st x.ty in
  match c with
  | Builtin b -> (
    let name = match b.info.bcall with CFunc n | CMethod n -> n | CForm -> "" in
    let eff = Touches.builtin b xs in
    let recv = Array.length arr > 0 && match arr.(0).ty with TList _ | TByteArray -> true | _ -> false in
    let keyed = Array.length arr > 0 && match arr.(0).ty with TDict _ | TSet _ -> true | _ -> false in
    (* the object of the first argument grows by [a] at least and [b] at most *)
    let resize a b = match value 0 with Ref r when not eff.all -> emit st (F.TLen (r, a, b)) | _ -> havoc st in
    let same i = made st x.ty (length st (value i)) in
    let part i = match length st (value i) with
      | Some n -> let m = a_length st in emit st (F.TIf (F.DCmp (F.CLe, m, n), F.TSkip, F.TExit F.XRaise0)); made st x.ty (Some m)
      | None -> made st x.ty None in
    let missing i = match arr.(i).e with None_ -> true | Int k -> k = Int64.max_int | _ -> false in
    match (b.bk, name) with
    | Len, _ when Array.length arr = 1 -> (
      match (arr.(0).ty, value 0) with
      | TTuple ts, _ -> Num (const (List.length ts))
      | _, v ->
        changes st eff;
        let n = match length st v with Some n -> n | None -> a_length st in
        (* one that an int of 32 bits does not hold is an OverflowError (docs/design/int-size.md) *)
        (if Syntax.Int_mode.narrow () then unless st (F.DCmp (F.CLe, n, F.XConst (Z.big_int_of_int64 (Syntax.Int_mode.max_value ())))));
        Num n)
    | AssertFail, _ -> emit st (F.TExit F.XRaise0); Other
    | Append, _ -> resize (const 1) (const 1); Other
    | Runtime, ("append" | "insert") when recv -> resize (const 1) (const 1); Other
    | Runtime, "pop" when recv ->
      if Array.length arr = 1 && Relations.nonempty arr.(0) then
        claim st Filled arr.(0) (match length st (value 0) with Some n -> [ F.ClLe (const (if !ends = Low_by_one then 2 else 1), n) ] | None -> []);
      resize (const (-1)) (const (-1));
      if arr.(0).ty = TByteArray then bounded st (Some 0) (Some 255) else any ()
    | (DelItem, _ | Runtime, "remove") when recv -> resize (const (-1)) (const (-1)); any ()
    | Runtime, "extend" when recv -> (
      match length st (value 1) with
      | Some n -> resize n n
      | None -> resize (const 0) (const maxlen));
      Other
    | Runtime, "clear" when recv || keyed ->
      (match length st (value 0) with Some n -> let m = F.XUn (F.UNeg, n) in resize m m | None -> havoc st); Other
    | Runtime, ("reverse" | "sort") when recv && not eff.all -> Other
    | (DictSet, _ | Runtime, ("setdefault" | "add")) when keyed -> resize (const 0) (const 1); any ()
    | (DelItem, _ | Runtime, ("pop" | "pop_or_none" | "remove" | "discard")) when keyed -> resize (const (-1)) (const 0); any ()
    | _ when b.info.writes_receiver && not eff.all ->
      (match value 0 with Ref r -> emit st (F.TLen (r, const (-maxlen), const maxlen)) | _ -> havoc st);
      any ()
    | _ when eff.all -> havoc st; any ()
    | Runtime, ("copy" | "to_list" | "snakehead::sorted" | "snakehead::to_tuple" | "snakehead::list_as_floats" | "chars") | Sorted, _
      when (match value 0 with Ref _ | Sized _ -> true | _ -> false) && (what arr.(0).ty = WRef || what arr.(0).ty = WSized) && (match arr.(0).ty with TDict _ -> false | _ -> true) -> same 0
    | (StrSlice | Runtime), "slice" when Array.length arr = 3 -> (
      (* xs[a:b]: b - a where 0 <= a <= b <= len(xs); each end moved inside, a missing one an end *)
      match length st (value 0) with
      | None -> part 0
      | Some n -> (
        let from = match (arr.(1).e, value 1) with None_, _ -> Some (const 0) | _, Num a -> Some a | _ -> None in
        let upto = if missing 2 then Some n else match value 2 with Num b -> Some b | _ -> None in
        match (from, upto) with
        | Some a, Some b ->
          (* an end below 0 counts from the end: any length then *)
          let m = a_length st in
          let t = new_int st in
          Hashtbl.replace st.slots.ints_named t ();
          let b' = F.XOp (F.OMin, b, n) in
          emit st (F.TIf (F.DAnd (F.DCmp (F.CLe, const 0, a), F.DCmp (F.CLe, const 0, b)),
                          F.TInt0 (t, F.XOp (F.OMax, F.XOp (F.OSub, b', a), const 0)),
                          F.TIf (F.DCmp (F.CLe, m, n), F.TInt0 (t, m), F.TExit F.XRaise0)));
          made st x.ty (Some (F.XVar t))
        | _ -> part 0))
    | (StrSlice | Runtime), "slice" -> part 0
    | Runtime, ("split" | "rsplit") when Array.length arr >= 2 && (match arr.(1).ty with TStr | TBytes | TByteArray -> true | _ -> false) ->
      let m = atom st (F.XAny (Some Z.unit_big_int, Some (z maxlen))) in
      made st x.ty (Some m)
    | Runtime, "snakehead::Int" when Array.length arr = 1 -> (match value 0 with Num e -> Num e | _ -> any ())
    | WrapFixed _, _ when Array.length arr = 1 && is_num x.ty -> (match value 0 with Num e -> Num (atom st (fit x.ty e)) | _ -> any ())
    | Runtime, ("snakehead::min_of<snakehead::Int>" | "snakehead::max_of<snakehead::Int>") when Array.length arr = 2 -> (
      match (value 0, value 1) with
      | Num a, Num b -> Num (atom st (F.XOp ((if name = "snakehead::min_of<snakehead::Int>" then F.OMin else F.OMax), a, b)))
      | _ -> any ())
    | Runtime, "snakehead::abs_int" when Array.length arr = 1 -> (match value 0 with Num a -> Num (atom st (fit x.ty (F.XUn (F.UAbs, a)))) | _ -> any ())
    | Ord, _ -> bounded st (Some 0) (Some 0x10FFFF)
    | RangeLast, _ when Array.length arr = 3 -> (
      match (value 1, Types.const_value arr.(2)) with
      | Num b, Some 1L -> Num (atom st (F.XOp (F.OSub, b, const 1)))
      | _ -> any ())
    | DivMod TInt, _ -> (
      match (value 0, value 1) with
      | Num a, Num b -> Tup [ arith st TInt A.FloorDiv (Some a) (Some b); arith st TInt A.Mod (Some a) (Some b) ]
      | _ -> any ())
    | _ ->
      changes st eff;
      (match Relations.result_bounds b xs with
       | Some (lo, hi) when x.ty = TInt -> bounded st (Some lo) hi
       | _ -> any ()))
  | Func f | Generic (f, _) -> call_func st f; any ()
  | Method m -> call_meth st m; any ()
  | GenericMethod (m, _) | Super m -> call_meth ~virt:false st m; any ()
  | Ctor (c, _) ->
    if List.exists (fun (k : cls) -> k.chost <> None) (generic_of c :: strict_ancestors (generic_of c)) then havoc st
    else begin
      Option.iter (call_meth ~virt:false st) (ctor_meth c);
      (* what makes the fields no argument gives *)
      let rec factories (c : cls) =
        List.iter (fun (f : field) -> Option.iter (fun y -> ignore (ev st y)) f.fopts.ffactory_x) (generic_of c).fields;
        Option.iter factories (generic_of c).base in
      factories c
    end;
    any ()

(* -- tests *)

and cond st (c : expr) : F.rcnd =
  let test k = let s, c = apart st k in if s = F.TSkip then c else F.DDo (s, c) in
  match c.e with
  | Bool b -> F.DCmp (F.CEq, const (if b then 1 else 0), const 1)
  | Compare (op, a, b) -> test (fun () -> let va = ev st a in let vb = ev st b in compared st op a va b vb)
  | Chain (x :: xs, ops) ->
    (* each operand once *)
    let rec go a va xs ops = match (xs, ops) with
      | [ b ], op :: _ -> test (fun () -> let vb = ev st b in compared st op a va b vb)
      | b :: xs, op :: ops ->
        let vb = ref Other in
        let first = test (fun () -> vb := ev st b; compared st op a va b !vb) in
        F.DAnd (first, go b !vb xs ops)
      | _ -> F.DAny in
    test (fun () -> let vx = ev st x in go x vx xs ops)
  | And xs -> (match List.map (cond st) xs with [] -> F.DAny | c :: r -> List.fold_left (fun a b -> F.DAnd (a, b)) c r)
  | Or xs -> (match List.map (cond st) xs with [] -> F.DAny | c :: r -> List.fold_left (fun a b -> F.DOr (a, b)) c r)
  | Not y -> F.DNot (cond st y)
  | Truth y -> test (fun () ->
      let v = ev st y in
      changes st (Touches.truth y.ty);
      match (v, what y.ty) with
      | Num e, WNum -> F.DCmp (F.CNe, e, const 0)
      | (Ref _ | Sized _), (WRef | WSized) when (match y.ty with TOptional _ -> false | _ -> true) ->
        F.DCmp (F.CGt, Option.get (length st v), const 0)
      | _ -> F.DAny)
  | _ -> test (fun () -> match ev st c with Num e when is_num c.ty -> F.DCmp (F.CNe, e, const 0) | _ -> F.DAny)

and compared st op (a : expr) va (b : expr) vb : F.rcnd =
  match (Range_bridge.cmp op, va, vb) with
  | Some o, Num x, Num y -> F.DCmp (o, x, y)
  | _ ->
    (match op with A.Is | A.IsNot -> () | _ -> if not (Touches.plain a.ty && Touches.plain b.ty) then havoc st);
    F.DAny

(* -- statements *)

and bind st (v : var) (x : value) =
  if followed v then
    match (what v.vty, x) with
    | WNum, Num e -> emit st (F.TInt0 (int_slot st v, e))
    | WSized, Sized e -> emit st (F.TInt0 (int_slot st v, e))
    | WRef, Ref r -> emit st (F.TRef (ref_slot st v, F.FromLocal r))
    | WNum, _ -> (match any st v.vty with Num e -> emit st (F.TInt0 (int_slot st v, e)) | _ -> ())
    | WSized, _ -> emit st (F.TInt0 (int_slot st v, F.XAny (Some Z.zero_big_int, Some (z maxlen))))
    | WRef, _ -> emit st (F.TRef (ref_slot st v, F.FromAny))
    | WNone, _ -> ()

and block st (b : stmt list) = List.iter (stmt st) b
and body st (b : stmt list) = fst (apart st (fun () -> block st b))

(* an assignment inside an expression of the statement *)
and assigns (s : stmt) =
  List.exists (exists_expr (fun x -> match x.e with
      | Comp (b, _) -> (match List.rev b with { s = Assign _; _ } :: _ -> true | _ -> false)
      | _ -> false)) (stmt_exprs s)

(* the value of `old op= x`, a number *)
and augmented st (s : stmt) (t : ty) op (old : value) (x : expr) (vx : value) =
  operand st op x vx;
  let there = Hashtbl.find_opt Relations.aug_bounds s.id in
  let at which (e : F.rexp) b = bound_claims st (Range_bridge.Of_aug (s.id, which)) x e b in
  match (old, vx) with
  | Num a, Num b when not (match t with TFixed _ -> divides op && x.ty <> t | _ -> false) ->
    Option.iter (fun (b, _) -> at `Old a b) there;
    let r = arith st t op (Some a) (Some b) in
    (match (r, there) with Num r, Some (_, b) -> at `New r b | _ -> ());
    r
  | _ -> any st t

and stmt st (s : stmt) =
  st.copies <- assigns s;
  match s.s with
  | Assign (v, x) -> bind st v (ev st x)
  | AugLocal (v, op, x) -> (
    let old = ev st { e = Local v; ty = v.vty; loc = s.sloc } in
    let vx = ev st x in
    match what v.vty with
    | WNum -> bind st v (augmented st s v.vty op old x vx)
    | WRef -> (
      match (op, v.vty, old) with
      | _, (TList _ | TByteArray), Ref r -> (
        match (op, length st vx) with
        | A.Add, Some n when followed v -> emit st (F.TLen (r, n, n))
        | _ -> emit st (F.TLen (r, const (-maxlen), const maxlen)))
      | _ -> havoc st; bind st v Other)
    | WSized -> (
      match (op, old, length st vx) with
      | A.Add, Sized a, Some b when Touches.plain v.vty -> bind st v (Sized (F.XOp (F.OAdd, a, b)))
      | _ -> havoc st; bind st v Other)
    | WNone -> if not (Touches.plain v.vty) then havoc st)
  | SetField (o, c, f, x) ->
    ignore (ev st x);
    ignore (ev st o);
    changes st (Touches.store_field c f)
  | AugField (o, c, f, op, x) ->
    ignore (ev st o);
    let ty = match o.ty with TClass k -> Types.member_ty k f.fty | _ -> f.fty in
    let old = any st ty in
    let vx = ev st x in
    if is_num ty then ignore (augmented st s ty op old x vx) else begin operand st op x vx; havoc st end;
    changes st (Touches.store_field c f)
  | SetIndex (l, i, x) -> (
    ignore (ev st x);
    let vl = ev st l in
    let vi = ev st i in
    match (l.ty, vl) with
    | (TList _ | TByteArray), _ -> indexed st l vl vi
    | TArray _, _ -> ()
    | TDict (k, _), Ref r when Touches.plain k -> emit st (F.TLen (r, const 0, const 1))
    | _ -> havoc st)
  | AugIndex (l, i, op, x) -> (
    let vl = ev st l in
    let vi = ev st i in
    let list = Relations.indexable l.ty in
    if list then indexed st l vl vi;
    let vx = ev st x in
    operand st op x vx;
    if list then indexed st l vl vi;
    match l.ty with
    | TList t when is_num t || t = TFloat || t = TStr -> ()
    | TByteArray | TArray _ -> ()
    | _ -> havoc st)
  | Unpack (vs, x) -> (
    match ev st x with
    | Tup xs when List.compare_lengths xs vs = 0 ->
      (* every item has its value before a target is stored *)
      let copy = function
        | Num (F.XVar _ as e) -> let t = new_int st in emit st (F.TInt0 (t, e)); Num (F.XVar t)
        | Sized (F.XVar _ as e) -> let t = new_int st in emit st (F.TInt0 (t, e)); Sized (F.XVar t)
        | Ref r -> let t = new_ref st in emit st (F.TRef (t, F.FromLocal r)); Ref t
        | v -> v in
      List.iter2 (bind st) vs (List.map copy xs)
    | v ->
      (match v with
       | Ref _ | Sized _ when Relations.indexable x.ty ->
         (* as many items as names, or it raised *)
         emit st (F.TIf (F.DCmp (F.CEq, Option.get (length st v), const (List.length vs)), F.TSkip, F.TExit F.XRaise0))
       | _ -> (match x.ty with TTuple _ -> () | _ -> havoc st));
      List.iter (fun v -> bind st v Other) vs)
  | ExprStmt x -> ignore (ev st x)
  | If (c, a, b) ->
    let c = cond st c in
    let a = body st a in
    let b = body st b in
    emit st (F.TIf (c, a, b))
  | While (c, b) ->
    let c = cond st c in
    let b = body st b in
    emit st (F.TLoop (c, b))
  | ForRange (v, a, b, k, bd) ->
    let k' = F.XConst (Z.big_int_of_int64 k) in
    let start = match num st a with Some e -> e | None -> atom st (F.XAny (None, None)) in
    let start = keep st start in
    let stop = match num st b with Some e -> e | None -> atom st (F.XAny (None, None)) in
    let stop = keep st stop in
    (* at pass t the value is start + k*t *)
    let t = new_int st in
    Hashtbl.replace st.slots.ints_named t ();
    emit st (F.TInt0 (t, const 0));
    let at = F.XOp (F.OAdd, start, F.XOp (F.OMul, k', F.XVar t)) in
    let inside = fst (apart st (fun () ->
        bind st v (Num at);
        emit st (F.TInt0 (t, F.XOp (F.OAdd, F.XVar t, const 1)));
        block st bd)) in
    emit st (F.TLoop (F.DCmp ((if Int64.compare k 0L > 0 then F.CLt else F.CGt), at, stop), inside))
  | ForList (v, xs, bd) -> (
    let vx = ev st xs in
    let pass = new_int st in
    let next () = emit st (F.TInt0 (pass, F.XOp (F.OAdd, F.XVar pass, const 1))) in
    let loop c =
      Hashtbl.replace st.slots.ints_named pass ();
      emit st (F.TInt0 (pass, const 0));
      emit st (F.TLoop (c, fst (apart st (fun () -> next (); bind st v (item st xs.ty v.vty); block st bd)))) in
    match vx with
    | Ref r when (match xs.ty with TList _ | TByteArray -> true | _ -> false) ->
      (* the list is the one it was at the start; its length is read at each step *)
      let l = new_ref st in
      Hashtbl.replace st.slots.refs_named l ();
      emit st (F.TRef (l, F.FromLocal r));
      loop (F.DCmp (F.CLt, F.XVar pass, F.XLen l))
    | Sized n -> let n = keep st n in loop (F.DCmp (F.CLt, F.XVar pass, n))
    | _ ->
      (match element_plain xs.ty with true -> () | false -> havoc st);
      loop F.DAny)
  | ForIter (v, g, bd) ->
    ignore (ev st g);
    let inside = fst (apart st (fun () -> havoc st; bind st v Other; block st bd)) in
    emit st (F.TLoop (F.DDo (F.THavoc, F.DAny), inside))
  | Return x -> Option.iter (fun x -> ignore (ev st x)) x; emit st (F.TExit F.XReturn)
  | Raise (x, _) -> Option.iter (fun x -> ignore (ev st x)) x; emit st (F.TExit F.XRaise0)
  | Break -> emit st (F.TExit F.XBreak)
  | Continue -> emit st (F.TExit F.XContinue)
  | Pass | SuperInit -> ()
  | Try (b, hs, o, f) ->
    let b = body st b in
    let h = List.fold_right (fun (h : handler) rest ->
        let mine = fst (apart st (fun () -> Option.iter (fun v -> bind st v Other) h.hvar; block st h.hbody)) in
        F.TIf (F.DAny, mine, rest)) hs (F.TExit F.XRaise0) in
    let o = body st o in
    let f = body st f in
    emit st (F.TTry (b, h, o, f))
  | With (m, v, enter, exit, b) ->
    ignore (ev st m);
    call_meth st enter;
    Option.iter (fun v -> bind st v Other) v;
    let b = body st b in
    (* its __exit__ runs on every way out, and may end an exception there *)
    let left = fst (apart st (fun () -> call_meth st exit)) in
    emit st (F.TTry (b, F.TIf (F.DAny, F.TSkip, F.TExit F.XRaise0), F.TSkip, left))
  | Yield (x, v) | YieldFrom (x, v) | Await (x, v) ->
    ignore (ev st x);
    suspended st;
    Option.iter (fun v -> bind st v Other) v
  | BaseInit (m, xs, _) ->
    List.iter (fun x -> ignore (ev st x)) xs;
    if is_dinit m then Option.iter (call_meth st) (find_method m.mcls "__post_init__") else call_meth ~virt:false st m

(* the module's own statements may run meanwhile *)
and suspended st =
  havoc st;
  List.iter (fun v -> bind st v Other) st.globals

(* a slot of its own for a value a loop's body must not change *)
and keep st (e : F.rexp) = match e with F.XConst _ -> e | _ -> let t = new_int st in emit st (F.TInt0 (t, e)); F.XVar t

(* a loop over it runs no code of the program *)
and element_plain (t : ty) = match t with
  | TList _ | TSet _ | TFrozenSet _ | TTupleOf _ | TTuple _ | TDict _ | TDictView _ | TStr | TBytes | TByteArray | TArray _ -> true
  | _ -> false

(* -- a function, a program *)

type verdict = { claims : (said * bool) list }

let rounds = 12

(* a function as the walk reads it; its claims, numbered from [first] on *)
let stated ~first ~(params : param list) (b : stmt list) =
  let slots = { Oracle.ints_named = Hashtbl.create 16; refs_named = Hashtbl.create 16 } in
  let st = { slots; ints = Hashtbl.create 16; refs = Hashtbl.create 16; nints = 0; nrefs = 0; out = []; claims = []; nclaims = first; globals = List.filter (fun (v : var) -> v.vglobal <> None) (Relations.mentioned b); copies = false } in
  List.iter (fun (p : param) -> bind st p.pvar Other) params;
  block st b;
  (slots, seq st.out, List.mapi (fun i c -> (first + i, c)) (List.rev st.claims))

(* the functions that change no length, by the calls between them: all, but for those that may, until no more is found
   (the walk's [closed] checks it) *)
(* The control: each said to be one, which the walk refuses where one is not *)
let keep_all = ref false

let keepers (bodies : F.rstm array) =
  let keeps = Array.make (Array.length bodies) true in
  let rec go () =
    let again = ref false in
    Array.iteri (fun i b -> if keeps.(i) && (F.changed (fun j -> j < Array.length keeps && keeps.(j)) b).clens then begin keeps.(i) <- false; again := true end) bodies;
    if !again then go () in
  if not !keep_all then go ();
  keeps

let check (p : program) : (string * verdict) list * bool =
  let bodies = Array.of_list (Range_bridge.bodies p) in
  Hashtbl.reset bodies_of;
  Array.iteri (fun i (key, _, _, _) -> Hashtbl.replace bodies_of key (i :: Option.value (Hashtbl.find_opt bodies_of key) ~default:[])) bodies;
  let first = ref 0 in
  let all = Array.map (fun (_, _, params, b) -> let (_, _, cs) as f = stated ~first:!first ~params b in first := !first + List.length cs; f) bodies in
  let stms = Array.map (fun (_, s, _) -> s) all in
  let keeps = keepers stms in
  let oracle i = let slots, _, _ = all.(i) in Oracle.make (fun j -> keeps.(j)) slots in
  let failed = Hashtbl.create 64 in
  let known = F.program_unproven (Array.to_list stms) (Array.to_list keeps) oracle rounds in
  Option.iter (List.iter (fun n -> Hashtbl.replace failed n ())) known;
  (List.filter_map Fun.id (Array.to_list (Array.mapi (fun i (_, name, _, _) ->
      match all.(i) with
      | _, _, [] -> None
      | _, _, cs -> Some (name, { claims = List.map (fun (n, c) -> (c, known <> None && not (Hashtbl.mem failed n))) cs })) bodies)), known <> None)

(* The walk's answers, for the other checks of the program (Range_bridge.proven): of each place that rests on relations between
   values, whether every claim about it is proven *)
let prove (p : program) =
  let exprs : bool Relations.Phys.t = Relations.Phys.create 64 and places : bool Relations.Phys.t = Relations.Phys.create 64 and augs = Hashtbl.create 16 in
  let all find replace k ok = replace k (ok && Option.value (find k) ~default:true) in
  if !Relations.alone then
    List.iter (fun (_, v) -> List.iter (fun ((c : said), ok) ->
        match c.about with
        | Range_bridge.Of_place x -> all (Relations.Phys.find_opt places) (Relations.Phys.replace places) x ok
        | Of_expr x -> all (Relations.Phys.find_opt exprs) (Relations.Phys.replace exprs) x ok
        | Of_aug (id, which) -> all (Hashtbl.find_opt augs) (Hashtbl.replace augs) (id, which) ok) v.claims) (fst (check p));
  Range_bridge.proven := (function
    | Range_bridge.Of_place x -> Relations.Phys.find_opt places x = Some true
    | Of_expr x -> Relations.Phys.find_opt exprs x = Some true
    | Of_aug (id, which) -> Hashtbl.find_opt augs (id, which) = Some true)

let one = function Index -> "index" | Divisor -> "divisor" | Count -> "shift count" | Filled -> "pop()" | Bound -> "bound" | Extra -> "index with a check"

let kind_name = function Index -> "indexes" | Divisor -> "divisors" | Count -> "shift counts" | Filled -> "pop()s" | Bound -> "bounds" | Extra -> "indexes with a check"

(* The claims of the program, and how many of them the walk proves; then each it does not. In the controls, each it does:
   of an index the compiler left checked ([extras]), or of a claim made narrower ([ends]; a divisor that is not 0 has no end) *)
let report (p : program) : string list =
  if not !Relations.alone then [ "relations: a program with threads is not checked" ]
  else
    let vs, closed = check p in
    let control = !extras || !ends <> Both in
    let of_control (c : said) = if !extras then c.kind = Extra else if !ends = Both then true else match c.kind with
        | Divisor -> false
        | Count | Filled -> !ends = Low_by_one
        | Index | Bound | Extra -> true in
    let vs = List.map (fun (n, v) -> (n, { claims = List.filter (fun (c, _) -> of_control c) v.claims })) vs in
    let count k ok = List.fold_left (fun n (_, v) -> n + List.length (List.filter (fun (c, o) -> c.kind = k && (o || not ok)) v.claims)) 0 vs in
    (if closed then [] else [ "relations: a function said to leave every length as it was may change one: nothing is proven" ])
    @ List.filter_map (fun k -> let n = count k false in if n = 0 then None else Some (Printf.sprintf "relations: %s: %d of %d proven" (kind_name k) (count k true) n)) [ Index; Divisor; Count; Filled; Bound; Extra ]
    @ List.concat_map (fun (n, v) -> List.filter_map (fun (c, o) ->
        if o <> control then None
        else Some (Printf.sprintf "%s:%d:%d: %sproven: %s%s" n c.at.line c.at.col (if o then "" else "not ") (one c.kind) (if c.text = "" then "" else " " ^ c.text))) v.claims) vs
