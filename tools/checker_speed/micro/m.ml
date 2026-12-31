let has l k = List.exists (fun x -> x = k) l
let shifted l d = List.map (fun x -> x + d) l
let total l w = List.fold_left (fun a x -> a + x * w) 0 l
let () =
  let l = ref [] in
  for i = 0 to 19 do l := i :: !l done;
  let n = ref 0 in
  for r = 0 to 1_999_999 do
    if has !l (r mod 40) then incr n;
    let m = shifted !l (r mod 7) in
    n := !n + total m 3 mod 5
  done;
  print_int !n; print_newline ()
