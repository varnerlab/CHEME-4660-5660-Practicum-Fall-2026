# Instructor tests: run with  julia --project=. --startup-file=no instructor/tests/runtests.jl [--solution]
# Each test_*.jl file in this folder runs in its own testset, so a new task only adds a file.
# With --solution, Include.jl loads the instructor's references from instructor/reference/.
using Test, Dates

# Load the supplied code and the graded settings -
include(joinpath(@__DIR__, "..", "..", "Include.jl"));

# Run every test file in this folder, in name order, each in its own testset -
@testset "Practicum" begin
    for file ∈ sort(readdir(@__DIR__))
        if startswith(file, "test_") && endswith(file, ".jl")
            @testset "$(file)" begin
                include(joinpath(@__DIR__, file));
            end
        end
    end
end
