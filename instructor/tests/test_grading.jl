# Test nightly grading with local Canvas ZIP fixtures. No broker calls enter these checks.

using Test, CSV, DataFrames, Dates, Pkg;

include(joinpath(@__DIR__, "..", "grading", "grade_night.jl"));

"""Write a Standard submission fixture and package it as a Canvas download."""
function grading_test_zip(root::String, downloads::String, filename::String;
    solution::Bool = false, credentials::Bool = false)::Nothing

    # Stage only the files a student is asked to submit -
    fixture = mktempdir();
    try
        mkpath(joinpath(fixture, "config"));
        mkpath(joinpath(fixture, "src"));
        mkpath(joinpath(fixture, "responses"));
        mkpath(joinpath(fixture, "results"));
        mkpath(joinpath(fixture, "logs", "paper"));
        write(joinpath(fixture, "TRACK.txt"), "standard\n");
        # Use Standard funds even when the instructor suite is running on another track -
        write(joinpath(fixture, "config", "funds.toml"), """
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
            """);
        source = joinpath(root, "src", "Standard.jl");
        if solution
            source = joinpath(root, "instructor", "reference", "Standard.jl");
        end
        cp(source, joinpath(fixture, "src", "Standard.jl"));
        answers = "";
        for k ∈ 1:3
            answers *= "<!-- answer-$(k):start -->\nFixture answer.\n<!-- answer-$(k):end -->\n";
        end
        write(joinpath(fixture, "responses", "Standard.md"), answers);

        # A submitted report makes an intentionally false claim. Grading must use the fresh run -
        write(joinpath(fixture, "results", "Report.md"), "track: standard\nchecks: 99/99\nscore: 3 or 4\n");
        if solution
            books = "date,alpaca_equity,income,interest,fund_value\n";
            for day ∈ (1, 2, 3, 4, 7)
                books *= "2026-12-0$(day),100100,0,0,100100\n";
            end
            write(joinpath(fixture, "logs", "paper", "books.csv"), books);
            fills = "date,tag,symbol,side,ordered,filled,average_price,status,matched\n" *
                "2026-12-01,stock-fixture,AAPL,buy,1,1,200,filled,true\n" *
                "2026-12-01,bond-fixture,SGOV,buy,1,1,100,filled,true\n" *
                "2026-12-01,call-fixture,APH261218C00100000,sell,1,1,1,filled,true\n";
            write(joinpath(fixture, "logs", "paper", "fills.csv"), fills);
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

@testset "Nightly grading reads fresh checks and refuses a credential filename" begin
    project = normpath(joinpath(@__DIR__, "..", ".."));
    workspace = mktempdir();
    try
        downloads = joinpath(workspace, "downloads");
        root = joinpath(workspace, "project");
        mkpath(downloads);
        mkpath(root);
        copy_grading_files(project, root);
        grading_test_zip(project, downloads, "startercase_101_9901_practicum-submission.zip");
        grading_test_zip(project, downloads, "solutioncase_LATE_102_9902_practicum-submission.zip"; solution = true);
        grading_test_zip(project, downloads, "credentialcase_103_9903_practicum-submission.zip"; credentials = true);

        path = grade_night(downloads, Date(2026, 12, 7); root = root);
        @test path == joinpath(root, "instructor", "grading", "output", "2026-12-07", "checks.csv");
        checks = CSV.read(path, DataFrame; types = Dict(:student => String, :check_score => String));
        @test names(checks) == ["student", "canvas_name", "track", "checks_passed", "checks_total", "check_score", "failing_checks"];
        @test nrow(checks) == 3;
        starter = only(eachrow(checks[checks.student .== "101", :]));
        solution = only(eachrow(checks[checks.student .== "102", :]));
        credentials = only(eachrow(checks[checks.student .== "103", :]));
        @test starter.track == "standard" && starter.check_score == "0";
        @test starter.checks_passed == 0 && 0 < starter.checks_total < 99;
        @test occursin("Minimum variance", starter.failing_checks);
        @test solution.canvas_name == "solutioncase" && solution.check_score == "4-eligible";
        @test 0 < solution.checks_passed == solution.checks_total < 99;
        @test credentials.check_score == "0" && occursin("apidata.toml", credentials.failing_checks);
    finally
        rm(workspace; recursive = true, force = true);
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
