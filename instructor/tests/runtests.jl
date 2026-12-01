# Instructor tests: run with  julia --project=. --startup-file=no instructor/tests/runtests.jl [--solution]
# Each test_*.jl file in this folder runs in its own testset, so a new task only adds a file.
# helpers.jl holds functions the test files share; it runs first and is not a test file.
# With --solution, Include.jl loads the instructor's references from instructor/reference/.
using Test, Dates

# Load the supplied code and the settings from config/defaults.toml -
include(joinpath(@__DIR__, "..", "..", "Include.jl"));

# Load the test helpers, such as test_view. The file name does not start with test_, so the loop below skips it -
include(joinpath(@__DIR__, "helpers.jl"));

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
