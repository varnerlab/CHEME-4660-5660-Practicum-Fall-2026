"""Stage local proof inputs for the three assignment tracks."""
import csv
from pathlib import Path
import re

EXPERT_FUNDS = """deploy = "fund_a"

[fund_a]
design = "expert"
[fund_a.expert_settings]
spy_weight = 0.60

[fund_b]
design = "expert"
[fund_b.expert_settings]
spy_weight = 0.80
"""

TRADING_DAYS = ("2026-12-01", "2026-12-02", "2026-12-03", "2026-12-04", "2026-12-07")


def fill_track(path: Path) -> None:
    """Replace completion errors with the adjacent starter hints."""
    filled = []
    for line in path.read_text().splitlines():
        if not re.match(r'^\s*(?:\w+\s*=\s*)?error\("Complete \w+:', line):
            filled.append(line)
            continue
        indent = line[: len(line) - len(line.lstrip())]
        hint = []
        while filled and (filled[-1].startswith(indent + "#     ") or filled[-1] == indent + "#"):
            previous = filled.pop()
            hint.append(indent + previous[len(indent) + len("#     ") :] if previous != indent + "#" else "")
        if not hint or not filled or not filled[-1].lstrip().startswith("# Replace the error line"):
            raise ValueError(f"Completion line without a hint in {path}")
        filled.pop()
        filled.extend(reversed(hint))
    path.write_text("\n".join(filled) + "\n")


def prepare_track(root: Path, track: str, *, paper: bool) -> None:
    """Set the selected track and optionally add clearly synthetic paper evidence."""
    (root / "TRACK.txt").write_text(f"{track}\n")
    if track == "expert":
        (root / "config" / "funds.toml").write_text(EXPERT_FUNDS)
    if not paper:
        return

    logs = root / "logs" / "paper"
    logs.mkdir(parents=True, exist_ok=True)
    with (logs / "books.csv").open("w", newline="") as file:
        writer = csv.writer(file)
        writer.writerow(("date", "alpaca_equity", "income", "interest", "fund_value"))
        for index, day in enumerate(TRADING_DAYS):
            writer.writerow((day, 100000 + index, 0, 0, 100000 + index))
    symbols = ("SPY", "TLT", "SPY261218P00500000") if track == "expert" else ("AAPL", "SGOV", "APH261218C00100000")
    sides = ("buy", "buy", "sell")
    tags = tuple(f"prac-{TRADING_DAYS[0].replace('-', '')}-{index + 1:02d}" for index in range(3))

    # The ticket that run.jl paper would write for these orders: two stock orders and a one-leg option order.
    ticket = [f"date = {TRADING_DAYS[0]}", "number = 1", "notes = []"]
    for index, symbol in enumerate(symbols):
        option = index == 2
        underlying = re.match(r"^[A-Z]+", symbol).group(0) if option else symbol
        ticket += ["", "[[orders]]", f'tag = "{tags[index]}"', f'asset = "{"option" if option else "stock"}"',
                   f'symbol = "{underlying}"', f'side = "{sides[index]}"', "qty = 1"]
        if option:
            ticket += ["", "[[orders.legs]]", f'symbol = "{symbol}"', f'side = "{sides[index]}"', "ratio = 1"]
    (logs / f"ticket-{TRADING_DAYS[0]}.toml").write_text("\n".join(ticket) + "\n")
    with (logs / "fills.csv").open("w", newline="") as file:
        writer = csv.writer(file)
        writer.writerow(("date", "tag", "symbol", "side", "ordered", "filled", "average_price", "status", "matched"))
        for index, symbol in enumerate(symbols):
            writer.writerow((TRADING_DAYS[0], tags[index], symbol, sides[index], 1, 1, 100, "filled", "true"))
