# Recheck ZIPs downloaded from Canvas using the supplied practicum files.
# A temporary working copy receives the selected source, funds, answers, and paper logs from each ZIP.
# Files in results/ are reviewed separately. The script gets check scores from a fresh checker run.
# Before the checker runs, a lint reads the submitted track file and sends any code outside an allowlist to the
# instructor, because the track file loads into the process that writes the report.
# Run the nightly grading under an account that has no Alpaca credentials file, because student code can read any
# absolute path.
# Each ZIP names the release that built it in RELEASE.txt, and a ZIP without the file comes from release 2026.1. This
# script grades the ZIPs of its own release, and runs the grader of an earlier release's tag on that release's ZIPs.
#
# Functions in this file:
#   canvas_identity        read the Canvas name and user ID from a downloaded filename
#   grading_environment    pass the runtime paths without inheriting credentials
#   copy_grading_files     copy the trusted checker, data, settings, and engine
#   defined_function_name  read the plain name of a function definition
#   track_function_names   list the functions of a trusted track file
#   lint_name_lists        list the function names of the three trusted starters
#   supplied_names         list the names the trusted checker defines once the Expert starter loads
#   is_local_name          check whether a name is bound in an enclosing scope
#   lint_symbol            check one name against the locals and the allowlist
#   target_names!          collect the names that one assignment target binds
#   assigned_names!        collect the names that the assignments of one scope bind
#   lint_target            check a binding target and add its names to a scope
#   lint_type              check a type, such as Vector{Float64}, that Julia reads when it defines a method
#   lint_parameters        check the parameters of a function and bind them
#   lint_function          check a function definition or an anonymous function
#   lint_scope             check a loop, a let or try block, or a generator, each with its own scope
#   lint_assignment        check an assignment
#   lint_expression        check one parsed expression against the allowlist
#   is_literal             check whether a constant's value is a plain value, such as 0.25 or ["SPY", "QQQ"]
#   syntax_depth           measure how deeply the expressions of a file nest
#   lint_track_file        check the top-level expressions and the names of a submitted track file
#   lint_submission        lint the submitted track file and fund settings
#   run_nightly_checker    run the checker with a time limit and clean up the process group
#   read_nightly_report    read the check totals and failed check names
#   grade_archive          grade one submission and return a CSV row
#   archive_release        read the release that built one ZIP
#   release_checkout       write the files of an earlier release's tag into a folder
#   grade_release          grade the ZIPs of an earlier release with that release's own grader
#   grade_night            write this night's checks.csv
#   grading_main           read the command-line arguments
#
# Names:
#   root         String                    the instructor's checkout
#   release      String                    the practicum release that built a ZIP, such as "2026.3"
#   tree         String                    a copy of the files of an earlier release, with its own grader
#   work         String                    one submission's temporary working copy
#   lint_names   Dict{String,Set{String}}  the function names of each trusted starter, by track, and under
#                                          "supplied" the names the trusted checker defines on the Expert track
#   allowed      Set{String}               the global names one track file may use: the allowlist, plus the
#                                          file's own functions and constants
#   scopes       Vector{Set{Symbol}}       the names bound in each enclosing scope of a function, innermost last
#   in_function  Bool                      whether an assignment binds a local; at the top level it would change a
#                                          global
#
# Julia notes: Cmd sets a process's working directory. detach starts a separate process group.
# Meta.parseall reads a whole file into expressions without running it. In a parsed file, a name is a Symbol, a quoted
# name such as :buy is a QuoteNode, and an expression is an Expr with a head, such as :call, and its parts in args.

using CSV, DataFrames, Dates, TOML;

const GRADING_ROOT = normpath(joinpath(@__DIR__, "..", ".."));
const GRADING_TIMEOUT_SECONDS = 600;
const GRADING_CHECK_COUNTS = Dict("standard" => 13, "advanced" => 16, "expert" => 8);

# The release of this checkout, which its submit.jl writes into RELEASE.txt, and the prefix of each release's tag -
const GRADING_RELEASE = "2026.3";
const GRADING_TAG_PREFIX = "practicum-cheme-4660-5660-";

# The lint allowlist. A submitted track file may use only these names, fields, and expression kinds, and anything else
# goes to the instructor. Nothing on the lists touches a file, starts a process, a task, a thread, or a timer,
# reflects, reaches a module, or reads the environment. The only output is print and println to the checker's console,
# which the grader discards. instructor/tests/test_grading.jl checks each list.

# Pure Base names: arithmetic, math, comparison, collections, iteration, string building, types, and errors. The list
# holds every Base name that the trusted starters and references use. A file may write each one plain or as Base.name -
const LINT_BASE_NAMES = Set([
    # Arithmetic and comparison
    "+", "-", "*", "/", "\\", "^", "÷", "%", "//", "==", "!=", "≠", "<", "<=", "≤", ">", ">=", "≥", "===", "!==",
    "≡", "≢", "!", "&", "|", "xor", "⊻", ":", "=>", "in", "∈", "∉", "isa", "isless", "isequal", "isapprox", "≈",
    "ifelse", "identity",
    # Math
    "abs", "abs2", "sign", "signbit", "copysign", "sqrt", "cbrt", "exp", "exp2", "exp10", "expm1", "log", "log2",
    "log10", "log1p", "sin", "cos", "tan", "asin", "acos", "atan", "sinh", "cosh", "tanh", "hypot", "round", "floor",
    "ceil", "trunc", "min", "max", "minmax", "clamp", "mod", "rem", "div", "fld", "cld", "divrem", "isfinite", "isnan",
    "isinf", "iszero", "isinteger", "iseven", "isodd", "zero", "one", "typemin", "typemax", "floatmin", "floatmax",
    "eps", "inv", "float", "factorial", "binomial", "muladd", "π", "pi", "ℯ", "Inf", "NaN",
    # Collections and iteration
    "length", "size", "ndims", "axes", "eachindex", "firstindex", "lastindex", "keys", "values", "pairs", "enumerate",
    "zip", "collect", "first", "last", "isempty", "haskey", "get", "get!", "push!", "append!", "pop!", "popfirst!",
    "pushfirst!", "insert!", "deleteat!", "delete!", "empty!", "filter", "filter!", "map", "foreach", "reduce", "foldl",
    "foldr", "mapreduce", "accumulate", "sum", "prod", "cumsum", "cumprod", "diff", "minimum", "maximum", "extrema",
    "argmin", "argmax", "findmin", "findmax", "findfirst", "findlast", "findall", "findnext", "findprev", "count",
    "any", "all", "unique", "sort", "sort!", "sortperm", "searchsortedfirst", "searchsortedlast", "reverse", "reverse!", "vcat", "hcat", "cat", "vec", "reshape",
    "permutedims", "transpose", "copy", "deepcopy", "similar", "zeros", "ones", "fill", "fill!", "range", "union",
    "intersect", "setdiff", "issubset", "merge", "eachrow", "eachcol", "nothing", "isnothing", "something",
    # Types and constructors. A Symbol is data: no allowed name turns a symbol into code
    "Any", "Bool", "Int", "Int64", "Float64", "Real", "Integer", "Number", "AbstractFloat", "String", "AbstractString",
    "Char", "Symbol", "Vector", "Matrix", "Array", "AbstractVector", "AbstractMatrix", "AbstractArray", "Dict",
    "AbstractDict", "Pair", "Tuple", "NamedTuple", "Set", "Nothing", "Union", "UnitRange", "undef",
    # String building
    "string", "join", "split", "strip", "lstrip", "rstrip", "chomp", "chop", "startswith", "endswith", "occursin",
    "replace", "uppercase", "lowercase", "titlecase", "repeat", "lpad", "rpad", "parse", "tryparse",
    # Errors
    "error", "throw", "ArgumentError", "ErrorException", "DomainError",
    # Console output. No allowed name is a stream or a file, so print and println write only to the checker's console
    "print", "println",
]);

# Pure names of the Dates and Statistics standard libraries. The Expert starter uses year and month. A file writes
# these plain. A file may also write a Dates name as Dates.name, such as Dates.month, with the names of
# LINT_DATES_PREFIXED_NAMES. Statistics.name fails, like every module prefix other than Base and Dates -
const LINT_DATES_NAMES = Set([
    "Date", "Day", "Week", "Month", "Year", "year", "month", "day", "week", "dayofweek", "dayofmonth", "dayofyear",
    "firstdayofmonth", "lastdayofmonth", "daysinmonth",
]);
const LINT_STATISTICS_NAMES = Set(["mean", "median", "std", "var", "cov", "cor", "quantile"]);
const LINT_LIBRARY_NAMES = union(LINT_DATES_NAMES, LINT_STATISTICS_NAMES);

# The names a file may write after Dates.: the Dates names above, and Dates.value, which gives the whole number of a
# period, such as the days between two dates. Dates does not export value, so value alone fails -
const LINT_DATES_PREFIXED_NAMES = union(LINT_DATES_NAMES, Set(["value"]));

# Names of the supplied code that a track file may call. Each one only reads its arguments or builds a value: the
# order, leg, book, and market view types; the closes, the ticker index, the stock values, the USDG value, the option
# values, the equity, and the net short calls of src/Book.jl; the preference weights, the utility basket, the
# collateral of the short options, and the fixed income value of src/Menu.jl; and the option value, the volatility,
# the strike grid, the listed expirations, and the expiration choice of src/Pricing.jl, so that an Expert strategy can
# build on them, as the Expert example does. A file may also call its own functions and read its own constants -
const LINT_SUPPLIED_NAMES = Set([
    "Order", "Leg", "Book", "MarketView", "ticker_close", "stock_values", "gamma_scores", "gamma_basket",
    "strike_step", "nearest_expiration",
    "book_equity", "usdg_value", "book_option_value", "view_option_value", "option_value", "ticker_index",
    "listed_expirations", "realized_volatility", "path_volatility", "net_short_calls", "net_short_contracts",
    "collateral_requirement", "fixed_income_value", "ticker_expirations",
]);

# The only macro a function body may use: @assert, which checks a condition and stops with an error when it is false -
const LINT_ALLOWED_MACROS = Set(["@assert"]);

# Fields a file may read after a dot: the fields the trusted starters and references read, and the documented fields of
# the market view, the books, an option position, an order, and a leg. No allowed field is a field of a type, a
# method, a task, a view, or an exception, so no chain of fields reaches a module or a function -
const LINT_ALLOWED_FIELDS = Set([
    "long", "short",
    "date", "tickers", "close", "history", "sector", "tbill", "expirations", "α", "β", "σ_ε", "g̃_M", "ξ",
    "cash", "shares", "usdg", "options", "income", "interest", "margin_calls",
    "underlying", "kind", "strike", "expiration", "contracts",
    "asset", "symbol", "side", "quantity", "legs", "tag", "reason", "ratio",
]);

# Updating assignments, such as total += x, which bind their target like an assignment -
const LINT_UPDATE_HEADS = Set([:+=, :-=, :*=, :/=, :^=, :÷=, :%=]);

# Expression kinds a function body or a constant may hold. Macro calls, quote, $, global, const, struct, where, and
# functions inside functions are not on the list, so they fail -
const LINT_ALLOWED_HEADS = Set([
    :block, :call, :(=), :if, :elseif, :&&, :||, :for, :while, :break, :continue, :return, :local, :let, :try,
    :ref, :., :(::), :curly, :tuple, :parameters, :kw, :vect, :vcat, :hcat, :row, :typed_vcat, :typed_hcat,
    :string, :comparison, :..., :comprehension, :typed_comprehension, :generator, :flatten, :->, :do, :<:, :>:,
    Symbol("'"), :+=, :-=, :*=, :/=, :^=, :÷=, :%=, :.=, :.+=, :.-=, :.*=, :./=, :.^=,
]);

# The deepest nesting of the parse tree that a track file may have. The trusted track files nest 8 to 15 levels deep.
# Julia's parser runs out of stack near 465 levels and then parses with its older parser, which reads some text
# differently. The bound keeps the lint and the checker on the same parser -
const LINT_MAX_DEPTH = 64;

"""Return the Canvas user ID and name slug from a bulk download filename."""
function canvas_identity(filename::String)::Union{Nothing,NamedTuple}
    # Canvas can put a LATE marker before the user ID -
    matched = match(r"^([\p{L}\p{N}][^_\p{Cc}]*)_(?:LATE_)?([0-9]+)_.+\.zip$"i, filename);
    if isnothing(matched)
        return nothing;
    end
    return (student = String(matched.captures[2]), canvas_name = String(matched.captures[1]));
end

"""Give Julia its package depots and a clean home inside the working copy."""
function grading_environment(work::String)::Dict{String,String}
    # Keep runtime paths needed to find the existing tools and compiled packages -
    home = joinpath(work, ".grading-home");
    scratch = joinpath(home, "tmp");
    mkpath(scratch);
    separator = ":";
    if Sys.iswindows()
        separator = ";";
    end
    environment = Dict(
        "HOME" => home,
        "USERPROFILE" => home,
        "PATH" => get(ENV, "PATH", ""),
        "TMPDIR" => scratch,
        "TMP" => scratch,
        "TEMP" => scratch,
        "JULIA_DEPOT_PATH" => join(DEPOT_PATH, separator),
        "JULIA_LOAD_PATH" => join(("@", "@stdlib"), separator),
        "JULIA_PKG_OFFLINE" => "true",
        "JULIA_PKG_PRECOMPILE_AUTO" => "0",
    );
    if Sys.iswindows() && haskey(ENV, "SystemRoot")
        environment["SystemRoot"] = ENV["SystemRoot"];
    end
    return environment;
end

"""Copy the supplied grading files into one working copy."""
function copy_grading_files(root::String, work::String)::Nothing
    # Copy only the project, checker, engine, data, tests, and config/defaults.toml -
    paths = ("Project.toml", "Manifest.toml", "Include.jl", "check_submission.jl",
        "config/defaults.toml", "src", "data", "test");
    for relative ∈ paths
        path = joinpath(work, relative);
        mkpath(dirname(path));
        cp(joinpath(root, relative), path);
    end
    return nothing;
end

"""
    defined_function_name(signature)

### Arguments

- `signature`: The first argument of a parsed `function` expression.

### Returns

The function's name as a `Symbol`, or `nothing` when the name is qualified (`Base.f`, `Main.f`), has type parameters,
or is missing.

### Method

Remove `where` clauses and the return type, then read the name of the call.

### Course references

None.
"""
function defined_function_name(signature)::Union{Nothing,Symbol}
    # A definition without methods, such as function f end, has a bare name -
    if signature isa Symbol
        return signature;
    end

    # Remove the where clauses and the return type before the call -
    while signature isa Expr && (signature.head == :where || signature.head == :(::)) && !isempty(signature.args)
        signature = signature.args[1];
    end
    if signature isa Expr && signature.head == :call && signature.args[1] isa Symbol
        return signature.args[1];
    end
    return nothing;
end

"""
    track_function_names(path)

### Arguments

- `path`: A trusted track file, such as `src/Standard.jl`.

### Returns

The names of the functions the file defines at its top level.

### Method

Parse the file without running it, and read the name of each top-level function, with or without a docstring.

### Course references

None.
"""
function track_function_names(path::String)::Set{String}
    # Read each top-level definition, and the definition under each docstring -
    names = Set{String}();
    parsed = Meta.parseall(read(path, String); filename = path);
    for k ∈ 1:length(parsed.args)
        node = parsed.args[k];
        if node isa Expr && node.head == :macrocall && node.args[1] == GlobalRef(Core, Symbol("@doc"))
            node = node.args[end];
        end
        if node isa Expr && node.head == :function
            name = defined_function_name(node.args[1]);
            if !isnothing(name)
                push!(names, String(name));
            end
        end
    end
    return names;
end

"""
    lint_name_lists(root)

### Arguments

- `root`: The instructor's checkout.

### Returns

A table from each track to the names of the functions in its trusted starter.

### Method

Read `src/Standard.jl`, `src/Advanced.jl`, and `src/Expert.jl` with `track_function_names`.

### Course references

None.
"""
function lint_name_lists(root::String)::Dict{String,Set{String}}
    # The starters in the trusted checkout define the track names -
    lint_names = Dict{String,Set{String}}();
    tracks = ("standard", "advanced", "expert");
    for k ∈ 1:length(tracks)
        lint_names[tracks[k]] = track_function_names(joinpath(root, "src", titlecase(tracks[k]) * ".jl"));
    end
    return lint_names;
end

"""
    supplied_names(root)

### Arguments

- `root`: The instructor's checkout.

### Returns

Every name the checker can see once `check_submission.jl` has loaded `Include.jl` and the Expert starter: the
supplied functions and settings, the checker's own functions, and the names of Base and of the packages.

### Method

Run the trusted checker on the Expert starter in a temporary copy of the checkout. The starter stops every check at
once, and the same process then prints each name with `names(Main; all = true, imported = true, usings = true)`.

### Course references

None.
"""
function supplied_names(root::String)::Set{String}
    # Run the trusted checker on the Expert starter, then list the names it defined -
    work = mktempdir();
    try
        copy_grading_files(root, work);
        write(joinpath(work, "TRACK.txt"), "expert\n");
        script = "include(\"check_submission.jl\"); " *
            "for name ∈ names(Main; all = true, imported = true, usings = true) println(\"name \", name); end";
        command = Cmd(`$(Base.julia_cmd()) --project=. --startup-file=no -e $script`; dir = work);
        output = read(pipeline(setenv(command, grading_environment(work)); stdin = devnull, stderr = devnull), String);

        # Keep the lines that hold a name, not the checker's report -
        names = Set{String}();
        lines = split(output, '\n');
        for k ∈ 1:length(lines)
            if startswith(lines[k], "name ")
                push!(names, String(lines[k][6:end]));
            end
        end
        if !("submission_checks" in names) || !("fund_orders" in names)
            throw(ErrorException("The trusted checker did not list the supplied names."));
        end
        return names;
    finally
        rm(work; recursive = true, force = true);
    end
end

"""
    is_local_name(name, scopes)

### Arguments

- `name`: A name that a parsed expression reads.
- `scopes`: The names bound in each enclosing scope of the function, innermost last.

### Returns

`true` when one of the enclosing scopes binds `name`.

### Method

Look for the name in each scope.

### Course references

None.
"""
function is_local_name(name::Symbol, scopes::Vector{Set{Symbol}})::Bool
    # A name bound in any enclosing scope is a local -
    for k ∈ 1:length(scopes)
        if name in scopes[k]
            return true;
        end
    end
    return false;
end

"""
    lint_symbol(name, scopes, allowed)

### Arguments

- `name`: A name that a parsed expression reads.
- `scopes`: The names bound in each enclosing scope of the function, innermost last.
- `allowed`: The global names the file may use: the allowlist, plus the file's own functions and constants.

### Returns

An empty string when the name passes, or a problem that names it.

### Method

A local passes under any spelling, so a local named `run` passes. A global name must be on `allowed`. A dotted
operator, such as `.+`, passes when its operator is a Base name. `end` and `begin` pass, because inside brackets, as
in `x[end]`, the parser writes the last and the first index as these names.

### Course references

None.
"""
function lint_symbol(name::Symbol, scopes::Vector{Set{Symbol}}, allowed::Set{String})::String
    # A local passes under any spelling -
    if is_local_name(name, scopes)
        return "";
    end

    # A global name passes when it is on the allowlist -
    text = String(name);
    if text in allowed || text == "end" || text == "begin"
        return "";
    end

    # A dotted operator, such as .+, passes when its operator does -
    if length(text) > 1 && startswith(text, ".") && text[2:end] in LINT_BASE_NAMES
        return "";
    end
    return "uses $(text), which is not on the allowlist";
end

"""
    target_names!(names, target)

### Arguments

- `names`: The names bound in one scope. The function adds to it.
- `target`: The target of an assignment: a name, a typed name such as `x::Float64`, a tuple of targets such as
  `(a, b)`, or an index such as `x[k]`.

### Returns

`nothing`. The names that `target` binds are added to `names`.

### Method

A name binds itself, a typed name binds its name, and a tuple binds the names of its targets. An index binds nothing.
A target that reads fields by name, such as `(; a, b)`, also binds nothing here, and `lint_target` rejects it.

### Course references

None.
"""
function target_names!(names::Set{Symbol}, target)::Nothing
    # A name, a typed name, and the targets of a tuple or of a splat -
    if target isa Symbol
        push!(names, target);
    elseif target isa Expr && target.head == :(::) && length(target.args) == 2
        target_names!(names, target.args[1]);
    elseif target isa Expr && (target.head == :tuple || target.head == :...)
        for k ∈ 1:length(target.args)
            target_names!(names, target.args[k]);
        end
    end
    return nothing;
end

"""
    assigned_names!(names, node)

### Arguments

- `names`: The names bound in one scope. The function adds to it.
- `node`: A statement of the scope, or a part of one.

### Returns

`nothing`. The names that the assignments and `local` declarations of the scope bind are added to `names`.

### Method

Julia makes an assigned name local to the innermost scope that assigns it, wherever the assignment sits in that
scope. Walk blocks, `if` branches, `&&` and `||`, `local` declarations, and the value of each assignment. Skip the
loops, `let` and `try` blocks, generators, and functions, which open their own scope. Skip an assignment inside any
other expression, such as a vector or a named tuple: its name stays global, so it must be on the allowlist.

### Course references

None.
"""
function assigned_names!(names::Set{Symbol}, node)::Nothing
    # Only an expression can assign -
    if !(node isa Expr)
        return nothing;
    end

    # An assignment or an updating assignment binds the names of its target, and its value can assign too -
    if node.head == :(=) || node.head in LINT_UPDATE_HEADS
        target_names!(names, node.args[1]);
        assigned_names!(names, node.args[2]);
        return nothing;
    end

    # A local declaration binds each name it lists -
    if node.head == :local
        for k ∈ 1:length(node.args)
            if node.args[k] isa Expr && node.args[k].head == :(=)
                assigned_names!(names, node.args[k]);
            else
                target_names!(names, node.args[k]);
            end
        end
        return nothing;
    end

    # Blocks, branches, and conditions share the scope of their statements -
    if node.head == :block || node.head == :if || node.head == :elseif || node.head == :&& || node.head == :||
        for k ∈ 1:length(node.args)
            assigned_names!(names, node.args[k]);
        end
    end
    return nothing;
end

"""
    lint_target(target, line, scopes, allowed, in_function, bound)

### Arguments

- `target`: The target of an assignment, a loop, a generator, or a `let` binding: a name, a typed name such as
  `x::Float64`, or a tuple of targets such as `(a, b)`.
- `line`: The line of the most recent line marker.
- `scopes`: The names bound in each enclosing scope, innermost last.
- `allowed`: The global names the file may use.
- `in_function`: Whether the target sits where an assignment binds a local.
- `bound`: The scope that receives the names of `target`.

### Returns

A named tuple `(problem, line)`: the first problem, or an empty `problem`, and the latest line marker seen.

### Method

Check the type of each typed name with `lint_expression`, and add each name to `bound`. Any other target fails,
such as `(; a, b) = x`, which reads the fields `a` and `b` by name.

### Course references

None.
"""
function lint_target(target, line::Int, scopes::Vector{Set{Symbol}}, allowed::Set{String}, in_function::Bool,
    bound::Set{Symbol})::NamedTuple

    # A plain name binds itself -
    if target isa Symbol
        push!(bound, target);
        return (problem = "", line = line);
    end

    # A typed name binds its name, and its type must pass -
    if target isa Expr && target.head == :(::) && length(target.args) == 2
        found = lint_expression(target.args[2], line, scopes, allowed, in_function);
        if found.problem != ""
            return found;
        end
        return lint_target(target.args[1], found.line, scopes, allowed, in_function, bound);
    end

    # A tuple binds each of its targets, and a splat binds the rest -
    if target isa Expr && (target.head == :tuple || target.head == :...)
        for k ∈ 1:length(target.args)
            found = lint_target(target.args[k], line, scopes, allowed, in_function, bound);
            if found.problem != ""
                return found;
            end
            line = found.line;
        end
        return (problem = "", line = line);
    end
    return (problem = "binds a target that is not a name, a typed name, or a tuple of names", line = line);
end

"""
    lint_type(node, line, scopes, allowed)

### Arguments

- `node`: A type in a function signature, such as `Float64`, `Vector{Float64}`, `Dict{String,Any}`, or the bound of a
  type parameter, such as `Real` in `where {T<:Real}`.
- `line`: The line of the most recent line marker.
- `scopes`: The enclosing scopes and the type parameters of the `where` clauses.
- `allowed`: The global names the file may use.

### Returns

A named tuple `(problem, line)`: the first problem, or an empty `problem`, and `line`.

### Method

Julia reads the types of the parameters and the bounds of the type parameters when it defines a method, that is, when
the file loads. A type must therefore run no code: it is a name, a qualified name, or a name with type parameters in
braces, such as `Vector{<:Real}` or `Union{Nothing,Float64}`, where each parameter is a type or a whole number. A name
must pass `lint_symbol`. Anything else, such as a call or an `if`, fails.

### Course references

None.
"""
function lint_type(node, line::Int, scopes::Vector{Set{Symbol}}, allowed::Set{String})::NamedTuple
    # A name, such as Float64 or a type parameter T -
    if node isa Symbol
        return (problem = lint_symbol(node, scopes, allowed), line = line);
    end

    # A whole number, such as the 1 of Array{Float64,1} -
    if node isa Integer
        return (problem = "", line = line);
    end

    # A qualified name, such as Base.Vector, is checked as an expression -
    if node isa Expr && node.head == :. && length(node.args) == 2 && node.args[2] isa QuoteNode
        return lint_expression(node, line, scopes, allowed, true);
    end

    # A bound inside braces, such as <:Real in Vector{<:Real} -
    if node isa Expr && (node.head == :<: || node.head == :>:) && length(node.args) == 1
        return lint_type(node.args[1], line, scopes, allowed);
    end

    # A name with type parameters, such as Dict{String,Any}: the name and each parameter must be types -
    if node isa Expr && node.head == :curly
        for k ∈ 1:length(node.args)
            found = lint_type(node.args[k], line, scopes, allowed);
            if found.problem != ""
                return found;
            end
        end
        return (problem = "", line = line);
    end
    return (problem = "has a type that is not a plain type, such as Float64 or Vector{Float64}", line = line);
end

"""
    lint_parameters(parameters, line, scopes, allowed)

### Arguments

- `parameters`: The parameters of a function, as the parser writes them after the function name.
- `line`: The line of the most recent line marker.
- `scopes`: The enclosing scopes, then the type parameters of the `where` clauses, then the parameters bound so far.
- `allowed`: The global names the file may use.

### Returns

A named tuple `(problem, line)`. Each parameter name is added to the last scope of `scopes`.

### Method

Check the positional parameters first and the keyword parameters after them. Check a parameter's type with
`lint_type` and without the parameter names, because Julia reads the type when it defines the method, before any
argument exists. Check a default
value with the parameters before it, then bind the parameter.

### Course references

None.
"""
function lint_parameters(parameters::Vector{Any}, line::Int, scopes::Vector{Set{Symbol}},
    allowed::Set{String})::NamedTuple

    # Positional parameters come first, then the keyword parameters after the semicolon -
    ordered = Any[];
    keywords = Any[];
    for k ∈ 1:length(parameters)
        if parameters[k] isa Expr && parameters[k].head == :parameters
            append!(keywords, parameters[k].args);
        else
            push!(ordered, parameters[k]);
        end
    end
    append!(ordered, keywords);

    # Types see the type parameters only. Default values also see the parameters before them -
    types = scopes[1:(end - 1)];
    bound = scopes[end];
    for k ∈ 1:length(ordered)
        parameter = ordered[k];

        # A default value, such as y = 0.0 -
        if parameter isa Expr && parameter.head == :kw
            found = lint_expression(parameter.args[2], line, scopes, allowed, true);
            if found.problem != ""
                return found;
            end
            line = found.line;
            parameter = parameter.args[1];
        end

        # A splat, such as values... -
        if parameter isa Expr && parameter.head == :...
            parameter = parameter.args[1];
        end

        # A type, such as view::MarketView, or a type without a name, such as ::Float64 -
        if parameter isa Expr && parameter.head == :(::)
            found = lint_type(parameter.args[end], line, types, allowed);
            if found.problem != ""
                return found;
            end
            line = found.line;
            if length(parameter.args) == 1
                continue;
            end
            parameter = parameter.args[1];
        end

        # The parameter binds its name, or the names of a tuple -
        found = lint_target(parameter, line, types, allowed, true, bound);
        if found.problem != ""
            return found;
        end
        line = found.line;
    end
    return (problem = "", line = line);
end

"""
    lint_function(signature, body, line, scopes, allowed)

### Arguments

- `signature`: The signature of a function definition, such as
  `decide(view::MarketView, book::Book, settings::Dict, state::Dict{String,Any})::Vector{Order}`, or the name alone in
  a definition without methods, such as `function decide end`.
- `body`: The body of the function, or `nothing` for a definition without methods.
- `line`: The line of the most recent line marker.
- `scopes`: The names bound in each enclosing scope, innermost last; empty at the top level.
- `allowed`: The global names the file may use.

### Returns

A named tuple `(problem, line)`: the first problem, or an empty `problem`, and the latest line marker seen.

### Method

Open a scope for the type parameters of the `where` clauses and check their bounds with `lint_type`. Check the return type with the
type parameters only. Open a scope for the parameters (`lint_parameters`), add the names the body assigns
(`assigned_names!`), and check the body there. The name of the function is not checked here; `lint_track_file` checks
it.

### Course references

None.
"""
function lint_function(signature, body, line::Int, scopes::Vector{Set{Symbol}}, allowed::Set{String})::NamedTuple
    # Bind the type parameters of each where clause, such as T in where {T<:Real}, and check their bounds -
    typevars = Set{Symbol}();
    inner = copy(scopes);
    push!(inner, typevars);
    while signature isa Expr && signature.head == :where
        variables = signature.args[2:end];
        for k ∈ 1:length(variables)
            variable = variables[k];
            if variable isa Expr && (variable.head == :<: || variable.head == :>:) && length(variable.args) == 2
                found = lint_type(variable.args[2], line, inner, allowed);
                if found.problem != ""
                    return found;
                end
                variable = variable.args[1];
            end
            if !(variable isa Symbol)
                return (problem = "has a where clause that is not a plain type parameter", line = line);
            end
            push!(typevars, variable);
        end
        signature = signature.args[1];
    end

    # The return type sees the type parameters only -
    if signature isa Expr && signature.head == :(::) && length(signature.args) == 2
        found = lint_expression(signature.args[2], line, inner, allowed, true);
        if found.problem != ""
            return found;
        end
        line = found.line;
        signature = signature.args[1];
    end

    # A definition without methods, such as function decide end, has no parameters and no body -
    if signature isa Symbol && isnothing(body)
        return (problem = "", line = line);
    end
    if !(signature isa Expr && signature.head == :call)
        return (problem = "defines a function without a plain signature", line = line);
    end

    # Bind the parameters, then the names the body assigns, in one scope -
    bound = Set{Symbol}();
    push!(inner, bound);
    found = lint_parameters(signature.args[2:end], line, inner, allowed);
    if found.problem != ""
        return found;
    end
    assigned_names!(bound, body);
    return lint_expression(body, found.line, inner, allowed, true);
end

"""
    lint_scope(node, line, scopes, allowed, in_function)

### Arguments

- `node`: A `for` or `while` loop, a `let` or `try` block, or a generator, such as `x^2 for x ∈ values` inside a
  comprehension.
- `line`: The line of the most recent line marker.
- `scopes`: The names bound in each enclosing scope, innermost last.
- `allowed`: The global names the file may use.
- `in_function`: Whether `node` sits where an assignment binds a local.

### Returns

A named tuple `(problem, line)`: the first problem, or an empty `problem`, and the latest line marker seen.

### Method

Each construct opens a new scope. Julia reads the ranges of a loop or a generator, the condition of a `while` loop,
and the values of a `let` block before their own names exist, so check those parts first, then bind the loop,
generator, `let`, or `catch` names and the names the body assigns, and check the body. A `for` loop with two ranges
nests the second loop inside the first, so the second range sees the first name. A generator with two ranges reads
both ranges before either name exists. A `let` block and a generator are functions of their own, so an assignment
inside them binds a local even at the top level.

### Course references

None.
"""
function lint_scope(node::Expr, line::Int, scopes::Vector{Set{Symbol}}, allowed::Set{String},
    in_function::Bool)::NamedTuple

    # The new scope, inside the enclosing ones -
    bound = Set{Symbol}();
    inner = copy(scopes);
    push!(inner, bound);

    # A for loop: each range sees the loop names before it, and the body sees them all -
    if node.head == :for
        ranges = Any[node.args[1]];
        if node.args[1] isa Expr && node.args[1].head == :block
            ranges = node.args[1].args;
        end
        for k ∈ 1:length(ranges)
            if ranges[k] isa LineNumberNode
                continue;
            end
            if !(ranges[k] isa Expr && ranges[k].head == :(=))
                return (problem = "has a loop range that the lint cannot read", line = line);
            end
            found = lint_expression(ranges[k].args[2], line, inner, allowed, in_function);
            if found.problem != ""
                return found;
            end
            found = lint_target(ranges[k].args[1], found.line, inner, allowed, in_function, bound);
            if found.problem != ""
                return found;
            end
            line = found.line;
        end
        assigned_names!(bound, node.args[2]);
        return lint_expression(node.args[2], line, inner, allowed, in_function);
    end

    # A while loop: the condition belongs to the enclosing scope -
    if node.head == :while
        found = lint_expression(node.args[1], line, scopes, allowed, in_function);
        if found.problem != ""
            return found;
        end
        assigned_names!(bound, node.args[2]);
        return lint_expression(node.args[2], found.line, inner, allowed, in_function);
    end

    # A let block: each value sees the let names before it, and the body sees them all -
    if node.head == :let
        bindings = Any[node.args[1]];
        if node.args[1] isa Expr && node.args[1].head == :block
            bindings = node.args[1].args;
        end
        for k ∈ 1:length(bindings)
            binding = bindings[k];
            if binding isa LineNumberNode
                continue;
            end
            if binding isa Expr && binding.head == :(=)
                found = lint_expression(binding.args[2], line, inner, allowed, in_function);
                if found.problem != ""
                    return found;
                end
                line = found.line;
                binding = binding.args[1];
            end
            found = lint_target(binding, line, inner, allowed, true, bound);
            if found.problem != ""
                return found;
            end
            line = found.line;
        end
        assigned_names!(bound, node.args[2]);
        return lint_expression(node.args[2], line, inner, allowed, true);
    end

    # A try block: the try, catch, finally, and else blocks each open a scope, and the catch name belongs to the catch
    # block. A missing block is false -
    if node.head == :try
        for k ∈ 1:length(node.args)
            if k == 2 || node.args[k] isa Bool
                continue;
            end
            block = Set{Symbol}();
            if k == 3 && node.args[2] isa Symbol
                push!(block, node.args[2]);
            end
            assigned_names!(block, node.args[k]);
            block_scopes = copy(scopes);
            push!(block_scopes, block);
            found = lint_expression(node.args[k], line, block_scopes, allowed, in_function);
            if found.problem != ""
                return found;
            end
            line = found.line;
        end
        return (problem = "", line = line);
    end

    # A generator: list the ranges and the conditions of the if filters -
    conditions = Any[];
    ranges = Any[];
    specs = node.args[2:end];
    for k ∈ 1:length(specs)
        if specs[k] isa Expr && specs[k].head == :filter
            push!(conditions, specs[k].args[1]);
            append!(ranges, specs[k].args[2:end]);
        else
            push!(ranges, specs[k]);
        end
    end

    # Every range belongs to the enclosing scope. Then the names of the ranges are bound -
    for k ∈ 1:length(ranges)
        if !(ranges[k] isa Expr && ranges[k].head == :(=))
            return (problem = "has a generator range that the lint cannot read", line = line);
        end
        found = lint_expression(ranges[k].args[2], line, scopes, allowed, in_function);
        if found.problem != ""
            return found;
        end
        line = found.line;
    end
    for k ∈ 1:length(ranges)
        found = lint_target(ranges[k].args[1], line, inner, allowed, true, bound);
        if found.problem != ""
            return found;
        end
    end

    # The body and the conditions see the names of the ranges -
    assigned_names!(bound, node.args[1]);
    pushfirst!(conditions, node.args[1]);
    for k ∈ 1:length(conditions)
        found = lint_expression(conditions[k], line, inner, allowed, true);
        if found.problem != ""
            return found;
        end
        line = found.line;
    end
    return (problem = "", line = line);
end

"""
    lint_assignment(node, line, scopes, allowed, in_function)

### Arguments

- `node`: An assignment, such as `x = 1` or `weights[k] = 0.0`, or an updating assignment, such as `total += x`.
- `line`: The line of the most recent line marker.
- `scopes`: The names bound in each enclosing scope, innermost last.
- `allowed`: The global names the file may use.
- `in_function`: Whether `node` sits where an assignment binds a local.

### Returns

A named tuple `(problem, line)`: the first problem, or an empty `problem`, and the latest line marker seen.

### Method

An assignment outside a function would change a global, so it fails. An index target, such as `weights[k]`, is
checked as an expression. A name, a typed name, or a tuple of names is checked with `lint_target`; `assigned_names!`
has already bound its names. A field target, such as `book.cash = 0.0`, fails, because a track file defines no type
of its own and must not change the engine's books. A call target defines a function inside a function, which fails.
Then the value is checked.

### Course references

None.
"""
function lint_assignment(node::Expr, line::Int, scopes::Vector{Set{Symbol}}, allowed::Set{String},
    in_function::Bool)::NamedTuple

    # At the top level an assignment would change a global -
    if !in_function
        return (problem = "assigns a name outside a function", line = line);
    end

    # A field target changes a supplied object, and a call target defines a function -
    target = node.args[1];
    if target isa Expr && target.head == :. && length(target.args) == 2 && target.args[2] isa QuoteNode
        return (problem = "assigns the field $(target.args[2].value) of a supplied object", line = line);
    end
    function_target = target isa Expr && (target.head == :call || target.head == :where);
    if target isa Expr && target.head == :(::) && target.args[1] isa Expr && target.args[1].head == :call
        function_target = true;
    end
    if function_target
        return (problem = "defines a function inside a function", line = line);
    end

    # An index target is an expression. Other targets bind names -
    found = (problem = "", line = line);
    if target isa Expr && target.head == :ref
        found = lint_expression(target, line, scopes, allowed, in_function);
    else
        found = lint_target(target, line, scopes, allowed, in_function, Set{Symbol}());
    end
    if found.problem != ""
        return found;
    end

    # The value -
    return lint_expression(node.args[2], found.line, scopes, allowed, in_function);
end

"""
    lint_expression(node, line, scopes, allowed, in_function)

### Arguments

- `node`: A parsed expression, or a part of one.
- `line`: The line of the most recent line marker before `node`.
- `scopes`: The names bound in each enclosing scope, innermost last: parameters, assigned names, and loop,
  generator, `let`, and `catch` names. Empty at the top level.
- `allowed`: The global names the file may use: the allowlist, plus the file's own functions and constants.
- `in_function`: Whether `node` sits inside a function, a `let` block, or a generator, where an assignment binds a
  local. At the top level an assignment would change a global.

### Returns

A named tuple `(problem, line)`: the first problem in `node`, or an empty `problem`, and the latest line marker seen.

### Method

Walk the expression in order. Each name must be a local or on the allowlist (`lint_symbol`). Numbers, text, and
quoted symbols, such as `:buy`, are data. A macro call fails, except `@assert` inside a function with a condition and
an optional message that pass. Any expression kind that is not on `LINT_ALLOWED_HEADS` fails. A dot reads a field on
`LINT_ALLOWED_FIELDS`, qualifies a name on `LINT_BASE_NAMES` as `Base.name` or a name on `LINT_DATES_PREFIXED_NAMES`
as `Dates.name`, or broadcasts a call, as in `f.(x)`. The key of a keyword argument or of a named tuple names no
variable, so only its value is checked. Loops, blocks, generators, functions, and assignments go to `lint_scope`,
`lint_function`, and `lint_assignment`.

### Course references

None.
"""
function lint_expression(node, line::Int, scopes::Vector{Set{Symbol}}, allowed::Set{String},
    in_function::Bool)::NamedTuple

    # A name must be a local or on the allowlist -
    if node isa Symbol
        return (problem = lint_symbol(node, scopes, allowed), line = line);
    end

    # Numbers, text, characters, true, false, and nothing are data -
    if node isa Number || node isa AbstractString || node isa AbstractChar || isnothing(node)
        return (problem = "", line = line);
    end

    # A quoted symbol, such as :buy, is data: no allowed name turns a symbol into code -
    if node isa QuoteNode && node.value isa Symbol
        return (problem = "", line = line);
    end

    # A line marker moves the line -
    if node isa LineNumberNode
        return (problem = "", line = node.line);
    end
    if !(node isa Expr)
        return (problem = "holds a $(nameof(typeof(node))), which the lint does not allow", line = line);
    end

    # A macro call fails, except @assert with a condition and an optional message. The parser writes a backtick
    # command as Core.@cmd and a string such as r"x" as a macro call, so these fail too. The condition and the message
    # of @assert run as code inside the function, so each one must pass -
    if node.head == :macrocall
        if length(node.args) >= 2 && node.args[2] isa LineNumberNode
            line = node.args[2].line;
        end
        is_assert = node.args[1] isa Symbol && String(node.args[1]) in LINT_ALLOWED_MACROS;
        if is_assert && in_function && length(node.args) >= 3 && length(node.args) <= 4
            for k ∈ 3:length(node.args)
                found = lint_expression(node.args[k], line, scopes, allowed, in_function);
                if found.problem != ""
                    return found;
                end
                line = found.line;
            end
            return (problem = "", line = line);
        end
        return (problem = "uses the macro $(node.args[1]), which the lint does not allow", line = line);
    end

    # Every other expression kind must be on the list -
    head = node.head;
    if !(head in LINT_ALLOWED_HEADS)
        return (problem = "uses a $(head) expression, which the lint does not allow", line = line);
    end

    # Loops, let and try blocks, and generators open a scope -
    if head == :for || head == :while || head == :let || head == :try || head == :generator
        return lint_scope(node, line, scopes, allowed, in_function);
    end

    # An anonymous function, such as x -> 2x, or the function of a do block, opens a function scope -
    if head == :->
        parameters = Any[node.args[1]];
        if node.args[1] isa Expr && node.args[1].head == :tuple
            parameters = node.args[1].args;
        end
        signature = Expr(:call, Symbol("anonymous function"), parameters...);
        return lint_function(signature, node.args[2], line, scopes, allowed);
    end

    # An assignment or an updating assignment -
    if head == :(=) || head in LINT_UPDATE_HEADS
        return lint_assignment(node, line, scopes, allowed, in_function);
    end

    # A dot: a field read, a Base name, or a broadcast call -
    if head == :. && length(node.args) == 2 && node.args[2] isa QuoteNode && node.args[2].value isa Symbol
        name = node.args[2].value;

        # Base.name passes only for a name on the Base list, so Base.strip passes and Base.run fails -
        if node.args[1] === :Base && !is_local_name(:Base, scopes)
            if String(name) in LINT_BASE_NAMES
                return (problem = "", line = line);
            end
            return (problem = "uses Base.$(name), which is not on the allowlist", line = line);
        end

        # Dates.name passes only for a name on the Dates list, so Dates.month passes and Dates.now fails -
        if node.args[1] === :Dates && !is_local_name(:Dates, scopes)
            if String(name) in LINT_DATES_PREFIXED_NAMES
                return (problem = "", line = line);
            end
            return (problem = "uses Dates.$(name), which is not on the allowlist", line = line);
        end

        # A field read checks the object, then the field. Any other module prefix, such as Statistics., fails as a
        # name -
        found = lint_expression(node.args[1], line, scopes, allowed, in_function);
        if found.problem != ""
            return found;
        end
        if String(name) in LINT_ALLOWED_FIELDS
            return found;
        end
        return (problem = "reads the field $(name), which is not on the allowlist", line = found.line);
    end
    if head == :. && !(length(node.args) == 2 && node.args[2] isa Expr && node.args[2].head == :tuple)
        return (problem = "uses a dot expression that the lint cannot read", line = line);
    end

    # A keyword argument, such as by = f in sort(x; by = f), names no variable: check its value -
    if head == :kw
        return lint_expression(node.args[2], line, scopes, allowed, in_function);
    end

    # A named tuple field, such as a in (a = 1,), names no variable either -
    if head == :tuple
        for k ∈ 1:length(node.args)
            part = node.args[k];
            if part isa Expr && part.head == :(=) && length(part.args) == 2 && part.args[1] isa Symbol
                part = part.args[2];
            end
            found = lint_expression(part, line, scopes, allowed, in_function);
            if found.problem != ""
                return found;
            end
            line = found.line;
        end
        return (problem = "", line = line);
    end

    # Every other expression on the list checks its parts in order -
    for k ∈ 1:length(node.args)
        found = lint_expression(node.args[k], line, scopes, allowed, in_function);
        if found.problem != ""
            return found;
        end
        line = found.line;
    end
    return (problem = "", line = line);
end

"""
    is_literal(node) -> Bool

### Arguments

- `node`: The value of a constant, as parsed.

### Returns

`true` when `node` is a plain value: a number, a string, a character, a quoted symbol such as `:call`, or a list or a
tuple of plain values, such as `["SPY", "QQQ"]`.

### Method

Julia computes a constant's value when the file loads. A plain value runs no code, so a constant cannot run code at
load. A negative number, such as `-0.25`, is parsed as one number.

### Course references

None.
"""
function is_literal(node)::Bool
    # A number, a string, a character, or a quoted symbol -
    if node isa Number || node isa String || node isa Char || (node isa QuoteNode && node.value isa Symbol)
        return true;
    end

    # A list or a tuple, when each entry is a plain value -
    if node isa Expr && (node.head == :vect || node.head == :tuple)
        for k ∈ 1:length(node.args)
            if !is_literal(node.args[k])
                return false;
            end
        end
        return true;
    end
    return false;
end

"""
    syntax_depth(text) -> Int

### Arguments

- `text`: The text of a Julia file.

### Returns

The number of levels of the deepest branch of the file's parse tree, from the file itself down to one token.

### Method

Parse `text` with Julia's parser, `Base.JuliaSyntax`, called directly so that it never falls back to the older
parser. Visit the parse tree with a list of the nodes still to visit, not with recursion, so that a deep tree cannot
run out of stack here. Parentheses are nodes of this tree, so `((x))` is two levels deeper than `x`. Very deep text
makes the parser itself run out of stack; the error reaches `lint_submission`, which sends the file to the
instructor.

### Course references

None.
"""
function syntax_depth(text::String)::Int
    # Parse the whole file into a tree of syntax nodes -
    tree = Base.JuliaSyntax.parseall(Base.JuliaSyntax.GreenNode, text; ignore_errors = true);

    # Visit each node with its depth, and keep the deepest -
    to_visit = Any[(tree, 1)];
    deepest = 0;
    while !isempty(to_visit)
        visit = pop!(to_visit);
        node = visit[1];
        depth = visit[2];
        deepest = max(deepest, depth);
        children = Base.JuliaSyntax.children(node);
        if !isnothing(children)
            for k ∈ 1:length(children)
                push!(to_visit, (children[k], depth + 1));
            end
        end
    end
    return deepest;
end

"""
    lint_track_file(path, track, lint_names)

### Arguments

- `path`: The submitted track file in the working copy.
- `track`: The track named in the submission.
- `lint_names`: The names from `lint_name_lists`, and on the Expert track the names from `supplied_names`.

### Returns

An empty string when the file passes, or a message that names the line and the problem.

### Method

A file whose parse tree nests more than `LINT_MAX_DEPTH` levels deep fails (`syntax_depth`). Then parse the file
without running it. A line that ends with `end;` holds a `toplevel` expression, so read the parts of each one. A
syntax error fails. Each top-level expression must be a docstring of plain text, a long-form `function` definition,
a plain `using Dates` line, or, on Expert, a constant: `const NAME = value`, where the value is plain (`is_literal`).
A docstring with `\$(...)` interpolation or a string macro fails, because it runs code while the file loads. Each
function must pass `lint_function`: every name is a local, a function or constant of the file, or on the allowlist.
On Standard and Advanced, each function must be one of the track's starter functions. On Expert, a new helper or
constant must not reuse a name that the supplied code already defines.

### Course references

None.
"""
function lint_track_file(path::String, track::String, lint_names::Dict{String,Set{String}})::String
    # A file that nests too deeply could be parsed differently by the checker, so it fails before the parse -
    text = read(path, String);
    if syntax_depth(text) > LINT_MAX_DEPTH
        return "nests its expressions more than $(LINT_MAX_DEPTH) levels deep.";
    end

    # Parse the whole file, and list its top-level expressions, with the parts of each toplevel expression -
    parsed = Meta.parseall(text; filename = path);
    nodes = Any[];
    for k ∈ 1:length(parsed.args)
        if parsed.args[k] isa Expr && parsed.args[k].head == :toplevel
            append!(nodes, parsed.args[k].args);
        else
            push!(nodes, parsed.args[k]);
        end
    end

    # The file may call its own functions and read its own constants, up to the first syntax error -
    allowed = union(LINT_BASE_NAMES, LINT_LIBRARY_NAMES, LINT_SUPPLIED_NAMES);
    for k ∈ 1:length(nodes)
        definition = nodes[k];
        if definition isa Expr && (definition.head == :error || definition.head == :incomplete)
            break;
        end
        if definition isa Expr && definition.head == :macrocall && definition.args[1] == GlobalRef(Core, Symbol("@doc"))
            definition = definition.args[end];
        end
        if definition isa Expr && definition.head == :function
            name = defined_function_name(definition.args[1]);
            if !isnothing(name)
                push!(allowed, String(name));
            end
        elseif definition isa Expr && definition.head == :const && definition.args[1] isa Expr &&
            definition.args[1].head == :(=) && definition.args[1].args[1] isa Symbol
            push!(allowed, String(definition.args[1].args[1]));
        end
    end

    # Check each top-level expression in order -
    track_name = titlecase(track);
    line = 0;
    for k ∈ 1:length(nodes)
        node = nodes[k];
        if node isa LineNumberNode
            line = node.line;
            continue;
        end

        # A syntax error fails, because the lint cannot tell how the checker would read the text -
        if node isa Expr && (node.head == :error || node.head == :incomplete)
            return "line $(line) has a syntax error.";
        end

        # A docstring with nothing after it is text -
        if node isa String
            continue;
        end

        # A docstring must be plain text, because interpolation runs code while the file loads -
        definition = node;
        if node isa Expr && node.head == :macrocall && node.args[1] == GlobalRef(Core, Symbol("@doc"))
            if !(node.args[3] isa String)
                return "line $(line) has a docstring that is not plain text, such as one with \$(...) interpolation.";
            end
            definition = node.args[end];
        end

        # A function: its signature and body must pass, then its name must belong to the track -
        if definition isa Expr && definition.head == :function
            body = nothing;
            if length(definition.args) >= 2
                body = definition.args[2];
            end
            found = lint_function(definition.args[1], body, line, Set{Symbol}[], allowed);
            if found.problem != ""
                return "line $(found.line) $(found.problem).";
            end
            name = defined_function_name(definition.args[1]);
            if isnothing(name)
                return "line $(line) defines a function without a plain name.";
            end
            if !(String(name) in lint_names[track])
                if track != "expert"
                    return "line $(line) defines $(name), which is not one of the $(track_name) functions.";
                elseif String(name) in lint_names["supplied"]
                    return "line $(line) defines $(name), which replaces a name of the supplied code.";
                end
            end
            continue;
        end

        # On Expert, a constant with a plain new name and a plain value -
        if definition isa Expr && definition.head == :const
            if track != "expert"
                return "line $(line) defines a constant, which only the Expert track allows.";
            end
            assignment = definition.args[1];
            if !(assignment isa Expr && assignment.head == :(=) && assignment.args[1] isa Symbol)
                return "line $(line) defines a constant without a plain name.";
            end
            if String(assignment.args[1]) in lint_names["supplied"]
                return "line $(line) defines the constant $(assignment.args[1]), which replaces a name of the " *
                    "supplied code.";
            end
            if !is_literal(assignment.args[2])
                return "line $(line) defines the constant $(assignment.args[1]) with a value that is not a plain " *
                    "value, such as 0.25 or [\"SPY\", \"QQQ\"].";
            end
            continue;
        end

        # A plain using Dates line passes on every track. Include.jl already loads Dates, so the line changes nothing -
        if definition isa Expr && definition.head == :using && length(definition.args) == 1 &&
            definition.args[1] isa Expr && definition.args[1].head == :. && definition.args[1].args == Any[:Dates]
            continue;
        end

        # Anything else at the top level fails -
        kind = string(nameof(typeof(definition)));
        if definition isa Expr
            kind = "$(definition.head) expression";
        end
        return "line $(line) holds a top-level $(kind), which is not a docstring of plain text, a function " *
            "definition, a using Dates line, or an Expert constant.";
    end
    return "";
end

"""
    lint_submission(work, track, lint_names)

### Arguments

- `work`: The working copy with the submitted files.
- `track`: The track named in the submission.
- `lint_names`: The names from `lint_name_lists` and `supplied_names`.

### Returns

An empty string when both files pass, or a message for the grading CSV that names the file and the expression.

### Method

Lint the track file with `lint_track_file`, and check that `config/funds.toml` parses as TOML. When the lint stops
with an error, the file fails the lint, so that the instructor reviews it. The fund settings hold
no code, so parsing is the whole check.

### Course references

None.
"""
function lint_submission(work::String, track::String, lint_names::Dict{String,Set{String}})::String
    # The track file holds only docstrings and the allowed functions. A file that makes the lint stop, such as one
    # nested so deeply that the parser runs out of stack, goes to the instructor too -
    file = "src/$(titlecase(track)).jl";
    problem = "";
    try
        problem = lint_track_file(joinpath(work, file), track, lint_names);
    catch err
        if err isa InterruptException
            rethrow();
        end
        problem = "could not be linted ($(nameof(typeof(err)))).";
    end
    if problem != ""
        return "Lint failed: $(file) $(problem) Send this submission to the instructor.";
    end

    # The fund settings parse as plain TOML -
    if TOML.tryparsefile(joinpath(work, "config", "funds.toml")) isa TOML.ParserError
        return "Lint failed: config/funds.toml is not valid TOML. Send this submission to the instructor.";
    end
    return "";
end

"""
    run_nightly_checker(work, environment; timeout)

### Arguments

- `work`: Temporary working copy with the submitted inputs.
- `environment`: Runtime variables passed to the checker.
- `timeout`: Maximum checker runtime in seconds.

### Returns

An empty string on success or a short diagnostic for the grading CSV.

### Method

Start the checker in a detached process. Keep the checker's report for parsing and discard its console output.
On Unix, terminate any remaining members of the process group after the run.

### Course references

None.
"""
function run_nightly_checker(work::String, environment::Dict{String,String};
    timeout::Real = GRADING_TIMEOUT_SECONDS)::String

    # Use the current Julia executable and the trusted working copy's environment -
    command = Cmd(`$(Base.julia_cmd()) --project=. --startup-file=no check_submission.jl`;
        dir = work, detach = true, ignorestatus = true);
    process = run(pipeline(setenv(command, environment); stdin = devnull, stdout = devnull, stderr = devnull);
        wait = false);
    pid = 0;
    try
        pid = getpid(process);
    catch
        # A child that already exited may no longer have a process ID -
    end
    status = :ok;
    try
        status = timedwait(() -> process_exited(process), timeout; pollint = 0.1);
    finally
        # Use the process group on Unix so a subprocess of the checker cannot outlive this run -
        if Sys.isunix() && pid > 0
            ccall(:kill, Cint, (Cint, Cint), -Cint(pid), Cint(Base.SIGKILL));
        end
        if process_running(process)
            try
                kill(process, Base.SIGKILL);
            catch
                # Exit and cleanup can race when the checker completes at the time limit -
            end
        end
        wait(process);
    end

    if status == :timed_out
        return "Checker exceeded its 10-minute time limit.";
    elseif !success(process)
        return "Checker stopped before completing its report.";
    end
    return "";
end

"""Read scores and failed check names from the report produced during this run."""
function read_nightly_report(work::String, track::String)::NamedTuple
    # Keep raw error details out of the CSV. A student's code can put arbitrary text in an exception -
    folder = joinpath(work, "results");
    path = joinpath(folder, "Report.md");
    if islink(folder) || islink(path) || !isfile(path) || filesize(path) > 1_048_576
        throw(ArgumentError("The checker did not write a readable report."));
    end

    # Read the fixed report fields and check that their totals agree -
    report = read(path, String);
    track_match = match(r"(?m)^track: (standard|advanced|expert)$", report);
    counts = match(r"(?m)^checks: ([0-9]+)/([0-9]+)$", report);
    grade = match(r"(?m)^score: (0|1|2|3 or 4)$", report);
    if isnothing(track_match) || track_match.captures[1] != track || isnothing(counts) || isnothing(grade)
        throw(ArgumentError("The checker report does not identify its track and score."));
    end
    passed = parse(Int, counts.captures[1]);
    total = parse(Int, counts.captures[2]);
    score = String(grade.captures[1]);
    if passed > total || (score == "3 or 4" && (passed != total || total == 0))
        throw(ArgumentError("The checker report has inconsistent totals."));
    end

    # The report lists every check of the track. Only a setup error, which stops the checks, writes none -
    setup_error = occursin(r"(?m)^Setup error: ", report);
    if !(total == GRADING_CHECK_COUNTS[track] || (setup_error && total == 0 && score == "0"))
        throw(ArgumentError("The checker report does not list the $(GRADING_CHECK_COUNTS[track]) checks of its track."));
    end
    if score == "3 or 4"
        score = "4-eligible";
    end

    # Failed check names identify the next step without copying runtime text into the CSV -
    failures = String[];
    for entry ∈ eachmatch(r"(?m)^- FAIL ([^—\r\n]+) —", report)
        push!(failures, Base.strip(entry.captures[1]));
    end
    if setup_error
        push!(failures, "Track source or fund settings could not load.");
    end
    return (track = track, checks_passed = passed, checks_total = total, check_score = score,
        failing_checks = join(failures, " | "));
end

"""
Grade one downloaded ZIP in a fresh copy of the supplied project. A submission that fails the lint never reaches the
checker: its row scores `lint-failed` and names the expression, so the instructor reviews it.
"""
function grade_archive(zip::String, identity::NamedTuple, root::String, python::String,
    lint_names::Dict{String,Set{String}})::NamedTuple
    # Return a row for rejected archives and checker errors as well as completed checks -
    work = mktempdir();
    track = "unavailable";
    failure = "Could not prepare the grading copy.";
    try
        if islink(zip)
            failure = "The downloaded ZIP must be a local file.";
        else
            copy_grading_files(root, work);
            environment = grading_environment(work);
            extractor = joinpath(@__DIR__, "extract_submission.py");
            command = ignorestatus(`$python -I $extractor $zip $work`);
            response = Base.strip(read(pipeline(setenv(command, environment); stdin = devnull, stderr = devnull), String));
            extraction = match(r"^track=(standard|advanced|expert)$", response);
            if isnothing(extraction)
                if isempty(response)
                    failure = "ZIP could not be read. Rebuild the submission with submit.jl.";
                else
                    failure = response;
                end
            else
                track = String(extraction.captures[1]);

                # Lint the track file and the fund settings before any student code runs. The Expert names are
                # collected once a night, at the first Expert submission -
                failure = "Could not lint the submission.";
                if track == "expert" && !haskey(lint_names, "supplied")
                    lint_names["supplied"] = supplied_names(root);
                end
                problem = lint_submission(work, track, lint_names);
                if !isempty(problem)
                    return merge(identity, (track = track, checks_passed = 0, checks_total = 0,
                        check_score = "lint-failed", failing_checks = problem));
                end
                failure = "Could not start the checker.";
                issue = run_nightly_checker(work, environment);
                if isempty(issue)
                    failure = "The checker report could not be read.";
                    return merge(identity, read_nightly_report(work, track));
                end
                failure = issue;
            end
        end
    catch err
        # The grading CSV records controlled messages, even when a subprocess cannot start -
        if err isa InterruptException
            rethrow();
        end
        failure = "$(chop(failure; tail = 1)) ($(nameof(typeof(err)))).";
    finally
        rm(work; recursive = true, force = true);
    end
    return merge(identity, (track = track, checks_passed = 0, checks_total = 0, check_score = "0",
        failing_checks = failure));
end

"""
    archive_release(zip, python)

### Arguments

- `zip`: One ZIP downloaded from Canvas.
- `python`: The path to Python 3.

### Returns

The release named in the ZIP's RELEASE.txt, `"2026.1"` for a ZIP without RELEASE.txt, or `""` when the ZIP is a link
or cannot be read.

### Method

Run `extract_submission.py --release`, which reads RELEASE.txt without copying any file of the ZIP.

### Course references

None.
"""
function archive_release(zip::String, python::String)::String
    # A link or an unreadable ZIP goes to this release's grader, which writes the row that explains the problem -
    if islink(zip)
        return "";
    end
    extractor = joinpath(@__DIR__, "extract_submission.py");
    command = ignorestatus(`$python -I $extractor --release $zip`);
    response = Base.strip(read(pipeline(command; stdin = devnull, stderr = devnull), String));
    found = match(r"^release=(\d{4}\.\d+)$", response);
    if isnothing(found)
        return "";
    end
    return String(found.captures[1]);
end

"""
    release_checkout(release, folder, root)

### Arguments

- `release`: An earlier release, such as `"2026.1"`.
- `folder`: A temporary folder for the copy.
- `root`: The instructor's checkout, a git repository that holds the release's tag.

### Returns

The path to a copy of the files of the tag `practicum-cheme-4660-5660-<release>`, inside `folder`.

### Errors

An `ArgumentError` when the checkout has no tag for the release.

### Method

Read the tag into a temporary git index, and write its files with `git checkout-index`. Unlike `git archive`, this
keeps the `instructor` folder, which holds the release's grader. The checkout's own index and files do not change.

### Course references

None.
"""
function release_checkout(release::String, folder::String, root::String)::String
    # Stop when the checkout has no tag for the release -
    tag = GRADING_TAG_PREFIX * release;
    commit = tag * "^{commit}";
    found = run(pipeline(ignorestatus(`git -C $root rev-parse --verify --quiet $commit`); stdout = devnull,
        stderr = devnull));
    if found.exitcode != 0
        throw(ArgumentError("No grader for release $(release): the checkout has no tag $(tag)."));
    end

    # Write the tag's files through an index of their own -
    tree = joinpath(folder, release);
    environment = copy(ENV);
    environment["GIT_INDEX_FILE"] = joinpath(folder, "$(release).index");
    run(pipeline(setenv(`git -C $root read-tree $tag`, environment); stdout = devnull));
    run(pipeline(setenv(`git -C $root checkout-index --all --prefix=$(tree)/`, environment); stdout = devnull));
    return tree;
end

"""
    grade_release(filenames, downloads, release, tree, date)

### Arguments

- `filenames`: The Canvas filenames of the ZIPs that one earlier release built, sorted.
- `downloads`: The folder of the Canvas downloads.
- `release`: The earlier release, such as `"2026.1"`.
- `tree`: A copy of the files of that release. An empty string means that no copy could be made.
- `date`: Date of this grading batch.

### Returns

A `DataFrame` with one row for each ZIP, in the order of `filenames`, from that release's own grader. When that
grader cannot finish, each ZIP gets a row that says so.

### Method

Copy the ZIPs into a folder of the tree, run the tree's `instructor/grading/grade_night.jl` on that folder, and read
the `checks.csv` it writes.

### Course references

None.
"""
function grade_release(filenames::Vector{String}, downloads::String, release::String, tree::String,
    date::Date)::DataFrame
    rows = DataFrame(filename = String[], student = String[], canvas_name = String[], track = String[],
        checks_passed = Int[], checks_total = Int[], check_score = String[], failing_checks = String[],
        release = String[]);

    # Run the release's own grader on a folder that holds only that release's ZIPs -
    path = "";
    if !isempty(tree)
        folder = joinpath(tree, "canvas-downloads");
        mkpath(folder);
        for k ∈ 1:length(filenames)
            cp(joinpath(downloads, filenames[k]), joinpath(folder, filenames[k]));
        end
        script = joinpath(tree, "instructor", "grading", "grade_night.jl");
        command = `$(Base.julia_cmd()) --project=$(tree) --startup-file=no $script $folder $(string(date))`;
        process = run(pipeline(ignorestatus(command); stdin = devnull, stdout = devnull, stderr = devnull));
        written = joinpath(tree, "instructor", "grading", "output", string(date), "checks.csv");
        if process.exitcode == 0 && isfile(written)
            path = written;
        end
    end

    # The grader writes one row for each ZIP, sorted by filename. An empty cell reads as missing -
    if !isempty(path)
        checks = CSV.read(path, DataFrame; types = Dict(:student => String, :canvas_name => String,
            :track => String, :checks_passed => Int, :checks_total => Int, :check_score => String,
            :failing_checks => String));
        if nrow(checks) == length(filenames)
            for k ∈ 1:nrow(checks)
                row = checks[k, :];
                push!(rows, (filenames[k], coalesce(row.student, ""), coalesce(row.canvas_name, ""),
                    coalesce(row.track, ""), row.checks_passed, row.checks_total, coalesce(row.check_score, ""),
                    coalesce(row.failing_checks, ""), release));
            end
            return rows;
        end
    end

    # Without the release's grader, each ZIP gets a row that sends it to the instructor -
    for k ∈ 1:length(filenames)
        identity = canvas_identity(filenames[k]);
        push!(rows, (filenames[k], identity.student, identity.canvas_name, "unavailable", 0, 0, "0",
            "Could not grade with the grader of release $(release). Grade this ZIP by hand.", release));
    end
    return rows;
end

"""
    grade_night(downloads, date; root, releases)

### Arguments

- `downloads`: Folder of ZIP files downloaded from Canvas.
- `date`: Date of this grading batch.
- `root`: Instructor checkout with the supplied practicum files.
- `releases`: Copies of the files of earlier releases, by release. A release that is not listed is copied from its
  tag in `root`.

### Returns

The path to `instructor/grading/output/YYYY-MM-DD/checks.csv`.

### Method

Run each ZIP of this release through the trusted checker, and the ZIPs of each earlier release through that release's
own grader. Write one row per download, sorted by filename, with the release that built the ZIP.

### Course references

None.
"""
function grade_night(downloads::String, date::Date; root::String = GRADING_ROOT,
    releases::Dict{String,String} = Dict{String,String}())::String
    # The ZIP parser uses Python's standard library. The checker runs in Julia -
    python = Sys.which("python3");
    if isnothing(python)
        throw(ArgumentError("Install Python 3 to read the downloaded ZIPs."));
    end
    if !isdir(downloads)
        throw(ArgumentError("Choose the folder that contains the Canvas ZIP downloads."));
    end
    grades = DataFrame(filename = String[], student = String[], canvas_name = String[], track = String[],
        checks_passed = Int[], checks_total = Int[], check_score = String[], failing_checks = String[],
        release = String[]);

    # The lint reads the track names from the trusted starters -
    lint_names = lint_name_lists(root);

    # Grade all ZIP files even when one submission cannot be read. The ZIPs of an earlier release wait for its grader -
    earlier = Dict{String,Vector{String}}();
    for filename ∈ sort(readdir(downloads))
        zip = joinpath(downloads, filename);
        if !endswith(lowercase(filename), ".zip") || !(isfile(zip) || islink(zip))
            continue;
        end
        identity = canvas_identity(filename);
        if isnothing(identity)
            push!(grades, (filename, "", "", "unavailable", 0, 0, "0", "Use the original Canvas download filename.",
                ""));
            continue;
        end
        release = archive_release(zip, python);
        if isempty(release) || release == GRADING_RELEASE
            row = grade_archive(zip, identity, root, python, lint_names);
            push!(grades, merge((filename = filename,), row, (release = release,)));
        else
            if !haskey(earlier, release)
                earlier[release] = String[];
            end
            push!(earlier[release], filename);
        end
    end

    # Grade the ZIPs of each earlier release with the grader of that release's tag -
    folder = mktempdir();
    try
        for release ∈ sort(collect(keys(earlier)))
            tree = get(releases, release, "");
            if isempty(tree)
                try
                    tree = release_checkout(release, folder, root);
                catch err
                    if !(err isa ArgumentError || err isa ProcessFailedException)
                        rethrow();
                    end
                    tree = "";
                end
            end
            append!(grades, grade_release(earlier[release], downloads, release, tree, date));
        end
    finally
        rm(folder; recursive = true, force = true);
    end

    # One row per download, sorted by filename -
    sort!(grades, :filename);
    select!(grades, Not(:filename));

    # Replace the previous table once the new batch has been written -
    output = joinpath(root, "instructor", "grading", "output", string(date));
    mkpath(output);
    path = joinpath(output, "checks.csv");
    (temporary, io) = mktemp(output);
    try
        CSV.write(io, grades);
        close(io);
        Base.Filesystem.rename(temporary, path);
    finally
        if isopen(io)
            close(io);
        end
        if isfile(temporary)
            rm(temporary);
        end
    end
    return path;
end

"""Run the nightly grading command and return its exit code."""
function grading_main(arguments::Vector{String})::Int
    # Read the Canvas download folder and the batch date -
    if length(arguments) != 2 || !occursin(r"^\d{4}-\d{2}-\d{2}$", arguments[2])
        println(stderr, "Usage: julia --project=. instructor/grading/grade_night.jl <Canvas ZIP folder> <YYYY-MM-DD>");
        return 1;
    end
    date = tryparse(Date, arguments[2], dateformat"yyyy-mm-dd");
    if isnothing(date)
        println(stderr, "Choose a valid YYYY-MM-DD grading date.");
        return 1;
    end
    try
        println("Wrote ", grade_night(arguments[1], date));
    catch err
        if err isa ArgumentError
            println(stderr, err.msg);
        else
            println(stderr, "Could not finish grading or write checks.csv.");
        end
        return 1;
    end
    return 0;
end

if abspath(PROGRAM_FILE) == @__FILE__
    exit(grading_main(ARGS));
end
