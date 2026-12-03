"""Build the practicum student ZIP from the reviewed file list."""
import argparse
from pathlib import Path
import re
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = "CHEME-4660-5660-Practicum-Fall-2026"
PARTS = {"Standard": 6, "Advanced": 9, "Expert": 1}
COMPLETION = re.compile(r'^\s*(?:\w+\s*=\s*)?error\("Complete (\w+):', re.M)
RELEASE_FILES = (
    ".codex/config.toml", ".gitignore", ".mcp.json", "AGENTS.md",
    "README.md", "4660/README.md", "5660/README.md", "Expert/README.md",
    "PAPER-TRADING.md", "RUBRIC.md", "TRACK.txt", "Project.toml", "Manifest.toml",
    "Include.jl", "check_submission.jl", "run.jl", "submit.jl",
    "config/defaults.toml", "config/funds.toml",
    "data/beta-drift.csv", "data/estimates.csv", "data/generator.jld2",
    "data/model-vs-market.csv", "data/nyse-holidays.csv", "data/prices.jld2",
    "data/tbill.csv", "data/universe-dropped.csv", "data/universe.csv",
    "src/Advanced.jl", "src/Backtest.jl", "src/Book.jl", "src/Config.jl",
    "src/Data.jl", "src/Engine.jl", "src/Estimates.jl", "src/Expert.jl",
    "src/Generator.jl", "src/Menu.jl", "src/Orders.jl", "src/Paper.jl", "src/Pricing.jl",
    "src/Report.jl", "src/Standard.jl", "src/Stress.jl", "src/Svg.jl", "src/Types.jl",
    "responses/Advanced.md", "responses/Expert.md", "responses/Standard.md",
    "test/Rubric.jl", "test/paper_log_checks.jl", "test/public_advanced_tests.jl",
    "test/public_expert_tests.jl", "test/public_standard_tests.jl",
    "notebooks/Backtest.ipynb", "notebooks/StressTest.ipynb", "notebooks/PaperTest.ipynb",
    "alpaca-mcp/.codex/config.toml", "alpaca-mcp/.mcp.json",
    "alpaca-mcp/Include.jl", "alpaca-mcp/README.md", "alpaca-mcp/server.jl",
    "alpaca-mcp/conf/.gitignore", "alpaca-mcp/conf/apidata-template.toml",
    "alpaca-mcp/src/AlpacaMCP.jl", "alpaca-mcp/src/Catalog.jl",
    "alpaca-mcp/src/Factory.jl", "alpaca-mcp/src/Server.jl",
    "alpaca-mcp/src/Tools.jl", "alpaca-mcp/src/Types.jl", "alpaca-mcp/src/Utility.jl",
    "alpaca-mcp/src/catalog/Account.jl", "alpaca-mcp/src/catalog/Crypto.jl",
    "alpaca-mcp/src/catalog/MarketData.jl", "alpaca-mcp/src/catalog/Options.jl",
    "alpaca-mcp/src/catalog/Orders.jl", "alpaca-mcp/src/catalog/Stocks.jl",
    "alpaca-mcp/src/catalog/Watchlists.jl", "logs/paper/.gitkeep",
)


def check_starter(root: Path) -> None:
    """Require the Standard default, each track's unfinished functions, and three response placeholders."""
    if (root / "TRACK.txt").read_text().strip() != "standard":
        raise ValueError("Set TRACK.txt to standard before building the release.")
    for track, count in PARTS.items():
        source = (root / "src" / f"{track}.jl").read_text()
        names = re.findall(r"(?m)^function (\w+)\(", source)
        if len(names) != count or set(names) != set(COMPLETION.findall(source)):
            raise ValueError(f"{track} must contain exactly {count} unfinished functions.")
        responses = (root / "responses" / f"{track}.md").read_text()
        if responses.count("TODO:") != 3:
            raise ValueError(f"Restore the three response placeholders for {track}.")
        for index in range(1, 4):
            for marker in ("start", "end"):
                if responses.count(f"<!-- answer-{index}:{marker} -->") != 1:
                    raise ValueError(f"Restore the markers for {track} question {index}.")


def build_release(root: Path, destination: Path) -> Path:
    """Build and read back a deterministic ZIP containing exactly RELEASE_FILES."""
    root = root.resolve()
    check_starter(root)
    for name in RELEASE_FILES:
        path = root / name
        if path.resolve() != path or not path.is_file():
            raise ValueError(f"Missing or linked release file: {name}")
        if path.name.lower() == "apidata.toml":
            raise ValueError("The release allowlist contains a credential file.")
    destination = destination.resolve()
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as scratch:
        staged = Path(scratch) / destination.name
        with ZipFile(staged, "w") as archive:
            for name in sorted(RELEASE_FILES):
                entry = ZipInfo(f"{PACKAGE}/{name}", date_time=(2026, 12, 1, 0, 0, 0))
                entry.compress_type = ZIP_DEFLATED
                entry.external_attr = 0o100644 << 16
                archive.writestr(entry, (root / name).read_bytes())
        with ZipFile(staged) as archive:
            expected = {f"{PACKAGE}/{name}" for name in RELEASE_FILES}
            if len(archive.namelist()) != len(expected) or set(archive.namelist()) != expected or archive.testzip():
                raise ValueError("The release ZIP failed the file-list or integrity check.")
        staged.replace(destination)
    return destination


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=ROOT)
    parser.add_argument("--output", type=Path, default=ROOT / "dist" / f"{PACKAGE}-student.zip")
    options = parser.parse_args()
    print(build_release(options.root, options.output))
