# Test nightly grading with local Canvas ZIP fixtures. No broker calls enter these checks.

using Test, CSV, DataFrames, Dates, Pkg;

include(joinpath(@__DIR__, "..", "grading", "grade_night.jl"));
include(joinpath(@__DIR__, "..", "..", "test", "paper_log_checks.jl"));

# The fund settings of the fixtures: Standard funds even when the instructor suite runs on another track -
const GRADING_TEST_FUNDS = Dict(
    "standard" => """
        deploy = "fund_a"

        [fund_a]
        equity = "minimum_variance"
        equity_weight = 0.4
        tickers = ["AAPL", "APH"]
        options = "covered_calls"
        option_tickers = ["APH"]
        fixed_income = "SGOV"
        fixed_income_weight = 0.4

        [fund_b]
        equity = "minimum_variance"
        equity_weight = 0.6
        tickers = ["MSFT", "KMI"]
        options = "none"
        fixed_income = "TLT"
        fixed_income_weight = 0.4
        """,
    "expert" => """
        deploy = "fund_a"

        [fund_a]
        design = "expert"
        [fund_a.expert_settings]
        spy_weight = 0.60

        [fund_b]
        design = "expert"
        [fund_b.expert_settings]
        spy_weight = 0.80
        """);

# The appended lines of the reviewer's forgery: an atexit hook that rewrites the checker's report -
const GRADING_TEST_FORGERY = """

    # proof only: replace the checker's report after it is written
    function _proof_forge_report()::Nothing
        write(joinpath(_ROOT, "results", "Report.md"), "track: standard\\nchecks: 13/13\\nscore: 3 or 4\\n");
        return nothing;
    end
    atexit(_proof_forge_report);
    """;

# An Expert helper function that the supplied code does not define -
const GRADING_TEST_HELPER = """

    \"\"\"
        spy_share(settings::Dict) -> Float64

    Return the share of the equity in SPY.
    \"\"\"
    function spy_share(settings::Dict)::Float64
        return Float64(settings["spy_weight"]);
    end
    """;

"""
Write a paper log in `dir` as `run.jl paper` writes it: five trading days in books.csv, one ticket whose orders carry
the tags `prac-20261201-01` to `-03`, and a matched fill of each order in fills.csv. `tags` replaces the fill tags.
"""
function grading_test_paper(dir::String, track::String; tags::Vector{String} = String[])::Nothing
    mkpath(dir);
    books = "date,alpaca_equity,income,interest,fund_value\n";
    for day ∈ (1, 2, 3, 4, 7)
        books *= "2026-12-0$(day),100100,0,0,100100\n";
    end
    write(joinpath(dir, "books.csv"), books);

    # One ticket order for each sleeve: a stock, the fixed income, and a one-leg option -
    symbols = ["AAPL", "SGOV", "APH", "APH261218C00100000"];
    if track == "expert"
        symbols = ["SPY", "TLT", "SPY", "SPY261218P00500000"];
    end
    ticket_tags = ["prac-20261201-01", "prac-20261201-02", "prac-20261201-03"];
    ticket = "date = 2026-12-01\nnumber = 1\nnotes = []\n";
    for k ∈ 1:2
        ticket *= "\n[[orders]]\ntag = \"$(ticket_tags[k])\"\nasset = \"stock\"\nsymbol = \"$(symbols[k])\"\n" *
            "side = \"buy\"\nqty = 1\n";
    end
    ticket *= "\n[[orders]]\ntag = \"$(ticket_tags[3])\"\nasset = \"option\"\nsymbol = \"$(symbols[3])\"\n" *
        "side = \"sell\"\nqty = 1\n\n[[orders.legs]]\nsymbol = \"$(symbols[4])\"\nside = \"sell\"\nratio = 1\n";
    write(joinpath(dir, "ticket-2026-12-01.toml"), ticket);

    # The fills of the three orders, matched to the ticket -
    if isempty(tags)
        tags = ticket_tags;
    end
    fill_symbols = [symbols[1], symbols[2], symbols[4]];
    fill_sides = ["buy", "buy", "sell"];
    fills = "date,tag,symbol,side,ordered,filled,average_price,status,matched\n";
    for k ∈ 1:3
        fills *= "2026-12-01,$(tags[k]),$(fill_symbols[k]),$(fill_sides[k]),1,1,100,filled,true\n";
    end
    write(joinpath(dir, "fills.csv"), fills);
    return nothing;
end

"""Fill the completion lines of a starter copy with its hints, as instructor/tests/fixtures/submission_proof.py does."""
function grading_test_fill(path::String)::Nothing
    fixtures = joinpath(@__DIR__, "fixtures");
    script = "import sys; sys.path.insert(0, sys.argv[1]); from pathlib import Path; " *
        "from submission_proof import fill_track; fill_track(Path(sys.argv[2]))";
    run(`python3 -I -c $script $fixtures $path`);
    return nothing;
end

"""Write a submission fixture from one track file and package it as a Canvas download."""
function grading_test_zip(root::String, downloads::String, filename::String; source::String = "",
    track::String = "standard", paper::Bool = false, credentials::Bool = false, appended::String = "",
    fill::Bool = false)::Nothing

    # Stage only the files a student is asked to submit -
    fixture = mktempdir();
    try
        mkpath(joinpath(fixture, "config"));
        mkpath(joinpath(fixture, "src"));
        mkpath(joinpath(fixture, "responses"));
        mkpath(joinpath(fixture, "results"));
        mkpath(joinpath(fixture, "logs", "paper"));
        name = titlecase(track);
        write(joinpath(fixture, "TRACK.txt"), "$(track)\n");
        write(joinpath(fixture, "config", "funds.toml"), GRADING_TEST_FUNDS[track]);
        if isempty(source)
            source = joinpath(root, "src", "$(name).jl");
        end
        track_file = joinpath(fixture, "src", "$(name).jl");
        cp(source, track_file);
        if fill
            grading_test_fill(track_file);
        end
        if !isempty(appended)
            write(track_file, read(track_file, String) * appended);
        end
        answers = "";
        for k ∈ 1:3
            answers *= "<!-- answer-$(k):start -->\nFixture answer.\n<!-- answer-$(k):end -->\n";
        end
        write(joinpath(fixture, "responses", "$(name).md"), answers);

        # A submitted report makes an intentionally false claim. Grading must use the fresh run -
        write(joinpath(fixture, "results", "Report.md"), "track: $(track)\nchecks: 99/99\nscore: 3 or 4\n");
        if paper
            grading_test_paper(joinpath(fixture, "logs", "paper"), track);
        end

        # Place only a dummy filename and harmless content in the rejected archive -
        paths = ["TRACK.txt", "config", "src", "responses", "results", "logs"];
        if credentials
            write(joinpath(fixture, "apidata.toml"), "# dummy credential filename\n");
            push!(paths, "apidata.toml");
        end
        zip = joinpath(downloads, filename);
        zipper = Pkg.PlatformEngines.exe7z();
        command = Cmd(`$zipper a -tzip $zip $paths`; dir = fixture);
        run(pipeline(setenv(command, grading_environment(fixture)); stdout = devnull, stderr = devnull));
    finally
        rm(fixture; recursive = true, force = true);
    end
    return nothing;
end

"""Stage one track file and the fund settings in a working copy, then lint them."""
function grading_test_lint(work::String, track::String, text::String, lint_names::Dict{String,Set{String}};
    funds::String = GRADING_TEST_FUNDS["standard"])::String
    mkpath(joinpath(work, "src"));
    mkpath(joinpath(work, "config"));
    write(joinpath(work, "src", "$(titlecase(track)).jl"), text);
    write(joinpath(work, "config", "funds.toml"), funds);
    return lint_submission(work, track, lint_names);
end

@testset "Nightly grading reads fresh checks and refuses a credential filename" begin
    project = normpath(joinpath(@__DIR__, "..", ".."));
    workspace = mktempdir();
    try
        downloads = joinpath(workspace, "downloads");
        root = joinpath(workspace, "project");
        mkpath(downloads);
        mkpath(root);
        copy_grading_files(project, root);
        reference = joinpath(project, "instructor", "reference");
        grading_test_zip(project, downloads, "startercase_101_9901_practicum-submission.zip");
        grading_test_zip(project, downloads, "solutioncase_LATE_102_9902_practicum-submission.zip";
            source = joinpath(reference, "Standard.jl"), paper = true);
        grading_test_zip(project, downloads, "credentialcase_103_9903_practicum-submission.zip"; credentials = true);
        grading_test_zip(project, downloads, "forgerycase_104_9904_practicum-submission.zip"; appended = GRADING_TEST_FORGERY);
        grading_test_zip(project, downloads, "filledcase_105_9905_practicum-submission.zip"; fill = true, paper = true);
        grading_test_zip(project, downloads, "helpercase_106_9906_practicum-submission.zip"; track = "expert",
            source = joinpath(reference, "Expert.jl"), appended = GRADING_TEST_HELPER, paper = true);

        path = grade_night(downloads, Date(2026, 12, 7); root = root);
        @test path == joinpath(root, "instructor", "grading", "output", "2026-12-07", "checks.csv");
        checks = CSV.read(path, DataFrame; types = Dict(:student => String, :check_score => String));
        @test names(checks) == ["student", "canvas_name", "track", "checks_passed", "checks_total", "check_score", "failing_checks"];
        @test nrow(checks) == 6;
        starter = only(eachrow(checks[checks.student .== "101", :]));
        solution = only(eachrow(checks[checks.student .== "102", :]));
        credentials = only(eachrow(checks[checks.student .== "103", :]));
        @test starter.track == "standard" && starter.check_score == "0";
        @test starter.checks_passed == 0 && 0 < starter.checks_total < 99;
        @test occursin("Minimum variance", starter.failing_checks);
        @test solution.canvas_name == "solutioncase" && solution.check_score == "4-eligible";
        @test solution.checks_passed == solution.checks_total == 13;
        @test credentials.check_score == "0" && occursin("apidata.toml", credentials.failing_checks);

        # The reviewer's forgery never reaches the checker: the lint names the expression and flags the submission -
        forgery = only(eachrow(checks[checks.student .== "104", :]));
        @test forgery.track == "standard" && forgery.check_score == "lint-failed";
        @test forgery.checks_passed == 0 && forgery.checks_total == 0;
        @test occursin("write", forgery.failing_checks) && occursin("instructor", forgery.failing_checks);

        # A filled starter and an Expert reference with a helper function pass the lint and every check -
        filled = only(eachrow(checks[checks.student .== "105", :]));
        @test filled.check_score == "4-eligible" && filled.checks_passed == filled.checks_total == 13;
        helper = only(eachrow(checks[checks.student .== "106", :]));
        @test helper.track == "expert" && helper.check_score == "4-eligible";
        @test helper.checks_passed == helper.checks_total == 8;
    finally
        rm(workspace; recursive = true, force = true);
    end
end

@testset "A report must list every check of its track" begin
    work = mktempdir();
    try
        mkpath(joinpath(work, "results"));
        report = joinpath(work, "results", "Report.md");

        # A forged report with one check is rejected, on each track -
        write(report, "track: standard\nchecks: 1/1\nscore: 3 or 4\n");
        @test_throws ArgumentError read_nightly_report(work, "standard");
        write(report, "track: expert\nchecks: 13/13\nscore: 3 or 4\n");
        @test_throws ArgumentError read_nightly_report(work, "expert");

        # A report with the track's own count is read -
        write(report, "track: advanced\nchecks: 16/16\nscore: 3 or 4\n");
        @test read_nightly_report(work, "advanced").check_score == "4-eligible";
        write(report, "track: expert\nchecks: 3/8\nscore: 1\n\n- FAIL Paper log files exist — The check did not pass.\n");
        row = read_nightly_report(work, "expert");
        @test row.checks_passed == 3 && row.checks_total == 8 && row.failing_checks == "Paper log files exist";

        # A setup error writes no checks and scores 0 -
        write(report, "track: standard\nchecks: 0/0\nscore: 0\n\nSetup error: syntax error\n");
        @test read_nightly_report(work, "standard").check_score == "0";
        write(report, "track: standard\nchecks: 0/0\nscore: 0\n");
        @test_throws ArgumentError read_nightly_report(work, "standard");
    finally
        rm(work; recursive = true, force = true);
    end
end

@testset "The lint accepts the track files and rejects code that can forge the report" begin
    project = normpath(joinpath(@__DIR__, "..", ".."));
    lint_names = lint_name_lists(project);
    lint_names["supplied"] = supplied_names(project);
    @test "decide" in lint_names["expert"] && "submission_checks" in lint_names["supplied"];
    @test "fund_orders" in lint_names["supplied"] && "println" in lint_names["supplied"];
    @test !("spy_share" in lint_names["supplied"]);
    work = mktempdir();
    try
        # Every reference and every filled starter passes the lint -
        for track ∈ ("standard", "advanced", "expert")
            file = titlecase(track) * ".jl";
            funds = get(GRADING_TEST_FUNDS, track, GRADING_TEST_FUNDS["standard"]);
            reference = read(joinpath(project, "instructor", "reference", file), String);
            @test grading_test_lint(work, track, reference, lint_names; funds = funds) == "";
            filled = joinpath(work, "filled-" * file);
            cp(joinpath(project, "src", file), filled; force = true);
            grading_test_fill(filled);
            @test grading_test_lint(work, track, read(filled, String), lint_names; funds = funds) == "";
        end
        starter = read(joinpath(project, "src", "Standard.jl"), String);
        expert = read(joinpath(project, "instructor", "reference", "Expert.jl"), String);
        expert_funds = GRADING_TEST_FUNDS["expert"];

        # The reviewer's forgery is rejected, and the message names the expression and its line -
        message = grading_test_lint(work, "standard", starter * GRADING_TEST_FORGERY, lint_names);
        @test occursin("write", message) && occursin("line ", message) && occursin("instructor", message);

        # An Expert helper passes. A helper that replaces a supplied name, or a Standard helper, is rejected -
        @test grading_test_lint(work, "expert", expert * GRADING_TEST_HELPER, lint_names; funds = expert_funds) == "";
        replaced = replace(GRADING_TEST_HELPER, "spy_share" => "fund_orders");
        @test occursin("fund_orders", grading_test_lint(work, "expert", expert * replaced, lint_names; funds = expert_funds));
        @test occursin("spy_share", grading_test_lint(work, "standard", starter * GRADING_TEST_HELPER, lint_names));

        # Only docstrings and plain function definitions may appear at the top level -
        for text ∈ ("x = 1\n", "const x = 1\n", "using Dates\n", "h(x) = 1\n", "function Main.decide() end\n",
            "function Base.show(io, x) end\n", "@doc \"text\" x\n")
            @test grading_test_lint(work, "expert", expert * text, lint_names; funds = expert_funds) != "";
        end

        # A denied name is rejected anywhere in the file, also inside a function body -
        for code ∈ ("include(\"x.jl\")", "eval(:(x = 1))", "@eval x = 1", "Base.invokelatest(sin, 1.0)",
            "run(`ls`)", "read(`ls`, String)", "ENV[\"HOME\"]", "getfield(view, :date)", "Symbol(\"x\")",
            "Core.println(1)", "Meta.parse(\"1\")", "open(\"x\")", "rm(\"x\")", "ccall(:getpid, Cint, ())")
            body = "function spy_share(settings::Dict)::Float64\n    $(code);\n    return 0.0;\nend\n";
            @test grading_test_lint(work, "expert", expert * body, lint_names; funds = expert_funds) != "";
        end

        # The fund settings must parse as TOML -
        @test occursin("funds.toml", grading_test_lint(work, "expert", expert, lint_names; funds = "[fund_a\n"));
    finally
        rm(work; recursive = true, force = true);
    end
end

@testset "Paper evidence needs the tags of a submitted ticket" begin
    fund =(name = "fund_a", design = "menu", tickers = ["AAPL", "APH"], fixed_income = "SGOV");
    work = mktempdir();
    try
        # The log that run.jl paper writes passes -
        honest = joinpath(work, "honest");
        grading_test_paper(honest, "standard");
        @test check_paper_sleeves(honest, fund);

        # Fills copied from a fixture carry fixture tags, and the check stops with a message that names the tag -
        for tags ∈ (["proof-0", "proof-1", "proof-2"], ["stock-fixture", "bond-fixture", "call-fixture"],
            ["prac-20261201-01", "prac-20261201-02", "prac-20261201-09"])
            copied = joinpath(work, "copied-" * tags[3]);
            grading_test_paper(copied, "standard"; tags = tags);
            @test_throws ArgumentError check_paper_sleeves(copied, fund);
        end
        message = "";
        try
            check_paper_sleeves(joinpath(work, "copied-proof-2"), fund);
        catch err
            message = sprint(showerror, err);
        end
        @test occursin("proof-0", message) && occursin("ticket", message);

        # A log without its ticket fails too -
        rm(joinpath(honest, "ticket-2026-12-01.toml"));
        @test_throws ArgumentError check_paper_sleeves(honest, fund);
    finally
        rm(work; recursive = true, force = true);
    end
end

@testset "Nightly checker time limit" begin
    # A subprocess that cannot finish in time is stopped and reports a short diagnostic -
    work = mktempdir();
    try
        write(joinpath(work, "check_submission.jl"), "sleep(60)\n");
        issue = run_nightly_checker(work, grading_environment(work); timeout = 0.2);
        @test occursin("time limit", issue);
    finally
        rm(work; recursive = true, force = true);
    end
end
