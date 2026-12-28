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

let show_set s = "{" ^ show_ints (IS.elements s) ^ "}"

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

  (* loops, recursion and exceptions, for the forms the library sits in *)
  let rec sum_to n acc = if n = 0 then acc else sum_to (n - 1) (acc + n) in
  print_endline ("rec " ^ string_of_int (sum_to 100 0));
  let total = ref 0 in
  for i = 1 to 10 do total := !total + i done;
  print_endline ("for " ^ string_of_int !total);
  print_endline ("try " ^ (try "got " ^ List.assoc 3 [ (1, "a") ] with Not_found -> "not_found"));
  print_endline ("try2 " ^ (try string_of_int (IS.min_elt IS.empty) with Not_found -> "empty" | _ -> "other"));
  print_endline ("try3 " ^ (try string_of_int (IM.find 9 IM.empty) with Not_found -> "absent"));
  print_endline ("try4 " ^ (try string_of_int (HT.find (HT.create 1) "x") with Not_found -> "absent"))
