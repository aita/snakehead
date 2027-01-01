(* SPDX-License-Identifier: MIT *)
(* SNAKEHEAD_ANYS_SHOW=1 with `snakehead check --show-inferred`: each name without a hint that is an Any, or holds
   some, on a line of its own, for tools (tests/anys_count.py): the file, the line of its function, the kind, the
   name, its type; why Anys has it in its set; and what the solver of the flow of types found for it: the hint that it
   would give, and the set. *)
open Hir

let on = Sys.getenv_opt "SNAKEHEAD_ANYS_SHOW" <> None

let solver path (key : Anys.key) of_class =
  if not !Flow.solved then ("", "not solved")
  else begin
    let s = Flow.s () in
    let set k = match Hashtbl.find_opt s.places k with Some (p : Flow.place) -> p.v | None -> Flow.none in
    let v, hint = match key with
      | Anys.Local (_, at, n) -> (match Hashtbl.find_opt Flow.fn_at_place (path, at) with
          | Some id when s.fns.(id).reached -> (Some (set (Flow.Var (id, n))), Flow.hint_of key)
          | _ -> (None, None))
      | Result (_, at) -> (match Hashtbl.find_opt Flow.fn_at_place (path, at) with
          | Some id when s.fns.(id).reached -> (Some (set (Flow.Ret id)), Flow.hint_of key)
          | _ -> (None, None))
      | Global (_, n) ->
        (match Hashtbl.fold (fun _ (u : Flow.unit_in) acc -> if u.path = path then Some u else acc) s.units None with
         | Some u -> (Some (set (Flow.Glob (u.cname, n))), Flow.hint_of key)
         | None -> (None, None))
      | Field x ->
        let v = ref (set (Flow.Wild x)) and hint = ref None in
        for c = 0 to s.ncls - 1 do
          let k = s.classes.(c) in
          if Flow.short k.cdef.cname = of_class || k.cdef.cname = of_class then begin
            v := Flow.union !v (set (Flow.Field (c, 0, x)));
            if !hint = None && List.mem_assoc x (Flow.field_sites k) then hint := Flow.field_hint c x
          end
        done;
        (Some !v, !hint)
      | Display _ | Ends _ -> (None, None) in
    (Option.value hint ~default:"", match v with None -> "not reached" | Some v -> Flow.set_text v)
  end

let rec cause key depth = match Hashtbl.find_opt Anys.causes key with
  | _ when not (Hashtbl.mem Anys.names key) -> ("value", "")
  | None -> ("value", "")
  | Some (Anys.Follows k) when depth < 50 -> let c, t = cause k (depth + 1) in ((if depth = 0 then "follows " else "") ^ c, t)
  | Some (Follows _) -> ("follows", "")
  | Some (Stopped (file, l, m)) -> ("error", Printf.sprintf "%s:%d:%d: %s" (Filename.basename file) l.line (l.col + 1) m)
  | Some No_call_seen -> ("no call seen", "")
  | Some Unbound -> ("unbound", "")
  | Some (By r) -> ("reached", match r with
    | Read n -> "read ." ^ n | Set n -> "set ." ^ n | Called n -> "called ." ^ n | Value n -> n ^ " as a value" | Result_of n -> "result of ." ^ n
    | Any_read | Given_read -> "getattr" | Any_set | Given_set -> "setattr" | Read_known -> "getattr of a known class" | Set_known -> "setattr of a known class")

let print (p : program) =
  List.iter (fun (m : module_) ->
      match Hashtbl.find_opt Log_calls.places m.mod_name with
      | Some (_, _, path) when Anys_report.is_dynamic m.mod_name && Project.own_module path ->
        List.iter (fun (n : Anys_report.name) ->
            if n.ty = TAny || Types.mentions_any n.ty then begin
              let at = match n.owner with Some l -> Anys.at (Syntax.Ast.written l) | None -> (0, 0) in
              let key = match n.kind with
                | Parameter | Local -> if n.owner = None then Anys.Global (path, n.name) else Anys.Local (path, at, n.name)
                | Result -> Anys.Result (path, at)
                | Field -> Anys.Field n.name
                | Global -> Anys.Global (path, n.name) in
              let tag, text = if Hashtbl.mem Anys.whole path then ("every", !Anys.whole_for) else cause key 0 in
              let hint, set = solver path key n.of_class in
              let clean = String.map (function '\n' | '\t' -> ' ' | c -> c) in
              prerr_endline ("ANY\t" ^ String.concat "\t" (List.map clean [ m.file; string_of_int (fst at); Anys_report.kind_text n.kind; (if n.of_class = "" then n.name else n.of_class ^ "." ^ n.name);
                                                                             (if n.ty = TAny then "Any" else ty_name n.ty); tag; text; hint; set ]))
            end) (List.sort compare (Anys_report.names p m.mod_name))
      | _ -> ()) p.modules
