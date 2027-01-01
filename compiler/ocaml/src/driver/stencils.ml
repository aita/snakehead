(* SPDX-License-Identifier: MIT *)
(* The stencils of the register VM's baseline JIT (runtime/vm/jit/stencils.cpp) as a C++ header of bytes and holes, for a program
   compiled to C++ that loads modules (docs/design/jit.md). What runtime/vm/jit/build_stencils.py makes for shvm, in the compiler,
   so that such a program is built without Python: that file explains each step, and the two make the same header
   (tests/loading_test.py compares them). *)

module Unix = Host_unix

let failf fmt = Printf.ksprintf failwith fmt

let next = "J_CONT"

(* An instruction as its name and its operands *)
let instruction l = match String.index_opt l ' ' with
  | Some i -> (String.sub l 0 i, String.sub l (i + 1) (String.length l - i - 1))
  | None -> (l, "")

(* What the parting of the assembly and the holes ask of a processor (build_stencils.py, Target) *)
type target = {
  triple : string;
  own_flags : string list;
  comment : string;
  go : string -> string option;   (* a jump: where to *)
  cond : string -> (string * string) option;   (* a jump on a condition: all before where to, and where to *)
  stops : string -> bool;   (* control does not go on after it *)
  inverse : string -> string option;   (* a condition's jump turned round *)
  far : string -> string list;   (* a jump on a condition that leaves its section, as it reaches any place of a function's code *)
  kinds : (int * string) list;   (* the relocations' names as holes *)
  names : string list }

let both pairs = List.concat_map (fun (a, b) -> [ (a, b); (b, a) ]) pairs
let after ~prefix s = let n = String.length prefix in if String.starts_with ~prefix s then Some (String.sub s n (String.length s - n)) else None

let x86_64 =
  let turned = both [ ("e", "ne"); ("l", "ge"); ("le", "g"); ("b", "ae"); ("be", "a"); ("s", "ns"); ("o", "no"); ("p", "np") ] in
  { triple = "x86_64-unknown-linux-gnu"; own_flags = [ "-fcf-protection=none" ]; comment = "#";
    go = (fun l -> match instruction l with ("jmp" | "jmpq"), x -> Some x | _ -> None);
    cond = (fun l -> let op, x = instruction l in if op.[0] = 'j' && not (String.starts_with ~prefix:"jmp" op) then Some (op, x) else None);
    stops = (fun l -> List.mem (fst (instruction l)) [ "jmp"; "jmpq"; "ret"; "retq"; "ud2" ]);
    inverse = (fun head -> Option.map (( ^ ) "j") (List.assoc_opt (String.sub head 1 (String.length head - 1)) turned));
    far = (fun l -> [ l ]);
    kinds = [ (1, "ABS64"); (2, "PC32"); (4, "PC32"); (10, "ABS32U"); (11, "ABS32S") ]; names = [ "ABS64"; "PC32"; "ABS32U"; "ABS32S" ] }

let aarch64 =
  let turned = both [ ("eq", "ne"); ("hs", "lo"); ("mi", "pl"); ("vs", "vc"); ("hi", "ls"); ("ge", "lt"); ("gt", "le") ] in
  let tests = both [ ("cbz", "cbnz"); ("tbz", "tbnz") ] in
  let kinds = [ (263, "G0"); (264, "G0_NC"); (265, "G1"); (266, "G1_NC"); (267, "G2"); (268, "G2_NC"); (269, "G3"); (275, "PAGE"); (277, "LOW"); (278, "LOW_1");
                (284, "LOW_2"); (285, "LOW_4"); (286, "LOW_8"); (299, "LOW_16"); (280, "BRANCH19"); (282, "BRANCH26"); (283, "CALL26") ] in
  { triple = "aarch64-unknown-linux-gnu"; own_flags = [ "-mbranch-protection=none"; "-ffixed-x15"; "-ffixed-x18"; "-fdeclspec" ]; comment = "//";
    go = (fun l -> match instruction l with "b", x -> Some x | _ -> None);
    cond = (fun l ->
        let op, _ = instruction l in
        if String.starts_with ~prefix:"b." op || List.mem_assoc op tests then
          let i = String.rindex l ' ' in Some (String.sub l 0 i, String.sub l (i + 1) (String.length l - i - 1))
        else None);
    stops = (fun l -> List.mem (fst (instruction l)) [ "b"; "br"; "ret"; "brk" ]);
    inverse = (fun head -> match after ~prefix:"b." head with
        | Some c -> Option.map (( ^ ) "b.") (List.assoc_opt c turned)
        | None -> let op, x = instruction head in Some (List.assoc op tests ^ " " ^ x));
    far = (fun l -> match String.split_on_char ' ' l with
        | [ ("tbz" | "tbnz") as op; reg; bit; x ] ->
          let reg = String.sub reg 0 (String.length reg - 1) and size = String.make 1 reg.[0] in
          let bit = int_of_string (String.sub bit 1 (String.length bit - 2)) in
          [ Printf.sprintf "and %s15, %s, #0x%Lx" size reg (Int64.shift_left 1L bit); Printf.sprintf "cb%s %s15, %s" (if op = "tbz" then "z" else "nz") size x ]
        | _ -> [ l ]);
    kinds; names = List.map snd kinds }

let flags t = [ "--target=" ^ t.triple; "-std=c++20"; "-O2"; "-fno-pic"; "-mcmodel=small"; "-fno-exceptions"; "-fno-rtti"; "-fno-asynchronous-unwind-tables";
                "-fomit-frame-pointer"; "-fno-stack-protector"; "-fno-jump-tables"; "-ffp-contract=off"; "-ffreestanding"; "-fno-builtin"; "-Wall" ] @ t.own_flags

type block = { mutable labels : string list; mutable lines : string list }   (* (both in order) *)

let last b = List.nth b.lines (List.length b.lines - 1)
(* whether control never falls out of it into the next block *)
let ends t b = b.lines <> [] && t.stops (last b)

let one_space l = String.concat " " (List.filter (( <> ) "") (String.split_on_char ' ' (String.map (fun c -> if c = '\t' then ' ' else c) l)))

(* where a comment begins, the line ends *)
let without comment l =
  let n = String.length comment in
  let rec at i = if i + n > String.length l then l else if String.sub l i n = comment then String.sub l 0 i else at (i + 1) in
  at 0

let blocks_of t lines =
  let out = ref [ { labels = []; lines = [] } ] in   (* (the last first) *)
  List.iter (fun raw ->
      let l = String.trim (without t.comment raw) in
      if l = "" || String.starts_with ~prefix:".p2align" l then ()
      else
        let b = List.hd !out in
        if String.starts_with ~prefix:".L" l && String.ends_with ~suffix:":" l then begin
          let label = String.sub l 0 (String.length l - 1) in
          if b.lines <> [] then out := { labels = [ label ]; lines = [] } :: !out else b.labels <- b.labels @ [ label ]
        end
        else if l.[0] = '.' then failf "the JIT's stencils: a directive inside a stencil: %s" l
        else begin
          let b = if ends t b then (let b = { labels = []; lines = [] } in out := b :: !out; b) else b in
          b.lines <- b.lines @ [ one_space l ]
        end) lines;
  List.filter (fun b -> b.lines <> []) (List.rev !out)

(* a jump to a block that only jumps out goes there itself; such a block that nothing reaches is dropped *)
let thread t blocks =
  let to_ = List.concat_map (fun b -> match b.lines with
      | [ l ] -> (match t.go l with Some x when String.starts_with ~prefix:"J_" x -> List.map (fun lb -> (lb, x)) b.labels | _ -> [])
      | _ -> []) blocks in
  List.iter (fun b -> b.lines <- List.map (fun l ->
      let x = match t.go l with Some x -> Some x | None -> Option.map snd (t.cond l) in
      match Option.bind x (fun x -> Option.map (fun y -> (x, y)) (List.assoc_opt x to_)) with
      | Some (x, y) -> String.sub l 0 (String.length l - String.length x) ^ y
      | None -> l) b.lines) blocks;
  let rec keep before = function
    | [] -> []
    | b :: rest ->
      let gone = match before with Some p -> b.labels <> [] && List.for_all (fun lb -> List.mem_assoc lb to_) b.labels && ends t p | None -> false in
      if gone then keep (Some b) rest else b :: keep (Some b) rest in
  keep None blocks

(* `jcc J_CONT; jmp X`: the condition turned round, the fall through the next instruction's *)
let tidy t blocks =
  List.iter (fun b -> match List.rev b.lines with
      | go :: test :: before ->
        (match t.go go, t.cond test with
         | Some x, Some (head, y) when x <> next && not (String.starts_with ~prefix:"*" x) && y = next ->
           (match t.inverse head with
            (* (an unordered comparison's pair, jne and jp, stays as it is: two conditions) *)
            | Some turned when not (match before with l :: _ -> t.cond l <> None | [] -> false) ->
              b.lines <- List.rev before @ [ turned ^ " " ^ x; String.sub go 0 (String.length go - String.length x) ^ next ]
            | _ -> ())
         | _ -> ())
      | _ -> ()) blocks

(* hot: up to the first block that goes on to the next instruction (else the first that ends) *)
let goes_on t b = t.go (last b) = Some next
let part t blocks =
  let first p = List.find_index p blocks in
  let k = match first (goes_on t) with Some i -> i | None -> (match first (ends t) with Some i -> i | None -> List.length blocks - 1) in
  (List.filteri (fun i _ -> i <= k) blocks, List.filteri (fun i _ -> i > k) blocks)

(* The assembly parted into a hot and a cold section for each stencil, and the stencils' names *)
let split_assembly t text =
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
        let blocks = thread t (blocks_of t lines) in
        tidy t blocks;
        let hot, cold = part t blocks in
        let final = List.nth hot (List.length hot - 1) in
        if goes_on t final then final.lines <- List.filteri (fun i _ -> i < List.length final.lines - 1) final.lines;
        names := name :: !names;
        List.iter (fun (sect, bs) ->
            put (Printf.sprintf ".section .%s.%s,\"ax\",@progbits" sect name);
            let here = List.concat_map (fun b -> b.labels) bs in
            let reaching l = match t.cond l with Some (_, x) when not (List.mem x here) -> t.far l | _ -> [ l ] in
            List.iter (fun b -> List.iter (fun lb -> put (lb ^ ":")) b.labels; List.iter (fun l -> put ("\t" ^ l)) (List.concat_map reaching b.lines)) bs) [ ("hot", hot); ("cold", cold) ];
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

(* The header's text *)
let header t names (sections, relocs) =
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
              let k = match List.assoc_opt kind t.kinds with Some k -> k | None -> failf "the JIT's stencils: %s: relocation type %d against %s" n kind sym in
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
    "enum HoleKind : unsigned char { " ^ String.concat ", " t.names ^ " };"; "enum HoleSym : unsigned char {"; rows (List.map (( ^ ) "H_") !symbols) 8; "    hole_syms"; "};";
    "struct Hole { unsigned short at; unsigned char kind, sym; int add; };"; "struct Stencil { unsigned at; unsigned short hot, cold; unsigned hole; unsigned short holes; };";
    "enum StencilId : unsigned short {"; rows (List.map (fun (n, _) -> "ST_" ^ n) table) 8; "    stencil_count"; "};";
    "inline constexpr const char* stencil_names[] = {"; rows (List.map (fun (n, _) -> "\"" ^ n ^ "\"") table) 8; "};";
    "inline constexpr Stencil stencils[] = {"; rows (List.map snd table) 6; "};"; "inline constexpr Hole holes[] = {"; rows (List.rev !holes) 6; "};";
    "inline constexpr unsigned char stencil_code[] = {"; bytes (Buffer.contents code); "};";
    "alignas(16) inline constexpr unsigned char stencil_rodata[] = {"; bytes ro; "};"; "}  // namespace snakehead::vm::jit"; "" ]

(* The header's text for the VM in a program and the processor [t], by the compiler [clang] and the files of [jit] (runtime/vm/jit), through files in [dir] *)
let make t ~clang ~jit ~dir =
  let file n = Filename.concat dir (Printf.sprintf "%s.%d" n (Unix.getpid ())) in
  let compiled = file "stencils" ^ ".s" and parted = file "parted" ^ ".s" and obj = file "parted" ^ ".o" in
  Fun.protect ~finally:(fun () -> List.iter (fun f -> if Sys.file_exists f then Sys.remove f) [ compiled; parted; obj ]) @@ fun () ->
  let run args = ignore (Toolchain.capture clang args) in
  run (flags t @ [ "-DSNAKEHEAD_VM_GC_INCREMENTAL=1"; "-DSNAKEHEAD_VM_BORDER=1"; "-S"; Filename.concat jit "stencils.cpp"; "-o"; compiled ]);
  let text, names = split_assembly t (Syntax.Parse.read_file compiled) in
  Out_channel.with_open_bin parted (fun oc -> output_string oc text);
  run [ "--target=" ^ t.triple; "-c"; parted; "-o"; obj ];
  header t names (read_object (In_channel.with_open_bin obj In_channel.input_all))
