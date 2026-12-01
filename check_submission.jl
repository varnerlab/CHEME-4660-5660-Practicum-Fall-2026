# Run the practicum checks and write results/Report.md.
#
# Functions in this file:
#   original_starter    finds whether every student function still has a completion marker
#   check_both_funds    runs both funds through either the backtest or the quick stress test
#   submission_checks   runs the selected part, fund, and paper evidence checks
#   write_check_report  writes the results and prints the local score
#   practicum_check     loads the track and starts the checker
#
# Names used in this file:
#   track    the selected track, from TRACK.txt
#   checks   the results of the public checks
#   detail   the reason a check failed
#
# Julia notes for this file:
#   Base.invokelatest(f)   calls a function that Include.jl just loaded
#   Set{String}()          an empty set, which stores each name once

using Dates: now;
include(joinpath(@__DIR__, "test", "Rubric.jl"));
include(joinpath(@__DIR__, "test", "public_standard_tests.jl"));
include(joinpath(@__DIR__, "test", "public_advanced_tests.jl"));
include(joinpath(@__DIR__, "test", "public_expert_tests.jl"));
include(joinpath(@__DIR__, "test", "paper_log_checks.jl"));

const PRACTICUM_PART_COUNTS = Dict("standard" => 6, "advanced" => 9, "expert" => 1);

"""
Return whether every part in the selected source file still has a completion marker.

### Arguments

path is the selected Julia source. track is the name in TRACK.txt.

### Returns

True when each student function still has a completion error.

### Method

Find completion errors and count their function names once each.

### Course references

None.
"""
function original_starter(path::String, track::String)::Bool
    # Count each unfinished name once, even when a function has several steps -
    names = Set{String}();
    markers = collect(eachmatch(r"(?m)^\h*(?:\w+\h*=\h*)?error\(\"Complete (\w+):", read(path, String)));
    for k ∈ 1:length(markers)
        push!(names, markers[k].captures[1]);
    end
    return length(names) == PRACTICUM_PART_COUNTS[track];
end

"""
Run both funds with the chosen test. A thrown run, an error note, or a dropped Expert order fails the check.

### Arguments

funds holds both fund settings. settings holds the settings from config/defaults.toml. mode chooses the backtest or quick stress test.

### Returns

True when both runs finish without an error or a dropped Expert order.

### Method

Use the configured test for each fund and read the notes of each run.

### Course references

None.
"""
function check_both_funds(funds::NamedTuple, settings::NamedTuple, mode::String)::Bool
    # Run both funds with the settings from config/defaults.toml -
    for k ∈ 1:length(funds.funds)
        fund = funds.funds[k];
        if mode == "backtest"
            result = backtest(fund, settings);
        else
            result = stress(fund, settings; paths = settings.check_paths);
        end

        # A note that starts with "error", or a dropped order of an Expert fund, fails the check with that note -
        for j ∈ 1:length(result.notes)
            note = result.notes[j];
            if startswith(note, "error") || (fund.design == "expert" && occursin(": dropped the order to ", note))
                throw(ArgumentError("$(fund.name): $(note)"));
            end
        end
    end
    return true;
end

"""
    submission_checks()

### Arguments

None.

### Returns

One result for each public check, in report order.

### Method

Check the parts on fixed inputs. Read the two funds once and check their runs and the available paper evidence.
An untouched starter earns zero because none of its functions is complete.

### Course references

Portfolio orders, backtesting, Monte Carlo stress testing, and paper trading.
"""
function submission_checks()::Vector{NamedTuple}
    # Run the part checks, even if the fund settings or logs need work -
    checks = NamedTuple[];
    parts = Pair{String,Function}[];
    if _TRACK == "standard"
        parts = standard_public_checks();
    elseif _TRACK == "advanced"
        parts = advanced_public_checks();
    end
    for k ∈ 1:length(parts)
        push!(checks, check_result(parts[k].first, parts[k].second));
    end

    # An unfinished starter cannot run the fund checks. Read the settings once when work has started -
    funds = nothing;
    problem = "";
    try
        if original_starter(_TRACK_PATH, _TRACK)
            throw(ArgumentError("Complete a function in your track file first."));
        end
        funds = load_funds(joinpath(_ROOT, "config", "funds.toml"), _TRACK);
    catch err
        problem = sprint(showerror, err);
    end
    push!(checks, (name = "Two valid funds and a deployment choice", passed = isempty(problem), detail = problem));

    # The fund settings are needed for these checks -
    run_names = ["Both funds run the backtest", "Both funds run the quick stress test"];
    if _TRACK == "expert"
        pushfirst!(run_names, "Expert decisions return valid orders");
    end

    # Funds that could not load fail every run check with the load error -
    if isnothing(funds)
        for k ∈ 1:length(run_names)
            push!(checks, (name = run_names[k], passed = false, detail = problem));
        end
    else
        if _TRACK == "expert"
            push!(checks, check_result(run_names[1], check_expert_orders, funds, _SETTINGS));
        end
        push!(checks, check_result(run_names[end - 1], check_both_funds, funds, _SETTINGS, "backtest"));
        push!(checks, check_result(run_names[end], check_both_funds, funds, _SETTINGS, "stress"));
    end

    # Grade the paper evidence from the local logs, without contacting the broker -
    dir = joinpath(_ROOT, "logs", "paper");
    if isnothing(funds) && occursin("Complete a function", problem)
        paper_names = ["Paper test files exist in logs/paper", "Five distinct paper trading days",
            "A filled ticket order in each sleeve", "Wealth recorded at the last paper run"];
        for k ∈ 1:length(paper_names)
            push!(checks, (name = paper_names[k], passed = false, detail = problem));
        end

    # The file and day checks read only the logs, and the sleeve check also needs the deployed fund -
    else
        push!(checks, check_result("Paper test files exist in logs/paper", check_paper_files, dir));
        push!(checks, check_result("Five distinct paper trading days", check_paper_days, dir));
        if isnothing(funds)
            push!(checks, (name = "A filled ticket order in each sleeve", passed = false, detail = problem));
        else
            fund = deployed_fund(funds);
            push!(checks, check_result("A filled ticket order in each sleeve", check_paper_sleeves, dir, fund));
        end
        push!(checks, check_result("Wealth recorded at the last paper run", check_paper_value, dir));
    end
    return checks;
end

"""
Write and print the check results, the rubric score, and the answers that are still missing.

### Arguments

root is the practicum folder. track names the track. checks holds the results. setup_error is empty when the source loaded.

### Returns

nothing. Writes results/Report.md and prints the report.

### Method

Calculate the local score and list checks, missing answers, and any setup error.

### Course references

None.
"""
function write_check_report(root::String, track::String, checks::Vector{NamedTuple}, setup_error::String)::Nothing
    # Calculate the score and find the answers that are still missing -
    tests_ran = isempty(setup_error);
    passed = number_passed(checks);
    score = string(rubric_score(checks; tests_ran = tests_ran, completion = false));
    if tests_ran && !isempty(checks) && passed == length(checks)
        score = "3 or 4";
    end
    issues = String[];
    if haskey(PRACTICUM_PART_COUNTS, track)
        issues = response_issues(joinpath(root, "responses", titlecase(track) * ".md"));
    end
    defaults = joinpath(root, "config", "defaults.toml");
    defaults_changed = !isfile(defaults) || bytes2hex(open(sha256, defaults)) != PRACTICUM_DEFAULTS_SHA256;

    # Store the same report for the student and the grading tool -
    folder = joinpath(root, "results");
    mkpath(folder);
    path = joinpath(folder, "Report.md");
    io = open(path, "w");
    try
        println(io, "# Practicum checks\n");
        println(io, "generated: ", now());
        println(io, "track: ", track);
        println(io, "checks: ", passed, "/", length(checks));
        println(io, "score: ", score, "\n");

        # A note on changed defaults or a setup error comes before the list of checks -
        if defaults_changed
            println(io, "Your `config/defaults.toml` differs from the supplied copy, and grading uses the " *
                "supplied copy.\n");
        end
        if !tests_ran
            println(io, "Setup error: ", replace(setup_error, root * "/" => ""), "\n");
        end

        # One PASS or FAIL line for each check, with the workspace path cut from each detail -
        for k ∈ 1:length(checks)
            check = checks[k];
            if check.passed
                println(io, "- PASS ", check.name);
            else
                detail = replace(check.detail, root * "/" => "", '\n' => ' ');
                println(io, "- FAIL ", check.name, " — ", detail);
            end
        end

        # The problems of the response file, under a heading of their own -
        if !isempty(issues)
            println(io, "\n## Responses\n");
            for k ∈ 1:length(issues)
                println(io, "- ", issues[k]);
            end
        end
    finally
        close(io);
    end
    print(read(path, String));
    println("Wrote results/Report.md.");
    return nothing;
end

"""
Load the selected track, run the checks, and write the report.

### Arguments

root is the practicum folder.

### Returns

nothing. Writes the report even when the source cannot load.

### Method

Load Include.jl and hand the resulting checks or setup error to the report writer.

### Course references

None.
"""
function practicum_check(root::String)::Nothing
    # Save the load error in the report if the student source or settings cannot be loaded -
    problem = "";
    checks = NamedTuple[];
    try
        if !(isempty(ARGS) || ARGS == ["--solution"])
            throw(ArgumentError("Usage: julia --project=. --startup-file=no check_submission.jl"));
        end
        include(joinpath(root, "Include.jl"));
        checks = Base.invokelatest(submission_checks);
    catch err
        problem = sprint(showerror, err);
    end

    # The report names the track when Include.jl loaded it -
    track = "unavailable";
    if isdefined(@__MODULE__, :_TRACK)
        track = Base.invokelatest(getglobal, @__MODULE__, :_TRACK);
    end
    write_check_report(root, track, checks, problem);
    return nothing;
end

practicum_check(@__DIR__);
