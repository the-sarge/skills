#!/usr/bin/env python3
"""Stage the reviewed main-ci sources and workflow examples in a new directory."""

import argparse
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess

ASSETS = Path(__file__).resolve().parents[1] / "assets" / "async"
# Hash the individual inputs so an unrelated upstream commit needs no refresh.
# The transformations below apply ONLY to these exact bytes.
SOURCES = {
    "scripts/main-ci/adapter.go": "7d8be511ef23b951b5ada57af023ca3dd468ccf8c2a44650403ccd322b1b32f4",
    "scripts/main-ci/main.go": "0a7f32551c195b3686815a8c9bd1215a4d2955bf3764a3ee45c5efe311fa78e2",
    "scripts/main-ci/model.go": "5c5d03eb73b9bc2b26eb113c24bb5d2130224b0efd23492142e77e29da48b439",
    "scripts/main-ci/recovery.go": "7ac8d91f770e541a09a6c559eebf476d74eacfc04ca6bce370ef8e706ddec2f0",
    "scripts/main-ci-health.sh": "f6f1ea4bb06da3edf488068f1182effc54fc623612e1bed3385706350cc59180",
}


def cat_file(repo, *args):
    return subprocess.run(
        ["git", "--no-replace-objects", "-C", repo, "cat-file", *args],
        env={**os.environ, "GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": ""},
        capture_output=True,
    )


def read_source(repo, revision, path, expected):
    blob = cat_file(repo, "blob", f"{revision}:{path}")
    if blob.returncode or hashlib.sha256(blob.stdout).hexdigest() != expected:
        raise SystemExit(f"{path} missing or changed at {revision}. Check the local source and review any upstream diff.")
    return blob.stdout.decode()


def adapt(path, source):
    if path.endswith(".sh"):
        return source.replace("gridcast-main-ci-", "main-ci-").replace("GOEXPERIMENT=simd", "GOWORK=off")

    lines = source.splitlines(keepends=True)
    if path.endswith("/model.go"):
        lines[0] = "// Command main-ci evaluates and reports post-merge workflow\n"
        lines[36:46] = ['var ValidationLanes = []string{"main-full"}\n']
        lines[243] = lines[243].replace("non-documentation changes", "full validation required")
    elif path.endswith("/main.go"):
        # Incident tracking exemptions are local policy.
        lines[1195] = '\t\t\t"_Automated operational CI incident._\\n",\n'
    elif path.endswith("/adapter.go"):
        # No path can skip comprehensive validation by default.
        lines[24:32] = ["var DefaultDocsGlobs []string\n"]
    elif path.endswith("/recovery.go"):
        # Remove the upstream organization's implicit operator and its constant.
        # Keep the personal owner and explicit MQ_HEALTH_AUTH_LOGIN behavior.
        del lines[315:318]
        del lines[20:25]
    text = "".join(lines)
    # Normalize lane counts in comments and diagnostic text.
    text = text.replace(" 7 lanes ", " configured lanes ").replace(" 7 successful ", " configured successful ")
    for phrase in ("seven-lane", "7-lane", "seven"):
        text = text.replace(f" {phrase} ", " configured ")
    return text


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="authorized local Git checkout of the reference implementation")
    parser.add_argument("revision", help="full commit SHA")
    parser.add_argument("output", type=Path, help="new staging directory outside the target repository")
    args = parser.parse_args()
    if not re.fullmatch("[0-9a-f]{40}", args.revision):
        parser.error("supply a full lowercase commit SHA")
    if args.output.exists():
        parser.error("use a new staging directory")
    kind = cat_file(args.source, "-t", args.revision)
    if kind.returncode or kind.stdout.strip() != b"commit":
        parser.error("revision must identify a locally available commit object")
    files = {p: adapt(p, read_source(args.source, args.revision, p, sha)) for p, sha in SOURCES.items()}
    args.output.mkdir(mode=0o700)
    module = args.output / "scripts/main-ci"
    module.mkdir(parents=True)
    for path, content in files.items():
        (args.output / path).write_text(content)
    (args.output / "scripts/main-ci-health.sh").chmod(0o755)
    (module / "go.mod").write_text("module example.com/main-ci\n\ngo 1.27\n")
    shutil.copyfile(ASSETS / "contract_test.go", module / "contract_test.go")
    workflows = args.output / ".github/workflows"
    workflows.mkdir(parents=True)
    for name in ("main-ci.yml", "main-ci-authoritative.yml", "main-ci-validate.yml"):
        shutil.copyfile(ASSETS / name, workflows / name)
    print(f"Staged {args.output} from {args.revision}. Review and test before adoption.")


if __name__ == "__main__":
    main()
