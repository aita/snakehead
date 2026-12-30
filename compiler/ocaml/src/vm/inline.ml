(* SPDX-License-Identifier: MIT *)
(* An EXPERIMENT (docs/design/bytecode-opt.md, 7), off unless SNAKEHEAD_VM_INLINE is set: small functions in the place
   of their calls, in the bytecode of a whole program, before its image is written.

   A callee's registers are where its frame's would be (a CALL's window), so nothing is copied, and what lies above is
   the callee's to write as before. Only a function that calls no other of the program's, once those it called are in it,
   is taken in: so no frame that is left has one less above it, and a recursion ends at the depth it did (SPEC.md 4.3). Each instruction taken in keeps its line and names the function it is of: the
   VM makes the traceback's entries of the frames that are gone from these (entries_at, vm.cpp). *)

exception Give of string

type pos = { ln : int; site : site option }
and site = { callee : int (* a funcref *); up : pos }

type ins = { mutable op : string; mutable a : int; mutable b : int; mutable c : int; mutable bx : int; mutable words : int list; mutable dest : ins option; mutable pos : pos;
             mutable k : int (* its index, set by [number] *) }

type handler = { mutable hs : ins; mutable he : ins option; mutable ht : ins; hc : int; hr : int }

type fn = {
  link : string; nparams : int; head : string; regs_at : int; defline : int;
  mutable code : ins array; mutable nregs : int; mutable handlers : handler list;
  typed : int list; rtypes : string;   (* the typed registers, and their records as they are in the image *)
  mutable state : int;   (* 0 as it was read, 1 under way, 2 done, 3 left as it was *)
  mutable changed : bool;
}

(* -- what an instruction reads and writes (runtime/vm/opcodes.def) -- *)

let set s = let t = Hashtbl.create 64 in List.iter (fun x -> if x <> "" then Hashtbl.replace t x ()) (String.split_on_char ' ' (String.concat " " (String.split_on_char '\n' s))); Hashtbl.mem t
let one_word = set "EQT ORD LFIND CMPIF CALL CALLV CALLM CALLN NOTNONE FUNC BIND BINDV RESUME NEWLIST LIN DITEMS NEWTUP TOSTR REPR TRUTH NEWEXC ISINST ECHO BOX ANYIS DYN DYN2 QDYN
DYNTO JFEQI JFNEI JFLTI JFLEI JFGTI JFGEI JFEQF JFNEF JFLTF JFLEF JFGTF JFGEF FORLT FORGT"
let short = set "JMP JT JF LOOP"
let wide = set "JFEQI JFNEI JFLTI JFLEI JFGTI JFGEI JFEQF JFNEF JFLTF JFLEF JFGTF JFGEF FORLT FORGT"
let with_bx = set "LOADK LOADI GETG SETG NEW JMP JT JF LOOP"
let calls = set "CALL CALLV CALLM CALLF"
let ends = set "RET RET0 RAISE RERAISE JMP LOOP HALT"
let reads_bc = set "ADDI SUBI MULI FDIVI MODI POWI BAND BOR BXOR SHL SHR ADDF SUBF MULF DIVF FDIVF MODF POWF DIVI EQI NEI LTI LEI GTI GEI EQF NEF LTF LEF GTF GEF
EQS NES LTS LES GTS GES CMPIF EQT IS LGET LGETI LGETF LGETB LGETR LGETV LIN DGET DIN SGET CONCAT STRMUL SIN ORD LFIND DYN2"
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
CMPIF NOT IS TGET LLEN STRLEN NEWTUP ISINST EQS NES LTS LES GTS GES"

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

(* -- an image's function, read and written -- *)

let u32 s at = Int32.to_int (String.get_int32_le s at) land 0xffffffff
let signed w = if w land 0x80000000 <> 0 then w - 0x100000000 else w

let read ops ~link ~nparams ~regs_at ~head ~rest =
  let n = u32 head (String.length head - 4) in
  let defline = u32 head (regs_at - 4) in
  let lines_at = 4 * n in
  let nl = u32 rest lines_at in
  let line k = (u32 rest (lines_at + 4 + (8 * k)), u32 rest (lines_at + 8 + (8 * k))) in
  let at = Array.make (n + 1) None in
  let code = ref [] and jumps = ref [] in
  let pc = ref 0 and k = ref 0 and pos = ref { ln = defline; site = None } in
  while !pc < n do
    while !k < nl && fst (line !k) <= !pc do pos := { ln = snd (line !k); site = None }; incr k done;
    let w = u32 rest (4 * !pc) in
    let op = ops.(w land 255) in
    let m = words_after op in
    let bx = with_bx op in
    let i = { op; a = (w lsr 8) land 255; b = (if bx then 0 else (w lsr 16) land 255); c = (if bx then 0 else w lsr 24); bx = (if bx then w lsr 16 else 0);
              words = List.init m (fun j -> u32 rest (4 * (!pc + 1 + j))); dest = None; pos = !pos; k = 0 } in
    at.(!pc) <- Some i;
    code := i :: !code;
    pc := !pc + 1 + m;
    if short op then jumps := (i, !pc + i.bx - 32768) :: !jumps
    else if wide op then jumps := (i, !pc + signed (List.hd i.words)) :: !jumps
  done;
  let there pc = match at.(pc) with Some i -> i | None -> raise (Give "a jump into an instruction") in
  List.iter (fun (i, t) -> i.dest <- Some (there t)) !jumps;
  let hs_at = lines_at + 4 + (8 * nl) in
  let nh = u32 rest hs_at in
  let handlers = List.init nh (fun j ->
      let q = hs_at + 4 + (20 * j) in
      { hs = there (u32 rest q); he = (let e = u32 rest (q + 4) in if e >= n then None else Some (there e)); ht = there (u32 rest (q + 8)); hc = u32 rest (q + 12);
        hr = u32 rest (q + 16) land 0xffff }) in
  let ty_at = hs_at + 4 + (20 * nh) in
  let nt = u32 rest ty_at in
  { link; nparams; head; regs_at; defline; code = Array.of_list (List.rev !code); nregs = String.get_uint16_le head (regs_at + 2); handlers;
    typed = List.init nt (fun j -> u32 rest (ty_at + 4 + (8 * j)) land 0xffff); rtypes = String.sub rest ty_at (String.length rest - ty_at); state = 0; changed = false }

(* Lines: (from a pc on, its line). Of an instruction taken in, bit 31 and the place in this very table of what it is
   of: two entries at its end, (bit 31 and the function's reference, the line in it), (all bits, the call's own value) *)
let write op_of fn =
  let pc = ref 0 in
  Array.iter (fun i -> i.k <- !pc; pc := !pc + 1 + List.length i.words) fn.code;
  let n = !pc in
  let b = Buffer.create (4 * n) in
  let w32 b v = Buffer.add_int32_le b (Int32.of_int v) in
  let lines = ref [] in
  Array.iter (fun i ->
      (match !lines with (_, p) :: _ when p = i.pos -> () | _ -> lines := (i.k, i.pos) :: !lines);
      let after = i.k + 1 + List.length i.words in
      (match i.dest with
       | Some d when short i.op ->
         i.bx <- d.k - after + 32768;
         if i.bx < 0 || i.bx > 65535 then raise (Give "a long jump")
       | Some d -> i.words <- [ (d.k - after) land 0xffffffff ]
       | None -> ());
      if i.a > 255 || i.b > 255 || i.c > 255 then raise (Give "registers");
      w32 b (op_of i.op lor (i.a lsl 8) lor (if with_bx i.op then i.bx lsl 16 else (i.b lsl 16) lor (i.c lsl 24)));
      List.iter (w32 b) i.words) fn.code;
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
         let v = 0x80000000 lor (nl + (2 * !count)) in
         incr count;
         more := (0xffffffff, up) :: (0x80000000 lor s.callee, p.ln) :: !more;
         Hashtbl.replace sites p v; v) in
  let own = List.map (fun (pc, p) -> (pc, value p)) lines in
  let all = own @ List.rev !more in
  w32 b (List.length all);
  List.iter (fun (pc, v) -> w32 b pc; w32 b v) all;
  w32 b (List.length fn.handlers);
  List.iter (fun h -> w32 b h.hs.k; w32 b (match h.he with Some e -> e.k | None -> n); w32 b h.ht.k; w32 b h.hc; w32 b h.hr) fn.handlers;
  Buffer.add_string b fn.rtypes;
  let head = Bytes.of_string fn.head in
  Bytes.set_uint16_le head (fn.regs_at + 2) (max fn.nregs (max fn.nparams 1));
  Bytes.set_int32_le head (Bytes.length head - 4) (Int32.of_int n);
  (Bytes.to_string head, Buffer.contents b)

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

let back fn fl b i live =
  let d = defines i in
  if d >= 0 then remove live d;
  (match clobbers i with Some r -> Bytes.fill live r (256 - r) '\000' | None -> ());
  uses i (fun r -> if r > 255 then raise (Give "registers"); add live r);
  if i.op = "TOSTR" then Bytes.fill live 0 (min 256 fn.nregs) '\001';   (* (a print()'s other arguments are read where it raises) *)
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
let nested = ref false                  (* to measure with: those that call too *)
let plain_type = ref (fun _ -> false)   (* a type whose str() runs nothing of the program's *)
let taken = ref 0 and met = ref 0

let fits fn =
  Array.length fn.code <= !limit && fn.handlers = []
  && (number fn;
      Array.for_all (fun i ->
          (match i.op with "GEN" | "YIELD" | "RESUME" | "HALT" | "RERAISE" | "PRINT" | "ECHO" -> false
             | "TOSTR" -> !plain_type (List.hd i.words)
             | _ -> !nested || clobbers i = None)
          && (match i.dest with Some d -> d.k > i.k | None -> true)) fn.code)

let rec under callee up p = match p.site with
  | None -> { p with site = Some { callee; up } }
  | Some s -> { p with site = Some { s with up = under callee up s.up } }

let nregs_of fn =
  let top = ref fn.nparams in
  let see r = if r + 1 > !top then top := r + 1 in
  Array.iter (fun i -> uses i see; see (defines i)) fn.code;
  List.iter (fun h -> see h.hr) fn.handlers;
  List.iter see fn.typed;
  !top

let rec optimise find fn =
  if fn.state = 0 then begin
    fn.state <- 1;
    if Array.exists (fun i -> i.op = "GEN" || i.op = "YIELD" || i.op = "RESUME") fn.code then fn.state <- 3
    else begin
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
              if g.state = 2 && i.b = g.nparams && top <= 250 && !count < 3000 && fits g && not (List.exists (fun r -> r >= i.a && r < top) fn.typed) then begin
                incr taken;
                fn.changed <- true;
                let entry = (flow g).live_in.(0) in
                let base = i.a and here = i.pos in
                let made op a b dest = { op; a; b; c = 0; bx = 0; words = []; dest; pos = here; k = 0 } in
                nop i;
                for x = g.nparams to 255 do if live_at entry x then put (made "LOADNIL" (base + x) 0 None) done;
                let copies = Array.map (fun x -> { x with k = 0 }) g.code in
                let stop = made "NOP" 0 0 None in
                let last = ref { ln = -1; site = None } and of_last = ref here in
                Array.iteri (fun k y ->
                    y.dest <- (match g.code.(k).dest with Some d -> Some copies.(d.k) | None -> None);
                    if y.pos != !last then (last := y.pos; of_last := under r here y.pos);
                    y.pos <- !of_last;
                    match y.op with
                    | "RET" -> y.op <- "MOV"; y.b <- base + y.a; y.a <- base; y.c <- 0; put y; put (made "JMP" 0 0 (Some stop))
                    | "RET0" -> y.op <- "LOADNIL"; y.a <- base; y.b <- 0; y.c <- 0; put y; put (made "JMP" 0 0 (Some stop))
                    | _ -> rename y (fun r -> r + base); put y) copies;
                put stop;
                if top > fn.nregs then fn.nregs <- top
              end
          end) fn.code;
      fn.code <- Array.of_list (List.rev !out);
      clean fn;
      fn.nregs <- nregs_of fn;
      fn.state <- 2
    end
  end

(* The program's functions, each the head and the rest of its record in the image: the same, with small ones in the place
   of their calls. [refs]: a reference's name *)
let run ~ops ~op_of ~refs (funcs : (string * int * int * string * string) list) =
  let by_name = Hashtbl.create 256 in
  let fns = List.map (fun (link, nparams, regs_at, head, rest) ->
      let fn = try Some (read ops ~link ~nparams ~regs_at ~head ~rest) with Give _ -> None in
      Option.iter (fun fn -> Hashtbl.replace by_name link fn) fn;
      (fn, head, rest)) funcs in
  let find r = Hashtbl.find_opt by_name refs.(r) in
  List.iter (fun (fn, _, _) -> Option.iter (fun fn -> try optimise find fn with Give _ -> fn.state <- 3) fn) fns;
  List.map (fun (fn, head, rest) ->
      match fn with
      | Some fn when fn.state = 2 ->
        (try write op_of fn with Give _ -> (head, rest))
      | _ -> (head, rest)) fns
