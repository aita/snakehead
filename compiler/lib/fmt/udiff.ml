(* SPDX-License-Identifier: MIT *)
(* A unified diff of two texts (snakehead fmt --diff), three lines of context. *)

let lines s =
  let strip l = let n = String.length l in if n > 0 && l.[n - 1] = '\r' then String.sub l 0 (n - 1) else l in
  let l = List.map strip (String.split_on_char '\n' s) in
  match List.rev l with "" :: r -> Array.of_list (List.rev r) | _ -> Array.of_list l

let diff ~name a b =
  let x = lines a and y = lines b in
  let n = Array.length x and m = Array.length y in
  (* the longest common subsequence table, from the ends *)
  let t = Array.make_matrix (n + 1) (m + 1) 0 in
  for i = n - 1 downto 0 do
    for j = m - 1 downto 0 do
      t.(i).(j) <- (if x.(i) = y.(j) then t.(i + 1).(j + 1) + 1 else max t.(i + 1).(j) t.(i).(j + 1))
    done
  done;
  (* the edit script: `Same (i, j) | `Del i | `Add j *)
  let ops = ref [] in
  let i = ref 0 and j = ref 0 in
  while !i < n || !j < m do
    if !i < n && !j < m && x.(!i) = y.(!j) then (ops := `Same (!i, !j) :: !ops; incr i; incr j)
    else if !i < n && (!j >= m || t.(!i + 1).(!j) >= t.(!i).(!j + 1)) then (ops := `Del !i :: !ops; incr i)
    else (ops := `Add !j :: !ops; incr j)
  done;
  let ops = Array.of_list (List.rev !ops) in
  let k = Array.length ops in
  let buf = Buffer.create 1024 in
  Buffer.add_string buf (Printf.sprintf "--- %s\n+++ %s\n" name name);
  let changed p = match ops.(p) with `Same _ -> false | _ -> true in
  let p = ref 0 in
  while !p < k do
    if changed !p then begin
      (* a hunk: from 3 before this change to 3 after the last change within 6 of each other *)
      let start = max 0 (!p - 3) in
      let stop = ref !p in
      let q = ref !p in
      while !q < k && (changed !q || (let r = ref !q in while !r < k && not (changed !r) do incr r done; !r < k && !r - !q <= 6)) do
        if changed !q then stop := !q;
        incr q
      done;
      let stop = min (k - 1) (!stop + 3) in
      (* the lines of each side before the hunk, and in it *)
      let ia = ref 0 and ib = ref 0 and na = ref 0 and nb = ref 0 in
      for r = 0 to start - 1 do
        match ops.(r) with `Same _ -> incr ia; incr ib | `Del _ -> incr ia | `Add _ -> incr ib
      done;
      for r = start to stop do
        match ops.(r) with `Same _ -> incr na; incr nb | `Del _ -> incr na | `Add _ -> incr nb
      done;
      let from n i = if n = 0 then i else i + 1 in
      Buffer.add_string buf (Printf.sprintf "@@ -%d,%d +%d,%d @@\n" (from !na !ia) !na (from !nb !ib) !nb);
      for r = start to stop do
        match ops.(r) with
        | `Same (i, _) -> Buffer.add_string buf (" " ^ x.(i) ^ "\n")
        | `Del i -> Buffer.add_string buf ("-" ^ x.(i) ^ "\n")
        | `Add j -> Buffer.add_string buf ("+" ^ y.(j) ^ "\n")
      done;
      p := stop + 1
    end else incr p
  done;
  Buffer.contents buf
