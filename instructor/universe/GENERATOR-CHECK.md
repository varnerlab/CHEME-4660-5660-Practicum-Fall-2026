# Generator check

`instructor/universe/fit_generator.jl` writes this file. Each row compares the real growth rates of 2016-01-04 to 2024-12-31 with 10 synthetic markets of 504 trading days from `data/generator.jld2`. Synthetic market k uses the seed `5660 + k`, as the stress test numbers its paths.

| Statistic | Real, 2016–2024 | Synthetic, lowest | Synthetic, highest | Synthetic, mean |
|:--|--:|--:|--:|--:|
| Average correlation of two stocks in the same sector | 0.453 | 0.368 | 0.495 | 0.446 |
| Average correlation of a Real Estate stock and a Utilities stock | 0.447 | 0.340 | 0.514 | 0.416 |
| Volatility of SPY (1/sqrt(yr)) | 0.176 | 0.141 | 0.198 | 0.175 |
| Correlation of TLT and SPY | -0.181 | -0.294 | -0.069 | -0.173 |

The Cholesky step exists to match the Real Estate–Utilities correlation: the Real Estate and Utilities sector factors have a 2016–2024 correlation of `0.574`, and when each sector factor is drawn on its own instead, the synthetic value falls to `0.137` to `0.329` over the same 10 seeds.

Fit: 506 tickers (491 stocks and 15 ETFs; SGOV left out), at most 2263 growth rates per ticker. The tuned market model has ϵ = `0.0001` (chance per day that a jump episode starts) and λ = `130.0` (mean length of an episode, trading days). Fit time 10 s, file size 44.1 MB, load time 0.5 s.
