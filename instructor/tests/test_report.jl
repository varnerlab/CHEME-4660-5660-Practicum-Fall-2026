# Tests of the fund report (src/Svg.jl and src/Report.jl): the charts are well-formed SVG, and the report is one
# self-contained HTML file with the five gates and one chart per backtest, stress test, and paper test.
#
# The engine (Task 8) and the stress test (Task 9) are built later, so the results come from the hand-built fixture in
# fixtures/report_results.jl, in the shapes the plan pins for backtest, benchmarks_real, stress, and gates. The paper log
# is written in the format of src/Paper.jl. The XML checks use the strict parser of Python's standard library.
using DataFrames, Dates

include(joinpath(@__DIR__, "fixtures", "report_results.jl"))
include(joinpath(_ROOT, "test", "paper_log_checks.jl"))

# Is the text well-formed XML? The report and its charts must pass the strict parser of Python's standard library -
function report_parses_as_xml(text::String)::Bool
    path = joinpath(mktempdir(), "check.xml")
    write(path, text)
    code = "import sys, xml.etree.ElementTree as ET; ET.parse(sys.argv[1])"
    return success(pipeline(`python3 -I -c $code $path`; stderr = devnull))
end

# The five gate names of the plan, with the comparison of the Standard track -
report_gate_names = ["Median Sharpe", "Median maximum drawdown", "Failure rate", "Median terminal wealth versus 60/40",
    "Median NPV"]

@testset "svg_lines" begin
    series = [[100_000.0, 101_500.0, 99_800.0, 104_250.0], [100_000.0, 100_900.0, 101_200.0, 102_000.0]]
    svg = svg_lines(series, ["fund_a", "SPY"], ["#2a78d6", "var(--s2, #eb6834)"]; title = "Wealth of A & B <test>",
        ylabel = "Wealth (USD)")
    @test startswith(svg, "<svg")
    @test count("<svg", svg) == 1
    @test report_parses_as_xml(svg)
    @test occursin("Wealth of A &amp; B &lt;test&gt;", svg)

    # A date axis, and a chart of one point -
    dates = [Date(2025, 1, 2), Date(2025, 1, 3), Date(2025, 1, 6), Date(2025, 1, 7)]
    @test report_parses_as_xml(svg_lines(series, ["fund_a", "SPY"], ["#2a78d6", "#eb6834"]; title = "Dated",
        ylabel = "Wealth (USD)", dates = dates))
    @test report_parses_as_xml(svg_lines([[100_000.0]], ["fund_a"], ["#2a78d6"]; title = "One day",
        ylabel = "Wealth (USD)"))

    # A NaN breaks the line instead of breaking the file -
    @test report_parses_as_xml(svg_lines([[1.0, NaN, 3.0]], ["x"], ["#2a78d6"]; title = "Gap", ylabel = "USD"))

    # Lists of different lengths are refused -
    @test_throws ArgumentError svg_lines([[1.0, 2.0]], ["a", "b"], ["#000000"]; title = "x", ylabel = "y")
    @test_throws ArgumentError svg_lines([[1.0, 2.0], [1.0]], ["a", "b"], ["#000000", "#111111"]; title = "x",
        ylabel = "y")
    @test_throws ArgumentError svg_lines([[1.0, 2.0]], ["a"], ["#000000"]; title = "x", ylabel = "y",
        dates = [Date(2025, 1, 2)])
end

@testset "svg_fan" begin
    dir = mktempdir()
    results = report_results(joinpath(dir, "paper"))
    percentiles = results.funds[1].stress.percentiles
    svg = svg_fan(percentiles; title = "Stress test of fund_a")
    @test startswith(svg, "<svg")
    @test report_parses_as_xml(svg)
    @test report_parses_as_xml(svg_fan(percentiles; title = "With the start", reference = 100_000.0))

    # The columns must match the percentile levels, and every value must be a number -
    @test_throws ArgumentError svg_fan(zeros(10, 4); title = "x")
    with_nan = copy(percentiles)
    with_nan[10, 3] = NaN
    @test_throws ArgumentError svg_fan(with_nan; title = "x")
end

@testset "count_text and exact_text" begin
    @test count_text(1, "note", "notes") == "1 note"
    @test count_text(0, "note", "notes") == "0 notes"
    @test count_text(2, "order is", "orders are") == "2 orders are"
    @test exact_text(398.0, 0, 6) == "398"
    @test exact_text(1500.25, 0, 6) == "1,500.25"
    @test exact_text(812.5, 0, 6) == "812.5"
    @test exact_text(0.9998, 2, 4) == "0.9998"
    @test exact_text(342.1, 2, 4) == "342.10"
    @test exact_text(141.0612345, 2, 4) == "141.0612"
end

@testset "write_report" begin
    dir = mktempdir()
    results = report_results(joinpath(dir, "paper"))
    path = joinpath(dir, "results", "FundReport.html")
    @test write_report(path, results) == path
    @test isfile(path)
    html = read(path, String)

    # One file with no outside resource. Plain hyperlinks are allowed -
    @test !occursin("src=\"http", html)
    @test !occursin(r"<link[^>]*http"i, html)
    @test !occursin("<script src=", html)
    @test !occursin("@import", html)
    @test !occursin("url(", html)

    # The five gates, one chart per backtest and stress test of each fund and one for the paper test -
    for name ∈ report_gate_names
        @test occursin(name, html)
    end
    @test count("<svg", html) == 5

    # The report and every chart are well-formed, so that an unescaped note cannot break the page -
    @test report_parses_as_xml(html)
    @test occursin("150 (&lt; 200)", html)

    # Light and dark mode, and print -
    @test occursin("prefers-color-scheme: dark", html)
    @test occursin("@media print", html)

    # The cover names both funds, the track, and the deployed fund -
    @test occursin("fund_a", html) && occursin("fund_b", html)
    @test occursin("Standard track", html)
    @test occursin("Deployed", html)

    # The option trades show the gap for an archive ticker (AAPL calls) and say when a ticker is not in the archive -
    @test occursin("-0.97%", html)
    @test occursin("not in the archive", html)

    # The paper test shows the partial fills, the orders with no fill, the order never placed, the order outside the
    # ticket, and the income. The four counts of the summary add up to the 9 orders of the log -
    @test occursin("The fills log holds 9 orders: 3 matched orders filled in full, 2 filled in part, 2 did not fill, " *
        "and 2 orders are not matched.", html)
    @test count("<span class=\"pill warn\">! Partly filled</span>", html) == 2
    @test occursin("<span class=\"pill bad\">✗ Not filled (expired)</span>", html)
    @test occursin("<span class=\"pill bad\">✗ Not filled (canceled)</span>", html)
    @test occursin("<span class=\"pill bad\">✗ Not placed</span>", html)
    @test count("<span class=\"pill bad\">✗ Not matched</span>", html) == 2
    @test count("<span class=\"pill good\">✓ Filled</span>", html) == 4
    @test occursin("14.62", html)

    # A fractional USDG order shows its quantities, its limit, and its average fill with the decimals they need -
    @test occursin(">1,500.25<", html)
    @test occursin(">812.5<", html)
    @test occursin(">0.9998<", html)
    @test occursin(">0.9997<", html)

    # The comparison row is the median of comparison_terminal, not of the 60/40 benchmark, and 60/40 is listed once -
    stress_a = results.funds[1].stress
    @test occursin("60/40 (the comparison fund)</td><td class=\"num\">" *
        money_text(median(stress_a.comparison_terminal), 0), html)
    @test !occursin(money_text(median(stress_a.benchmarks["60/40"]), 0), html)
    @test count("(the comparison fund)", html) == 2

    # The archive's ticker count and sessions come from the data -
    @test occursin("For the 31 tickers of the course options archive", html)
    @test occursin("from 2026-04-13 to 2026-11-06", html)
    @test occursin("Contract quotes", html)

    # A count takes the plural for two -
    @test occursin("The engine wrote 2 notes in the backtest of fund_a:", html)

    # Growth rates, never the other name -
    @test !occursin("log return", lowercase(html))
end

@testset "write_report with missing results" begin
    dir = mktempdir()
    results = report_results(joinpath(dir, "paper"); partial = true)
    path = joinpath(dir, "FundReport.html")
    write_report(path, results)
    html = read(path, String)

    # Two backtest charts and one fan; fund_b has no stress test, and there is no paper log -
    @test count("<svg", html) == 3
    @test occursin("julia run.jl stress", html)
    @test occursin("julia run.jl paper", html)
    @test report_parses_as_xml(html)
end

@testset "write_report with bad inputs" begin
    dir = mktempdir()
    results = report_results(joinpath(dir, "paper"))
    entry_a = results.funds[1]
    entry_b = results.funds[2]

    # fund_a: a percentile that is not a number, an SPY benchmark one day short, and one note -
    percentiles = copy(entry_a.stress.percentiles)
    percentiles[10, 3] = NaN
    benchmarks = copy(entry_a.benchmarks)
    benchmarks["SPY"] = benchmarks["SPY"][1:(end - 1)]
    backtest_a = merge(entry_a.backtest, (notes = entry_a.backtest.notes[1:1],))
    entry_a = merge(entry_a, (stress = merge(entry_a.stress, (percentiles = percentiles,)), benchmarks = benchmarks,
        backtest = backtest_a))

    # fund_b: stress results with an empty list of margin calls -
    entry_b = merge(entry_b, (stress = merge(entry_b.stress, (margin_calls = Int[],)),))
    path = joinpath(dir, "FundReport.html")
    write_report(path, merge(results, (funds = [entry_a, entry_b],)))
    html = read(path, String)
    @test report_parses_as_xml(html)

    # Each bad input leaves out its chart, series, or columns with one plain line, and the rest of the report stays -
    @test count("<svg", html) == 4
    @test occursin("The percentile table of the wealth of fund_a holds a value that is not a number, so the report " *
        "leaves out the fan chart.", html)
    days = length(entry_a.backtest.records)
    @test occursin("The benchmark SPY holds $(days - 1) daily values for the $(days) days of the backtest, so the " *
        "chart and the table leave SPY out.", html)
    @test count("Terminal wealth of SPY", html) == 1
    @test occursin("The stress results of fund_b hold no count of margin calls per path, so the table leaves the " *
        "stress columns of fund_b blank.", html)

    # A count takes the singular for one -
    @test occursin("The engine wrote 1 note in the backtest of fund_a:", html)
end

@testset "model-vs-market file" begin
    table = load_model_vs_market(joinpath(_ROOT, "data", "model-vs-market.csv"))
    @test names(table) == ["ticker", "kind", "median_gap_pct", "contracts", "first_session", "last_session"]
    @test all(table.first_session .<= table.last_session)
    @test nrow(table) == 62
    @test length(unique(table.ticker)) == 31
    @test sort(unique(table.kind)) == ["call", "put"]
    @test all(table.contracts .> 0)
end

@testset "read_paper_log" begin
    # A folder without runs has no paper log -
    @test isnothing(read_paper_log(mktempdir()))

    # The fixture's log: six runs, nine fills, one ledger row, and the limit prices of the ticket -
    dir = joinpath(mktempdir(), "paper")
    log = report_paper(dir)
    @test nrow(log.books) == 6
    @test nrow(log.fills) == 9
    @test nrow(log.ledger) == 1
    @test nrow(log.tickets) == 8
    @test log.tickets.limit_price[log.tickets.tag .== "prac-20261130-04"] == [4.35]
    @test log.tickets.limit_price[log.tickets.tag .== "prac-20261130-06"] == [0.9998]

    # Every matched fill of the fixture's log is an order of its ticket, so the checker's paper check passes -
    fund =(name = "fund_a", design = "menu", tickers = ["AAPL", "APH", "XOM"], fixed_income = "SGOV")
    @test check_paper_sleeves(dir, fund)
end
