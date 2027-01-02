(* SPDX-License-Identifier: MIT *)
(* What python_of_ocaml gives of the standard library, and of the modules Set.Make, Map.Make and
   Hashtbl.Make make of it. Every line this prints is compared with the OCaml's, by
   tests/python_of_ocaml_test.py. *)

let ints = [ 5; 3; 9; 1; 7; 3; 2; 8; 4; 6 ]
let words = [ "pear"; "apple"; "fig"; "banana"; "date"; "apple" ]

let show_ints l = String.concat "," (List.map string_of_int l)
let show_words l = String.concat "," l
let show_bools l = String.concat "," (List.map (fun b -> if b then "t" else "f") l)
let show_opt show = function None -> "-" | Some x -> show x
let show_pairs l = String.concat "," (List.map (fun (k, v) -> string_of_int k ^ "=" ^ v) l)
let show_int_pairs l = String.concat "," (List.map (fun (k, v) -> string_of_int k ^ "=" ^ string_of_int v) l)

(* a key of a union and of a nested record: the table's order is Hashtbl.hash's *)
type skey = K0 | K1 of int | K2 of int * string
let show_skey = function K0 -> "-" | K1 n -> string_of_int n | K2 (n, s) -> string_of_int n ^ s

(* the union's constructors again, under another name: the same type *)
type again = skey = K0 | K1 of int | K2 of int * string
let again_is (a : again) (k : skey) = a = k

(* a call to itself at the end becomes a loop, which every other way through the function has to leave *)
let seen = Buffer.create 16
let rec visit ?(mark = "") (e : skey option) (depth, name) =
  match Option.map (fun k -> (k, depth)) e with
  | Some (K1 n, _) when n > 0 -> visit ~mark:(mark ^ "+") (Some (K1 (n - 1))) (depth + 1, name ^ "i")
  | Some (K2 (n, s), d) -> (match n with 0 -> Buffer.add_string seen s | _ -> if d > n then Buffer.add_char seen '!')
  | Some _ -> (try Buffer.add_string seen (mark ^ name ^ string_of_int depth) with Not_found -> ())
  | None -> ()

exception Coded of int * string

(* a condition that does not hold goes on to the next case *)
let caught f = match f () with
  | s -> s
  | exception Coded (n, _) when n > 10 -> "large"
  | exception Coded (n, s) when n > 5 -> s
  | exception Not_found -> "none"
  | exception _ -> "any"
let result_of f = match (try Ok (f ()) with e -> Error e) with
  | Ok s -> s | Error (Coded (_, s)) -> "coded " ^ s | Error _ -> "error"


(* what stands between two parameters is done when the first is given *)
let kept = ref 1
let save () = let was = !kept in fun () -> kept := was
let counted f = let calls = ref 0 in fun x -> incr calls; f x + (100 * !calls)

(* a table whose keys are of any type, used with one *)
let first_by key items =
  let t = Hashtbl.create 8 in
  List.iter (fun x -> let k = key x in if not (Hashtbl.mem t k) then Hashtbl.replace t k x) items;
  fun k -> Hashtbl.find_opt t k

exception Stop
exception Coded_list of int list
let ending f = match f () with () -> "done" | exception ((Stop | Not_found) as e) -> if e = Stop then "stop" else "lost"
let first_code f = try f (); -1 with Coded_list (n :: _) -> n | Coded_list [] -> 0

let show_word_pairs l = String.concat "," (List.map (fun (k, v) -> k ^ "=" ^ string_of_int v) l)

module IS = Set.Make (Int)
module SS = Set.Make (String)

module KS = Set.Make (struct
    type t = int * string
    let compare (a, x) (b, y) = if a <> b then Int.compare a b else String.compare x y
  end)

module IM = Map.Make (Int)
module SM = Map.Make (String)

module KM = Map.Make (struct
    type t = int * string
    let compare (a, x) (b, y) = if a <> b then Int.compare a b else String.compare x y
  end)

(* a table of words, with an equality and a hash of its own *)
module HT = Hashtbl.Make (struct
    type t = string
    let equal a b = String.compare a b = 0
    let hash = Hashtbl.hash
  end)

(* a table whose keys are objects, compared by identity *)
module PT = Hashtbl.Make (struct
    type t = int ref
    let equal = ( == )
    let hash (r : int ref) = !r land 3
  end)

(* a set whose order is its own: the argument module's compare, not the type's *)
module RSet = Set.Make (struct
    type t = int
    let compare a b = Int.compare b a
  end)

let show_set s = "{" ^ show_ints (IS.elements s) ^ "}"

(* A place that is emptied, and filled by the functions called since *)
let found : int list ref = ref []
type notes = { mutable words : string list; mutable last : int option }
let found_by f =
  let outer = !found in
  found := [];
  Fun.protect ~finally:(fun () -> found := outer) (fun () -> f (); !found)
let noted (n : notes) f =
  n.words <- [];
  n.last <- None;
  f n;
  (List.length n.words, match n.last with Some i -> i | None -> -1)

(* (in a function: at a module's level they stay calls) *)
let loops () =
  (* library functions given a function written there: each is a loop in the Python, whose variables are the function's around it *)
  let rows = [ [ 1; 2; 3 ]; []; [ 4 ]; [ 5; 6 ] ] in
  let body = List.map (fun l -> match l with x :: body when x > 1 -> List.length body | body -> 10 * List.length body) rows in
  let body = List.map (fun n -> let body = [ n; n ] in List.fold_left ( + ) 1 body) body in
  print_endline ("loop.names " ^ show_ints body);
  let seen = ref [] and n = ref 0 in
  List.iter (fun l -> List.iter (fun x -> incr n; if List.exists (fun y -> y > x) l && not (List.mem x !seen) then seen := x :: !seen) l) rows;
  print_endline ("loop.refs " ^ show_ints (!n :: !seen));
  seen := List.filter (fun x -> List.for_all (fun y -> y <= 2 || x = y) !seen) [ 1; 2; 3; 4 ];
  print_endline ("loop.own " ^ show_ints !seen);
  let adders = List.map (fun x -> let y = x * 2 in (x, fun z -> y + z)) [ 1; 2; 3 ] in
  print_endline ("loop.kept " ^ show_ints (List.map (fun (x, f) -> f (100 * x)) adders));
  let later = List.map (fun (l, k) -> (k, lazy (List.length l + k))) (List.mapi (fun i l -> (l, 10 * i)) rows) in
  print_endline ("loop.lazy " ^ show_ints (List.map (fun (k, n) -> k + Lazy.force n) later));
  let firsts l = List.filter_map (function x :: _ when List.exists (fun y -> y = x + 1) l -> Some x | [ x ] -> if x > 3 then Some (-x) else None | _ -> None) rows in
  print_endline ("loop.case " ^ show_ints (firsts [ 2; 6 ]) ^ " " ^ show_ints (firsts []));
  let pairs = List.concat_map (fun l -> match l with [] -> [ (0, 0) ] | [ x ] -> [ (x, x); (x, -x) ] | l -> List.mapi (fun i x -> (i, x)) l) rows in
  print_endline ("loop.pairs " ^ show_ints (List.map (fun (a, b) -> (10 * a) + b) pairs));
  let lo, hi = List.fold_left (fun (lo, hi) (a, b) -> (min lo a, max hi b)) (100, -100) pairs in
  print_endline ("loop.fold " ^ show_ints [ lo; hi ]);
  let some l = Option.map (fun x -> x + List.length l) (List.find_opt (fun x -> x > 2) l) in
  print_endline ("loop.some " ^ String.concat "," (List.map (fun l -> show_opt string_of_int (some l)) rows));
  let rec deep n = if List.exists (fun x -> x = n) [ 1; 2 ] then n else if n > 50 then deep (n - 50) else Option.value (Option.bind (List.find_map (fun l -> if List.mem n l then Some (List.length l) else None) rows) (fun k -> if k > 1 then Some (k * 100) else None)) ~default:0 in
  print_endline ("loop.deep " ^ show_ints (List.map deep [ 1; 3; 4; 5; 52; 103; 7 ]));
  let order = Buffer.create 16 in
  let say s x = Buffer.add_string order s; x in
  ignore (List.fold_left (fun a x -> say (string_of_int x) (a + x)) (say "init " 0) (say "list " [ 1; 2; 3 ]));
  (try List.iteri (fun i x -> if i = 2 then raise Exit else ignore (say "-" x)) [ 7; 8; 9; 10 ] with Exit -> ignore (say " exit" 0));
  ignore (List.for_all (fun x -> say "f" x < 2) [ 1; 2; 3 ]);
  print_endline ("loop.order " ^ Buffer.contents order);
  (* some of a function's arguments, worked out once, before the first turn and after the list; the library's own functions too *)
  Buffer.clear order;
  let scaled ~by ?(plus = 0) k x = (by * k * x) + plus in
  let some_given = List.map (scaled ~by:(say "by " 2) (say "k " 3)) (say "list " [ 1; 2 ]) in
  List.iter (fun l -> List.iter (fun x -> ignore (say (string_of_int x) x)) l) rows;
  List.iter (List.iter (fun x -> n := !n + x)) (say "rows " rows);
  let rec depth k l = match l with [] -> k | _ :: l -> List.fold_left max k (List.map (depth (k + 1)) [ l ]) in
  let at = ref 1 in
  let moved = List.map (( + ) !at) (List.filter (fun x -> at := 10 * x; x > 1) [ 1; 2; 3 ]) in
  print_endline ("loop.given " ^ Buffer.contents order ^ " " ^ show_ints some_given ^ show_ints [ !n; depth 0 [ 1; 2; 3 ] ] ^ show_ints moved
                 ^ show_ints (List.map (List.fold_left ( + ) 0) rows) ^ show_ints (List.concat_map (List.map succ) rows));
  let fs = ref [] in
  List.iter (fun x -> let y = x * 2 in fs := (fun z -> y - z) :: !fs) [ 1; 2; 3 ];
  List.iter (fun x -> let y = x * 2 in fs := scaled ~by:1 (y + 1) :: !fs) [ 1; 2; 3 ];
  print_endline ("loop.given.kept " ^ show_ints (List.map (fun f -> f 10) !fs));
  (* a function in the body that is called at once, by one that is no loop, and uses what the turn binds *)
  let sorted = List.map (fun l -> let m = List.length l in List.sort (fun a b -> compare (b mod (m + 1)) (a mod (m + 1))) l) rows in
  print_endline ("loop.at.once " ^ String.concat "|" (List.map show_ints sorted));
  let chosen, others = List.partition (fun l -> let k = List.length l in say (string_of_int k) k > 1) rows in
  print_endline ("loop.partition " ^ show_ints (List.map List.length chosen) ^ show_ints (List.map List.length others));
  print_endline ("loop.init " ^ show_ints (List.init (List.length rows) (fun i -> let i = i * i in i + 1)) ^ show_ints (List.init 0 (fun i -> i)) ^ show_ints (List.concat (List.init 3 (fun i -> List.init i (fun j -> i * j)))));
  print_endline ("loop.index " ^ show_opt string_of_int (List.find_index (fun l -> l = []) rows) ^ show_opt string_of_int (List.find_index (fun l -> List.mem 9 l) rows)
                 ^ show_ints (List.concat (List.filteri (fun i l -> i > 0 && l <> []) rows)));
  let pairwise l m = try show_ints (List.map2 (fun a b -> let c = a * b in n := !n + c; c - a) l m) with Invalid_argument _ -> "uneven" in
  let both l m = let c = ref 0 in (try List.iter2 (fun a b -> if a < b then incr c) l m with Invalid_argument _ -> c := -1); !c in
  print_endline ("loop.two " ^ pairwise [ 1; 2 ] [ 3; 4 ] ^ pairwise [ 1; 2 ] [ 3 ] ^ pairwise [] [] ^ show_ints [ !n; both [ 1; 5 ] [ 2; 3 ]; both [] [ 1 ]; both [ 1; 2; 3 ] [ 9 ] ]);
  let table = Hashtbl.create 4 and units = Hashtbl.create 4 in
  List.iter (fun x -> Hashtbl.replace table ("k" ^ string_of_int x) x; Hashtbl.add table "twice" x; Hashtbl.replace units (x * 7) ()) [ 1; 2; 3; 4; 5; 6; 7; 8; 9 ];
  let out = Buffer.create 64 in
  Hashtbl.iter (fun k v -> if v > 2 then Buffer.add_string out (k ^ string_of_int v ^ " ")) table;
  Hashtbl.iter (fun k () -> Buffer.add_string out (string_of_int k ^ " ")) units;
  (* (a table that grows while it is walked) *)
  let small = Hashtbl.create 1 in
  for i = 0 to 20 do Hashtbl.replace small i (i * i) done;
  Hashtbl.iter (fun k v -> if k < 20 then Hashtbl.replace table ("more" ^ string_of_int k) v) small;
  let sum = Hashtbl.fold (fun k v acc -> if Hashtbl.mem units v then acc + k else acc + Hashtbl.fold (fun _ () n -> n + 1) units 0) small 0 in
  let keys = Hashtbl.fold (fun k _ l -> k :: l) table [] in
  let first = try Hashtbl.iter (fun k v -> if v = 9 then raise (Coded (v, k))) table; "none" with Coded (_, k) -> k in
  print_endline ("loop.table " ^ Buffer.contents out ^ string_of_int sum ^ " " ^ String.concat "," keys ^ " " ^ first)

let () =
  (* lists *)
  print_endline ("list.map " ^ show_ints (List.map (fun x -> x * 2 + 1) ints));
  print_endline ("list.mapi " ^ show_ints (List.mapi (fun i x -> i * x) ints));
  print_endline ("list.rev " ^ show_ints (List.rev ints));
  print_endline ("list.sort " ^ show_ints (List.sort Int.compare ints));
  print_endline ("list.sort_uniq " ^ show_ints (List.sort_uniq Int.compare ints));
  print_endline ("list.filter " ^ show_ints (List.filter (fun x -> x mod 2 = 0) ints));
  print_endline ("list.filter_map " ^ show_ints (List.filter_map (fun x -> if x > 5 then Some (x * 10) else None) ints));
  print_endline ("list.fold_left " ^ string_of_int (List.fold_left ( + ) 0 ints));
  print_endline ("list.fold_right " ^ string_of_int (List.fold_right (fun x acc -> x - acc) ints 0));
  print_endline ("list.append " ^ show_ints (List.append [ 1; 2 ] [ 3; 4 ]));
  print_endline ("list.concat " ^ show_ints (List.concat [ [ 1; 2 ]; []; [ 3 ] ]));
  print_endline ("list.concat_map " ^ show_ints (List.concat_map (fun x -> [ x; x ]) [ 3; 4 ]));
  print_endline ("list.init " ^ show_ints (List.init 6 (fun i -> i * i)));
  print_endline ("list.nth_opt " ^ show_opt string_of_int (List.nth_opt ints 2));
  print_endline ("list.find_opt " ^ show_opt string_of_int (List.find_opt (fun x -> x > 6) ints));
  print_endline ("list.find_map " ^ show_opt string_of_int (List.find_map (fun x -> if x = 9 then Some (-x) else None) ints));
  print_endline ("list.for_all " ^ show_bools [ List.for_all (fun x -> x > 0) ints; List.for_all (fun x -> x > 2) ints ]);
  print_endline ("list.exists " ^ show_bools [ List.exists (fun x -> x > 8) ints; List.exists (fun x -> x > 80) ints ]);
  print_endline ("list.mem " ^ show_bools [ List.mem 7 ints; List.mem 70 ints ]);
  print_endline ("list.partition " ^ show_ints (fst (List.partition (fun x -> x < 5) ints)) ^ "|" ^ show_ints (snd (List.partition (fun x -> x < 5) ints)));
  print_endline ("list.combine " ^ String.concat "," (List.map (fun (a, b) -> string_of_int a ^ "/" ^ b) (List.combine [ 1; 2 ] [ "x"; "y" ])));
  print_endline ("list.assoc_opt " ^ show_opt string_of_int (List.assoc_opt 2 [ (1, 10); (2, 20) ]));

  (* arrays *)
  let a = Array.make 5 0 in
  Array.iteri (fun i _ -> a.(i) <- i * i) a;
  print_endline ("array.get " ^ show_ints (Array.to_list a));
  let b = Array.init 4 (fun i -> i + 10) in
  print_endline ("array.map " ^ show_ints (Array.to_list (Array.map (fun x -> x * 2) b)));
  print_endline ("array.append " ^ show_ints (Array.to_list (Array.append b (Array.of_list [ 1; 2 ]))));
  print_endline ("array.sub " ^ show_ints (Array.to_list (Array.sub b 1 2)));
  print_endline ("array.fold_left " ^ string_of_int (Array.fold_left ( + ) 0 b));
  print_endline ("array.mapi " ^ show_ints (Array.to_list (Array.mapi (fun i x -> i + x) b)));
  let c = Array.copy b in
  Array.blit [| 7; 8 |] 0 c 1 2;
  print_endline ("array.blit " ^ show_ints (Array.to_list c));

  (* strings and buffers *)
  print_endline ("string.length " ^ string_of_int (String.length "héllo"));
  print_endline ("string.sub " ^ String.sub "abcdef" 1 3);
  print_endline ("string.concat " ^ String.concat "-" [ "a"; "b"; "c" ]);
  print_endline ("string.split_on_char " ^ show_words (String.split_on_char ',' "a,bb,,c"));
  print_endline ("string.map " ^ String.map (fun ch -> if ch = 'a' then 'A' else ch) "banana");
  print_endline ("string.uppercase " ^ String.uppercase_ascii "MiXeD");
  print_endline ("string.trim " ^ String.trim "  hello \n");
  print_endline ("string.index_opt " ^ show_opt string_of_int (String.index_opt "banana" 'n'));
  print_endline ("string.rindex_opt " ^ show_opt string_of_int (String.rindex_opt "banana" 'n'));
  print_endline ("string.exists " ^ show_bools [ String.exists (fun ch -> ch = 'x') "banana"; String.for_all (fun ch -> ch <> 'x') "banana" ]);
  print_endline ("string.starts_with " ^ show_bools [ String.starts_with ~prefix:"ban" "banana"; String.ends_with ~suffix:"na" "banana" ]);
  print_endline ("string.escaped " ^ String.escaped "a\tb\n\"c\"");
  print_endline ("char " ^ string_of_int (Char.code 'A') ^ " " ^ String.make 1 (Char.chr 66));

  let buf = Buffer.create 16 in
  Buffer.add_string buf "ab";
  Buffer.add_char buf 'c';
  Buffer.add_string buf (String.uppercase_ascii "de");
  print_endline ("buffer " ^ Buffer.contents buf ^ " " ^ string_of_int (Buffer.length buf));
  Buffer.clear buf;
  print_endline ("buffer.clear " ^ string_of_int (Buffer.length buf));

  (* options *)
  print_endline ("option.map " ^ show_opt string_of_int (Option.map (fun x -> x + 1) (Some 4)));
  print_endline ("option.bind " ^ show_opt string_of_int (Option.bind (Some 4) (fun x -> if x > 3 then Some (x * 2) else None)));
  print_endline ("option.value " ^ string_of_int (Option.value ~default:(-1) None));
  print_endline ("option.is_some " ^ show_bools [ Option.is_some (Some 0); Option.is_none None ]);
  print_endline ("option.to_list " ^ show_ints (Option.to_list (Some 5)));

  (* printf and int64 *)
  print_endline ("printf " ^ Printf.sprintf "%d/%s/%c/%b/%x/%08.3f" 42 "hi" 'z' true 255 3.14159);
  print_endline ("int64 " ^ Int64.to_string (Int64.add (Int64.mul 1_000_000_007L 1_000_000_009L) 5L));
  print_endline ("int64.and " ^ Int64.to_string (Int64.logand 0xFF00FFL 0x0FF00FL));
  print_endline ("int64.shl " ^ Int64.to_string (Int64.shift_left 3L 20));
  print_endline ("int64.cmp " ^ string_of_int (Int64.compare 3L 5L));

  (* sets *)
  let s1 = IS.of_list ints in
  let s2 = IS.of_list [ 4; 6; 10; 12 ] in
  print_endline ("set.elements " ^ show_set s1);
  print_endline ("set.union " ^ show_set (IS.union s1 s2));
  print_endline ("set.inter " ^ show_set (IS.inter s1 s2));
  print_endline ("set.diff " ^ show_set (IS.diff s1 s2));
  print_endline ("set.add " ^ show_set (IS.add 100 s1));
  print_endline ("set.remove " ^ show_set (IS.remove 5 s1));
  print_endline ("set.mem " ^ show_bools [ IS.mem 7 s1; IS.mem 70 s1 ]);
  print_endline ("set.cardinal " ^ string_of_int (IS.cardinal s1));
  print_endline ("set.equal " ^ show_bools [ IS.equal s1 (IS.of_list ints); IS.equal s1 s2 ]);
  print_endline ("set.min_max " ^ string_of_int (IS.min_elt s1) ^ " " ^ string_of_int (IS.max_elt s1));
  print_endline ("set.fold " ^ string_of_int (IS.fold ( + ) s1 0));
  print_endline ("set.iter " ^ string_of_int (let n = ref 0 in IS.iter (fun x -> n := !n + x) s1; !n));
  print_endline ("set.filter " ^ show_set (IS.filter (fun x -> x > 4) s1));
  print_endline ("set.partition " ^ show_set (fst (IS.partition (fun x -> x < 5) s1)) ^ "|" ^ show_set (snd (IS.partition (fun x -> x < 5) s1)));
  let left, present, right = IS.split 5 s1 in
  print_endline ("set.split " ^ show_set left ^ "|" ^ show_bools [ present ] ^ "|" ^ show_set right);
  print_endline ("set.find_first_opt " ^ show_opt string_of_int (IS.find_first_opt (fun x -> x > 6) s1));
  print_endline ("set.singleton " ^ show_set (IS.singleton 3));
  let ss = SS.of_list words in
  print_endline ("set.strings " ^ String.concat "," (SS.elements ss));
  let ks = KS.of_list [ (2, "b"); (1, "z"); (1, "a"); (2, "a") ] in
  print_endline ("set.pairs " ^ String.concat "," (List.map (fun (a, b) -> string_of_int a ^ ":" ^ b) (KS.elements ks)));

  (* maps *)
  let m = List.fold_left (fun m x -> IM.add x (x * x) m) IM.empty ints in
  print_endline ("map.bindings " ^ show_int_pairs (IM.bindings m));
  print_endline ("map.find " ^ show_opt string_of_int (IM.find_opt 7 m) ^ " " ^ show_opt string_of_int (IM.find_opt 70 m));
  print_endline ("map.mem " ^ show_bools [ IM.mem 5 m; IM.mem 50 m ]);
  print_endline ("map.remove " ^ show_int_pairs (IM.bindings (IM.remove 5 m)));
  print_endline ("map.cardinal " ^ string_of_int (IM.cardinal m));
  print_endline ("map.keys " ^ show_ints (List.map fst (IM.bindings m)));
  print_endline ("map.values " ^ show_ints (List.map snd (IM.bindings m)));
  print_endline ("map.fold " ^ string_of_int (IM.fold (fun k v acc -> acc + k * v) m 0));
  print_endline ("map.filter " ^ show_int_pairs (IM.bindings (IM.filter (fun _ v -> v > 20) m)));
  print_endline ("map.filter_map " ^ show_int_pairs (IM.bindings (IM.filter_map (fun k v -> if k mod 2 = 0 then Some (v + 1) else None) m)));
  print_endline ("map.map " ^ show_int_pairs (IM.bindings (IM.map (fun v -> v - 1) m)));
  print_endline ("map.mapi " ^ show_int_pairs (IM.bindings (IM.mapi (fun k v -> k + v) m)));
  let m2 = IM.add 7 700 (IM.add 100 1 IM.empty) in
  print_endline ("map.merge " ^ show_int_pairs (IM.bindings (IM.merge (fun _ a b -> match a, b with
      | Some x, Some y -> Some (x + y)
      | Some x, None -> Some x
      | None, Some y -> Some y
      | None, None -> None) m m2)));
  print_endline ("map.union " ^ show_int_pairs (IM.bindings (IM.union (fun _ x _ -> Some x) m m2)));
  print_endline ("map.update " ^ show_int_pairs (IM.bindings (IM.update 7 (function None -> Some (-7) | Some _ -> None) m)));
  print_endline ("map.of_list " ^ show_int_pairs (IM.bindings (IM.of_list [ (3, 30); (1, 10); (3, 33) ])));
  print_endline ("map.partition " ^ show_int_pairs (IM.bindings (fst (IM.partition (fun k _ -> k < 5) m))));
  let below, at_five, above = IM.split 5 m in
  print_endline ("map.split " ^ show_ints (List.map fst (IM.bindings below)) ^ "|" ^ show_opt string_of_int at_five ^ "|" ^ show_ints (List.map fst (IM.bindings above)));
  print_endline ("map.min_max " ^ (let k, v = IM.min_binding m in string_of_int k ^ "=" ^ string_of_int v) ^ " " ^ (let k, v = IM.max_binding m in string_of_int k ^ "=" ^ string_of_int v));
  print_endline ("map.find_first " ^ (let k, v = IM.find_first (fun k -> k > 3) m in string_of_int k ^ "=" ^ string_of_int v));
  let sm = List.fold_left (fun m w -> SM.add w (String.length w) m) SM.empty words in
  print_endline ("map.strings " ^ show_word_pairs (SM.bindings sm));
  let km = KM.add (1, "a") 10 (KM.add (2, "b") 20 KM.empty) in
  print_endline ("map.pairs " ^ String.concat "," (List.map (fun ((a, b), v) -> string_of_int a ^ ":" ^ b ^ "=" ^ string_of_int v) (KM.bindings km)));

  (* Hashtbl.Make, with its own equality and hash *)
  let h = HT.create 8 in
  List.iter (fun w -> HT.replace h w (String.length w)) words;
  print_endline ("ht.mem " ^ show_bools [ HT.mem h "apple"; HT.mem h "kiwi" ]);
  print_endline ("ht.length " ^ string_of_int (HT.length h));
  print_endline ("ht.find_opt " ^ show_opt string_of_int (HT.find_opt h "banana"));
  HT.remove h "pear";
  print_endline ("ht.remove " ^ show_bools [ HT.mem h "pear"; HT.mem h "fig" ]);
  print_endline ("ht.fold " ^ string_of_int (HT.fold (fun _ v acc -> acc + v) h 0));
  HT.replace h "apple" 50;
  print_endline ("ht.replace " ^ show_opt string_of_int (HT.find_opt h "apple"));
  let h2 = HT.copy h in
  HT.reset h;
  print_endline ("ht.copy " ^ string_of_int (HT.length h) ^ " " ^ string_of_int (HT.length h2));

  (* a table of objects by identity *)
  let rs = Array.init 4 (fun i -> ref i) in
  let p = PT.create 4 in
  Array.iter (fun r -> PT.replace p r (!r * 10)) rs;
  print_endline ("pt.mem " ^ show_bools [ PT.mem p rs.(0); PT.mem p (ref 0) ]);
  print_endline ("pt.find " ^ show_opt string_of_int (PT.find_opt p rs.(2)));
  print_endline ("pt.length " ^ string_of_int (PT.length p));

  (* the built-in Hashtbl *)
  let t = Hashtbl.create 16 in
  List.iter (fun w -> Hashtbl.replace t w (String.length w)) words;
  print_endline ("hashtbl.mem " ^ show_bools [ Hashtbl.mem t "apple"; Hashtbl.mem t "kiwi" ]);
  print_endline ("hashtbl.find_opt " ^ show_opt string_of_int (Hashtbl.find_opt t "date"));
  print_endline ("hashtbl.length " ^ string_of_int (Hashtbl.length t));
  Hashtbl.remove t "pear";
  print_endline ("hashtbl.remove " ^ string_of_int (Hashtbl.length t));
  print_endline ("hashtbl.fold " ^ string_of_int (Hashtbl.fold (fun _ v acc -> acc + v) t 0));
  print_endline ("hashtbl.hash " ^ string_of_int (Hashtbl.hash 12345) ^ " " ^ string_of_int (Hashtbl.hash "abc"));

  (* a built-in table whose keys are pairs: iteration gives the keys back *)
  let t2 = Hashtbl.create 8 in
  List.iter (fun (k, v) -> Hashtbl.add t2 k v) [ ((1, "a"), 10); ((1, "b"), 20); ((2, "c"), 30) ];
  Hashtbl.add t2 (1, "a") 99;
  print_endline ("hashtbl.find_all " ^ show_ints (Hashtbl.find_all t2 (1, "a")));
  print_endline ("hashtbl.find " ^ string_of_int (Hashtbl.find t2 (1, "b")));
  Hashtbl.remove t2 (1, "a");
  print_endline ("hashtbl.remove2 " ^ show_ints (Hashtbl.find_all t2 (1, "a")) ^ " " ^ string_of_int (Hashtbl.length t2));
  print_endline ("hashtbl.fold2 " ^ string_of_int (Hashtbl.fold (fun _ v acc -> acc + v) t2 0));
  let keys = ref IS.empty in
  Hashtbl.iter (fun k _ -> keys := IS.add (fst k) !keys) t2;
  print_endline ("hashtbl.iter2 " ^ show_ints (IS.elements !keys));
  Hashtbl.filter_map_inplace (fun _ v -> if v > 10 then Some (v + 1) else None) t2;
  print_endline ("hashtbl.filter_map " ^ string_of_int (Hashtbl.length t2) ^ " " ^ string_of_int (Hashtbl.fold (fun _ v acc -> acc + v) t2 0));

  (* the rest of the library: lists, options, arrays, the standard modules *)
  print_endline ("list.compare_lengths " ^ string_of_int (List.compare_lengths [ 1; 2 ] [ 1; 2; 3 ]) ^ string_of_int (List.compare_length_with [ 1; 2; 3 ] 2));
  print_endline ("list.exists2 " ^ show_bools [ List.exists2 (fun a b -> a = b) [ 1; 2 ] [ 3; 2 ]; List.exists2 (fun a b -> a = b) [ 1 ] [ 2 ] ]);
  print_endline ("list.fold_right2 " ^ string_of_int (List.fold_right2 (fun a b acc -> a * b + acc) [ 1; 2 ] [ 3; 4 ] 0));
  let lefts, rights = List.partition_map (fun x -> if x mod 2 = 0 then Either.Left x else Either.Right x) ints in
  print_endline ("list.partition_map " ^ show_ints lefts ^ "|" ^ show_ints rights);
  print_endline ("list.remove_assoc " ^ show_int_pairs (List.remove_assoc 3 [ (1, 10); (3, 30); (3, 31) ]));
  print_endline ("option.join " ^ show_opt string_of_int (Option.join (Some (Some 7))));
  print_endline ("array.mem " ^ show_bools [ Array.mem 11 b; Array.mem 70 b ] ^ " " ^ show_bools [ Array.for_all (fun x -> x > 0) b ]);
  let fx = Array.make 3 0 in
  Array.fill fx 1 2 5;
  print_endline ("array.fill " ^ show_ints (Array.to_list fx));
  print_endline ("filename " ^ Filename.concat "a" "b" ^ " " ^ Filename.basename "a/b/c.ml" ^ " " ^ Filename.dirname "a/b/c.ml" ^ " " ^ Filename.remove_extension "a/b/c.ml" ^ " " ^ show_bools [ Filename.is_relative "a/b"; Filename.is_relative "/a/b"; Filename.check_suffix "x.ml" ".ml" ]);
  print_endline ("digest " ^ Digest.to_hex (Digest.string "abc"));

  (* queues and stacks *)
  let q = Queue.create () in
  Queue.add 1 q;
  Queue.push 2 q;
  let qa = Queue.take q and qb = Queue.pop q in
  print_endline ("queue " ^ string_of_int qa ^ string_of_int qb ^ " " ^ string_of_int (Queue.length q) ^ " " ^ show_bools [ Queue.is_empty q ]);
  let st = Stack.create () in
  Stack.push 1 st;
  Stack.push 2 st;
  let sb = Stack.pop st in
  print_endline ("stack " ^ string_of_int sb ^ " " ^ show_opt string_of_int (Stack.top_opt st) ^ " " ^ string_of_int (Stack.length st));

  (* result and either *)
  let mapped = Result.map (fun x -> x + 1) (Ok 3) in
  print_endline ("result " ^ show_opt string_of_int (match mapped with Ok x -> Some x | Error _ -> None) ^ " " ^ show_bools [ Result.is_ok (Ok 1); Result.is_ok (Error "e") ]);
  let l, r = match Either.Left 4 with Either.Left x -> (x, 0) | Either.Right _ -> (0, 0) in
  print_endline ("either " ^ string_of_int l ^ string_of_int r);

  (* the bits of floats *)
  print_endline ("bits " ^ Int64.to_string (Int64.bits_of_float 1.0) ^ " " ^ Printf.sprintf "%.3f" (Int32.float_of_bits (Int32.bits_of_float 1.5)) ^ " " ^ show_bools [ Float.is_finite 1.5; Float.is_finite infinity ] ^ " " ^ Printf.sprintf "%.3f" (Float.ldexp 1.5 3));

  (* where Python's arithmetic of floats raises, OCaml's gives an infinity or a nan *)
  let huge = float_of_string "1e300" and zero = float_of_string "0" and two = float_of_string "2" in
  let show f = if Float.is_nan f then "nan" else if f = 0. then (if Float.sign_bit f then "-0" else "0") else Printf.sprintf "%g" f in
  print_endline ("infinite " ^ String.concat " " (List.map show
    [ huge ** two; Float.neg huge ** 3.; Float.neg huge ** two; zero ** -1.; Float.neg zero ** -1.; Float.neg zero ** -2.; -1. ** 0.5; two ** -1.;
      Float.ldexp 1. 5000; Float.ldexp (-1.) 5000; ldexp 1. 5000; Float.ldexp 1. (-5000); Float.ldexp two 3;
      two /. zero; Float.neg two /. zero; two /. Float.neg zero; zero /. zero; two /. huge; huge *. huge /. two;
      Float.rem two zero; Float.rem (huge *. huge) two; Float.rem two (huge *. huge); Float.rem (-7.) two;
      Float.round (huge *. huge); Float.round (zero /. zero); Float.round huge; Float.round (-0.3); Float.round (-2.5); Float.round 0.49999999999999994;
      Float.floor (huge *. huge); Float.floor (-0.5) ]));

  (* a comparison of its own, 63-bit ints, records and channels of the library *)
  print_endline ("set.rev " ^ show_ints (RSet.elements (RSet.of_list [ 1; 2; 3; 4 ])));
  print_endline ("wrap " ^ string_of_int (max_int + 1) ^ " " ^ string_of_int (1 lsl 62) ^ " " ^ string_of_int (min_int - 1));
  let pos = { Lexing.pos_fname = "f"; pos_lnum = 3; pos_bol = 10; pos_cnum = 15 } in
  print_endline ("position " ^ string_of_int pos.Lexing.pos_lnum ^ " " ^ string_of_int pos.Lexing.pos_cnum);
  Out_channel.with_open_bin "stdlib_q.tmp" (fun oc -> output_string oc "hello channels");
  let ic = open_in_bin "stdlib_q.tmp" in
  let written = really_input_string ic (in_channel_length ic) in
  close_in ic;
  Sys.remove "stdlib_q.tmp";
  print_endline ("channel " ^ written);
  print_endline ("dynamic " ^ Printf.sprintf (if String.length "ab" > 1 then "dyn %d!" else "other %d?") 42);
  let ua = Hashtbl.create 4 and ub = Hashtbl.create 4 in
  Hashtbl.replace ua 1 ();
  Hashtbl.iter (Hashtbl.replace ub) ua;
  print_endline ("unit.replace " ^ string_of_int (Hashtbl.length ub));

  (* keys of a union, a list and an option: Hashtbl.hash is caml_hash's, and the order is OCaml's *)
  print_endline ("hashtbl.hash.keys " ^ string_of_int (Hashtbl.hash (K1 5)) ^ " " ^ string_of_int (Hashtbl.hash [ 1; 2; 3 ])
                 ^ " " ^ string_of_int (Hashtbl.hash (Some (1, "x"))) ^ " " ^ string_of_int (Hashtbl.hash (K2 (7, "z"))));
  let sk = Hashtbl.create 4 in
  List.iter (fun k -> Hashtbl.replace sk k (show_skey k)) [ K1 1; K2 (2, "a"); K0; K1 3; K2 (4, "b") ];
  let order = ref [] in
  Hashtbl.iter (fun k _ -> order := show_skey k :: !order) sk;
  print_endline ("hashtbl.order " ^ String.concat "," (List.rev !order));

  (* Format's boxes and breaks *)
  print_endline ("format.box " ^ Format.asprintf "@[<hov 2>alpha@ beta@ gamma@]@.");
  print_endline ("format.vbox " ^ Format.asprintf "x@[<v 1>@,a@,b@]y");
  print_endline ("format.args " ^ Format.asprintf "@[<hv 3>%d@,%s@]" 42 "abc");
  Format.printf "@[<hov 2>print@ me@]@.";

  (* a channel read a line at a time, then from the start *)
  Out_channel.with_open_bin "stdlib_q.tmp2" (fun oc -> output_string oc "line1\nline2\n");
  let ic2 = open_in_bin "stdlib_q.tmp2" in
  let l1 = input_line ic2 in
  seek_in ic2 0;
  let c1 = input_byte ic2 in
  let ibuf = Bytes.create 3 in
  let got = input ic2 ibuf 0 3 in
  let piece = Bytes.sub_string ibuf 0 got in
  let rest = really_input_string ic2 (in_channel_length ic2 - 4) in
  close_in ic2;
  Sys.remove "stdlib_q.tmp2";
  print_endline ("channel.api " ^ l1 ^ " " ^ String.make 1 (Char.chr c1) ^ " " ^ piece ^ " " ^ string_of_int (String.length rest));

  (* loops, recursion and exceptions, for the forms the library sits in *)
  let rec sum_to n acc = if n = 0 then acc else sum_to (n - 1) (acc + n) in
  print_endline ("rec " ^ string_of_int (sum_to 100 0));
  let total = ref 0 in
  for i = 1 to 10 do total := !total + i done;
  print_endline ("for " ^ string_of_int !total);
  print_endline ("try " ^ (try "got " ^ List.assoc 3 [ (1, "a") ] with Not_found -> "not_found"));
  print_endline ("try2 " ^ (try string_of_int (IS.min_elt IS.empty) with Not_found -> "empty" | _ -> "other"));
  print_endline ("try3 " ^ (try string_of_int (IM.find 9 IM.empty) with Not_found -> "absent"));
  print_endline ("try4 " ^ (try string_of_int (HT.find (HT.create 1) "x") with Not_found -> "absent"));

  visit (Some (K1 3)) (0, "n");
  visit (Some (K2 (0, "z"))) (0, "");
  visit (Some (K2 (1, "z"))) (2, "");
  visit None (0, "");
  print_endline ("loop.left " ^ Buffer.contents seen);
  let raising n () = if n = 0 then raise Not_found else raise (Coded (n, "c" ^ string_of_int n)) in
  print_endline ("exception.when " ^ String.concat "," (List.map (fun n -> caught (raising n)) [ 20; 7; 3; 0 ]));
  print_endline ("exception.value " ^ result_of (raising 4) ^ " " ^ result_of (raising 0));
  print_endline ("type.again " ^ string_of_bool (again_is (K1 2) (K1 2)) ^ " " ^ string_of_bool (again_is K0 (K1 2)));
  (* a small function in an argument of its own call; a name that the runtime has *)
  let wrap (l, r) = let both = l ^ r in both ^ "|" ^ both in
  print_endline ("inline.nested " ^ wrap (wrap ("a", "b"), wrap ("c", "d")));
  let append = [ 1 ] in
  print_endline ("name.append " ^ show_ints (append @ [ 2 ] @ append));
  print_endline (Printf.sprintf "printf.sizes %Ld %Lx %lx %x %X" (-5L) (-1L) (-1l) (-1) (-2));

  let back = save () in
  kept := 7; back ();
  let same x = x + 0 in
  let c = counted same in
  let one = c 1 in
  let two = c 2 in
  print_endline ("staged " ^ show_ints [ !kept; one; two ]);
  let by_length = first_by String.length words in
  print_endline ("key.any " ^ show_opt Fun.id (by_length 3) ^ " " ^ show_opt Fun.id (by_length 6) ^ " " ^ show_opt Fun.id (by_length 9));
  print_endline ("exception.equal " ^ ending (fun () -> raise Stop) ^ " " ^ ending (fun () -> raise Not_found));
  print_endline ("exception.items " ^ show_ints [ first_code (fun () -> raise (Coded_list [ 4; 5 ])); first_code (fun () -> raise (Coded_list [])) ]);
  let plus a b = a + b in
  let add = lazy plus in
  print_endline ("lazy.function " ^ string_of_int (Lazy.force add 3 4));
  print_endline ("compare.array " ^ show_ints (List.map Array.length (List.sort compare [ [| 1; 2 |]; [| 9 |]; [| 1; 1; 1 |] ])));
  let shown = function `Red -> "red" | `Blue -> "blue" | `Mixed n -> "mixed" ^ string_of_int n in
  print_endline ("compare.variant " ^ show_words (List.map shown (List.sort compare [ `Mixed 2; `Red; `Mixed 1; `Blue ])));
  let inner = ref [] in
  let filled = found_by (fun () -> found := 1 :: !found; inner := found_by (fun () -> found := [ 5; 6 ]); found := 2 :: !found) in
  print_endline ("place.ref " ^ show_ints filled ^ " " ^ show_ints !inner ^ " " ^ show_ints !found);
  let count, last = noted { words = [ "x" ]; last = Some 1 } (fun n -> n.words <- "a" :: "b" :: n.words; n.last <- Some 3) in
  print_endline ("place.field " ^ show_ints [ count; last ]);
  (* the edges of an int and of an int64: the runtime is compiled with ints of 64 bits that wrap too *)
  let edges = [ 0; 1; -1; 2; -2; 7; -7; 10; 1000003; 0xFFFF_FFFF; -0x1_0000_0001; 1 lsl 61; max_int; max_int - 1; min_int; min_int + 1 ] in
  let edges64 = [ 0L; 1L; -1L; 3L; -3L; 0xFFFF_FFFFL; Int64.max_int; Int64.sub Int64.max_int 1L; Int64.min_int; Int64.add Int64.min_int 1L ] in
  let tried f = try string_of_int (f ()) with Division_by_zero -> "/0" in
  let tried64 f = try Int64.to_string (f ()) with Division_by_zero -> "/0" in
  List.iter (fun a ->
      print_endline ("int.edge " ^ string_of_int a ^ " " ^ show_ints [ -a; abs a; succ a; pred a; lnot a; a lsl 1; a lsl 62; a lsr 1; a lsr 62; a asr 1; a asr 62; Hashtbl.hash a ]
                     ^ Printf.sprintf " %d %x %X %o %u" a a a a a);
      List.iter (fun b ->
          print_endline (show_ints [ a + b; a - b; a * b; a land b; a lor b; a lxor b; compare a b ] ^ tried (fun () -> a / b) ^ " " ^ tried (fun () -> a mod b))) edges) edges;
  List.iter (fun a ->
      print_endline ("int64.edge " ^ Printf.sprintf "%Ld %Lx %LX %Lo %Lu %020Lx " a a a a a a
                     ^ String.concat " " (List.map Int64.to_string [ Int64.neg a; Int64.lognot a; Int64.shift_left a 1; Int64.shift_left a 63; Int64.shift_right a 1; Int64.shift_right_logical a 1; Int64.shift_right_logical a 63; Int64.shift_right_logical a 0 ]));
      List.iter (fun b ->
          print_endline (String.concat " " (List.map Int64.to_string [ Int64.add a b; Int64.sub a b; Int64.mul a b; Int64.logand a b; Int64.logor a b; Int64.logxor a b ])
                         ^ " " ^ tried64 (fun () -> Int64.div a b) ^ " " ^ tried64 (fun () -> Int64.rem a b) ^ " " ^ string_of_int (Int64.compare a b))) edges64) edges64;
  List.iter (fun s ->
      print_endline ("number " ^ s ^ " " ^ show_opt string_of_int (int_of_string_opt s) ^ " " ^ show_opt Int64.to_string (Int64.of_string_opt s)))
    [ "0"; "-0"; "+7"; "1_000"; "_1"; ""; "-"; "0x"; "4611686018427387903"; "4611686018427387904"; "-4611686018427387904"; "-4611686018427387905"; "9223372036854775807";
      "9223372036854775808"; "-9223372036854775808"; "-9223372036854775809"; "18446744073709551615"; "18446744073709551616"; "99999999999999999999999"; "0x7fffffffffffffff"; "0x8000000000000000";
      "0xffffffffffffffff"; "-0xffffffffffffffff"; "0x10000000000000000"; "0x3fffffffffffffff"; "0x4000000000000000"; "0o777777777777777777777"; "0o1777777777777777777777"; "0o2000000000000000000000";
      "0b101"; "0u12"; "0u9223372036854775807"; "0u9223372036854775808"; "0u18446744073709551615"; "0u18446744073709551616"; "-0u5"; "0u92233720368547758080"; "0xg"; "12a"; "0b2" ];
  List.iter (fun x ->
      print_endline ("float.bits " ^ Int64.to_string (Int64.bits_of_float x) ^ " " ^ string_of_int (Hashtbl.hash x) ^ Printf.sprintf " %h %.3h" x x))
    [ 0.0; -0.0; 1.0; -1.5; 1e300; -1e-300; 5e-324; infinity; neg_infinity; 0.1 ];
  let timed : (string * float, int) Hashtbl.t = Hashtbl.create 4 in
  List.iteri (fun i k -> Hashtbl.replace timed k i) [ ("a", 1.5); ("a", 0.0); ("b", 1.5); ("a", -0.0); ("a", 1.5); ("c", nan); ("c", nan); ("d", 1e300); ("d", infinity) ];
  print_endline ("key.float " ^ show_ints (Hashtbl.length timed :: List.sort compare (Hashtbl.fold (fun _ v l -> v :: l) timed [])) ^ " " ^ show_opt string_of_int (Hashtbl.find_opt timed ("a", 0.0)));
  Hashtbl.iter (fun (s, _) v -> print_endline ("key.float.order " ^ s ^ string_of_int v)) timed;
  let did = Buffer.create 16 in
  let noted on x = if on then (Buffer.add_string did ("noted " ^ x ^ ";"); fun n -> n + String.length x) else fun _ -> 0 in
  let noted_too x = noted true x in
  let of_kind = function `On x -> noted_too x | `Off -> fun n -> -n in
  let f = noted_too "abc" and g = of_kind (`On "de") and h = of_kind `Off in
  Buffer.add_string did "made;";
  print_endline ("staged.if " ^ show_ints [ f 1; f 2; g 1; h 3; noted false "x" 1 ] ^ " " ^ Buffer.contents did);
  let b = Buffer.create 16 in
  let p fmt = Printf.bprintf b fmt in
  p "%s of %d%%, " "50%d" 3; p "100%%";
  print_endline ("printf.own " ^ Buffer.contents b);
  let missing f = match f "no/such/directory" with _ -> "there" | exception Sys_error m -> m in
  print_endline ("sys.missing " ^ missing Sys.readdir ^ "; " ^ missing (fun d -> [| string_of_bool (Sys.is_directory d) |]));
  loops ()
