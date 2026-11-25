# Check the command-line entry points without accessing an Alpaca account.
using Pkg;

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
        @test sort(archived) == sort(files)
    finally
        rm(temporary; recursive = true, force = true);
    end
end
