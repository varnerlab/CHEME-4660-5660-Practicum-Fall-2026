# Tests of the fund settings (src/Config.jl) and the menu composer (src/Menu.jl), ruling R42.
# The composer calls the student functions, so the cases in menu_cases.jl run inside a sandbox module that holds the
# supplied code and the Advanced references (all nine functions). Main keeps the track file that Include.jl loaded,
# so the test files after this one see the same functions as before it.

# A sandbox module with the supplied code that the composer uses, the Advanced references, and the test helpers -
menu_sandbox = Module(:MenuSandbox);
Core.eval(menu_sandbox, :(using Test, Dates));
Core.eval(menu_sandbox, :(const _ROOT = $(_ROOT)));
for file ∈ ("Config.jl", "Pricing.jl", "Data.jl", "Types.jl", "Book.jl", "Estimates.jl", "Menu.jl")
    Base.include(menu_sandbox, joinpath(_ROOT, "src", file));
end
Base.include(menu_sandbox, joinpath(_ROOT, "instructor", "reference", "Advanced.jl"));
Base.include(menu_sandbox, joinpath(_ROOT, "instructor", "tests", "helpers.jl"));

# The cases, run inside the sandbox -
Base.include(menu_sandbox, joinpath(_ROOT, "instructor", "tests", "menu_cases.jl"));

@testset "Main keeps its track file" begin
    # The student functions of Main still come from the track file that Include.jl loaded. The Expert track file holds
    # only decide, which test_expert.jl checks -
    if _TRACK != "expert"
        @test abspath(String(functionloc(utility_weights, (Vector{Float64},))[1])) == abspath(_TRACK_PATH)
    end
    @test isdefined(Main, :bab_weights) == (_TRACK == "advanced")
    # The sandbox holds its own copy of the references -
    @test parentmodule(menu_sandbox.utility_weights) === menu_sandbox
    @test menu_sandbox.utility_weights([0.5, 0.3]) ≈ [0.625, 0.375]
end
