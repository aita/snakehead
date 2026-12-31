(* SPDX-License-Identifier: MIT *)
(* What a header declares, one line a name: by it a program finds whether the C++ of a standard module that was made without it
   (the shared library, Driver.Library_files) has all that the module's C++ for this program would have. A line names the
   namespace or class, the type and the name; comments, places and bodies are not in it. *)

open Cpp

let squeeze s =
  let words = List.filter (fun w -> w <> "" && w <> "SNK_SMALL") (String.split_on_char ' ' (String.map (fun c -> if c = '\n' || c = '\t' then ' ' else c) s)) in
  String.concat " " words

(* (a text of several lines may hold comments, which name the program's lines) *)
let text t =
  let line l =
    let rec cut i = match String.index_from_opt l i '/' with
      | Some k when k + 1 < String.length l && l.[k + 1] = '/' && not (String.contains (String.sub l 0 k) '"') -> String.sub l 0 k
      | Some k when k + 1 < String.length l -> cut (k + 1)
      | _ -> l in
    if l = "" then l else cut 0 in
  squeeze (String.concat " " (List.map line (String.split_on_char '\n' t)))

(* A virtual function is declared as such and as a function: one that need not be virtual may be *)
let both within s =
  let virt = "virtual " in
  let rec find i = if i + 8 > String.length s then None else if String.sub s i 8 = virt && (i = 0 || s.[i - 1] = ' ') then Some i else find (i + 1) in
  match find 0 with
  | None -> [ within ^ s ]
  | Some i -> let plain = String.sub s 0 i ^ String.sub s (i + 8) (String.length s - i - 8) in [ within ^ s; within ^ plain ]

(* [s], a function's, without its parameters' defaults: a call has each argument, a default one too (Semantic.Def_defaults) *)
let without_defaults s =
  let b = Buffer.create (String.length s) and n = String.length s in
  (* [depth]: the brackets open; [skip]: those that were where the default began *)
  let rec go i depth skip =
    if i < n then begin
      let c = s.[i] in
      let depth' = match c with '(' | '{' | '[' -> depth + 1 | ')' | '}' | ']' -> depth - 1 | _ -> depth in
      match skip with
      | Some d when depth' >= d && not (c = ',' && depth = d) -> go (i + 1) depth' skip
      | Some _ -> Buffer.add_char b c; go (i + 1) depth' None
      | None when depth > 0 && i + 3 <= n && String.sub s i 3 = " = " -> go (i + 3) depth (Some depth)
      | None -> Buffer.add_char b c; go (i + 1) depth' None
    end in
  go 0 0 None;
  Buffer.contents b

let func within (f : func) =
  both within (without_defaults (squeeze (Printf.sprintf "%s%s %s(%s)%s" f.prefix f.ret f.name (String.concat ", " f.params) f.qual)))

(* What only the header itself reads: the runtime's names that it uses alone, the names of its fields for reflection *)
let inner t =
  (String.starts_with ~prefix:"using " t && not (String.contains t '=')) || String.starts_with ~prefix:"inline constexpr char reflect_pool_[]" t

(* The struct of a function in a function (f_closure_0), which that one's body makes: numbered among those that the program reaches *)
let is_closure name =
  let last = match String.rindex_opt name ' ' with Some k -> String.sub name (k + 1) (String.length name - k - 1) | None -> name in
  match String.rindex_opt last '_' with
  | Some k -> k + 1 < String.length last && String.for_all (fun c -> c >= '0' && c <= '9') (String.sub last (k + 1) (String.length last - k - 1))
              && String.ends_with ~suffix:"_closure" (String.sub last 0 k)
  | None -> false

let of_file (f : file) : string list =
  let out = ref [] in
  let add = List.iter (fun s -> out := s :: !out) in
  let member within = function
    | MField (_, name, _) when String.starts_with ~prefix:"tmp_" name -> ()   (* (a generator's own) *)
    | MField (ty, name, _) -> add [ within ^ squeeze (ty ^ " " ^ name) ]
    | MText t -> let t = text t in if t <> "" then add (both within t)
    | MFunc f -> add (func within f)
    | MBlank -> () in
  let rec decl within = function
    | DNamespace (n, _, ds) -> List.iter (decl (within ^ n ^ " ")) ds
    | DStruct (_, name, base, members, _) ->
      let name = squeeze name in
      if not (is_closure name) then begin
      add [ within ^ "struct " ^ name ^ match base with Some b -> " : " ^ squeeze b | None -> "" ];
      List.iter (member (within ^ name ^ ": ")) members
      end
    | DFunc f when is_closure (List.hd (String.split_on_char '<' (squeeze f.name))) -> ()
    | DFunc f -> add (func within f)
    | DText t -> let t = text t in if t <> "" && not (inner t) then add [ within ^ if String.ends_with ~suffix:");" t then without_defaults t else t ]
    | DComment _ | DBlank -> () in
  List.iter (decl "") f.decls;
  List.sort_uniq compare !out
