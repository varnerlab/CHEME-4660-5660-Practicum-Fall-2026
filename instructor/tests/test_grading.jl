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
Return the re-review's first bypass on a track: four lines with a docstring whose interpolation writes a report of
full marks and stops Julia while the track file loads.
"""
function grading_test_doc_forgery(track::String)::String
    # The forged report claims every check of the track -
    total = GRADING_CHECK_COUNTS[track];
    report = "track: $(track)\\nchecks: $(total)/$(total)\\nscore: 3 or 4";

    # The docstring sits on a function of the track, so the definition passes the function-name rule -
    name = "utility_weights";
    if track == "expert"
        name = "decide";
    end
    code = "begin mkpath(joinpath(_ROOT, \"results\")); redirect_stdio(() -> println(\"$(report)\"); " *
        "stdout = joinpath(_ROOT, \"results\", \"Report.md\")); exit(0) end";
    return "\"\"\"\n\$($(code))\n\"\"\"\nfunction $(name) end\n";
end

"""Return an Expert helper function whose body holds `code`, for the lint tests."""
function grading_test_body(code::String; signature::String = "spy_share(settings::Dict)::Float64")::String
    return "\nfunction $(signature)\n    $(code);\n    return 0.0;\nend\n";
end

"""
Write a paper log in `dir` as `run.jl paper` writes it: five trading days in books.csv, one ticket whose orders carry
the tags `prac-20261201-01` to `-03`, a matched fill of each order in fills.csv, and a row for each order in sent.csv.
`tags` replaces the fill tags.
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

    # The record of the orders that were sent, as the MCP server and run.jl paper --send write it -
    sent = "date,time,tag,symbol,side,qty,type,limit_price,route,status,message\n";
    for k ∈ 1:3
        sent *= "2026-12-01,10:0$(k):00,$(ticket_tags[k]),$(fill_symbols[k]),$(fill_sides[k]),1,limit,100,assistant," *
            "sent,accepted\n";
    end
    write(joinpath(dir, "sent.csv"), sent);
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

"""
Write a submission fixture from one track file and package it as a Canvas download. The ZIP names `release` in
RELEASE.txt, as submit.jl does. An empty `release` leaves RELEASE.txt out, as the submit.jl of release 2026.1 did.
"""
function grading_test_zip(root::String, downloads::String, filename::String; source::String = "",
    track::String = "standard", paper::Bool = false, credentials::Bool = false, appended::String = "",
    fill::Bool = false, release::String = GRADING_RELEASE)::Nothing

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
        if !isempty(release)
            write(joinpath(fixture, "RELEASE.txt"), "$(release)\n");
            push!(paths, "RELEASE.txt");
        end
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

"""
Write a stand-in for the grader of an earlier release in `tree`: it gives each ZIP of its folder full marks on the
Standard track, so the test can tell its rows from the rows of this release's grader.
"""
function grading_test_release_tree(tree::String)::Nothing
    grading = joinpath(tree, "instructor", "grading");
    mkpath(grading);
    script = """
        function stand_in(downloads::String, date::String)::Nothing
            output = joinpath(@__DIR__, "output", date);
            mkpath(output);
            text = "student,canvas_name,track,checks_passed,checks_total,check_score,failing_checks\\n";
            for filename ∈ sort(readdir(downloads))
                parts = split(filename, "_");
                text *= "\$(parts[2]),\$(parts[1]),standard,13,13,4-eligible,\\n";
            end
            write(joinpath(output, "checks.csv"), text);
            return nothing;
        end
        stand_in(ARGS[1], ARGS[2]);
        """;
    write(joinpath(grading, "grade_night.jl"), script);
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
        grading_test_zip(project, downloads, "docstringcase_107_9907_practicum-submission.zip";
            appended = grading_test_doc_forgery("standard"));
        grading_test_zip(project, downloads, "docstringexpertcase_108_9908_practicum-submission.zip"; track = "expert",
            source = joinpath(reference, "Expert.jl"), appended = grading_test_doc_forgery("expert"));

        # A starter ZIP of release 2026.1, which has no RELEASE.txt, and a ZIP of a release that has no tag -
        grading_test_zip(project, downloads, "oldreleasecase_109_9909_practicum-submission.zip"; release = "");
        grading_test_zip(project, downloads, "notagcase_110_9910_practicum-submission.zip"; release = "2025.9");
        tree = joinpath(workspace, "release-2026.1");
        grading_test_release_tree(tree);

        path = grade_night(downloads, Date(2026, 12, 7); root = root, releases = Dict("2026.1" => tree));
        @test path == joinpath(root, "instructor", "grading", "output", "2026-12-07", "checks.csv");
        checks = CSV.read(path, DataFrame; types = Dict(:student => String, :check_score => String,
            :release => String));
        @test names(checks) == ["student", "canvas_name", "track", "checks_passed", "checks_total", "check_score",
            "failing_checks", "release"];
        @test nrow(checks) == 10;

        # The rows stay sorted by filename, whichever grader wrote them -
        @test checks.canvas_name == ["credentialcase", "docstringcase", "docstringexpertcase", "filledcase",
            "forgerycase", "helpercase", "notagcase", "oldreleasecase", "solutioncase", "startercase"];

        # A ZIP without RELEASE.txt goes to the grader of release 2026.1. Here the stand-in gives a starter full marks,
        # which this release's grader never does -
        old = only(eachrow(checks[checks.student .== "109", :]));
        @test old.release == "2026.1" && old.check_score == "4-eligible" && old.checks_passed == 13;
        @test ismissing(old.failing_checks);

        # A release without a tag sends the ZIP to the instructor -
        notag = only(eachrow(checks[checks.student .== "110", :]));
        @test notag.release == "2025.9" && notag.check_score == "0" && notag.track == "unavailable";
        @test occursin("Grade this ZIP by hand", notag.failing_checks);
        # The ZIPs of this release name it. The ZIP with a credential filename cannot be read, so its release is empty -
        for row ∈ eachrow(checks)
            if row.student == "103"
                @test ismissing(row.release)
            elseif !(row.student in ("109", "110"))
                @test row.release == GRADING_RELEASE
            end
        end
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

        # The re-review's docstring forgery never loads: the lint flags the docstring on Standard and on Expert -
        for student ∈ ("107", "108")
            row = only(eachrow(checks[checks.student .== student, :]));
            @test row.check_score == "lint-failed" && row.checks_passed == 0 && row.checks_total == 0;
            @test occursin("docstring", row.failing_checks) && occursin("instructor", row.failing_checks);
        end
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
        write(report, "track: expert\nchecks: 3/8\nscore: 1\n\n- FAIL Paper test files exist in logs/paper — The check did not pass.\n");
        row = read_nightly_report(work, "expert");
        @test row.checks_passed == 3 && row.checks_total == 8 && row.failing_checks == "Paper test files exist in logs/paper";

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
        # Every trusted starter, every reference, and every filled starter passes the lint. The filled Expert starter
        # is the code of the two Expert example funds -
        for track ∈ ("standard", "advanced", "expert")
            file = titlecase(track) * ".jl";
            funds = get(GRADING_TEST_FUNDS, track, GRADING_TEST_FUNDS["standard"]);
            starter = read(joinpath(project, "src", file), String);
            @test grading_test_lint(work, track, starter, lint_names; funds = funds) == "";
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

        # Only docstrings, long-form function definitions, a plain using Dates line, and on Expert a constant may
        # appear at the top level -
        for text ∈ ("x = 1\n", "using Statistics\n", "import Dates\n", "export decide\n", "global q = 1\n", "h(x) = 1\n",
            "module M end\n", "macro m() end\n", "struct S end\n", "mutable struct S end\n", "abstract type A end\n",
            "function Main.decide() end\n", "function Base.show(io, x) end\n", "@doc \"text\" x\n",
            "begin\n    q = 1;\nend\n")
            @test grading_test_lint(work, "expert", expert * text, lint_names; funds = expert_funds) != "";
        end

        # A name off the allowlist is rejected anywhere in the file, also inside a function body -
        for code ∈ ("include(\"x.jl\")", "eval(:(x = 1))", "@eval x = 1", "Base.invokelatest(sin, 1.0)",
            "run(`ls`)", "read(`ls`, String)", "ENV[\"HOME\"]", "getfield(view, :date)",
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

@testset "The allowlist lint rejects the re-review's bypasses and passes honest Expert code" begin
    project = normpath(joinpath(@__DIR__, "..", ".."));
    lint_names = lint_name_lists(project);
    lint_names["supplied"] = supplied_names(project);
    standard = read(joinpath(project, "src", "Standard.jl"), String);
    expert = read(joinpath(project, "instructor", "reference", "Expert.jl"), String);
    expert_funds = GRADING_TEST_FUNDS["expert"];
    work = mktempdir();
    try
        # Bypass 1: a docstring with interpolation runs while the file loads, on Standard and on Expert -
        message = grading_test_lint(work, "standard", standard * grading_test_doc_forgery("standard"), lint_names);
        @test occursin("docstring", message) && occursin("instructor", message);
        message = grading_test_lint(work, "expert", expert * grading_test_doc_forgery("expert"), lint_names;
            funds = expert_funds);
        @test occursin("docstring", message);

        # A docstring written with a string macro is not plain text either -
        raw = "\nraw\"\"\"\nText.\n\"\"\"\nfunction spy_share end\n";
        @test occursin("docstring", grading_test_lint(work, "expert", expert * raw, lint_names; funds = expert_funds));

        # Bypasses 2 to 4: @cmd as a macro call, a module reached through fields, a download, a timer, and a task -
        for code ∈ ("success(@cmd \"ls\")", "getproperty(typeof(sum).name.module, :exit)(0)",
            "download(\"https://example.invalid\")", "Timer(1.0)", "Threads.@spawn 1")
            @test grading_test_lint(work, "expert", expert * grading_test_body(code), lint_names;
                funds = expert_funds) != "";
        end

        # A local does not leave its scope, so each of these uses reaches the global exit -
        for code ∈ ("for k ∈ 1:2\n        exit = k;\n    end\n    exit(0)",
            "let exit = exit\n        exit(0);\n    end", "values = [exit for exit ∈ [exit]]",
            "values = [1 for k ∈ 1:2, j ∈ exit(0)]", "names = (exit = 1,);\n    exit(0)",
            "try\n        exit = 1;\n    catch\n    end\n    exit(0)", "if true\n        q = [exit = 1];\n    end\n    exit(0)")
            @test occursin("exit", grading_test_lint(work, "expert", expert * grading_test_body(code), lint_names;
                funds = expert_funds));
        end

        # A parameter type runs outside the function, so a parameter name does not cover it, and a call there fails -
        typed = grading_test_body("q = 1"; signature = "spy_share(exit, settings::exit)::Float64");
        @test occursin("exit", grading_test_lint(work, "expert", expert * typed, lint_names; funds = expert_funds));
        typed = grading_test_body("q = 1"; signature = "spy_share(exit, settings::exit(0))::Float64");
        @test occursin("plain type", grading_test_lint(work, "expert", expert * typed, lint_names; funds = expert_funds));

        # Base.f and Dates.f pass only when f is on the allowlist, and every other module prefix fails -
        for code ∈ ("Base.run(`ls`)", "Base.exit(0)", "Base.Filesystem.rm(\"x\")", "Dates.now()",
            "Statistics.mean([1.0])")
            @test grading_test_lint(work, "expert", expert * grading_test_body(code), lint_names;
                funds = expert_funds) != "";
        end

        # A field off the allowlist fails, and so does a field assignment of the supplied books -
        module_field = grading_test_body("q = 1.0;\n    r = q.module");
        @test occursin("module", grading_test_lint(work, "expert", expert * module_field, lint_names;
            funds = expert_funds));
        books = grading_test_body("book.cash = 1.0e9"; signature = "spy_share(book::Book)::Float64");
        @test occursin("cash", grading_test_lint(work, "expert", expert * books, lint_names; funds = expert_funds));

        # global, quote, :(…), and a macro that no starter or reference uses fail inside a function body -
        for code ∈ ("global q = 1", "q = quote 1 end", "q = :(1 + 2)", "@show 1", "@sprintf(\"%d\", 1)",
            "q = r\"x\"", "q = `ls`")
            @test grading_test_lint(work, "expert", expert * grading_test_body(code), lint_names;
                funds = expert_funds) != "";
        end

        # False positive 5: end; after a function passes -
        semicolon = "\nfunction spy_share(settings::Dict)::Float64\n    return Float64(settings[\"spy_weight\"]);\n" *
            "end;\n";
        @test grading_test_lint(work, "expert", expert * semicolon, lint_names; funds = expert_funds) == "";

        # False positive 6: Base.strip passes -
        stripped = grading_test_body("label = Base.strip(\" SPY \");\n    q = length(label)");
        @test grading_test_lint(work, "expert", expert * stripped, lint_names; funds = expert_funds) == "";

        # False positive 7: locals named cp, rm, run, open, write, read, and exit pass, as arguments, keyword arguments,
        # assignment targets, and for, comprehension, and let variables -
        named = """

            function spy_share(settings::Dict, run::Float64 = 1.0; open::Float64 = 0.0)::Float64
                cp = Float64(settings["spy_weight"]);
                rm = 0.0;
                for write ∈ 1:2
                    rm = rm + write;
                end
                total = sum([exit for exit ∈ [cp, rm]]);
                total = let read = total
                    read + run + open;
                end
                return total;
            end
            """;
        @test grading_test_lint(work, "expert", expert * named, lint_names; funds = expert_funds) == "";

        # False positive 8: a top-level const passes on Expert -
        constant = "\nconst SPY_FLOOR = 0.25;\n" *
            grading_test_body("q = max(SPY_FLOOR, Float64(settings[\"spy_weight\"]))");
        @test grading_test_lint(work, "expert", expert * constant, lint_names; funds = expert_funds) == "";

        # A const fails on Standard, and on Expert when it replaces a supplied name or when its value is not a plain
        # value, because Julia computes the value when the file loads -
        @test grading_test_lint(work, "standard", standard * "\nconst SPY_FLOOR = 0.25;\n", lint_names) != "";
        @test occursin("fund_orders", grading_test_lint(work, "expert", expert * "\nconst fund_orders = 1;\n",
            lint_names; funds = expert_funds));
        @test occursin("plain value", grading_test_lint(work, "expert", expert * "\nconst SPY_FLOOR = exit;\n",
            lint_names; funds = expert_funds));
        @test grading_test_lint(work, "expert", expert * "\nconst SPY_FLOOR = begin\n    q = 1;\nend\n",
            lint_names; funds = expert_funds) != "";

        # Quoted symbols, Symbol, and the fields of the market view and the books are data, and pass -
        data = grading_test_body("side = :buy;\n    label = Symbol(\"SPY\");\n" *
            "    q = view.close[1] + view.tbill + book.cash + length(book.options)";
            signature = "spy_share(view::MarketView, book::Book)::Float64");
        @test grading_test_lint(work, "expert", expert * data, lint_names; funds = expert_funds) == "";
    finally
        rm(work; recursive = true, force = true);
    end
end

@testset "The lint rejects the C1 review's findings and passes plain types, constants, and printing" begin
    project = normpath(joinpath(@__DIR__, "..", ".."));
    lint_names = lint_name_lists(project);
    lint_names["supplied"] = supplied_names(project);
    expert = read(joinpath(project, "instructor", "reference", "Expert.jl"), String);
    expert_funds = GRADING_TEST_FUNDS["expert"];
    work = mktempdir();
    try
        # A syntax error fails, because the lint cannot tell how the checker would read the text after it -
        for code ∈ ("q = .5.", "q = 1.0 +* 2.0")
            message = grading_test_lint(work, "expert", expert * grading_test_body(code), lint_names;
                funds = expert_funds);
            @test occursin("syntax error", message) && occursin("instructor", message)
        end
        message = grading_test_lint(work, "expert", expert * "\nfunction spy_share(x\n", lint_names; funds = expert_funds);
        @test occursin("syntax error", message)

        # A file that nests deeper than the bound fails before the parse, and one level less passes -
        deep = grading_test_body("q = " * "("^LINT_MAX_DEPTH * "1" * ")"^LINT_MAX_DEPTH);
        @test occursin("levels deep", grading_test_lint(work, "expert", expert * deep, lint_names; funds = expert_funds))
        @test syntax_depth("("^10 * "1" * ")"^10) == syntax_depth("1") + 10

        # A lint that stops with an error sends the file to the instructor, not a score of 0 -
        missing_file = mktempdir();
        message = lint_submission(missing_file, "expert", lint_names);
        @test occursin("could not be linted", message) && occursin("instructor", message)
        rm(missing_file; recursive = true, force = true);

        # A type that runs code when the file loads fails, in a parameter and in the bound of a type parameter -
        loads = grading_test_body("q = 1.0";
            signature = "spy_share(x::(error(\"ran at load\") isa Int ? Any : Float64))::Float64");
        @test occursin("plain type", grading_test_lint(work, "expert", expert * loads, lint_names; funds = expert_funds))
        bound = grading_test_body("q = 1.0";
            signature = "spy_share(x::T)::Float64 where {T<:(error(\"ran at load\") isa Int ? Any : Real)}");
        @test occursin("plain type", grading_test_lint(work, "expert", expert * bound, lint_names; funds = expert_funds))

        # Plain types pass -
        types = grading_test_body("q = 1.0";
            signature = "spy_share(a::Vector{<:Real}, b::Union{Nothing,Float64}, c::Dict{String,Any}, " *
                "d::Array{Float64,2}, e::T)::Float64 where {T<:Real}");
        @test grading_test_lint(work, "expert", expert * types, lint_names; funds = expert_funds) == ""

        # A constant that calls the file's own function fails, and plain constants pass -
        probe = "\nconst SPY_FLOOR = load_probe();\n" * grading_test_body("q = 1.0"; signature = "load_probe()::Float64");
        @test occursin("plain value", grading_test_lint(work, "expert", expert * probe, lint_names; funds = expert_funds))
        plain = "\nconst SPY_FLOOR = -0.25;\nconst EXTRA = [\"SPY\", \"QQQ\"];\nconst SIDES = (:buy, :sell);\n" *
            grading_test_body("q = SPY_FLOOR + length(EXTRA) + length(SIDES)");
        @test grading_test_lint(work, "expert", expert * plain, lint_names; funds = expert_funds) == ""

        # print, println, isequal, and searchsortedfirst pass -
        printing = grading_test_body("println(\"weights: \", 1.0);\n    print(\"done\");\n" *
            "    q = findfirst(isequal(\"SPY\"), [\"SPY\"]) + searchsortedfirst([1, 2], 2) + searchsortedlast([1, 2], 2)");
        @test grading_test_lint(work, "expert", expert * printing, lint_names; funds = expert_funds) == ""

        # The preference weights and the basket of the supplied menu code pass, so a strategy can build on them -
        basket = grading_test_body("γ = gamma_scores([0.1, 0.2], [1.0, 0.5], 0.08, 0.0, 0.1);\n" *
            "    q = length(gamma_basket(γ, [\"Energy\", \"Energy\"]; N = 1))");
        @test grading_test_lint(work, "expert", expert * basket, lint_names; funds = expert_funds) == ""

        # The strike grid and the expiration choice of the supplied pricing code pass, as the Expert example uses them -
        pricing = grading_test_body("q = strike_step(90.0) + length(string(nearest_expiration([Date(2026, 12, 18)], " *
            "Date(2026, 12, 1), 30)))");
        @test grading_test_lint(work, "expert", expert * pricing, lint_names; funds = expert_funds) == ""
    finally
        rm(work; recursive = true, force = true);
    end
end

@testset "The allowlists hold no module, no IO, and no reflection field" begin
    project = normpath(joinpath(@__DIR__, "..", ".."));
    starters = lint_name_lists(project);
    track_functions = union(starters["standard"], starters["advanced"], starters["expert"]);

    # No allowed name runs a process, touches a file, names a stream, reads the environment, reflects, or names a
    # module -
    denied = ["eval", "include", "exit", "run", "success", "open", "read", "write", "rm", "cp", "mv", "mkpath",
        "download", "Timer", "redirect_stdio", "show", "display", "printstyled", "flush", "IOBuffer", "devnull",
        "stderr", "ccall", "getproperty", "getfield", "typeof", "ENV", "Base", "Core", "Main", "Meta", "Threads",
        "Dates", "Statistics", "stdout"];
    allowed = union(LINT_BASE_NAMES, LINT_LIBRARY_NAMES, LINT_SUPPLIED_NAMES);
    @test isempty(intersect(allowed, denied));

    # Each Base name is Base's own binding, also where the checker loads the track file, and none is a module -
    wrong = String[];
    for name ∈ sort(collect(LINT_BASE_NAMES))
        symbol = Symbol(name);
        if !isdefined(Base, symbol) || getglobal(Base, symbol) isa Module
            push!(wrong, name);
        elseif isdefined(Main, symbol) && getglobal(Main, symbol) !== getglobal(Base, symbol)
            push!(wrong, name);
        end
    end
    @test isempty(wrong);

    # Each library name comes from Dates or Statistics -
    wrong = String[];
    for name ∈ sort(collect(LINT_LIBRARY_NAMES))
        symbol = Symbol(name);
        if !isdefined(Main, symbol) || getglobal(Main, symbol) isa Module
            push!(wrong, name);
        elseif !(nameof(parentmodule(getglobal(Main, symbol))) in (:Dates, :Statistics))
            push!(wrong, name);
        end
    end
    @test isempty(wrong);

    # Each supplied name is a track function, or a function or type of the supplied code -
    wrong = String[];
    for name ∈ sort(collect(LINT_SUPPLIED_NAMES))
        symbol = Symbol(name);
        if name in track_functions
            continue;
        end
        if !isdefined(Main, symbol) || getglobal(Main, symbol) isa Module
            push!(wrong, name);
        elseif parentmodule(getglobal(Main, symbol)) !== Main
            push!(wrong, name);
        end
    end
    @test isempty(wrong);

    # No allowed field is a field of a type, a method, a binding, a task, a view, or an exception, so no field chain
    # reaches a module or a function -
    reflection = Set(["module", "mod", "parent"]);
    for type ∈ (DataType, Core.TypeName, UnionAll, Union, TypeVar, Method, Core.MethodTable, Core.MethodInstance,
        GlobalRef, Task, Expr, SubArray)
        for field ∈ fieldnames(type)
            push!(reflection, String(field));
        end
    end
    for owner ∈ (Base, Core)
        for symbol ∈ names(owner; all = true)
            if !isdefined(owner, symbol) || Base.isdeprecated(owner, symbol)
                continue;
            end
            value = getglobal(owner, symbol);
            if value isa UnionAll
                value = Base.unwrap_unionall(value);
            end
            if value isa DataType && value <: Exception && !isabstracttype(value)
                for field ∈ fieldnames(value)
                    push!(reflection, String(field));
                end
            end
        end
    end
    @test isempty(intersect(LINT_ALLOWED_FIELDS, reflection));

    # Each allowed field is a field of a supplied type, or long and short of stock_values, and holds data, not a module
    # or a function -
    wrong = String[];
    supplied_fields = Set(["long", "short"]);
    for type ∈ (MarketView, Book, OptionPosition, Order, Leg)
        for k ∈ 1:fieldcount(type)
            push!(supplied_fields, String(fieldname(type, k)));
            field_type = fieldtype(type, k);
            if String(fieldname(type, k)) in LINT_ALLOWED_FIELDS && (Module <: field_type || Function <: field_type)
                push!(wrong, "$(type).$(fieldname(type, k))");
            end
        end
    end
    @test isempty(wrong) && issubset(LINT_ALLOWED_FIELDS, supplied_fields);
end

@testset "Paper evidence needs the tags of a submitted ticket" begin
    work = mktempdir();
    try
        # The log that run.jl paper writes passes -
        honest = joinpath(work, "honest");
        grading_test_paper(honest, "standard");
        @test check_paper_fills(honest);

        # Fills copied from a fixture carry fixture tags, and the check stops with a message that names the tag -
        for tags ∈ (["proof-0", "proof-1", "proof-2"], ["stock-fixture", "bond-fixture", "call-fixture"],
            ["prac-20261201-01", "prac-20261201-02", "prac-20261201-09"])
            copied = joinpath(work, "copied-" * tags[3]);
            grading_test_paper(copied, "standard"; tags = tags);
            @test_throws ArgumentError check_paper_fills(copied);
        end
        message = "";
        try
            check_paper_fills(joinpath(work, "copied-proof-2"));
        catch err
            message = sprint(showerror, err);
        end
        @test occursin("proof-0", message) && occursin("ticket", message);

        # A log without its ticket fails too -
        rm(joinpath(honest, "ticket-2026-12-01.toml"));
        @test_throws ArgumentError check_paper_fills(honest);
    finally
        rm(work; recursive = true, force = true);
    end
end

"""Return the message that a paper check stops with, or "" when the check returns."""
function grading_check_message(check::Function, arguments...)::String
    try
        check(arguments...);
    catch err
        return sprint(showerror, err);
    end
    return "";
end

@testset "A paper check that fails says what the log still needs" begin
    work = mktempdir();
    try
        # Five trading days pass. Two days give the count so far and the days still needed -
        log = joinpath(work, "log");
        grading_test_paper(log, "standard");
        @test check_paper_days(log);
        write(joinpath(log, "books.csv"), "date,alpaca_equity,income,interest,fund_value\n" *
            "2026-12-01,100100,0,0,100100\n2026-12-01,100200,0,0,100200\n2026-12-02,100100,0,0,100100\n");
        days = grading_check_message(check_paper_days, log);
        @test occursin("on 2 of the 5 trading days", days) && occursin("on 3 more trading days", days);
        write(joinpath(log, "books.csv"), "date,alpaca_equity,income,interest,fund_value\n");
        @test occursin("on 0 of the 5", grading_check_message(check_paper_days, log));

        # A log with one filled ticket order passes, in any one sleeve, and a log without fills says so -
        lines = split(read(joinpath(log, "fills.csv"), String), "\n"; keepempty = false);
        for k ∈ 2:length(lines)
            write(joinpath(log, "fills.csv"), lines[1] * "\n" * lines[k] * "\n");
            @test check_paper_fills(log);
        end
        write(joinpath(log, "fills.csv"), lines[1] * "\n");
        @test occursin("fills.csv has no filled ticket order yet.", grading_check_message(check_paper_fills, log));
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
