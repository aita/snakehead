(* SPDX-License-Identifier: MIT *)
(* The table of places: which expression of the source each instruction of an image was made for (docs/design/bytecode-aot.md, 5.1). The
   register VM records by an instruction's number what types come (runtime/vm/record.inc), and [Seen] makes of that and of this table
   a profile by the source. A file beside the image, never in it: written where [wanted], with the image's digest.

   A place is a function (its module, its qualified name and the digest of its text), a line from the function's first one, a
   column, an operation (`getattr x`, `add`), and a number where one expression has several of a kind. What the compiler copies
   (Syntax.Ast.copied, a function in the place of its call) has the place of what it is a copy of. *)

module A = Syntax.Ast

let wanted = ref false

(* the modules' sources, by lines *)
let sources : (string, string array) Hashtbl.t = Hashtbl.create 8

type func = { md : string; qual : string; first : int; digest : string }
(* by link; none: one that the compiler made *)
let functions : (string, func) Hashtbl.t = Hashtbl.create 64

let start modules =
  Hashtbl.reset sources;
  Hashtbl.reset functions;
  List.iter (fun (name, source) -> Hashtbl.replace sources name (Array.of_list (String.split_on_char '\n' source))) modules

let add ~link ~md ~qual ~hidden (l : A.loc) =
  match Hashtbl.find_opt sources md with
  | Some lines when not hidden ->
    (* (a module's own code: all its text, since what is between its functions has no text of its own) *)
    let first, last = if qual = "<module>" then (1, Array.length lines) else (l.line, max l.line l.end_line) in
    if first >= 1 && last <= Array.length lines then
      let text = String.concat "\n" (Array.to_list (Array.sub lines (first - 1) (last - first + 1))) in
      Hashtbl.replace functions link { md; qual; first; digest = String.sub (Digest.to_hex (Digest.string text)) 0 16 }
  | _ -> ()

(* FNV-1a, as runtime/vm/record.inc has it *)
let digest s =
  let h = ref 0xcbf29ce484222325L in
  String.iter (fun c -> h := Int64.mul (Int64.logxor !h (Int64.of_int (Char.code c))) 0x100000001b3L) s;
  Printf.sprintf "%016Lx" !h

(* The built-in functions that dynamic code's own workings call, and no program: whether a local has a value, a method looked up before
   its arguments *)
let of_the_compiler = [ "bound"; "unbound"; "free"; "defined"; "omitted"; "method_there"; "method_held"; "index_of" ]

(* What an instruction is called in a profile (""; the compiler's own, whatever its place), for those that the VM records; None for the others *)
let operation ~dyn ~const (op : string) words =
  let w = match words with w :: _ -> w | [] -> 0 in
  match op with
  | "DYN" | "DYN2" ->
    let name = dyn (w land 255) in
    let what = if w lsr 8 = 0 then "" else const ((w lsr 8) - 1) in
    if name = "builtin" && List.mem what of_the_compiler then Some "" else Some (if what = "" then name else name ^ " " ^ what)
  | "UNBOX" -> Some "unbox" | "ANYIS" -> Some "isinstance" | "DYNTO" -> Some "convert"
  | "CALLV" -> Some "call method" | "CALLM" -> Some ("call " ^ const w) | "CALLF" -> Some "call value"
  | "RESUME" when w land 0x7f = 6 -> Some "next"   (* M_FORANY, runtime/vm/image_format.hpp *)
  | _ -> None

(* no tab and no line's end in a name *)
let plain s = String.map (fun c -> if Char.code c < 32 then '?' else c) s

(* One function: `at` an instruction, the operation, the line, the column, the number and the loop around it (the end's pc, -1: none), and
   the function that the text is in where that is another; `loop` a loop's end, its place and the one around; `taken` where the code
   of a function begins that stands in the place of its call; `own` an instruction that the compiler made *)
let of_function b ~ops ~dyn ~const ~funcref (r : Image_inline.raw) =
  let place_of (p : Image_inline.place) =
    if p.line <= 0 then None else Hashtbl.find_opt functions (if p.inside < 0 then r.name else funcref p.inside) in
  let n = Array.length r.words in
  let instrs = ref [] and loops = ref [] in
  let pc = ref 0 in
  while !pc < n do
    let w = r.words.(!pc) in
    let op = ops.(w land 255) in
    let more = Image_inline.words_after op in
    let words = List.init more (fun j -> r.words.(!pc + 1 + j)) in
    instrs := (!pc, op, words) :: !instrs;
    let next = !pc + 1 + more in
    (match op with
     | "LOOP" -> loops := (!pc, next + ((w lsr 16) land 0xffff) - 32768) :: !loops
     | "FORLT" | "FORGT" -> loops := (!pc, next + Image_inline.signed (List.hd words land 0xffffffff)) :: !loops
     | _ -> ());
    pc := next
  done;
  let around ?(but = -1) pc =
    List.fold_left (fun best (e, t) ->
        if e <> but && t <= pc && pc <= e && (match best with Some (e', t') -> e - t < e' - t' | None -> true) then Some (e, t) else best) None !loops
    |> Option.fold ~none:(-1) ~some:fst in
  (match Hashtbl.find_opt functions r.name with
   | Some f -> Printf.bprintf b "function\t%s\t%s\t%s\t%d\t%s\n" (plain r.name) (plain f.md) (plain f.qual) f.first f.digest
   | None -> Printf.bprintf b "function\t%s\n" (plain r.name));
  let numbers = Hashtbl.create 16 and begun = Hashtbl.create 8 in
  List.iter (fun (pc, op, words) ->
      let p = r.places.(pc) in
      if p.copy <> [] && not (Hashtbl.mem begun p.copy) then begin
        Hashtbl.replace begun p.copy ();
        (* (what it calls in turn stands in its copy, under a longer list) *)
        Printf.bprintf b "taken\t%d\t%s\t%d\n" pc (plain (funcref p.inside)) (around pc)
      end;
      let col = p.col mod A.copy_columns in
      match operation ~dyn ~const op words, place_of p with
      | Some name, Some f when name <> "" ->
        let name = plain name in
        let key = (p, name) in
        let k = Option.value (Hashtbl.find_opt numbers key) ~default:0 in
        Hashtbl.replace numbers key (k + 1);
        Printf.bprintf b "at\t%d\t%s\t%d\t%d\t%d\t%d%s\n" pc name (p.line - f.first) col k (around pc)
          (if p.inside < 0 then "" else "\t" ^ plain (funcref p.inside))
      | Some name, _ -> Printf.bprintf b "own\t%d\t%s\n" pc (plain name)
      | None, f when op = "LOOP" || op = "FORLT" || op = "FORGT" ->
        (match f with
         | Some f -> Printf.bprintf b "loop\t%d\t%d\t%d\t%d%s\n" pc (p.line - f.first) col (around ~but:pc pc) (if p.inside < 0 then "" else "\t" ^ plain (funcref p.inside))
         | None -> Printf.bprintf b "own\t%d\tloop\n" pc)
      | None, _ -> ()) (List.rev !instrs)

let text ~ops ~dyn ~const ~funcref ~image (funcs : Image_inline.raw list) =
  let b = Buffer.create 4096 in
  Printf.bprintf b "snakehead places 1\nimage\t%s\t%d\n" (digest image) (String.length image);
  List.iter (of_function b ~ops ~dyn ~const ~funcref) funcs;
  Buffer.add_string b "end\n";
  Buffer.contents b
