(* SPDX-License-Identifier: MIT *)
(* What a chunk of the REPL changes in the code [Vmgen] generates: the device's names of what was
   defined more than once, the lines, what the device has already. Of a whole program: nothing, each
   function here gives back what it is given. [Repl_chunk] sets it, and makes a chunk's image. *)

open Hir

(* -- names ----------------------------------------------------------------------------- *)

(* In a chunk of the REPL, a name of its module that was bound more than once (`def f` typed
   again) has a name on the device for each definition: the first is `f`, the second `f$2`, so
   that what was made of an earlier one goes on with it. The tree has the last one as `f` and an
   earlier one, where something still refers to it, as `f$1`. [device_names]: the device's name
   of each that differs from the tree's; [chunk_mod]: that module ("": no chunk). *)
let device_names : (string, string) Hashtbl.t = Hashtbl.create 8
let chunk_mod = ref ""
(* The same of a whole module loaded again: `m$2` *)
let device_modules : (string, string) Hashtbl.t = Hashtbl.create 8
let device_module md = if Hashtbl.length device_modules = 0 then md else Option.value (Hashtbl.find_opt device_modules md) ~default:md

let device_name md n =
  if md <> !chunk_mod || Hashtbl.length device_names = 0 then n
  else match Hashtbl.find_opt device_names n with
    | Some d -> d
    | None ->
      (* (a class attribute's variable has its class's name in it, by which the VM finds it) *)
      let prefix = "_dyncls_" in
      (* and so have the variables of a function's defaults and what its decorators are given, up to a "$"
         that is not the number of an earlier definition: _dyndef_f$x, _decorated_f$1$_2 *)
      let made = List.find_opt (fun p -> String.starts_with ~prefix:p n) [ "_dyndef_"; "_decorated_" ] in
      if made <> None then begin
        let p = String.length (Option.get made) and len = String.length n in
        let digit i = i < len && n.[i] >= '0' && n.[i] <= '9' in
        let stop = Option.value (String.index_from_opt n p '$') ~default:len in
        let rec number i = if digit i then number (i + 1) else i in
        let stop = if digit (stop + 1) then number (stop + 1) else stop in
        match Hashtbl.find_opt device_names (String.sub n p (stop - p)) with
        | Some d -> Option.get made ^ d ^ String.sub n stop (len - stop)
        | None -> n
      end
      else if not (String.starts_with ~prefix n) then n
      else
        let of_class = Hashtbl.fold (fun c d acc ->
            let p = prefix ^ c ^ "__" in
            if String.starts_with ~prefix:p n && (match acc with Some (q, _) -> String.length q < String.length p | None -> true)
            then Some (p, d) else acc) device_names None in
        match of_class with
        | Some (p, d) -> prefix ^ d ^ "__" ^ String.sub n (String.length p) (String.length n - String.length p)
        | None -> n

(* A type's name as part of a link (Box[P]): the classes in it by their device's names *)
let link_ty t =
  let s = ty_name t in
  if !chunk_mod = "" || Hashtbl.length device_names = 0 then s
  else begin
    let b = Buffer.create (String.length s) and n = String.length s in
    let ident c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '_' || c = '$' || Char.code c >= 128 in
    let rec go i =
      if i < n then
        if ident s.[i] then begin
          let j = ref i in
          while !j < n && ident s.[!j] do incr j done;
          Buffer.add_string b (device_name !chunk_mod (String.sub s i (!j - i)));
          go !j
        end
        else (Buffer.add_char b s.[i]; go (i + 1)) in
    go 0;
    Buffer.contents b
  end

(* A name, or a text with names in it, as the program wrote it: an earlier definition's (`P$1`)
   without its number *)
let written_name s =
  if not (String.contains s '$') then s
  else begin
    let b = Buffer.create (String.length s) and n = String.length s in
    let digit i = i < n && s.[i] >= '0' && s.[i] <= '9' in
    let rec go i =
      if i < n then
        if s.[i] = '$' && i > 0 && digit (i + 1) then begin
          let j = ref (i + 1) in
          while digit !j do incr j done;
          go !j
        end
        else (Buffer.add_char b s.[i]; go (i + 1)) in
    go 0;
    Buffer.contents b
  end

(* -- code ------------------------------------------------------------------------------ *)

(* which of the chunk's expression statements were typed, by place (the checker makes others: the
   call of a with statement's __enter__) *)
let echoes : (loc -> bool) ref = ref (fun _ -> true)

(* a REPL chunk: a later chunk may override any method in a subclass, so every method call
   goes through the vtable *)
let late_bind = ref false

(* the file and the line the image records for line [l] of module [md]: a REPL chunk's are its own
   ("<stdin>-3") *)
let chunk_place : (int -> string * int) ref = ref (fun l -> ("", l))
let in_chunk md = !chunk_mod <> "" && md = !chunk_mod
let image_line md l = if in_chunk md then snd (!chunk_place l) else l
let image_file md file l = if in_chunk md then fst (!chunk_place l) else file

(* -- what the device has ----------------------------------------------------------------- *)

(* What the device has of the REPL's earlier chunks: the links of the functions and classes of
   other modules and of the generics' instances. [Repl] adds a chunk's once the device took it. *)
let on_device : (string, unit) Hashtbl.t = Hashtbl.create 64
(* whether the chunk compiles again what is at this place *)
let compiled_again : (loc -> bool) ref = ref (fun _ -> false)
