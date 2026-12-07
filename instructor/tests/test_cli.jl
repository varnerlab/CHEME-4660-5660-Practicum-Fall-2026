# Check the command-line entry points without accessing an Alpaca account.
using Pkg, JLD2;

# The hand-built results of the report tests stand in for the saved backtest and stress results -
include(joinpath(@__DIR__, "fixtures", "report_results.jl"));

"""Save hand-built backtest or stress results for the funds of a practicum copy, each with the settings it used."""
function cli_save_results(root::String, step::String, funds::Vector)::Nothing
    results = Dict{String,Any}();
    dates = trading_days(Date(2025, 1, 2), Date(2026, 11, 24));
    for k ∈ 1:length(funds)
        fund = funds[k];
        wealth = report_path(fill(0.01, length(dates)), 0.05 + 0.01 * k, 0.1);
        if step == "backtest"
            run = report_backtest(dates, wealth, ["KMI"], "put", "TLT");
            benchmarks = Dict{String,Vector{Float64}}("SPY" => wealth, "T-bills" => wealth, "Equal weight" => wealth,
                "60/40" => wealth);
            results[fund.name] = (backtest = run, benchmarks = benchmarks, fund = fund);
        else
            (result, table) = report_stress(k, 0.05, 0.1, false, _SETTINGS);
            results[fund.name] = merge(result, (comparison = "60/40", notes = String[], fund = fund));
        end
    end
    mkpath(joinpath(root, "results"));
    JLD2.save(joinpath(root, "results", "$(step).jld2"), results);
    return nothing;
end

"""Run run.jl report in a practicum copy and return its exit code and error output."""
function cli_report(root::String)::NamedTuple
    error_path = joinpath(root, "report-errors.txt");
    command = ignorestatus(`$(Base.julia_cmd()) --project=$(_ROOT) --startup-file=no $(joinpath(root, "run.jl")) report`);
    process = run(pipeline(command; stdout = devnull, stderr = error_path));
    return (code = process.exitcode, errors = read(error_path, String));
end

@testset "run command validates its mode" begin
    runner = joinpath(_ROOT, "run.jl");
    for arguments ∈ (["unknown"], ["report", "--send"], String[])
        command = ignorestatus(`$(Base.julia_cmd()) --project=$(_ROOT) --startup-file=no $runner $arguments`);
        error_path = tempname();
        process = run(pipeline(command; stdout = devnull, stderr = error_path));
        @test process.exitcode == 1
        @test occursin("Usage:", read(error_path, String))
        rm(error_path);
    end
end

@testset "run command: paper --send <ticket> and orders" begin
    runner = joinpath(_ROOT, "run.jl");

    # A paper command with extra words, and an orders command without a subcommand, print the usage lines -
    for (arguments, usage) ∈ ((["paper", "--send", "a.md", "b.md"], "run.jl orders list | orders cancel <tag>"),
        (["orders"], "Usage: julia --project=. --startup-file=no run.jl orders list"))
        command = ignorestatus(`$(Base.julia_cmd()) --project=$(_ROOT) --startup-file=no $runner $arguments`);
        error_path = tempname();
        process = run(pipeline(command; stdout = devnull, stderr = error_path));
        @test process.exitcode == 1
        @test occursin(usage, read(error_path, String))
        rm(error_path);
    end

    # A ticket path without a ticket stops before any request to Alpaca -
    arguments = ["paper", "--send", "logs/paper/ticket-2000-01-03.md"];
    command = ignorestatus(`$(Base.julia_cmd()) --project=$(_ROOT) --startup-file=no $runner $arguments`);
    error_path = tempname();
    process = run(pipeline(command; stdout = devnull, stderr = error_path));
    @test process.exitcode == 1
    @test occursin("There is no ticket at logs/paper/ticket-2000-01-03.md.", read(error_path, String))
    rm(error_path);
end

@testset "submission ZIP has the selected track and its outputs" begin
    temporary = mktempdir();
    try
        # Stage files that belong to the submission and a few that must stay outside it -
        files = ["TRACK.txt", "config/funds.toml", "src/Standard.jl", "responses/Standard.md",
            "results/FundReport.html", "results/Report.md", "logs/paper/fills.csv", "logs/paper/ticket-2026-12-01-2.toml"];
        for path ∈ vcat(files, ["src/Advanced.jl", "logs/paper/.env", "results/.cache", "logs/paper/notes.txt"])
            destination = joinpath(temporary, path);
            mkpath(dirname(destination));
            write(destination, "starter file\n");
        end
        write(joinpath(temporary, "TRACK.txt"), "standard\n");
        script = joinpath(temporary, "submit.jl");
        cp(joinpath(_ROOT, "submit.jl"), script);
        command = `$(Base.julia_cmd()) --project=$(_ROOT) --startup-file=no $script`;

        # The same submission folder refuses a credentials file before writing a ZIP -
        credential = joinpath(temporary, "conf", "apidata.toml");
        mkpath(dirname(credential));
        write(credential, "# synthetic fixture\n");
        error_path = joinpath(temporary, "refusal.txt");
        process = run(pipeline(ignorestatus(command); stdout = devnull, stderr = error_path));
        archive = joinpath(temporary, "dist", "practicum-submission.zip");
        @test process.exitcode == 1
        @test occursin("Move apidata.toml outside", read(error_path, String))
        @test !isfile(archive)
        rm(credential);

        # List the archive with the same tool that ships with Julia -
        run(pipeline(command; stdout = devnull));
        @test isfile(archive)
        zipper = Pkg.PlatformEngines.exe7z();
        listing = read(`$zipper l -slt $archive`, String);
        archived = String[];
        for block ∈ split(listing, "\n\n")
            if occursin("Folder = -", block)
                entry = match(r"(?m)^Path = (.+)$", block);
                push!(archived, replace(entry.captures[1], '\\' => '/'));
            end
        end
        @test sort(archived) == sort(vcat(files, ["RELEASE.txt"]))
    finally
        rm(temporary; recursive = true, force = true);
    end
end

@testset "run.jl report checks that saved results match the fund settings" begin
    temporary = mktempdir();
    try
        # A practicum copy with the supplied code, data, and fund settings -
        for path ∈ ("Include.jl", "run.jl", "config", "data", "src")
            cp(joinpath(_ROOT, path), joinpath(temporary, path));
        end
        write(joinpath(temporary, "TRACK.txt"), "standard\n");
        mkpath(joinpath(temporary, "logs", "paper"));
        settings_path = joinpath(temporary, "config", "funds.toml");
        original = read(settings_path, String);
        funds = load_funds(settings_path, "standard").funds;

        # Results saved with the current settings make a report -
        cli_save_results(temporary, "backtest", funds);
        cli_save_results(temporary, "stress", funds);
        matching = cli_report(temporary);
        @test matching.code == 0
        @test isfile(joinpath(temporary, "results", "FundReport.html"))

        # After an edit of fund_b and a new backtest alone, the stress results are older than the settings -
        edited = replace(original, "option_tickers = [\"KMI\", \"CBRE\"]" => "option_tickers = [\"KMI\"]");
        @test edited != original
        write(settings_path, edited);
        cli_save_results(temporary, "backtest", load_funds(settings_path, "standard").funds);
        stale = cli_report(temporary);
        @test stale.code == 1
        @test occursin("fund_b", stale.errors) && occursin("run.jl stress", stale.errors)
        @test !occursin("fund_a", stale.errors)
    finally
        rm(temporary; recursive = true, force = true);
    end
end
