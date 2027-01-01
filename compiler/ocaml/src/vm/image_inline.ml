(* SPDX-License-Identifier: MIT *)
(* Small functions in the place of their calls, in the bytecode of a whole program, before its image is written
   (docs/design/bytecode-opt.md, 7). SNAKEHEAD_VM_INLINE=0 leaves them out. The port is compiler/python/vm/inline.py: a
   change here is made there too.

   A callee's registers are where its frame's would be (a CALL's window), so nothing is copied, and what lies above is
   the callee's to write as before. Only a function that calls no other of the program's or a host's, once those it called
   are in it, is taken in: so no frame that is left has one less above it, and a recursion ends at the depth it did (SPEC.md 4.3). Each instruction taken in keeps its line and names the function it is of: the
   VM makes the traceback's entries of the frames that are gone from these (entries_at, vm.cpp). *)

exception Give of string

type pos = { ln : int; site : site option }
and site = { callee : int (* a funcref *); up : pos }

(* The expression an instruction was made for, for the table of places (places.ml): its line and column, and what it is in: a function
   that was taken in ([inside]: a funcref, -1 where none was), [copy] apart for each place it was taken in at. Line 0: the
   compiler's own. No part of the image *)
type place = { line : int; col : int; inside : int; copy : int list }
let no_place = { line = 0; col = 0; inside = -1; copy = [] }

type ins = { mutable op : string; mutable a : int; mutable b : int; mutable c : int; mutable bx : int; mutable words : int list; mutable dest : ins option; mutable pos : pos;
             mutable place : place;
             mutable k : int (* its index, set by [number] *) }

type handler = { mutable hs : ins; mutable he : ins option; mutable ht : ins; hc : int; hr : int }

(* -- what an instruction reads and writes (runtime/vm/opcodes.def) -- *)

let set s = let t = Hashtbl.create 64 in List.iter (fun x -> if x <> "" then Hashtbl.replace t x ()) (String.split_on_char ' ' (String.concat " " (String.split_on_char '\n' s))); Hashtbl.mem t
let one_word = set "LGETV LSETV LAPPENDV FIX EQT ORD LFIND CMPIF CALL CALLV CALLM CALLN NOTNONE FUNC BIND BINDV RESUME NEWLIST LIN DITEMS NEWTUP TOSTR REPR TRUTH NEWEXC ISINST ECHO BOX ANYIS DYN DYN2 QDYN
DYNTO JFEQI JFNEI JFLTI JFLEI JFGTI JFGEI JFEQF JFNEF JFLTF JFLEF JFGTF JFGEF FORLT FORGT"
let short = set "JMP JT JF LOOP"
let wide = set "JFEQI JFNEI JFLTI JFLEI JFGTI JFGEI JFEQF JFNEF JFLTF JFLEF JFGTF JFGEF FORLT FORGT"
let with_bx = set "LOADK LOADI GETG SETG NEW JMP JT JF LOOP"
let calls = set "CALL CALLV CALLM CALLF"
let ends = set "RET RET0 RAISE RERAISE JMP LOOP HALT"
let reads_bc = set "ADDI SUBI MULI FDIVI MODI POWI BAND BOR BXOR SHL SHR ADDF SUBF MULF DIVF FDIVF MODF POWF DIVI EQI NEI LTI LEI GTI GEI EQF NEF LTF LEF GTF GEF
EQS NES LTS LES GTS GES CMPIF EQT IS LGET LGETI LGETF LGETB LGETR LGETV LIN DGET DIN SGET CONCAT STRMUL SIN ORD LFIND DYN2 FIX"
let reads_b = set "MOV NEGI INVI NEGF I2F NOT GETF LLEN DLEN DKEYS DVALUES DITEMS TGET STRLEN REPR FIXED TRUTH EXCSTR F2I PARSEI PARSEF ABSI ABSF ISINST BIND BINDV
BOX ANYIS UNBOX DYNTO GETFC TOSTR"
let reads_none = set "LOADK LOADI LOADNIL LOADB GETG NEW NEWDICT"
let reads_ab = set "LAPPEND LAPPENDI LAPPENDF LAPPENDB LAPPENDR LAPPENDV DDEL CHECK"
let reads_abc = set "LSET LSETI LSETF LSETB LSETR LSETV DSET"
let reads_a = set "JT JF SETG RET RAISE RERAISE NOTNONE"
let nothing = set "NOP JMP LOOP RET0 HALT"
let from_b = set "DYN NEWLIST NEWTUP JOIN FUNC"
let slices = set "SLICE LSLICE"
let fors = set "FORLT FORGT"
let sets = set "SETF SETFS"
(* (no effect but the result, and nothing raised) *)
let pure = set "MOV LOADK LOADI LOADNIL LOADB GETG NEW GETF ADDI SUBI MULI BAND BOR BXOR NEGI INVI ABSI ADDF SUBF MULF NEGF ABSF EQI NEI LTI LEI GTI GEI EQF NEF LTF LEF GTF GEF
CMPIF NOT IS TGET LLEN STRLEN NEWTUP ISINST EQS NES LTS LES GTS GES FIX"

let words_after o = if o = "UNBOX" then 2 else if one_word o then 1 else 0

let dyn_call = ref (fun _ -> false)   (* a DYN word that calls: a frame lies over its window *)

(* the registers read as one run: the first, how many *)
let window i =
  let o = i.op in
  if o = "CALL" || o = "CALLV" || o = "CALLM" || o = "CALLN" then Some (i.a, i.b)
  else if o = "CALLF" then Some (i.a, i.b + 1)
  else if o = "PRINT" then Some (i.a, i.b + if i.c land 2 <> 0 then 2 else 0)
  else if from_b o then Some (i.b, i.c)
  else if slices o then Some (i.c, 2)
  else None

let clobbers i = if calls i.op then Some i.a else if i.op = "DYN" && !dyn_call (List.hd i.words) then Some i.b else None

let uses i f =
  let o = i.op in
  if reads_bc o then (f i.b; f i.c)
  else if reads_b o then f i.b
  else if reads_none o || nothing o then ()
  else if reads_a o then f i.a
  else if fors o || reads_abc o then (f i.a; f i.b; f i.c)
  else if wide o || reads_ab o then (f i.a; f i.b)
  else if sets o then (f i.a; f i.c)
  else if o = "NEWEXC" then (if i.c <> 0 then f i.b)
  else match window i with
    | None -> raise (Give ("no rule for " ^ o))
    | Some (r, n) -> for k = r to r + n - 1 do f k done; if slices o then f i.b

let defines i =
  let o = i.op in
  if reads_bc o || reads_b o || reads_none o || calls o || fors o || from_b o || slices o || o = "CALLN" || o = "NEWEXC" then i.a else -1

(* each operand that is a register r becomes f r; the one written stays without [defs] *)
let rename ?(defs = true) i f =
  let o = i.op in
  let d = defines i >= 0 in
  if reads_bc o || fors o || reads_abc o || slices o then (i.b <- f i.b; i.c <- f i.c)
  else if reads_b o || wide o || reads_ab o || from_b o || (o = "NEWEXC" && i.c <> 0) then i.b <- f i.b
  else if sets o then i.c <- f i.c;
  if not (nothing o) && (defs || not d) then i.a <- f i.a

(* -- a function as the compiler made it, and as its image has it -- *)

type raw = {
  name : string; params : int; count : int;             (* its registers *)
  def_line : int;
  words : int array;
  lines : (int * int) list;                             (* from a pc on, its line *)
  catches : (int * int * int * int * int) list;         (* start, end, target, class, register *)
  types : (int * int) list;                             (* the typed registers, in order, and 1 + their types *)
  places : place array;                                 (* by pc; empty where no table of places is asked for *)
}

type fn = {
  raw : raw;
  mutable code : ins array; mutable nregs : int; mutable handlers : handler list;
  typed : int list;
  mutable state : int;   (* 0 as it was read, 1 under way, 2 done, 3 left as it was *)
  mutable changed : bool;
}

let signed w = if w land 0x80000000 <> 0 then w - 0x100000000 else w

let read ops (r : raw) =
  let n = Array.length r.words in
  let at = Array.make (n + 1) None in
  let code = ref [] and jumps = ref [] in
  let pc = ref 0 and rest = ref r.lines and pos = ref { ln = r.def_line; site = None } in
  let rec line () = match !rest with (p, l) :: more when p <= !pc -> pos := { ln = l; site = None }; rest := more; line () | _ -> () in
  while !pc < n do
    line ();
    let w = r.words.(!pc) in
    let op = ops.(w land 255) in
    let m = words_after op in
    let bx = with_bx op in
    let i = { op; a = (w lsr 8) land 255; b = (if bx then 0 else (w lsr 16) land 255); c = (if bx then 0 else (w lsr 24) land 255); bx = (if bx then (w lsr 16) land 0xffff else 0);
              words = List.init m (fun j -> r.words.(!pc + 1 + j)); dest = None; pos = !pos; k = 0;
              place = (if r.places = [||] then no_place else r.places.(!pc)) } in
    at.(!pc) <- Some i;
    code := i :: !code;
    pc := !pc + 1 + m;
    if short op then jumps := (i, !pc + i.bx - 32768) :: !jumps
    else if wide op then jumps := (i, !pc + signed (List.hd i.words land 0xffffffff)) :: !jumps
  done;
  let there pc = match at.(pc) with Some i -> i | None -> raise (Give "a jump into an instruction") in
  List.iter (fun (i, t) -> i.dest <- Some (there t)) !jumps;
  let handlers = List.map (fun (s, e, t, c, reg) -> { hs = there s; he = (if e >= n then None else Some (there e)); ht = there t; hc = c; hr = reg }) r.catches in
  { raw = r; code = Array.of_list (List.rev !code); nregs = r.count; handlers; typed = List.map fst r.types; state = 0; changed = false }

(* Lines: (from a pc on, its line). Of an instruction taken in, bit 31 and the place in this very table of what it is
   of: two entries at its end, (bit 31 and the function's reference, the line in it), (all bits, the call's own value: a line, or
   such a place before this one) *)
let mark = 0x80000000

let write op_of fn =
  let pc = ref 0 in
  Array.iter (fun i -> i.k <- !pc; pc := !pc + 1 + List.length i.words) fn.code;
  let n = !pc in
  let words = Array.make n 0 in
  let places = if fn.raw.places = [||] then [||] else Array.make n no_place in
  let lines = ref [] in
  Array.iter (fun i ->
      (match !lines with (_, p) :: _ when p == i.pos || p = i.pos -> () | _ -> lines := (i.k, i.pos) :: !lines);
      let after = i.k + 1 + List.length i.words in
      (match i.dest with
       | Some d when short i.op ->
         i.bx <- d.k - after + 32768;
         if i.bx < 0 || i.bx > 65535 then raise (Give "a long jump")
       | Some d -> i.words <- [ (d.k - after) land 0xffffffff ]
       | None -> ());
      if i.a > 255 || i.b > 255 || i.c > 255 then raise (Give "registers");
      words.(i.k) <- op_of i.op lor (i.a lsl 8) lor (if with_bx i.op then i.bx lsl 16 else (i.b lsl 16) lor (i.c lsl 24));
      if places <> [||] then places.(i.k) <- i.place;
      List.iteri (fun j w -> words.(i.k + 1 + j) <- w) i.words) fn.code;
  let lines = List.rev !lines in
  let nl = List.length lines in
  let sites = Hashtbl.create 16 and more = ref [] and count = ref 0 in
  let rec value p = match p.site with
    | None -> p.ln
    | Some s ->
      (match Hashtbl.find_opt sites p with
       | Some v -> v
       | None ->
         let up = value s.up in
         let v = mark lor (nl + (2 * !count)) in
         incr count;
         more := (0xffffffff, up) :: (mark lor s.callee, p.ln) :: !more;
         Hashtbl.replace sites p v; v) in
  let own = List.map (fun (pc, p) -> (pc, value p)) lines in
  { fn.raw with words; places; lines = own @ List.rev !more; count = max fn.nregs (max fn.raw.params 1);
                catches = List.map (fun h -> (h.hs.k, (match h.he with Some e -> e.k | None -> n), h.ht.k, h.hc, h.hr)) fn.handlers }

(* -- the flow of a function -- *)

let number fn = Array.iteri (fun k i -> i.k <- k) fn.code

(* instructions go; what jumped to one goes to the next that stays *)
let drop fn keep =
  number fn;
  let n = Array.length fn.code in
  let next = Array.make (n + 1) None in
  for k = n - 1 downto 0 do next.(k) <- (if keep.(k) then Some fn.code.(k) else next.(k + 1)) done;
  Array.iteri (fun k i -> if keep.(k) then match i.dest with
      | Some d -> (match next.(d.k) with Some _ as t -> i.dest <- t | None -> raise (Give "a jump past the end"))
      | None -> ()) fn.code;
  fn.handlers <- List.filter_map (fun h ->
      match next.(h.hs.k), (match h.he with Some e -> next.(e.k) | None -> None), next.(h.ht.k) with
      | Some s, e, Some t when (match e with Some e -> e != s | None -> true) -> Some { h with hs = s; he = e; ht = t }
      | _ -> None) fn.handlers;
  fn.code <- Array.of_list (List.filteri (fun k _ -> keep.(k)) (Array.to_list fn.code))

let covers h k = h.hs.k <= k && (match h.he with Some e -> k < e.k | None -> true)

let nop i = i.op <- "NOP"; i.a <- 0; i.b <- 0; i.c <- 0; i.bx <- 0; i.words <- []; i.dest <- None

(* what nothing reaches goes *)
let reach fn =
  number fn;
  let n = Array.length fn.code in
  let seen = Array.make n false in
  let work = Stack.create () in
  Stack.push 0 work;
  while not (Stack.is_empty work) do
    let k = ref (Stack.pop work) in
    while !k < n && not seen.(!k) do
      seen.(!k) <- true;
      let i = fn.code.(!k) in
      List.iter (fun h -> if covers h !k then Stack.push h.ht.k work) fn.handlers;
      (match i.dest with Some d -> Stack.push d.k work | None -> ());
      k := if ends i.op then n else !k + 1
    done
  done;
  let stays (i : ins) = if not seen.(i.k) then (seen.(i.k) <- true; nop i) in   (* (a handler's bounds) *)
  List.iter (fun h -> stays h.hs; Option.iter stays h.he; stays h.ht) fn.handlers;
  if Array.exists not seen then drop fn seen

type flow = { from : int array; till : int array; succ : int list array; throws : (int * int) list array; live_in : Bytes.t array }

let live_at s r = Bytes.unsafe_get s r <> '\000'
let add s r = Bytes.unsafe_set s r '\001' and remove s r = Bytes.unsafe_set s r '\000'
let union into s = for r = 0 to 255 do if live_at s r then add into r done

let thrown fl b into =
  List.iter (fun (t, r) -> let s = fl.live_in.(t) in for x = 0 to 255 do if x <> r && live_at s x then add into x done) fl.throws.(b)

let at_end fl b =
  let live = Bytes.make 256 '\000' in
  List.iter (fun t -> union live fl.live_in.(t)) fl.succ.(b);
  thrown fl b live;
  live

let print_reads = ref true
let back fn fl b i live =
  let d = defines i in
  if d >= 0 then remove live d;
  (match clobbers i with Some r -> Bytes.fill live r (256 - r) '\000' | None -> ());
  uses i (fun r -> if r > 255 then raise (Give "registers"); add live r);
  if i.op = "TOSTR" && !print_reads then Bytes.fill live 0 (min 256 fn.nregs) '\001';   (* (a print()'s other arguments are read where it raises) *)
  if fl.throws.(b) <> [] then thrown fl b live

let flow fn =
  number fn;
  let n = Array.length fn.code in
  let lead = Array.make (n + 1) false in
  lead.(0) <- true;
  Array.iter (fun i ->
      (match i.dest with Some d -> lead.(d.k) <- true; lead.(i.k + 1) <- true | None -> ());
      if ends i.op then lead.(i.k + 1) <- true) fn.code;
  List.iter (fun h -> lead.(h.hs.k) <- true; lead.(h.ht.k) <- true; Option.iter (fun (e : ins) -> lead.(e.k) <- true) h.he) fn.handlers;
  let starts = List.filter (fun k -> lead.(k)) (List.init n Fun.id) in
  let from = Array.of_list starts in
  let nb = Array.length from in
  let till = Array.init nb (fun b -> if b + 1 < nb then from.(b + 1) else n) in
  let block = Array.make (n + 1) (-1) in
  Array.iteri (fun b k -> block.(k) <- b) from;
  let succ = Array.init nb (fun b ->
      let last = fn.code.(till.(b) - 1) in
      (match last.dest with Some d -> [ block.(d.k) ] | None -> []) @ (if (not (ends last.op)) && till.(b) < n then [ b + 1 ] else [])) in
  let throws = Array.init nb (fun b -> List.filter_map (fun h -> if covers h from.(b) then Some (block.(h.ht.k), h.hr) else None) fn.handlers) in
  let fl = { from; till; succ; throws; live_in = Array.init nb (fun _ -> Bytes.make 256 '\000') } in
  let changed = ref true in
  while !changed do
    changed := false;
    for b = nb - 1 downto 0 do
      let live = at_end fl b in
      for k = till.(b) - 1 downto from.(b) do back fn fl b fn.code.(k) live done;
      if not (Bytes.equal live fl.live_in.(b)) then (fl.live_in.(b) <- live; changed := true)
    done
  done;
  fl

(* Moves passed on, results written where they are wanted, dead instructions dropped *)
let clean fn =
  let once () =
    reach fn;
    let fl = flow fn in
    let copy = Array.make 256 (-1) in
    Array.iteri (fun b from ->
        Array.fill copy 0 256 (-1);
        for k = from to fl.till.(b) - 1 do
          let i = fn.code.(k) in
          let f r = if r < 256 && copy.(r) >= 0 then copy.(r) else r in
          if slices i.op then i.b <- f i.b else if window i = None then rename ~defs:false i f;
          let d = defines i in
          let over = if i.op = "CALLN" then Some i.a else clobbers i in
          Array.iteri (fun x y ->
              if y >= 0 && (x = d || y = d || (match over with Some c -> x >= c || y >= c | None -> false)) then copy.(x) <- -1) copy;
          if i.op = "MOV" && i.a <> i.b then copy.(i.a) <- i.b
        done) fl.from;
    let fl = flow fn in
    let n = Array.length fn.code in
    let keep = Array.make n true in
    let dead_after = Array.make n false in     (* (of a MOV's source) *)
    let last = Array.make 256 (-1) in          (* by register: what wrote it, with nothing read or written of it since *)
    Array.iteri (fun b from ->
        let live = at_end fl b in
        for k = fl.till.(b) - 1 downto from do
          let i = fn.code.(k) in
          let d = defines i in
          if (pure i.op && not (live_at live d)) || i.op = "NOP" || (i.op = "MOV" && i.a = i.b)
             || (i.op = "JMP" && k + 1 < n && (match i.dest with Some x -> x == fn.code.(k + 1) | None -> false)) then keep.(k) <- false
          else begin
            if i.op = "MOV" then dead_after.(k) <- not (live_at live i.b);
            back fn fl b i live
          end
        done;
        Array.fill last 0 256 (-1);
        for k = from to fl.till.(b) - 1 do
          let i = fn.code.(k) in
          if keep.(k) then begin
            let j = if i.op = "MOV" && dead_after.(k) && fl.throws.(b) = [] then last.(i.b) else -1 in
            let free m = (not keep.(m)) || begin
                let y = fn.code.(m) in
                let ok = ref (defines y <> i.a && clobbers y = None && y.op <> "CALLN") in
                uses y (fun r -> if r = i.a then ok := false);
                !ok
              end in
            if j >= 0 && window fn.code.(j) = None && (not (wide fn.code.(j).op)) && List.for_all free (List.init (k - j - 1) (fun m -> j + 1 + m)) then begin
              fn.code.(j).a <- i.a;
              keep.(k) <- false;
              last.(i.b) <- -1;
              last.(i.a) <- j
            end else begin
              uses i (fun r -> last.(r) <- -1);
              if clobbers i <> None then Array.fill last 0 256 (-1);
              let d = defines i in
              if d >= 0 then last.(d) <- k
            end
          end
        done) fl.from;
    if Array.exists not keep then drop fn keep in
  let shape () = Array.map (fun i -> (i.op, i.a, i.b, i.c)) fn.code in
  let rec go n = if n > 0 then (let was = shape () in once (); if shape () <> was then go (n - 1)) in
  go 8

(* -- calls taken in -- *)

let limit = ref 60
let quiet = ref (fun _ _ -> false)     (* an instruction with this word runs nothing of the program's or a host's *)
let plain_type = ref (fun _ -> false)   (* a type whose str() runs nothing of the program's *)
let taken = ref 0 and met = ref 0
let copies_made = ref 0

let fits fn =
  Array.length fn.code <= !limit && fn.handlers = []
  && (number fn;
      Array.for_all (fun i ->
          (match i.op with "GEN" | "YIELD" | "RESUME" | "HALT" | "RERAISE" | "PRINT" | "ECHO" -> false
             | "TOSTR" -> !plain_type (List.hd i.words)
             (* (what may run the program's code, by a method of an Any's class, or a host's) *)
             | "DYN" | "DYN2" | "EQT" | "ORD" | "LIN" | "LFIND" | "REPR" | "EXCSTR" | "CALLN" -> !quiet i.op i.words
             | "LGETV" | "LSETV" when List.hd i.words land 0x80000000 <> 0 -> false   (* (of an Any) *)
             | _ -> clobbers i = None)
          && (match i.dest with Some d -> d.k > i.k | None -> true)) fn.code)

let rec under callee up p = match p.site with
  | None -> { p with site = Some { callee; up } }
  | Some s -> { p with site = Some { s with up = under callee up s.up } }

(* The register of a clause that cannot tell whether there is an exception (Semantic.Quiet): none. What fails under it
   goes there without one (vm.cpp, unseen; image version 36) *)
let dropped = 0xffff

let nregs_of fn =
  let top = ref fn.raw.params in
  let see r = if r + 1 > !top then top := r + 1 in
  Array.iter (fun i -> uses i see; see (defines i)) fn.code;
  List.iter (fun h -> if h.hr <> dropped then see h.hr) fn.handlers;
  List.iter see fn.typed;
  !top

(* What a function's parameters are in the place of a call whose window is at [base], from the code before it, the last first: the
   register of the caller's that the argument was copied from, where neither is written since and the function does not write
   the parameter. So the copy goes, if nothing needs it in the window, and the JIT knows the type of what is worked on *)
let target = -1   (* ([k] of what something jumps to) *)
let arguments g base before =
  let from = Array.make 256 (-1) in
  let open_ = Array.init 256 (fun r -> r < g.raw.params) in
  Array.iter (fun i ->
      let d = defines i in
      if d >= 0 then open_.(d) <- false;
      match clobbers i with Some c -> Array.fill open_ c (256 - c) false | None -> ()) g.code;
  let written = Array.make 512 false in
  let rec back n = function
    | m :: more when n > 0 && not (ends m.op) && Array.exists Fun.id open_ ->
      let d = defines m in
      if d >= base && open_.(d - base) then begin
        open_.(d - base) <- false;
        if m.op = "MOV" && m.b < base && not written.(m.b) then from.(d - base) <- m.b
      end;
      if d >= 0 then written.(d) <- true;
      (match clobbers m with
       | Some c -> Array.fill written c (512 - c) true; if c < base + 256 then Array.fill open_ (max 0 (c - base)) (256 - max 0 (c - base)) false
       | None -> ());
      if m.k <> target then back (n - 1) more
    | _ -> () in
  back 100 before;
  from

let rec optimise find fn =
  if fn.state = 0 then begin
    fn.state <- 1;
    if Array.exists (fun i -> i.op = "GEN" || i.op = "YIELD" || i.op = "RESUME") fn.code then fn.state <- 3
    else begin
      Array.iter (fun i -> match i.dest with Some d -> d.k <- target | None -> ()) fn.code;
      List.iter (fun h -> h.ht.k <- target) fn.handlers;
      let out = ref [] and count = ref 0 in
      let put i = out := i :: !out; incr count in
      Array.iter (fun i ->
          put i;
          if i.op = "CALL" then begin
            incr met;
            let r = List.hd i.words in
            match find r with
            | None -> ()
            | Some g ->
              optimise find g;
              let top = i.a + g.nregs in
              if g.state = 2 && i.b = g.raw.params && top <= 250 && !count < 3000 && fits g && not (List.exists (fun r -> r >= i.a && r < top) fn.typed) then begin
                incr taken;
                fn.changed <- true;
                let entry = (flow g).live_in.(0) in
                let base = i.a and here = i.pos in
                let from = arguments g base (if i.k = target then [] (* (ways meet here) *) else List.tl !out) in
                let made op a b dest = { op; a; b; c = 0; bx = 0; words = []; dest; pos = here; place = no_place; k = 0 } in
                incr copies_made;
                let this = !copies_made in
                let f r = if r < 256 && from.(r) >= 0 then from.(r) else r + base in
                nop i;
                for x = g.raw.params to 255 do if live_at entry x then put (made "LOADNIL" (base + x) 0 None) done;
                let copies = Array.map (fun x -> { x with k = 0 }) g.code in
                let stop = { (made "NOP" 0 0 None) with k = target } in
                let last = ref { ln = -1; site = None } and of_last = ref here in
                Array.iteri (fun k y ->
                    y.dest <- (match g.code.(k).dest with Some d -> copies.(d.k).k <- target; Some copies.(d.k) | None -> None);
                    if y.pos != !last then (last := y.pos; of_last := under r here y.pos);
                    y.pos <- !of_last;
                    y.place <- { y.place with inside = (if y.place.inside < 0 then r else y.place.inside); copy = this :: y.place.copy };
                    match y.op with
                    | "RET" -> y.op <- "MOV"; y.b <- f y.a; y.a <- base; y.c <- 0; put y; put (made "JMP" 0 0 (Some stop))
                    | "RET0" -> y.op <- "LOADNIL"; y.a <- base; y.b <- 0; y.c <- 0; put y; put (made "JMP" 0 0 (Some stop))
                    | _ -> rename y (if window y = None then f else fun r -> r + base); put y) copies;
                put stop;
                if top > fn.nregs then fn.nregs <- top
              end
          end) fn.code;
      if fn.changed then begin
        fn.code <- Array.of_list (List.rev !out);
        clean fn;
        fn.nregs <- nregs_of fn
      end;
      fn.state <- 2
    end
  end

(* -- strs that grow --

   `s += t` in a loop makes a new str each time, of all of s. Where nothing but the local's register holds the object, the text goes
   into it instead, as compiled code does (../lower/eager.ml; snakehead::own::append): APPEND, with a register beside the local's for its
   room, the bytes the object may hold, or 0 where it may be held elsewhere too. A read that only looks at the text leaves the room (looks_at); before
   any other, SHARE sets it to 0, so that the next APPEND copies; so does a write of another value. This is by registers, after
   all else is done to the code: a read not known to look alone is a SHARE. *)

let looks_at = set "CONCAT EQS NES LTS LES GTS GES SIN STRLEN SGET STRMUL SLICE TRUTH PARSEI PARSEF JOIN PRINT"
let looks_native = ref (fun _ -> false)   (* a native that keeps no str it is given, nor gives it back *)
let looks i = looks_at i.op || (i.op = "CALLN" && !looks_native (List.hd i.words))

let uses_reg i r = let found = ref false in uses i (fun x -> if x = r then found := true); !found

let grow fn =
  number fn;
  let n = Array.length fn.code in
  let loops = List.filter_map (fun i -> match i.dest with Some d when d.k <= i.k -> Some (d.k, i.k) | _ -> None) (Array.to_list fn.code) in
  let in_loop k = List.exists (fun (s, e) -> s <= k && k <= e) loops in
  let grows i = i.op = "CONCAT" && List.mem i.a fn.typed in
  if not (Array.exists (fun i -> grows i && in_loop i.k) fn.code) then false
  else begin
    let fl = flow fn in
    let block = Array.make n 0 in
    Array.iteri (fun b s -> Array.fill block s (fl.till.(b) - s) b) fl.from;
    let live_after k r =
      let b = block.(k) in
      let live = at_end fl b in
      for m = fl.till.(b) - 1 downto k + 1 do back fn fl b fn.code.(m) live done;
      live_at live r in
    let over i = if i.op = "CALLN" then Some i.a else clobbers i in
    (* the CONCATs that together add to r, the one that writes it last: r = r + a + b is t = r + a; r = t + b *)
    let chain k =
      let last = fn.code.(k) in
      let r = last.a and b = block.(k) in
      let rec from_ k acc =
        let t = fn.code.(k).b in
        if t = r then Some (k :: acc)
        else if fn.code.(k).c = r || fn.code.(k).c = t || live_after k t then None
        else begin
          let rec up j =
            if j < fl.from.(b) then None
            else
              let i = fn.code.(j) in
              if defines i = t then (if i.op = "CONCAT" then from_ j (k :: acc) else None)
              else if uses_reg i t || uses_reg i r || defines i = r || (match over i with Some c -> t >= c | None -> false) then None
              else up (j - 1) in
          up (k - 1)
        end in
      match from_ k [] with
      | Some (first :: _ :: _ as ks) ->
        (* (r is longer before what follows is evaluated: nothing may see that where it raises) *)
        let calm i = List.mem i.k ks || pure i.op || (i.op = "TOSTR" && !plain_type (List.hd i.words)) in
        if List.for_all (fun (t, _) -> not (live_at fl.live_in.(t) r)) fl.throws.(b)
           || List.for_all (fun j -> calm fn.code.(j)) (List.init (k - first) (fun j -> first + j)) then Some ks else None
      | ks -> ks in
    let chains = List.filter_map (fun k -> if grows fn.code.(k) then Option.map (fun ks -> (fn.code.(k).a, k, ks)) (chain k) else None) (List.init n Fun.id) in
    let grown = List.sort_uniq compare (List.filter_map (fun (r, k, _) -> if in_loop k then Some r else None) chains) in
    let m = List.length grown in
    (* the rooms' registers come after the locals': what lies above is the frames' that are called *)
    let first = List.fold_left (fun top r -> max top (r + 1)) fn.raw.params fn.typed in
    let apart i =
      (match over i with Some c -> c >= first | None -> true)
      && (match window i with Some (w, n) -> n = 0 || w >= first || w + n <= first | None -> true)
      && (i.dest = None || not (List.mem (defines i) grown)) in
    if m = 0 || fn.nregs + m > 250 || List.exists (fun h -> List.mem h.hr grown) fn.handlers || not (Array.for_all apart fn.code) then false
    else begin
      let added = Array.make n false in
      List.iter (fun (r, _, ks) -> if List.mem r grown then List.iter (fun k -> added.(k) <- true) ks) chains;
      let into = Array.make n (-1) in
      List.iter (fun (r, _, ks) -> if List.mem r grown then List.iter (fun k -> into.(k) <- r) ks) chains;
      (* a copy made for a call's window or a text's, which only looks at it, before r changes *)
      let lent k r =
        let i = fn.code.(k) in
        looks i || (i.op = "MOV" && i.a <> r && begin
            let w = i.a and till = fl.till.(block.(k)) in
            let rec on m =
              m < till && begin
                let y = fn.code.(m) in
                if uses_reg y w then looks y && (defines y = w || not (live_after m w))
                else defines y <> w && defines y <> r && into.(m) <> r && (match over y with Some c -> w < c | None -> true) && on (m + 1)
              end in
            on (k + 1)
          end) in
      let shares = Array.init n (fun k -> if added.(k) then [] else List.filter (fun r -> uses_reg fn.code.(k) r && not (lent k r)) grown) in
      let moved r = if r >= first then r + m else r in
      let room r = let rec at k = function x :: xs -> if x = r then first + k else at (k + 1) xs | [] -> assert false in at 0 grown in
      let made op a b bx pos = { op; a; b; c = 0; bx; words = []; dest = None; pos; place = no_place; k = 0 } in
      let out = ref [] in
      let put i = out := i :: !out in
      let none r pos = put (made "LOADI" (room r) 0 32768 pos) in
      List.iter (fun r -> none r fn.code.(0).pos) grown;
      Array.iteri (fun k i ->
          rename i moved;
          if added.(k) then begin
            i.op <- "APPEND"; i.a <- into.(k); i.b <- i.c; i.c <- room into.(k);
            put i
          end else begin
            let pos = i.pos in
            let d = defines i in
            (match shares.(k) with
             | [] -> put i
             | r :: rest ->   (* (what jumped to i goes to the first SHARE) *)
               let own = { i with k = 0 } in
               i.op <- "SHARE"; i.a <- r; i.b <- room r; i.c <- 0; i.bx <- 0; i.words <- []; i.dest <- None;
               put i;
               List.iter (fun r -> put (made "SHARE" r (room r) 0 pos)) rest;
               put own);
            if List.mem d grown then none d pos
          end) fn.code;
      fn.code <- Array.of_list (List.rev !out);
      fn.handlers <- List.map (fun h -> if h.hr = dropped then h else { h with hr = moved h.hr }) fn.handlers;
      fn.nregs <- fn.nregs + m;
      true
    end
  end

(* The program's functions with small ones in the place of their calls (where [calls]), and the strs that grow in place. [refs]: a reference's name *)
let run ~calls ~ops ~op_of ~refs (funcs : raw list) =
  let by_name = Hashtbl.create 256 in
  let fns = List.map (fun r ->
      let fn = try Some (read ops r) with Give _ -> None in
      Option.iter (fun fn -> Hashtbl.replace by_name r.name fn) fn;
      (r, fn)) funcs in
  let find r = Hashtbl.find_opt by_name refs.(r) in
  if calls then List.iter (fun (_, fn) -> Option.iter (fun fn -> try optimise find fn with Give _ -> fn.state <- 3) fn) fns;
  List.map (fun (r, fn) ->
      try
        let fn = match fn with Some fn when fn.state = 2 && fn.changed -> fn | _ -> read ops r in
        print_reads := false;
        let grew = Fun.protect ~finally:(fun () -> print_reads := true) (fun () -> try grow fn with Give _ -> false) in
        if grew || fn.changed then write op_of fn else r
      with Give _ -> r) fns
