(* SPDX-License-Identifier: MIT *)
(* snakehead-formal: what is proved in Rocq (formal/README.md), run on the compiler's HIR. *)

let usage =
  {|usage: snakehead-formal COMMAND FILE [options]

  check FILE     run the checks proved sound in Rocq on each function of FILE's program inside the
                 HIR slice, and on its classes; exit 1 where one fails on what the compiler accepted
  relations FILE which of the places where the compiler leaves a check out by relations between values
                 (an index, a divisor, a shift's count, pop(), a bound) the walk proved sound proves: the counts,
                 then each it does not prove
  relations --narrower low|high FILE
                 the control of that: each claim narrower by one at that end, and those the walk still proves
  relations --keep-all FILE
                 the control of its calls: with every function said to leave each length as it was, nothing is
                 proven where one may not
  relations --extras FILE
                 the indexes the compiler left checked, and those the walk proves
  narrow FILE    the control of the check of the ints' ranges: how many of them it refuses when they
                 are taken narrower by one
  forget FILE    the control of the check of the type parameters' classes: each class, and each generated
                 method, that an instance of generic code needs taken from what the compiler keeps, one at a
                 time, and whether that check refuses it
  mutate FILE    the control of check: each of the compiler's claims made wrong, one at a time, and how
                 many of them check refuses
  infer FILE     infer each function's unannotated locals, parameters and return types with the
                 inference proved sound, and compare with the compiler's; exit 1 if one differs
  types FILE     as a compiler that took its types from that inference would: an error where it finds
                 no type for what the source leaves unannotated in a function of the slice
  interp FILE    run FILE's program through the interpreter the proofs are about (exit 1 on an
                 uncaught exception, 2 when it is outside what the interpreter covers)
  build FILE     build FILE's program with the host trace: it writes what crosses the host boundary
                 to the file SNAKEHEAD_HOST_TRACE names, for interp to replay
                 (SNAKEHEAD_INTERP_REPLAY)

  check --forget-raise CLASS, --lend-all, --wrong-yield: controls: with the class left out of the
                 compiler's raise sets, every parameter said to be lent, or each generator said to
                 yield another type, check must fail where it matters

  check --opt, interp --opt: FILE's program as a build compiles it, its HIR rewritten (src/opt). check says
                 how many places were rewritten first, and nothing else where none was

  check --values, interp --values: FILE's program as build compiles it, its ordinary classes held by value where
                 nothing can tell (docs/design/value-classes.md). check says first how many are, and nothing else
                 where none is. With --opt too, both
  fields FILE    the int fields that a build holds as machine integers (Semantic.Field_ranges): whether every store into one
                 stays in the range found, by the rules of the locals' ranges; nothing where there is none
  narrow-fields FILE   the control of that check: how many of the fields' ranges it refuses narrower by one at an end
  --hold CLASS   the control of --values: CLASS held by value whatever the compiler found of its uses

  --project FILE, --int SIZE, --no-bigint, and for build -o DIR, --cc clang|gcc[=PATH], --modules: as snakehead's
|}

let fail_usage why = prerr_string (why ^ "\n" ^ usage); exit 2

type opts = {
  mutable file : string option;
  mutable project : string option;
  mutable int_size : Syntax.Int_mode.size option;
  mutable out : string;
  mutable cc : string;
  mutable modules : bool option;
  mutable opt : bool;
  mutable values : bool;
}

let parse_opts args =
  let o = { file = None; project = None; int_size = None; out = "build"; cc = "clang"; modules = None; opt = false; values = false } in
  let rec go = function
    | [] -> o
    | "--project" :: p :: rest -> o.project <- Some p; go rest
    (* controls of check: the compiler's word made wrong (tests/formal_test.py) *)
    | "--forget-raise" :: x :: rest -> Formal.Bridge.forget_raise := Some x; go rest
    | "--lend-all" :: rest -> Formal.Bridge.lend_all := true; go rest
    | "--wrong-yield" :: rest -> Formal.Bridge.wrong_yield := true; go rest
    | "--narrower" :: ("low" | "high" as e) :: rest -> Formal.Relations_bridge.(ends := if e = "low" then Low_by_one else High_by_one); go rest
    | "--keep-all" :: rest -> Formal.Relations_bridge.keep_all := true; go rest
    | "--extras" :: rest -> Formal.Relations_bridge.extras := true; go rest
    | "--opt" :: rest -> o.opt <- true; go rest
    | "--values" :: rest -> o.values <- true; go rest
    | "--hold" :: c :: rest -> o.values <- true; Semantic.Value_classes.forced := c :: !Semantic.Value_classes.forced; go rest
    | "--no-bigint" :: rest -> o.int_size <- Some Syntax.Int_mode.Native; go rest
    | "--int" :: s :: rest when Syntax.Int_mode.size_of_text s <> None -> o.int_size <- Syntax.Int_mode.size_of_text s; go rest
    | "-o" :: d :: rest -> o.out <- d; go rest
    | "--cc" :: c :: rest -> o.cc <- c; go rest
    | "--modules" :: rest -> o.modules <- Some true; go rest
    | x :: rest when String.length x > 0 && x.[0] <> '-' && o.file = None -> o.file <- Some x; go rest
    | x :: _ -> fail_usage ("unknown option " ^ x) in
  go args

let toolchain o =
  match String.split_on_char '=' o.cc with
  | [ "clang" ] -> Driver.Toolchain.clang ~profile:Dev ~debug:true ()
  | "clang" :: rest -> Driver.Toolchain.clang ~exe:(String.concat "=" rest) ~profile:Dev ~debug:true ()
  | [ "gcc" ] -> Driver.Toolchain.gcc ~profile:Dev ~debug:true ()
  | "gcc" :: rest -> Driver.Toolchain.gcc ~exe:(String.concat "=" rest) ~profile:Dev ~debug:true ()
  | _ -> failwith ("unknown toolchain " ^ o.cc)

let report (lines, ok) =
  List.iter print_endline lines;
  if not ok then exit 1

let interp ~(project : Semantic.Project.t) ~opt file =
  let p = Semantic.Front.load_program ~project file in
  if opt then ignore (Rewrites.run ~project p);
  (* a program that runs too long for the interpreter (its heap is a list) is not run *)
  ignore (Domain.spawn (fun () ->
      Unix.sleepf 60.0;
      prerr_endline "snakehead-formal interp: out of time (60 s)";
      Unix._exit 2));
  Formal.Interp.program_path := file;
  (* the host's part, from the trace the compiled program wrote (build) *)
  (match Sys.getenv_opt "SNAKEHEAD_INTERP_REPLAY" with
   | Some t when t <> "" ->
     Formal.Interp.host_on := true;
     Formal.Interp.host_events := Formal.Interp.parse_host_trace (if Sys.file_exists t then Syntax.Parse.read_file t else "")
   | _ -> ());
  Formal.Interp.erange_text := Some (Unix.error_message Unix.ERANGE);
  (if project.notices = [] then
     match Driver.Build.find_runtime () with
     | r ->
       let f = Filename.concat r "THIRD-PARTY-NOTICES.txt" in
       if Sys.file_exists f then begin
         let t = String.concat "" (String.split_on_char '\r' (Syntax.Parse.read_file f)) in
         Formal.Interp.notices_text := Some (if t = "" || t.[String.length t - 1] = '\n' then t else t ^ "\n")
       end
     | exception Failure _ -> ());
  let out, r = Formal.Interp.run p in
  set_binary_mode_out stdout true;
  print_string out;
  flush stdout;
  match r with
  | Formal.Interp.Finished -> ()
  | Formal.Interp.Raised (text, status) ->
    if text <> "" then prerr_endline text;
    exit status
  | Formal.Interp.Interrupted text ->
    prerr_endline text;
    if Sys.win32 then exit 0xC000013A   (* STATUS_CONTROL_C_EXIT *)
    else begin
      Sys.set_signal Sys.sigint Sys.Signal_default;
      Unix.kill (Unix.getpid ()) Sys.sigint;
      exit 130
    end
  | Formal.Interp.Not_run why -> prerr_endline ("snakehead-formal interp: " ^ why); exit 2

let build ~(project : Semantic.Project.t) o file =
  Lowering.Lctx.host_trace := true;
  (* the runtime's part of the trace is compiled in by this macro alone; the flags key the objects *)
  let flags = Option.value (Sys.getenv_opt "SNAKEHEAD_CLANG_FLAGS") ~default:"" in
  Unix.putenv "SNAKEHEAD_CLANG_FLAGS" (String.trim (flags ^ " -DSNAKEHEAD_HOST_TRACE"));
  let modules = Option.value o.modules ~default:project.modules in
  print_endline (Driver.Build.build (toolchain o) ~project ~modules ~build_dir:o.out file)

let () =
  let cmd, rest = match Array.to_list Sys.argv with _ :: c :: r -> (c, r) | _ -> fail_usage "no command" in
  let o = parse_opts rest in
  let file = match o.file with Some f -> f | None -> fail_usage "no FILE" in
  try
    let project = Semantic.Project.load ?project:o.project file in
    Syntax.Int_mode.set (match o.int_size, project.int_size with Some s, _ | None, Some s -> s | None, None -> Syntax.Int_mode.Big);
    (* (the checks take an int of any number of bits; the interpreter has 64) *)
    if Syntax.Int_mode.narrow () && (cmd = "interp" || cmd = "build") then
      failwith "the interpreter has ints of any size and of 64 bits, not of 32 (--int 32: docs/design/int-size.md)";
    (* What the raise sets and the ranges owe to relations between values (docs/design/relations.md) is proved by a
       walk of its own first; what that does not prove is taken as given, and said so. *)
    let checked () =
      let p = Semantic.Front.load_program ~project file in
      Formal.Relations_bridge.prove p;
      p in
    if o.values then begin
      (* (a second check that fails is an error, not the program as it was) *)
      Unix.putenv "SNAKEHEAD_VALUE_CLASSES" "check";
      Semantic.Value_classes.enabled := true
    end;
    match cmd with
    | "check" ->
      let p = Semantic.Front.load_program ~project file in
      if o.values then begin
        let n = Semantic.Value_classes.count () in
        Printf.printf "held by value: %d class%s\n" n (if n = 1 then "" else "es");
        if n = 0 && !Semantic.Value_classes.forced = [] then exit 0
      end;
      if o.opt then begin
        let n = Rewrites.run ~project p in
        Printf.printf "rewritten: %d place%s\n" n (if n = 1 then "" else "s");
        if n = 0 then exit 0
      end;
      (* (first: the others add to the list this reads) *)
      let params, params_ok = Formal.Param_classes.report p in
      Formal.Relations_bridge.prove p;
      let lines, ok = Formal.Bridge.report p in
      let ranges, ranges_ok = Formal.Range_bridge.report p in
      report (params @ ranges @ lines, params_ok && ok && ranges_ok)
    | "fields" | "narrow-fields" ->
      let p = Semantic.Front.load_program ~project file in
      ignore (Rewrites.run ~project p);
      Semantic.Field_ranges.program ~unseen:(Semantic.Project.has_host project || project.register <> Semantic.Project.Reg_none) p;
      if cmd = "fields" then report (Formal.Range_bridge.field_report p) else List.iter print_endline (Formal.Range_bridge.field_control p)
    | "relations" -> List.iter print_endline (Formal.Relations_bridge.report (Semantic.Front.load_program ~project file))
    | "forget" -> List.iter print_endline (Formal.Param_classes.control (Semantic.Front.load_program ~project file))
    | "narrow" -> List.iter print_endline (Formal.Range_bridge.control (checked ()))
    | "mutate" -> List.iter print_endline (Formal.Bridge.mutate (checked ()))
    | "infer" -> report (Formal.Bridge.inference_report (Semantic.Front.load_program ~project file))
    | "types" ->
      let typed, left = Formal.Bridge.verified_inference (Semantic.Front.load_program ~project file) in
      Printf.printf "verified inference: %d function%s typed by it, %d outside its slice (the compiler's inference)\n"
        typed (if typed = 1 then "" else "s") left
    | "interp" -> interp ~project ~opt:o.opt file
    | "build" -> build ~project o file
    | _ -> fail_usage ("unknown command " ^ cmd)
  with
  | Syntax.Diag.Error (l, msg) ->
    let file = if !Syntax.Diag.file <> "" then !Syntax.Diag.file else file in
    let l, msg = Semantic.Stdmods.explain ~file l msg in
    prerr_endline (Syntax.Diag.format ~file l msg); exit 1
  | Failure msg | Sys_error msg -> prerr_endline (Syntax.Diag.format ~file:"snakehead-formal" Syntax.Ast.no_loc msg); exit 1
