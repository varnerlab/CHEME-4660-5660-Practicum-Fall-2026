# CHEME 4660/5660 Fall 2026 Practicum

> **How does the fund you design perform in a backtest, a stress test, and a live market?**

An angel investor has put USD 100,000 into your new proprietary trading firm. You will compare two funds on historical prices and synthetic markets, then choose one to trade in an Alpaca paper account. A fund's **sleeves** are the parts that hold equities, options, and fixed income. You will read the results of the backtest, the stress test, and the paper test in one fund report.

| Track | What you will design | Handout |
|:--|:--|:--|
| Standard (CHEME 4660) | Two funds from the Standard menu | [Standard](4660/README.md) |
| Advanced (CHEME 5660) | Two funds from a menu that adds betting against beta, updated estimates, and the wheel | [Advanced](5660/README.md) |
| Expert (either course) | Two funds from a strategy you design | [Expert](Expert/README.md) |

## Logistics

- The practicum opens **Tuesday, December 1, 2026**. Upload your ZIP to Canvas by **Saturday, December 19, 2026 at 11:59 PM ET**.
- You may submit early and revise with a **New Attempt** on Canvas until the deadline. The teaching team runs the checker each evening and posts feedback.
- Plan to run the paper command on at least **five distinct trading days**. Friday, December 18 is the last trading day before the deadline.
- Your score comes from the checks and your interpretation of the results. A fund can lose money or miss a gate and earn full credit. The three tracks earn the same credit and the practicum has no Magic Points. See the [grading rubric](RUBRIC.md) for details.
- **Collaboration and AI:** Work in groups, discuss ideas, and use course materials, documentation, the internet, and AI tools as much as you like. You own what you submit, including any code or text that an AI tool writes for you. Submit your own work, run the paper test in your own Alpaca paper account, and do not share code or solutions.

## Getting started

1. Download **Source code (zip)** from the [practicum release](https://github.com/varnerlab/CHEME-4660-5660-Practicum-Fall-2026/releases/tag/practicum-cheme-4660-5660-2026.3) and extract it.
2. Open the extracted folder containing `Project.toml` in VS Code, and open a terminal in that folder. Use Julia `1.12.7`.
3. Install the packages. This step needs internet access.

   ```text
   julia --project=. --startup-file=no -e "using Pkg; Pkg.instantiate()"
   ```

4. Follow your track handout. Answer Question 1 before writing code. When your fund is ready for the paper test, follow the [paper-trading guide](PAPER-TRADING.md).

## Optional notebooks

The notebooks use the same fund settings as the terminal commands. Check and submit your work with the commands in your track handout. The paper notebook writes a ticket for an AI assistant to place. Without an assistant, run `julia --project=. --startup-file=no run.jl paper --send` in a terminal in place of the paper notebook, as the paper-trading guide shows. See the [backtest](notebooks/Backtest.ipynb), [stress test](notebooks/StressTest.ipynb), and [paper test](notebooks/PaperTest.ipynb) notebooks.
