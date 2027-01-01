(* SPDX-License-Identifier: MIT *)
(* The image of the standard modules that a program gives those that it loads while it runs, beside the ones that it imports itself
   (Semantic.Given_std; docs/design/loading.md, 3): made by this compiler, once for each version of it and of stdlib/, and
   kept in the user's cache. SNAKEHEAD_STANDARD_IMAGE names one that is there already, and a release brings its own (tools/dist.py). *)

module Unix = Host_unix

(* The name by which `snakehead build --lib --vm` knows it *)
let name = "<standard>"

(* (an int of a fixed size: int in [build]) *)
let size () = if !Syntax.Int_mode.bigint then "" else "-int" ^ string_of_int !Syntax.Int_mode.bits

let key () =
  let dir = Option.value (Lazy.force Semantic.Stdmods.dir) ~default:"" in
  let rec files d =
    List.concat_map (fun f ->
        let p = Filename.concat d f in
        if Sys.is_directory p then (if f = "__pycache__" then [] else files p) else if Filename.check_suffix f ".py" then [ p ] else [])
      (List.sort compare (Array.to_list (Sys.readdir d))) in
  (* (the same wherever stdlib/ lies) *)
  let named f = String.sub f (String.length dir) (String.length f - String.length dir) in
  let source = String.concat "\n" (List.map (fun f -> named f ^ " " ^ Digest.to_hex (Digest.file f)) (if dir = "" then [] else files dir)) in
  String.sub (Digest.to_hex (Digest.string (Lazy.force Cache.compiler ^ "\n" ^ source))) 0 24 ^ size ()

(* What an unpacked release has beside the compiler: its file or directory [name] *)
let in_release name =
  Option.bind (Option.map Filename.dirname (Lazy.force Semantic.Stdmods.dir)) (fun root ->
      let file = Filename.concat root name in
      if Semantic.Place_of_compiler.released root && Sys.file_exists file then Some file else None)

(* The image's file *)
let path = lazy (
  let there = match Sys.getenv_opt "SNAKEHEAD_STANDARD_IMAGE" with Some p when p <> "" -> Some p | _ -> in_release "lib/standard.shbc" in
  match there with
  | Some p when !Syntax.Int_mode.bigint -> p
  | _ ->
    let root = match Cache.root () with Some d -> d | None -> Filename.get_temp_dir_name () in
    let dir = Filename.concat (Filename.concat root "standard") (key ()) in
    Toolchain.mkdir_p dir;
    let file = Filename.concat dir "standard.shbc" in
    Toolchain.with_lock dir (fun () ->
        if not (Sys.file_exists file) then begin
          Syntax.Diag.notice "note: compiling the standard library for the modules that programs load, once";
          let made = file ^ ".new" in
          let argv = [| Sys.executable_name; "build"; "--lib"; "--vm"; name; "-o"; made; "--config"; "build.int=" ^ (if !Syntax.Int_mode.bigint then "\"big\"" else string_of_int !Syntax.Int_mode.bits) |] in
          let pid = Unix.create_process Sys.executable_name argv Unix.stdin Unix.stderr Unix.stderr in
          match Unix.waitpid [] pid with
          | _, Unix.WEXITED 0 -> Sys.rename made file
          | _ -> failwith "compiling the standard library for the modules that programs load failed"
        end);
    Cache.mark_used dir;
    file)

let image () = In_channel.with_open_bin (Lazy.force path) In_channel.input_all
