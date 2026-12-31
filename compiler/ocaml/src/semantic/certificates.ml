(* SPDX-License-Identifier: MIT *)
(* The proofs of the relations between values (Relations), handed to a checker outside the compiler
   as JSON: `snakehead check -X certificates=FILE`; docs/design/relations.md, section 8, has the format.
   Relations fills one [func] for each function it walks; nothing here decides anything. *)

module L = Linear

(* why a line a certificate starts from holds: a fact of the walk; an atom's own bound; one of the
   inequalities that define an atom; or it is what the certificate refutes *)
type why = Fact of int | Low of int | High of int | Def of int * int | Goal

(* [goal] >= 0 by [cert]; without a goal: what holds at the place cannot all hold *)
type proof = { goal : L.term option; cert : L.cert; why : why list }

type place = { line : int; col : int }

(* A fact a join or a loop keeps, with its proof on each edge (none on one that is not reached).
   [fact]: its number, where it became a fact; without one it is an atom's bound, or follows from
   others without a proof. *)
type kept = { t : L.term; fact : int option; edges : proof option list }

(* Where paths meet: a join's two sides, or a loop's entry and the ends of its passes. [atoms]: the
   new ones, with the value each has on each edge; [age]: every atom and fact there was before it has a
   number up to this one, every one it made a greater; [unreached]: the proof that an edge is not
   reached, for one that has it. *)
type meet = { number : int; age : int; kind : string; at : place; atoms : (int * L.term list) list; unreached : proof option list; kept : kept list }

(* A rule whose fact a checker can see from more than the fact: `a | b` and `a ^ b` are below
   2**[bits] where both operands are, and are not negative. [value]: the result; [proofs]: 0 <= a,
   a < 2**bits, 0 <= b, b < 2**bits. *)
type rule = { op : string; bits : int; value : L.term; operands : L.term list; proofs : proof list }

(* a fact, where it was found, and the meet that kept it or the rule that gave it *)
type found = { t : L.term; place : place; by_meet : int option; by_rule : rule option }

(* what a goal answers: the operation's number (Relations.node), and for a constant bound the term and the bound *)
type about = { node : int; bound : (L.term * int) option }

type goal = { gkind : string; gat : place; text : string; used : unit -> bool; about : about option; proof : proof }

(* What the back ends go by: an operation whose check is gone, or whose range is cut to [lo] and [hi]. Read from
   the answers themselves and not from the proofs, so that one without a proof is seen. *)
type answer = { akind : string; anode : int option; aat : place; alo : int option; ahi : int option }

type atom = { name : string; lo : int option; hi : int option; defs : L.term list }

type func = {
  fname : string;
  info : int -> atom;
  born : (int, found) Hashtbl.t;
  mutable meets : meet list;
  mutable goals : goal list;
  mutable count : int;  (** the meets numbered *)
  mutable complete : bool;  (** no proof the walk relied on is missing *)
}

(* The file -X certificates names. Lifetime: the process. *)
let file : string option ref = ref None

(* Each function walked, last first, by its module. Lifetime: one program (Relations.program). *)
let funcs : (string * func) list ref = ref []

let start fname info = { fname; info; born = Hashtbl.create 64; meets = []; goals = []; count = 0; complete = true }

(* -- the text ------------------------------------------------------------------------------ *)

let string b s =
  Buffer.add_char b '"';
  String.iter (function
      | '"' -> Buffer.add_string b "\\\""
      | '\\' -> Buffer.add_string b "\\\\"
      | c when Char.code c < 32 -> Buffer.add_string b (Printf.sprintf "\\u%04x" (Char.code c))
      | c -> Buffer.add_char b c) s;
  Buffer.add_char b '"'

let int b n = Buffer.add_string b (string_of_int n)
let number b n = Printf.bprintf b "\"%d\"" n
let opt f b = function Some x -> f b x | None -> Buffer.add_string b "null"

let list ?(sep = ", ") f b xs =
  Buffer.add_char b '[';
  List.iteri (fun i x -> if i > 0 then Buffer.add_string b sep; f b x) xs;
  Buffer.add_char b ']'

let obj b (fields : (string * (Buffer.t -> unit)) list) =
  Buffer.add_char b '{';
  List.iteri (fun i (k, v) -> if i > 0 then Buffer.add_string b ", "; string b k; Buffer.add_string b ": "; v b) fields;
  Buffer.add_char b '}'

let place b p = list int b [ p.line; p.col ]

(* A function, its atoms and facts numbered from 0: those its proofs name, oldest first. *)
let func b (f : func) =
  let atoms = Hashtbl.create 64 and facts = Hashtbl.create 64 in
  let rec atom a =
    if not (Hashtbl.mem atoms a) then begin
      Hashtbl.replace atoms a ();
      List.iter term (f.info a).defs
    end
  and term (t : L.term) = List.iter atom (L.atoms t) in
  let rec fact i = if not (Hashtbl.mem facts i) then begin
      Hashtbl.replace facts i ();
      let found = Hashtbl.find f.born i in
      term found.t;
      Option.iter (fun (r : rule) -> term r.value; List.iter term r.operands; List.iter proof r.proofs) found.by_rule
    end
  and proof (p : proof) =
    Option.iter term p.goal;
    Array.iter term p.cert.hyps;
    List.iter (function Fact i -> fact i | Low a | High a | Def (a, _) -> atom a | Goal -> ()) p.why in
  List.iter (fun g -> proof g.proof; Option.iter (fun a -> Option.iter (fun (t, _) -> term t) a.bound) g.about) f.goals;
  List.iter (fun m ->
      List.iter (fun (a, vs) -> atom a; List.iter term vs) m.atoms;
      List.iter (Option.iter proof) m.unreached;
      List.iter (fun (k : kept) -> term k.t; Option.iter fact k.fact; List.iter (Option.iter proof) k.edges) m.kept) f.meets;
  let numbered h =
    let xs = List.sort Int.compare (Hashtbl.fold (fun k () acc -> k :: acc) h []) in
    let place = Hashtbl.create 64 in
    List.iteri (fun i k -> Hashtbl.replace place k i) xs;
    (xs, Hashtbl.find place) in
  let atoms, atom = numbered atoms in
  let facts, fact = numbered facts in
  let meets = List.sort (fun a b -> Int.compare a.number b.number) f.meets in
  let meet n = List.find_index (fun m -> m.number = n) meets in
  let term b (t : L.term) =
    obj b [ ("k", fun b -> number b t.k); ("cs", fun b -> list (fun b (a, c) -> Buffer.add_char b '['; int b (atom a); Buffer.add_string b ", "; number b c; Buffer.add_char b ']') b t.cs) ] in
  let why b w =
    let tagged k ns = Buffer.add_char b '['; string b k; List.iter (fun n -> Buffer.add_string b ", "; int b n) ns; Buffer.add_char b ']' in
    match w with
    | Fact i -> tagged "fact" [ fact i ]
    | Low a -> tagged "lo" [ atom a ]
    | High a -> tagged "hi" [ atom a ]
    | Def (a, i) -> tagged "def" [ atom a; i ]
    | Goal -> tagged "goal" [] in
  let step b (s : L.step) =
    obj b [ ("parts", fun b -> list (fun b (l, m) -> Buffer.add_char b '['; int b l; Buffer.add_string b ", "; number b m; Buffer.add_char b ']') b s.parts); ("div", fun b -> number b s.div) ] in
  let proof b (p : proof) =
    obj b [ ("goal", fun b -> opt term b p.goal); ("hyps", fun b -> list term b (Array.to_list p.cert.hyps)); ("why", fun b -> list why b p.why);
            ("steps", fun b -> list step b p.cert.steps) ] in
  let rows f b xs = if xs = [] then Buffer.add_string b "[]" else begin Buffer.add_string b "\n   "; list ~sep:",\n    " f b xs end in
  obj b
    [ ("name", fun b -> string b f.fname);
      ("complete", fun b -> Buffer.add_string b (string_of_bool f.complete));
      ("atoms", fun b -> rows (fun b a ->
           let i = f.info a in
           obj b [ ("n", fun b -> int b a); ("name", fun b -> string b i.name); ("lo", fun b -> opt number b i.lo); ("hi", fun b -> opt number b i.hi); ("defs", fun b -> list term b i.defs) ]) b atoms);
      ("facts", fun b -> rows (fun b i ->
           let found = Hashtbl.find f.born i in
           obj b [ ("n", fun b -> int b i); ("t", fun b -> term b found.t); ("at", fun b -> place b found.place); ("meet", fun b -> opt int b (Option.bind found.by_meet meet));
                   ("rule", fun b -> opt (fun b (r : rule) ->
                        obj b [ ("k", fun b -> string b r.op); ("bits", fun b -> int b r.bits); ("value", fun b -> term b r.value);
                                ("of", fun b -> list term b r.operands); ("proofs", fun b -> list proof b r.proofs) ]) b found.by_rule) ]) b facts);
      ("meets", fun b -> rows (fun b m ->
           obj b [ ("k", fun b -> string b m.kind); ("age", fun b -> int b m.age); ("at", fun b -> place b m.at);
                   ("atoms", fun b -> list (fun b (a, vs) -> obj b [ ("atom", fun b -> int b (atom a)); ("values", fun b -> list term b vs) ]) b m.atoms);
                   ("unreached", fun b -> list (opt proof) b m.unreached);
                   ("facts", fun b -> list ~sep:",\n     " (fun b (k : kept) ->
                        obj b [ ("t", fun b -> term b k.t); ("fact", fun b -> opt int b (Option.map fact k.fact)); ("edges", fun b -> list (opt proof) b k.edges) ]) b m.kept) ])
           b meets);
      ("goals", fun b -> rows (fun b g ->
           obj b [ ("k", fun b -> string b g.gkind); ("at", fun b -> place b g.gat); ("text", fun b -> string b g.text);
                   ("used", fun b -> Buffer.add_string b (string_of_bool (g.used ())));
                   ("node", fun b -> opt int b (Option.map (fun a -> a.node) g.about));
                   ("of", fun b -> opt term b (Option.map fst (Option.bind g.about (fun a -> a.bound))));
                   ("value", fun b -> opt number b (Option.map snd (Option.bind g.about (fun a -> a.bound)))); ("proof", fun b -> proof b g.proof) ]) b (List.rev f.goals)) ]

(* The document: each module's functions that have a proof, in the order they were walked. *)
let write path ~(answers : answer list) (modules : (string * string) list) =
  let b = Buffer.create 65536 in
  let of_module m = List.rev (List.filter_map (fun (k, f) -> if k = m && (f.goals <> [] || f.meets <> []) then Some f else None) !funcs) in
  Buffer.add_string b "{\"format\": \"snakehead-relations\", \"version\": 3, \"modules\": ";
  list ~sep:",\n" (fun b (m, source) ->
      Buffer.add_string b "\n {\"module\": ";
      string b m;
      Buffer.add_string b ", \"file\": ";
      string b source;
      Buffer.add_string b ", \"functions\": ";
      list ~sep:",\n  " func b (of_module m);
      Buffer.add_char b '}') b modules;
  Buffer.add_string b ",\n\"answers\": ";
  list ~sep:",\n " (fun b a ->
      obj b [ ("k", fun b -> string b a.akind); ("node", fun b -> opt int b a.anode); ("at", fun b -> place b a.aat);
              ("lo", fun b -> opt number b a.alo); ("hi", fun b -> opt number b a.ahi) ]) b answers;
  Buffer.add_string b "}\n";
  Out_channel.with_open_bin path (fun ch -> Buffer.output_buffer ch b)
