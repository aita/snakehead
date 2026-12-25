(* SPDX-License-Identifier: MIT *)
(* Text in a terminal: its characters and the columns they take. *)

let within table c =
  let rec find lo hi =
    if lo > hi then false
    else
      let mid = (lo + hi) / 2 in
      let first, last = table.(mid) in
      if c < first then find lo (mid - 1) else if c > last then find (mid + 1) hi else true in
  find 0 (Array.length table - 1)

(* The columns of a code point (a control character is shown as ^A: two) *)
let char_width c =
  if c < 32 || c = 127 then 2
  else if c < 0x300 then 1
  else if within Width_data.zero c then 0
  else if within Width_data.wide c then 2
  else 1

(* The code point at byte i of s and the bytes it takes (a byte that is no UTF-8: itself) *)
let decode s i =
  let d = String.get_utf_8_uchar s i in
  if Uchar.utf_decode_is_valid d then (Uchar.to_int (Uchar.utf_decode_uchar d), Uchar.utf_decode_length d)
  else (0xFFFD, 1)

let width s =
  let rec go i w = if i >= String.length s then w else let c, n = decode s i in go (i + n) (w + char_width c) in
  go 0 0
