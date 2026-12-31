(* SPDX-License-Identifier: MIT *)
(* The stencils of the register VM's baseline JIT (runtime/vm/jit/stencils.cpp) as a C++ header of bytes and holes, for a program
   compiled to C++ that loads modules (docs/design/jit.md). What runtime/vm/jit/build_stencils.py makes for shvm, in the compiler,
   so that such a program is built without Python: that file explains each step, and the two make the same header
   (tests/loading_test.py compares them). *)

module Unix = Host_unix

let failf fmt = Printf.ksprintf failwith fmt

let flags = [ "--target=x86_64-unknown-linux-gnu"; "-std=c++20"; "-O2"; "-fno-pic"; "-mcmodel=small"; "-fno-exceptions"; "-fno-rtti"; "-fno-asynchronous-unwind-tables";
              "-fomit-frame-pointer"; "-fno-stack-protector"; "-fno-jump-tables"; "-ffp-contract=off"; "-fcf-protection=none"; "-ffreestanding"; "-fno-builtin"; "-Wall" ]

let next = "J_CONT"
let inverse = [ ("e", "ne"); ("ne", "e"); ("l", "ge"); ("ge", "l"); ("le", "g"); ("g", "le"); ("b", "ae"); ("ae", "b"); ("be", "a"); ("a", "be"); ("s", "ns"); ("ns", "s");
                ("o", "no"); ("no", "o"); ("p", "np"); ("np", "p") ]

type block = { mutable labels : string list; mutable lines : string list }   (* (both in order) *)

(* An instruction as its name and its operands *)
let instruction l = match String.index_opt l ' ' with
  | Some i -> (String.sub l 0 i, String.sub l (i + 1) (String.length l - i - 1))
  | None -> (l, "")
let is_jump op = op = "jmp" || op = "jmpq"
let last b = List.nth b.lines (List.length b.lines - 1)
(* whether control never falls out of it into the next block *)
let ends b = b.lines <> [] && (let op, _ = instruction (last b) in is_jump op || List.mem op [ "ret"; "retq"; "ud2" ])

let one_space l = String.concat " " (List.filter (( <> ) "") (String.split_on_char ' ' (String.map (fun c -> if c = '\t' then ' ' else c) l)))

let blocks_of lines =
  let out = ref [ { labels = []; lines = [] } ] in   (* (the last first) *)
  List.iter (fun raw ->
      let l = String.trim (List.hd (String.split_on_char '#' raw)) in
      if l = "" || String.starts_with ~prefix:".p2align" l then ()
      else
        let b = List.hd !out in
        if String.starts_with ~prefix:".L" l && String.ends_with ~suffix:":" l then begin
          let label = String.sub l 0 (String.length l - 1) in
          if b.lines <> [] then out := { labels = [ label ]; lines = [] } :: !out else b.labels <- b.labels @ [ label ]
        end
        else if l.[0] = '.' then failf "the JIT's stencils: a directive inside a stencil: %s" l
        else begin
          let b = if ends b then (let b = { labels = []; lines = [] } in out := b :: !out; b) else b in
          b.lines <- b.lines @ [ one_space l ]
        end) lines;
  List.filter (fun b -> b.lines <> []) (List.rev !out)

(* a jump to a block that only jumps out goes there itself; such a block that nothing reaches is dropped *)
let thread blocks =
  let to_ = List.concat_map (fun b -> match b.lines with
      | [ l ] when (let op, x = instruction l in is_jump op && String.starts_with ~prefix:"J_" x) -> List.map (fun lb -> (lb, snd (instruction l))) b.labels
      | _ -> []) blocks in
  List.iter (fun b -> b.lines <- List.map (fun l ->
      let op, x = instruction l in
      match if op.[0] = 'j' then List.assoc_opt x to_ else None with Some y -> op ^ " " ^ y | None -> l) b.lines) blocks;
  let rec keep before = function
    | [] -> []
    | b :: rest ->
      let gone = match before with Some p -> b.labels <> [] && List.for_all (fun lb -> List.mem_assoc lb to_) b.labels && ends p | None -> false in
      if gone then keep (Some b) rest else b :: keep (Some b) rest in
  keep None blocks

(* `jcc J_CONT; jmp X`: the condition turned round, the fall through the next instruction's *)
let tidy blocks =
  List.iter (fun b -> match List.rev b.lines with
      | go :: test :: before ->
        let op, x = instruction go and cond, y = instruction test in
        if is_jump op && x <> next && not (String.starts_with ~prefix:"*" x) && y = next && cond.[0] = 'j' then
          (match List.assoc_opt (String.sub cond 1 (String.length cond - 1)) inverse with
           (* (an unordered comparison's pair, jne and jp, stays as it is: two conditions) *)
           | Some turned when not (match before with l :: _ -> l.[0] = 'j' && not (String.starts_with ~prefix:"jmp" l) | [] -> false) ->
             b.lines <- List.rev before @ [ "j" ^ turned ^ " " ^ x; "jmp " ^ next ]
           | _ -> ())
      | _ -> ()) blocks

(* hot: up to the first block that goes on to the next instruction (else the first that ends) *)
let part blocks =
  let first p = List.find_index p blocks in
  let goes_on b = let op, x = instruction (last b) in is_jump op && x = next in
  let k = match first goes_on with Some i -> i | None -> (match first ends with Some i -> i | None -> List.length blocks - 1) in
  (List.filteri (fun i _ -> i <= k) blocks, List.filteri (fun i _ -> i > k) blocks)

(* The assembly parted into a hot and a cold section for each stencil, and the stencils' names *)
let split_assembly text =
  let word c = match c with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false in
  let stencil l =
    match String.index_opt l ':' with
    | Some i when i > 0 && l.[0] >= 'A' && l.[0] <= 'Z' && String.for_all word (String.sub l 0 i) -> Some (String.sub l 0 i)
    | _ -> None in
  let names = ref [] and out = ref [] and rest = ref [] in
  let put l = out := l :: !out in
  let rec body acc = function
    | l :: more when String.starts_with ~prefix:".Lfunc_end" l -> (List.rev acc, more)
    | l :: more -> body (l :: acc) more
    | [] -> failf "the JIT's stencils: a function without an end" in
  let rec go = function
    | [] -> ()
    | l :: more -> (
      match stencil l with
      | None -> rest := l :: !rest; go more
      | Some name ->
        let lines, more = body [] more in
        let blocks = thread (blocks_of lines) in
        tidy blocks;
        let hot, cold = part blocks in
        let final = List.nth hot (List.length hot - 1) in
        if List.mem (last final) [ "jmp " ^ next; "jmpq " ^ next ] then final.lines <- List.filteri (fun i _ -> i < List.length final.lines - 1) final.lines;
        names := name :: !names;
        List.iter (fun (sect, bs) ->
            put (Printf.sprintf ".section .%s.%s,\"ax\",@progbits" sect name);
            List.iter (fun b -> List.iter (fun lb -> put (lb ^ ":")) b.labels; List.iter (fun l -> put ("\t" ^ l)) b.lines) bs) [ ("hot", hot); ("cold", cold) ];
        go more) in
  go (String.split_on_char '\n' text);
  (* the constants LLVM put in memory (.LCPI...), their sections as they were *)
  let keep = ref false in
  let consts = List.filter (fun l ->
      let s = String.trim l in
      let starts p = String.starts_with ~prefix:p s in
      if starts ".section" then keep := List.exists (fun i -> i + 7 <= String.length s && String.sub s i 7 = ".rodata") (List.init (String.length s) Fun.id)
      else if starts ".text" then keep := false;
      !keep && not (starts ".globl" || starts ".type" || starts ".size")) (List.rev !rest) in
  (String.concat "\n" (consts @ List.rev !out) ^ "\n", List.rev !names)

(* An object's sections, their bytes, and their relocations: (offset, type, symbol or section, addend) *)
let read_object data =
  let u16 = String.get_uint16_le data and u32 at = Int32.to_int (String.get_int32_le data at) land 0xffffffff and i64 at = Int64.to_int (String.get_int64_le data at) in
  let shoff = i64 0x28 and size = u16 0x3a and count = u16 0x3c and names_at = u16 0x3e in
  (* (name, type, offset, size, link, info) *)
  let heads = Array.init count (fun k -> let at = shoff + k * size in (u32 at, u32 (at + 4), i64 (at + 24), i64 (at + 32), u32 (at + 40), u32 (at + 44))) in
  let offset (_, _, o, _, _, _) = o and kind (_, t, _, _, _, _) = t and length (_, _, _, n, _, _) = n and link (_, _, _, _, l, _) = l and info (_, _, _, _, _, i) = i in
  let cstr at = String.sub data at (String.index_from data at '\000' - at) in
  let names = Array.map (fun ((n, _, _, _, _, _) as _h) -> cstr (offset heads.(names_at) + n)) heads in
  let symtab = match List.find_opt (fun h -> kind h = 2) (Array.to_list heads) with Some h -> h | None -> failf "the JIT's stencils: an object without symbols" in
  let strings = offset heads.(link symtab) in
  let syms = Array.init (length symtab / 24) (fun k ->
      let at = offset symtab + k * 24 in
      let shndx = u16 (at + 6) in
      if shndx <> 0 && shndx < count then (names.(shndx), i64 (at + 8)) else (cstr (strings + u32 at), 0)) in   (* a section's or a local label's *)
  let sections = List.filteri (fun k _ -> kind heads.(k) = 1) (Array.to_list (Array.mapi (fun k h -> (names.(k), if kind h = 1 then String.sub data (offset h) (length h) else "")) heads)) in
  let relocs = List.concat_map (fun h ->
      if kind h <> 4 then [] else
        [ (names.(info h), List.init (length h / 24) (fun k ->
              let at = offset h + k * 24 in
              let sym, base = syms.(u32 (at + 12)) in
              (i64 at, u32 (at + 8), sym, i64 (at + 16) + base))) ]) (Array.to_list heads) in
  (sections, relocs)

let kinds = [ (1, "ABS64"); (2, "PC32"); (4, "PC32"); (10, "ABS32U"); (11, "ABS32S") ]

(* The header's text *)
let header names (sections, relocs) =
  let rodata = Buffer.create 256 and ro_at = Hashtbl.create 8 in
  List.iter (fun (n, s) ->
      if String.starts_with ~prefix:".rodata" n && s <> "" then begin
        while Buffer.length rodata mod 16 <> 0 do Buffer.add_char rodata '\000' done;
        Hashtbl.replace ro_at n (Buffer.length rodata);
        Buffer.add_string rodata s
      end) sections;
  let code = Buffer.create 65536 and holes = ref [] and nholes = ref 0 and symbols = ref [] in
  let symbol n = match List.find_index (( = ) n) !symbols with
    | Some i -> i
    | None -> symbols := !symbols @ [ n ]; List.length !symbols - 1 in
  List.iter (fun n -> ignore (symbol n)) [ "CONT"; "TARGET"; "HOT"; "COLD"; "RODATA" ];
  let section n = Option.value (List.assoc_opt n sections) ~default:"" in
  let table = List.map (fun n ->
      let hot = section (".hot." ^ n) and cold = section (".cold." ^ n) in
      let at = Buffer.length code and first = !nholes in
      List.iter (fun (sect, base) ->
          List.iter (fun (off, kind, sym, add) ->
              let k = match List.assoc_opt kind kinds with Some k -> k | None -> failf "the JIT's stencils: %s: relocation type %d against %s" n kind sym in
              let sym, add =
                if sym = ".hot." ^ n then ("HOT", add) else if sym = ".cold." ^ n then ("COLD", add)
                else match Hashtbl.find_opt ro_at sym with
                  | Some at -> ("RODATA", add + at)
                  | None when String.starts_with ~prefix:"J_" sym -> (String.sub sym 2 (String.length sym - 2), add)
                  | None -> failf "the JIT's stencils: %s: refers to %s, which is no hole" n sym in
              incr nholes;
              holes := Printf.sprintf "{%d, %s, %d, %d}" (off + base) k (symbol sym) add :: !holes)
            (Option.value (List.assoc_opt sect relocs) ~default:[])) [ (".hot." ^ n, 0); (".cold." ^ n, String.length hot) ];
      Buffer.add_string code hot;
      Buffer.add_string code cold;
      (n, Printf.sprintf "{%d, %d, %d, %d, %d}" at (String.length hot) (String.length cold) first (!nholes - first))) names in
  let rows items per =
    let b = Buffer.create 65536 in
    List.iteri (fun i x ->
        Buffer.add_string b (if i mod per <> 0 then " " else if i = 0 then "    " else "\n    ");
        Buffer.add_string b x;
        Buffer.add_char b ',') items;
    Buffer.contents b in
  let bytes s = rows (List.map (fun c -> string_of_int (Char.code c)) (List.of_seq (String.to_seq s))) 32 in
  let ro = if Buffer.length rodata = 0 then String.make 16 '\000' else Buffer.contents rodata in
  String.concat "\n" [
    "// Made by runtime/vm/jit/build_stencils.py from stencils.cpp: do not edit."; "#pragma once"; "namespace snakehead::vm::jit {";
    "enum HoleKind : unsigned char { ABS64, PC32, ABS32U, ABS32S };"; "enum HoleSym : unsigned char {"; rows (List.map (( ^ ) "H_") !symbols) 8; "    hole_syms"; "};";
    "struct Hole { unsigned short at; unsigned char kind, sym; int add; };"; "struct Stencil { unsigned at; unsigned short hot, cold; unsigned hole; unsigned short holes; };";
    "enum StencilId : unsigned short {"; rows (List.map (fun (n, _) -> "ST_" ^ n) table) 8; "    stencil_count"; "};";
    "inline constexpr const char* stencil_names[] = {"; rows (List.map (fun (n, _) -> "\"" ^ n ^ "\"") table) 8; "};";
    "inline constexpr Stencil stencils[] = {"; rows (List.map snd table) 6; "};"; "inline constexpr Hole holes[] = {"; rows (List.rev !holes) 6; "};";
    "inline constexpr unsigned char stencil_code[] = {"; bytes (Buffer.contents code); "};";
    "alignas(16) inline constexpr unsigned char stencil_rodata[] = {"; bytes ro; "};"; "}  // namespace snakehead::vm::jit"; "" ]

(* The header's text for the VM in a program, by the compiler [clang] and the files of [jit] (runtime/vm/jit), through files in [dir] *)
let make ~clang ~jit ~dir =
  let file n = Filename.concat dir (Printf.sprintf "%s.%d" n (Unix.getpid ())) in
  let compiled = file "stencils" ^ ".s" and parted = file "parted" ^ ".s" and obj = file "parted" ^ ".o" in
  Fun.protect ~finally:(fun () -> List.iter (fun f -> if Sys.file_exists f then Sys.remove f) [ compiled; parted; obj ]) @@ fun () ->
  let run args = ignore (Toolchain.capture clang args) in
  run (flags @ [ "-DSNAKEHEAD_VM_GC_INCREMENTAL=1"; "-DSNAKEHEAD_VM_BORDER=1"; "-S"; Filename.concat jit "stencils.cpp"; "-o"; compiled ]);
  let text, names = split_assembly (Syntax.Parse.read_file compiled) in
  Out_channel.with_open_bin parted (fun oc -> output_string oc text);
  run [ "--target=x86_64-unknown-linux-gnu"; "-c"; parted; "-o"; obj ];
  header names (read_object (In_channel.with_open_bin obj In_channel.input_all))
