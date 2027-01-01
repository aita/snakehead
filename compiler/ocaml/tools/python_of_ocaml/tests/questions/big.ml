(* SPDX-License-Identifier: MIT *)
(* The answers of Bigint: big.exe QUESTIONS OUTPUT ROUNDS, a question OPERATION A B. harness/run_big.py is the same. *)
module B = Syntax.Bigint
let show q = match String.split_on_char ' ' q with
  | [ op; a; b ] ->
    let x = B.of_string a and y = B.of_string b in
    let k = match B.to_int y with Some v -> v | None -> 0 in
    (try match op with
      | "add" -> B.to_string (B.add x y) | "sub" -> B.to_string (B.sub x y) | "mul" -> B.to_string (B.mul x y)
      | "div" -> B.to_string (B.fdiv x y) | "mod" -> B.to_string (B.fmod x y) | "tdiv" -> let q, r = B.tdivmod x y in B.to_string q ^ " " ^ B.to_string r
      | "cmp" -> string_of_int (B.compare x y) ^ string_of_bool (B.equal x y)
      | "shl" -> B.to_string (B.shift_left x (k land 255)) | "shr" -> B.to_string (B.shift_right x (k land 255))
      | "pow" -> B.to_string (B.pow x (k land 15)) | "not" -> B.to_string (B.lognot x)
      | "wrap" -> Int64.to_string (B.to_int64_wrapped x) ^ (match B.to_int64 x with Some v -> Int64.to_string v | None -> "-")
      | "bits" -> string_of_int (B.bit_length x) | "float" -> Printf.sprintf "%.17e" (B.to_float x)
      | "hex" -> B.to_string_base 16 x ^ B.to_string_base 2 x | "int" -> B.to_string (B.of_int k)
      | _ -> failwith op
    with Division_by_zero -> "zero")
  | _ -> failwith q
let () =
  let qs = In_channel.with_open_bin Sys.argv.(1) In_channel.input_all |> String.split_on_char '\n' |> List.filter (( <> ) "") in
  Out_channel.with_open_bin Sys.argv.(2) (fun oc -> for i = 1 to int_of_string Sys.argv.(3) do let l = List.map show qs in if i = 1 then List.iter (fun l -> output_string oc (l ^ "\n")) l done)
