(* SPDX-License-Identifier: MIT *)
(* The names of what the compiler makes of a definition and puts beside it, in its module: a decorated
   function's def and its decorators' arguments, a default value, a class's attribute, a cache. Each says
   which definition it is of, for the REPL gives the second `def f` of a session, and all that was made of
   it, names of their own (Vm.Chunk.device_name). So a name must be read back into what it was made of, and
   two that are made of different things must differ: f_a's b is not f's a_b.

       name default [ "f"; "x" ]         $default_f$_x
       name default [ "C"; "m"; "x" ]    $default_C$_m$_x
       name decorated [ "f" ]            _decorated_f

   No name of a program has a "$". In a part that is itself such a name (a decorated function's default) a
   "$" before "_" or "S" is written "$S"; that of an earlier definition of the REPL's (`f$1`) stays. The
   VM finds a class's attributes by the same form (runtime/vm/dynamic.inc, class_attr). *)

let decorated = "_decorated_"        (* Decorate *)
let of_class = "<class>"             (* what stands for a class: a function that makes one of its methods (Hir.closure_qualnames) *)
let in_loop = "_dyneach_"            (* what begins the name of a function that makes one def of a loop (Dynamic.defaults, Hir.closure_qualnames) *)
let class_attr = "_dyncls_"          (* Dynamic.class_attrs, Dynamic.enums *)
let dyn_default = "_dyndef_"         (* Dynamic.defaults *)
let default = "$default_"            (* Def_defaults *)
let class_const = "$class_"          (* Class_consts *)
let memo = [ "$cached_"; "$value_"; "$info_"; "$clear_"; "$cache_"; "$hits_"; "$misses_" ]   (* Memo, of a function or [path] *)

let kinds = decorated :: class_attr :: dyn_default :: default :: class_const :: memo

let quote s =
  let b = Buffer.create (String.length s) and n = String.length s in
  String.iteri (fun i c ->
      Buffer.add_char b c;
      if c = '$' && i + 1 < n && (s.[i + 1] = '_' || s.[i + 1] = 'S') then Buffer.add_char b 'S') s;
  Buffer.contents b

let path parts = String.concat "$_" (List.map quote parts)

(* The names made of one part alone, which a program could write too. Lifetime: the process. *)
let alone : (string, unit) Hashtbl.t = Hashtbl.create 16

let name kind parts =
  let n = kind ^ path parts in
  (match parts with [ _ ] -> Hashtbl.replace alone n () | _ -> ());
  n

(* What [name] was given, or None for another name *)
let parts n : (string * string list) option =
  match List.find_opt (fun k -> String.starts_with ~prefix:k n && String.length n > String.length k) kinds with
  | None -> None
  | Some kind ->
    let len = String.length n and b = Buffer.create 16 and found = ref [] in
    let next () = found := Buffer.contents b :: !found; Buffer.clear b in
    let rec go i =
      if i < len then
        if n.[i] = '$' && i + 1 < len && n.[i + 1] = '_' then (next (); go (i + 2))
        else if n.[i] = '$' && i + 1 < len && n.[i + 1] = 'S' then (Buffer.add_char b '$'; go (i + 2))
        else (Buffer.add_char b n.[i]; go (i + 1)) in
    go (String.length kind);
    next ();
    match !found with
    | [ _ ] when not (Hashtbl.mem alone n || List.mem kind memo) -> None
    | ps -> Some (kind, List.rev ps)

(* A name, or a text with names in it, as the program wrote it: without the number that a definition has where there are several
   (`f$1`: Redefined, the REPL's earlier ones) *)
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
