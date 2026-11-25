# Load the supplied code and the selected track from paths relative to this file. Each task adds its includes
# at the marked spot below, in the order the tasks build.
const _ROOT = @__DIR__;

# A solution run (local instructor validation only) loads the instructor's code from instructor/reference -
const _USE_SOLUTION = "--solution" in ARGS;

# The only optional command-line argument is --solution -
for argument ∈ ARGS
    if argument != "--solution"
        throw(ArgumentError("The only optional argument is --solution."));
    end
end

# The track named in TRACK.txt: standard, advanced, or expert, in any letter case -
const _TRACK = lowercase(String(Base.strip(read(joinpath(_ROOT, "TRACK.txt"), String))));
if !(_TRACK in ("standard", "advanced", "expert"))
    throw(ArgumentError("TRACK.txt must contain standard, advanced, or expert."));
end

using Dates # dates of the fit window and the backtest
using TOML # read the settings file

# The settings reader and the graded settings -
include(joinpath(_ROOT, "src", "Config.jl"));
const _SETTINGS = load_config(joinpath(_ROOT, "config", "defaults.toml"));

# ---------------------------------------------------------------------------------------------------------
# LATER TASKS ADD THEIR INCLUDES BELOW THIS LINE (data, types, book, pricing, menu, engine, backtest, stress,
# paper, report, then the track source and the checks).
# ---------------------------------------------------------------------------------------------------------
