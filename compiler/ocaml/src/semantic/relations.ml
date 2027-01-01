(* SPDX-License-Identifier: MIT *)
(* Relations between the values of a function (docs/design/relations.md): a walk over the HIR
   that numbers values, keeps linear inequalities between them (Linear), and asks the prover
   whether an index is inside its container, a divisor is not 0, a shift's count is not
   negative, a list popped is not empty; and which constant bounds an int operation has. The
   answers are kept by the expression they are about, for the passes after it: Effects (what may
   raise), Ranges (what is a machine integer) and the lowering (which index is unchecked).

   It runs before all of them (Passes.analyse), on each function alone; of the others it reads
   what a call may change (Touches). Whatever has no answer here is not proven. *)

open Hir
module A = Syntax.Ast
module L = Linear
module C = Certificates
module IMap = Map.Make (Int)
module FMap = Map.Make (struct
    type t = int * string
    let compare (a, x) (b, y) = if a <> b then Int.compare a b else String.compare x y
  end)
module EMap = Map.Make (struct
    type t = int * L.term
    let compare (a, x) (b, y) = if a <> b then Int.compare a b else L.compare x y
  end)
module TSet = Set.Make (struct type t = L.term let compare = L.compare end)

(* Whether no other thread may change an object of the program (SPEC.md 5.3 T7). Without it a
   length, a field or an element is a value only of an object no other code has, or that cannot
   change. False until [program] has seen every module of the program, so that whatever is asked
   before, or of a program nobody looked at, is answered for one with threads. Lifetime: one
   program. *)
let alone = ref false

(* -X no-relations: nothing is proven here, for the comparison of Effects with a port of it that has
   no prover (tests/selfhost_test.py). Lifetime: the process. *)
let off = ref false

(* Whether the standard library's functions are proven too: false where no C++ is written and no report asked for (Passes.analyse,
   which sets it again where an error could rest on such a proof). Lifetime: the process. *)
let standard = ref true

(* The host said that threads of its own run the program's code: threads = true in [host], the
   option -X host-threads, or the program's HIR read back. Lifetime: the process. *)
let host_threads = ref false

(* A program that has a module threads are started with. The driver need not say so: importing
   it is enough, whichever module does, a standard one too. *)
let starts_threads (p : program) = List.exists (fun (m : module_) -> List.mem m.mod_name [ "threading"; "_thread" ]) p.modules

(* the limits of section 4: candidates of a join or a loop, rounds of a loop; and of a
   function, statements walked and additions made: past those a loop is walked once with no
   candidates, and nothing more is proven *)
let max_candidates = 32
let max_rounds = 6
let max_walked = 4000
let max_spent = 400_000
let max_module = 1_000_000
let max_hyps = 24
let few_hyps = 8

(* the additions the module's functions may still make, and the one being walked. Lifetime: a
   module, a function (walk) *)
let left = ref max_module
let budget = ref max_spent

(* -- what holds where a function starts (Entry_facts) -------------------------------------------------- *)

(* The bounds of a parameter, and how long the lists are at least that a parameter or a field of `self` has when the function is
   called: [starts] by the function's key. Known once the whole program was looked at, and nothing before that. Lifetime: one program *)
type held = Parameter of int  (** by the variable's id *) | Own of string  (** a field of `self` *)
let start_ints : (var -> (int option * int option) option) ref = ref (fun _ -> None)
let starts : (string, (held * ty * int) list) Hashtbl.t = Hashtbl.create 16

let forget_starts () = start_ints := (fun _ -> None); Hashtbl.reset starts

(* For the pass that finds them: what a call of [callee] is asked about, its arguments and the fields of its receiver; and what is
   told of each call met, with the least length of the list that an argument, or a field of an argument, is *)
let asked_of_call : (callee -> expr list -> expr list * string list) ref = ref (fun _ _ -> ([], []))
let on_call : (expr -> callee -> length:(int -> string option -> int) -> unit) option ref = ref None

(* -- values and states ------------------------------------------------------------------ *)

type value =
  | Num of L.term  (** an int, a bool or a fixed-width integer *)
  | Obj of int  (** an object, by number: a container or an instance *)
  | Tup of value list
  | Unknown

(* term >= 0; [stamp]: the last question it was taken for (hypotheses) *)
type fact = { t : L.term; mutable stamp : int }

let rec same a b =
  a == b
  || match (a, b) with
  | Num x, Num y -> L.equal x y
  | Obj o, Obj p -> o = p
  | Tup xs, Tup ys -> List.compare_lengths xs ys = 0 && List.for_all2 same xs ys
  | Unknown, Unknown -> true
  | _ -> false

type atom_info = {
  aname : string;
  since : string option;  (** what made it a new value: "line 7 calls f" *)
  lo : int option;
  hi : int option;  (** its type's bounds, always true *)
  mutable defs : fact list;  (** what defines it (a quotient's), always true *)
  reached : int array;  (** the last question it was met in, with a factor below 0 and above *)
}

(* [fresh]: made in this function, so no object numbered before it is the same one; [owned]:
   and never let out of it (owned_vars); [fixed]: the length of one that cannot change (a str),
   once it was asked for *)
type obj_info = { oty : ty; oname : string; fresh : bool; mutable owned : bool; mutable fixed : L.term option }

type state = {
  vars : value IMap.t;  (** each local's value *)
  lens : L.term IMap.t;  (** the length now of each object that can change, where it was asked for *)
  fields : value FMap.t;  (** the fields read or stored, by object and name *)
  elems : value EMap.t;  (** the elements read or stored, by object and index *)
  facts : fact IMap.t;  (** each fact (term >= 0), by a number of its own *)
  about : fact list IMap.t;  (** the same facts by the atoms they are about *)
}

let empty_state = { vars = IMap.empty; lens = IMap.empty; fields = FMap.empty; elems = EMap.empty; facts = IMap.empty; about = IMap.empty }

(* a binding of a state: a local's value, an object's length, a field *)
type slot = Var of int | Len of int | Fld of (int * string)

(* a loop being walked: the states at its breaks and its continues *)
type frame = { mutable breaks : state list; mutable conts : state list }

(* -- the answers -------------------------------------------------------------------------- *)

(* An index: inside the container from its start ([Inside]: 0 <= i < len), or from either end
   ([Safe]: -len <= i < len, which wraps and does not raise), or not proven, with what is not. *)
type verdict = Inside | Safe | Kept of string

module Phys = Hashtbl.Make (struct
    type t = expr
    let equal = ( == )
    let hash (x : expr) = Hashtbl.hash x.loc
  end)

(* Lifetime of these tables: one program (program). An expression met more than once keeps the
   weakest answer. *)
let indexes : verdict Phys.t = Phys.create 256   (* by the container operand of the index *)
let nonzeros : bool Phys.t = Phys.create 64   (* by the divisor *)
let counts : bool Phys.t = Phys.create 64   (* by the shift's count *)
let filled : bool Phys.t = Phys.create 64   (* by the receiver of pop() *)
let expr_bounds : (int option * int option) Phys.t = Phys.create 256
let aug_bounds : (int, (int option * int option) * (int option * int option)) Hashtbl.t = Hashtbl.create 64

(* The expressions whose range Ranges cut by their bounds above, and the augmented assignments: of the
   local's old value, and of the result *)
let narrowed : unit Phys.t = Phys.create 64
let narrowed_aug : (int * [ `Old | `New ], unit) Hashtbl.t = Hashtbl.create 64

(* For -X certificates: a number for each operation answered, by which its proofs name it. Lifetime: one
   program (program), as the tables above. *)
let nodes : int Phys.t = Phys.create 64
let nodes_aug : (int * [ `Old | `New ], int) Hashtbl.t = Hashtbl.create 64
let next_node () = Phys.length nodes + Hashtbl.length nodes_aug
let node (x : expr) = match Phys.find_opt nodes x with Some n -> n | None -> let n = next_node () in Phys.replace nodes x n; n
let node_aug k = match Hashtbl.find_opt nodes_aug k with Some n -> n | None -> let n = next_node () in Hashtbl.replace nodes_aug k n; n

(* one proof, for --report=relations: whether its answer stands (an operation asked about twice keeps
   the weaker one), its line, the function, the goal, the facts used, the factors *)
type proof = { still : unit -> bool; pline : int; pcol : int; pfunc : string; pgoal : string; pfacts : string list; psteps : L.step list }

let keep_proofs = ref false
let proofs : (string * proof) list ref = ref []

let not_analysed = "the code is not reached, or past the limits of the analysis"
let index (l : expr) = Option.value (Phys.find_opt indexes l) ~default:(Kept not_analysed)
let rec nonzero (x : expr) =
  Phys.find_opt nonzeros x = Some true || match x.e with ToFloat y | Widen y -> nonzero y | _ -> false
let nonnegative (x : expr) = Phys.find_opt counts x = Some true
let nonempty (x : expr) = Phys.find_opt filled x = Some true

(* Every answer about a body as one digest: what its lowering reads of this module, directly or
   through Effects and Ranges *)
let answers (body : stmt list) =
  let b = Buffer.create 256 in
  let bounds (lo, hi) =
    let one = function Some n -> string_of_int n | None -> "" in
    Buffer.add_string b (one lo ^ ":" ^ one hi ^ ",") in
  let yes t c x = match Phys.find_opt t x with Some true -> Buffer.add_char b c | Some false -> Buffer.add_char b '-' | None -> () in
  let expr (x : expr) =
    Buffer.add_char b '.';
    (match Phys.find_opt indexes x with
     | Some Inside -> Buffer.add_char b 'i' | Some Safe -> Buffer.add_char b 's' | Some (Kept _) -> Buffer.add_char b 'k' | None -> ());
    yes nonzeros 'z' x;
    yes counts 'c' x;
    yes filled 'f' x;
    Option.iter bounds (Phys.find_opt expr_bounds x) in
  List.iter (iter_stmt (fun (s : stmt) ->
      Option.iter (fun (p, q) -> bounds p; bounds q) (Hashtbl.find_opt aug_bounds s.id);
      List.iter (iter_expr expr) (stmt_exprs s))) body;
  Digest.to_hex (Digest.string (Buffer.contents b))

(* -- a function being walked ----------------------------------------------------------------- *)

type fn = {
  name : string;
  text : loc -> string;
  mutable next : int;
  atoms : (int, atom_info) Hashtbl.t;
  objs : (int, obj_info) Hashtbl.t;
  unset : (int, unit) Hashtbl.t;  (** the atoms of locals not assigned yet: nothing is guessed of them *)
  owned : (int, unit) Hashtbl.t;  (** the locals of owned_vars *)
  asked_vars : (int, unit) Hashtbl.t;  (** the locals some question depends on (asked_about) *)
  asked_fields : (string, unit) Hashtbl.t;  (** and the fields, by name *)
  asked_objs : (int, unit) Hashtbl.t;  (** and the objects they held *)
  gone : (int, string) Hashtbl.t;  (** what last ended an object's length, for the messages *)
  pure : (string * L.term * L.term, int) Hashtbl.t;  (** the atoms of operations on values *)
  last : (int, int) Hashtbl.t;  (** where each local is mentioned last, by statement position (uses) *)
  ends : (int, int) Hashtbl.t;  (** where each statement ends, by its id *)
  mutable cur : state;
  mutable live : bool;
  mutable frames : frame list;
  mutable record : bool;
  mutable at : loc;  (** the statement being walked *)
  log : C.func option;  (** the proofs, for -X certificates *)
  mutable walked : int;
}

let fresh_id fn = fn.next <- fn.next + 1; fn.next

(* A name is only shown (messages, certificates). That of a quotient holds its operand's text, whose atoms' names hold
   theirs: in full, each `t += k - t // 7` of a row would double it. *)
let name_bytes = 200
let short_name s =
  if String.length s <= name_bytes then s
  else
    let rec start i = if i > 0 && Char.code s.[i] land 0xC0 = 0x80 then start (i - 1) else i in
    String.sub s 0 (start name_bytes) ^ "..."

let new_atom ?since ?lo ?hi fn aname =
  let a = fresh_id fn and aname = short_name aname in
  Hashtbl.replace fn.atoms a { aname; since; lo; hi; defs = []; reached = [| 0; 0 |] };
  a

let info fn a = Hashtbl.find fn.atoms a
let obj fn o = Hashtbl.find fn.objs o
let atom_name fn a = match Hashtbl.find_opt fn.atoms a with Some i -> i.aname | None -> "?"

(* -- types *)

let is_num (t : ty) =
  match t with TInt | TBool | TLiteral ((TInt | TBool), _) -> true | TFixed f -> not (fixed_is_float f) | _ -> false

let has_len (t : ty) =
  match t with
  | TList _ | TStr | TBytes | TByteArray | TTupleOf _ | TDict _ | TSet _ | TFrozenSet _ -> true
  | _ -> false

(* the containers whose items a proven index reads *)
let indexable (t : ty) = match t with TList _ | TStr | TBytes | TByteArray | TTupleOf _ -> true | _ -> false

(* no container has more items (Ranges.len_bound, which says why) *)
let len_bits = 48
let len_max = 1 lsl len_bits

(* the largest constant of the program that becomes a term's: sums of a few still fit *)
let const_max = 1 lsl 60

(* the bounds a type gives every value of it (one past what a term's constant holds is left out) *)
let type_bounds (t : ty) : int option * int option =
  let p k = 1 lsl k in
  match t with
  | TBool | TLiteral (TBool, _) -> (Some 0, Some 1)
  | TLiteral (TInt, (_ :: _ as ls)) ->
    let vals = List.filter_map (function LInt n when Int64.abs n < Int64.shift_left 1L 60 && n <> Int64.min_int -> Some (Int64.to_int n) | _ -> None) ls in
    if List.length vals = List.length ls then (Some (List.fold_left min max_int vals), Some (List.fold_left max min_int vals)) else (None, None)
  | TFixed f -> (
    match f with
    | I8 -> (Some (-p 7), Some (p 7 - 1)) | I16 -> (Some (-p 15), Some (p 15 - 1)) | I32 -> (Some (-p 31), Some (p 31 - 1))
    | U8 -> (Some 0, Some (p 8 - 1)) | U16 -> (Some 0, Some (p 16 - 1)) | U32 -> (Some 0, Some (p 32 - 1))
    | U64 -> (Some 0, None)
    | I64 | F32 | F64 -> (None, None))
  | TInt when Syntax.Int_mode.narrow () -> (Some (-p 31), Some (p 31 - 1))
  | _ -> (None, None)

(* The bounds inside which an operation of this type gives its mathematical value: none for an
   int of any size; for 64 bits, narrower ones a term can hold. *)
let exact_bounds (t : ty) : (int * int) option =
  let far = L.max_const - 2 in
  match t with
  | TFixed I64 -> Some (-far, far)
  | TFixed U64 -> Some (0, far)
  | TFixed _ -> (match type_bounds t with Some a, Some b -> Some (a, b) | _ -> None)
  | TInt when Syntax.Int_mode.narrow () -> (match type_bounds t with Some a, Some b -> Some (a, b) | _ -> None)
  | TInt when not !Syntax.Int_mode.bigint -> Some (-far, far)
  | _ -> None

(* -- states *)

let place (l : loc) : C.place = { line = l.line; col = l.col }

let with_cur fn st k = let saved = fn.cur in fn.cur <- st; let r = k () in let after = fn.cur in fn.cur <- saved; (r, after)
let state_after fn st k = snd (with_cur fn st (fun () -> k (); true))

let add_fact fn (st : state) (t : L.term) =
  let same = match t.cs with
    | (a, _) :: _ -> List.exists (fun u -> u.t.k <= t.k && L.same_atoms u.t.cs t.cs) (Option.value (IMap.find_opt a st.about) ~default:[])
    | [] -> true in
  if same then st
  else
    let f = { t; stamp = 0 } in
    let id = fresh_id fn in
    Option.iter (fun (log : C.func) -> Hashtbl.replace log.born id { t; place = place fn.at; by_meet = None; by_rule = None }) fn.log;
    { st with facts = IMap.add id f st.facts;
              about = List.fold_left (fun m a -> IMap.update a (fun l -> Some (f :: Option.value l ~default:[])) m) st.about (L.atoms t) }

let about_of facts =
  IMap.fold (fun _ f m -> List.fold_left (fun m a -> IMap.update a (fun l -> Some (f :: Option.value l ~default:[])) m) m (L.atoms f.t)) facts IMap.empty

(* the least value a term can have by its atoms' own bounds *)
let least fn (t : L.term) : int option =
  try
    Some (List.fold_left (fun acc (a, c) ->
        let i = info fn a in
        match (if c > 0 then i.lo else i.hi) with
        | Some b -> (L.plus (L.scale c (L.const b)) acc).k
        | None -> raise Exit) t.k t.cs)
  with Exit | L.Big -> None

let greatest fn t = match L.neg t with exception L.Big -> None | n -> Option.map (fun x -> -x) (least fn n)

(* the questions asked so far, by which the facts and atoms met are marked *)
let question = ref 0

(* The hypotheses of a question that starts from [from] (the negated goal, or a value or its negation): the facts that can cancel an atom of it, or of a fact taken already, nearest first
   (section 4). An atom with a factor above 0 is cancelled only by one below, so a fact is of
   use for an atom in one direction; of an atom's facts, those with fewer atoms come first. [wide]: with the upper bounds of lengths and types, which
   matter only for a question about constant bounds. *)
let hypotheses ?(most = max_hyps) fn (st : state) ~wide (from : L.term list) : L.term list =
  incr question;
  let q = !question in
  let out = ref [] and n = ref 0 in
  let queue = Queue.create () in
  let reach (t : L.term) = List.iter (fun (a, c) ->
      let i = info fn a in
      let k = if c > 0 then 1 else 0 in
      if i.reached.(k) <> q then begin i.reached.(k) <- q; Queue.add (a, i, c > 0) queue end) t.cs in
  let take t = if !n < most then begin incr n; out := t :: !out; reach t end in
  List.iter reach from;
  while !n < most && not (Queue.is_empty queue) do
    let a, i, above = Queue.pop queue in
    let see f =
      if f.stamp <> q then begin
        let c = L.factor a f.t in
        if (if above then c < 0 else c > 0) then begin f.stamp <- q; take f.t end
      end in
    if above then
      (match i.hi with
       | Some b when wide || (b < const_max && b <> len_max) -> take (L.plus (L.neg (L.atom a)) b)
       | _ -> ())
    else Option.iter (fun b -> take (L.plus (L.atom a) (-b))) i.lo;
    List.iter see i.defs;
    (* the facts about it alone first, then those with one other atom, then the rest *)
    let facts = Option.value (IMap.find_opt a st.about) ~default:[] in
    let only n = List.iter (fun f -> match (f.t.cs, n) with
        | [ _ ], 1 | [ _; _ ], 2 | _ :: _ :: _ :: _, 3 -> see f
        | _ -> ()) facts in
    only 1;
    only 2;
    only 3
  done;
  List.rev !out

(* a fact of [st] that says [goal], or more *)
let said (st : state) (goal : L.term) : L.term option =
  match goal.cs with
  | (a, _) :: _ -> List.find_map (fun f -> if f.t.k <= goal.k && L.same_atoms f.t.cs goal.cs then Some f.t else None) (Option.value (IMap.find_opt a st.about) ~default:[])
  | [] -> None

let prove ?(wide = false) fn st (goal : L.term) : L.cert option =
  if L.is_const goal then L.prove [] goal
  else if !L.spent > !budget then None
  else
    match least fn goal with
    | Some b when b >= 0 ->
      (* by the atoms' own bounds *)
      L.prove (List.concat_map (fun (a, _) ->
          let i = info fn a in
          Option.to_list (Option.map (fun b -> L.plus (L.atom a) (-b)) i.lo)
          @ Option.to_list (Option.map (fun b -> L.plus (L.neg (L.atom a)) b) i.hi)) goal.cs) goal
    | _ -> (
      match said st goal with Some f when L.is_const goal = false -> L.prove [ f ] goal | _ ->
      (* the nearest few first: most proofs need no more, and more can cost the search its limit *)
      let few = hypotheses ~most:few_hyps fn st ~wide [ L.neg goal ] in
      match L.prove few goal with
      | Some _ as c -> c
      | None when List.compare_length_with few few_hyps < 0 -> None
      | None -> L.prove (hypotheses fn st ~wide [ L.neg goal ]) goal)

(* -- the proofs kept for -X certificates (Certificates) *)

(* the log, where what is proven now counts: not in the rounds of a loop *)
let logged fn = if fn.record then fn.log else None

(* a certificate with why each of its hypotheses holds at [st]; [negated]: the goal's line *)
let explained fn (log : C.func) (st : state) ?goal (cert : L.cert) : C.proof option =
  let negated = Option.map L.negated goal in
  let fact (h : L.term) = IMap.fold (fun i f acc -> if acc = None && L.equal f.t h then Some (C.Fact i) else acc) st.facts None in
  let own (h : L.term) =
    let bound = match h.cs with
      | [ (a, 1) ] when (info fn a).lo = Some (-h.k) -> Some (C.Low a)
      | [ (a, -1) ] when (info fn a).hi = Some h.k -> Some (C.High a)
      | _ -> None in
    if bound <> None then bound
    else List.find_map (fun a -> Option.map (fun i -> C.Def (a, i)) (List.find_index (fun d -> L.equal d.t h) (info fn a).defs)) (L.atoms h) in
  let why (h : L.term) =
    match negated with
    | Some n when L.equal n h -> Some C.Goal
    | _ -> (match own h with Some _ as w -> w | None -> fact h) in
  let whys = List.map why (Array.to_list cert.hyps) in
  if List.mem None whys then begin log.complete <- false; None end
  else Some { goal; cert; why = List.map Option.get whys }

let log_goal fn (st : state) ?(used = fun () -> true) ?about ?at kind text (goal : L.term) (cert : L.cert) =
  Option.iter (fun (log : C.func) ->
      Option.iter (fun proof ->
          log.goals <- { gkind = kind; gat = place (Option.value at ~default:fn.at); text; used; about; proof } :: log.goals)
        (explained fn log st ~goal cert)) (logged fn)

(* What is proven again for the log takes nothing from the function's additions. *)
let aside f = let spent = !L.spent in L.spent := 0; let r = f () in L.spent := spent; r

(* the proof of [goal] at [st] once more; the log says where there is none *)
let again ?wide fn (log : C.func) (st : state) (goal : unit -> L.term) : C.proof option =
  let p = match goal () with
    | exception L.Big -> None
    | g -> Option.bind (aside (fun () -> prove ?wide fn st g)) (explained fn log st ~goal:g) in
  if p = None then log.complete <- false;
  p

(* [holds]: an answer the walk goes by, which is kept; [seems]: one it only tries *)
let seems ?wide fn st goal = match goal () with exception L.Big -> false | g -> prove ?wide fn st g <> None

let holds ?wide fn st goal =
  match goal () with
  | exception L.Big -> false
  | g -> (
    match prove ?wide fn st g with
    | Some c -> log_goal fn st "side" "" g c; true
    | None -> false)

(* the constant bounds of a term at [st]; L.Impossible where [st] cannot be *)
let rec bounds_at ?node fn st (t : L.term) : int option * int option =
  match (least fn t, greatest fn t) with
  | (Some _, Some _) as r -> log_bounds ?node fn st t r (None, None); r
  | lo, hi ->
    if !L.spent > !budget then begin log_bounds ?node fn st t (lo, hi) (None, None); (lo, hi) end
    else
      (* each way round on its own: the facts that bound a value above are not those below *)
      let up = if hi = None then L.bound ~low:false (hypotheses fn st ~wide:true [ t ]) t else None in
      let down = if lo = None then L.bound ~low:true (hypotheses fn st ~wide:true [ L.neg t ]) t else None in
      let either (own : int option) (b : L.bound option) = match b with Some b -> Some b.at | None -> own in
      let r = (either lo down, either hi up) in
      log_bounds ?node fn st t r (down, up);
      r

(* the bounds [bounds_at] found, each a goal: by its atoms' own bounds, or as the elimination has it *)
and log_bounds ?node fn st t (lo, hi) (down, up) =
  Option.iter (fun log ->
      let one low kind at (by : L.bound option) =
        let proof = match by with
          | Some b -> let goal, c = L.settled ~low t b in explained fn log st ~goal c
          | None -> again ~wide:true fn log st (fun () -> L.past ~low t at) in
        Option.iter (fun proof -> log.C.goals <- { gkind = kind; gat = place fn.at; text = ""; used = (fun () -> true);
                                                                about = Option.map (fun n -> { C.node = n; bound = Some (t, at) }) node; proof } :: log.goals) proof in
      Option.iter (fun b -> one true "low" b down) lo;
      Option.iter (fun b -> one false "high" b up) hi) (logged fn)

let bounds ?node fn st t = try bounds_at ?node fn st t with L.Impossible -> (None, None)

(* [st] and the fact t >= 0; None where t is a constant below 0: the state cannot be *)
let assume fn (st : state) (t : unit -> L.term) : state option =
  match t () with
  | exception L.Big -> Some st
  | t when L.is_const t -> if t.k < 0 then None else Some st
  | t -> if (match least fn t with Some b -> b >= 0 | None -> false) then Some st else Some (add_fact fn st t)

(* (the term first: a length it asks for gets its number in the state the fact goes to) *)
let know fn t =
  match t () with
  | exception L.Big -> ()
  | t -> (match assume fn fn.cur (fun () -> t) with Some st -> fn.cur <- st | None -> ())

(* -- values of types *)

let new_obj ?(fresh = false) fn oty oname =
  let o = fresh_id fn in
  Hashtbl.replace fn.objs o { oty; oname; fresh; owned = false; fixed = None };
  o

let len_atom ?since fn oname = L.atom (new_atom ?since ~lo:0 ~hi:len_max fn ("len(" ^ oname ^ ")"))

(* a value of type [t] nothing is known of *)
let any_value ?since ?(fresh = false) fn (t : ty) name =
  if is_num t then
    let lo, hi = type_bounds t in
    Num (L.atom (new_atom ?since ?lo ?hi fn name))
  else
    match t with
    | TFloat | TNone | TFixed _ | TEnum _ | TTuple _ | TFunc _ | TLiteral _ -> Unknown
    | _ ->
      let o = new_obj ~fresh fn t name in
      Option.iter (Hashtbl.replace fn.gone o) since;
      Obj o

(* an int inside constant bounds *)
let within fn ?lo ?hi name = Num (L.atom (new_atom ?lo ?hi fn name))

(* an item of a container of type [l], of type [t]: a byte is one *)
let item fn (l : ty) (t : ty) name = match l with
  | TBytes | TByteArray when t = TInt -> within fn ~lo:0 ~hi:255 name
  | _ -> any_value fn t name

(* The bounds a built-in's result has whatever its arguments are: a byte taken out, a place found or
   a count of items (of an empty str one more than the length), a number of bits. *)
let result_bounds (b : builtin) (args : expr list) : (int * int option) option =
  match (b.info.bcall, args) with
  | CMethod "pop", { ty = TByteArray; _ } :: _ -> Some (0, Some 255)
  | CMethod ("find" | "rfind"), { ty = TStr | TBytes | TByteArray; _ } :: _ -> Some (-1, Some len_max)
  | CMethod ("index" | "rindex" | "count"), { ty = TStr | TBytes | TByteArray | TList _ | TTupleOf _; _ } :: _ -> Some (0, Some (len_max + 1))
  | CFunc ("snakehead::int_bit_length" | "snakehead::int_bit_count"), _ -> Some (0, None)
  | _ -> None

(* the length of [o] at [st], where it has a number *)
let known_len fn (st : state) o = let i = obj fn o in if Touches.resizable i.oty then IMap.find_opt o st.lens else i.fixed

let with_len fn (st : state) o t =
  let i = obj fn o in
  if Touches.resizable i.oty then { st with lens = IMap.add o t st.lens } else begin i.fixed <- Some t; st end

(* a new container of a known length *)
let made fn (t : ty) name (len : L.term option) =
  match any_value ~fresh:true fn t name with
  | Obj o as v ->
    Option.iter (fun n -> fn.cur <- with_len fn fn.cur o n) len;
    v
  | v -> v

(* an object's length is a value while nothing else can change it *)
let steady fn o = let i = obj fn o in i.owned || !alone || not (Touches.resizable i.oty)

let len_of fn o : L.term =
  if not (steady fn o) then len_atom ~since:"another thread may change it" fn (obj fn o).oname
  else
    match known_len fn fn.cur o with
    | Some t -> t
    | None ->
      let t = len_atom ?since:(Hashtbl.find_opt fn.gone o) fn (obj fn o).oname in
      fn.cur <- with_len fn fn.cur o t;
      t

(* Whether two objects are known not to be the same: one was made when the other had its
   number already. *)
let distinct fn a b = a <> b && ((obj fn a).fresh && b < a || (obj fn b).fresh && a < b)

(* -- what ends a binding (section 3) -------------------------------------------------------------- *)

(* the length of [o] changes by [lo] to [hi]. Another object that may be [o] is changed as it is,
   or not at all: one that grows is no shorter than it was; else its length is a new one. *)
let resize fn o ~lo ~hi ~since =
  let old = len_of fn o in
  let st = fn.cur in
  let mine = obj fn o in
  let facts = ref [] in
  let between name old lo hi =
    let n = len_atom ~since fn name in
    facts := (fun () -> L.sub n (L.add old lo)) :: (fun () -> L.sub (L.add old hi) n) :: !facts;
    n in
  let grows = L.is_const lo && lo.k >= 0 && L.is_const hi in
  let lens = IMap.filter_map (fun p len ->
      let other = obj fn p in
      if p = o then
        Some (match if lo = hi then L.add old lo else raise L.Big with t -> t | exception L.Big -> between mine.oname old lo hi)
      else if distinct fn o p || other.owned || mine.owned || not (Touches.resizable other.oty) then Some len
      else if grows then Some (if hi.k = 0 then len else between other.oname len (L.const 0) hi)
      else begin Hashtbl.replace fn.gone p since; None end) st.lens in
  fn.cur <- { st with lens; elems = EMap.filter (fun (p, _) _ -> distinct fn o p || (p <> o && ((obj fn p).owned || mine.owned))) st.elems };
  List.iter (fun t -> know fn t) !facts

(* the length of [o] is a new one, [len] or unknown *)
let new_length fn o ~since len =
  let st = fn.cur in
  let mine = obj fn o in
  let lens = IMap.filter (fun p _ ->
      let other = obj fn p in
      let kept = p <> o && (distinct fn o p || other.owned || mine.owned || not (Touches.resizable other.oty)) in
      if not kept then Hashtbl.replace fn.gone p since;
      kept) st.lens in
  let lens = match len with Some n -> IMap.add o n lens | None -> Hashtbl.replace fn.gone o since; lens in
  fn.cur <- { st with lens; elems = EMap.filter (fun (p, _) _ -> distinct fn o p || (p <> o && ((obj fn p).owned || mine.owned))) st.elems }

(* the result of a union's member, bound to the union's value: nothing changes it *)
let member_key name = String.length name > 0 && name.[0] = '@'

(* What a call or a statement that changes [t] leaves of [st]. [own]: the change is by this
   function's own statements, which reach what it owns. *)
let ended fn (st : state) (t : Touches.t) ~own ~since : state =
  if Touches.is_none t then st
  else
    let lens =
      if not (t.lens || t.all) then st.lens
      else IMap.filter (fun o _ ->
          let kept = (not own) && (obj fn o).owned in
          if not kept then Hashtbl.replace fn.gone o since;
          kept) st.lens in
    let fields =
      if t.all then FMap.filter (fun (_, n) _ -> member_key n) st.fields
      else if Touches.Names.is_empty t.fields then st.fields
      else FMap.filter (fun (_, n) _ -> not (Touches.Names.mem n t.fields)) st.fields in
    let elems = if t.all || t.elems || t.lens then EMap.filter (fun (o, _) _ -> (not own) && (obj fn o).owned) st.elems else st.elems in
    { st with lens; fields; elems }

(* the module variables' values, where a function that may rebind them ran ([every]: or where
   anything did, the module's top included) *)
let end_globals fn ~every (globals : var list) =
  List.iter (fun (v : var) ->
      if every || is_rebound v then
        let x = any_value fn v.vty v.vname in
        fn.cur <- { fn.cur with vars = IMap.add v.vid x fn.cur.vars }) globals

(* the module variables a function mentions, by the function being walked *)
let globals : var list ref = ref []

let touch ?(every = false) fn (t : Touches.t) ~since =
  fn.cur <- ended fn fn.cur t ~own:false ~since;
  if t.all || t.globals then end_globals fn ~every !globals

(* -- arithmetic ----------------------------------------------------------------------------------- *)

let operand (t : L.term) name = match t.cs with [ (_, 1) ] when t.k = 0 -> name | [] -> name | _ -> "(" ^ name ^ ")"

let pure_atom ?lo ?hi fn op a b name =
  match Hashtbl.find_opt fn.pure (op, a, b) with
  | Some x -> x
  | None ->
    let x = new_atom ?lo ?hi fn name in
    Hashtbl.replace fn.pure (op, a, b) x;
    x

let show_term fn t = L.show (atom_name fn) t

(* floor(t / k), k > 0: what k divides comes out, the rest is an atom q with
   k*q <= rest <= k*q + k - 1 *)
let quotient fn (t : L.term) k : L.term =
  if k = 1 then t
  else
    let out, rest = List.partition (fun (_, c) -> c mod k = 0) t.cs in
    let whole : L.term = { k = L.fdiv t.k k; cs = List.map (fun (a, c) -> (a, c / k)) out } in
    let rest : L.term = { k = t.k - (k * L.fdiv t.k k); cs = rest } in
    if L.is_const rest then whole
    else begin
      let q = pure_atom fn "//" rest (L.const k) (operand rest (show_term fn rest) ^ " // " ^ string_of_int k) in
      let i = info fn q in
      if i.defs = [] then begin
        let kq = L.scale k (L.atom q) in
        i.defs <- [ { t = L.sub rest kq; stamp = 0 }; { t = L.sub (L.plus kq (k - 1)) rest; stamp = 0 } ]
      end;
      L.add whole (L.atom q)
    end

let power_of_two n = n > 0 && n land (n - 1) = 0

(* Both operands of an | or a ^ are not negative (known already): where both are below 2**k, k the
   least there is by their constant bounds, so is the result [x]. *)
let below_bits fn op (x : L.term) (a : L.term) (b : L.term) =
  match (bounds fn fn.cur a, bounds fn fn.cur b) with
  | (_, Some ha), (_, Some hb) when max ha hb < 1 lsl 60 ->
    let rec bits k = if max ha hb < 1 lsl k then k else bits (k + 1) in
    let k = bits 0 in
    let top = L.const ((1 lsl k) - 1) in
    let sides = [ (fun () -> a); (fun () -> L.sub top a); (fun () -> b); (fun () -> L.sub top b) ] in
    if List.for_all (holds ~wide:true fn fn.cur) sides then begin
      let before = fn.cur in
      know fn (fun () -> L.sub top x);
      Option.iter (fun (log : C.func) ->
          let proofs = List.filter_map (again ~wide:true fn log before) sides in
          IMap.iter (fun i f -> if not (IMap.mem i before.facts) then
                        match Hashtbl.find_opt log.born i with
                        | Some found when L.equal f.t found.t -> Hashtbl.replace log.born i { found with by_rule = Some { op; bits = k; value = x; operands = [ a; b ]; proofs } }
                        | _ -> ()) fn.cur.facts) (logged fn)
    end
  | _ -> ()

(* The mathematical value of an operation of two ints, where a term can say it or an atom with
   what is known of it; None: nothing is. *)
let arith fn (op : A.binop) (a : L.term) (b : L.term) : L.term option =
  let ge t = holds fn fn.cur t in
  let nonneg t = ge (fun () -> t) in
  let atom name facts =
    let x = L.atom (pure_atom fn (match op with
        | A.Mult -> "*" | FloorDiv -> "//" | Mod -> "%" | BitAnd -> "&" | BitOr -> "|" | BitXor -> "^" | LShift -> "<<" | _ -> ">>") a b
        (operand a (show_term fn a) ^ " " ^ name ^ " " ^ operand b (show_term fn b))) in
    List.iter (fun f -> know fn (fun () -> f x)) (facts ());
    Some x in
  let between0 top = [ (fun x -> x); (fun x -> L.sub top x) ] in
  match op with
  | A.Add -> Some (L.add a b)
  | A.Sub -> Some (L.sub a b)
  | A.Mult ->
    if L.is_const a then Some (L.scale a.k b)
    else if L.is_const b then Some (L.scale b.k a)
    else
      let a, b = if L.compare a b <= 0 then (a, b) else (b, a) in
      let x = L.atom (pure_atom fn "*" a b (operand a (show_term fn a) ^ " * " ^ operand b (show_term fn b))) in
      if L.equal a b || (nonneg a && nonneg b) then know fn (fun () -> x);
      Some x
  | A.FloorDiv when L.is_const b && b.k > 0 && b.k < L.max_factor -> Some (quotient fn a b.k)
  | A.FloorDiv when L.is_const b && b.k < 0 && -b.k < L.max_factor -> Some (quotient fn (L.neg a) (-b.k))
  | A.Mod when L.is_const b && b.k > 0 && b.k < L.max_factor -> Some (L.sub a (L.scale b.k (quotient fn a b.k)))
  | A.Mod when L.is_const b && b.k < 0 && -b.k < L.max_factor -> Some (L.sub a (L.scale b.k (quotient fn (L.neg a) (-b.k))))
  | A.FloorDiv when ge (fun () -> L.plus b (-1)) -> atom "//" (fun () -> if nonneg a then between0 a else [])
  | A.Mod when ge (fun () -> L.plus b (-1)) ->
    atom "%" (fun () -> between0 (L.plus b (-1)) @ if nonneg a then [ (fun x -> L.sub a x) ] else [])
  | A.LShift when L.is_const b && b.k >= 0 && b.k < 30 -> Some (L.scale (1 lsl b.k) a)
  | A.RShift when L.is_const b && b.k >= 0 && b.k < 30 -> Some (quotient fn a (1 lsl b.k))
  | A.LShift | A.RShift when nonneg a && nonneg b ->
    atom (if op = A.LShift then "<<" else ">>") (fun () ->
        if op = A.LShift then [ (fun x -> L.sub x a) ] else between0 a)
  | A.BitAnd when L.is_const b && power_of_two (b.k + 1) && b.k < L.max_factor - 1 -> Some (L.sub a (L.scale (b.k + 1) (quotient fn a (b.k + 1))))
  | A.BitAnd when L.is_const a && power_of_two (a.k + 1) && a.k < L.max_factor - 1 -> Some (L.sub b (L.scale (a.k + 1) (quotient fn b (a.k + 1))))
  | A.BitAnd ->
    let na = nonneg a and nb = nonneg b in
    if na || nb then atom "&" (fun () -> (if na then between0 a else []) @ if nb then between0 b else []) else None
  | (A.BitOr | A.BitXor) when nonneg a && nonneg b ->
    let x = atom (if op = A.BitOr then "|" else "^") (fun () ->
        between0 (L.add a b) @ if op = A.BitOr then [ (fun x -> L.sub x a); (fun x -> L.sub x b) ] else []) in
    Option.iter (fun x -> below_bits fn (if op = A.BitOr then "or" else "xor") x a b) x;
    x
  | _ -> None

(* a quotient, a remainder or a mask of values of a type, by a constant above 0, is one too *)
let shrinks (op : A.binop) (b : L.term) = match op with A.FloorDiv | Mod | RShift | BitAnd -> L.is_const b && b.k > 0 | _ -> false

(* The value of an operation of type [t] whose mathematical value is [m]: that, where it is
   proven to be inside the type; else a new one, which is [m] wrapped: only for an operation that
   gives this for every value of its operands (not abs(a) for -a). [smaller]: it is inside whatever the operands are. *)
let result ?(name = "a result") ?(smaller = false) fn (t : ty) (m : unit -> L.term option) : value =
  match m () with
  | exception L.Big -> any_value fn t name
  | None -> any_value fn t name
  | Some m -> (
    match exact_bounds t with
    | None -> Num m
    | Some (lo, hi) ->
      let within ?wide lo hi = holds ?wide fn fn.cur (fun () -> L.plus m (-lo)) && holds ?wide fn fn.cur (fun () -> L.sub (L.const hi) m) in
      (* (the bounds of 64 bits are near what a constant holds, where the least sum passes it: less
         is asked first, twice which still fits, then the bounds are compared, not proven) *)
      let far = hi > const_max in
      let inside () =
        match bounds_at fn fn.cur m with
        | Some l, Some h -> l >= lo && h <= hi
        | _ -> false
        | exception L.Impossible -> true in
      let half = (1 lsl 61) - 1 in
      if smaller || (if far then within ~wide:true (max lo (-half)) half || inside () else within lo hi) then Num m
      else begin
        (* what it wraps to is a value that depends on [m] and the type alone: the same operation of
           the same operands is the same one *)
        let lo, hi = type_bounds t in
        Num (L.atom (pure_atom ?lo ?hi fn ("in " ^ ty_name t) m (L.const 0) name))
      end)

(* -- joins (section 5) -------------------------------------------------------------------------------- *)

let take n xs = List.filteri (fun i _ -> i < n) xs

(* The facts of [st] about the value [old], written with [p], which is that value: a fact that has
   a multiple of the first atom's part of [old] gives up that multiple of [old] for one of [p]. *)
let restated (st : state) (old : L.term) (p : L.term) : L.term list =
  match old.cs with
  | [] -> []
  | (a, c) :: _ ->
    List.filter_map (fun { t = f; _ } ->
        let d = L.factor a f in
        if d mod c <> 0 then None
        else match L.add f (L.scale (d / c) (L.sub p old)) with t -> Some t | exception L.Big -> None)
      (Option.value (IMap.find_opt a st.about) ~default:[])

let terms fs = List.filter_map (fun f -> match f () with t when not (L.is_const t) -> Some t | _ -> None | exception L.Big -> None) fs

let dedupe ts =
  let seen = ref TSet.empty in
  List.filter (fun t -> if TSet.mem t !seen then false else (seen := TSet.add t !seen; true)) ts

(* [st] after the statement [s], without the locals nothing mentions from there on, nor the
   objects only they name: what a join says of them would be asked for nothing *)
let prune fn (s : stmt) (st : state) : state =
  let here = Option.value (Hashtbl.find_opt fn.ends s.id) ~default:0 in
  let vars = IMap.filter (fun v _ -> match Hashtbl.find_opt fn.last v with Some l -> l > here | None -> true) st.vars in
  if IMap.cardinal vars = IMap.cardinal st.vars then st
  else begin
    let named = Hashtbl.create 16 in
    let rec name = function
      | Obj o when not (Hashtbl.mem named o) ->
        Hashtbl.replace named o ();
        FMap.iter (fun (r, _) v -> if r = o then name v) st.fields;
        EMap.iter (fun (r, _) v -> if r = o then name v) st.elems
      | Tup vs -> List.iter name vs
      | _ -> () in
    name (Obj 0);
    IMap.iter (fun _ v -> name v) vars;
    { st with vars; lens = IMap.filter (fun o _ -> Hashtbl.mem named o) st.lens;
              fields = FMap.filter (fun (o, _) _ -> Hashtbl.mem named o) st.fields; elems = EMap.filter (fun (o, _) _ -> Hashtbl.mem named o) st.elems }
  end

let number_meet (log : C.func) = log.count <- log.count + 1; log.count - 1

(* the facts of [st], and not of [before], that are candidates kept by the meet [number] *)
let from_meet (log : C.func) number ~(before : state) (st : state) (kept : L.term list) =
  IMap.iter (fun i f -> if List.memq f.t kept && not (IMap.mem i before.facts) then
                match Hashtbl.find_opt log.born i with
                | Some found -> Hashtbl.replace log.born i { found with by_meet = Some number }
                | None -> ()) st.facts

(* A meet for the log. [st]: the state after it; [kept]: its facts, each with the state of each edge
   and what the fact says there; [own]: the same of its new atoms' bounds. *)
let log_meet fn (log : C.func) kind at ~number ~age ~atoms ~unreached (st : state) ~own kept =
  let edges es = List.map (Option.map (fun (st, goal) -> again fn log st goal)) es in
  let one ~own (t, es) : C.kept =
    let fact = if own then None else IMap.fold (fun i f acc -> if f.t == t then Some i else acc) st.facts None in
    { t; fact; edges = List.map Option.join (edges es) } in
  let kept = List.map (one ~own:true) own @ List.map (one ~own:false) kept in
  if atoms <> [] || kept <> [] then log.meets <- { number; age; kind; at = place at; atoms; unreached; kept } :: log.meets

(* Two states that meet, and with them the value [pair] an expression has in each. *)
let join_with fn (a : state) (b : state) (pair : (value * value) option) : state * value option =
  if a == b && pair = None then (a, None)
  else begin
    let age = fn.next in
    let nums = ref [] and lens = ref IMap.empty and made = Hashtbl.create 8 in
    let name_of v = match v with
      | Num t -> (match t.cs with [ (x, _) ] -> atom_name fn x | _ -> show_term fn t)
      | Obj o -> (obj fn o).oname
      | _ -> "a value" in
    (* [asked]: whether some question depends on it; nothing is guessed of the others *)
    let num ~asked name ta tb =
      match Hashtbl.find_opt made (ta, tb) with
      | Some p -> L.atom p
      | None ->
        let lo = match (least fn ta, least fn tb) with Some x, Some y -> Some (min x y) | _ -> None in
        let hi = match (greatest fn ta, greatest fn tb) with Some x, Some y -> Some (max x y) | _ -> None in
        let p = new_atom ?lo ?hi fn name in
        (match (ta, tb) with
         | _ when not asked -> Hashtbl.replace fn.unset p ()
         | ({ cs = [ (x, 1) ]; k = 0 } : L.term), _ when Hashtbl.mem fn.unset x -> Hashtbl.replace fn.unset p ()
         | _, { cs = [ (x, 1) ]; k = 0 } when Hashtbl.mem fn.unset x -> Hashtbl.replace fn.unset p ()
         | _ -> nums := (p, ta, tb) :: !nums);
        Hashtbl.replace made (ta, tb) p;
        L.atom p in
    let objs = Hashtbl.create 8 in
    let rec meet ~asked name va vb =
      if same va vb then va
      else
        match (va, vb) with
        | Num ta, Num tb -> Num (num ~asked name ta tb)
        | Obj oa, Obj ob -> (
          match Hashtbl.find_opt objs (oa, ob) with
          | Some o -> Obj o
          | None ->
            let ia = obj fn oa and ib = obj fn ob in
            let o = new_obj fn (if has_len ia.oty then ia.oty else ib.oty) name in
            (obj fn o).owned <- ia.owned && ib.owned;
            Hashtbl.replace objs (oa, ob) o;
            if asked then Hashtbl.replace fn.asked_objs o ();
            (match (known_len fn a oa, known_len fn b ob) with
             | Some la, Some lb ->
               let n = if L.equal la lb then la else num ~asked ("len(" ^ name ^ ")") la lb in
               if Touches.resizable (obj fn o).oty then lens := IMap.add o n !lens else (obj fn o).fixed <- Some n
             | _ -> ());
            Obj o)
        | Tup xs, Tup ys when List.length xs = List.length ys -> Tup (List.map2 (meet ~asked name) xs ys)
        | _ -> Unknown in
    let vars = IMap.merge (fun v x y -> match (x, y) with Some x, Some y -> Some (meet ~asked:(Hashtbl.mem fn.asked_vars v) (name_of x) x y) | _ -> None) a.vars b.vars in
    let fields = FMap.merge (fun (_, n) x y -> match (x, y) with Some x, Some y -> (match meet ~asked:(Hashtbl.mem fn.asked_fields n) n x y with Unknown -> None | v -> Some v) | _ -> None) a.fields b.fields in
    let elems = EMap.merge (fun _ x y -> match (x, y) with Some x, Some y when same x y -> Some x | _ -> None) a.elems b.elems in
    let both = IMap.merge (fun o x y -> match (x, y) with
        | Some x, Some y -> Some (if L.equal x y then x else num ~asked:(Hashtbl.mem fn.asked_objs o) ("len(" ^ (obj fn o).oname ^ ")") x y)
        | _ -> None) a.lens b.lens in
    let result = Option.map (fun (x, y) -> meet ~asked:true (name_of x) x y) pair in
    let lens = IMap.union (fun _ x _ -> Some x) !lens both in
    let facts = if a.facts == b.facts then a.facts else IMap.merge (fun _ x y -> match (x, y) with Some x, Some _ -> Some x | _ -> None) a.facts b.facts in
    let st = { vars; fields; elems; lens; facts; about = (if a.facts == facts then a.about else about_of facts) } in
    let nums = List.rev !nums in
    (* what may hold on both sides *)
    let in_a = L.subst (fun x -> List.find_map (fun (p, ta, _) -> if p = x then Some ta else None) nums)
    and in_b = L.subst (fun x -> List.find_map (fun (p, _, tb) -> if p = x then Some tb else None) nums) in
    (* each against its two values, then the facts about those values *)
    let near = List.concat_map (fun (p, ta, tb) ->
        let p = L.atom p in
        (* between the two where they are a constant apart; else whichever holds *)
        match L.sub tb ta with
         | { cs = []; k } -> let l, h = if k > 0 then (ta, tb) else (tb, ta) in terms [ (fun () -> L.sub p l); (fun () -> L.sub h p); (fun () -> p) ]
         | _ | exception L.Big -> terms [ (fun () -> L.sub p ta); (fun () -> L.sub ta p); (fun () -> L.sub p tb); (fun () -> L.sub tb p); (fun () -> p) ]) nums in
    let from_b = ref TSet.empty in
    let sides = List.concat_map (fun (p, ta, tb) ->
        let p = L.atom p in
        let of_b = restated b tb p in
        from_b := List.fold_left (fun s t -> TSet.add t s) !from_b of_b;
        restated a ta p @ of_b) nums in
    let from_b = !from_b in
    let pairs = if List.length nums > 6 then [] else
        List.concat_map (fun (p, _, _) -> List.concat_map (fun (q, _, _) ->
            if p = q then [] else terms [ (fun () -> L.sub (L.atom p) (L.atom q)) ]) nums) nums in
    let own = take 8 (IMap.fold (fun i f acc -> if IMap.mem i b.facts then acc else f.t :: acc) (if a.facts == b.facts then IMap.empty else a.facts) []) in
    let news c = match least fn c with Some b -> b < 0 | None -> true in
    let cands = take max_candidates (List.filter news (dedupe (near @ sides @ pairs @ own))) in
    let kept = ref [] in
    let st = List.fold_left (fun st c ->
        (* (the side a candidate is not from is asked first, and last whether it is known already: most fail there) *)
        let there () = seems fn a (fun () -> in_a c) and here () = seems fn b (fun () -> in_b c) in
        let both = if TSet.mem c from_b then there () && here () else here () && there () in
        if both && not (seems fn st (fun () -> c)) then begin
          kept := c :: !kept;
          Option.value (assume fn st (fun () -> c)) ~default:st
        end
        else st) st cands in
    Option.iter (fun log ->
        let number = number_meet log in
        from_meet log number ~before:a st !kept;
        let atoms = List.sort compare (Hashtbl.fold (fun (ta, tb) p acc -> (p, [ ta; tb ]) :: acc) made []) in
        let kept = List.rev_map (fun c -> (c, [ Some (a, fun () -> in_a c); Some (b, fun () -> in_b c) ])) !kept in
        (* a new atom's own bounds are the lesser and the greater of its values' *)
        let own = List.concat_map (fun (p, vs) ->
            let i = info fn p in
            let edges f = List.map2 (fun st v -> Some (st, fun () -> f v)) [ a; b ] vs in
            let bound f = (f (L.atom p), edges f) in
            Option.to_list (Option.map (fun lo -> bound (fun v -> L.plus v (-lo))) i.lo)
            @ Option.to_list (Option.map (fun hi -> bound (fun v -> L.sub (L.const hi) v)) i.hi)) atoms in
        log_meet fn log "join" fn.at ~number ~age ~atoms ~unreached:[ None; None ] st ~own kept) (logged fn);
    (st, result)
  end

let join fn a b = fst (join_with fn a b None)
let join_opt fn a b = match (a, b) with Some a, Some b -> Some (join fn a b) | (Some _ as x), None | None, x -> x
let join_all fn sts = List.fold_left (fun acc st -> join_opt fn acc (Some st)) None sts

let go fn = function Some st -> fn.cur <- st; fn.live <- true | None -> fn.live <- false

(* -- questions, where the walk records ------------------------------------------------------------------- *)

let note_proof fn ~still (l : loc) goal (c : L.cert) =
  if !keep_proofs && not (Array.length c.hyps = 1 && L.is_const c.hyps.(0)) then
    proofs := (!cur_mod, { still; pline = l.line; pcol = l.col; pfunc = fn.name; pgoal = goal;
                           pfacts = List.map (L.show_fact (atom_name fn)) (Array.to_list c.hyps); psteps = c.steps }) :: !proofs

(* a yes-or-no question about the expression [x], its answer kept in [table] *)
let ask fn table kind (x : expr) goal (cert : (L.term * L.cert) option) =
  Phys.replace table x (cert <> None && Phys.find_opt table x <> Some false);
  let still () = Phys.find_opt table x = Some true in
  Option.iter (fun (g, c) ->
      note_proof fn ~still x.loc goal c;
      log_goal fn fn.cur ~used:still ~about:{ C.node = node x; bound = None } ~at:x.loc kind goal g c) cert

let weaker a b = match (a, b) with Kept _, _ -> a | _, Kept _ -> b | Safe, _ | _, Safe -> Safe | Inside, Inside -> Inside

(* why the end of the container is not known to be past the index: what last changed its length *)
let why_len fn (len : L.term) =
  match len.cs with
  | [ (a, _) ] -> (match (info fn a).since with Some w -> Printf.sprintf " (%s)" w | None -> "")
  | _ -> ""

(* xs[i], read or stored: whether it is inside, and that it was once it ran *)
let ask_index fn (l : expr) (i : expr) (o : int) (t : L.term) =
  let len = len_of fn o in
  let past () = L.plus (L.sub len t) (-1) and wraps () = L.add t len in
  if fn.record then begin
    let name = fn.text i.loc and xs = fn.text l.loc in
    let q g = match g () with exception L.Big -> None | g -> Option.map (fun c -> (g, c)) (prove fn fn.cur g) in
    let below = q past in
    let had = Phys.find_opt indexes l in
    let still () = match Phys.find_opt indexes l with Some (Kept _) -> false | _ -> true in
    let note_proof side goal (g, c) =
      if had = None then note_proof fn ~still i.loc goal c;
      log_goal fn fn.cur ~used:still ~about:{ C.node = node l; bound = None } ~at:i.loc side goal g c in
    let v =
      match (q (fun () -> t), below) with
      | Some c, Some d ->
        note_proof "index_low" (Printf.sprintf "0 <= %s" name) c;
        note_proof "index_high" (Printf.sprintf "%s < len(%s)" name xs) d;
        Inside
      | None, Some d -> (
        match q wraps with
        | Some c ->
          note_proof "index_wrap" (Printf.sprintf "-len(%s) <= %s" xs name) c;
          note_proof "index_high" (Printf.sprintf "%s < len(%s)" name xs) d;
          Safe
        | None when L.is_const t -> Kept (Printf.sprintf "`len(%s) >= %d` is not proven%s" xs (-t.k) (why_len fn len))
        | None -> Kept (Printf.sprintf "`%s >= 0` is not proven" name))
      | _, None when L.is_const t -> Kept (Printf.sprintf "`len(%s) >= %d` is not proven%s" xs (if t.k < 0 then -t.k else t.k + 1) (why_len fn len))
      | lo, None ->
        let what = if lo = None then Printf.sprintf "neither `%s >= 0` nor `%s < len(%s)` is proven" name name xs
          else Printf.sprintf "`%s < len(%s)` is not proven" name xs in
        Kept (what ^ if seems fn fn.cur (fun () -> L.sub len t) then Printf.sprintf ": it may be len(%s)" xs else why_len fn len) in
    Phys.replace indexes l (match Phys.find_opt indexes l with Some u -> weaker u v | None -> v)
  end;
  know fn past;
  know fn wraps

let note_bounds fn (x : expr) (v : value) =
  match v with
  | Num t when fn.record && !Syntax.Int_mode.bigint && x.ty = TInt && not (L.is_const t) ->
    let lo, hi = bounds ~node:(node x) fn fn.cur t in
    let hull f a b = match (a, b) with Some a, Some b -> Some (f a b) | _ -> None in
    Phys.replace expr_bounds x (match Phys.find_opt expr_bounds x with
        | Some (l, h) -> (hull min l lo, hull max h hi)
        | None -> (lo, hi))
  | _ -> ()

let ask_operands fn (op : A.binop) (b : expr) (vb : value) =
  if fn.record then
    match (op, vb) with
    | (A.Div | FloorDiv | Mod), Num t ->
      let above () = L.plus t (-1) and below () = L.plus (L.neg t) (-1) in
      let q g = match g () with exception L.Big -> None | g -> Option.map (fun c -> (g, c)) (prove fn fn.cur g) in
      ask fn nonzeros "nonzero" b (fn.text b.loc ^ " != 0") (match q above with Some c -> Some c | None -> q below)
    | (A.LShift | RShift), Num t -> ask fn counts "count" b ("0 <= " ^ fn.text b.loc) (Option.map (fun c -> (t, c)) (prove fn fn.cur t))
    | _ -> ()

(* -- expressions -------------------------------------------------------------------------------------------- *)

let line (l : loc) = Printf.sprintf "line %d" l.line

let callee_text = function
  | Func f | Generic (f, _) -> f.name
  | Method m | GenericMethod (m, _) | Super m -> m.mcls.cname ^ "." ^ m.mname
  | Ctor (c, _) -> c.cname
  | Builtin { info = { bcall = CFunc n | CMethod n; _ }; _ } -> if String.starts_with ~prefix:"snakehead::" n then String.sub n 11 (String.length n - 11) else n
  | Builtin _ -> "a built-in"

let max_const_len = 1 lsl 40

let rec ev fn (x : expr) : value =
  let any () = any_value fn x.ty (match x.e with Local v -> v.vname | Field (_, _, f) -> "." ^ f.fname | _ -> fn.text x.loc) in
  match x.e with
  | _ when is_num x.ty && Types.const_exact x && Types.const_value x <> None ->
    let c = Option.get (Types.const_value x) in
    if Int64.compare (Int64.abs c) (Int64.of_int const_max) <= 0 && c <> Int64.min_int then Num (L.const (Int64.to_int c)) else any ()
  | Int n -> if Int64.compare (Int64.abs n) (Int64.of_int const_max) <= 0 && n <> Int64.min_int then Num (L.const (Int64.to_int n)) else any ()
  | Bool b -> Num (L.const (if b then 1 else 0))
  | Local v -> read fn x v any
  | Self -> Obj 0
  | Const { kruntime = Some (HostValue _); _ } -> any ()   (* the host's, which may change it *)
  | Const k ->
    (* a module constant: one object or value, never assigned again *)
    let key = (0, "@const:" ^ k.kmod ^ "." ^ k.kname) in
    bound fn key any
  | Field (o, c, f) -> (
    match ev fn o with
    | Obj r when (not (Touches.foreign c f)) && !alone ->
      bound fn (r, f.fname) (fun () -> any_value fn x.ty (fn.text x.loc))
    | _ -> any ())
  | Arith (op, a, b) when is_num x.ty && is_num a.ty && is_num b.ty && x.ty <> TBool -> (
    let va = ev fn a in
    let vb = ev fn b in
    note_bounds fn a va;
    note_bounds fn b vb;
    ask_operands fn op b vb;
    match (va, vb) with
    | Num ta, Num tb ->
      let v = result fn x.ty ~name:(fn.text x.loc) ~smaller:(shrinks op tb) (fun () -> arith fn op ta tb) in
      note_bounds fn x v;
      v
    | _ -> any ())
  | Arith (op, a, b) -> (
    let va = ev fn a in
    let vb = ev fn b in
    ask_operands fn op b (match b.e with ToFloat y | Widen y -> (match peek fn y with Some t -> Num t | None -> vb) | _ -> vb);
    let t = Touches.of_expr { x with e = Arith (op, { a with e = None_ }, { b with e = None_ }) } in
    touch fn t ~since:(line x.loc ^ " runs an operator");
    let len_v (y : expr) = function
      | Obj o when has_len (obj fn o).oty ->
        (* a display written here is nobody else's *)
        (match (y.e, known_len fn fn.cur o) with ListLit _, (Some _ as n) -> n | _ -> Some (len_of fn o))
      | _ -> None in
    match (op, x.ty) with
    | A.Add, (TList _ | TStr | TBytes | TByteArray | TTupleOf _) ->
      made fn x.ty (fn.text x.loc) (match (len_v a va, len_v b vb) with Some n, Some m -> (try Some (L.add n m) with L.Big -> None) | _ -> None)
    | A.Mult, (TList _ | TStr | TBytes | TByteArray) -> (
      let n, k = match (len_v a va, vb, len_v b vb, va) with
        | Some n, Num k, _, _ -> (Some n, Some k)
        | _, _, Some n, Num k -> (Some n, Some k)
        | _ -> (None, None) in
      match (n, k) with
      | Some n, Some k when L.is_const n && n.k >= 0 && n.k <= max_const_len ->
        (* n * max(k, 0) *)
        if holds fn fn.cur (fun () -> k) then made fn x.ty (fn.text x.loc) (try Some (L.scale n.k k) with L.Big -> None)
        else
          let v = made fn x.ty (fn.text x.loc) None in
          (match v with Obj o -> know fn (fun () -> L.sub (len_of fn o) (L.scale n.k k)) | _ -> ());
          v
      | _ -> made fn x.ty (fn.text x.loc) None)
    | _ -> made fn x.ty (fn.text x.loc) None)
  | Neg a when is_num x.ty -> (
    match ev fn a with
    | Num t as va ->
      note_bounds fn a va;
      let v = result fn x.ty (fun () -> Some (L.neg t)) in
      note_bounds fn x v;
      v
    | _ -> any ())
  | Widen y | ToFloat y -> (
    let v = ev fn y in
    match v with Num _ when is_num x.ty -> v | _ -> any ())
  | IfExp (c, a, b) -> (
    let yes, no = cond fn c in
    let side st y = Option.map (fun st -> let (v, after) = with_cur fn st (fun () -> ev fn y) in (v, after)) st in
    match (side yes a, side no b) with
    | Some (va, sa), Some (vb, sb) ->
      let st, v = join_with fn sa sb (Some (va, vb)) in
      fn.cur <- st;
      Option.get v
    | Some (v, st), None | None, Some (v, st) -> fn.cur <- st; v
    | None, None -> any ())
  | And _ | Or _ | Not _ ->
    let yes, no = cond fn x in
    Option.iter (fun st -> fn.cur <- st) (join_opt fn yes no);
    any ()
  | Compare (_, a, b) ->
    ignore (ev fn a);
    ignore (ev fn b);
    compared fn x;
    any ()
  | Chain (xs, _) ->
    ignore (ev fn (List.hd xs));
    let rest = List.tl xs in
    ignore (ev fn (List.hd rest));
    (* the later ones may not run *)
    maybe fn (fun () -> List.iter (fun y -> ignore (ev fn y)) (List.tl rest));
    compared fn x;
    any ()
  | Truth y ->
    ignore (ev fn y);
    touch fn (Touches.truth y.ty) ~since:(line x.loc ^ " tests an object");
    any ()
  | Index (l, i) -> (
    let vl = ev fn l in
    let vi = ev fn i in
    match (vl, vi) with
    | Obj o, Num t when indexable l.ty ->
      ask_index fn l i o t;
      let one () = item fn l.ty x.ty (fn.text x.loc) in
      if steady fn o then elem fn (o, t) one else one ()
    | _ ->
      if not (indexable l.ty) then touch fn (Touches.of_expr { x with e = Index ({ l with e = None_ }, { i with e = None_ }) }) ~since:(line x.loc ^ " looks up a key");
      match l.ty with TBytes | TByteArray -> item fn l.ty x.ty (fn.text x.loc) | _ -> any ())
  | ListLit xs ->
    List.iter (fun y -> ignore (ev fn y)) xs;
    made fn x.ty (fn.text x.loc) (Some (L.const (List.length xs)))
  | TupleLit xs -> Tup (List.map (ev fn) xs)
  | Pack items ->
    List.iter (fun (y, _) -> ignore (ev fn y)) items;
    made fn x.ty "the arguments" (if List.exists snd items then None else Some (L.const (List.length items)))
  | Comp (b, v) ->
    block fn b;
    fn.live <- true;
    (match IMap.find_opt v.vid fn.cur.vars with
     | Some (Obj o as r) -> (obj fn o).owned <- false; r
     | Some r -> r
     | None -> any ())
  | NotNone (y, _) | NarrowedAs (y, _, _, _) -> (
    match ev fn y with
    | Obj _ as v when not (is_num x.ty) -> v
    | _ -> any ())
  | UnionGet (y, k) -> (
    match ev fn y with
    | Obj o -> bound fn (o, "@" ^ string_of_int k) (fun () -> any_value fn x.ty (fn.text x.loc))
    | _ -> any ())
  | UnionCast y -> ( match ev fn y with Obj _ as v -> v | _ -> any ())
  | Call (c, xs, order) -> call fn x c xs order any
  | _ ->
    List.iter (fun y -> ignore (ev fn y)) (children x);
    (match x.e with
     | CallValue _ -> touch fn Touches.all ~since:(line x.loc ^ " calls a function value")
     | Operator (_, _, m, _, _) -> touch fn (Touches.of_method m) ~since:(Printf.sprintf "%s calls %s.%s" (line x.loc) m.mcls.cname m.mname)
     | Format ps -> touch fn (Touches.of_expr { x with e = Format (List.map (function FLit _ as p -> p | FValue y -> FValue { y with e = None_ } | FFixed (y, n) -> FFixed ({ y with e = None_ }, n)) ps) }) ~since:(line x.loc ^ " formats an object")
     | _ -> ());
    any ()

(* what a comparison runs of the program's code *)
and compared fn (x : expr) =
  let blank (y : expr) = { y with e = None_ } in
  let e = match x.e with
    | Compare (op, a, b) -> Compare (op, blank a, blank b)
    | Chain (xs, ops) -> Chain (List.map blank xs, ops)
    | e -> e in
  touch fn (Touches.of_expr { x with e }) ~since:(line x.loc ^ " compares objects")

(* what may run or not *)
and maybe fn k =
  let before = fn.cur in
  k ();
  if fn.cur != before then fn.cur <- join fn before fn.cur

(* the value kept under [key], or a new one kept from now on *)
and bound fn key make =
  match FMap.find_opt key fn.cur.fields with
  | Some v -> v
  | None ->
    let v = make () in
    (match v with
     | Obj o when member_key (snd key) || Hashtbl.mem fn.asked_fields (snd key) -> Hashtbl.replace fn.asked_objs o ()
     | _ -> ());
    if v != Unknown then fn.cur <- { fn.cur with fields = FMap.add key v fn.cur.fields };
    v

and elem fn key make =
  match EMap.find_opt key fn.cur.elems with
  | Some v -> v
  | None ->
    let v = make () in
    (match v with Obj o -> Hashtbl.replace fn.asked_objs o () | _ -> ());
    if v != Unknown then fn.cur <- { fn.cur with elems = EMap.add key v fn.cur.elems };
    v

and read fn (x : expr) (v : var) any =
  if v.boxed || (v.vglobal <> None && not !alone) then any ()
  else
    match IMap.find_opt v.vid fn.cur.vars with
    | Some (Num _ as n) when is_num x.ty -> n
    | Some (Obj o as r) when (not (is_num x.ty)) && ((not (has_len x.ty)) || has_len (obj fn o).oty) -> r
    | Some (Tup _ as t) -> t
    | _ -> any ()

(* the term of an expression that runs nothing, as it stands: for candidates and messages *)
and peek fn (x : expr) : L.term option =
  match x.e with
  | _ when is_num x.ty && Types.const_exact x && Types.const_value x <> None ->
    let c = Option.get (Types.const_value x) in
    if Int64.compare (Int64.abs c) 0x100000000L <= 0 && c <> Int64.min_int then Some (L.const (Int64.to_int c)) else None
  | Local v when is_num x.ty && not v.boxed -> (match IMap.find_opt v.vid fn.cur.vars with Some (Num t) -> Some t | _ -> None)
  | Field _ when is_num x.ty -> (match peek_value fn x with Some (Num t) -> Some t | _ -> None)
  | Widen y when is_num y.ty -> peek fn y
  | Call (Builtin { bk = Len; _ }, [ y ], _) -> (
    match peek_value fn y with Some (Obj o) when steady fn o && has_len (obj fn o).oty -> known_len fn fn.cur o | _ -> None)
  | Arith (((A.Add | Sub) as op), a, b) when x.ty = TInt && !Syntax.Int_mode.bigint -> (
    match (peek fn a, peek fn b) with
    | Some a, Some b -> (try Some (if op = A.Add then L.add a b else L.sub a b) with L.Big -> None)
    | _ -> None)
  | Arith (((A.Mult | FloorDiv) as op), a, b) when x.ty = TInt && !Syntax.Int_mode.bigint -> (
    match (peek fn a, peek fn b) with
    | Some a, Some b when L.is_const b && b.k > 0 && b.k < 1024 -> (try Some (if op = A.Mult then L.scale b.k a else quotient fn a b.k) with L.Big -> None)
    | Some a, Some b when op = A.Mult && L.is_const a && a.k > 0 && a.k < 1024 -> (try Some (L.scale a.k b) with L.Big -> None)
    | _ -> None)
  | _ -> None

and peek_value fn (x : expr) : value option =
  match x.e with
  | Local v when not v.boxed -> IMap.find_opt v.vid fn.cur.vars
  | Self -> Some (Obj 0)
  | Field (o, _, f) -> (match peek_value fn o with Some (Obj r) -> FMap.find_opt (r, f.fname) fn.cur.fields | _ -> None)
  | Const k -> FMap.find_opt (0, "@const:" ^ k.kmod ^ "." ^ k.kname) fn.cur.fields
  | UnionGet (y, k) -> (match peek_value fn y with Some (Obj o) -> FMap.find_opt (o, "@" ^ string_of_int k) fn.cur.fields | _ -> None)
  | _ -> None

and call fn (x : expr) c (xs : expr list) order any : value =
  let any () = match c with
    | Builtin b when x.ty = TInt -> (match result_bounds b xs with Some (lo, hi) -> within fn ~lo ?hi (fn.text x.loc) | None -> any ())
    | _ -> any () in
  let vals = Array.make (List.length xs) Unknown in
  let arr = Array.of_list xs in
  let given = List.sort_uniq compare order in
  List.iter (fun i -> if i < Array.length arr then vals.(i) <- ev fn arr.(i)) order;
  Array.iteri (fun i y -> if not (List.mem i given) then vals.(i) <- ev fn y) arr;
  let value i = if i < Array.length vals then vals.(i) else Unknown in
  let num i = match value i with Num t -> Some t | _ -> None in
  let obj_at i = match value i with Obj o when has_len (obj fn o).oty -> Some o | _ -> None in
  let length i = Option.map (len_of fn) (obj_at i) in
  let text = fn.text x.loc in
  let since what = Printf.sprintf "%s %s" (line x.loc) what in
  let const n = L.const n in
  let same_len i = made fn x.ty text (length i) in
  (* a new container no longer than argument [i], or as long as [n] says *)
  let part i ?n () =
    match n with
    | Some n -> made fn x.ty text (Some n)
    | None ->
      let top = length i in
      let v = made fn x.ty text None in
      (match (v, top) with Obj o, Some top -> know fn (fun () -> L.sub top (len_of fn o)) | _ -> ());
      v in
  match c with
  | Builtin { bk = Len; _ } when Array.length arr = 1 && (has_len arr.(0).ty || match arr.(0).ty with TTuple _ -> true | _ -> false) -> (
    match (arr.(0).ty, obj_at 0) with
    | TTuple ts, _ -> Num (const (List.length ts))
    | _, o ->
      let n = match o with Some o -> len_of fn o | None -> len_atom fn text in
      (* one that an int of 32 bits does not hold is an OverflowError, and nothing runs after it *)
      if Syntax.Int_mode.narrow () then know fn (fun () -> L.sub (L.const (Int64.to_int (Syntax.Int_mode.max_value ()))) n);
      Num n)
  | Builtin b -> (
    let name = match b.info.bcall with CFunc n | CMethod n -> n | CForm -> "" in
    let eff = Touches.builtin b xs in
    let changes = since ("changes it: " ^ name ^ "()") in
    (* the operations on a container whose effect on its length is known (Touches found that
       they run no code of the program) *)
    let recv = if eff.all then None else obj_at 0 in
    let mutates k = (match recv with Some o -> k o | None -> touch fn (Touches.union eff Touches.resized) ~since:changes) in
    let list0 = Array.length arr > 0 && match arr.(0).ty with TList _ | TByteArray -> true | _ -> false in
    let dict0 = Array.length arr > 0 && match arr.(0).ty with TDict _ -> true | _ -> false in
    let set0 = Array.length arr > 0 && match arr.(0).ty with TSet _ -> true | _ -> false in
    match (b.bk, name) with
    | AssertFail, _ -> fn.live <- false; Unknown
    | Append, _ -> mutates (fun o -> resize fn o ~lo:(const 1) ~hi:(const 1) ~since:changes); Unknown
    | Runtime, "append" when list0 -> mutates (fun o -> resize fn o ~lo:(const 1) ~hi:(const 1) ~since:changes); Unknown
    | Runtime, "insert" when list0 -> mutates (fun o -> resize fn o ~lo:(const 1) ~hi:(const 1) ~since:changes); Unknown
    | Runtime, "pop" when list0 && not eff.all ->
      (if fn.record && Array.length arr = 1 then
         match obj_at 0 with
         | Some o -> ask fn filled "nonempty" arr.(0) (Printf.sprintf "0 < len(%s)" (fn.text arr.(0).loc)) (try let g = L.plus (len_of fn o) (-1) in Option.map (fun c -> (g, c)) (prove fn fn.cur g) with L.Big -> None)
         | None -> ());
      mutates (fun o ->
          know fn (fun () -> L.plus (len_of fn o) (-1));
          resize fn o ~lo:(const (-1)) ~hi:(const (-1)) ~since:changes);
      any ()
    | (DelItem, _ | Runtime, "remove") when list0 && not eff.all ->
      mutates (fun o ->
          know fn (fun () -> L.plus (len_of fn o) (-1));
          resize fn o ~lo:(const (-1)) ~hi:(const (-1)) ~since:changes);
      Unknown
    | Runtime, "extend" when list0 && not eff.all ->
      (match length 1 with
       | Some n -> mutates (fun o -> resize fn o ~lo:n ~hi:n ~since:changes)
       | None -> mutates (fun o -> new_length fn o ~since:changes None));
      Unknown
    | Runtime, "clear" when list0 || dict0 || set0 -> mutates (fun o -> new_length fn o ~since:changes (Some (const 0))); Unknown
    | Runtime, "reverse" when list0 -> mutates (fun o -> resize fn o ~lo:(const 0) ~hi:(const 0) ~since:changes); Unknown
    | Runtime, "sort" when list0 && not eff.all -> mutates (fun o -> resize fn o ~lo:(const 0) ~hi:(const 0) ~since:changes); Unknown
    | (DictSet, _ | Runtime, ("setdefault" | "add")) when (dict0 || set0) && not eff.all ->
      mutates (fun o -> resize fn o ~lo:(const 0) ~hi:(const 1) ~since:changes); any ()
    | (DelItem, _ | Runtime, ("pop" | "pop_or_none" | "remove" | "discard")) when (dict0 || set0) && not eff.all ->
      mutates (fun o -> resize fn o ~lo:(const (-1)) ~hi:(const 0) ~since:changes); any ()
    | _ when b.info.writes_receiver ->
      (match recv with
       | Some o -> new_length fn o ~since:changes None; if eff.fields <> Touches.Names.empty then touch fn eff ~since:changes
       | None -> touch fn eff ~since:changes);
      any ()
    | _ when eff.all -> touch fn eff ~since:(since ("calls " ^ callee_text c)); any ()
    | Runtime, ("copy" | "to_list" | "snakehead::sorted" | "snakehead::to_tuple" | "snakehead::list_as_floats" | "chars") when obj_at 0 <> None -> same_len 0
    | Sorted, _ when obj_at 0 <> None -> same_len 0
    | (StrSlice | Runtime), "slice" when Array.length arr = 3 && obj_at 0 <> None -> (
      (* xs[a:b]: b - a where 0 <= a <= b <= len(xs), a missing bound being 0 or past the end *)
      let n = Option.get (length 0) in
      let missing i = match arr.(i).e with None_ -> true | Int k -> k = Int64.max_int | _ -> false in
      let a = match arr.(1).e with None_ -> Some (const 0) | _ -> num 1 in
      let b = if missing 2 then Some n else match num 2 with
          | Some b when holds fn fn.cur (fun () -> L.sub n b) -> Some b
          | Some b when holds fn fn.cur (fun () -> L.sub b n) -> Some n
          | _ -> None in
      match (a, b) with
      | Some a, Some b when holds fn fn.cur (fun () -> a) && holds fn fn.cur (fun () -> L.sub b a) -> part 0 ~n:(L.sub b a) ()
      | _ -> part 0 ())
    | (StrSlice | Runtime), "slice" when obj_at 0 <> None -> part 0 ()
    | Runtime, ("split" | "rsplit") when Array.length arr >= 2 && (match arr.(1).ty with TStr | TBytes | TByteArray -> true | _ -> false) ->
      (* by a separator: at least the whole, also of an empty str *)
      let v = made fn x.ty text None in
      (match v with Obj o -> know fn (fun () -> L.plus (len_of fn o) (-1)) | _ -> ());
      v
    | Runtime, "snakehead::Int" when Array.length arr = 1 && num 0 <> None -> value 0
    | WrapFixed _, _ when Array.length arr = 1 && num 0 <> None -> result fn x.ty ~name:text (fun () -> num 0)
    | Runtime, ("snakehead::min_of<snakehead::Int>" | "snakehead::max_of<snakehead::Int>") when num 0 <> None && num 1 <> None ->
      let a = Option.get (num 0) and b = Option.get (num 1) in
      note_bounds fn arr.(0) (Num a);
      note_bounds fn arr.(1) (Num b);
      let least_ = name = "snakehead::min_of<snakehead::Int>" in
      let le a b = holds fn fn.cur (fun () -> L.sub b a) in
      if le a b then Num (if least_ then a else b)
      else if le b a then Num (if least_ then b else a)
      else begin
        let range f = match (f a, f b) with Some p, Some q -> Some (p, q) | _ -> None in
        let pick = if least_ then min else max in
        let one g x y = match range g with Some (p, q) -> Some (pick p q) | None -> if x then None else (match (g a, g b) with Some p, None | None, Some p when y -> Some p | _ -> None) in
        (* min's lower bound needs both, its upper bound either; max the other way round *)
        let lo = one (least fn) least_ true and hi = one (greatest fn) (not least_) true in
        let m = L.atom (new_atom ?lo ?hi fn text) in
        List.iter (fun t -> know fn (fun () -> if least_ then L.sub t m else L.sub m t)) [ a; b ];
        Num m
      end
    | Runtime, "snakehead::abs_int" when num 0 <> None ->
      let a = Option.get (num 0) in
      if holds fn fn.cur (fun () -> a) then Num a
      else begin
        (* (-(-2**63) is -2**63 where an int wraps) *)
        match result fn x.ty ~name:text (fun () -> Some (L.neg a)) with
        | Num n when L.equal n (L.neg a) ->
          if holds fn fn.cur (fun () -> n) then Num n
          else begin
            let m = L.atom (new_atom ~lo:0 fn text) in
            know fn (fun () -> L.sub m a);
            know fn (fun () -> L.add m a);
            Num m
          end
        | v ->
          (* [v] is what -a wraps to, and abs(a) is it only where a is below 0: a value of its own, no less than either *)
          let lo, hi = type_bounds x.ty in
          let m = L.atom (pure_atom ?lo ?hi fn ("abs in " ^ ty_name x.ty) a (L.const 0) text) in
          know fn (fun () -> L.sub m a);
          (match v with Num w -> know fn (fun () -> L.sub m w) | _ -> ());
          Num m
      end
    | Ord, _ -> Num (L.atom (new_atom ~lo:0 ~hi:0x10FFFF fn text))
    | (DictLit | SetLit | DictView _), _ -> made fn x.ty text None
    | DivMod TInt, _ when num 0 <> None && num 1 <> None -> (
      let a = Option.get (num 0) and b = Option.get (num 1) in
      let one op = result fn TInt (fun () -> arith fn op a b) in
      match b with
      | { cs = []; k } when k <> 0 -> let q = one A.FloorDiv in Tup [ q; one A.Mod ]
      | _ -> any ())
    | (AnyBox | AnyIs _ | AnyGet _ | Narrow _), _ -> any ()
    | _ ->
      touch fn eff ~since:(since ("calls " ^ callee_text c));
      (* a container a pure built-in gives back may be one it was given *)
      any ())
  | _ ->
    (match !on_call with
     | Some told when fn.record ->
       let length i field =
         let v = match value i, field with
           | Obj r, Some f -> Option.value (FMap.find_opt (r, f) fn.cur.fields) ~default:Unknown
           | v, None -> v
           | _ -> Unknown in
         match v with
         | Obj o when has_len (obj fn o).oty -> max 0 (Option.value (fst (bounds fn fn.cur (len_of fn o))) ~default:0)
         | _ -> 0 in
       told x c ~length
     | _ -> ());
    touch fn (Touches.of_call c xs) ~since:(since ("calls " ^ callee_text c));
    (match c with
     | Ctor _ -> any_value ~fresh:true fn x.ty text
     | _ -> any ())

(* -- conditions ---------------------------------------------------------------------------------------------- *)

(* The states where a condition holds and where it does not, from the current one. *)
and cond fn (c : expr) : state option * state option =
  let unknown () = ignore (ev fn c); (Some fn.cur, Some fn.cur) in
  match c.e with
  | Bool b -> if b then (Some fn.cur, None) else (None, Some fn.cur)
  | Compare (op, a, b) when is_num a.ty && is_num b.ty -> (
    let va = ev fn a in
    let vb = ev fn b in
    match (va, vb) with
    | Num ta, Num tb -> (relate fn fn.cur op ta tb, relate_not fn fn.cur op ta tb)
    | _ -> (Some fn.cur, Some fn.cur))
  | Chain (x :: xs, ops) when List.for_all (fun (y : expr) -> is_num y.ty) (x :: xs) ->
    let rec go va st fails xs ops =
      match (xs, ops) with
      | y :: xs, op :: ops -> (
        fn.cur <- st;
        let vb = ev fn y in
        match (va, vb) with
        | Num ta, Num tb -> (
          let fails = join_opt fn fails (relate_not fn fn.cur op ta tb) in
          match relate fn fn.cur op ta tb with
          | Some st -> go vb st fails xs ops
          | None -> (None, fails))
        | _ -> go vb fn.cur (join_opt fn fails (Some fn.cur)) xs ops)
      | _ -> (Some st, fails) in
    let vx = ev fn x in
    go vx fn.cur None xs ops
  | And xs ->
    List.fold_left (fun (yes, no) y ->
        match yes with
        | None -> (None, no)
        | Some st -> fn.cur <- st; let t, f = cond fn y in (t, join_opt fn no f)) (Some fn.cur, None) xs
  | Or xs ->
    List.fold_left (fun (yes, no) y ->
        match no with
        | None -> (yes, None)
        | Some st -> fn.cur <- st; let t, f = cond fn y in (join_opt fn yes t, f)) (None, Some fn.cur) xs
  | Not y -> let t, f = cond fn y in (f, t)
  | Truth y -> (
    let v = ev fn y in
    touch fn (Touches.truth y.ty) ~since:(line c.loc ^ " tests an object");
    match v with
    | Num t -> (relate fn fn.cur A.NotEq t (L.const 0), relate fn fn.cur A.Eq t (L.const 0))
    | Obj o when has_len y.ty ->
      let n = len_of fn o in
      (assume fn fn.cur (fun () -> L.plus n (-1)), assume fn fn.cur (fun () -> L.neg n))
    | _ -> (Some fn.cur, Some fn.cur))
  | _ -> unknown ()

(* a op b, as facts *)
and relate fn st (op : A.cmpop) a b : state option =
  let le a b st = assume fn st (fun () -> L.sub b a) and lt a b st = assume fn st (fun () -> L.plus (L.sub b a) (-1)) in
  match op with
  | A.Lt -> lt a b st
  | A.LtE -> le a b st
  | A.Gt -> lt b a st
  | A.GtE -> le b a st
  | A.Eq -> Option.bind (le a b st) (le b a)
  | A.NotEq ->
    (* only beside what is known already *)
    if L.equal a b then None
    else if holds fn st (fun () -> L.sub b a) then lt a b st
    else if holds fn st (fun () -> L.sub a b) then lt b a st
    else Some st
  | _ -> Some st

and relate_not fn st op a b =
  match op with
  | A.Lt -> relate fn st A.GtE a b
  | A.LtE -> relate fn st A.Gt a b
  | A.Gt -> relate fn st A.LtE a b
  | A.GtE -> relate fn st A.Lt a b
  | A.Eq -> relate fn st A.NotEq a b
  | A.NotEq -> relate fn st A.Eq a b
  | _ -> Some st

(* -- statements ------------------------------------------------------------------------------------------------ *)

and bind fn (v : var) (x : value) =
  (match x with Obj o when Hashtbl.mem fn.asked_vars v.vid -> Hashtbl.replace fn.asked_objs o () | _ -> ());
  (match x with Obj o when Hashtbl.mem fn.owned v.vid -> (obj fn o).owned <- true | _ -> ());
  let x = match x with
    | Num _ when not (is_num v.vty) -> any_value fn v.vty v.vname
    | x -> x in
  fn.cur <- { fn.cur with vars = IMap.add v.vid x fn.cur.vars }

and block fn (b : stmt list) = List.iter (fun s -> if fn.live then begin let at = fn.at in stmt fn s; fn.at <- at end) b

and store_field fn (o : value) (c : cls) (f : field) (x : value) (l : loc) =
  if Touches.foreign c f then touch fn Touches.all ~since:(line l ^ " stores a host's field")
  else begin
    let mine = match o with Obj r -> Some r | _ -> None in
    let other (r, n) = n <> f.fname || match mine with Some m -> distinct fn m r | None -> false in
    let fields = FMap.filter (fun k _ -> other k) fn.cur.fields in
    let fields = match (mine, x) with
      | Some r, (Num _ | Obj _) when !alone -> FMap.add (r, f.fname) x fields
      | _ -> fields in
    fn.cur <- { fn.cur with fields }
  end

(* an element of [o] stored *)
and store_elem fn (l : expr) (o : value) (t : L.term option) (x : value) =
  match o with
  | Obj r ->
    let mine = (obj fn r).owned in
    let elems = EMap.filter (fun (p, _) _ -> distinct fn r p || (p <> r && (mine || (obj fn p).owned))) fn.cur.elems in
    let elems = match (t, x) with
      | Some t, (Num _ | Obj _) when steady fn r && (match l.ty with TList _ -> true | _ -> false) -> EMap.add (r, t) x elems
      | _ -> elems in
    fn.cur <- { fn.cur with elems }
  | _ -> fn.cur <- { fn.cur with elems = EMap.empty }

and stmt fn (s : stmt) =
  fn.walked <- fn.walked + 1;
  fn.at <- s.sloc;
  let since what = Printf.sprintf "%s %s" (line s.sloc) what in
  match s.s with
  | Assign (v, x) -> let r = ev fn x in bind fn v r
  | AugLocal (v, op, x) -> (
    let old = { e = Local v; ty = v.vty; loc = s.sloc } in
    let vo = ev fn old in
    let vx = ev fn x in
    ask_operands fn op x vx;
    match (vo, vx) with
    (* (a fixed width converts an int before it divides by it) *)
    | Num _, Num _ when (match v.vty with TFixed _ -> (op = A.FloorDiv || op = A.Mod) && not (equal_ty x.ty v.vty) | _ -> false) ->
      bind fn v (any_value fn v.vty v.vname)
    | Num a, Num b when is_num v.vty ->
      note_bounds fn x vx;
      let r = result fn v.vty ~name:v.vname ~smaller:(shrinks op b) (fun () -> arith fn op a b) in
      (match r with
       | Num t when fn.record && !Syntax.Int_mode.bigint && v.vty = TInt ->
         let one k t =
           let node = node_aug (s.id, k) in
           if L.is_const t then begin let r = (Some t.L.k, Some t.k) in log_bounds ~node fn fn.cur t r (None, None); r end
           else bounds ~node fn fn.cur t in
         let hull (l, h) (l', h') = ((match (l, l') with Some a, Some b -> Some (min a b) | _ -> None), match (h, h') with Some a, Some b -> Some (max a b) | _ -> None) in
         let n = (one `Old a, one `New t) in
         Hashtbl.replace aug_bounds s.id (match Hashtbl.find_opt aug_bounds s.id with Some (p, q) -> (hull p (fst n), hull q (snd n)) | None -> n)
       | _ -> ());
      bind fn v r
    | _ when is_num v.vty -> bind fn v (any_value fn v.vty v.vname)
    | Obj o, _ when (match v.vty with TList _ | TByteArray -> true | _ -> false) -> (
      (* the container itself changes *)
      let since = since (Printf.sprintf "changes `%s` in place" v.vname) in
      match (op, vx) with
      | A.Add, Obj y when has_len (obj fn y).oty -> let n = len_of fn y in resize fn o ~lo:n ~hi:n ~since
      | _ -> new_length fn o ~since None)
    | _ ->
      let len = match (op, vo, vx) with
        | A.Add, Obj a, Obj b when has_len (obj fn a).oty && has_len (obj fn b).oty -> (try Some (L.add (len_of fn a) (len_of fn b)) with L.Big -> None)
        | _ -> None in
      touch fn (Touches.of_block [ { s with s = AugLocal (v, op, { x with e = None_ }) } ]) ~since:(since (Printf.sprintf "changes `%s` in place" v.vname));
      (match v.vty with
       | TStr | TBytes | TTupleOf _ -> bind fn v (made fn v.vty v.vname len)
       | TDict _ | TSet _ -> (match vo with Obj o -> new_length fn o ~since:(since "changes it in place") None | _ -> ())
       | t -> bind fn v (any_value fn t v.vname)))
  | SetField (o, c, f, x) ->
    let vx = ev fn x in
    let vo = ev fn o in
    store_field fn vo c f vx s.sloc
  | AugField (o, c, f, op, x) -> (
    let vo = ev fn o in
    let ty = match o.ty with TClass k -> Types.member_ty k f.fty | _ -> f.fty in
    let old = ev fn { e = Field (o, c, f); ty; loc = s.sloc } in
    let vx = ev fn x in
    ask_operands fn op x vx;
    match (old, vx) with
    | Num a, Num b when is_num ty && not (match ty with TFixed _ -> (op = A.FloorDiv || op = A.Mod) && not (equal_ty x.ty ty) | _ -> false) ->
      store_field fn vo c f (result fn ty ~name:("." ^ f.fname) (fun () -> arith fn op a b)) s.sloc
    | Obj l, _ when (match ty with TList _ | TByteArray -> true | _ -> false) -> (
      let since = since (Printf.sprintf "changes the field `%s` in place" f.fname) in
      match (op, vx) with
      | A.Add, Obj y when has_len (obj fn y).oty -> let n = len_of fn y in resize fn l ~lo:n ~hi:n ~since
      | _ -> new_length fn l ~since None)
    | _ ->
      touch fn (Touches.of_block [ { s with s = AugField ({ o with e = None_ }, c, f, op, { x with e = None_ }) } ]) ~since:(since (Printf.sprintf "changes the field `%s`" f.fname));
      store_field fn vo c f Unknown s.sloc)
  | SetIndex (l, i, x) -> (
    let vx = ev fn x in
    let vl = ev fn l in
    let vi = ev fn i in
    match (vl, vi, l.ty) with
    | Obj o, Num t, (TList _ | TByteArray) -> ask_index fn l i o t; store_elem fn l vl (Some t) vx
    | Obj o, _, TDict _ ->
      touch fn { (Touches.of_block [ { s with s = SetIndex ({ l with e = None_ }, { i with e = None_ }, { x with e = None_ }) } ]) with lens = false } ~since:(since "stores under a key");
      resize fn o ~lo:(L.const 0) ~hi:(L.const 1) ~since:(since "stores under a key")
    | _ -> touch fn (Touches.of_block [ { s with s = SetIndex ({ l with e = None_ }, { i with e = None_ }, { x with e = None_ }) } ]) ~since:(since "stores an item"); store_elem fn l vl None Unknown)
  | AugIndex (l, i, op, x) -> (
    let vl = ev fn l in
    let vi = ev fn i in
    (* read before x is evaluated, stored after it *)
    (match (vl, vi) with Obj o, Num t when indexable l.ty -> ask_index fn l i o t | _ -> ());
    let vx = ev fn x in
    ask_operands fn op x vx;
    (match (vl, vi) with Obj o, Num t when indexable l.ty -> ask_index fn l i o t | _ -> ());
    touch fn (Touches.of_block [ { s with s = AugIndex ({ l with e = None_ }, { i with e = None_ }, op, { x with e = None_ }) } ]) ~since:(since "changes an item in place");
    match (vl, l.ty) with
    | Obj _, (TList _ | TByteArray) -> store_elem fn l vl None Unknown
    | _ -> fn.cur <- { fn.cur with elems = EMap.empty })
  | Unpack (vs, x) -> (
    match ev fn x with
    | Tup xs when List.length xs = List.length vs -> List.iter2 (bind fn) vs xs
    | v ->
      (match v with
       | Obj o when has_len (obj fn o).oty ->
         (* as many items as names, or it raised *)
         let n = len_of fn o and k = List.length vs in
         know fn (fun () -> L.plus n (-k));
         know fn (fun () -> L.plus (L.neg n) k)
       | _ -> ());
      List.iter (fun (v : var) -> bind fn v (any_value fn v.vty v.vname)) vs)
  | ExprStmt x -> ignore (ev fn x)
  | If (c, a, b) ->
    let yes, no = cond fn c in
    let side st body = go fn st; if fn.live then block fn body; if fn.live then Some fn.cur else None in
    let after_a = side yes a in
    let after_b = side no b in
    go fn (join_opt fn (Option.map (prune fn s) after_a) (Option.map (prune fn s) after_b))
  | While (c, body) ->
    loop fn s ~target:None ~pass:None ~first:(fun () -> []) ~step:(fun () ->
        let yes, no = cond fn c in
        go fn yes;
        if fn.live then block fn body;
        no)
  | ForRange (v, start, stop, k, body) when Int64.compare (Int64.abs k) (Int64.of_int L.max_factor) < 0 && k <> Int64.min_int ->
    for_range fn s v start stop (Int64.to_int k) body
  | ForRange (v, start, stop, _, body) ->
    (* a step no term holds: nothing is known of the counter *)
    ignore (ev fn start);
    ignore (ev fn stop);
    loop fn s ~target:(Some v) ~pass:None ~first:(fun () -> []) ~step:(fun () ->
        let exit = Some fn.cur in
        bind fn v (any_value fn v.vty v.vname);
        block fn body;
        exit)
  | ForList (v, xs, body) ->
    let vx = ev fn xs in
    let sized = has_len xs.ty || match xs.ty with TTuple _ | TDictView _ -> true | _ -> false in
    let t = L.atom (new_atom ~lo:0 ~hi:(if sized then len_max else const_max) fn ("the pass of line " ^ string_of_int s.sloc.line)) in
    let counted = match (vx, xs.ty) with Obj o, (TList _ | TStr | TBytes | TByteArray | TTupleOf _) when has_len (obj fn o).oty -> Some o | _ -> None in
    Option.iter (fun o -> ignore (len_of fn o)) counted;
    loop fn s ~target:(Some v) ~pass:(Some t)
      ~first:(fun () -> match counted with Some o when steady fn o -> terms [ (fun () -> L.sub (len_of fn o) t) ] | _ -> [])
      ~step:(fun () ->
          let exit = match counted with
            | Some o -> let n = len_of fn o in assume fn fn.cur (fun () -> L.sub t n)
            | None -> Some fn.cur in
          Option.iter (fun o -> know fn (fun () -> L.plus (L.sub (len_of fn o) t) (-1))) counted;
          bind fn v (match counted with
              | Some o when steady fn o -> elem fn (o, t) (fun () -> item fn xs.ty v.vty v.vname)
              | _ -> item fn xs.ty v.vty v.vname);
          block fn body;
          exit)
  | ForIter (v, g, body) ->
    ignore (ev fn g);
    let resumed = Touches.of_resumption g in
    loop fn s ~target:(Some v) ~pass:None ~first:(fun () -> []) ~step:(fun () ->
        touch fn resumed ~since:(since "resumes an iterator");
        let exit = Some fn.cur in
        bind fn v (any_value fn v.vty v.vname);
        block fn body;
        exit)
  | Return x -> Option.iter (fun x -> ignore (ev fn x)) x; fn.live <- false
  | Raise (x, _) -> Option.iter (fun x -> ignore (ev fn x)) x; fn.live <- false
  | Break -> (match fn.frames with f :: _ -> f.breaks <- fn.cur :: f.breaks | [] -> ()); fn.live <- false
  | Continue -> (match fn.frames with f :: _ -> f.conts <- fn.cur :: f.conts | [] -> ()); fn.live <- false
  | Try (body, hs, orelse, fin) ->
    let before = fn.cur in
    let havoc () = ended_by fn before [ s ] in
    (* a break or a continue that leaves through the finally runs it first *)
    let inner = { breaks = []; conts = [] } in
    let outer = fn.frames in
    if outer <> [] then fn.frames <- inner :: outer;
    block fn body;
    let after = if fn.live then (if orelse = [] then Some fn.cur else begin block fn orelse; if fn.live then Some fn.cur else None end) else None in
    let handled = List.map (fun h ->
        fn.cur <- havoc ();
        fn.live <- true;
        block fn h.hbody;
        if fn.live then Some fn.cur else None) hs in
    fn.frames <- outer;
    let through st = if fin = [] then st else ended_by fn st fin in
    (match outer with
     | f :: _ ->
       f.breaks <- List.map through inner.breaks @ f.breaks;
       f.conts <- List.map through inner.conts @ f.conts
     | [] -> ());
    let ends = List.filter_map Fun.id (after :: handled) in
    if fin = [] then go fn (join_all fn ends)
    else begin
      fn.cur <- havoc ();
      fn.live <- true;
      block fn fin;
      if fn.live && ends = [] then fn.live <- false
    end
  | With (m, v, enter, exit, body) ->
    ignore (ev fn m);
    touch fn (Touches.of_method enter) ~since:(since "enters a with");
    let before = fn.cur in
    Option.iter (fun (v : var) -> bind fn v (any_value fn v.vty v.vname)) v;
    let left = Touches.of_method exit in
    let leave () = touch fn left ~since:(since "leaves a with") in
    let inner = { breaks = []; conts = [] } in
    let outer = fn.frames in
    if outer <> [] then fn.frames <- inner :: outer;
    block fn body;
    let after = if fn.live then begin leave (); Some fn.cur end else None in
    fn.frames <- outer;
    let through st = state_after fn st leave in
    (match outer with
     | f :: _ ->
       f.breaks <- List.map through inner.breaks @ f.breaks;
       f.conts <- List.map through inner.conts @ f.conts
     | [] -> ());
    (* an __exit__ that may swallow what the body raised *)
    if exit_may_swallow m exit then go fn (join_opt fn after (Some (through (ended_by fn before [ s ])))) else go fn after
  | Yield (x, v) | YieldFrom (x, v) | Await (x, v) ->
    ignore (ev fn x);
    touch ~every:true fn Touches.all ~since:(since "waits: other code runs");
    Option.iter (fun (v : var) -> bind fn v (any_value fn v.vty v.vname)) v
  | BaseInit (_, xs, _) ->
    List.iter (fun x -> ignore (ev fn x)) xs;
    touch fn (Touches.of_block [ (match s.s with BaseInit (m, xs, o) -> { s with s = BaseInit (m, List.map (fun (x : expr) -> { x with e = None_ }) xs, o) } | _ -> s) ])
      ~since:(since "runs a base class's __init__")
  | Pass | SuperInit -> ()

(* [st] with every binding ended that these statements may end *)
and ended_by fn st (b : stmt list) : state =
  let t = Touches.of_block b in
  let st = state_after fn (ended fn st t ~own:true ~since:"a statement that may have run changes it") (fun () ->
      List.iter (fun (v : var) -> fn.cur <- { fn.cur with vars = IMap.add v.vid (any_value fn v.vty v.vname) fn.cur.vars }) (List.concat_map defined b);
      if t.all || t.globals then end_globals fn ~every:t.all !globals) in
  st

(* the variables a statement or one inside it may assign *)
and defined (s : stmt) : var list = fold_stmt (fun acc s -> binds s @ acc) [] s

(* -- loops (section 5) --------------------------------------------------------------------------------------------- *)

(* for v in range(a, b, k): at pass t, counted from 0, v is a + k*t *)
and for_range fn (s : stmt) (v : var) start stop k body =
  (* reversed(range(a, b, j)) starts at its last value, which is at most b - 1 where there is
     one, and is not known where there is none *)
  let first, exact = match start.e with
    | Call (Builtin { bk = RangeLast; _ }, [ a; b; j ], _) ->
      ignore (ev fn a);
      let vb = ev fn b in
      ignore (ev fn j);
      ((match (vb, Types.const_value j) with
          | Num b, Some 1L -> `Is (fun () -> L.plus b (-1))
          | Num b, Some n when Int64.compare n 0L > 0 -> `Below (fun () -> L.plus b (-1))
          | _ -> `Unknown), false)
    | _ -> ((match ev fn start with Num a -> `Is (fun () -> a) | _ -> `Unknown), true) in
  let vstop = ev fn stop in
  if exact then (match first with `Is a -> note_bounds fn start (Num (a ())) | _ -> ());
  note_bounds fn stop vstop;
  let t = L.atom (new_atom ~lo:0 fn ("the pass of line " ^ string_of_int s.sloc.line)) in
  let unknown = L.atom (new_atom fn v.vname) in
  let a = match first with `Is a -> (try a () with L.Big -> unknown) | _ -> unknown in
  let b = match vstop with Num b -> b | _ -> L.atom (new_atom fn "the stop") in
  let at t = L.add a (L.scale k t) in
  (* that the range is not used up at the value x: x < b, or x > b *)
  let inside x = if k > 0 then L.plus (L.sub b x) (-1) else L.plus (L.sub x b) (-1) in
  let runs = holds fn fn.cur (fun () -> inside a) in
  let assigned = List.exists (fun (w : var) -> w.vid = v.vid) (List.concat_map defined body) in
  loop fn s ~target:(Some v) ~pass:(Some t)
    ~first:(fun () -> if exact then terms [ (fun () -> L.plus (inside (at t)) (abs k)) ] else [])
    ~step:(fun () ->
        let exit =
          match (if exact then assume fn fn.cur (fun () -> L.plus (L.neg (inside (at t))) (-1)) else Some fn.cur) with
          | Some st ->
            let st = state_after fn st (fun () ->
                (* the last value, where there was a pass and the body assigns no other *)
                bind fn v (match at (L.plus t (-1)) with x when runs && exact && not assigned -> Num x | _ | exception L.Big -> any_value fn v.vty v.vname)) in
            Some st
          | None -> None in
        (match first with `Below top -> know fn (fun () -> L.sub (top ()) a) | _ -> ());
        know fn (fun () -> inside (at t));
        bind fn v (match at t with x -> Num x | exception L.Big -> any_value fn v.vty v.vname);
        block fn body;
        exit)

(* The comparisons and the indexes written in a loop, for its candidates. *)
and written (s : stmt) : (expr * expr) list * (expr * expr) list =
  let cmps = ref [] and idx = ref [] and nc = ref 0 and ni = ref 0 in
  let cmp a b = if !nc < 16 && is_num a.ty && is_num b.ty then begin incr nc; cmps := (a, b) :: !cmps end in
  let rec index l (i : expr) =
    if !ni < 16 && indexable l.ty then begin
      incr ni;
      idx := (l, i) :: !idx;
      (* table[h ^ b] is inside where h and b are, of a table as long as a power of two *)
      match i.e with Arith (A.(BitOr | BitXor), a, b) -> index l a; index l b | _ -> ()
    end in
  let rec e (x : expr) =
    (match x.e with
     | Compare (A.(Lt | LtE | Gt | GtE | NotEq | Eq), a, b) -> cmp a b
     | Chain (xs, _) -> ignore (List.fold_left (fun p x -> cmp p x; x) (List.hd xs) (List.tl xs))
     | Index (l, i) -> index l i
     | _ -> ());
    List.iter e (children x) in
  iter_stmt (fun (s : stmt) ->
      (match s.s with SetIndex (l, i, _) | AugIndex (l, i, _, _) -> index l i | _ -> ());
      List.iter e (stmt_exprs s)) s;
  (List.rev !cmps, List.rev !idx)

(* what a loop reads and changes by name, so that the first round knows it: the fields it reads,
   bound before the loop, and the containers and fields it changes itself *)
and named fn (s : stmt) : slot list =
  let out = ref [] in
  let add x = if not (List.mem x !out) then out := x :: !out in
  let receiver (r : expr) = match peek_value fn r with Some (Obj o) when has_len (obj fn o).oty && steady fn o -> ignore (len_of fn o); add (Len o) | _ -> () in
  let rec e (x : expr) =
    List.iter e (children x);
    match x.e with
    | Field (o, c, f) when (not (Touches.foreign c f)) && !alone -> (
      match peek_value fn o with
      | Some (Obj r) -> ignore (bound fn (r, f.fname) (fun () -> any_value fn x.ty (fn.text x.loc)))
      | _ -> ())
    | Call (Builtin { info = { writes_receiver = true; _ }; _ }, r :: _, _) -> receiver r
    | _ -> ()
  (* the lengths it asks for, so that each has a number before the loop *)
  and lengths (x : expr) =
    List.iter lengths (children x);
    if has_len x.ty then match peek_value fn x with Some (Obj o) when has_len (obj fn o).oty && steady fn o -> ignore (len_of fn o) | _ -> () in
  iter_stmt (fun (s : stmt) ->
      List.iter e (stmt_exprs s);
      List.iter lengths (stmt_exprs s);
      match s.s with
      | AugField (o, _, f, _, _) | SetField (o, _, f, _) -> (
        match peek_value fn o with
        | Some (Obj r) when FMap.mem (r, f.fname) fn.cur.fields -> add (Fld (r, f.fname))
        | _ -> ())
      | _ -> ()) s;
  !out

(* A loop. [target]: its variable, which [step] binds; [pass]: the atom that counts the passes;
   [first]: candidates of its own, at the head; [step]: from the state at the head, one pass:
   the state where the loop ends by itself, and in [fn] the one at the end of the body. *)
and loop fn (s : stmt) ~(target : var option) ~(pass : L.term option) ~first ~step =
  let record = fn.record and outer = fn.frames in
  let run head =
    let f = { breaks = []; conts = [] } in
    fn.cur <- head;
    fn.live <- true;
    fn.frames <- f :: outer;
    let exit = step () in
    let ends = (if fn.live then [ fn.cur ] else []) @ f.conts in
    fn.frames <- outer;
    (exit, f.breaks, ends) in
  let finish (exit, breaks, _) = go fn (join_all fn (List.map (prune fn s) (Option.to_list exit @ List.rev breaks))) in
  let given_up () = fn.walked > max_walked || !L.spent > !budget in
  let before = fn.cur in
  let once () = fn.record <- record; finish (run (ended_by fn before [ s ])) in
  if given_up () then once ()
  else begin
    fn.record <- false;
    let known = named fn s in
    let entry = fn.cur in
    (* the atoms numbered up to here are the same at every pass *)
    let oldest = fn.next in
    let vars_in = defined s @ !globals in
    let is_target vid = match target with Some v -> v.vid = vid | None -> false in
    let touched = Touches.of_block [ s ] in
    let elems = if touched.elems || touched.lens || touched.all then EMap.empty else entry.elems in
    (* The bindings the loop changes, each with its value at the head: a new atom or object, or
       none where a pass may leave nothing known. [nums]: the new atoms, each with its value
       before the loop and how to read its value at the end of a pass. *)
    let slots : (slot, value option) Hashtbl.t = Hashtbl.create 16 in
    let nums : (int * slot * L.term * (state -> L.term option)) list ref = ref [] in
    let obj_lens = ref IMap.empty in
    let look slot (st : state) = match slot with
      | Var v -> IMap.find_opt v st.vars
      | Len o -> Option.map (fun t -> Num t) (known_len fn st o)
      | Fld k -> FMap.find_opt k st.fields in
    let var v = List.find_opt (fun (w : var) -> w.vid = v) vars_in in
    let slot_name = function
      | Var v -> (match var v with Some w -> w.vname | None -> "a value")
      | Len o -> "len(" ^ (obj fn o).oname ^ ")"
      | Fld (r, n) -> (obj fn r).oname ^ "." ^ n in
    let since = Printf.sprintf "the loop of %s changes it" (line s.sloc) in
    let nothing slot = match slot with
      | Var v -> (match var v with
          | Some w ->
            fn.cur <- entry;
            let x = any_value ~since fn w.vty w.vname in
            Some x
          | None -> Some Unknown)
      | Len o -> Hashtbl.replace fn.gone o since; None
      | Fld _ -> None in
    let open_slot slot =
      let name = slot_name slot in
      let asked = match slot with
        | Var v -> Hashtbl.mem fn.asked_vars v
        | Len o -> Hashtbl.mem fn.asked_objs o
        | Fld (_, n) -> Hashtbl.mem fn.asked_fields n in
      let num ?lo ?hi name before read =
        match before with
        | _ when not asked -> let p = new_atom ~since ?lo ?hi fn name in Hashtbl.replace fn.unset p (); L.atom p
        | { L.cs = [ (a, 1) ]; k = 0 } when Hashtbl.mem fn.unset a ->
          let p = new_atom ~since ?lo ?hi fn name in
          Hashtbl.replace fn.unset p ();
          L.atom p
        | _ ->
          let p = new_atom ~since ?lo ?hi fn name in
          nums := (p, slot, before, read) :: !nums;
          L.atom p in
      let v = match look slot entry with
        | Some (Num t) ->
          let lo, hi = match slot with
            | Len _ -> (Some 0, Some len_max)
            | Var v -> (match var v with Some w -> type_bounds w.vty | None -> (None, None))
            | Fld _ -> (None, None) in
          Some (Num (num ?lo ?hi name t (fun st -> match look slot st with Some (Num t) -> Some t | _ -> None)))
        | Some (Obj o) ->
          let i = obj fn o in
          let p = new_obj fn i.oty name in
          if asked then Hashtbl.replace fn.asked_objs p ();
          (obj fn p).owned <- (match slot with Var v -> Hashtbl.mem fn.owned v | _ -> false);
          Option.iter (fun n ->
              let t = num ~lo:0 ~hi:len_max ("len(" ^ name ^ ")") n (fun st ->
                  match look slot st with Some (Obj q) -> known_len fn st q | _ -> None) in
              if Touches.resizable i.oty then obj_lens := IMap.add p t !obj_lens else (obj fn p).fixed <- Some t) (known_len fn entry o);
          Some (Obj p)
        | Some (Tup _ | Unknown) -> nothing slot
        | None ->
          (* not assigned yet, or not since it was last read: as a local with no value *)
          let v = nothing slot in
          (match v with Some (Num { cs = [ (a, _) ]; _ }) -> Hashtbl.replace fn.unset a () | _ -> ());
          v in
      Hashtbl.replace slots slot v in
    let close_slot slot =
      nums := List.filter (fun (_, sl, _, _) -> sl <> slot) !nums;
      Hashtbl.replace slots slot (nothing slot) in
    (* the loop's variable at the head: its value before the loop, or what the last pass left *)
    let at_head = Option.map (fun (v : var) ->
        fn.cur <- entry;
        (v.vid, any_value ~since fn v.vty v.vname)) target in
    let head () =
      let entry = match at_head with Some (v, x) -> { entry with vars = IMap.add v x entry.vars } | None -> entry in
      Hashtbl.fold (fun slot v (st : state) ->
          match (slot, v) with
          | Var x, Some v -> { st with vars = IMap.add x v st.vars }
          | Var x, None -> { st with vars = IMap.remove x st.vars }
          | Len o, Some (Num t) -> { st with lens = IMap.add o t st.lens }
          | Len o, _ -> { st with lens = IMap.remove o st.lens }
          | Fld k, Some v -> { st with fields = FMap.add k v st.fields }
          | Fld k, None -> { st with fields = FMap.remove k st.fields }) slots
        { entry with elems; lens = IMap.union (fun _ x _ -> Some x) !obj_lens entry.lens } in
    let subst ~num ~passes = L.subst (fun a ->
        match pass with
        | Some { cs = [ (p, 1) ]; _ } when p = a -> Some (passes ())
        | _ -> List.find_map (fun (p, _, before, read) -> if p = a then num before read else None) !nums) in
    let at_entry = subst ~num:(fun before _ -> Some before) ~passes:(fun () -> L.const 0) in
    let after_pass st = subst ~num:(fun _ read -> read st) ~passes:(fun () -> L.plus (Option.get pass) 1) in
    let cmps, idx = written s in
    (* what may hold at the head of every pass; it holds before the first *)
    let candidates () =
      fn.cur <- head ();
      let ns = List.rev_map (fun (p, _, before, _) -> (L.atom p, before)) !nums in
      let own = List.concat_map (fun (p, b) -> restated entry b p) ns in
      let moved = List.concat_map (fun (p, b) -> terms [ (fun () -> p); (fun () -> L.sub p b); (fun () -> L.sub b p) ]) ns in
      let said = List.concat_map (fun (a, b) ->
          match (peek fn a, peek fn b) with
          | Some a, Some b ->
            terms [ (fun () -> L.sub b a); (fun () -> L.sub a b); (fun () -> L.plus (L.sub b a) 1); (fun () -> L.plus (L.sub a b) 1) ]
          | _ -> []) cmps in
      let indexed = List.concat_map (fun ((l : expr), i) ->
          match (peek_value fn l, peek fn i) with
          | Some (Obj o), Some t when known_len fn fn.cur o <> None ->
            let n = Option.get (known_len fn fn.cur o) in
            terms [ (fun () -> L.plus (L.sub n t) (-1)); (fun () -> L.sub n t); (fun () -> t) ]
          | _ -> []) idx in
      let pairs f = List.concat_map (fun (p, bp) -> List.concat_map (fun (q, bq) -> if p = q then [] else terms (f (p, bp) (q, bq))) ns) ns in
      let ordered = if List.length ns > 6 then [] else pairs (fun (p, _) (q, _) -> [ (fun () -> L.sub q p) ]) in
      let counted = match pass with
        | None -> []
        | Some t -> List.concat_map (fun (p, b) ->
            let d () = L.sub p b in
            terms [ (fun () -> L.sub (d ()) t); (fun () -> L.sub t (d ())); (fun () -> L.add (d ()) t) ]) ns in
      let together = if List.length ns > 5 then [] else pairs (fun (p, bp) (q, bq) ->
          let d () = L.sub p bp and e () = L.sub q bq in
          [ (fun () -> L.sub (d ()) (e ())); (fun () -> L.add (d ()) (e ())); (fun () -> L.neg (L.add (d ()) (e ()))) ]) in
      (* one that counts the steps of two others (a merge) *)
      let summed = match ns with
        | [ x; y; z ] ->
          let sum (p, bp) (q, bq) (r, br) =
            let d () = L.sub (L.sub p bp) (L.add (L.sub q bq) (L.sub r br)) in
            terms [ d; (fun () -> L.neg (d ())) ] in
          sum x y z @ sum y x z @ sum z x y
        | _ -> [] in
      let all = dedupe (first () @ moved @ own @ said @ indexed @ ordered @ counted @ together @ summed) in
      (* of atoms that have a value at each pass: the new ones, and those from before the loop *)
      let new_ a = List.exists (fun (p, _, _, _) -> p = a) !nums in
      let changes a = new_ a || (match pass with Some { cs = [ (p, _) ]; _ } -> p = a | _ -> false) in
      let fit (c : L.term) = List.for_all (fun a -> a <= oldest || new_ a) (L.atoms c) && List.exists changes (L.atoms c) in
      let n = ref 0 in
      List.filter (fun c -> !n < max_candidates && fit c && seems fn entry (fun () -> at_entry c) && (incr n; true)) all in
    List.iter (fun (v : var) -> if not (is_target v.vid || Hashtbl.mem slots (Var v.vid)) then open_slot (Var v.vid)) (List.rev (defined s));
    List.iter (fun k -> if not (Hashtbl.mem slots k) then open_slot k) (List.rev known);
    (* the bindings at the end of a pass that are not what they were at its head *)
    let changed (h : state) (e : state) =
      let out = ref [] in
      let see slot = if not (Hashtbl.mem slots slot) then out := slot :: !out in
      IMap.iter (fun v x -> if not (is_target v || (match IMap.find_opt v e.vars with Some y -> same x y | None -> false)) then see (Var v)) h.vars;
      IMap.iter (fun o x -> if not (IMap.mem o !obj_lens || (match IMap.find_opt o e.lens with Some y -> L.equal x y | None -> false)) then see (Len o)) h.lens;
      FMap.iter (fun k x -> if not (match FMap.find_opt k e.fields with Some y -> same x y | None -> false) then see (Fld k)) h.fields;
      !out in
    let rec round n cands =
      if n > max_rounds || given_up () then once ()
      else begin
        let h = List.fold_left (fun st c -> Option.value (assume fn st (fun () -> c)) ~default:st) (head ()) cands in
        let (_, _, ends) as r = run h in
        match List.sort_uniq compare (List.concat_map (changed h) ends) with
        | _ :: _ as more ->
          (* one a pass may leave without a value has none at the head *)
          List.iter (fun k -> if List.exists (fun e -> look k e = None) ends then close_slot k else open_slot k) more;
          round (n + 1) (candidates ())
        | [] -> (
          let lost = List.filter_map (fun (_, slot, _, read) -> if List.exists (fun e -> read e = None) ends then Some slot else None) !nums in
          match List.sort_uniq compare lost with
          | _ :: _ as lost -> List.iter close_slot lost; round (n + 1) (candidates ())
          | [] ->
            (* an end the candidates themselves rule out is not reached while they hold: it asks nothing
               of them (a question from facts that cannot all hold is not answered) *)
            let values = List.concat_map (fun (p, _, _, _) -> [ L.atom p; L.neg (L.atom p) ]) !nums in
            let reached = List.filter (fun e -> !L.spent > !budget || L.impossible (hypotheses fn e ~wide:false values) = None) ends in
            let kept = List.filter (fun c -> List.for_all (fun e -> seems fn e (fun () -> after_pass e c)) reached) cands in
            if List.length kept < List.length cands then round (n + 1) kept
            else begin
              fn.record <- record;
              if not record then finish r
              else begin
                let kept_log = Option.map (fun (log : C.func) -> (log.goals, log.meets, log.complete)) fn.log in
                let number = Option.map number_meet fn.log in
                Option.iter (fun log -> from_meet log (Option.get number) ~before:entry h cands) fn.log;
                let (_, _, ends) as r = run h in
                (* The same walk as the one the facts were tested on, unless a limit was passed since: then what
                   this one left is tested as well, and where it does not have the facts the loop is walked
                   again without any (an operation asked twice keeps the weaker answer). *)
                let same_shape = List.for_all (fun e -> changed h e = []) ends && List.for_all (fun (_, _, _, read) -> List.for_all (fun e -> read e <> None) ends) !nums in
                if not (same_shape && ((not (given_up ())) || List.for_all (fun e -> List.for_all (fun c -> seems fn e (fun () -> after_pass e c)) cands) ends)) then begin
                  Option.iter (fun (log : C.func) ->
                      let goals, meets, complete = Option.get kept_log in
                      log.goals <- goals;
                      log.meets <- meets;
                      log.complete <- complete) fn.log;
                  once ()
                end
                else begin
                Option.iter (fun log ->
                    fn.at <- s.sloc;
                    let refuted e = Option.bind (aside (fun () -> L.impossible (hypotheses fn e ~wide:false values))) (explained fn log e) in
                    let unreached = List.map refuted ends in
                    let value read = List.map (fun e -> match read e with Some t -> t | None -> log.C.complete <- false; L.const 0) ends in
                    let atoms = List.rev_map (fun (p, _, before, read) -> (p, before :: value read)) !nums in
                    let atoms = match pass with
                      | Some ({ cs = [ (p, 1) ]; _ } as t) -> (p, L.const 0 :: List.map (fun _ -> L.plus t 1) ends) :: atoms
                      | _ -> atoms in
                    let kept = List.map (fun c ->
                        (c, Some (entry, fun () -> at_entry c)
                            :: List.map2 (fun e u -> if u <> None then None else Some (e, fun () -> after_pass e c)) ends unreached)) cands in
                    log_meet fn log "loop" s.sloc ~number:(Option.get number) ~age:oldest ~atoms ~unreached:(None :: unreached) h ~own:[] kept) fn.log;
                finish r
                end
              end
            end)
      end in
    round 1 (candidates ())
  end

(* -- a function ------------------------------------------------------------------------------------------------------ *)

(* The locals whose container never leaves the function: each assigned only new ones (a
   display, a comprehension, a copy, a concatenation), and named only to index it, take its
   length, loop over it, call a method that keeps no reference to it, print it, or return it. *)
let owned_vars ~(params : var list) (body : stmt list) =
  let out = Hashtbl.create 8 and bad = Hashtbl.create 8 in
  let spoil (v : var) = Hashtbl.replace bad v.vid () in
  let rec makes (x : expr) = match x.e with
    | ListLit _ -> true
    (* a comprehension's list; not what an assignment expression gives (`x := e`), an e that may be anyone's *)
    | Comp (b, v) -> List.exists (fun (s : stmt) -> match s.s with Assign (w, x) -> w.vid = v.vid && makes x | _ -> false) b
    | Arith ((A.Add | Mult), _, _) -> true
    | Call (Builtin { bk = DictLit | SetLit | Sorted; _ }, _, _) -> true
    | Call (Builtin { bk = Runtime; info = { bcall = (CMethod ("copy" | "slice") | CFunc "snakehead::sorted"); _ } }, _, _) -> true
    | IfExp (_, a, b) -> makes a && makes b
    | _ -> false in
  let quiet (b : builtin) = match b.bk with
    | Len | Append | DictSet | DelItem | Contains _ | Print _ | StrOf | ReprOf | Sorted -> true
    | Runtime -> (match b.info.bcall with
        | CMethod ("append" | "insert" | "pop" | "extend" | "remove" | "clear" | "reverse" | "sort" | "copy" | "slice" | "set_slice" | "erase_slice"
                  | "index" | "count" | "get" | "setdefault" | "add" | "discard" | "join") | CFunc ("snakehead::sorted" | "snakehead::list_sum" | "snakehead::list_fsum" | "snakehead::list_min" | "snakehead::list_max") -> true
        | _ -> false)
    | _ -> false in
  let rec e (x : expr) =
    match x.e with
    | Local v -> spoil v
    | Index ({ e = Local _; _ }, i) -> e i
    | Truth { e = Local _; _ } -> ()
    | Call (Builtin b, { e = Local v; _ } :: rest, _) when quiet b && Touches.plain v.vty -> List.iter e rest
    | Call (Builtin { bk = Len | Append; _ }, { e = Local _; _ } :: rest, _) -> List.iter e rest
    | Closure f -> List.iter spoil f.captures
    | Comp (b, v) -> List.iter st b; spoil v   (* its value goes where the expression's does *)
    | _ -> List.iter e (children x)
  and st (s : stmt) =
    (match s.s with
     | Assign (v, x) ->
       if makes x && Touches.resizable v.vty && has_len v.vty && not v.boxed && v.vglobal = None then Hashtbl.replace out v.vid () else spoil v;
       e x
     | SetIndex ({ e = Local _; _ }, i, x) | AugIndex ({ e = Local _; _ }, i, _, x) -> e i; e x
     | Return (Some { e = Local _; _ }) -> ()
     | ForList (v, { e = Local _; _ }, _) -> spoil v
     | AugLocal (_, _, x) -> e x
     | _ ->
       List.iter spoil (match s.s with
           | Unpack (vs, _) -> vs
           | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) | With (_, Some v, _, _, _)
           | Yield (_, Some v) | YieldFrom (_, Some v) | Await (_, Some v) -> [ v ]
           | _ -> []);
       List.iter e (stmt_exprs s));
    List.iter (List.iter st) (stmt_blocks s) in
  List.iter st body;
  List.iter spoil params;
  Hashtbl.filter_map_inplace (fun v () -> if Hashtbl.mem bad v then None else Some ()) out;
  out

(* the variables a body reads or assigns, its comprehensions' too, by number *)
let mentioned (body : stmt list) =
  let out = Hashtbl.create 32 in
  let add (v : var) = Hashtbl.replace out v.vid v in
  let e = iter_expr (fun (x : expr) -> match x.e with Local v | Comp (_, v) -> add v | _ -> ()) in
  List.iter (iter_stmt (fun (s : stmt) -> List.iter add (List.filter (fun (v : var) -> not (Hashtbl.mem out v.vid)) (binds s)); List.iter e (stmt_exprs s))) body;
  List.sort (fun (a : var) (b : var) -> compare a.vid b.vid) (Hashtbl.fold (fun _ v acc -> v :: acc) out [])

(* Where each local of a body is mentioned last, and where each statement ends, by the
   statements' positions in the source order: a mention inside a loop is good for all of the
   outermost loop around it, which comes back to it. *)
let uses (body : stmt list) =
  let last = Hashtbl.create 32 and ends = Hashtbl.create 64 in
  let at = ref 0 in
  let rec block outer (b : stmt list) = List.iter (stmt outer) b
  and stmt outer (s : stmt) =
    incr at;
    let mine = ref [] in
    let add (v : var) = mine := v.vid :: !mine in
    let rec e (x : expr) =
      (match x.e with
       | Local v -> add v
       | Closure f -> List.iter add f.captures
       | Comp (b, v) -> add v; List.iter (fun (v : var) -> add v) (mentioned b)
       | _ -> ());
      List.iter e (children x) in
    List.iter e (stmt_exprs s);
    List.iter add (binds s);
    let loops = match s.s with While _ | ForRange _ | ForList _ | ForIter _ -> true | _ -> false in
    let inner = if loops && outer = None then Some (ref []) else outer in
    let note = function
      | Some l -> l := !mine @ !l
      | None -> List.iter (fun v -> Hashtbl.replace last v !at) !mine in
    note inner;
    List.iter (block inner) (stmt_blocks s);
    (* a loop ends after the last statement in it, where a mention of the next pass is still to come *)
    if loops then incr at;
    Hashtbl.replace ends s.id !at;
    match inner with
    | Some l when loops && outer = None -> List.iter (fun v -> Hashtbl.replace last v !at) !l
    | _ -> () in
  block None body;
  (last, ends)

(* The locals and the fields (by name) the questions of a body depend on: those in an index and its
   container, in a divisor, a count, a pop()'s receiver, in a comparison of two values that are no
   constants and in the bounds of a range(); and those in what is assigned to one of them. What
   else changes in a loop or a branch gets a new value there, and nothing is guessed of it. *)
let asked_about (body : stmt list) =
  let vars = Hashtbl.create 16 and fields = Hashtbl.create 8 in
  let grew = ref true in
  let note (x : expr) =
    iter_expr (fun (y : expr) -> match y.e with
        | Local v | Comp (_, v) -> if not (Hashtbl.mem vars v.vid) then begin Hashtbl.replace vars v.vid (); grew := true end
        | Field (_, _, f) -> if not (Hashtbl.mem fields f.fname) then begin Hashtbl.replace fields f.fname (); grew := true end
        | _ -> ()) x in
  let open_ (x : expr) = is_num x.ty && Types.const_value x = None in
  let operand (op : A.binop) (b : expr) = match op with A.Div | FloorDiv | Mod | LShift | RShift when Types.const_value b = None -> note b | _ -> () in
  let each (x : expr) = match x.e with
    | Index (l, i) when indexable l.ty -> note l; note i
    | Arith (op, _, b) -> operand op b
    | Compare (_, a, b) when open_ a && open_ b -> note a; note b
    | Chain (xs, _) when List.exists open_ xs -> List.iter note xs
    | Call (Builtin { info = { bcall = CMethod "pop"; _ }; _ }, l :: _, _) -> note l
    | Call ((Func _ | Method _ | Super _) as c, xs, _) ->
      let args, names = !asked_of_call c xs in
      List.iter note args;
      List.iter (fun f -> if not (Hashtbl.mem fields f) then begin Hashtbl.replace fields f (); grew := true end) names
    | _ -> () in
  let sets = ref [] in   (* what is assigned, and to what *)
  (* a counter of a while loop that ends at such a comparison: its range is a question too, as no
     rule of Ranges counts the passes *)
  let compares (x : expr) = match x.e with Compare (_, a, b) -> open_ a && open_ b | Chain (xs, _) -> List.exists open_ xs | _ -> false in
  let counters (b : stmt list) = List.iter (iter_stmt (fun (s : stmt) ->
      match s.s with AugLocal (v, (A.Add | Sub), _) when v.vty = TInt -> Hashtbl.replace vars v.vid () | _ -> ())) b in
  List.iter (iter_stmt (fun (s : stmt) ->
      List.iter (iter_expr each) (stmt_exprs s);
      match s.s with
      | SetIndex (l, i, _) -> note l; note i
      | AugIndex (l, i, op, x) -> note l; note i; operand op x
      | ForRange (v, a, b, _, _) -> note a; note b; sets := (`Var v.vid, a) :: (`Var v.vid, b) :: !sets
      | Assign (v, x) -> sets := (`Var v.vid, x) :: !sets
      | AugLocal (v, op, x) -> operand op x; sets := (`Var v.vid, x) :: !sets
      | Unpack (vs, x) -> List.iter (fun (v : var) -> sets := (`Var v.vid, x) :: !sets) vs
      | ForList (v, x, _) -> sets := (`Var v.vid, x) :: !sets
      | SetField (_, _, f, x) -> sets := (`Field f.fname, x) :: !sets
      | While (c, b) when exists_expr compares c -> counters b
      | AugField (_, _, f, op, x) -> operand op x; sets := (`Field f.fname, x) :: !sets
      | _ -> ())) body;
  while !grew do
    grew := false;
    List.iter (fun (k, x) -> if (match k with `Var v -> Hashtbl.mem vars v | `Field f -> Hashtbl.mem fields f) then note x) !sets
  done;
  (vars, fields)

(* nothing proven of a body: its answers so far taken back *)
let forget (body : stmt list) =
  List.iter (fun (x : expr) ->
      iter_expr (fun (y : expr) ->
          if Phys.mem indexes y then Phys.replace indexes y (Kept not_analysed);
          List.iter (fun t -> if Phys.mem t y then Phys.replace t y false) [ nonzeros; counts; filled ];
          if Phys.mem expr_bounds y then Phys.replace expr_bounds y (None, None)) x) (block_exprs body);
  List.iter (iter_stmt (fun (s : stmt) -> Hashtbl.remove aug_bounds s.id)) body

let walk ?key ~name ~text ~(params : var list) (body : stmt list) =
  let atoms = Hashtbl.create 64 in
  let log = if !C.file = None then None else Some (C.start name (fun a ->
      let i : atom_info = Hashtbl.find atoms a in
      { C.name = i.aname; lo = i.lo; hi = i.hi; defs = List.map (fun d -> d.t) i.defs })) in
  let last, ends = uses body in
  let asked_vars, asked_fields = asked_about body in
  let fn = { name; text; last; ends; next = 0; atoms; objs = Hashtbl.create 16; unset = Hashtbl.create 16; owned = owned_vars ~params body;
             asked_vars; asked_fields; asked_objs = Hashtbl.create 16; gone = Hashtbl.create 16; pure = Hashtbl.create 32; cur = empty_state; live = true; frames = []; record = true; at = A.no_loc; log; walked = 0 } in
  Hashtbl.replace fn.objs 0 { oty = TNone; oname = "self"; fresh = false; owned = false; fixed = None };
  L.spent := 0;
  budget := min max_spent !left;
  let vars = mentioned body in
  globals := List.filter (fun (v : var) -> v.vglobal <> None) vars;
  let assigned = Hashtbl.create 16 in
  List.iter (fun s -> List.iter (fun (v : var) -> Hashtbl.replace assigned v.vid ()) (defined s)) body;
  List.iter (fun (v : var) ->
      let x = any_value fn v.vty v.vname in
      let given = List.exists (fun (p : var) -> p.vid = v.vid) params || not (Hashtbl.mem assigned v.vid) in
      (match x with Obj o when Hashtbl.mem asked_vars v.vid -> Hashtbl.replace fn.asked_objs o () | _ -> ());
      (match x with
       | Num { cs = [ (a, _) ]; _ } when not given -> Hashtbl.replace fn.unset a ()
       | Obj o when given && has_len v.vty -> ignore (len_of fn o)
       | _ -> ());
      let x = match (if given && v.vty = TInt then !start_ints v else None) with Some (lo, hi) -> within fn ?lo ?hi v.vname | None -> x in
      fn.cur <- { fn.cur with vars = IMap.add v.vid x fn.cur.vars }) vars;
  if !alone then
    List.iter (fun (what, ty, least) ->
        let long o = fn.cur <- with_len fn fn.cur o (L.atom (new_atom ~lo:least ~hi:len_max fn ("len(" ^ (obj fn o).oname ^ ")"))) in
        match what with
        | Parameter v -> (match IMap.find_opt v fn.cur.vars with Some (Obj o) when has_len (obj fn o).oty -> long o | _ -> ())
        | Own f ->
          let o = new_obj fn ty ("self." ^ f) in
          if Hashtbl.mem fn.asked_fields f then Hashtbl.replace fn.asked_objs o ();
          fn.cur <- { fn.cur with fields = FMap.add (0, f) (Obj o) fn.cur.fields };
          long o) (Option.value (Option.bind key (Hashtbl.find_opt starts)) ~default:[]);
  (match block fn body with
  | () -> Option.iter (fun log -> C.funcs := (!cur_mod, log) :: !C.funcs) log
  | exception L.Big -> forget body);
  left := max 0 (!left - !L.spent)

(* Whether a body has something to ask: an index, a pop(), a divisor or a count that is no
   constant; or, for the range of an operation, an int compared with a value that is no constant
   or a loop over a length, without which the rules of Ranges know as much. Not one in a loop that dynamic code
   has twice (Typed_loops): a proof there saves a test of an instruction or two, and costs more than the rest of the compiler. *)
let has_questions (body : stmt list) =
  let open_ (x : expr) = Types.const_value x = None in
  let divides (op : A.binop) (b : expr) = match op with
    | A.Div | FloorDiv | Mod | LShift | RShift -> (is_num b.ty || (match b.e with ToFloat _ -> true | _ -> false)) && open_ b
    | _ -> false in
  let wanted (x : expr) = match x.e with
    | Index (l, _) -> indexable l.ty
    | Arith (op, _, b) -> divides op b
    | Compare (_, a, b) -> is_num a.ty && is_num b.ty && open_ a && open_ b
    | Chain (xs, _) -> List.exists (fun (y : expr) -> is_num y.ty && open_ y) xs
    | Call (Builtin { info = { bcall = CMethod "pop"; _ }; _ }, _, _) -> true
    | _ -> false in
  List.exists (exists_stmt (fun (s : stmt) ->
      not (Syntax.Ast.in_loop_copy s.sloc) &&
      ((match s.s with
       | SetIndex (l, _, _) | AugIndex (l, _, _, _) -> indexable l.ty
       | AugLocal (_, op, x) | AugField (_, _, _, op, x) -> divides op x
       | ForRange (_, a, b, _, _) -> open_ a || open_ b
       | _ -> false)
      || List.exists (exists_expr wanted) (stmt_exprs s)))) body

(* -- a program analysed again --------------------------------------------------------------------- *)

(* The bodies walked, by their first statement's place: the program is analysed again where a rewrite changed some of them
   (Passes.analyse_again), and one that is as it was, whose calls may change what they might, has the answers it got: they are about the same
   nodes, and stay in the tables. An expression and a statement never change; what else a walk goes by is told by Touches, of the types' and
   the variables' own facts, which are the checker's, and of the additions that it may make ([spent]; [cut]: it came to that bound). Lifetime: one program. *)
type walked = { of_body : stmt list; answers_of : (string * Touches.t) list; spent : int; cut : bool; were_alone : bool }
let walked : (loc, walked) Hashtbl.t = Hashtbl.create 256

(* SNAKEHEAD_RELATIONS_AGAIN=1: every body is walked each time, the reference; =verify: too, and an answer that is not as it was is told of *)
let again_setting = lazy (Sys.getenv_opt "SNAKEHEAD_RELATIONS_AGAIN")

let as_before (body : stmt list) =
  match body with
  | [] -> None
  | s :: _ ->
    List.find_opt (fun w -> w.of_body == body && not w.cut && w.were_alone = !alone && w.spent <= min max_spent !left
                            && List.for_all (fun (k, t) -> Touches.same (Touches.answer k) t) w.answers_of) (Hashtbl.find_all walked s.sloc)

(* (the answers about the nodes of a body that is walked anew: some of them may be of the body before it) *)
let take_back (body : stmt list) =
  List.iter (iter_expr (fun (y : expr) ->
      Phys.remove indexes y; Phys.remove expr_bounds y;
      List.iter (fun t -> Phys.remove t y) [ nonzeros; counts; filled ])) (block_exprs body);
  List.iter (iter_stmt (fun (s : stmt) -> Hashtbl.remove aug_bounds s.id)) body

let walk_once = walk
let walk ~key ~again ~name ~text ~params body =
  let anew () =
    if again then take_back body;
    Touches.given := [];
    walk_once ~key ~name ~text ~params body;
    let answers_of = List.sort_uniq (fun (a, _) (b, _) -> compare a b) !Touches.given in
    Touches.given := [];
    match body with
    | s :: _ -> Hashtbl.add walked s.sloc { of_body = body; answers_of; spent = !L.spent; cut = !L.spent > !budget; were_alone = !alone }
    | [] -> () in
  match if again && Lazy.force again_setting <> Some "1" then as_before body else None with
  | None -> anew ()
  | Some _ when Lazy.force again_setting = Some "verify" ->
    let before = answers body in
    anew ();
    if answers body <> before then prerr_endline (Printf.sprintf "%s: internal error: what is proven of %s is not as it was" !Syntax.Diag.file name)
  | Some w -> left := max 0 (!left - w.spent)

(* The whole program: what each function may change, then each function on its own. A function
   checked once per combination of its constrained types is its instances. [again]: of a program that it ran on, some of whose bodies are others now *)
let program ?(again = false) ~(texts : (string * (loc -> string)) list) (p : program) =
  let again = again && Hashtbl.length walked > 0 && !C.file = None && not !keep_proofs in
  if not again then begin
  Hashtbl.reset walked;
  Phys.reset indexes;
  Phys.reset nonzeros;
  Phys.reset counts;
  Phys.reset filled;
  Phys.reset expr_bounds;
  Hashtbl.reset aug_bounds
  end;
  Phys.reset narrowed;
  Hashtbl.reset narrowed_aug;
  Phys.reset nodes;
  Hashtbl.reset nodes_aug;
  proofs := [];
  C.funcs := [];
  alone := not (!host_threads || !Syntax.Threads.on || starts_threads p);
  if not !off then begin
  Touches.compute p;
  let vars (sg : signature) = List.map (fun (p : param) -> p.pvar) sg.params in
  List.iter (fun (m : module_) ->
      if !standard || not (Stdmods.is_std_module m.mod_name) then
      let () = enter_mod m.mod_name in
      left := max_module;
      let text = List.assoc m.mod_name texts in
      let one ~key name params body = if has_questions body then walk ~key ~again ~name ~text ~params body else if again then take_back body in
      let func name (f : func) =
        if f.extern = None then
          match f.mono with
          | [] -> one ~key:(func_key f) name (vars f.fsig) f.body
          | is -> List.iter (fun (_, (g : func)) -> one ~key:"" name (vars g.fsig) g.body) is in
      List.iter (function
          | IFunc f -> func f.name f
          | IClass c -> List.iter (fun (me : meth) ->
              let name = c.cname ^ "." ^ me.mname in
              match me.mmono with
              | [] -> one ~key:(meth_key me) name (vars me.msig) me.mbody
              | is -> List.iter (fun (_, (g : meth)) -> one ~key:"" name (vars g.msig) g.mbody) is) c.methods
          | IConst _ | IEnum _ -> ()) m.items;
      List.iter (fun ((f : func), _) -> func (Printf.sprintf "%s (line %d)" f.name f.floc_.line) f) m.closures;
      List.iter (fun ((f : func), _) -> func (Printf.sprintf "%s (line %d)" f.name f.floc_.line) f) m.method_closures;
      match m.main with
      | Some f when not (List.exists (function IFunc g -> g == f | _ -> false) m.items) -> func f.name f
      | _ -> ()) p.modules
  end

(* One body again, whose answers are taken back first; for Entry_facts. (What was kept of the bodies walked is about the answers before) *)
let again_of ~key ~name ~text ~params (body : stmt list) =
  Hashtbl.reset walked;
  left := max_module;
  take_back body;
  walk_once ~key ~name ~text ~params body

(* What the back ends go by, from the tables they ask, for -X certificates: every check that is gone, and every range cut *)
let relied_on () : C.answer list =
  let out = ref [] in
  let add ?(lo = None) ?(hi = None) akind (x : expr) =
    out := { C.akind; anode = Phys.find_opt nodes x; aat = place x.loc; alo = lo; ahi = hi } :: !out in
  Phys.iter (fun x v -> match v with Inside -> add "inside" x | Safe -> add "wraps" x | Kept _ -> ()) indexes;
  (* (a constant's needs no relation) *)
  List.iter (fun (kind, table) -> Phys.iter (fun x yes -> if yes && Types.const_value x = None then add kind x) table)
    [ ("nonzero", nonzeros); ("count", counts); ("nonempty", filled) ];
  Phys.iter (fun x () -> match Phys.find_opt expr_bounds x with Some (lo, hi) -> add ~lo ~hi "range" x | None -> ()) narrowed;
  Hashtbl.iter (fun ((id, which) as k) () ->
      Option.iter (fun (old, new_) ->
          let lo, hi = match which with `Old -> old | `New -> new_ in
          out := { C.akind = "range"; anode = Hashtbl.find_opt nodes_aug k; aat = { line = 0; col = 0 }; alo = lo; ahi = hi } :: !out)
        (Hashtbl.find_opt aug_bounds id)) narrowed_aug;
  List.sort compare !out

(* -- snakehead check --report=relations ---------------------------------------------------------------------------------------- *)

(* each proof of a module: the goal, the facts it takes and how they are added (each line a sum of
   earlier ones, the facts h1, h2... and the steps s1, s2...; the last is a constant below 0) *)
let report (m : module_) : string list =
  let mine = List.filter_map (fun (k, p) -> if k = m.mod_name && p.still () then Some p else None) !proofs in
  let mine = List.stable_sort (fun a b -> compare (a.pline, a.pcol) (b.pline, b.pcol)) (List.rev mine) in
  List.concat_map (fun p ->
      let n = List.length p.pfacts in
      let ref_ i = if i < n then "h" ^ string_of_int (i + 1) else "s" ^ string_of_int (i - n + 1) in
      Printf.sprintf "line %d, in %s: %s" p.pline p.pfunc p.pgoal
      :: List.mapi (fun i f -> Printf.sprintf "    h%d: %s" (i + 1) f) p.pfacts
      @ [ "    " ^ String.concat "; " (List.mapi (fun i (s : L.step) ->
            Printf.sprintf "s%d = %s%s" (i + 1)
              (let sum = String.concat " + " (List.map (fun (l, c) -> if c = 1 then ref_ l else string_of_int c ^ "*" ^ ref_ l) s.parts) in
               if s.div = 1 || List.length s.parts = 1 then sum else "(" ^ sum ^ ")")
              (if s.div = 1 then "" else "/" ^ string_of_int s.div)) p.psteps) ]) mine
