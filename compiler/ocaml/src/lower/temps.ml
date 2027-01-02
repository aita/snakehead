(* SPDX-License-Identifier: MIT *)
(* Temporaries: a fresh name for one, and their numbers in order of appearance, once a
   function's body is lowered. *)

open Lctx
module C = Cppgen.Cpp

(* A fresh name for a temporary: renumbered with the others (renumber_temps), and known to
   hold an operand already evaluated (Lexpr_values.residual_done). *)
let fresh_temp fx base =
  let t = fresh fx base in
  Hashtbl.replace fx.temps t ();
  t

let rec map_expr f (e : C.expr) : C.expr =
  let m = map_expr f in
  match e with
  | C.Id s -> C.Id (f s)
  | C.Line l -> C.Line l
  | C.Call (g, xs) -> C.Call (m g, List.map m xs)
  | C.Bin (op, a, b) -> C.Bin (op, m a, m b)
  | C.Un (op, a) -> C.Un (op, m a)
  | C.Dot (a, n) -> C.Dot (m a, n)
  | C.Arrow (a, n) -> C.Arrow (m a, n)
  | C.Index (a, b) -> C.Index (m a, m b)
  | C.Cond (a, b, c) -> C.Cond (m a, m b, m c)
  | C.Braced (t, xs) -> C.Braced (t, List.map m xs)
  | C.Rows _ -> e
  | C.Post (op, a) -> C.Post (op, m a)
  | C.Lined (id, a) -> C.Lined (id, m a)

let rec map_stmt f (x : C.stmt) : C.stmt =
  let e = map_expr f and b = List.map (map_stmt f) in
  let init = function C.NoInit -> C.NoInit | C.Eq x -> C.Eq (e x) | C.Brace xs -> C.Brace (List.map e xs) in
  let st =
    match x.st with
    | C.Decl (t, n, i) -> C.Decl (t, f n, init i)
    | C.ExprS x -> C.ExprS (e x)
    | C.Return x -> C.Return (Option.map e x)
    | C.If (c, a, d) -> C.If (e c, b a, b d)
    | C.Check (c, s) -> C.Check (e c, map_stmt f s)
    | C.Test (C.TRequire (ok, l)) -> C.Test (C.TRequire (e ok, l))
    | C.Test (C.TMissed (ok, f)) -> C.Test (C.TMissed (e ok, f))
    | C.Test (C.TRaise (x, l)) -> C.Test (C.TRaise (e x, l))
    | C.While (c, a) -> C.While (e c, b a)
    | C.For (h, a) -> C.For ({ h with fvar = f h.fvar; fstart = e h.fstart; fcond = e h.fcond; fstep = e h.fstep }, b a)
    | C.ForEach (t, n, r, a) -> C.ForEach (t, n, e r, b a)
    | C.Block a -> C.Block (b a)
    | C.Switch (c, a) -> C.Switch (e c, b a)
    | C.TryGuard (a, hs, o, fin) ->
      C.TryGuard (b a, List.map (fun (t, v, h) -> (t, v, b h)) hs, Option.map b o, Option.map b fin)
    | C.WithGuard (m, t, v, a, c, l) -> C.WithGuard (e m, t, v, b a, b c, l)
    | s -> s
  in
  { x with st }

let rec decl_names acc (xs : C.stmt list) =
  List.fold_left (fun acc (x : C.stmt) ->
      let acc = match x.st with C.Decl (_, n, _) -> n :: acc | _ -> acc in
      match x.st with
      | C.If (_, a, d) -> decl_names (decl_names acc a) d
      | C.While (_, a) | C.For (_, a) | C.ForEach (_, _, _, a) | C.Block a | C.Switch (_, a) -> decl_names acc a
      | C.TryGuard (a, hs, o, fin) ->
        let acc = decl_names acc a in
        let acc = List.fold_left (fun acc (_, _, h) -> decl_names acc h) acc hs in
        let acc = match o with Some o -> decl_names acc o | None -> acc in
        (match fin with Some f -> decl_names acc f | None -> acc)
      | C.WithGuard (_, _, _, a, c, _) -> decl_names (decl_names acc a) c
      | _ -> acc) acc xs

(* The names in [s], an expression that was written as text (Dyn_conv.list_text): a temporary among them by its new name; not what a
   literal says, nor a member *)
let in_text mapping s =
  let word c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '_' in
  if String.for_all word s then s
  else begin
    let out = Buffer.create (String.length s) and n = String.length s in
    let rec go i =
      if i < n then
        if s.[i] = '"' || (s.[i] = '\'' && (i = 0 || not (word s.[i - 1]))) then begin
          let q = s.[i] and j = ref (i + 1) in
          while !j < n && s.[!j] <> q do j := !j + (if s.[!j] = '\\' then 2 else 1) done;
          let j = min n (!j + 1) in
          Buffer.add_string out (String.sub s i (j - i));
          go j
        end
        else if word s.[i] then begin
          let j = ref i in
          while !j < n && word s.[!j] do incr j done;
          let w = String.sub s i (!j - i) in
          let member = i > 0 && (s.[i - 1] = '.' || (i > 1 && s.[i - 1] = '>' && s.[i - 2] = '-') || s.[i - 1] = ':') in
          Buffer.add_string out (if member then w else Option.value (Hashtbl.find_opt mapping w) ~default:w);
          go !j
        end
        else (Buffer.add_char out s.[i]; go (i + 1)) in
    go 0;
    Buffer.contents out
  end

let renumber_temps fx (body : C.stmt list) =
  let order = List.rev (decl_names [] body) |> List.filter (fun n -> Hashtbl.mem fx.temps n) in
  let split n = match String.rindex_opt n '_' with
    | Some k when k > 0 && k < String.length n - 1 && String.for_all (fun c -> c >= '0' && c <= '9') (String.sub n (k + 1) (String.length n - k - 1)) ->
      Some (String.sub n 0 k, int_of_string (String.sub n (k + 1) (String.length n - k - 1)))
    | _ -> None in
  let by_base = Hashtbl.create 8 in
  List.iter (fun n -> match split n with
      | Some (b, k) -> Hashtbl.replace by_base b ((n, k) :: Option.value (Hashtbl.find_opt by_base b) ~default:[])
      | None -> ()) order;
  let mapping = Hashtbl.create 8 in
  Hashtbl.iter (fun b items ->
      let items = List.rev items in
      let nums = List.sort compare (List.map snd items) in
      List.iter2 (fun (n, _) k -> Hashtbl.replace mapping n (Printf.sprintf "%s_%d" b k)) items nums) by_base;
  if Hashtbl.length mapping = 0 then body
  else List.map (map_stmt (fun s -> match Hashtbl.find_opt mapping s with Some n -> n | None -> in_text mapping s)) body
