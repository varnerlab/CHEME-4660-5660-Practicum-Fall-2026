"""Validate the committed practicum tree and build its student ZIP."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import io
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from zipfile import ZipFile

from build_release import PACKAGE, RELEASE_FILES, ROOT, build_release, check_starter

sys.path.insert(0, str(ROOT / "instructor/tests/fixtures"))
from submission_proof import fill_track, prepare_track

CHECK_COUNTS = {"standard": 13, "advanced": 16, "expert": 8}


def require(condition: bool, message: str) -> None:
    """Stop at the first failed proof."""
    if not condition:
        raise RuntimeError(message)


def run_julia(root: Path, environment: dict, *arguments: str) -> str:
    """Run Julia with the offline test environment and save a bounded error on failure."""
    process = subprocess.run(
        ["julia", "--project=.", "--startup-file=no", *arguments], cwd=root,
        env=environment, capture_output=True, text=True, timeout=900,
    )
    if process.returncode != 0:
        raise RuntimeError(
            f"{arguments[0]} failed in {root.name}:\n{process.stdout[-16000:]}\n{process.stderr[-4000:]}"
        )
    return process.stdout


def proof_track(student: Path, work: Path, references: Path, environment: dict, track: str) -> None:
    """Check one starter, its private solution, and the filled copy of the shipped starter."""
    shutil.copytree(student, work)
    prepare_track(work, track, paper=False)
    total = CHECK_COUNTS[track]
    run_julia(work, environment, "check_submission.jl")
    report = work / "results" / "Report.md"
    starter = report.read_text()
    require(f"checks: 0/{total}\n" in starter and "score: 0\n" in starter,
            f"{track} starter did not score 0.")

    prepare_track(work, track, paper=True)
    local_references = work / "instructor" / "reference"
    local_references.mkdir(parents=True)
    source = f"{track.title()}.jl"
    shutil.copyfile(references / source, local_references / source)
    passing = {}
    for mode in ("solution", "filled"):
        extra = ["--solution"]
        if mode == "filled":
            fill_track(work / "src" / source)
            extra = []
        run_julia(work, environment, "check_submission.jl", *extra)
        content = report.read_text()
        require(f"checks: {total}/{total}\n" in content and "score: 3 or 4\n" in content,
                f"{track} {mode} did not pass all checks.\n{content}")
        passing[mode] = [line for line in content.splitlines() if not line.startswith("generated: ")]
    require(passing["solution"] == passing["filled"], f"{track} solution and filled reports differ.")
    print(f"{track.title()}: starter 0/{total}; solution and filled {total}/{total}; reports match.", flush=True)


def validate(commit: str) -> Path:
    """Validate the Git snapshot, then publish only the locally verified files to dist/."""
    with tempfile.TemporaryDirectory(prefix="practicum-validation-") as temporary:
        work = Path(temporary)
        snapshot = work / "snapshot"
        snapshot.mkdir()
        # The source archive is what GitHub gives students as Source code (zip): exactly the release files.
        archived = subprocess.check_output(["git", "archive", "--format=zip", commit], cwd=ROOT)
        with ZipFile(io.BytesIO(archived)) as tree:
            names = {name for name in tree.namelist() if not name.endswith("/")}
        expected = set(RELEASE_FILES)
        require(names == expected, f"The source archive differs from the release files. Missing: "
                f"{sorted(expected - names)}. Extra: {sorted(names - expected)}.")

        # The snapshot holds every tracked file, including the instructor files that the archive leaves out.
        git_environment = dict(os.environ, GIT_INDEX_FILE=str(work / "index"))
        subprocess.run(["git", "read-tree", commit], cwd=ROOT, env=git_environment, check=True)
        subprocess.run(["git", "checkout-index", "--all", f"--prefix={snapshot}/"], cwd=ROOT,
                       env=git_environment, check=True)

        local_zip = build_release(snapshot, work / f"{PACKAGE}-student.zip")
        with ZipFile(local_zip) as archive:
            archive.extractall(work)
        student = work / PACKAGE
        require(not (student / "instructor").exists(), "Instructor files entered the student ZIP.")
        require(not any(path.name.lower() == "apidata.toml" for path in student.rglob("*")),
                "A credential file entered the student ZIP.")
        check_starter(student)
        quick_instructions = (student / "README.md").read_text()
        for link in ("4660/README.md", "5660/README.md", "Expert/README.md", "PAPER-TRADING.md"):
            require(link in quick_instructions, f"Root README must link to {link}.")

        # Proof processes have no inherited credentials or assistant session state.
        home = Path.home()
        depot = work / "depot"
        depot.mkdir()
        environment = {
            "HOME": str(home),
            "PATH": os.environ.get("PATH", os.defpath),
            "LANG": "en_US.UTF-8",
            "JULIA_DEPOT_PATH": os.pathsep.join((str(depot), os.environ.get("JULIA_DEPOT_PATH", str(home / ".julia")))),
            "JULIA_PKG_OFFLINE": "true",
            "JULIA_PKG_PRECOMPILE_AUTO": "0",
            "ALPACA_CREDENTIALS": str(work / "absent" / "apidata.toml"),
        }
        references = ROOT / "instructor" / "reference"
        shutil.copytree(references, snapshot / "instructor" / "reference")
        with ThreadPoolExecutor(max_workers=4) as jobs:
            suite = jobs.submit(run_julia, snapshot, environment, "instructor/tests/runtests.jl", "--solution")
            proofs = [
                jobs.submit(proof_track, student, work / track, references, environment, track)
                for track in CHECK_COUNTS
            ]
            for proof in proofs:
                proof.result()
            print(suite.result().strip(), flush=True)

        # Copy the tested ZIP and an exact file manifest out of the temporary workspace.
        destination = ROOT / "dist"
        destination.mkdir(exist_ok=True)
        target = destination / local_zip.name
        shutil.copyfile(local_zip, target)
        manifest = destination / "release-files.txt"
        manifest.write_text("".join(f"{name}\n" for name in sorted(RELEASE_FILES)))
        print(f"{len(RELEASE_FILES)} student files verified at {commit}.", flush=True)
        return target


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ref", default="HEAD", help="Git ref to validate")
    parser.add_argument("--tag", help="Release tag, which must identify the same commit")
    options = parser.parse_args()
    commit = subprocess.check_output(
        ["git", "rev-parse", "--verify", "--end-of-options", options.ref + "^{commit}"], cwd=ROOT, text=True,
    ).strip()

    # A release tag must identify the checked commit, and the student download steps must link to the tag.
    if options.tag:
        tagged = subprocess.check_output(
            ["git", "rev-parse", "--verify", "--end-of-options", options.tag + "^{commit}"], cwd=ROOT, text=True,
        ).strip()
        require(tagged == commit, f"The tag {options.tag} does not identify {commit}.")
        for name in ("README.md", "instructor/canvas-assignment-description.html"):
            text = subprocess.check_output(["git", "show", f"{commit}:{name}"], cwd=ROOT, text=True)
            require(f"/releases/tag/{options.tag}" in text, f"{name} does not link to the release tag {options.tag}.")
    print(validate(commit))
