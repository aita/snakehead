(* SPDX-License-Identifier: MIT *)
(* The profile: what types came to each place of the source (docs/design/bytecode-aot.md, 5.1). Made of the raw records that the
   register VM writes (runtime/vm/record.inc: by an instruction's number) and of the tables of places of the images that ran (Places), and
   joined with other profiles. Its text is sorted, so that it can be kept beside the source and compared; what differs from one run
   to the next is counts alone.

   A profile is never believed: it says what came, not what can come. *)

module S = Set.Make (String)
module M = Map.Make (struct type t = int * int * string * int let compare = Stdlib.compare end)   (* line, column, operation, number *)
module I = Map.Make (Int)
module F = Map.Make (struct type t = string * string * string let compare = Stdlib.compare end)   (* module, qualified name, digest *)

(* how often: counted, at least so often (`+`), or about (`~`, by samples) *)
type mark = Counted | Least | About
type count = { n : int; mark : mark }
let none = { n = 0; mark = Counted }
let add a b = { n = a.n + b.n; mark = max a.mark b.mark }
let count_text c = string_of_int c.n ^ match c.mark with Counted -> "" | Least -> "+" | About -> "~"
let count_of s =
  let k = String.length s in
  let but_one () = int_of_string (String.sub s 0 (k - 1)) in
  if k > 0 && s.[k - 1] = '+' then { n = but_one (); mark = Least }
  else if k > 0 && s.[k - 1] = '~' then { n = but_one (); mark = About }
  else { n = int_of_string s; mark = Counted }

(* the four things of an instruction that kinds are recorded of, by name *)
let parts = [ "first"; "second"; "result"; "called" ]
type at = { runs : count; kinds : S.t array }
type func = { calls : count; params : S.t I.t; result : S.t; loops : count M.t; ats : at M.t }
let empty = { calls = none; params = I.empty; result = S.empty; loops = M.empty; ats = M.empty }
type t = func F.t

let join_func a b =
  { calls = add a.calls b.calls;
    params = I.union (fun _ x y -> Some (S.union x y)) a.params b.params;
    result = S.union a.result b.result;
    loops = M.union (fun _ x y -> Some (add x y)) a.loops b.loops;
    ats = M.union (fun _ x y -> Some { runs = add x.runs y.runs; kinds = Array.map2 S.union x.kinds y.kinds }) a.ats b.ats }
let join (a : t) (b : t) : t = F.union (fun _ x y -> Some (join_func x y)) a b
let into key f (t : t) = join t (F.singleton key f)

(* -- the text -- *)

let title = "snakehead pgo 1: types"

(* No more than four classes or functions, as the VM keeps no more: the first by name, and `more` *)
let most = 4
let kinds_text s =
  let named, plain = List.partition (fun k -> String.contains k ':') (S.elements (S.remove "more" s)) in
  let more = S.mem "more" s || List.length named > most in
  String.concat "" (List.map (( ^ ) "\t") (plain @ List.filteri (fun i _ -> i < most) named @ if more then [ "more" ] else []))

let to_text (t : t) =
  let b = Buffer.create 4096 in
  Printf.bprintf b "%s\n" title;
  F.iter (fun (md, qual, digest) f ->
      Printf.bprintf b "function\t%s\t%s\t%s\t%s\n" md qual digest (count_text f.calls);
      I.iter (fun i k -> Printf.bprintf b "param\t%d%s\n" i (kinds_text k)) f.params;
      if not (S.is_empty f.result) then Printf.bprintf b "result%s\n" (kinds_text f.result);
      M.iter (fun (l, c, _, _) n -> Printf.bprintf b "loop\t%d\t%d\t%s\n" l c (count_text n)) f.loops;
      M.iter (fun (l, c, op, k) a ->
          Printf.bprintf b "at\t%d\t%d\t%s\t%d\t%s\n" l c op k (count_text a.runs);
          List.iteri (fun i part -> if not (S.is_empty a.kinds.(i)) then Printf.bprintf b "%s%s\n" part (kinds_text a.kinds.(i))) parts) f.ats) t;
  Buffer.add_string b "end\n";
  Buffer.contents b

exception Bad of string
let bad fmt = Printf.ksprintf (fun s -> raise (Bad s)) fmt

(* a file's lines, each by its fields, which `end` closes: a file that was cut short is none *)
let fields text =
  match List.rev (String.split_on_char '\n' text) with
  | "" :: "end" :: rest -> List.rev_map (String.split_on_char '\t') rest
  | _ -> bad "its end is missing"

let index part = let rec go i = function p :: r -> if p = part then i else go (i + 1) r | [] -> bad "an unknown line: %s" part in go 0 parts

let of_text text : t =
  let all = ref F.empty and key = ref ("", "", "") and f = ref empty and at = ref (0, 0, "", 0) in
  let flush () = if !f != empty then all := into !key !f !all; f := empty in
  List.iteri (fun i line ->
      match line with
      | [ t ] when i = 0 && t = title -> ()
      | [ "function"; md; qual; digest; calls ] -> flush (); key := (md, qual, digest); f := { empty with calls = count_of calls }
      | "param" :: i :: kinds -> f := { !f with params = I.add (int_of_string i) (S.of_list kinds) !f.params }
      | "result" :: kinds when M.is_empty !f.ats -> f := { !f with result = S.of_list kinds }
      | [ "loop"; l; c; n ] -> f := { !f with loops = M.add (int_of_string l, int_of_string c, "loop", 0) (count_of n) !f.loops }
      | [ "at"; l; c; op; k; n ] ->
        at := (int_of_string l, int_of_string c, op, int_of_string k);
        f := { !f with ats = M.add !at { runs = count_of n; kinds = Array.make 4 S.empty } !f.ats }
      | part :: kinds ->
        let a = match M.find_opt !at !f.ats with Some a -> a | None -> bad "an unknown line: %s" part in
        a.kinds.(index part) <- S.of_list kinds
      | [] -> ()) (fields text);
  flush ();
  !all

(* -- a table of places -- *)

type where = { op : string; line : int; col : int; number : int; loop : int; inside : string option }
type table = {
  name : (string * string * string) option;   (* none: the compiler's own *)
  places : (int, where) Hashtbl.t;
  ends : (int, where) Hashtbl.t;              (* the loops, by their end *)
  own : (int, unit) Hashtbl.t;
  mutable taken : (string * int) list;        (* a function in the place of its call, and the loop around *)
}
type image = { functions : (string, table) Hashtbl.t }

let places_title = "snakehead places 1"

(* The digest of its image, and the functions *)
let table_of text =
  let functions = Hashtbl.create 64 and digest = ref "" in
  let now = ref None in
  let here () = match !now with Some t -> t | None -> bad "a place outside a function" in
  let start link name =
    let t = { name; places = Hashtbl.create 16; ends = Hashtbl.create 4; own = Hashtbl.create 4; taken = [] } in
    Hashtbl.replace functions link t;
    now := Some t in
  let once h pc v = if Hashtbl.mem h pc then bad "an instruction with two places: %d" pc else Hashtbl.add h pc v in
  let inside = function [] -> None | [ f ] -> Some f | _ -> bad "a place with too many fields" in
  let int = int_of_string in
  List.iteri (fun i line ->
      match line with
      | [ t ] when i = 0 && t = places_title -> ()
      | [ "image"; d; _ ] -> digest := d
      | [ "function"; link ] -> start link None
      | [ "function"; link; md; qual; _; d ] -> start link (Some (md, qual, d))
      | "at" :: pc :: op :: l :: c :: k :: loop :: more ->
        once (here ()).places (int pc) { op; line = int l; col = int c; number = int k; loop = int loop; inside = inside more }
      | "loop" :: pc :: l :: c :: loop :: more ->
        once (here ()).ends (int pc) { op = "loop"; line = int l; col = int c; number = 0; loop = int loop; inside = inside more }
      | [ "own"; pc; _ ] -> once (here ()).own (int pc) ()
      | [ "taken"; _; link; loop ] -> let t = here () in t.taken <- (link, int loop) :: t.taken
      | w :: _ -> bad "an unknown line: %s" w
      | [] -> ()) (fields text);
  (!digest, { functions })

(* -- a raw record -- *)

let raw_title = "snakehead raw pgo 1: types"

type figures = { mutable placed : int; mutable compilers : int; mutable unknown : string list (* images without a table *) }

type raw = { link : string; r_calls : count; mutable r_params : (int * S.t) list; mutable r_result : S.t; mutable r_loops : (int * count) list;
             mutable r_ats : (int * S.t array) list }

let raw_images text =
  let images = ref [] and now = ref None in
  let here () = match !now with Some r -> r | None -> bad "a record outside a function" in
  List.iteri (fun i line ->
      match line with
      | [ t ] when i = 0 && t = raw_title -> ()
      | [ "image"; d; _ ] -> images := (d, ref []) :: !images
      | [ "function"; link; calls ] ->
        let r = { link; r_calls = count_of calls; r_params = []; r_result = S.empty; r_loops = []; r_ats = [] } in
        (match !images with (_, fs) :: _ -> fs := r :: !fs | [] -> bad "a function outside an image");
        now := Some r
      | "param" :: i :: kinds -> let r = here () in r.r_params <- (int_of_string i, S.of_list kinds) :: r.r_params
      | "result" :: kinds when (here ()).r_ats = [] -> (here ()).r_result <- S.of_list kinds
      | [ "loop"; pc; n ] -> let r = here () in r.r_loops <- (int_of_string pc, count_of n) :: r.r_loops
      | [ "at"; pc ] -> let r = here () in r.r_ats <- (int_of_string pc, Array.make 4 S.empty) :: r.r_ats
      | part :: kinds -> (match (here ()).r_ats with (_, a) :: _ -> a.(index part) <- S.of_list kinds | [] -> bad "an unknown line: %s" part)
      | [] -> ()) (fields text);
  List.rev_map (fun (d, fs) -> (d, List.rev !fs)) !images

(* What a raw record says of the places of the source, by the tables of the images that ran in it *)
let place ~(tables : (string, image) Hashtbl.t) (figures : figures) text : t =
  List.fold_left (fun all (digest, funcs) ->
      match Hashtbl.find_opt tables digest with
      | None -> if funcs <> [] then figures.unknown <- digest :: figures.unknown; all
      | Some image ->
        let name link = match Hashtbl.find_opt image.functions link with
          | Some t -> t.name
          | None -> bad "the function %s is not in the table of places of its image" link in
        List.fold_left (fun all r ->
            let t = match Hashtbl.find_opt image.functions r.link with Some t -> t | None -> bad "the function %s is not in the table of places of its image" r.link in
            (* (how often an instruction ran: the rounds of the loop around it, else the calls. More than it did where it stands behind an if) *)
            let runs loop = match List.assoc_opt loop r.r_loops with Some n -> n | None -> r.r_calls in
            let whose inside = match inside with Some link -> name link | None -> t.name in
            let give all inside f = match whose inside with
              | Some key -> figures.placed <- figures.placed + 1; into key f all
              | None -> figures.compilers <- figures.compilers + 1; all in
            let all = match t.name with
              | None -> all
              | Some key -> into key { empty with calls = r.r_calls; result = r.r_result; params = List.fold_left (fun all (i, kinds) -> I.add i kinds all) I.empty r.r_params } all in
            let all = List.fold_left (fun all (link, loop) -> match name link with
                | Some key when r.r_calls <> none -> into key { empty with calls = runs loop } all
                | _ -> all) all t.taken in
            let own pc = if Hashtbl.mem t.own pc then figures.compilers <- figures.compilers + 1 else bad "no place for the instruction %d of %s" pc r.link in
            let all = List.fold_left (fun all (pc, n) -> match Hashtbl.find_opt t.ends pc with
                | Some w -> give all w.inside { empty with loops = M.singleton (w.line, w.col, "loop", 0) n }
                | None -> own pc; all) all r.r_loops in
            List.fold_left (fun all (pc, kinds) -> match Hashtbl.find_opt t.places pc with
                | Some w -> give all w.inside { empty with ats = M.singleton (w.line, w.col, w.op, w.number) { runs = runs w.loop; kinds } }
                | None -> own pc; all) all r.r_ats) all funcs) F.empty (raw_images text)

(* Raw records, tables of places and profiles, in any order (each file's name and text), as one profile *)
let of_files files =
  let starts t text = String.starts_with ~prefix:(t ^ "\n") text in
  let read f (name, text) = try f text with
    | Bad why -> failwith (Printf.sprintf "%s: %s" name why)
    | Failure _ | Invalid_argument _ -> failwith (name ^ ": a line that is not understood") in
  let tables = Hashtbl.create 4 and figures = { placed = 0; compilers = 0; unknown = [] } in
  List.iter (fun ((name, text) as file) ->
      if starts places_title text then (let digest, t = read table_of file in Hashtbl.replace tables digest t)
      else if not (starts raw_title text || starts title text) then failwith (name ^ ": no record of the register VM, no table of places and no profile")) files;
  let profile = List.fold_left (fun all ((_, text) as file) ->
      if starts raw_title text then join all (read (place ~tables figures) file)
      else if starts title text then join all (read of_text file)
      else all) F.empty files in
  (profile, figures)
