# Package the selected track and its results for submission.
#
# Functions in this file:
#   submission_files     lists the files the ZIP may contain
#   build_submission     checks the folder and builds the ZIP in dist/
#
# Names used in this file:
#   root      the practicum folder
#   paths     the files of the submission, relative to root
#   archive   the finished ZIP, dist/practicum-submission.zip
#   PRACTICUM_RELEASE   the release of this practicum folder, which the ZIP holds in RELEASE.txt
#
# Julia notes for this file:
#   walkdir(root)        lists every folder under root, with its folders and files, without following links
#   mktempdir(dist)      makes a private staging folder inside dist
#   `program arguments`  backticks form a command (a Cmd) that run starts as a separate program

using Pkg;

# The release of this practicum folder. The ZIP holds it in RELEASE.txt, so that the teaching team checks each
# submission with the checker of the release that built it -
const PRACTICUM_RELEASE = "2026.3";

"""
    submission_files(root, track)

### Arguments

- `root`: The practicum folder.
- `track`: The selected track, in lower case.

### Returns

Paths to the selected source, answers, settings, fund report, and saved results and paper logs.

### Errors

An `ArgumentError` that names the missing file when a required file is missing. A missing
`results/FundReport.html` gets the command that writes the report.

### Method

Require the selected track files and the fund report. Add the other files written by the practicum when they exist:
the saved results, the checker's report, and in `logs/paper` the logs `fills.csv`, `books.csv`, `ledger.csv`,
`sent.csv`, and `state.toml` and the tickets.

### Course references

None.
"""
function submission_files(root::String, track::String)::Vector{String}
    # All submissions have a track, the fund settings, the source, and the answers -
    track_name = titlecase(track);
    paths = ["TRACK.txt", "config/funds.toml", "src/$(track_name).jl", "responses/$(track_name).md"];
    for k ∈ 1:length(paths)
        if !isfile(joinpath(root, paths[k]))
            throw(ArgumentError("The submission is missing $(paths[k])."));
        end
    end

    # The answers are graded against the fund report, so the submission needs it -
    report = joinpath("results", "FundReport.html");
    if !isfile(joinpath(root, report))
        throw(ArgumentError("The submission is missing results/FundReport.html. Run " *
            "julia --project=. --startup-file=no run.jl report to write the report, then run " *
            "julia --project=. --startup-file=no submit.jl again."));
    end

    # Add the output files written by the checker and the three tests -
    outputs = ["backtest.jld2", "stress.jld2", "FundReport.html", "Report.md"];
    for k ∈ 1:length(outputs)
        path = joinpath("results", outputs[k]);
        if isfile(joinpath(root, path))
            push!(paths, path);
        end
    end

    # The paper log files and the tickets, by name, from logs/paper. The file sent.csv records each practicum order
    # that was sent or refused -
    paper = joinpath(root, "logs", "paper");
    if isdir(paper)
        paper_files = readdir(paper);
        for k ∈ 1:length(paper_files)
            file = paper_files[k];
            if file in ("fills.csv", "books.csv", "ledger.csv", "sent.csv", "state.toml") ||
               occursin(r"^ticket-\d{4}-\d{2}-\d{2}(?:-\d+)?\.(toml|md)$", file)
                push!(paths, joinpath("logs", "paper", file));
            end
        end
    end
    return paths;
end

"""
    build_submission(root)

### Arguments

- `root`: The practicum folder.

### Returns

The path to `dist/practicum-submission.zip`.

### Method

Check for credentials before staging files. Copy only the listed deliverables to a temporary folder, and write the
release in RELEASE.txt.
Use the archive program that ships with Julia to write the ZIP and replace the previous ZIP after success.

### Course references

None.
"""
function build_submission(root::String)::String
    # Refuse a credentials file anywhere in the practicum folder -
    root = abspath(root);
    folders = collect(walkdir(root));
    for k ∈ 1:length(folders)
        files = folders[k][3];
        if "apidata.toml" in files
            throw(ArgumentError("Move apidata.toml outside the practicum folder before building the submission."));
        end
    end

    # Find the selected track and the files to stage -
    track = lowercase(Base.strip(read(joinpath(root, "TRACK.txt"), String)));
    if !(track in ("standard", "advanced", "expert"))
        throw(ArgumentError("TRACK.txt must contain standard, advanced, or expert."));
    end
    paths = submission_files(root, track);

    # Stage the submission away from the rest of the workspace -
    dist = joinpath(root, "dist");
    mkpath(dist);
    archive = joinpath(dist, "practicum-submission.zip");
    temporary = mktempdir(dist);
    staging = joinpath(temporary, "files");
    temporary_archive = joinpath(temporary, "submission.zip");
    try
        mkpath(joinpath(staging, "results"));
        mkpath(joinpath(staging, "logs", "paper"));
        for k ∈ 1:length(paths)
            path = paths[k];
            source = joinpath(root, path);

            # A symbolic link anywhere on the path stops the build, so the ZIP holds only local files -
            cursor = source;
            while cursor != root
                if islink(cursor)
                    throw(ArgumentError("Replace the symbolic link at $(relpath(cursor, root)) with a local file or folder."));
                end
                cursor = dirname(cursor);
            end
            if !isfile(source)
                throw(ArgumentError("The submission path $(path) must be a file."));
            end

            # Copy the file into the staging folder at the same path -
            destination = joinpath(staging, path);
            mkpath(dirname(destination));
            cp(source, destination);
        end

        # Name the release in the ZIP, so that the teaching team checks the submission with the checker of this
        # release -
        write(joinpath(staging, "RELEASE.txt"), "$(PRACTICUM_RELEASE)\n");

        # Zip the staging folder, then move the finished ZIP over the old one -
        zipper = Pkg.PlatformEngines.exe7z();
        command = Cmd(`$zipper a -tzip $temporary_archive RELEASE.txt TRACK.txt config src responses results logs`;
            dir = staging);
        run(pipeline(command; stdout = devnull));
        Base.Filesystem.rename(temporary_archive, archive);
    finally
        rm(temporary; recursive = true, force = true);
    end
    return archive;
end

# Write the ZIP without loading the student's trading code -
if abspath(PROGRAM_FILE) == @__FILE__
    try
        println("Wrote ", build_submission(@__DIR__));
    catch err
        println(stderr, sprint(showerror, err));
        exit(1);
    end
end
