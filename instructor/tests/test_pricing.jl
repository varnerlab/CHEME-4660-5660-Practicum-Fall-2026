using Statistics;
s = load_config(joinpath(_ROOT, "config", "defaults.toml"));
cal = trading_days(Date(2026, 11, 30), Date(2027, 3, 31));

# Realized volatility -
@test realized_volatility(100 .* exp.(collect(0:0.01:0.63)), 63) ≈ 0.0 atol = 1e-12
growth = [0.01 * (-1)^k for k ∈ 1:100];
closes = 100.0 .* exp.(vcat(0.0, cumsum(growth)));
@test realized_volatility(closes, 63) ≈ std(growth[end-62:end]) * sqrt(252) atol = 1e-12
@test realized_volatility(vcat(fill(NaN, 20), closes), 63) ≈ realized_volatility(closes, 63) atol = 1e-12
@test realized_volatility(vcat(fill(NaN, 20), closes[1:11]), 63) ≈ std(growth[1:10]) * sqrt(252) atol = 1e-12
@test realized_volatility([100.0, 101.0], 63) == 0.0
@test realized_volatility(fill(NaN, 5), 63) == 0.0
@test path_volatility(100 .* exp.(collect(0:0.01:0.63)), s) == s.vol_floor
@test path_volatility(closes, s) ≈ realized_volatility(closes, 63) atol = 1e-12

# Option values -
@test option_value(:call, 100.0, 100.0, 0.25, 0.2, 0.04, s) ≈ 4.4852 atol = 1e-3
@test option_value(:put, 100.0, 110.0, 0.25, 0.2, 0.04, s) >= 10.0
@test option_value(:put, 90.0, 100.0, 0.0, 0.2, 0.04, s) == 10.0
@test option_value(:call, 110.0, 100.0, 0.0, 0.2, 0.04, s) == 10.0
@test option_value(:call, 90.0, 100.0, -1.0, 0.2, 0.04, s) == 0.0
@test option_value(:call, 100.0, 100.0, 0.25, 0.2, 0.04, s) != round(option_value(:call, 100.0, 100.0, 0.25, 0.2, 0.04, s), sigdigits = 4)
@test option_value(:put, 100.0, 100.0, 0.25, 0.2, 0.04, s) > 0.0
@test_throws ArgumentError option_value(:straddle, 100.0, 100.0, 0.25, 0.2, 0.04, s)

# Strike grid -
@test strike_step(24.0) == 0.5 && strike_step(150.0) == 1.0 && strike_step(450.0) == 2.5 && strike_step(600.0) == 5.0
@test strike_step(25.0) == 1.0 && strike_step(200.0) == 2.5 && strike_step(500.0) == 5.0

# Trading days -
@test Date(2018, 12, 5) ∉ trading_days(Date(2018, 12, 3), Date(2018, 12, 7))
@test Date(2025, 1, 9) ∉ trading_days(Date(2025, 1, 6), Date(2025, 1, 10))
@test Date(2025, 4, 18) ∉ trading_days(Date(2025, 4, 14), Date(2025, 4, 18))
@test Date(2022, 6, 20) ∉ trading_days(Date(2022, 6, 13), Date(2022, 6, 24))
@test Date(2021, 12, 24) ∉ trading_days(Date(2021, 12, 20), Date(2021, 12, 31))
@test Date(2021, 12, 31) ∈ trading_days(Date(2021, 12, 20), Date(2021, 12, 31))
@test Date(2026, 11, 27) ∈ trading_days(Date(2026, 11, 23), Date(2026, 11, 30))
@test length(trading_days(Date(2024, 1, 1), Date(2024, 12, 31))) == 252
@test length(trading_days(Date(2025, 1, 1), Date(2025, 12, 31))) == 250
@test length(trading_days(Date(2016, 1, 1), Date(2016, 12, 31))) == 252
@test all(dayofweek.(trading_days(Date(2016, 1, 1), Date(2028, 12, 31))) .<= 5)
@test_throws ArgumentError trading_days(Date(2015, 1, 1), Date(2016, 1, 1))
@test_throws ArgumentError trading_days(Date(2028, 1, 1), Date(2029, 1, 1))

# Expirations -
@test listed_expirations(Date(2026, 11, 30), cal)[1:3] == [Date(2026, 12, 4), Date(2026, 12, 11), Date(2026, 12, 18)]
@test Date(2026, 12, 24) ∈ listed_expirations(Date(2026, 11, 30), cal)
@test Date(2026, 12, 25) ∉ listed_expirations(Date(2026, 11, 30), cal)
@test Date(2027, 12, 31) ∈ listed_expirations(Date(2027, 12, 27), trading_days(Date(2027, 12, 27), Date(2028, 1, 31)))
@test listed_expirations(Date(2026, 12, 4), cal)[1] == Date(2026, 12, 4)
@test listed_expirations(Date(2026, 12, 5), cal)[1] == Date(2026, 12, 11)
@test nearest_expiration(listed_expirations(Date(2026, 11, 30), cal), Date(2026, 11, 30), 30) == Date(2026, 12, 31)
@test_throws ArgumentError nearest_expiration(Date[], Date(2026, 11, 30), 30)
