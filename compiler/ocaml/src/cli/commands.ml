(* SPDX-License-Identifier: MIT *)
(* The commands: what each does, which options it takes, and what `snakehead --help` and `snakehead COMMAND --help` print.
   What an option is called and which values it has is Syntax.Options'. *)
module O = Syntax.Options

type command = {
  name : string;
  args : string;
  summary : string;  (* a line of the list of commands *)
  about : string;  (* what --help says of it: lines that end in a newline *)
  takes : string list;  (* its options, those of [source_options] aside *)
  sources : bool;  (* whether it takes these: all that the comment at a file's top may say *)
}

(* What the comment at a file's top may say of a program, but for the form that `build` gives it *)
let form = [ "vm"; "native"; "standalone"; "target"; "lib" ]
let source_options =
  List.filter_map (fun (o : O.t) -> match o.scope with
      | (O.Of_module | O.Meaning | O.Build) when not (List.mem o.name form) -> Some o.name
      | _ -> None) O.table

(* How C++ is compiled, for the commands that do *)
let compiling = [ "cc"; "profile"; "release"; "dev"; "size"; "cpu"; "debug"; "debug-checks"; "jobs"; "explain"; "build-dir" ]
let reading = [ "bin"; "project"; "config"; "runtime"; "record"; "no-opt"; "no-relations" ]

let table = [
  { name = "run"; args = "FILE [-- ARGS]"; summary = "run a program, on the VM or with --native compiled to C++"; sources = true;
    about = "The program runs on Snakehead's register VM, which starts at once and needs no C++ compiler.\n\
             With --native it is compiled to C++ first: give --release too where speed is measured.\n\
             What the VM cannot run is an error that says so; it is never compiled to C++ unasked.\n";
    takes = [ "vm"; "native"; "target"; "shvm"; "pgo-generate"; "no-interrupt-checks"; "timings"; "from-hir" ] @ compiling @ reading };
  { name = "build"; args = "FILE"; summary = "compile a program to an executable, or to another form"; sources = true;
    about = "Prints where the result is: in DIR/<compiler>-<system>-<profile>/ (--build-dir DIR, default build), or\n\
             where -o says. Without --vm or --target=wasm it is an executable compiled from C++.\n\
             A second build compiles only what changed. `build --pgo FILE -- ARGS` runs the program with ARGS.\n";
    takes = [ "o"; "vm"; "native"; "standalone"; "target"; "lib"; "pack"; "pgo"; "bolt"; "pgo-generate"; "shvm"; "no-interrupt-checks"; "timings"; "from-hir"; "uses"; "host-glue"; "for-tests"; "against" ] @ compiling @ reading };
  { name = "check"; args = "FILE"; summary = "report what would not compile; build nothing"; sources = true;
    about = "A program that has not changed since its last check is not checked again: what was said is said again.\n";
    takes = [ "report"; "target"; "native-bits"; "certificates"; "write-record"; "emit-annotated"; "ast-compare"; "no-ast-compare" ] @ reading };
  { name = "test"; args = "FILE [TESTS...]"; summary = "run a program's tests, on the VM or with --native against its C++"; sources = true;
    about = "TESTS are the functions test* of the files test_*.py and *_test.py: those named (a file, a directory, or\n\
             FILE.py::NAME), or all beside FILE and below. Tests run on the VM; with --native they test the program\n\
             compiled to C++, by default with --release, as it is shipped (--dev builds faster).\n\
             One process runs all the files, as with pytest.\n";
    takes = [ "vm"; "native"; "k"; "x"; "each-file"; "continue-on-collection-errors"; "shvm" ] @ compiling @ reading };
  { name = "repl"; args = "[FILE [-- ARGS]]"; summary = "the prompt, after FILE has run if one is given"; sources = false;
    about = "Each chunk typed is compiled here and runs on the VM. %reload MODULE loads a changed module again.\n\
             What is typed is dynamic code (names without a hint take anything), or with --typed a typed module.\n";
    takes = [ "typed"; "device"; "shvm"; "gc"; "c-libs"; "int"; "dynamic"; "pedantic" ] @ reading
            @ List.map (fun (k : Syntax.Diag.kind) -> k.name ^ "-warnings") Syntax.Diag.kinds };
  { name = "fmt"; args = "FILE..."; summary = "format files in place, as ruff format does"; sources = false;
    about = "--check and --diff change nothing, and exit with 1 where a file would change.\n";
    takes = [ "check"; "diff" ] };
  { name = "annotate"; args = "FILE..."; summary = "write the inferred type hints into the source"; sources = false;
    about = "The record of the hints written is snakehead.hints beside the project file.\n\
             --check and --diff change nothing, and exit with 1 where a file lacks hints.\n";
    takes = [ "check"; "diff"; "dynamic"; "project"; "config"; "record" ] };
  { name = "stubgen"; args = "[FILE.snkstub ...]"; summary = "write the stubs (.pyi) of a C++ host's API"; sources = false;
    about = "Without files: those of stubs in [host] of snakehead.toml. --check writes nothing, and exits with 1 where a\n\
             stub is out of date.\n";
    takes = [ "check"; "project"; "config"; "runtime"; "cc"; "build-dir" ] };
  { name = "symbolize"; args = "PROG.js [REPORT]"; summary = "name the lines in an error report of a WebAssembly build"; sources = false;
    about = "REPORT is a file, or the standard input: a report printed where `snakehead run` did not run the program.\n"; takes = [] };
  { name = "merge-pgo"; args = "FILE..."; summary = "join the PGO data of several runs into one file"; sources = false;
    about = "FILEs are what `snakehead run --pgo-generate=PATH` wrote, or what shvm wrote with SNAKEHEAD_PGO_GENERATE=PATH\n\
             in its environment (PATH.PID) and the tables beside the images (build --vm --pgo-generate: IMAGE.places).\n\
             To -o PATH, or the standard output. It is text, for you to read: the compiler does not use it yet.\n";
    takes = [ "o" ] };
  { name = "prebuild"; args = "[NAME...]"; summary = "make beforehand what the first runs, builds and checks would make"; sources = false;
    about = "For the image of a CI, an installer or a new checkout: the VM that run, test and repl use, the standard\n\
             library for the modules that programs load, and its C++ that development builds share. Then it checks\n\
             the packages and modules NAME whole, each of their functions, called or not: without a name all on\n\
             the project's paths.\n\
             With names it does that and the library's C++ alone. It exits with 1 where one of them has errors.\n";
    takes = [ "o"; "objects"; "gc"; "cc"; "debug"; "debug-checks"; "jobs"; "library-cpp"; "unit"; "pedantic" ] @ reading
            @ List.map (fun (k : Syntax.Diag.kind) -> k.name ^ "-warnings") Syntax.Diag.kinds };
  { name = "emit"; args = "cpp|hir|ast FILE"; summary = "write what the compiler makes on the way: C++, HIR, syntax tree"; sources = true;
    about = "cpp: the C++, the entry point and the source map, into the directory -o DIR (default .).\n\
             hir: the checked program as JSON (docs/design/hir-json.md), to -o PATH or the standard output.\n\
             ast: the normalised syntax tree, to the standard output; it takes no options.\n";
    takes = [ "o"; "size"; "target"; "explain"; "value-classes"; "native-bits"; "dump-cpp-tree"; "from-hir"; "analyse" ] @ reading };
]

let find name = List.find_opt (fun c -> c.name = name) table

let accepts c option = List.mem option c.takes || (c.sources && List.mem option source_options)

(* The commands that take an option, for the error of one that does not *)
let of_option option = List.filter_map (fun c -> if accepts c option then Some c.name else None) table

(* Commands that are gone, and what does the same now *)
let renamed = [
  ("vm", "snakehead run FILE runs a program on the VM, build --vm FILE makes its image, and build --lib --vm FILE a module that programs load");
  ("cpp", "write snakehead emit cpp FILE"); ("hir", "write snakehead emit hir FILE"); ("parse", "write snakehead emit ast FILE");
]

(* -- help ------------------------------------------------------------------------------- *)

(* What --help says of the options, in this order: as it is written, and what it does *)
let options = [
  ("vm", "--vm", "run, test: on the register VM, as they do without it\nbuild: an image for the register VM (FILE.shbc, for shvm)");
  ("native", "--native", "compiled to C++, for this machine; what build does without --vm");
  ("standalone", "--standalone", "with --vm: one executable file of the VM and the image");
  ("target", "--target=wasm", "compiled to C++ for WebAssembly (Emscripten; run by node)");
  ("lib", "--lib", "FILE is a module, or a package's directory, that programs load while they run:\nlibNAME.so, beside it (Linux); with --vm: NAME.shbc");
  ("against", "--against APP.exports", "with --lib --vm: an error where the module asks the program for a name it does\nnot give, or calls it with other arguments (build --vm writes the file)");
  ("pack", "--pack=file|appimage|app", "what an executable is packed in: nothing (file), an .AppImage for Linux, an\n.app for macOS; several with commas");
  ("o", "-o PATH", "where the result goes: a file, or a directory that is there or ends in /");
  ("report", "--report=NAME[,NAME]", "print also:\n\
     effects    what each function may raise, and where it may allocate\n\
     ranges     the range of each int, and how it is held\n\
     values     which classes are held by value, and why others are not\n\
     rewrites   what the compiler rewrites before it writes code\n\
     escapes    where each object lives\n\
     bounds     the list indexes that keep their check, and why\n\
     relations  each proof about an index, a divisor or a shift\n\
     types      the types that inference found\n\
     options    each option that is not the default, and where it is from");
  ("profile", "--profile NAME", "how it is optimised: dev (the default), release, test, or a\n[profile.NAME] of the project file");
  ("release", "--release", "--profile release, optimised: for what is shipped, and for measuring time");
  ("dev", "--dev", "--profile dev, quick to build: the default, but for test --native");
  ("size", "--size=small|normal", "small: a release for size before speed");
  ("cpu", "--cpu NAME", "a release that uses all instructions of this processor (x86-64-v3, native);\nbaseline: any of the target's, the default");
  ("pgo", "--pgo", "a release optimised by a run of the program with the arguments after --");
  ("bolt", "--bolt", "--pgo, and the code laid out by a second run (Linux: LLVM's BOLT)");
  ("pgo-generate", "--pgo-generate[=PATH]", "run: also write to PATH what types came to each place of the source, on\nthe VM; for you to read: the compiler does not use it yet\nbuild --vm: also write IMAGE.places, which snakehead merge-pgo needs");
  ("cc", "--cc NAME[=PATH]", "the C++ compiler: clang (the default), gcc or msvc");
  ("static-cxx", "--static-cxx", "link the C++ standard library into the program");
  ("separate-methods", "--separate-methods", "a release without link-time optimisation compiles each method once: faster\nto build");
  ("c-libs", "--c-libs=MODE", "the C libraries of standard modules (zlib): auto (the system's, else from\nsource; the default), system, static or source");
  ("cxx-modules", "--cxx-modules[=off]", "write C++20 modules, not headers and sources");
  ("gc", "--gc mini|incremental|generational|default", "the collector; generational: of a program compiled to C++ (docs/memory.md)");
  ("debug", "--debug=full|lines|none", "the debug information of the C++: all, the lines alone, or none;\nthe default is full, but lines for a release");

  ("debug-checks", "--debug-checks", "the runtime's checks in a release too");
  ("no-interrupt-checks", "--no-interrupt-checks", "under a host: a running script cannot be interrupted, for what is shipped");
  ("shvm", "--shvm PATH", "the VM to use, which may be another system's for --standalone; default\nSNAKEHEAD_SHVM, or one built once");
  ("device", "--device CMD", "the machine that runs what is typed: a command that speaks shvm --repl's\nprotocol");
  ("typed", "--typed", "what is typed is checked as a typed module");
  ("k", "-k EXPR", "the tests whose names match (\"cart and not slow\")");
  ("x", "-x", "stop at the first failure");
  ("each-file", "--each-file", "a process for each test file");
  ("continue-on-collection-errors", "--continue-on-collection-errors", "run the other files' tests where one raises as it is imported");
  ("check", "--check", "change nothing; list the files that would change");
  ("diff", "--diff", "change nothing; print the change");
  ("int", "--int big|native|64|32", "the size of int: Python's (big, the default), or so many bits that wrap;\nnative is the target's. Compiled C++ only");
  ("threads", "--threads=racy", "no locks: for a program that synchronises its threads itself");
  ("hash-seed", "--hash-seed N", "the seed of the hashes, 0 to 4294967295, for sets in one order");
  ("dynamic", "--dynamic[=NAME,...]", "the program's modules, or those named, are dynamic code");
  ("open-exports", "--open-exports[=NAME,...]", "what loaded modules put in the containers of the registered modules is not\nheld to their hints");
  ("pedantic", "--pedantic[=off]", "code that is likely broken is an error");
  ("cpython-diff-warnings", "--TAG-warnings=error|warn|off", "one kind of warning: " ^ String.concat ", " (List.filteri (fun i _ -> i < 3) Syntax.Diag.tag_names)
      ^ ",\n" ^ String.concat ", " (List.filteri (fun i _ -> i >= 3) Syntax.Diag.tag_names));
  ("explain", "--explain", "print each file compiled again");
  ("timings", "--timings", "print the seconds of each stage; <program>.timings.json has the parts");
  ("objects", "--objects", "compile the library's C++ too, for --cc's compiler");
  ("jobs", "-j N, --jobs N", "compiles at a time (default SNAKEHEAD_JOBS, or the number of cores)");
  ("build-dir", "--build-dir DIR", "where compiled files are kept between builds (default build)");
  ("bin", "--bin NAME", "the program that [bin.NAME] of the project file names, for FILE");
  ("config", "--config KEY=VALUE", "a setting of the project file for this once, as in TOML: build.int=64,\n'build.gc=\"mini\"'");
  ("project", "--project FILE", "the project file (default: snakehead.toml, or a pyproject.toml with\n[tool.snakehead], found upward from FILE)");
  ("runtime", "--runtime DIR", "the snakehead runtime (default: found from the executable)");
]

(* -X's: for work on the compiler and its tests *)
let internal = [
  ("from-hir", "FILE is a program's HIR as JSON (snakehead emit hir), not its source");
  ("analyse", "emit hir, with from-hir: write it after the analyses");
  ("value-classes", "emit cpp: hold classes by value as build does");
  ("dump-cpp-tree=FILE", "emit cpp: also the C++ trees before they are printed, as JSON");
  ("native-bits=32", "check, emit cpp: the bits of --int native, from a board's build");
  ("host-glue", "build --vm: of a host's program, also the C++ glue that its VM is built with");
  ("uses=FILE", "build --vm: the instructions and natives that the image uses, a header for a firmware");
  ("for-tests", "build --lib --vm: the module is a test file");
  ("no-opt[=NAME,...]", "none of the rewrites of --report=rewrites, or all but these; also SNAKEHEAD_NO_OPT");
  ("no-relations", "prove nothing by relations between values");
  ("assert-ranges", "check each range that the compiler proved as the program runs");
  ("no-eager-free", "leave every big integer and large text to the collector");
  ("host-threads", "threads = true in [host]: threads of the host's run the program's code");
  ("host-shares", "shares = true in [host]: the host makes objects any thread's");
  ("host-enters", "enters = true in [host]: the host keeps to its entries and to Handles");
  ("certificates=FILE", "check: the proofs about relations as JSON (docs/design/relations.md)");
  ("ast-compare", "check: also compare each module's tree with the one of CPython's ast, where python is present");
  ("library-cpp=KIND", "prebuild: the library's C++ of one kind alone, into -o DIR");
  ("unit", "prebuild: the check of one NAME, in this process");
  ("emit-annotated", "check: print FILE with the inferred hints written in");
  ("record=FILE", "the record of hints written by inference");
  ("write-record=FILE", "check: write that record");
]

let rows ~width pairs =
  String.concat "" (List.map (fun (left, text) ->
      let lines = String.split_on_char '\n' text in
      let pad = "\n" ^ String.make (width + 2) ' ' in
      let head = if String.length left > width - 2 then "  " ^ left ^ pad else "  " ^ left ^ String.make (width - String.length left) ' ' in
      head ^ String.concat pad lines ^ "\n") pairs)

let general () =
  "usage: snakehead COMMAND FILE [options]\n\n"
  ^ rows ~width:12 (List.map (fun c -> (c.name, c.summary)) table)
  ^ "\nsnakehead COMMAND --help says more, with the command's options. Options may also stand in a comment at a\n\
     file's top (# snakehead: dynamic) or in snakehead.toml: docs/options.md. What follows -- is the program's.\n\
     snakehead --version prints the version; snakehead --help internal the options for work on the compiler.\n"

let of_command c =
  Printf.sprintf "usage: snakehead %s%s\n\n%s" c.name (String.concat "" (List.filter_map (fun s -> if s = "" then None else Some (" " ^ s)) [ c.args; "[options]" ])) c.about
  ^ (match List.filter (fun (n, _, _) -> accepts c n) options with
      | [] -> ""
      | os -> "\noptions:\n" ^ rows ~width:30 (List.map (fun (_, written, text) -> (written, text)) os))

let of_internal () = "-X NAME[=VALUE], for work on the compiler and its tests; they may change at any time.\n\n" ^ rows ~width:24 internal
