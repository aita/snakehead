(* SPDX-License-Identifier: MIT *)
(* A text looked for in another, as it is written *)

let at part text i = i >= 0 && i + String.length part <= String.length text && String.sub text i (String.length part) = part

(* where it is first, at [from] or after *)
let first (part : string) (text : string) (from : int) : int option =
  if part = "" then Some from
  else
    let rec go i = match String.index_from_opt text i part.[0] with
      | Some i when at part text i -> Some i
      | Some i -> go (i + 1)
      | None -> None in
    if from > String.length text then None else go from

(* where it is last *)
let last (part : string) (text : string) : int option =
  let rec go i = if i < 0 then None else if at part text i then Some i else go (i - 1) in
  go (String.length text - String.length part)

let replace_all (part : string) (by : string) (text : string) : string =
  let b = Buffer.create (String.length text) in
  let rec go i = match first part text i with
    | Some k when part <> "" -> Buffer.add_string b (String.sub text i (k - i)); Buffer.add_string b by; go (k + String.length part)
    | _ -> Buffer.add_string b (String.sub text i (String.length text - i)) in
  go 0;
  Buffer.contents b

(* the end of the run of characters that [f] takes, from [i] on *)
let rec run (f : char -> bool) (text : string) (i : int) : int = if i < String.length text && f text.[i] then run f text (i + 1) else i
let digit c = c >= '0' && c <= '9'
