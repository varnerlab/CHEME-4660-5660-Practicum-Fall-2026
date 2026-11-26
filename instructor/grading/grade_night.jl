# Recheck ZIPs downloaded from Canvas using the supplied practicum files.
# A temporary working copy receives the selected source, funds, answers, and paper logs from each ZIP.
# Files in results/ are reviewed separately. The script gets check scores from a fresh checker run.
# Before the checker runs, a lint reads the submitted track file and rejects code that could rewrite the report.
# Run the nightly grading under an account that has no Alpaca credentials file, because student code can read any
# absolute path.
#
# Functions in this file:
#   canvas_identity        read the Canvas name and user ID from a downloaded filename
#   grading_environment    pass the runtime paths without inheriting credentials
#   copy_grading_files     copy the trusted checker, data, settings, and engine
#   defined_function_name  read the plain name of a function definition
#   track_function_names   list the functions of a trusted track file
#   lint_name_lists        list the function names of the three trusted starters
#   supplied_names         list the names the trusted checker defines once the Expert starter loads
#   first_denied_use       find the first denied name in a parsed expression
#   lint_track_file        check the top-level expressions and the names of a submitted track file
#   lint_submission        lint the submitted track file and fund settings
#   run_nightly_checker    run the checker with a time limit and clean up the process group
#   read_nightly_report    read the check totals and failed check names
#   grade_archive          grade one submission and return a CSV row
#   grade_night            write this night's checks.csv
#   grading_main           read the command-line arguments
#
# Names:
#   root         String                  the instructor's checkout
#   work         String                  one submission's temporary working copy
#   lint_names   Dict{String,Set{String}}  the function names of each trusted starter, by track, and under
#                                          "supplied" the names the trusted checker defines on the Expert track
#
# Julia notes: Cmd sets a process's working directory. detach starts a separate process group.
# Meta.parseall reads a whole file into expressions without running it.

using CSV, DataFrames, Dates, TOML;

const GRADING_ROOT = normpath(joinpath(@__DIR__, "..", ".."));
const GRADING_TIMEOUT_SECONDS = 600;
const GRADING_CHECK_COUNTS = Dict("standard" => 13, "advanced" => 16, "expert" => 8);

# Names a submitted track file may not use anywhere. A leading @ is dropped before the comparison, so @eval counts as
# eval. Base, Core, Main, and Meta reach the checker's own code. The rest run code, change files, or read the process -
const LINT_DENIED_NAMES = Set([
    "atexit", "eval", "include", "include_string", "evalfile", "invokelatest", "ccall", "cglobal", "run", "Cmd",
    "open", "write", "rm", "cp", "mv", "getfield", "setfield!", "getglobal", "setglobal!", "setproperty!",
    "parentmodule", "__MODULE__", "Symbol", "Meta", "Core", "Main", "Base", "ENV",
]);

"""Return the Canvas user ID and name slug from a bulk download filename."""
function canvas_identity(filename::String)::Union{Nothing,NamedTuple}
    # Canvas can put a LATE marker before the user ID -
    matched = match(r"^([\p{L}\p{N}][^_\p{Cc}]*)_(?:LATE_)?([0-9]+)_.+\.zip$"i, filename);
    if isnothing(matched)
        return nothing;
    end
    return (student = String(matched.captures[2]), canvas_name = String(matched.captures[1]));
end

"""Give Julia its package depots and a clean home inside the working copy."""
function grading_environment(work::String)::Dict{String,String}
    # Keep runtime paths needed to find the existing tools and compiled packages -
    home = joinpath(work, ".grading-home");
    scratch = joinpath(home, "tmp");
    mkpath(scratch);
    separator = ":";
    if Sys.iswindows()
        separator = ";";
    end
    environment = Dict(
        "HOME" => home,
        "USERPROFILE" => home,
        "PATH" => get(ENV, "PATH", ""),
        "TMPDIR" => scratch,
        "TMP" => scratch,
        "TEMP" => scratch,
        "JULIA_DEPOT_PATH" => join(DEPOT_PATH, separator),
        "JULIA_LOAD_PATH" => join(("@", "@stdlib"), separator),
        "JULIA_PKG_OFFLINE" => "true",
        "JULIA_PKG_PRECOMPILE_AUTO" => "0",
    );
    if Sys.iswindows() && haskey(ENV, "SystemRoot")
        environment["SystemRoot"] = ENV["SystemRoot"];
    end
    return environment;
end

"""Copy the supplied grading files into one working copy."""
function copy_grading_files(root::String, work::String)::Nothing
    # Copy only the project, checker, engine, data, tests, and graded settings -
    paths = ("Project.toml", "Manifest.toml", "Include.jl", "check_submission.jl",
        "config/defaults.toml", "src", "data", "test");
    for relative ∈ paths
        path = joinpath(work, relative);
        mkpath(dirname(path));
        cp(joinpath(root, relative), path);
    end
    return nothing;
end

"""
    defined_function_name(signature)

### Arguments

- `signature`: The first argument of a parsed `function` expression.

### Returns

The function's name as a `Symbol`, or `nothing` when the name is qualified (`Base.f`, `Main.f`), has type parameters,
or is missing.

### Method

Remove `where` clauses and the return type, then read the name of the call.

### Course references

None.
"""
function defined_function_name(signature)::Union{Nothing,Symbol}
    # A definition without methods, such as function f end, has a bare name -
    if signature isa Symbol
        return signature;
    end

    # Remove the where clauses and the return type before the call -
    while signature isa Expr && (signature.head == :where || signature.head == :(::)) && !isempty(signature.args)
        signature = signature.args[1];
    end
    if signature isa Expr && signature.head == :call && signature.args[1] isa Symbol
        return signature.args[1];
    end
    return nothing;
end

"""
    track_function_names(path)

### Arguments

- `path`: A trusted track file, such as `src/Standard.jl`.

### Returns

The names of the functions the file defines at its top level.

### Method

Parse the file without running it, and read the name of each top-level function, with or without a docstring.

### Course references

None.
"""
function track_function_names(path::String)::Set{String}
    # Read each top-level definition, and the definition under each docstring -
    names = Set{String}();
    parsed = Meta.parseall(read(path, String); filename = path);
    for k ∈ 1:length(parsed.args)
        node = parsed.args[k];
        if node isa Expr && node.head == :macrocall && node.args[1] == GlobalRef(Core, Symbol("@doc"))
            node = node.args[end];
        end
        if node isa Expr && node.head == :function
            name = defined_function_name(node.args[1]);
            if !isnothing(name)
                push!(names, String(name));
            end
        end
    end
    return names;
end

"""
    lint_name_lists(root)

### Arguments

- `root`: The instructor's checkout.

### Returns

A table from each track to the names of the functions in its trusted starter.

### Method

Read `src/Standard.jl`, `src/Advanced.jl`, and `src/Expert.jl` with `track_function_names`.

### Course references

None.
"""
function lint_name_lists(root::String)::Dict{String,Set{String}}
    # The starters in the trusted checkout define the track names -
    lint_names = Dict{String,Set{String}}();
    tracks = ("standard", "advanced", "expert");
    for k ∈ 1:length(tracks)
        lint_names[tracks[k]] = track_function_names(joinpath(root, "src", titlecase(tracks[k]) * ".jl"));
    end
    return lint_names;
end

"""
    supplied_names(root)

### Arguments

- `root`: The instructor's checkout.

### Returns

Every name the checker can see once `check_submission.jl` has loaded `Include.jl` and the Expert starter: the
supplied functions and settings, the checker's own functions, and the names of Base and of the packages.

### Method

Run the trusted checker on the Expert starter in a temporary copy of the checkout. The starter stops every check at
once, and the same process then prints each name with `names(Main; all = true, imported = true, usings = true)`.

### Course references

None.
"""
function supplied_names(root::String)::Set{String}
    # Run the trusted checker on the Expert starter, then list the names it defined -
    work = mktempdir();
    try
        copy_grading_files(root, work);
        write(joinpath(work, "TRACK.txt"), "expert\n");
        script = "include(\"check_submission.jl\"); " *
            "for name ∈ names(Main; all = true, imported = true, usings = true) println(\"name \", name); end";
        command = Cmd(`$(Base.julia_cmd()) --project=. --startup-file=no -e $script`; dir = work);
        output = read(pipeline(setenv(command, grading_environment(work)); stdin = devnull, stderr = devnull), String);

        # Keep the lines that hold a name, not the checker's report -
        names = Set{String}();
        lines = split(output, '\n');
        for k ∈ 1:length(lines)
            if startswith(lines[k], "name ")
                push!(names, String(lines[k][6:end]));
            end
        end
        if !("submission_checks" in names) || !("fund_orders" in names)
            throw(ErrorException("The trusted checker did not list the supplied names."));
        end
        return names;
    finally
        rm(work; recursive = true, force = true);
    end
end

"""
    first_denied_use(node, line)

### Arguments

- `node`: A parsed expression, or a part of one.
- `line`: The line of the most recent line marker before `node`.

### Returns

A named tuple `(name, line)`: the first denied name in `node` and its line, or an empty `name` when `node` uses none.
`line` is the latest line marker seen.

### Method

Walk the expression in order. A symbol is denied when its name, without a leading `@`, is in `LINT_DENIED_NAMES`,
and a quoted symbol, such as `:include`, counts as a use. A backtick command parses as `Core.@cmd` and is denied. The
docstring macro `Core.@doc` and plain text are allowed.

### Course references

None.
"""
function first_denied_use(node, line::Int)::NamedTuple
    # A symbol is denied when its name, without a leading @, is on the list -
    if node isa Symbol
        name = String(node);
        if startswith(name, "@")
            name = name[2:end];
        end
        if name in LINT_DENIED_NAMES
            return (name = String(node), line = line);
        end
        return (name = "", line = line);
    end

    # A quoted name counts as a use of the name -
    if node isa QuoteNode
        return first_denied_use(node.value, line);
    end

    # The parser writes backtick commands as Core.@cmd, and docstrings as Core.@doc -
    if node isa GlobalRef
        if node.mod === Core && node.name === Symbol("@cmd")
            return (name = "a backtick command", line = line);
        end
        return (name = "", line = line);
    end

    # Walk the parts of an expression in order, keeping the latest line -
    if node isa Expr
        for k ∈ 1:length(node.args)
            child = node.args[k];
            if child isa LineNumberNode
                line = child.line;
                continue;
            end
            found = first_denied_use(child, line);
            line = found.line;
            if found.name != ""
                return found;
            end
        end
    end
    return (name = "", line = line);
end

"""
    lint_track_file(path, track, lint_names)

### Arguments

- `path`: The submitted track file in the working copy.
- `track`: The track named in the submission.
- `lint_names`: The names from `lint_name_lists`, and on the Expert track the names from `supplied_names`.

### Returns

An empty string when the file passes, or a message that names the line and the expression that failed.

### Method

Parse the file without running it. Each top-level expression must be a docstring or a `function` definition with a
plain name, and must use no denied name (`first_denied_use`). On Standard and Advanced, each function must be one of
the track's starter functions. On Expert, a function may also be a new helper, but not a name that the supplied code
already defines. `include` stops at a syntax error, so the lint stops there too and the checker reports the error.

### Course references

None.
"""
function lint_track_file(path::String, track::String, lint_names::Dict{String,Set{String}})::String
    # Parse the whole file, one top-level expression at a time -
    parsed = Meta.parseall(read(path, String); filename = path);
    track_name = titlecase(track);
    line = 0;
    for k ∈ 1:length(parsed.args)
        node = parsed.args[k];
        if node isa LineNumberNode
            line = node.line;
            continue;
        end

        # Code after a syntax error never runs, and the checker reports the error -
        if node isa Expr && (node.head == :error || node.head == :incomplete)
            return "";
        end

        # Name the first denied use, even inside a function body -
        found = first_denied_use(node, line);
        if found.name != ""
            return "line $(found.line) uses $(found.name).";
        end

        # A docstring with nothing after it is text -
        if node isa String
            continue;
        end

        # Only docstrings and function definitions may appear at the top level -
        definition = node;
        if node isa Expr && node.head == :macrocall && node.args[1] == GlobalRef(Core, Symbol("@doc"))
            definition = node.args[end];
        end
        if !(definition isa Expr && definition.head == :function)
            kind = string(nameof(typeof(definition)));
            if definition isa Expr
                kind = "$(definition.head) expression";
            end
            return "line $(line) holds a top-level $(kind), which is not a docstring or a function definition.";
        end

        # Each function has a plain name, from the track's starter or, on Expert, a new helper -
        name = defined_function_name(definition.args[1]);
        if isnothing(name)
            return "line $(line) defines a function without a plain name.";
        end
        if !(String(name) in lint_names[track])
            if track != "expert"
                return "line $(line) defines $(name), which is not one of the $(track_name) functions.";
            elseif String(name) in lint_names["supplied"]
                return "line $(line) defines $(name), which replaces a name of the supplied code.";
            end
        end
    end
    return "";
end

"""
    lint_submission(work, track, lint_names)

### Arguments

- `work`: The working copy with the submitted files.
- `track`: The track named in the submission.
- `lint_names`: The names from `lint_name_lists` and `supplied_names`.

### Returns

An empty string when both files pass, or a message for the grading CSV that names the file and the expression.

### Method

Lint the track file with `lint_track_file`, and check that `config/funds.toml` parses as TOML. The fund settings hold
no code, so parsing is the whole check.

### Course references

None.
"""
function lint_submission(work::String, track::String, lint_names::Dict{String,Set{String}})::String
    # The track file holds only docstrings and the allowed functions -
    file = "src/$(titlecase(track)).jl";
    problem = lint_track_file(joinpath(work, file), track, lint_names);
    if problem != ""
        return "Lint failed: $(file) $(problem) Send this submission to the instructor.";
    end

    # The fund settings parse as plain TOML -
    if TOML.tryparsefile(joinpath(work, "config", "funds.toml")) isa TOML.ParserError
        return "Lint failed: config/funds.toml is not valid TOML. Send this submission to the instructor.";
    end
    return "";
end

"""
    run_nightly_checker(work, environment; timeout)

### Arguments

- `work`: Temporary working copy with the submitted inputs.
- `environment`: Runtime variables passed to the checker.
- `timeout`: Maximum checker runtime in seconds.

### Returns

An empty string on success or a short diagnostic for the grading CSV.

### Method

Start the checker in a detached process. Keep the checker's report for parsing and discard its console output.
On Unix, terminate any remaining members of the process group after the run.

### Course references

None.
"""
function run_nightly_checker(work::String, environment::Dict{String,String};
    timeout::Real = GRADING_TIMEOUT_SECONDS)::String

    # Use the current Julia executable and the trusted working copy's environment -
    command = Cmd(`$(Base.julia_cmd()) --project=. --startup-file=no check_submission.jl`;
        dir = work, detach = true, ignorestatus = true);
    process = run(pipeline(setenv(command, environment); stdin = devnull, stdout = devnull, stderr = devnull);
        wait = false);
    pid = 0;
    try
        pid = getpid(process);
    catch
        # A child that already exited may no longer have a process ID -
    end
    status = :ok;
    try
        status = timedwait(() -> process_exited(process), timeout; pollint = 0.1);
    finally
        # Use the process group on Unix so a subprocess of the checker cannot outlive this run -
        if Sys.isunix() && pid > 0
            ccall(:kill, Cint, (Cint, Cint), -Cint(pid), Cint(Base.SIGKILL));
        end
        if process_running(process)
            try
                kill(process, Base.SIGKILL);
            catch
                # Exit and cleanup can race when the checker completes at the time limit -
            end
        end
        wait(process);
    end

    if status == :timed_out
        return "Checker exceeded its 10-minute time limit.";
    elseif !success(process)
        return "Checker stopped before completing its report.";
    end
    return "";
end

"""Read scores and failed check names from the report produced during this run."""
function read_nightly_report(work::String, track::String)::NamedTuple
    # Keep raw error details out of the CSV. A student's code can put arbitrary text in an exception -
    folder = joinpath(work, "results");
    path = joinpath(folder, "Report.md");
    if islink(folder) || islink(path) || !isfile(path) || filesize(path) > 1_048_576
        throw(ArgumentError("The checker did not write a readable report."));
    end

    # Read the fixed report fields and check that their totals agree -
    report = read(path, String);
    track_match = match(r"(?m)^track: (standard|advanced|expert)$", report);
    counts = match(r"(?m)^checks: ([0-9]+)/([0-9]+)$", report);
    grade = match(r"(?m)^score: (0|1|2|3 or 4)$", report);
    if isnothing(track_match) || track_match.captures[1] != track || isnothing(counts) || isnothing(grade)
        throw(ArgumentError("The checker report does not identify its track and score."));
    end
    passed = parse(Int, counts.captures[1]);
    total = parse(Int, counts.captures[2]);
    score = String(grade.captures[1]);
    if passed > total || (score == "3 or 4" && (passed != total || total == 0))
        throw(ArgumentError("The checker report has inconsistent totals."));
    end

    # The report lists every check of the track. Only a setup error, which stops the checks, writes none -
    setup_error = occursin(r"(?m)^Setup error: ", report);
    if !(total == GRADING_CHECK_COUNTS[track] || (setup_error && total == 0 && score == "0"))
        throw(ArgumentError("The checker report does not list the $(GRADING_CHECK_COUNTS[track]) checks of its track."));
    end
    if score == "3 or 4"
        score = "4-eligible";
    end

    # Failed check names identify the next step without copying runtime text into the CSV -
    failures = String[];
    for entry ∈ eachmatch(r"(?m)^- FAIL ([^—\r\n]+) —", report)
        push!(failures, Base.strip(entry.captures[1]));
    end
    if setup_error
        push!(failures, "Track source or fund settings could not load.");
    end
    return (track = track, checks_passed = passed, checks_total = total, check_score = score,
        failing_checks = join(failures, " | "));
end

"""
Grade one downloaded ZIP in a fresh copy of the supplied project. A submission that fails the lint never reaches the
checker: its row scores `lint-failed` and names the expression, so the instructor reviews it.
"""
function grade_archive(zip::String, identity::NamedTuple, root::String, python::String,
    lint_names::Dict{String,Set{String}})::NamedTuple
    # Return a row for rejected archives and checker errors as well as completed checks -
    work = mktempdir();
    track = "unavailable";
    failure = "Could not prepare the grading copy.";
    try
        if islink(zip)
            failure = "The downloaded ZIP must be a local file.";
        else
            copy_grading_files(root, work);
            environment = grading_environment(work);
            extractor = joinpath(@__DIR__, "extract_submission.py");
            command = ignorestatus(`$python -I $extractor $zip $work`);
            response = Base.strip(read(pipeline(setenv(command, environment); stdin = devnull, stderr = devnull), String));
            extraction = match(r"^track=(standard|advanced|expert)$", response);
            if isnothing(extraction)
                if isempty(response)
                    failure = "ZIP could not be read. Rebuild the submission with submit.jl.";
                else
                    failure = response;
                end
            else
                track = String(extraction.captures[1]);

                # Lint the track file and the fund settings before any student code runs. The Expert names are
                # collected once a night, at the first Expert submission -
                failure = "Could not lint the submission.";
                if track == "expert" && !haskey(lint_names, "supplied")
                    lint_names["supplied"] = supplied_names(root);
                end
                problem = lint_submission(work, track, lint_names);
                if !isempty(problem)
                    return merge(identity, (track = track, checks_passed = 0, checks_total = 0,
                        check_score = "lint-failed", failing_checks = problem));
                end
                failure = "Could not start the checker.";
                issue = run_nightly_checker(work, environment);
                if isempty(issue)
                    failure = "The checker report could not be read.";
                    return merge(identity, read_nightly_report(work, track));
                end
                failure = issue;
            end
        end
    catch err
        # The grading CSV records controlled messages, even when a subprocess cannot start -
        if err isa InterruptException
            rethrow();
        end
        failure = "$(chop(failure; tail = 1)) ($(nameof(typeof(err)))).";
    finally
        rm(work; recursive = true, force = true);
    end
    return merge(identity, (track = track, checks_passed = 0, checks_total = 0, check_score = "0",
        failing_checks = failure));
end

"""
    grade_night(downloads, date; root)

### Arguments

- `downloads`: Folder of ZIP files downloaded from Canvas.
- `date`: Date of this grading batch.
- `root`: Instructor checkout with the supplied practicum files.

### Returns

The path to `instructor/grading/output/YYYY-MM-DD/checks.csv`.

### Method

Run each ZIP through the trusted checker. Write one row per download, sorted by filename.

### Course references

None.
"""
function grade_night(downloads::String, date::Date; root::String = GRADING_ROOT)::String
    # The ZIP parser uses Python's standard library. The checker runs in Julia -
    python = Sys.which("python3");
    if isnothing(python)
        throw(ArgumentError("Install Python 3 to read the downloaded ZIPs."));
    end
    if !isdir(downloads)
        throw(ArgumentError("Choose the folder that contains the Canvas ZIP downloads."));
    end
    grades = DataFrame(student = String[], canvas_name = String[], track = String[], checks_passed = Int[],
        checks_total = Int[], check_score = String[], failing_checks = String[]);

    # The lint reads the track names from the trusted starters -
    lint_names = lint_name_lists(root);

    # Grade all ZIP files even when one submission cannot be read -
    for filename ∈ sort(readdir(downloads))
        zip = joinpath(downloads, filename);
        if !endswith(lowercase(filename), ".zip") || !(isfile(zip) || islink(zip))
            continue;
        end
        identity = canvas_identity(filename);
        if isnothing(identity)
            push!(grades, ("", "", "unavailable", 0, 0, "0", "Use the original Canvas download filename."));
        else
            push!(grades, grade_archive(zip, identity, root, python, lint_names));
        end
    end

    # Replace the previous table once the new batch has been written -
    output = joinpath(root, "instructor", "grading", "output", string(date));
    mkpath(output);
    path = joinpath(output, "checks.csv");
    (temporary, io) = mktemp(output);
    try
        CSV.write(io, grades);
        close(io);
        Base.Filesystem.rename(temporary, path);
    finally
        if isopen(io)
            close(io);
        end
        if isfile(temporary)
            rm(temporary);
        end
    end
    return path;
end

"""Run the nightly grading command and return its exit code."""
function grading_main(arguments::Vector{String})::Int
    # Read the Canvas download folder and the batch date -
    if length(arguments) != 2 || !occursin(r"^\d{4}-\d{2}-\d{2}$", arguments[2])
        println(stderr, "Usage: julia --project=. instructor/grading/grade_night.jl <Canvas ZIP folder> <YYYY-MM-DD>");
        return 1;
    end
    date = tryparse(Date, arguments[2], dateformat"yyyy-mm-dd");
    if isnothing(date)
        println(stderr, "Choose a valid YYYY-MM-DD grading date.");
        return 1;
    end
    try
        println("Wrote ", grade_night(arguments[1], date));
    catch err
        if err isa ArgumentError
            println(stderr, err.msg);
        else
            println(stderr, "Could not finish grading or write checks.csv.");
        end
        return 1;
    end
    return 0;
end

if abspath(PROGRAM_FILE) == @__FILE__
    exit(grading_main(ARGS));
end
