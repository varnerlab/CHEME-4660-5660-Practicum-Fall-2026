"""Validate a practicum ZIP and copy its grading inputs into a trusted working copy."""

import re
import shutil
import stat
import sys
import zipfile
from pathlib import Path

MAX_ARCHIVE_BYTES = 512 * 1024 * 1024
MAX_MEMBERS = 4096
MAX_INPUT_BYTES = 32 * 1024 * 1024
TRACK_NAMES = {"standard": "Standard", "advanced": "Advanced", "expert": "Expert"}
DIRECTORIES = {"config/", "src/", "responses/", "results/", "logs/", "logs/paper/"}
RESULTS = {
    "results/backtest.jld2",
    "results/stress.jld2",
    "results/FundReport.html",
    "results/Report.md",
}
# The paper logs that submit.jl ships and the checker may read. sent.csv records each practicum order that was sent,
# skipped, canceled, or refused.
PAPER_INPUTS = {"logs/paper/" + name for name in ("books.csv", "fills.csv", "ledger.csv", "sent.csv")}
# The submit.jl of release 2026.3 and later writes the release into RELEASE.txt. A ZIP without the file comes from
# release 2026.1.
FIRST_RELEASE = "2026.1"


class SubmissionError(Exception):
    """An archive error with a fixed diagnostic suitable for the grading CSV."""


def validate_entries(archive):
    """Check all member names and modes before reading any member body."""
    entries = archive.infolist()
    if len(entries) > MAX_MEMBERS:
        raise SubmissionError("ZIP contains too many entries.")
    for info in entries:
        parts = info.orig_filename.replace("\\", "/").rstrip("/").split("/")
        if parts[-1].casefold() == "apidata.toml":
            raise SubmissionError("ZIP contains apidata.toml. Move credentials outside the practicum folder.")

    seen = {}
    for info in entries:
        name = info.orig_filename
        components = (name[:-1] if name.endswith("/") else name).split("/")
        if "\\" in name or any(part in ("", ".", "..") for part in components):
            raise SubmissionError("ZIP contains an unsafe path.")
        if any(ord(char) < 32 or ord(char) == 127 for char in name):
            raise SubmissionError("ZIP contains an unsafe path.")
        mode = stat.S_IFMT(info.external_attr >> 16)
        expected_mode = stat.S_IFDIR if info.is_dir() else stat.S_IFREG
        if mode not in (0, expected_mode):
            raise SubmissionError("ZIP contains a link or a special file.")
        if info.flag_bits & 1:
            raise SubmissionError("ZIP contains an encrypted entry.")
        if name in seen:
            raise SubmissionError("ZIP contains a duplicate path.")
        seen[name] = info
    return seen


def required_inputs(archive, members):
    """Read the small track file and form the four paths required by submit.jl."""
    if "TRACK.txt" not in members or members["TRACK.txt"].file_size > 64:
        raise SubmissionError("ZIP needs a valid TRACK.txt.")
    track = archive.read(members["TRACK.txt"]).decode("utf-8").strip().lower()
    if track not in TRACK_NAMES:
        raise SubmissionError("TRACK.txt must contain standard, advanced, or expert.")
    track_name = TRACK_NAMES[track]
    required = {"TRACK.txt", "config/funds.toml", f"src/{track_name}.jl", f"responses/{track_name}.md"}
    missing = sorted(required - members.keys())
    if missing:
        raise SubmissionError("ZIP is missing " + ", ".join(missing) + ".")
    return track, required


def read_release(zip_path):
    """Read the release that built the ZIP from RELEASE.txt, without copying any file of the ZIP."""
    if zip_path.stat().st_size > MAX_ARCHIVE_BYTES:
        raise SubmissionError("ZIP exceeds the grading size limit.")
    with zipfile.ZipFile(zip_path) as archive:
        members = validate_entries(archive)
        if "RELEASE.txt" not in members:
            return FIRST_RELEASE
        if members["RELEASE.txt"].file_size > 64:
            raise SubmissionError("ZIP needs a valid RELEASE.txt.")
        release = archive.read(members["RELEASE.txt"]).decode("utf-8").strip()
    if re.fullmatch(r"\d{4}\.\d+", release) is None:
        raise SubmissionError("ZIP needs a valid RELEASE.txt.")
    return release


def extract_inputs(zip_path, workdir):
    """Stage only student files the trusted checker needs. Read results from the fresh run alone."""
    if zip_path.stat().st_size > MAX_ARCHIVE_BYTES:
        raise SubmissionError("ZIP exceeds the grading size limit.")
    with zipfile.ZipFile(zip_path) as archive:
        members = validate_entries(archive)
        track, required = required_inputs(archive, members)
        allowed = required | DIRECTORIES | RESULTS | PAPER_INPUTS | {"RELEASE.txt", "logs/paper/state.toml",
                                                                     "logs/paper/.gitkeep"}

        # Ticket paths use the same date and sequence format as submit.jl. The paper check reads the TOML tickets.
        ticket = re.compile(r"logs/paper/ticket-\d{4}-\d{2}-\d{2}(?:-\d+)?\.(toml|md)")
        tickets = set()
        for name in members:
            matched = ticket.fullmatch(name)
            if name not in allowed and matched is None:
                raise SubmissionError("ZIP contains a file outside the submission paths.")
            if matched is not None and matched.group(1) == "toml":
                tickets.add(name)
        to_copy = required | (PAPER_INPUTS & members.keys()) | tickets
        if sum(members[name].file_size for name in to_copy) > MAX_INPUT_BYTES:
            raise SubmissionError("The source, settings, answers, and paper logs exceed the grading size limit.")

        # Every written path comes from the fixed list above or matches the ticket pattern, never an unchecked ZIP member.
        for name in sorted(to_copy):
            target = workdir / name
            target.parent.mkdir(parents=True, exist_ok=True)
            with archive.open(members[name]) as source, target.open("wb") as output:
                shutil.copyfileobj(source, output)
    return track


def main():
    # With --release, print the release that built the ZIP. Otherwise copy the grading inputs into the working copy.
    try:
        if sys.argv[1] == "--release":
            release = read_release(Path(sys.argv[2]))
            print(f"release={release}")
            return 0
        track = extract_inputs(Path(sys.argv[1]), Path(sys.argv[2]))
    except SubmissionError as error:
        print(error)
        return 1
    except (OSError, ValueError, RuntimeError, NotImplementedError, EOFError, zipfile.BadZipFile):
        print("ZIP could not be read. Rebuild the submission with submit.jl.")
        return 1
    print(f"track={track}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
