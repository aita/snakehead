(* SPDX-License-Identifier: MIT *)
(* Sessions that add entries while others find the file too long and write it anew: each entry is in
   it afterwards, in its session's order, and nothing is left beside the file. *)

let sessions = 6 and entries = 300

let () =
  if not Sys.win32 then begin   (* (it has no fork) *)
    let dir = Filename.temp_dir "history" "" in
    let file = Filename.concat dir "h" in
    let too_long = History.limit + (History.limit / 5) + 1 in
    Out_channel.with_open_bin file (fun oc -> for i = 1 to too_long do output_string oc (Printf.sprintf "\"old %d\"\n" i) done);
    let session s =
      for i = 1 to entries do
        History.add file (Printf.sprintf "s%d\n%d" s i);
        if i mod 50 = s then begin
          (* (long again, for the next to write anew) *)
          for _ = 1 to 10 do History.add file (String.concat "\n" [ "old"; "x" ]) done;
          ignore (History.load file)
        end
      done in
    let pids = List.init sessions (fun s -> match Unix.fork () with 0 -> session s; Unix._exit 0 | pid -> pid) in
    List.iter (fun pid -> match Unix.waitpid [] pid with _, Unix.WEXITED 0 -> () | _ -> prerr_endline "FAIL: a session ended badly"; exit 1) pids;
    let got = List.rev (History.load file) in
    for s = 0 to sessions - 1 do
      let own = List.filter (String.starts_with ~prefix:(Printf.sprintf "s%d\n" s)) got in
      if own <> List.init entries (fun i -> Printf.sprintf "s%d\n%d" s (i + 1)) then begin
        Printf.printf "FAIL: %d of session %d's %d entries are there\n" (List.length own) s entries;
        exit 1
      end
    done;
    if List.length got > History.limit then (print_endline "FAIL: the history is not cut"; exit 1);
    if Sys.readdir dir <> [| "h" |] then (print_endline "FAIL: a file is left beside the history"; exit 1);
    Sys.remove file;
    Unix.rmdir dir;
    print_endline "history: ok"
  end
