s = load_config(joinpath(_ROOT, "config", "defaults.toml"));
@test s.start_capital == 100_000.0
@test s.margin_rate == 0.065 && s.maintenance == 0.30 && s.max_leverage == 2.0
@test s.usdg_rate == 0.07 && s.depeg_chance == 0.02 && s.depeg_depth == 0.12 && s.depeg_days == 5
@test s.gate_sharpe == 0.3 && s.gate_drawdown == 0.25 && s.gate_failure == 0.10
@test s.vol_window == 63 && s.vol_floor == 0.10 && s.lr_steps == 101
@test s.stock_half_spread == 0.0005 && s.option_half_spread == 0.03 && s.usdg_half_spread == 0.0001
@test s.fit_start == Date(2016, 1, 4) && s.fit_stop == Date(2024, 12, 31) && s.backtest_start == Date(2025, 1, 2)
@test s.stress_days == 252 && s.stress_paths == 200 && s.check_paths == 10 && s.seed == 5660
@test s.repick_interval == 21 && s.half_life == 63.0 && s.prior_weight == 63.0 && s.β_floor == 0.1
