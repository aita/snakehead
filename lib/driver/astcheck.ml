(* `snakehead check` compares its tree with CPython's ast for the file
   (specification 7.1), when CPython and tests/parser/ast_dump.py are present. *)

type result = Same | Different of string | Unavailable of string

let compare ~root file =
  let script = Filename.concat root "tests/parser/ast_dump.py" in
  let python = Toolchain.find_on_path (try Sys.getenv "PATH" with Not_found -> "") (if Sys.win32 then "python.exe" else "python3") in
  match python with
  | None -> Unavailable "python not found"
  | Some _ when not (Sys.file_exists script) -> Unavailable (script ^ " not found")
  | Some py ->
    let expected = String.trim (Toolchain.capture py [ "-I"; script; file ]) in
    let ours = Syntax.Dump.module_ (Syntax.Parse.module_ (Syntax.Parse.read_file file)) in
    if expected = "" then Unavailable "CPython could not parse the file"
    else if expected = ours then Same
    else begin
      let n = min (String.length expected) (String.length ours) in
      let i = ref 0 in
      while !i < n && expected.[!i] = ours.[!i] do incr i done;
      let lo = max 0 (!i - 60) in
      let cut s = String.sub s lo (min 120 (String.length s - lo)) in
      Different (Printf.sprintf "snakehead:   ...%s\n  CPython: ...%s" (cut ours) (cut expected))
    end
