(* SPDX-License-Identifier: MIT *)
(* Where the compiler's own directories are, runtime/ and stdlib/: beside a directory that the executable is in, as in the
   source tree (_build/default/...) and in an unpacked release (bin/snakehead; tools/dist.py). *)

module Unix = Host_unix

(* The directory [name] that holds the file [has], found upward from the executable: from the name it was started by, then
   from the file which that is a link to (Linux gives the file at once, macOS the link); else upward from the current
   directory. The executable's own come first: a program compiled inside another Snakehead's tree is not compiled with that
   one's runtime. *)
let find name ~has =
  let rec up d =
    let cand = Filename.concat d name in
    if Syntax.Seen.file_exists (Filename.concat cand has) then Some cand
    else
      let parent = Filename.dirname d in
      if parent = d then None else up parent in
  let exe = Sys.executable_name in
  let real = try Unix.realpath exe with Unix.Unix_error _ | Invalid_argument _ -> exe in
  List.find_map (fun start -> up (start ())) [ (fun () -> Filename.dirname exe); (fun () -> Filename.dirname real); Sys.getcwd ]

(* Whether [root], the directory that runtime/ and stdlib/ are in, is an unpacked release and not the source tree: by the file
   that tools/dist.py puts there. A release has bin/shvm and lib/standard.shbc, made already, and is never written to. *)
let released root = Sys.file_exists (Filename.concat root "snakehead-release.txt")
