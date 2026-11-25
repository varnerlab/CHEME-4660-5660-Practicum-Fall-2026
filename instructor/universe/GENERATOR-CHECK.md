# Generator check

`instructor/universe/fit_generator.jl` writes this file. Each row compares the real growth rates of 2016-01-04 to 2024-12-31 with 10 synthetic markets of 504 trading days from `data/generator.jld2`. Synthetic market k uses the seed `5660 + k`, as the stress test numbers its paths.

| Statistic | Real, 2016–2024 | Synthetic, lowest | Synthetic, highest | Synthetic, mean |
|:--|--:|--:|--:|--:|
| Average correlation of two stocks in the same sector | 0.453 | 0.371 | 0.499 | 0.450 |
| Average correlation of a Real Estate stock and a Utilities stock | 0.447 | 0.372 | 0.507 | 0.423 |
| Volatility of SPY (1/sqrt(yr)) | 0.176 | 0.141 | 0.198 | 0.175 |
| Correlation of TLT and SPY | -0.181 | -0.292 | -0.119 | -0.180 |

Without the Cholesky step, each sector factor is drawn on its own, and the average correlation of a Real Estate stock and a Utilities stock falls to `0.160` to `0.336` over the same 10 seeds, against `0.447` in the real market.

Fit: 506 tickers (491 stocks and 15 ETFs; SGOV left out), at most 2263 growth rates per ticker. The tuned market model has ϵ = `0.0001` (chance per day that a jump episode starts) and λ = `40.0` (mean length of an episode, trading days). Fit time 9 s, file size 9.5 MB, load time 0.3 s.
