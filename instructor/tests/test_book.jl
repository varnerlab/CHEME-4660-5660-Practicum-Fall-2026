# Tests of the books (src/Types.jl and src/Book.jl): fills, settlement, income, interest, and margin calls.
# Each block runs in its own testset, so its names stay local and do not reach the other test files.
s = load_config(joinpath(_ROOT, "config", "defaults.toml"));

# ---------------------------------------------------------------------------------------------------------
# The brief's tests: the spec's margin worked example and Alpaca's interest example.
# ---------------------------------------------------------------------------------------------------------

@testset "margin worked example" begin
    @test margin_sale_amount(130_000.0, 100_000.0, 0.30) ≈ 30_000.0
    @test margin_sale_amount(200_000.0, 100_000.0, 0.30) == 0.0
    # margin worked example: leverage 2.0, USD 200,000 of one stock on a USD 100,000 loan
    b = new_book(100_000.0); b.shares["AAA"] = 2000.0; b.cash = -100_000.0     # 2000 shares at 100
    v = test_view(["AAA"], [100.0 * (1 - 0.2857142857)])                       # down 28.57%
    @test margin_shortfall(b, v, s) ≈ 0.0 atol = 1e-6
    v = test_view(["AAA"], [65.0])                                              # down 35%
    @test margin_shortfall(b, v, s) ≈ 9_000.0
    o = margin_call_orders(b, v, s); @test length(o) == 1 && o[1].side == :sell
    @test o[1].quantity * 65.0 ≈ 30_000.0 atol = 1.0
end

@testset "margin interest" begin
    # interest: a USD 5,000 overnight debit at 6.50% charges USD 0.9028 a day; Friday to Monday is 3 days
    b2 = new_book(0.0); b2.cash = -5_000.0
    @test charge_interest!(b2, 1, s) ≈ 5_000 * 0.065 / 360
    b2.cash = -5_000.0     # the first charge raised the debit by USD 0.9028; charge the 3 days on USD 5,000
    @test charge_interest!(b2, 3, s) ≈ 3 * 5_000 * 0.065 / 360 atol = 1e-6
end

@testset "distribution" begin
    # distribution: 500 shares of SGOV, USD 0.35 a share
    b3 = new_book(0.0); b3.shares["SGOV"] = 500.0; @test credit_distribution!(b3, "SGOV", 0.35) ≈ 175.0
end

@testset "wheel assignment" begin
    # wheel assignment: a short put in the money at expiration buys 100 shares per contract at the strike
    b4 = new_book(10_000.0); push!(b4.options, OptionPosition("AAA", :put, 50.0, Date(2026, 12, 4), -1))
    settle_expirations!(b4, test_view(["AAA"], [45.0]; date = Date(2026, 12, 4)))
    @test b4.shares["AAA"] == 100.0 && b4.cash ≈ 5_000.0 && isempty(b4.options)
end

@testset "covered call protected during a margin call" begin
    # covered call protected during a margin call (Review Focus 5)
    b5 = new_book(0.0); b5.shares["AAA"] = 300.0; b5.cash = -20_000.0
    push!(b5.options, OptionPosition("AAA", :call, 120.0, Date(2026, 12, 18), -3))
    s0 = merge(s, (stock_half_spread = 0.0, option_half_spread = 0.0, option_min_half_spread = 0.0))   # cost-free fills isolate the sizing rule
    v5 = test_view(["AAA"], [70.0]); o5 = margin_call_orders(b5, v5, s0)
    for o ∈ o5
        fill_order!(b5, o, v5, s0);
    end
    short_calls = 0
    for p ∈ b5.options
        if p.kind == :call && p.contracts < 0
            short_calls = short_calls - p.contracts;
        end
    end
    @test b5.shares["AAA"] >= 100 * short_calls          # every remaining short call is still covered
    @test margin_shortfall(b5, v5, s0) ≈ 0.0 atol = 1e-6  # and the rule is met again (with costs, a small residual clears the next day)
end

# ---------------------------------------------------------------------------------------------------------
# Focused tests of the rulings that the brief's tests do not pin.
# ---------------------------------------------------------------------------------------------------------

@testset "new book and test view" begin
    b = new_book(100_000.0)
    @test b.cash == 100_000.0 && isempty(b.shares) && b.usdg == 0.0 && isempty(b.options)
    @test b.income == 0.0 && b.interest == 0.0 && b.margin_calls == 0
    v = test_view(["AAA", "BBB"], [10.0, 20.0])
    @test v.history isa SubArray && size(v.history) == (64, 2) && v.history[end, 2] == 20.0
end

@testset "stock fills, short sales, and a position that reaches zero" begin
    v = test_view(["AAA"], [100.0])
    b = new_book(10_000.0)
    @test fill_order!(b, Order(:stock, "AAA", :buy, 10.0, Leg[], "t", "test"), v, s) ≈ -10 * 100.0 * 1.0005
    @test b.shares["AAA"] == 10.0 && b.cash ≈ 10_000.0 - 1_000.5
    @test fill_order!(b, Order(:stock, "AAA", :sell, 15.0, Leg[], "t", "test"), v, s) ≈ 15 * 100.0 * 0.9995
    @test b.shares["AAA"] == -5.0                                        # selling more than the book holds is a short sale
    fill_order!(b, Order(:stock, "AAA", :buy, 5.0, Leg[], "t", "test"), v, s)
    @test !haskey(b.shares, "AAA")                                       # a position that reaches 0 shares leaves the book
    @test_throws ArgumentError fill_order!(b, Order(:stock, "AAA", :hold, 1.0, Leg[], "t", "test"), v, s)
    @test_throws ArgumentError fill_order!(b, Order(:stock, "AAA", :buy, -1.0, Leg[], "t", "test"), v, s)
    @test_throws ArgumentError fill_order!(b, Order(:bond, "AAA", :buy, 1.0, Leg[], "t", "test"), v, s)
    err = nothing
    try
        fill_order!(b, Order(:stock, "ZZZ", :buy, 1.0, Leg[], "t", "test"), v, s)
    catch e
        err = e
    end
    @test err isa ArgumentError && occursin("ZZZ", err.msg)              # the error names the missing ticker
end

@testset "book equity values options with the model" begin
    v = test_view(["AAA"], [100.0])
    b = new_book(5_000.0); b.shares["AAA"] = 100.0
    push!(b.options, OptionPosition("AAA", :call, 105.0, Date(2026, 12, 31), -1))
    push!(b.options, OptionPosition("AAA", :put, 95.0, Date(2026, 12, 31), 2))
    call = option_value(:call, 100.0, 105.0, 30 / 365, 0.10, 0.04, s)    # 30 calendar days, the volatility floor, the T-bill rate
    put = option_value(:put, 100.0, 95.0, 30 / 365, 0.10, 0.04, s)
    @test book_equity(b, v, s) ≈ 5_000.0 + 10_000.0 - 100 * call + 200 * put

    # The volatility is path_volatility of the underlying's column of the history (here the second column) -
    growth = [0.02 * (-1)^k for k ∈ 1:63]
    path = 50.0 .* exp.(vcat(0.0, cumsum(growth)))
    panel = hcat(fill(10.0, 64), path)
    w = MarketView(Date(2026, 12, 1), ["XXX", "AAA"], [10.0, path[end]], view(panel, 1:64, 1:2), ["Test", "Test"],
        0.04, Date[], zeros(2), zeros(2), zeros(2), 0.0, 0.0)
    c = new_book(0.0); push!(c.options, OptionPosition("AAA", :call, 50.0, Date(2026, 12, 31), 1))
    σ = path_volatility(path, s)
    @test σ > 0.10
    @test book_equity(c, w, s) ≈ 100 * option_value(:call, path[end], 50.0, 30 / 365, σ, 0.04, s)

    # A missing underlying or a close of NaN stops with an error that names the ticker -
    d = new_book(0.0); push!(d.options, OptionPosition("ZZZ", :call, 10.0, Date(2026, 12, 31), 1))
    err = nothing
    try
        book_equity(d, v, s)
    catch e
        err = e
    end
    @test err isa ArgumentError && occursin("ZZZ", err.msg)
    d = new_book(0.0); d.shares["AAA"] = 1.0
    err = nothing
    try
        book_equity(d, test_view(["AAA"], [NaN]), s)
    catch e
        err = e
    end
    @test err isa ArgumentError && occursin("AAA", err.msg)
end

@testset "option buy and sell round trip" begin
    v = test_view(["AAA"], [100.0])
    value = option_value(:call, 100.0, 100.0, 30 / 365, 0.10, 0.04, s)
    half = max(0.03 * value, 0.01)
    b = new_book(10_000.0)
    buy = Leg("AAA", :call, 100.0, Date(2026, 12, 31), :buy, 1)
    paid = fill_order!(b, Order(:option, "AAA", :buy, 2.0, [buy], "t", "test"), v, s)
    @test paid ≈ -100 * 2 * (value + half)
    @test length(b.options) == 1 && b.options[1].contracts == 2
    @test book_equity(b, v, s) ≈ 10_000.0 - 100 * 2 * half               # the fund paid one half-spread
    fill_order!(b, Order(:option, "AAA", :buy, 1.0, [buy], "t", "test"), v, s)
    @test length(b.options) == 1 && b.options[1].contracts == 3          # the same contract merges into one position
    sell = Leg("AAA", :call, 100.0, Date(2026, 12, 31), :sell, 1)
    received = fill_order!(b, Order(:option, "AAA", :sell, 3.0, [sell], "t", "test"), v, s)
    @test received ≈ 100 * 3 * (value - half)
    @test isempty(b.options)                                             # 0 contracts leaves the book
    @test b.cash ≈ 10_000.0 - 100 * 3 * 2 * half                         # the round trip costs two half-spreads
    @test_throws ArgumentError fill_order!(b, Order(:option, "AAA", :buy, 1.5, [buy], "t", "test"), v, s)
    @test_throws ArgumentError fill_order!(b, Order(:option, "AAA", :buy, 1.0, Leg[], "t", "test"), v, s)
end

@testset "a two-leg structure and the smallest half-spread" begin
    v = test_view(["AAA"], [100.0])
    expiry = Date(2026, 12, 31)
    low = option_value(:put, 100.0, 95.0, 30 / 365, 0.10, 0.04, s)
    high = option_value(:put, 100.0, 100.0, 30 / 365, 0.10, 0.04, s)
    legs = [Leg("AAA", :put, 95.0, expiry, :buy, 1), Leg("AAA", :put, 100.0, expiry, :sell, 1)]
    b = new_book(10_000.0)
    moved = fill_order!(b, Order(:option, "AAA", :sell, 3.0, legs, "t", "bull put spread"), v, s)
    @test moved ≈ 300 * (high - max(0.03 * high, 0.01)) - 300 * (low + max(0.03 * low, 0.01))
    @test length(b.options) == 2 && b.options[1].contracts == 3 && b.options[2].contracts == -3

    # Far out of the money, the model value is near 0: a buy pays the USD 0.01 minimum and a sale receives 0 -
    far = option_value(:call, 100.0, 200.0, 30 / 365, 0.10, 0.04, s)
    @test far < 0.01
    c = new_book(1_000.0)
    @test fill_order!(c, Order(:option, "AAA", :buy, 1.0, [Leg("AAA", :call, 200.0, expiry, :buy, 2)], "t", "test"), v, s) ≈
        -100 * 2 * (far + 0.01)
    @test c.options[1].contracts == 2                                    # quantity × ratio contracts
    @test fill_order!(c, Order(:option, "AAA", :sell, 1.0, [Leg("AAA", :call, 200.0, expiry, :sell, 2)], "t", "test"), v, s) == 0.0
end

@testset "cash-secured put assigned at expiration" begin
    b = new_book(10_000.0)
    push!(b.options, OptionPosition("AAA", :put, 95.0, Date(2026, 12, 18), -1))    # in the money: assigned
    push!(b.options, OptionPosition("BBB", :put, 40.0, Date(2026, 12, 18), -2))    # out of the money: expires worthless
    push!(b.options, OptionPosition("AAA", :put, 90.0, Date(2027, 1, 15), -1))     # not expired: stays in the book
    notes = settle_expirations!(b, test_view(["AAA", "BBB"], [90.0, 45.0]; date = Date(2026, 12, 18)))
    @test b.shares["AAA"] == 100.0 && b.cash ≈ 500.0 && !haskey(b.shares, "BBB")
    @test length(b.options) == 1 && b.options[1].expiration == Date(2027, 1, 15)
    @test length(notes) == 2 && occursin("assigned", notes[1]) && occursin("expired worthless", notes[2])
end

@testset "bull put spread settles in cash" begin
    # Both legs in the money: the fund pays the spread's largest loss, 2 × 100 × (100 − 95) -
    b = new_book(10_000.0)
    push!(b.options, OptionPosition("AAA", :put, 95.0, Date(2026, 12, 18), 2))
    push!(b.options, OptionPosition("AAA", :put, 100.0, Date(2026, 12, 18), -2))
    notes = settle_expirations!(b, test_view(["AAA"], [90.0]; date = Date(2026, 12, 18)))
    @test !haskey(b.shares, "AAA") && b.cash ≈ 10_000.0 + 200 * 5.0 - 200 * 10.0
    @test isempty(b.options) && length(notes) == 2

    # Only the short leg in the money: it still settles in cash, because the long leg makes it a spread -
    b = new_book(10_000.0)
    push!(b.options, OptionPosition("AAA", :put, 95.0, Date(2026, 12, 18), 2))
    push!(b.options, OptionPosition("AAA", :put, 100.0, Date(2026, 12, 18), -2))
    settle_expirations!(b, test_view(["AAA"], [97.0]; date = Date(2026, 12, 18)))
    @test !haskey(b.shares, "AAA") && b.cash ≈ 10_000.0 - 200 * 3.0 && isempty(b.options)
end

@testset "short calls and long options at expiration" begin
    b = new_book(0.0); b.shares["AAA"] = 100.0
    push!(b.options, OptionPosition("AAA", :call, 50.0, Date(2026, 12, 18), -1))   # covered: delivers 100 shares
    push!(b.options, OptionPosition("BBB", :call, 20.0, Date(2026, 12, 18), -1))   # no BBB shares: cash at intrinsic
    push!(b.options, OptionPosition("BBB", :put, 30.0, Date(2026, 12, 18), 3))     # long put: cash at intrinsic
    notes = settle_expirations!(b, test_view(["AAA", "BBB"], [55.0, 25.0]; date = Date(2026, 12, 21)))   # the Monday after
    @test !haskey(b.shares, "AAA") && b.cash ≈ 5_000.0 - 500.0 + 1_500.0
    @test isempty(b.options) && length(notes) == 3 && occursin("called away", notes[1])
end

@testset "a short position pays the distribution, and interest only on a debit" begin
    b = new_book(1_000.0); b.shares["SGOV"] = -200.0
    @test credit_distribution!(b, "SGOV", 0.35) ≈ -70.0                  # the fund owes the distribution
    @test b.cash ≈ 930.0 && b.income ≈ -70.0
    @test credit_distribution!(b, "XYZ", 1.0) == 0.0                     # no position, no payment
    @test charge_interest!(b, 3, s) == 0.0 && b.cash ≈ 930.0 && b.interest == 0.0
    b.cash = -5_000.0
    charge = charge_interest!(b, 1, s)
    @test charge > 0.0 && b.cash ≈ -5_000.0 - charge && b.interest ≈ charge
end

@testset "USDG fills, reward, and requirement" begin
    v = test_view(["AAA", "USDG"], [100.0, 1.0])
    b = new_book(10_000.0)
    @test fill_order!(b, Order(:crypto, "USDG/USD", :buy, 5_000.0, Leg[], "t", "test"), v, s) ≈ -5_000.0 * 1.0001
    @test b.usdg == 5_000.0 && book_equity(b, v, s) ≈ 10_000.0 - 5_000.0 * 0.0001
    @test book_equity(b, test_view(["AAA", "USDG"], [100.0, 0.88]), s) ≈ 10_000.0 - 5_000.0 * 1.0001 + 5_000.0 * 0.88
    @test_throws ArgumentError fill_order!(b, Order(:crypto, "BTC/USD", :buy, 1.0, Leg[], "t", "test"), v, s)
    @test_throws ArgumentError fill_order!(b, Order(:crypto, "USDG/USD", :sell, 6_000.0, Leg[], "t", "test"), v, s)

    # Reward: 7% a year, per calendar day at rate/365 -
    @test credit_usdg!(b, 3, s) ≈ 5_000.0 * 0.07 / 365 * 3
    @test b.income ≈ 5_000.0 * 0.07 / 365 * 3

    # Requirement: USDG counts at its full value, because crypto is non-marginable -
    m = new_book(0.0); m.shares["AAA"] = 1_000.0; m.usdg = 20_000.0; m.cash = -80_000.0
    @test margin_shortfall(m, v, s) ≈ 10_000.0                           # equity 40,000; requirement 0.30 × 100,000 + 20,000
    s0 = merge(s, (stock_half_spread = 0.0, option_half_spread = 0.0, option_min_half_spread = 0.0))
    o = margin_call_orders(m, v, s0)
    @test length(o) == 1 && o[1].symbol == "AAA" && o[1].side == :sell && o[1].quantity ≈ 1_000.0 / 3
    fill_order!(m, o[1], v, s0)
    @test margin_shortfall(m, v, s0) ≈ 0.0 atol = 1e-6
    @test m.usdg == 20_000.0                                             # the margin call sells stock, not USDG
end

@testset "margin call on a long-short book" begin
    v = test_view(["AAA", "BBB"], [100.0, 100.0])
    b = new_book(0.0); b.shares["AAA"] = 1_000.0; b.shares["BBB"] = -500.0; b.cash = -10_000.0
    @test margin_shortfall(b, v, s) ≈ 5_000.0                            # equity 40,000; requirement 0.30 × 150,000
    s0 = merge(s, (stock_half_spread = 0.0, option_half_spread = 0.0, option_min_half_spread = 0.0))
    o = margin_call_orders(b, v, s0)
    @test length(o) == 2
    @test o[1].symbol == "AAA" && o[1].side == :sell && o[1].reason == "margin call: sell" && o[1].tag == ""
    @test o[2].symbol == "BBB" && o[2].side == :buy && o[2].reason == "margin call: cover short" && o[2].tag == ""
    @test o[1].quantity ≈ 2 * o[2].quantity                              # in proportion to value: AAA holds twice the value of BBB
    @test o[1].quantity * 100.0 + o[2].quantity * 100.0 ≈ 150_000.0 - 40_000.0 / 0.30
    for order ∈ o
        fill_order!(b, order, v, s0);
    end
    @test margin_shortfall(b, v, s0) ≈ 0.0 atol = 1e-6
    @test book_equity(b, v, s0) ≈ 40_000.0                               # cost-free fills leave the equity unchanged
    @test isempty(margin_call_orders(new_book(1_000.0), v, s0))          # no shortfall, no orders
end

@testset "margin call with short puts and short calls (Review Focus 5)" begin
    s0 = merge(s, (stock_half_spread = 0.0, option_half_spread = 0.0, option_min_half_spread = 0.0))
    v = test_view(["AAA", "BBB"], [70.0, 50.0])
    b = new_book(0.0); b.shares["AAA"] = 500.0; b.cash = -29_750.0
    push!(b.options, OptionPosition("AAA", :call, 120.0, Date(2026, 12, 18), -3))   # covered by 300 of the 500 shares
    push!(b.options, OptionPosition("BBB", :put, 40.0, Date(2026, 12, 18), -1))     # a short put on another stock
    @test margin_shortfall(b, v, s0) ≈ 5_250.0 atol = 1e-6                          # equity 5,250; requirement 0.30 × 35,000
    o = margin_call_orders(b, v, s0)

    # The sale of 250 shares leaves 250, enough for 2 calls: buy back 1 call first, then sell -
    @test length(o) == 2
    @test o[1].asset == :option && o[1].reason == "margin call: buy back covered call" && o[1].quantity == 1.0
    @test length(o[1].legs) == 1 && o[1].legs[1].kind == :call && o[1].legs[1].side == :buy && o[1].legs[1].strike == 120.0
    @test o[2].asset == :stock && o[2].side == :sell && o[2].quantity ≈ 250.0
    for order ∈ o
        fill_order!(b, order, v, s0);
    end
    short_calls = 0
    for p ∈ b.options
        if p.kind == :call && p.contracts < 0
            short_calls = short_calls - p.contracts;
        end
    end
    @test short_calls == 2 && b.shares["AAA"] >= 100 * short_calls
    @test length(b.options) == 2 && b.options[2].underlying == "BBB" && b.options[2].contracts == -1   # the short put stays
    @test margin_shortfall(b, v, s0) ≈ 0.0 atol = 1e-6
end

@testset "margin call counts only net short calls (ruling R40)" begin
    s0 = merge(s, (stock_half_spread = 0.0, option_half_spread = 0.0, option_min_half_spread = 0.0))
    v = test_view(["AAA"], [70.0])
    e1 = Date(2026, 12, 18)
    e2 = Date(2027, 1, 15)

    # The net short calls of one expiration, and of every expiration -
    b = new_book(0.0)
    push!(b.options, OptionPosition("AAA", :call, 120.0, e1, -3))
    push!(b.options, OptionPosition("AAA", :call, 130.0, e1, 2))
    push!(b.options, OptionPosition("AAA", :call, 125.0, e2, -1))
    push!(b.options, OptionPosition("AAA", :put, 60.0, e1, 1))
    @test net_short_contracts(b, "AAA", :call, e1) == 1
    @test net_short_contracts(b, "AAA", :call, e2) == 1
    @test net_short_contracts(b, "AAA", :put, e1) == 0
    @test net_short_calls(b, "AAA") == 2
    @test net_short_calls(b, "BBB") == 0

    # A call spread needs no shares: 3 short calls, 2 of them covered by long calls, need 100 shares, and the
    # sale leaves 250, so the margin call buys back no call -
    b = new_book(0.0); b.shares["AAA"] = 500.0; b.cash = -29_750.0
    push!(b.options, OptionPosition("AAA", :call, 120.0, e1, -3))
    push!(b.options, OptionPosition("AAA", :call, 130.0, e1, 2))
    o = margin_call_orders(b, v, s0)
    @test length(o) == 1 && o[1].asset == :stock && o[1].side == :sell && o[1].quantity ≈ 250.0

    # A spread at one expiration and 3 uncovered calls at another: the buy-back takes the uncovered calls only -
    b = new_book(0.0); b.shares["AAA"] = 500.0; b.cash = -29_750.0
    push!(b.options, OptionPosition("AAA", :call, 120.0, e1, -2))
    push!(b.options, OptionPosition("AAA", :call, 130.0, e1, 2))
    push!(b.options, OptionPosition("AAA", :call, 125.0, e2, -3))
    o = margin_call_orders(b, v, s0)
    @test length(o) == 2
    @test o[1].asset == :option && o[1].quantity == 1.0 && o[1].legs[1].expiration == e2 && o[1].legs[1].strike == 125.0
    for order ∈ o
        fill_order!(b, order, v, s0);
    end
    @test b.shares["AAA"] >= 100 * net_short_calls(b, "AAA")
    @test net_short_contracts(b, "AAA", :call, e1) == 0      # the spread stays whole
end
