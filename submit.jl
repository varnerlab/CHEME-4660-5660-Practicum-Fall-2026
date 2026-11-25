# Package the selected track and its results for submission.
#
# Functions in this file:
#   submission_files     lists the files the ZIP may contain
#   build_submission     checks the folder and builds the ZIP in dist/
#
# Names: root is the practicum folder. paths are relative to root. archive is the finished ZIP.
# Julia notes: walkdir lists a folder without following links. mktempdir supplies a private staging folder.

using Pkg;

"""
    submission_files(root, track)

### Arguments

- `root`: The practicum folder.
- `track`: The selected track, in lower case.

### Returns

Paths to the selected source, answers, settings, and saved results and paper logs.

### Method

Require the selected track files. Add the files written by the practicum when they exist.

### Course references

None.
"""
function submission_files(root::String, track::String)::Vector{String}
    # All submissions have a track, the fund settings, the source, and the answers -
    track_name = titlecase(track);
    paths = ["TRACK.txt", "config/funds.toml", "src/$(track_name).jl", "responses/$(track_name).md"];
    for path ∈ paths
        if !isfile(joinpath(root, path))
            throw(ArgumentError("The submission is missing $(path)."));
        end
    end

    # Add the output files written by the checker and the three tests -
    for file ∈ ("backtest.jld2", "stress.jld2", "FundReport.html", "Report.md")
        path = joinpath("results", file);
        if isfile(joinpath(root, path))
            push!(paths, path);
        end
    end
    paper = joinpath(root, "logs", "paper");
    if isdir(paper)
        for file ∈ readdir(paper)
            if file in ("fills.csv", "books.csv", "ledger.csv", "state.toml") ||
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

Check for credentials before staging files. Copy only the listed deliverables to a temporary folder.
Use the archive program that ships with Julia to write the ZIP and replace the previous ZIP after success.

### Course references

None.
"""
function build_submission(root::String)::String
    # Refuse a credentials file anywhere in the practicum folder -
    root = abspath(root);
    for (_, directories, files) ∈ walkdir(root)
        if "apidata.toml" in files
            throw(ArgumentError("Move apidata.toml outside the practicum folder before building the submission."));
        end
        filter!(!=(".git"), directories);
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
        for path ∈ paths
            source = joinpath(root, path);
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
            destination = joinpath(staging, path);
            mkpath(dirname(destination));
            cp(source, destination);
        end
        zipper = Pkg.PlatformEngines.exe7z();
        command = Cmd(`$zipper a -tzip $temporary_archive TRACK.txt config src responses results logs`; dir = staging);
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
