# Recheck ZIPs downloaded from Canvas using the supplied practicum files.
# A temporary working copy receives the selected source, funds, answers, and paper logs from each ZIP.
# Files in results/ are reviewed separately. The script gets check scores from a fresh checker run.
#
# Functions in this file:
#   canvas_identity       read the Canvas name and user ID from a downloaded filename
#   grading_environment   pass the runtime paths without inheriting credentials
#   copy_grading_files    copy the trusted checker, data, settings, and engine
#   run_nightly_checker   run the checker with a time limit and clean up the process group
#   read_nightly_report   read the check totals and failed check names
#   grade_archive         grade one submission and return a CSV row
#   grade_night           write this night's checks.csv
#   grading_main          read the command-line arguments
#
# Names: root is the instructor's checkout. work is one submission's temporary working copy.
# Julia notes: Cmd sets a process's working directory. detach starts a separate process group.

using CSV, DataFrames, Dates;

const GRADING_ROOT = normpath(joinpath(@__DIR__, "..", ".."));
const GRADING_TIMEOUT_SECONDS = 600;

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
    if score == "3 or 4"
        score = "4-eligible";
    end

    # Failed check names identify the next step without copying runtime text into the CSV -
    failures = String[];
    for entry ∈ eachmatch(r"(?m)^- FAIL ([^—\r\n]+) —", report)
        push!(failures, Base.strip(entry.captures[1]));
    end
    if occursin(r"(?m)^Setup error: ", report)
        push!(failures, "Track source or fund settings could not load.");
    end
    return (track = track, checks_passed = passed, checks_total = total, check_score = score,
        failing_checks = join(failures, " | "));
end

"""Grade one downloaded ZIP in a fresh copy of the supplied project."""
function grade_archive(zip::String, identity::NamedTuple, root::String, python::String)::NamedTuple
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
            push!(grades, grade_archive(zip, identity, root, python));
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
