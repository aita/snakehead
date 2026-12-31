(* SPDX-License-Identifier: MIT *)
(* The Snakehead command: check, cpp, hir, build, run, symbolize (specification 7.6). *)

let usage =
  {|usage: snakehead COMMAND FILE [options]
       snakehead --version

  check FILE         parse and check
  annotate FILE...   infer the hints FILE's program leaves out and write them into its source
                     (--check: list the files that lack them; --diff: print the change); the
                     record of written hints is snakehead.hints beside the project file
  cpp FILE           write FILE's C++ (a header and a source per module, or with --modules a
                     module interface and an implementation unit), entry point and source map
                     (-o DIR, default .)
  hir FILE           write FILE's checked program, the HIR, as JSON (docs/design/hir-json.md), for back
                     ends, passes and checkers in other languages (-o PATH, default the standard output)
  build FILE         compile to an executable (in DIR/<toolchain>-<profile>/, -o DIR, default build),
                     or with --kind to another form
  run FILE [-- ARGS] build, then run with ARGS
  test FILE [TESTS...]
                     run the tests of the program FILE: the functions test* of the test files (test_*.py and
                     *_test.py; default those beside FILE and below) on the register VM; with --native they
                     run there, and what they test is the release build's compiled C++. One process runs all
                     the files, as with pytest; --each-file: one for each. A file that raises at its import
                     stops the run, but with --continue-on-collection-errors (docs/usage.md, "Tests")
  symbolize PROG.js [REPORT]
                     an error report of a WebAssembly build (REPORT, default stdin) with each
                     wasm offset turned into the Python and C++ lines, as `snakehead run` shows it
  parse --dump FILE  print the normalised syntax tree (the parser's differential test)
  fmt FILE...        format each file in place as ruff format does; --check lists the files
                     that would change (exit 1), --diff prints the change; --no-infer only
                     formats (the one mode for now)
  vm --module FILE   compile a module, or a package's directory, alone: for a program on the register VM
                     to load while it runs, with importlib.import_module (FILE.shbc, -o PATH); --against
                     APP.exports, which build and vm write beside such a program: an error here where the
                     module asks the program for a name it does not give, or calls it with other arguments
  vm FILE            compile to an image for the register VM (FILE.shbc, -o PATH); with --run,
                     run it with shvm (docs/design/microcontroller.md); --uses PATH: also the list of the
                     instructions and natives it uses, a header for a firmware with no others
  prebuild [NAME...] make beforehand what the first builds and checks would make: the standard library's C++ that
                     development builds share, and a whole check of the packages and modules NAME (default: all
                     on the project's paths), each of their functions, called or not. --objects: the library's
                     objects for the toolchain (--cc) too; -o DIR: the library's C++ into DIR, to ship as
                     library-cpp beside the compiler; -j N: up to N at the same time
  repl [FILE [ARGS]] the REPL, after FILE has run, if one is given, with its names: each chunk is
                     compiled here and runs on the device (shvm --repl, or --device CMD: a command
                     speaking its protocol on stdin/stdout); %reload MODULE loads a changed module again;
                     what is typed is dynamic code (unannotated names are Any), --typed: checked
                     as a typed module
  stubgen [FILE.snkstub ...] [--check]
                     generate host API stubs (.pyi) from C++ (default: snakehead.build's stubgen_files)

options:
  --project FILE     the project file (default: snakehead.build found upward from FILE)
  --from-hir         cpp, vm, hir: FILE is a program's HIR as JSON (snakehead hir), not its source.
                     cpp and vm analyse it again and compile it; hir writes it as it read it, or with --analyse
                     after the analyses (what each function may raise, the claims...)
  --kind=KIND        build, run: the form the program is built in: native (the default), an executable
                     compiled from the C++; bytecode, an image for the register VM
                     (DIR/bytecode/FILE.shbc); bundle, one file of the VM and the image
                     (DIR/bundle-SYSTEM/); wasm, WebAssembly (as --cc wasm). build takes several: --kind=native,bytecode; also
                     build(kind=...) in snakehead.build
  --shvm PATH        build, run: the VM that --kind=bundle attaches the program to, which may be another
                     system's (runtime/vm/build.py --ship makes one); the default: SNAKEHEAD_SHVM,
                     or one built once and kept in the cache
  --pack=PACK        build: what the executable of native or bundle is packed in: file (the default),
                     the executable as it is; appimage, an .AppImage for Linux, which needs
                     mksquashfs; app, an .app for macOS. Several with commas; also build(pack=...) in snakehead.build, whose
                     application(...) gives the name, the version and the icon
  --cc clang         clang++ on PATH (default); --cc clang=PATH another clang++; --cc msvc;
                     --cc wasm (Emscripten, after emsdk_env.sh; run by node);
                     --cc gcc g++ on PATH, --cc gcc=PATH another (always the header form)
  --runtime DIR      the snakehead runtime (default: found from the executable or the current directory)
  --release          build, run: the release profile, optimised (-O3, /O2) with link-time
                     optimisation (ThinLTO with clang and lld, /GL /LTCG with MSVC), without the
                     runtime's debug checks (--debug-checks keeps them); also
                     build(release=True) in snakehead.build. The default is the dev profile: no
                     optimisation (-O0, /Od), linked by lld where it is found (MSVC: link.exe
                     /INCREMENTAL). Each profile builds in its own directory
  --dev              build, run: the dev profile, when snakehead.build says release=True
  --size=small       build, run: a release build for size before speed (-Oz; gcc -Os, MSVC /O1); the same
                     program, some 20% smaller and slower where it computes; also build(size="small")
                     in snakehead.build, which --size=normal overrides. The dev profile is as it is
  --cpu NAME         build, run: a release build that uses every instruction of the processor NAME, as the C++
                     compiler names it: x86-64-v3 (AVX2), x86-64-v4 (AVX-512), znver4, native (this machine);
                     it stops with an illegal instruction on one that lacks them. baseline (the default):
                     any of the target's. The program's results are the same; also build(cpu="...")
  --pgo              build: a release build optimised by a profile of the program itself (clang): it is built,
                     run once with the arguments after --, and built again with what that run counted
  --static-cxx       build, run: the C++ standard library is linked into the program (Linux:
                     libstdc++ and libgcc; MSVC: /MT), which then runs where it is not installed;
                     also build(static_cxx=True) in snakehead.build. macOS has no static one
  --separate-methods build, run: a release build without link-time optimisation (GCC, clang without lld)
                     compiles each method once, in its module, and not in every module that imports it:
                     faster to build, and calls of another module's methods are not inlined; also
                     build(separate_methods=True)
  --libs=auto|system|static|source
                     build, run, vm --run: where the C library of a standard module (zlib) comes from: the
                     system's where it is found, else sources of a pinned version that are fetched, checked
                     and compiled (auto, the default); only the system's; the system's static one, else
                     the sources; the sources. Also build(libs="...") in snakehead.build
  --shipping         build, run: a shipping build, under a host (build(main=...) or
                     build(runner=...)): no interrupt checks, so the host cannot interrupt a
                     running script (SPEC.md 4.6); the default, a development build, has them,
                     as a stand-alone program always does
  --dump-cpp-tree FILE
                     cpp: also write the C++ trees of the program, before they are printed, to
                     FILE as JSON (docs/design/self-hosting.md)
  --no-debug         build without debug information (the report of a fatal error may then lack the Python
                     line; a traceback has its lines all the same)
  --debug-checks     build, run: the runtime's debug checks (a host that breaks its contract, a
                     missing test of an exception, freed objects filled with a pattern) in the
                     release profile too, which leaves them out; the dev profile has them unless
                     --no-debug is given
  --gc mini|incremental|default
                     the collector. mini: the microcontrollers', which stops the program while it collects
                     (docs/design/microcontroller.md); incremental: in small steps beside the program. default: what no
                     option gives, incremental, for a program compiled to C++ (build, run; clang) and for one on the
                     register VM here (vm --run, repl, and build and run with --kind=bytecode or bundle; or
                     build(vm_options=["gc=mini"]) in the project file); a board has mini. docs/memory.md compares them
  --threads=racy     a program that imports threading: no lock and no atomic read, for one that
                     synchronises its shared use itself (SPEC.md 5.3 T2: a data race has no guarantee)
  --int big|native|64|32
                     the size of int (SPEC.md 3.3): Python's, of any size (big, the default), or so many
                     bits that wrap; native: 32 where the target's pointers are 32 bits (a board's
                     build), 64 elsewhere, WebAssembly too. The project file's build(int=...) is the same
  --no-bigint        --int native; build(bigint=False)
  --native-bits 32   cpp: what native is, from the build of a board
  --dynamic[=NAME,...]
                     check, build, run, vm, cpp, hir, annotate: every module of the program is dynamic
                     code (SPEC.md 3.2), as if each had the line `# snakehead: dynamic`, the standard
                     library and installed packages excepted; with names, those modules alone (as
                     Python imports them). Also build(dynamic=True) or build(dynamic=["NAME", ...])
  --open-exports[=NAME,...]
                     build, run, vm: a program that loads modules (importlib.import_module): the lists,
                     dicts and sets of the modules that build(register=...) names take what a loaded
                     module puts in them, whatever their hints say, as in CPython. Without it a value of
                     another type than the hint's is a TypeError. Also build(open_exports=True or a list)
  --assert-ranges    cpp, build, run: check each range the compiler proved and computes on as a
                     machine integer when the program runs (a fault where one does not hold)
  --hash-seed N      build, run: the seed of the hashes of strs and bytes (0 to 4294967295) is a constant of
                     the program, whose sets then keep one order; without it each run draws its own, or
                     takes SNAKEHEAD_HASH_SEED from the environment. Also build(hash_seed=N) in snakehead.build
  --no-eager-free    cpp, build, run: leave every big integer and large text to the collector, none given back
                     at once (docs/design/integers.md section 7)
  --modules          cpp, build, run: each module as a C++20 module (m.cppm, m.impl.cpp) instead
                     of (the default) a header and a source; also build(modules=True) in snakehead.build
  --no-modules       cpp, build, run: the header form explicitly (the default)
  --ast-compare      check: also compare each module's tree with the one of CPython's ast, a test of Snakehead's
                     parser, where python is present (--no-ast-compare: not, the default)
  --pedantic         check, cpp, build, run: code that is likely broken is an error: the warnings tagged
                     always-raises, unused-ignore, untyped and unchecked-any; also build(pedantic=True) in
                     snakehead.build
  --no-pedantic      without what the project file's build(pedantic=True) asks for
  --TAG-warnings=error|warn|off, --no-TAG-warnings
                     check, cpp, build, run: the warnings of one tag, whatever --pedantic says; also
                     warnings(TAG="error") in snakehead.build, with _ for the - of a tag:
                       cpython-diff      code that differs from CPython (default: warn)
                       cpython-may-diff  code that may differ from CPython (default: warn)
                       always-raises     code that raises whenever it runs, as it does in CPython
                                         (default: warn)
                       unused-ignore     a `# snakehead: ignore[TAG]` that silences nothing
                                         (default: off)
                       untyped           names of dynamic code without a hint that inference finds
                                         no type for (default: off)
                       unchecked-any     what dynamic code does with an Any before a test of its type
                                         (default: off)
                       never-called      a function without hints that nothing calls, which is not
                                         compiled (default: warn; not one of --pedantic's)
  --effects          check: print each function's effects, as the claims @noraise and @noalloc judge
                     them: "noraise" or what it may raise (not RecursionError or KeyboardInterrupt,
                     which every call of the program's functions may raise), "noalloc" or where
                     it may allocate
  --ranges           check: print each int local's range and each int expression's, or why it has
                     none (SPEC.md 3.3; docs/design/integers.md section 2), whether it is held in
                     64 bits, 128 bits or tagged, and the conversions to a plain int that may allocate
  --values           check: print each ordinary class that `build` holds by value, as a frozen dataclass, and why
                     each other one is an object (docs/design/value-classes.md)
                     cpp: write such classes as build compiles them
  --opts             check: print each rewrite of the program the compiler makes before it writes C++ or
                     bytecode (docs/design/hir-opt.md), and each candidate it leaves, and why; of a program
                     with threads, which module variables a started thread may come to
  --no-opt, --no-opt=NAME[,NAME]
                     check --opts, cpp, vm, build, run: none of those rewrites, or all but the named; also
                     SNAKEHEAD_NO_OPT=1 or =NAME,..., and build(opt=...) in snakehead.build
  --escapes          check: print each object made, and whether it lives in its function's frame
  --checks           check: print each list index that keeps its bounds check, and why (the others
                     are proven in range and compile unchecked)
  --relations        check: print each proof about an index, a divisor, a shift's count or a pop():
                     the goal, the inequalities it takes and how they add up to it
                     (docs/design/relations.md)
  --certificates FILE
                     check: write every proof about relations between values to FILE as JSON, for a
                     checker outside the compiler (docs/design/relations.md, section 8)
  --no-relations     prove nothing by relations between values (for tests: a pass compared with one
                     that has no prover)
  --host-threads     check, cpp, build, run: threads of the host's run the program's code, so
                     nothing is proven of an object another thread may change (a program that
                     imports threading is compiled so by itself); the project file's
                     build(host_threads=True) is the same. For the proofs only: it does not make
                     the runtime safe for threads
  --host-shares      check, build, run: the host makes objects of a program with threads any thread's, by
                     snakehead::Handle::share() or begin_sharing(), so the compiler proves none one
                     thread's own; the project file's build(host_shares=True) is the same
  --host-enters      check, build, run: the host uses the objects of a program with threads only inside its
                     entries (guarded_call, enter) and by Handles, on its main thread too, so that shared
                     lists cost less; the project file's build(host_enters=True) is the same
  --show-options     check: print each option that is not the default and where it is from: the command line, the
                     comment at the file's top (# snakehead: dynamic, no-bigint, gc=mini; docs/design/source-options.md),
                     or the project file
  --show-inferred    check: print each signature and annotation type inference filled in, with its line
  --emit-annotated   check: print FILE with the inferred hints written in (for tests, until snakehead fmt)
  --record FILE      the record of hints written by inference (D6): a recorded hint unchanged in
                     the source is inferred again
  --write-record FILE
                     check: write the record of the hints inference filled
  --explain          build, run: print each file compiled again and the link (the rest is up to date)
  --timings          build, run: print the seconds of each stage of the build (front end, lowering,
                     emission, compiles, link) on stderr, and write them, each compile job's seconds
                     and each function's digest to <program>.timings.json in the build directory
  -j N, --jobs N     build, run: run up to N compiles at a time (default: SNAKEHEAD_JOBS, or the number
                     of cores); the output is printed in the order of a serial build

A build compiles only what changed since the last one in the same directory: a module's objects
(its interface and implementation units, or in the header form its source) are keyed by their
own C++ and the C++ interfaces of the modules it imports (their interface units, or headers,
with comments blanked: what an importer reads of a module). More
directories to find modules in: build(paths=[...]) in snakehead.build, then SNAKEHEADPATH.
|}

type opts = {
  mutable file : string option;
  mutable out : string option;
  mutable cc : string;
  mutable cc_given : string option;  (** --cc, where it is given *)
  mutable pack : string option;  (** --pack *)
  mutable gc : string option;  (** --gc: mini or incremental (default: None, or the default one asked for by name) *)
  mutable shvm : string option;  (** --shvm *)
  mutable kind : string option;  (** --kind *)
  mutable cpp_options : string list;  (** the options given that only a program compiled to C++ has *)
  mutable runtime : string option;
  mutable debug : bool;
  mutable debug_checks : bool;  (** --debug-checks: the runtime's debug checks in the release profile too *)
  mutable release : bool option;
  mutable cpu : string option;  (** --cpu *)
  mutable pgo : bool;  (** --pgo *)
  mutable small : bool option;  (** --size=small, --size=normal *)
  mutable separate_methods : bool;  (** --separate-methods, or the project's build(separate_methods=True) *)
  mutable static_cxx : bool;  (** --static-cxx, or the project's build(static_cxx=True) *)
  mutable shipping : bool;
  mutable ast_compare : bool;
  mutable effects : bool;
  mutable escapes : bool;
  mutable checks : bool;
  mutable relations : bool;
  mutable ranges : bool;
  mutable opts : bool;
  mutable values : bool;
  mutable no_opt : string option;  (** --no-opt (""), --no-opt=NAMES *)
  mutable args : string list;
  mutable tests : string list option;  (** test: the files after the first *)
  mutable project : string option;
  mutable explain : bool;
  mutable modules : bool option;  (** --modules / --no-modules; the project's build(modules=...) otherwise *)
  mutable show_inferred : bool;
  mutable emit_annotated : bool;
  mutable write_record : string option;
  mutable jobs : int option;
  mutable vm_run : bool;  (** vm --run *)
  mutable vm_module : bool;  (** vm --module: a module for importlib.import_module *)
  mutable vm_for_tests : bool;  (** ... which is a test file (Tests.rewrite) *)
  mutable vm_against : string option;  (** vm --module --against PATH: what the program gives (Given_out) *)
  mutable vm_uses : string option;  (** vm --uses PATH *)
  mutable device : string option;  (** repl --device CMD *)
  mutable typed_repl : bool;  (** repl --typed *)
  mutable libs : string option;  (** --libs=...; the project's build(libs=...) otherwise *)
  mutable int_size : Syntax.Int_mode.size option;  (** --int, --no-bigint; the project's build(int=...) otherwise *)
  mutable open_exports : Semantic.Project.dynamic option;  (** --open-exports; the project's build(open_exports=...) otherwise *)
  mutable dynamic : Semantic.Project.dynamic option;  (** --dynamic; the project's build(dynamic=...) otherwise *)
  mutable from_hir : bool;  (** cpp, vm, hir --from-hir *)
  mutable analyse : bool;  (** hir --from-hir --analyse *)
  mutable show_options : bool;  (** check --show-options *)
  mutable given : (Syntax.Options.t * string option) list;  (** the command line's, as written *)
  mutable from_comment : Syntax.Options.word list;  (** the program's options that the main file's comment gave *)
}

let jobs_count n =
  match int_of_string_opt n with
  | Some k when k > 0 -> k
  | _ -> prerr_endline ("-j takes a number of jobs, not " ^ n); exit 2

(* --dynamic, --dynamic=NAME[,NAME] *)
let dynamic_option ?(name = "--dynamic") x =
  let p = name ^ "=" in
  if x = name then Some Semantic.Project.Every
  else if String.starts_with ~prefix:p x then
    match Semantic.Project.dynamic_named (String.sub x (String.length p) (String.length x - String.length p)) with
    | Named [] -> prerr_endline (Printf.sprintf "%s= takes the names of modules: %s=NAME[,NAME]" name name); exit 2
    | d -> Some d
  else None

(* An image does not say which int it was made for, and the VM's is Python's: it would give another
   result where 64 bits wrap. *)
let vm_without_bigint =
  "the register VM has Python's int only: --int 64, 32 or native (--no-bigint; build(int=...) in the project file) is of programs compiled to C++"

(* Two options that disagree are an error: --no-bigint and --int. *)
let with_size (was : Syntax.Int_mode.size option) size =
  match was with
  | Some s when s <> size -> prerr_endline "--int and --no-bigint (which is --int native) say different sizes"; exit 2
  | _ -> Some size


(* An option taken, from the command line or from the comment at the file's top ([comment]) *)
let take ?(comment = false) o (option : Syntax.Options.t) value =
  (* (what only the C++ is built by is passed over where a file that has it in its comment is made an image) *)
  if option.cpp && not (comment && option.scope = Syntax.Options.Build) then o.cpp_options <- o.cpp_options @ [ "--" ^ Syntax.Options.shown option.name value ];
  let text = Option.value value ~default:"" in
  match option.name with
  | "project" -> o.project <- value
  | "cc" -> o.cc <- text; o.cc_given <- value
  | "pack" -> o.pack <- value
  | "shvm" -> o.shvm <- value
  | "kind" -> o.kind <- value
  | "runtime" -> o.runtime <- value
  | "no-debug" -> o.debug <- false
  | "debug-checks" -> o.debug_checks <- true
  | "dump-cpp-tree" -> Driver.Tree_dump.path := value
  | "run" -> o.vm_run <- true
  | "module" -> o.vm_module <- true
  | "for-tests" -> o.vm_for_tests <- true
  | "uses" -> o.vm_uses <- value
  | "against" -> o.vm_against <- value
  | "device" -> o.device <- value
  | "from-hir" -> o.from_hir <- true
  | "analyse" -> o.analyse <- true
  | "typed" -> o.typed_repl <- true
  | "int" -> o.int_size <- with_size o.int_size (Option.get (Syntax.Int_mode.size_of_text text))
  | "no-bigint" -> o.int_size <- with_size o.int_size Syntax.Int_mode.Native
  | "native-bits" -> Syntax.Int_mode.native_bits := int_of_string text
  | "dynamic" -> o.dynamic <- dynamic_option ("--" ^ Syntax.Options.shown option.name value)
  | "open-exports" -> o.open_exports <- dynamic_option ~name:"--open-exports" ("--" ^ Syntax.Options.shown option.name value)
  | "threads" -> if text = "always" then Syntax.Threads.always := true else Syntax.Threads.racy := text = "racy"   (* (always: a test's) *)
  | "assert-ranges" -> Syntax.Int_mode.assert_ranges := true
  | "hash-seed" ->
    (match Syntax.Options.hash_seed_of_text text with
     | Some _ as n -> Driver.Toolchain.hash_seed := n
     | None -> prerr_endline ("--hash-seed takes a number, 0 to 4294967295, not " ^ text); exit 2)
  | "no-eager-free" -> Syntax.Int_mode.eager_free := false
  | "libs" -> o.libs <- value
  | "release" -> o.release <- Some true
  | "dev" -> o.release <- Some false
  | "size" -> o.small <- Some (text = "small")
  | "cpu" -> o.cpu <- value
  | "pgo" -> o.pgo <- true
  | "static-cxx" -> o.static_cxx <- true
  | "separate-methods" -> o.separate_methods <- true
  | "shipping" -> o.shipping <- true
  | "gc" -> o.gc <- value
  | "ast-compare" -> o.ast_compare <- true
  | "no-ast-compare" -> o.ast_compare <- false
  | "effects" -> o.effects <- true
  | "escapes" -> o.escapes <- true
  | "checks" -> o.checks <- true
  | "no-relations" -> Semantic.Relations.off := true
  | "host-shares" -> Semantic.Project.host_shares := true
  | "host-enters" -> Semantic.Project.host_enters := true
  | "host-threads" -> Semantic.Relations.host_threads := true
  | "relations" -> o.relations <- true; Semantic.Relations.keep_proofs := true
  | "certificates" -> Semantic.Certificates.file := value
  | "ranges" -> o.ranges <- true
  | "opts" -> o.opts <- true
  | "values" -> o.values <- true
  | "no-opt" ->
    if value = Some "" then (prerr_endline "--no-opt= takes the rewrites' names, or --no-opt alone"; exit 2);
    o.no_opt <- Some text
  | "explain" -> o.explain <- true
  | "timings" -> Syntax.Timing.enabled := true
  | "jobs" -> o.jobs <- Some (jobs_count text)
  | "modules" -> o.modules <- Some true
  | "no-modules" -> o.modules <- Some false
  | "show-inferred" -> o.show_inferred <- true
  | "show-options" -> o.show_options <- true
  | "emit-annotated" -> o.emit_annotated <- true; Semantic.Const_params.off := true
  | "record" -> Semantic.Infer.record_file := value
  | "write-record" -> o.write_record <- value; Semantic.Const_params.off := true
  | _ -> if not (Syntax.Options.set_warnings Syntax.Diag.command option value) then failwith ("--" ^ option.name ^ ": an option that nothing takes")

(* The options of `test` that are pytest's, and the rest without them and the other words that are its own *)
let no_test_options = { Driver.Tests.go_on = false; expression = None; stop_at_first = false }
let rec test_words : string list -> Driver.Tests.options * string list = function
  | "-k" :: e :: rest -> let o, r = test_words rest in ({ o with Driver.Tests.expression = Some (Option.value o.Driver.Tests.expression ~default:e) }, r)
  | [ "-k" ] -> failwith "-k needs an expression"
  | "-x" :: rest -> let o, r = test_words rest in ({ o with stop_at_first = true }, r)
  | "--continue-on-collection-errors" :: rest -> let o, r = test_words rest in ({ o with go_on = true }, r)
  | ("--native" | "--each-file") :: rest -> test_words rest
  | "--" :: rest -> (no_test_options, "--" :: rest)
  | a :: rest -> let o, r = test_words rest in (o, a :: r)
  | [] -> (no_test_options, [])

let parse_opts ?tests args =
  let o = { file = None; out = None; cc = "clang"; cc_given = None; pack = None; gc = None; shvm = None; kind = None; cpp_options = []; runtime = None; debug = true; debug_checks = false; release = None; small = None; cpu = None; pgo = false; static_cxx = false; separate_methods = false; shipping = false; ast_compare = false; effects = false; escapes = false; checks = false; relations = false; ranges = false; opts = false; values = false; no_opt = None; args = []; tests; project = None; explain = false;
            modules = None; show_inferred = false; emit_annotated = false; write_record = None; jobs = None; libs = None; int_size = None;
            vm_run = false; vm_module = false; vm_for_tests = false; vm_uses = None; vm_against = None; device = None; typed_repl = false; dynamic = None; open_exports = None; from_hir = false; analyse = false;
            show_options = false; given = []; from_comment = [] } in
  let rec go args =
    match args with
    | [] -> ()
    | "--" :: rest -> o.args <- rest
    | "-o" :: d :: rest -> o.out <- Some d; go rest
    | "-j" :: n :: rest -> o.jobs <- Some (jobs_count n); go rest
    | x :: rest when String.length x > 2 && String.sub x 0 2 = "-j" -> o.jobs <- Some (jobs_count (String.sub x 2 (String.length x - 2))); go rest
    | x :: rest ->
      match Syntax.Options.of_arguments args with
      | Some (option, value, rest) -> o.given <- o.given @ [ (option, value) ]; take o option value; go rest
      | None ->
        if String.length x > 0 && x.[0] <> '-' && o.file = None then (o.file <- Some x; go rest)
        else if String.length x > 0 && x.[0] <> '-' && o.tests <> None then (o.tests <- Option.map (fun ts -> ts @ [ x ]) o.tests; go rest)
        else (prerr_endline ("unknown option " ^ x); prerr_string usage; exit 2)
      | exception Syntax.Options.Wrong why -> prerr_endline why; exit 2
  in
  go args;
  o

(* prebuild's words without -o DIR and -j N, which are of the whole *)
let rec without_output = function
  | ("-o" | "-j" | "--jobs") :: _ :: rest -> without_output rest
  | w :: rest when String.starts_with ~prefix:"-j" w -> without_output rest
  | w :: rest -> w :: without_output rest
  | [] -> []

(* The options of the program in the comment at the top of its main file (docs/design/source-options.md): the command
   line's win. [uses]: whether the command has a use for an option about how it is built. *)
let take_comment o ~uses file =
  (* (a package's directory is its __main__.py; vm --module's may have none, and says nothing for a program) *)
  let is_dir = Sys.file_exists file && Sys.is_directory file in
  let file = if is_dir then Filename.concat file "__main__.py" else file in
  let words = if file = Driver.Standard.name || (is_dir && not (Sys.file_exists file)) then [] else begin
      Syntax.Diag.file := file;
      let words = Syntax.Options.in_source (Syntax.Parse.read_file file) in
      Syntax.Diag.file := ""; words
    end in
  List.iter (fun (w : Syntax.Options.word) ->
      let about = Syntax.Options.subject w.option in
      if w.option.scope <> Of_module && not (List.exists (fun (g, _) -> Syntax.Options.subject g = about) o.given) then begin
        o.from_comment <- o.from_comment @ [ w ];
        if w.option.scope = Meaning || uses about then take ~comment:true o w.option w.value
      end) words

(* check --show-options: each option that is not the default, and where it is from *)
let show_options o ~(project : Semantic.Project.t) file (p : Hir.program) =
  let open Syntax.Options in
  let of_program = ref (List.map (fun (g, v) -> (g, v, "the command line")) o.given) in
  let said about = List.exists (fun (g, _, _) -> subject g = about) !of_program in
  let add xs = of_program := !of_program @ List.filter (fun (g, _, _) -> g.name = "dynamic" || not (said (subject g))) xs in
  add (List.map (fun w -> (w.option, w.value, Printf.sprintf "%s:%d" file w.loc.line)) o.from_comment);
  let own_words = Hashtbl.fold (fun _ ws all -> ws @ all) modules [] in
  add (List.map (fun (g, v) ->
      let from = Option.value (Option.map Filename.basename project.pfile) ~default:"" in
      (* (a module may say otherwise, for itself) *)
      (g, v, if g.name <> "dynamic" && List.exists (fun w -> subject w.option = subject g) own_words then from ^ ", for the other modules" else from)) project.given);
  let of_all about = List.exists (fun (g, _, _) -> subject g = about) !of_program in
  let of_modules = List.concat_map (fun (m : Hir.module_) ->
      let display = Option.value (Hashtbl.find_opt Hir.mod_files m.mod_name) ~default:m.file in
      let standard = match Hashtbl.find_opt Semantic.Log_calls.places m.mod_name with Some (_, _, path) -> Semantic.Stdmods.in_dir path | None -> true in
      if standard then [] else
      List.filter_map (fun w ->
          let about = subject w.option in
          if w.option.scope <> Of_module || (about <> "dynamic" && List.exists (fun (g, _) -> subject g = about) o.given) then None
          else Some (w.option, w.value, Printf.sprintf "%s:%d, for that module" display w.loc.line)) (Option.value (Hashtbl.find_opt modules display) ~default:[])) p.modules in
  let of_modules = List.filter (fun (g, v, _) -> not (is_default g v) || of_all (subject g)) of_modules in
  List.iter (fun (g, v, from) -> if g.scope <> Machine && (not (is_default g v) || List.exists (fun (h, _, _) -> h == g) of_modules) then print_endline (Printf.sprintf "%-28s %s" (shown g.name v) from))
    (!of_program @ of_modules)

(* --gc mini of a program compiled to C++: every unit is built with SNAKEHEAD_GC_MINI
   (docs/design/microcontroller.md), through the flags that key the build's objects *)
let compile_with_gc o =
  if o.gc = Some "mini" then begin
    let flags = Option.value (Sys.getenv_opt "SNAKEHEAD_CLANG_FLAGS") ~default:"" in
    if not (List.mem "-DSNAKEHEAD_GC_MINI" (String.split_on_char ' ' flags)) then
      Unix.putenv "SNAKEHEAD_CLANG_FLAGS" (String.trim (flags ^ " -DSNAKEHEAD_GC_MINI"))
  end

(* [release]: the project's default profile (build(release=True)), which --release and --dev override *)
let toolchain ?(release = false) ?(small = false) ?(static_cxx = false) ?(separate_methods = false) ?cpu o ~build_dir =
  (fun t -> match (match o.cpu with Some _ as c -> c | None -> cpu) with
    | None -> t
    | Some c when Driver.Toolchain.valid_cpu c -> Driver.Toolchain.with_cpu c t
    | Some c -> failwith (Printf.sprintf "--cpu takes a processor's name (x86-64-v3, native, baseline), not %S" c)) @@
  (fun t -> if Option.value o.small ~default:small then Driver.Toolchain.with_small t else t) @@
  (fun t -> if o.separate_methods || separate_methods then Driver.Toolchain.with_separate_methods t else t) @@
  (fun t -> if o.static_cxx || static_cxx then Driver.Toolchain.with_static_cxx t else t) @@
  let profile = if Option.value o.release ~default:release then Driver.Toolchain.Release else Driver.Toolchain.Dev in
  match String.split_on_char '=' o.cc with
  | [ "clang" ] -> Driver.Toolchain.clang ~profile ~checks:o.debug_checks ~debug:o.debug ()
  | "clang" :: rest -> Driver.Toolchain.clang ~exe:(String.concat "=" rest) ~profile ~checks:o.debug_checks ~debug:o.debug ()
  | [ "msvc" ] -> Driver.Toolchain.msvc ~build_dir ~profile ~checks:o.debug_checks ~debug:o.debug ()
  | [ "gcc" ] -> Driver.Toolchain.gcc ~profile ~checks:o.debug_checks ~debug:o.debug ()
  | "gcc" :: rest -> Driver.Toolchain.gcc ~exe:(String.concat "=" rest) ~profile ~checks:o.debug_checks ~debug:o.debug ()
  | [ ("wasm" | "emscripten") ] -> Driver.Toolchain.emscripten ~profile ~checks:o.debug_checks ~debug:o.debug ()
  | _ -> failwith ("unknown toolchain " ^ o.cc)

let () =
  let argv = Array.to_list Sys.argv in
  let cmd, rest = match argv with _ :: c :: r -> (c, r) | _ -> prerr_string usage; exit 2 in
  if cmd = "--version" && rest = [] then (print_endline ("snakehead " ^ Version.number); exit 0);
  if cmd = "parse" then begin
    match rest with
    | [ "--dump"; file ] -> (
      try print_endline (Syntax.Dump.module_ (Syntax.Parse.module_ (Syntax.Parse.read_file file))); exit 0
      with Syntax.Diag.Error (l, msg) -> prerr_endline (Syntax.Diag.format ~file l msg); exit 1)
    | _ -> prerr_string usage; exit 2
  end;
  if cmd = "annotate" then begin
    Semantic.Const_params.off := true;
    Semantic.Typed_loops.enabled := false;
    (* snakehead annotate FILE... [--check] [--diff] [--project FILE] [--record FILE]: type inference
       over each program, and the hints it filled written into its modules; --check lists the
       files that lack hints (exit 1), --diff prints the change *)
    let check = List.mem "--check" rest and diff = List.mem "--diff" rest in
    let dynamic = List.find_map dynamic_option rest in
    let rec opts project = function
      | x :: r when dynamic_option x <> None -> opts project r
      | "--project" :: p :: r -> opts (Some p) r
      | "--record" :: f :: r -> Semantic.Infer.record_file := Some f; opts project r
      | ("--check" | "--diff") :: r -> opts project r
      | x :: _ when String.length x > 0 && x.[0] = '-' -> prerr_endline ("unknown option " ^ x); prerr_string usage; exit 2
      | f :: r -> let p, fs = opts project r in (p, f :: fs)
      | [] -> (project, []) in
    let project, files = opts None rest in
    if files = [] then (prerr_string usage; exit 2);
    try

      (* what the program is compiled as (check's): the main file's comment, then the project file *)
      let prepare (project : Semantic.Project.t) file =
        let o = parse_opts [] in
        Syntax.Threads.racy := false; Semantic.Relations.host_threads := project.host_threads;
        take_comment o ~uses:(fun about -> about = "host-threads") file;
        Syntax.Int_mode.set (match o.int_size, project.int_size with Some s, _ | None, Some s -> s | None, None -> Syntax.Int_mode.Big) in
      let changed = Driver.Annotate.run ?project ?dynamic ~prepare ~check ~diff files in
      if (check || diff) && changed > 0 then
        prerr_endline (Printf.sprintf "%d file%s would be annotated" changed (if changed = 1 then "" else "s"));
      exit (if (check || diff) && changed > 0 then 1 else 0)
    with
    | Syntax.Diag.Error (l, msg) ->
      let file = if !Syntax.Diag.file <> "" then !Syntax.Diag.file else List.hd files in
      prerr_endline (Syntax.Diag.format ~file l msg); exit 1
    | Failure msg | Sys_error msg -> prerr_endline (Syntax.Diag.format ~file:"snakehead" Syntax.Ast.no_loc msg); exit 1
  end;
  if cmd = "fmt" then begin
    (* snakehead fmt FILE... [--check] [--diff] [--no-infer]: each file formatted in place (as ruff
       format formats); --check lists the files that would change, --diff prints the change.
       --no-infer only formats, as snakehead fmt always does: snakehead annotate writes the hints (with
       the same printer, for the lines it changes). *)
    let check = List.mem "--check" rest and diff = List.mem "--diff" rest in
    let files = List.filter (fun a -> not (List.mem a [ "--check"; "--diff"; "--no-infer" ])) rest in
    (match List.find_opt (fun a -> String.length a > 0 && a.[0] = '-') files with
     | Some x -> prerr_endline ("unknown option " ^ x); prerr_string usage; exit 2
     | None -> ());
    if files = [] then (prerr_string usage; exit 2);
    let failed = ref false and changed = ref 0 in
    List.iter (fun file ->
        try
          let text = Syntax.Parse.read_file file in
          let out = Formatter.Pyfmt.format_source text in
          if out <> text then begin
            incr changed;
            if diff then print_string (Formatter.Udiff.diff ~name:file text out);
            if check then print_endline ("would reformat " ^ file)
            else if not diff then begin
              let oc = open_out_bin file in
              output_string oc out;
              close_out oc
            end
          end
        with
        | Syntax.Diag.Error (l, msg) -> prerr_endline (Syntax.Diag.format ~file l msg); failed := true
        | Formatter.Pyfmt.Lost_comment line ->
          prerr_endline (Syntax.Diag.format ~file { Syntax.Ast.no_loc with line; end_line = line }
                           "snakehead fmt found no place for this comment; the file is left as it is");
          failed := true
        | Sys_error msg -> prerr_endline (Syntax.Diag.format ~file:"snakehead" Syntax.Ast.no_loc msg); failed := true)
      files;
    if (check || diff) && !changed > 0 then
      prerr_endline (Printf.sprintf "%d file%s would be reformatted" !changed (if !changed = 1 then "" else "s"));
    exit (if !failed || ((check || diff) && !changed > 0) then 1 else 0)
  end;
  if cmd = "symbolize" then begin
    (* snakehead symbolize PROG.js [REPORT]: for a report printed where `snakehead run` did not run the
       program (node directly, a browser, a host embedding it) *)
    match rest with
    | prog :: report_file ->
      (try
         let wasm, _ = Driver.Wasm.program_files prog in
         if not (Sys.file_exists wasm) then failwith (wasm ^ ": No such file or directory");
         let report = match report_file with
           | [] -> In_channel.input_all stdin
           | [ f ] -> Syntax.Parse.read_file f
           | _ -> prerr_string usage; exit 2 in
         (match Driver.Toolchain.((emscripten ~debug:true ()).kind) with
          | Driver.Toolchain.Emscripten em -> print_string (Driver.Wasm.rewrite_report ~em ~exe:prog report)
          | _ -> ());
         exit 0
       with Failure msg | Sys_error msg -> prerr_endline (Syntax.Diag.format ~file:"snakehead" Syntax.Ast.no_loc msg); exit 1)
    | [] -> prerr_string usage; exit 2
  end;
  if cmd = "stubgen" then begin
    (* snakehead stubgen [FILE.snkstub ...] [--check] [--project FILE] [--cc clang[=PATH]] *)
    let is_stubspec path = Filename.check_suffix path ".snkstub" in
    let files = List.filter is_stubspec rest in
    let rest' = List.filter (fun a -> not (is_stubspec a) && a <> "--check") rest in
    let o = parse_opts rest' in
    let check = List.mem "--check" rest in
    try
      (* (from a project: its include directories too, where the headers its C++ includes are) *)
      let specs, include_dirs =
        if files <> [] then (List.map Semantic.Project.read_snkstub files, [])
        else
          let proj = match o.project with
            | Some p -> Semantic.Project.read p
            | None -> (match Semantic.Project.find_for (Filename.concat (Sys.getcwd ()) "x.py") with
                | Some p -> Semantic.Project.read p
                | None -> failwith "no .snkstub files given and no snakehead.build found") in
          (proj.stubs, proj.include_dirs)
      in
      let build_dir = Option.value o.out ~default:"build" in
      let t = toolchain o ~build_dir in
      exit (if Driver.Build.stubgen t ?runtime:o.runtime ~include_dirs ~build_dir ~check specs > 0 then 1 else 0)
    with
    | Syntax.Diag.Error (l, msg) -> prerr_endline (Syntax.Diag.format ~file:"(stub)" l msg); exit 1
    | Failure msg | Sys_error msg -> prerr_endline (Syntax.Diag.format ~file:"snakehead" Syntax.Ast.no_loc msg); exit 1
  end;
  if cmd = "prebuild" then begin
    match rest with
    | "--library-cpp" :: k :: "-o" :: dir :: [] ->
      (try
         (match Driver.Library_files.kind_of_name k with
          | Some k -> Driver.Shared_library.make k dir
          | None -> failwith ("--library-cpp: " ^ k ^ " is none of " ^ String.concat ", " (List.map Driver.Library_files.kind_name Driver.Library_files.kinds)));
         exit 0
       with
       | Syntax.Diag.Error (l, msg) -> prerr_endline (Syntax.Diag.format ~file:!Syntax.Diag.file l msg); exit 1
       | Failure msg | Sys_error msg -> prerr_endline (Syntax.Diag.format ~file:"snakehead" Syntax.Ast.no_loc msg); exit 1)
    | _ ->
      let unit, rest = match rest with "--unit" :: n :: rest -> (Some n, rest) | _ -> (None, rest) in
      let objects = List.mem "--objects" rest in
      let words = List.filter (fun w -> w <> "--objects") rest in
      let o = parse_opts ~tests:[] words in
      let names = Option.to_list o.file @ Option.value o.tests ~default:[] in
      (try
         if o.release = Some true then failwith "prebuild: a release build has all of its C++ from the program: --objects makes a development build's";
         (* (a program of no file, beside the project's) *)
         let here = Filename.concat (Sys.getcwd ()) "snk_prebuild.py" in
         let start = if unit <> None then begin
             Option.iter exit (Driver.Check_cache.again ());
             Driver.Check_cache.start ~prune:Driver.Build.prune_cache
           end in
         start;
         let project = Semantic.Project.load ?project:o.project here in
         let root = match project.pfile with Some f -> Filename.concat (Filename.dirname f) "snk_prebuild.py" | None -> here in
         Syntax.Diag.project.pedantic <- Some project.pedantic;
         Syntax.Diag.project.modes <- project.warnings;
         match unit with
         | Some n ->
           let failed = Driver.Prebuild.check_unit ~project ~root n in
           List.iter prerr_endline failed;
           print_endline (if failed = [] then n ^ ": ok" else Printf.sprintf "%s: %d error%s" n (List.length failed) (if List.length failed = 1 then "" else "s"));
           let code = if failed = [] then 0 else 1 in
           Driver.Check_cache.ended := Some code;
           exit code
         | None ->
           let jobs = match o.jobs with Some n -> n | None -> Driver.Jobs.default_count () in
           (* (what goes to each part: the options, not the names) *)
           let words = List.filter (fun w -> not (List.mem w names)) (without_output words) in
           exit (if Driver.Prebuild.run ~project ~root ~jobs ~objects ~out:o.out ~words names > 0 then 1 else 0)
       with
       | Syntax.Diag.Error (l, msg) -> prerr_endline (Syntax.Diag.format ~file:!Syntax.Diag.file l msg); exit 1
       | Failure msg | Sys_error msg -> prerr_endline (Syntax.Diag.format ~file:"snakehead" Syntax.Ast.no_loc msg); exit 1)
  end;
  if cmd = "repl" then begin
    (* the options end where the file is: what is after it is the program's (python -i FILE ARGS) *)
    let rec split options = function
      | "-i" :: rest -> split options rest
      | ("--device" | "--project" | "--runtime" | "--gc" as o) :: v :: rest -> split (v :: o :: options) rest
      | o :: rest when String.starts_with ~prefix:"-" o && o <> "--" -> split (o :: options) rest
      | "--" :: rest | rest -> (List.rev options, rest) in
    let options, program = split [] rest in
    let o = parse_opts options in
    try
      (match program with
       | f :: _ when not (Sys.file_exists f) || Sys.is_directory f -> failwith ("can't open file '" ^ f ^ "'")
       | _ -> ());
      (match List.find_opt (fun ((g : Syntax.Options.t), _) -> g.scope = Of_module && g.name <> "dynamic") o.given with
       | Some (g, v) -> failwith (Printf.sprintf "--%s: the REPL gives no warnings; `snakehead check --%s FILE` does" (Syntax.Options.shown g.name v) (Syntax.Options.shown g.name v))
       | None -> ());
      let near = match program with f :: _ -> f | [] -> Filename.concat (Sys.getcwd ()) "repl.py" in
      (* (the collector of a machine that --device names is its own) *)
      (match program with f :: _ -> take_comment o ~uses:(fun about -> about = "gc" && o.device = None || about = "libs") f | [] -> ());
      let project = Semantic.Project.load ?project:o.project near in
      (match o.int_size, project.int_size with
       | (Some (Native | Bits _), _ | None, Some (Native | Bits _)) -> failwith vm_without_bigint
       | _ -> ());
      if o.gc = Some "incremental" && o.device <> None then
        failwith "--gc incremental: --device names a machine that has its VM already, a board's with the mini collector: the incremental one needs more memory than a board has";
      let project = if o.device <> None then project else Vm_cmd.with_gc ?runtime:o.runtime ~gc:o.gc project in
      Vm_cmd.repl ~project ?runtime:o.runtime ~device:o.device ~dynamic:(not o.typed_repl) ~program ()
    with
    | Syntax.Diag.Error (l, msg) -> prerr_endline (Syntax.Diag.format ~file:(match program with f :: _ -> f | [] -> "repl") l msg); exit 1
    | Failure msg | Sys_error msg -> prerr_endline (Syntax.Diag.format ~file:"snakehead" Syntax.Ast.no_loc msg); exit 1
  end;
  let native = cmd = "test" && List.mem "--native" rest in
  let test_options, test_rest = if cmd = "test" then test_words rest else (no_test_options, rest) in
  let o = if cmd = "test" then parse_opts ~tests:[] test_rest else parse_opts rest in
  (* (a VM image runs on any system) *)
  if cmd <> "vm" then
    Syntax.Implicit_import.target :=
      (if o.cc = "wasm" || o.cc = "emscripten" then Some "WebAssembly" else if Sys.win32 then Some "Windows" else None);
  let file = match o.file with Some f -> f | None -> prerr_string usage; exit 2 in
  if !Syntax.Timing.enabled && cmd <> "build" && cmd <> "run" then begin
    prerr_endline ("snakehead " ^ cmd ^ ": --timings times a build: use it with build or run");
    exit 2
  end;
  if !Driver.Tree_dump.path <> None && cmd <> "cpp" then begin
    prerr_endline ("snakehead " ^ cmd ^ ": --dump-cpp-tree is for snakehead cpp");
    exit 2
  end;
  if o.kind <> None && cmd <> "build" && cmd <> "run" then begin
    prerr_endline ("snakehead " ^ cmd ^ ": --kind is the form of a build: use it with build or run");
    exit 2
  end;
  if o.pack <> None && cmd <> "build" then begin
    prerr_endline ("snakehead " ^ cmd ^ ": --pack is of a program to distribute: use it with build");
    exit 2
  end;
  if o.shvm <> None && cmd <> "build" && cmd <> "run" then begin
    prerr_endline ("snakehead " ^ cmd ^ ": --shvm is the VM a bundle is made of: use it with build or run");
    exit 2
  end;
  if o.shipping && cmd <> "build" && cmd <> "run" then begin
    prerr_endline ("snakehead " ^ cmd ^ ": --shipping is an option of a build: use it with build or run");
    exit 2
  end;
  if o.pgo && cmd <> "build" then begin
    prerr_endline ("snakehead " ^ cmd ^ ": --pgo runs the program to build it better: snakehead build --pgo FILE [-- ARGS]");
    exit 2
  end;
  if o.from_hir && not (List.mem cmd [ "cpp"; "vm"; "hir" ]) then begin
    prerr_endline ("snakehead " ^ cmd ^ ": --from-hir reads a program for cpp, vm or hir");
    exit 2
  end;
  if o.vm_module && (cmd <> "vm" || o.vm_run || o.from_hir) then begin
    prerr_endline "--module compiles a module for a program to load: snakehead vm --module FILE [-o PATH]";
    exit 2
  end;
  if o.vm_against <> None && not o.vm_module then begin
    prerr_endline "--against is of a module for a program to load: snakehead vm --module FILE --against APP.exports";
    exit 2
  end;
  if o.from_hir && o.int_size <> None then begin
    prerr_endline "--int and --no-bigint are of a program's check: its HIR says what int is";
    exit 2
  end;
  if o.from_hir && o.dynamic <> None then begin
    prerr_endline "--dynamic is of a program's check: its HIR says which modules are dynamic code";
    exit 2
  end;
  if o.analyse && not (cmd = "hir" && o.from_hir) then begin
    prerr_endline "--analyse goes with hir --from-hir (a program just checked is analysed)";
    exit 2
  end;
  (* (not where it writes a file, or asks a CPython that may be another next time) *)
  if cmd = "check" && not o.ast_compare && o.write_record = None && !Semantic.Certificates.file = None then begin
    Option.iter exit (Driver.Check_cache.again ());
    Driver.Check_cache.start ~prune:Driver.Build.prune_cache
  end;
  try
    (* a program read from its HIR: its source's name stands for FILE from here on *)
    let program, file =
      if not o.from_hir then (None, file)
      else
        let json = Syntax.Parse.read_file file in
        let source, p = try Hirjson.Read.of_string json with Failure m -> failwith (file ^ ": " ^ m) in
        if cmd <> "hir" || o.analyse then Hirjson.Read.analyse p
        else Semantic.Relations.program p ~text:Semantic.Ranges.source_text;   (* the ranges, which the writer asks, read them *)
        (Some p, source) in
    let builds = cmd = "build" || cmd = "run" in
    if program = None then
      take_comment o file ~uses:(function
          | "kind" -> builds && not (match o.cc_given with Some c -> Kinds.emscripten c | None -> false)
          | "gc" -> builds || o.vm_run || cmd = "test"
          | _ -> true);
    let project = Semantic.Project.load ?project:o.project file in
    let project = match o.dynamic with Some d -> { project with dynamic = d } | None -> project in
    let project = match o.open_exports with Some d -> { project with open_exports = d } | None -> project in
    Syntax.Diag.project.pedantic <- Some project.pedantic;
    Syntax.Diag.project.modes <- project.warnings;
    if program = None then begin
      if project.host_threads then Semantic.Relations.host_threads := true;
      if !Driver.Toolchain.hash_seed = None then Driver.Toolchain.hash_seed := project.hash_seed;
      match o.int_size, project.int_size with
      | Some s, _ | None, Some s -> Syntax.Int_mode.set s
      | None, None -> Syntax.Int_mode.set Syntax.Int_mode.Big
    end;
    let small = Option.value o.small ~default:project.small in
    let inline = (Option.value o.release ~default:false || o.pgo || project.release || cmd = "test") && not small && not (List.mem o.cc [ "wasm"; "emscripten" ] || o.kind = Some "wasm") in
    Opt.configure ~inline ~small ~command:o.no_opt ~project:project.opt;
    Lowering.Quick.enabled := Opt.quick_loops ();
    Semantic.Quiet.on := Opt.branches ();
    let libs = Option.value (Option.bind (match o.libs with Some _ -> o.libs | None -> project.libs) Driver.Native.mode_of) ~default:Driver.Native.Auto in
    if cmd = "vm" || (cmd = "check" && not (o.effects || o.checks || o.relations || o.ranges || o.escapes || o.opts || !Semantic.Certificates.file <> None)) then
      Semantic.Relations.standard := false;
    match cmd with
    | "check" ->
      (* every restriction is decided before the lowering (Semantic.Restrictions): check does
         not lower *)
      (* (what `snakehead build` would know: Thread_vars.find_alone, Thread_types) *)
      if o.opts then begin
        Syntax.Threads.whole := not (Semantic.Project.has_host project);
        Syntax.Threads.host_keeps := Semantic.Project.host_keeps project
      end;
      Semantic.Value_classes.enabled := o.values;
      (* (the certificates are those of what is built) *)
      if !Semantic.Certificates.file = None then Semantic.Typed_loops.enabled := false;
      let p = Semantic.Front.load_program ~project file in
      let several = List.length p.modules > 1 in
      (match !Semantic.Infer.last with
       | Some r ->
         let r = Semantic.Infer.with_own_names r in
         if o.show_inferred then List.iter print_endline (Semantic.Infer.report r);
         Option.iter (fun f -> Semantic.Infer.Record.write f (Semantic.Infer.record_of r)) o.write_record;
         if o.emit_annotated then
           (match List.rev r.units with
            | u :: _ -> set_binary_mode_out stdout true; print_string (Semantic.Infer.annotated_source r u)
            | [] -> ())
       | None -> ());
      if o.show_inferred then List.iter print_endline (Semantic.Anys_report.lines p @ Option.to_list (Syntax.Check_counts.unsettled_text ()));
      if o.emit_annotated then (Driver.Check_cache.ended := Some 0; exit 0);
      (* a program of several modules: each module's lines under its name *)
      if o.values then List.iter print_endline (Semantic.Value_classes.lines ());
      if o.effects then
        List.iter (fun (m : Hir.module_) ->
            if several then print_endline ("[" ^ m.file ^ "]");
            List.iter print_endline (Semantic.Effects.report m)) p.modules;
      if o.checks then
        List.iter (fun (m : Hir.module_) ->
            if several then print_endline ("[" ^ m.file ^ "]");
            List.iter print_endline (Lowering.Analysis.checks_report m)) p.modules;
      if o.relations then
        List.iter (fun (m : Hir.module_) ->
            if several then print_endline ("[" ^ m.file ^ "]");
            List.iter print_endline (Semantic.Relations.report m)) p.modules;
      if o.ranges then
        List.iter (fun (m : Hir.module_) ->
            if several then print_endline ("[" ^ m.file ^ "]");
            List.iter print_endline (Semantic.Ranges.report m)) p.modules;
      if o.escapes then
        print_string (String.concat "" (List.map (fun l -> l ^ "\n")
          (Semantic.Escape.report (List.map (fun (m : Hir.module_) -> (m.mod_name, if m == p.root then Filename.basename file else m.file)) p.modules))));
      if o.opts then begin
        List.iter print_endline (Semantic.Thread_vars.report () @ Semantic.Thread_types.report ());
        (* after the other reports, which are of the program as written *)
        let met = Opt.run p in
        List.iter (fun (m : Hir.module_) ->
            match Opt.lines (Option.value (List.assoc_opt m.mod_name met) ~default:[]) with
            | [] -> ()
            | ls -> if several then print_endline ("[" ^ m.file ^ "]"); List.iter print_endline ls) p.modules
      end;
      Option.iter (fun f ->
          (* of the code that is compiled: after the rewrites of the HIR, and with every int's range asked *)
          if not o.opts then ignore (Opt.run p);
          List.iter (fun m -> ignore (Semantic.Ranges.report m)) p.modules;
          Semantic.Certificates.write f ~answers:(Semantic.Relations.relied_on ()) (List.map (fun (m : Hir.module_) -> (m.mod_name, m.file)) p.modules))
        !Semantic.Certificates.file;
      (* every module's file *)
      (if o.ast_compare then
         let root = Filename.dirname (Driver.Build.find_runtime ?runtime:o.runtime ()) in
         (* (but a module made here, which is in no file: Enum_twins) *)
         let made = Hashtbl.fold (fun _ (path, _) acc -> path :: acc) Semantic.Enum_twins.made [] in
         let files = List.filter (fun f -> not (List.mem f made)) (List.map (fun (m : Hir.module_) -> Hashtbl.find Hir.mod_files m.mod_name) p.modules) in
         let note why = prerr_endline ("note: not compared with CPython's ast (" ^ why ^ ")") in
         (* CPython's dumps of every file, from one process *)
         match Driver.Astcheck.cpython_dumps ~root files with
         | Error why -> note why
         | Ok dumps ->
           let rec go = function
             | [] -> ()
             | (f, expected) :: rest -> (
               match Driver.Astcheck.compare_file ~expected f with
               | Driver.Astcheck.Same -> go rest
               | Driver.Astcheck.Different d -> prerr_endline (f ^ ": the tree differs from CPython's ast\n  " ^ d); exit 1
               | Driver.Astcheck.Unavailable why -> note why)
           in
           go (List.combine files dumps));
      if o.show_options then show_options o ~project file p;
      print_endline (file ^ ": ok");
      Driver.Check_cache.ended := Some 0
    | "vm" ->
      (* (a module's image is one for every size of int: the program's that loads it. The library's has the modules that fit that) *)
      if o.vm_module then begin
        Syntax.Options.of_loaded := true;
        Semantic.Given_std.for_fixed := not !Syntax.Int_mode.bigint;
        Syntax.Int_mode.set Syntax.Int_mode.Big
      end;
      if not !Syntax.Int_mode.bigint then failwith vm_without_bigint;
      if o.gc <> None && not o.vm_run then
        failwith "--gc is of the VM that runs the program, not of its image: give it with --run";
      (* (what Driver.Standard runs) *)
      if o.vm_module && file = Driver.Standard.name then Vm_cmd.vm_standard ~out:(Option.get o.out) else
      if o.vm_module then Vm_cmd.vm_module ~project ~for_tests:o.vm_for_tests ~against:o.vm_against ~out:o.out file else
      let project = if o.vm_run then Vm_cmd.with_gc ?runtime:o.runtime ~gc:o.gc project else project in
      Vm_cmd.vm ?program ~project ?runtime:o.runtime ~libs ~out:o.out ~uses:o.vm_uses ~run:o.vm_run ~args:o.args file
    | "hir" ->
      let p = match program with
        | Some p -> p
        | None ->
          let p = Semantic.Front.load_program ~project file in
          Driver.Build.check_cycle_reads ();
          p in
      let json = Hirjson.Write.to_string ~source:file p in
      (match o.out with
       | Some out -> Out_channel.with_open_bin out (fun oc -> output_string oc json)
       | None -> set_binary_mode_out stdout true; print_string json)
    | "cpp" ->
      let modules = Option.value o.modules ~default:project.modules in
      Semantic.Value_classes.enabled := o.values;
      let share = Driver.Build.library_setting () = Some "1" && program = None && Driver.Build.may_share ~modules project in
      let g = try (if share then Driver.Build.generate_shared ~explain:o.explain ~file else fun make -> make ()) (fun () -> Driver.Build.generate ?program ~project ~modules file)
        with Driver.Build.Runtime_header_host why ->
          failwith (why ^ ": the module form imports the runtime as a module, so it needs the header form (build falls back to it)") in
      let cppms, main_cpp, register_cpp, smap, spis = Driver.Build.write_generated (Option.value o.out ~default:".") g in
      (* (for a build of the C++ by other means, runtime/mcu/build.py: what the project file asks for) *)
      if Option.value o.small ~default:project.small then
        Option.iter (fun f -> Out_channel.with_open_gen [ Open_append; Open_binary ] 0o644 f (fun oc ->
            output_string oc "\n// size: small\n")) main_cpp;
      List.iter print_endline (List.map snd cppms @ Option.to_list main_cpp @ Option.to_list register_cpp @ [ smap ] @ spis)
    | "build" | "run" ->
      let build_dir = Option.value o.out ~default:"build" in
      let kinds = Kinds.of_options ~kind:o.kind ~cc:o.cc_given ~cpp_options:o.cpp_options project in
      if List.exists (fun (g, _) -> g = Option.get (Syntax.Options.find "gc")) o.given && cmd = "build" && kinds = [ "bytecode" ] then
        failwith "--gc is of the VM that runs the program, not of its image: --kind=bytecode makes an image alone";
      if List.exists (fun k -> not (Kinds.on_vm k)) kinds then compile_with_gc o;
      let project = if List.mem "bundle" kinds || (cmd = "run" && List.mem "bytecode" kinds) then Vm_cmd.with_gc ?runtime:o.runtime ?given:o.shvm ~gc:o.gc project else project in
      if cmd = "run" && List.length kinds > 1 then
        failwith ("run takes one kind, not " ^ String.concat "," kinds ^ ": choose one with --kind");
      let packs = if cmd = "run" then [ "file" ] else Kinds.packs_of_options ~pack:o.pack ~kinds project in
      let modules = Option.value o.modules ~default:project.modules in
      (* (what goes to another machine has its C libraries in it, unless --libs says otherwise) *)
      let libs_to_ship = if o.libs = None && project.libs = None then Driver.Native.Static else libs in
      (* a program built to be moved finds its files beside itself; one run here, or a dev build, by
         the source's path (Syntax.Place) *)
      let release = Option.value o.release ~default:(o.pgo || project.release) in
      if o.pgo && kinds <> [ "native" ] then failwith "--pgo is of a program compiled to C++ for this machine: --kind=native alone";
      let place kind =
        Syntax.Place.moved := cmd = "build" && (Kinds.on_vm kind || release || packs <> [ "file" ]) in
      let laid out = if !Syntax.Place.moved then Driver.Build.lay_data ~project (Filename.dirname out); out in
      let compiled kind =
        place kind;
        (* (an .AppImage is for systems whose C++ library is another, or missing) *)
        let static_cxx = project.static_cxx || (kind = "native" && List.mem "appimage" packs) in
        let t = toolchain ~release:(o.pgo || project.release) ~small:project.small ~static_cxx ~separate_methods:project.separate_methods ?cpu:project.cpu (if kind = "wasm" then { o with cc = "wasm" } else o) ~build_dir in
        let build t = laid (Driver.Build.build t ~project ?runtime:o.runtime ~explain:o.explain ~modules ~shipping:o.shipping ~libs:(if packs = [ "file" ] then libs else libs_to_ship) ?jobs:o.jobs ~build_dir file) in
        let exe = if o.pgo then Driver.Build.with_profile t ~build_dir ~args:o.args build else build t in
        (exe, fun () -> match t.kind with
          | Driver.Toolchain.Emscripten em -> Driver.Wasm.run ~em exe o.args
          | _ -> Driver.Toolchain.run ~program:true exe o.args) in
      if o.shvm <> None && not (List.mem "bundle" kinds) then
        failwith ("--shvm is the VM a bundle is made of: --kind=" ^ String.concat "," kinds ^ " makes none");
      if List.length kinds > 1 || o.pgo then Syntax.Diag.once_a_build ();
      (* the image first, which is checked before any kind writes a file *)
      let image = Option.map (fun kind -> place kind; Kinds.image ~kind ~project file) (List.find_opt Kinds.on_vm kinds) in
      let loading = Vmgen.loads_modules () in
      (* (of the program as the image has it: a compiled kind loads it again) *)
      let needs = List.map (fun (l : Driver.Native.t) -> l.name) (Driver.Native.needed ()) in
      let built = List.map (fun kind ->
          match kind with
          | "bytecode" ->
            place kind;
            let out = laid (Kinds.write_bytecode ?runtime:o.runtime ~project ~build_dir file (Option.get image)) in
            (out, fun () -> Driver.Toolchain.run ~program:true (Vm_cmd.shvm ?runtime:o.runtime ~libs ~project ~loading ()) (out :: o.args))
          | "bundle" ->
            let shvm = Vm_cmd.shvm_to_ship ?runtime:o.runtime ?given:o.shvm ~loading ~libs:libs_to_ship ~project () in
            place kind;
            let out = laid (Kinds.write_bundle ?runtime:o.runtime ~needs ~project ~build_dir ~shvm file (Option.get image)) in
            (out, fun () -> Driver.Toolchain.run ~program:true out o.args)
          | _ -> compiled kind) kinds in
      if cmd = "build" then
        List.iter2 (fun kind (out, _) ->
            List.iter print_endline (Kinds.packed ?runtime:o.runtime ~project ~build_dir ~packs ~kind file out)) kinds built
      else exit ((snd (List.hd built)) ())
    | "test" ->
      if o.args <> [] then failwith "test: a test takes no arguments (after --)";
      let build_dir = Filename.concat (Option.value o.out ~default:"build") "test" in
      let t = try Driver.Tests.prepare ~project ~given:(Option.value o.tests ~default:[]) file
        with Driver.Tests.No_tests (status, why) -> prerr_endline ("snakehead test: " ^ why); exit status in
      Syntax.Place.moved := false;
      if native then begin
        compile_with_gc o;
        let release = Option.value o.release ~default:true in
        (* (what was built before without `re` is built again: said, as a change of a test does not build else) *)
        let with_re = Filename.concat build_dir "with-re" in
        if t.regexps && not (Sys.file_exists with_re) then begin
          if Sys.file_exists (Filename.concat build_dir "plan.txt") then
            prerr_endline "note: a test file imports pytest now, so the program that runs the tests is built again, once, with `re` for pytest.raises(match=)";
          Driver.Toolchain.mkdir_p build_dir;
          Out_channel.with_open_bin with_re ignore
        end;
        let tc = toolchain ~release:true ~small:project.small ~static_cxx:project.static_cxx ~separate_methods:project.separate_methods ?cpu:project.cpu o ~build_dir in
        (match tc.kind with Driver.Toolchain.Emscripten _ -> failwith "test --native runs the program here: not with --cc wasm" | _ -> ());
        let exe = Driver.Build.build tc ~project:t.project ?runtime:o.runtime ~explain:o.explain ~modules:false ~libs ?jobs:o.jobs ~build_dir t.source in
        Test_cmd.run ~t ~dir:build_dir ~each:(List.mem "--each-file" rest) ~options:test_options (exe, [])
          ~note:(Some (Printf.sprintf "note: tested: the C++ of a %s build made for tests. It keeps functions that the shipped program may leave out, and holds by reference classes that that one may hold by value (docs/usage.md, \"Tests\")"
                         (if release then "release" else "dev")))
      end
      else begin
        if o.release <> None then failwith "--release and --dev are of compiled C++: give them with test --native";
        let project = Vm_cmd.with_gc ?runtime:o.runtime ~gc:o.gc t.project in
        let image = Kinds.image ~kind:"bytecode" ~project t.source in
        let out = Kinds.write_bytecode ?runtime:o.runtime ~project ~build_dir t.source image in
        let shvm = Vm_cmd.shvm ?runtime:o.runtime ~libs ~project ~loading:true ~building:(fun () -> prerr_endline "note: building the register VM with runtime/vm/build.py, once") () in
        Test_cmd.run ~t ~dir:build_dir ~each:(List.mem "--each-file" rest) ~options:test_options (shvm, [ out ]) ~note:None
      end
    | _ -> prerr_string usage; exit 2
  with
  | Syntax.Diag.Error (l, msg) ->
    (* in a program of several modules, the error's own module *)
    let file = if !Syntax.Diag.file <> "" then !Syntax.Diag.file else file in
    (* an import of a module Snakehead does not support: the error that names what to use *)
    let l, msg = Semantic.Stdmods.explain ~file l msg in
    prerr_endline (Syntax.Diag.format ~file l msg); Driver.Check_cache.ended := Some 1; exit 1
  | Failure msg | Sys_error msg -> prerr_endline (Syntax.Diag.format ~file:"snakehead" Syntax.Ast.no_loc msg); exit 1
