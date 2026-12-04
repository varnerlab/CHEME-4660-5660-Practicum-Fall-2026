# Tests of the fund report (src/Svg.jl and src/Report.jl): the charts are well-formed SVG, and the report is one
# self-contained HTML file with the five gates and one chart per backtest, stress test, and paper test.
#
# The results come from the hand-built fixture in fixtures/report_results.jl, in the shapes that backtest,
# benchmarks_real, stress, and gates return. The paper log is written in the format of src/Paper.jl. The XML checks
# use the strict parser of Python's standard library.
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

# The five gate names, with the comparison of the Standard track -
report_gate_names = ["Median Sharpe", "Median maximum drawdown", "Failure rate", "Median terminal wealth versus 60/40",
    "CVaR of the loss"]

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

    # Each section that the fixture needs: fund_b borrows, so the margin calls show, and both funds trade options -
    for id ∈ ["backtest", "stress", "margin", "options", "paper", "settings"]
        @test occursin("<section id=\"$(id)\">", html)
    end
    @test occursin("Black–Scholes formula", html)
    @test !occursin("not in the archive", html) && !occursin("Contract quotes", html)
    @test occursin("No option of fund_a reached its expiration in the backtest.", html)
    @test occursin("Equal weight holds the stocks of the fund's <code>tickers</code> setting", html)

    # One table holds the backtest measures of both funds, so each measure has one row -
    @test count("Maximum drawdown (share of the peak wealth)", html) == 1
    @test count("Terminal wealth of SPY", html) == 1

    # The paper test counts the 8 ticket orders and leaves out the order without a practicum tag (KO) -
    @test occursin("The tickets hold 8 orders: 3 filled in full, 2 filled in part, 2 not filled, and 1 not placed. " *
        "The table leaves out 1 order in the account without a practicum tag, such as an order placed before the " *
        "paper test.", html)
    @test !occursin(">KO<", html)
    @test count("<span class=\"pill warn\">! Partly filled</span>", html) == 2
    @test occursin("<span class=\"pill bad\">✗ Not filled (expired)</span>", html)
    @test occursin("<span class=\"pill bad\">✗ Not filled (canceled)</span>", html)
    @test occursin("<span class=\"pill bad\">✗ Not placed</span>", html)
    @test !occursin("Not matched", html)
    @test count("<span class=\"pill good\">✓ Filled</span>", html) == 3
    @test occursin("14.62", html)

    # A fractional USDG order shows its quantities, its limit, and its average fill with the decimals they need -
    @test occursin(">1,500.25<", html)
    @test occursin(">812.5<", html)
    @test occursin(">0.9998<", html)
    @test occursin(">0.9997<", html)

    # 60/40 is the comparison fund of both funds, so its row holds the median of comparison_terminal, not of the 60/40
    # benchmark, and the table has no separate comparison row -
    stress_a = results.funds[1].stress
    @test occursin("60/40, the comparison fund of the fourth gate</td><td class=\"num\">" *
        money_text(median(stress_a.comparison_terminal), 0), html)
    @test !occursin(money_text(median(stress_a.benchmarks["60/40"]), 0), html)
    @test !occursin("The comparison fund of the fourth gate", html)

    # The fund settings: one row per setting, and a label on each setting that differs -
    @test occursin("<code>equity</code> <span class=\"pill neutral\">· Differs</span>", html)
    @test occursin("<code>&quot;utility_basket&quot;</code>", html)
    @test occursin("<code>basket_per_sector</code>", html)
    @test !occursin("<code>put_kind</code>", html)
    @test occursin("<code>design</code></td>", html)

    # A count takes the plural for two -
    @test occursin("The backtest of fund_a recorded 2 notes:", html)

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
    @test occursin("<code>julia --project=. --startup-file=no run.jl stress</code>", html)
    @test occursin("<code>julia --project=. --startup-file=no run.jl paper</code>", html)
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
    @test occursin("The benchmark SPY of fund_a holds $(days - 1) daily values for the $(days) days of the backtest, " *
        "so the chart and the table leave it out.", html)
    @test occursin("Terminal wealth of SPY</td><td class=\"num\">none</td>", html)
    @test occursin("The stress results of fund_b hold no count of margin calls per path, so the table leaves the " *
        "stress columns of fund_b blank.", html)

    # A count takes the singular for one -
    @test occursin("The backtest of fund_a recorded 1 note:", html)
end

@testset "notes, sections, and settings" begin
    # The notes of the options that ended at their expiration leave the list, and the option section counts them -
    @test is_settlement_note("2025-01-31: the short SMCI call with strike 37.0 (contracts: -3) expired worthless.")
    @test is_settlement_note("2025-02-28: the short SMCI call with strike 32.0 (contracts: -3) was called away, so " *
        "the fund delivered 300 shares at the strike.")
    @test is_settlement_note("2025-01-31: the long SMCI put with strike 29.0 (contracts: 3) settled in cash at its " *
        "intrinsic value of USD 0.48 a share, a cash flow of USD 144.0.")
    @test !is_settlement_note("2025-03-03: dropped the order \"collar\" on SMCI: the fund holds no shares.")
    @test run_notes_html("The backtest of fund_a", ["2025-01-31: the long SMCI put with strike 29.0 (contracts: 3) " *
        "expired worthless."]) == ""
    @test occursin("recorded 1 note:", run_notes_html("The backtest of fund_a", ["error: 2025-01-02: stopped.",
        "2025-01-31: the long SMCI put with strike 29.0 (contracts: 3) expired worthless."]))

    # The margin calls show only when a fund borrows or has a margin call, and the option trades only when a fund
    # trades options -
    results = report_results(joinpath(mktempdir(), "paper"))
    entry_a = results.funds[1]
    @test shows_margin(results)
    @test !shows_margin(merge(results, (funds = [entry_a],)))
    @test shows_options(results)
    stock_trades = entry_a.backtest.trades[string.(entry_a.backtest.trades.asset) .!= "option", :]
    no_options = merge(entry_a, (backtest = merge(entry_a.backtest, (trades = stock_trades,)),))
    @test !shows_options(merge(results, (funds = [no_options],)))
    html = options_html(merge(results, (funds = [no_options],)))
    @test html == ""

    # The option trades name each way that an option ended, with its count -
    settled = merge(entry_a, (backtest = merge(entry_a.backtest, (notes = ["2025-01-31: the long SMCI put with " *
        "strike 29.0 (contracts: 3) expired worthless.", "2025-02-28: the short SMCI call with strike 32.0 " *
        "(contracts: -3) was called away, so the fund delivered 300 shares at the strike."],)),))
    @test occursin("At their expiration, 1 option expired worthless, and 1 call was called away.",
        option_summary_html(settled))

    # A changed order that does not match its ticket order gets the Not matched label and its sentence -
    fills = copy(results.paper.fills)
    fills.matched[1] = false
    html = paper_html(merge(results, (paper = merge(results.paper, (fills = fills,)),)))
    @test count("Not matched", html) == 2
    @test occursin("An order marked Not matched does not count toward its ticket order, because its symbol, side, or " *
        "quantity differs from that order, or its fill would go past the ticket's quantity.", html)

    # A value that rounds to its limit gets more decimals -
    @test gate_precise_text("Median Sharpe", 0.2993) == "0.2993"
    @test gate_precise_text("CVaR of the loss", 0.20004) == "20.004%"

    # The values of the settings read as config/funds.toml writes them, and an Expert fund lists its expert_settings -
    @test setting_text(["SMCI", "INTC"]) == "[\"SMCI\", \"INTC\"]"
    @test setting_text(String[]) == "[]"
    @test setting_text(0.1) == "0.1"
    @test setting_text(Dict{String,Any}("b" => 2, "a" => "x")) == "{a = \"x\", b = 2}"
    expert = merge(entry_a.fund, (design = "expert", expert_settings = Dict{String,Any}("weights" => [0.6, 0.4])))
    values = fund_settings(expert)
    @test sort(collect(keys(values))) == ["design", "expert_settings.weights"]
    @test values["expert_settings.weights"] == "[0.6, 0.4]"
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
    @test nrow(log.sent) == 0
    @test nrow(log.tickets) == 8
    @test log.tickets.limit_price[log.tickets.tag .== "prac-20261130-04"] == [4.35]
    @test log.tickets.limit_price[log.tickets.tag .== "prac-20261130-06"] == [0.9998]

    # Every matched fill of the fixture's log is an order of its ticket, so the checker's paper check passes -
    @test check_paper_fills(dir)
end
