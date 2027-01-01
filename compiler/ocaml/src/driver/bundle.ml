(* SPDX-License-Identifier: MIT *)
(* snakehead build --vm --standalone (docs/design/build-kinds.md, section 4): a program's image appended to a
   copy of shvm, and shvm's slot (runtime/vm/attached.hpp), found by its mark, filled in with where
   the image is. It works on the file's bytes, whatever system the shvm is for. *)

let mark = "SHVM-SLOT-\x91\xc3\x5e\xa8\x17\xf2"
let slot_size = 128

let u16 s at = String.get_uint16_le s at
let u32 s at = Int32.to_int (String.get_int32_le s at) land 0xffffffff
let u64 s at = Int64.to_int (String.get_int64_le s at)

(* FNV-1a, 64 bits: a changed or a missing byte shows; it is no protection from a person *)
let digest s =
  let h = ref 0xcbf29ce484222325L in
  String.iter (fun c -> h := Int64.mul (Int64.logxor !h (Int64.of_int (Char.code c))) 0x100000001b3L) s;
  !h

(* What an executable is for, by its header: the system and the processor *)
type system = { os : string; cpu : string }

let system_of ~name s =
  let n = String.length s in
  let cpu known code = match List.assoc_opt code known with Some c -> c | None -> Printf.sprintf "cpu%d" code in
  if n >= 64 && String.starts_with ~prefix:"\x7fELF\x02\x01" s then
    { os = "linux"; cpu = cpu [ (62, "x86_64"); (183, "aarch64"); (243, "riscv64") ] (u16 s 18) }
  else if n >= 64 && String.starts_with ~prefix:"MZ" s && u32 s 60 + 6 <= n && String.sub s (u32 s 60) 4 = "PE\000\000" then
    { os = "windows"; cpu = cpu [ (0x8664, "x86_64"); (0xaa64, "aarch64") ] (u16 s (u32 s 60 + 4)) }
  else if n >= 32 && u32 s 0 = 0xfeedfacf then
    { os = "macos"; cpu = cpu [ (0x01000007, "x86_64"); (0x0100000c, "aarch64") ] (u32 s 4) }
  else failwith (name ^ ": not an executable of Linux, Windows or macOS for 64 bits (one processor's)")

let align n a = (n + a - 1) / a * a

(* The offsets at which [sub] is in [s] *)
let find_all sub s =
  let k = String.length sub in
  let rec go at acc =
    match String.index_from_opt s at sub.[0] with
    | Some i when i + k <= String.length s -> go (i + 1) (if String.sub s i k = sub then i :: acc else acc)
    | _ -> List.rev acc in
  if s = "" then [] else go 0 []

(* A Mach-O executable made ready for bytes after its end: codesign refuses those that no segment
   holds, so the signature it has (the linker's own) is taken off, and [finish], given the file's
   new length, makes the string table, the last part of __LINKEDIT, reach there. *)
let macho_open ~name s =
  let b = Bytes.of_string s in
  let set32 at v = Bytes.set_int32_le b at (Int32.of_int v) and set64 at v = Bytes.set_int64_le b at (Int64.of_int v) in
  let count = u32 s 16 in
  let commands =
    let rec go i at = if i = count then [] else (u32 s at, at, u32 s (at + 4)) :: go (i + 1) (at + u32 s (at + 4)) in
    go 0 32 in
  let command what pick = match List.find_opt pick commands with
    | Some c -> c
    | None -> failwith (Printf.sprintf "%s: no %s in this Mach-O file" name what) in
  let _, symtab, _ = command "symbol table" (fun (c, _, _) -> c = 0x2) in
  let _, linkedit, _ = command "__LINKEDIT" (fun (c, at, _) -> c = 0x19 && String.sub s (at + 8) 10 = "__LINKEDIT") in
  let last = List.fold_left (fun _ (_, at, size) -> at + size) 32 commands in
  let length = match List.find_opt (fun (c, _, _) -> c = 0x1d) commands with
    | None -> String.length s
    | Some (_, at, size) ->
      (* (the commands after it moved up, and the count and their size less by it) *)
      if at + size <> last then failwith (name ^ ": its signature is not the last load command");
      Bytes.fill b at size '\000';
      set32 16 (count - 1);
      set32 20 (u32 s 20 - size);
      u32 s (at + 8) in
  let strings = u32 s (symtab + 16) in
  if strings + u32 s (symtab + 20) > length || u64 s (linkedit + 40) > strings then
    failwith (name ^ ": its string table is not the end of __LINKEDIT");
  let finish total =
    let size = total - u64 s (linkedit + 40) in
    set32 (symtab + 20) (total - strings);
    set64 (linkedit + 48) size;
    set64 (linkedit + 32) (align size 0x4000) in
  (b, length, finish)

(* [image] attached to the shvm file [shvm]: the program's file, and the system it is for *)
(* The C libraries a shvm is built with (runtime/vm/build.py --native), from its slot *)
let libraries_at s slot =
  let names = String.sub s (slot + 48) 80 in
  List.filter (fun n -> n <> "") (String.split_on_char ' ' (List.hd (String.split_on_char '\000' names)))

(* The same of the file [shvm]: none where it is not one *)
let libraries shvm =
  let s = try In_channel.with_open_bin shvm In_channel.input_all with Sys_error _ -> "" in
  match find_all mark s with
  | [ at ] when at + slot_size <= String.length s -> libraries_at s at
  | _ -> []

(* [needs]: the C libraries of the image's standard modules *)
let attach ~shvm ~needs image =
  let s = try In_channel.with_open_bin shvm In_channel.input_all with Sys_error e -> failwith e in
  let sys = system_of ~name:shvm s in
  let slot = match find_all mark s with
    | [ at ] when at + slot_size <= String.length s && u32 s (at + 16) = 1 -> at
    | _ -> failwith (shvm ^ ": not a shvm that a program can be attached to (runtime/vm/build.py --ship makes one)") in
  if u64 s (slot + 24) <> 0 then failwith (shvm ^ ": a program is attached to it already: a bundle is made from shvm itself");
  let runs = u32 s (slot + 20) and is = u16 image 4 in
  if runs <> is then
    failwith (Printf.sprintf "%s: it runs images of version %d, and this Snakehead makes version %d" shvm runs is);
  let libraries = libraries_at s slot in
  (match List.filter (fun n -> not (List.mem n libraries)) needs with
   | [] -> ()
   | missing ->
     let names = String.concat ", " missing in
     failwith (Printf.sprintf "%s: it is built without the C libraries of the program's standard modules (%s): \
                               runtime/vm/build.py --ship%s makes one with them" shvm names
                 (String.concat "" (List.map (fun n -> " --native " ^ n) needs))));
  let head, length, finish =
    if sys.os = "macos" then macho_open ~name:shvm s else (Bytes.of_string s, String.length s, ignore) in
  let offset = align length 16 in
  let total = offset + String.length image in
  finish total;
  Bytes.set_int64_le head (slot + 24) (Int64.of_int offset);
  Bytes.set_int64_le head (slot + 32) (Int64.of_int (String.length image));
  Bytes.set_int64_le head (slot + 40) (digest image);
  let out = Bytes.make total '\000' in
  Bytes.blit head 0 out 0 length;
  Bytes.blit_string image 0 out offset (String.length image);
  (Bytes.unsafe_to_string out, sys, libraries)

(* DIR/bundle-OS-CPU/PROGRAM (.exe on Windows), written beside and renamed into place; and the C
   libraries its shvm has *)
let write ~shvm ~needs ~build_dir ~program image =
  let data, sys, libraries = attach ~shvm ~needs image in
  let dir = Filename.concat build_dir (Printf.sprintf "bundle-%s-%s" sys.os sys.cpu) in
  Toolchain.mkdir_p dir;
  let out = Filename.concat dir (program ^ if sys.os = "windows" then ".exe" else "") in
  let part = out ^ ".part" in
  (try Sys.remove part with Sys_error _ -> ());
  Out_channel.with_open_gen [ Open_wronly; Open_creat; Open_trunc; Open_binary ] 0o755 part (fun oc -> output_string oc data);
  if sys.os = "macos" then begin
    (* an arm64 Mac starts nothing unsigned *)
    let signed = Sys.file_exists "/usr/bin/codesign" && Toolchain.run ~quiet:true "/usr/bin/codesign" [ "--force"; "--sign"; "-"; part ] = 0 in
    if not signed then Syntax.Diag.notice (Printf.sprintf "note: %s is not signed, and a Mac may refuse to start it: on a Mac, codesign --force --sign - %s" out out)
  end;
  Sys.rename part out;
  (out, dir, libraries)
