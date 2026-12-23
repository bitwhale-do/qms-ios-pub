#!/usr/bin/env python3
"""Push the standalone QMS iOS Xcode project to its own GitHub repositories.

Isolated from any other project: only reads files under this script's parent
(QMS iOS root) and only writes to the two QMS repositories below.
Credentials are read from Windows Credential Manager via `git credential fill`;
nothing sensitive is written to disk.
"""
import argparse
import base64
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

# Clear proxy variables before any GitHub API call (system proxy causes 502 / empty reply).
for key in ("http_proxy", "https_proxy", "all_proxy", "ftp_proxy", "no_proxy",
            "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "FTP_PROXY", "NO_PROXY"):
    os.environ.pop(key, None)

ROOT = Path(__file__).resolve().parent.parent
REPOS = [
    "bitwhale-do/qms-ios-pub",   # Public, read by Codemagic free macOS runner
    "bitwhale-do/qms-ios",       # Private, source backup
]
BRANCH = "main"
EXCLUDE_DIRS = {".git", "__pycache__", ".workbuddy", "build", "Payload"}
EXCLUDE_SUFFIXES = (".ipa", ".zip", ".log", ".DS_Store", ".miora")


_TOKEN = None


def get_token() -> str:
    """Read GitHub PAT once, non-interactively (never pop up Git Credential Manager)."""
    global _TOKEN
    if _TOKEN:
        return _TOKEN
    if os.environ.get("QMS_GH_TOKEN"):
        _TOKEN = os.environ["QMS_GH_TOKEN"]
        return _TOKEN
    env = os.environ.copy()
    env["GCM_INTERACTIVE"] = "Never"
    env["GIT_TERMINAL_PROMPT"] = "0"
    proc = subprocess.run(
        ["git", "credential", "fill"],
        input="protocol=https\nhost=github.com\n\n",
        text=True, capture_output=True, check=True, env=env,
    )
    for line in proc.stdout.splitlines():
        if line.startswith("password="):
            _TOKEN = line[len("password="):]
            return _TOKEN
    raise RuntimeError("GitHub PAT not found in git credential fill")


class GitHub:
    def __init__(self, token: str):
        self.token = token
        self.branch = BRANCH

    def request(self, method: str, path: str, body: dict | None = None):
        url = "https://api.github.com" + path
        data = json.dumps(body).encode("utf-8") if body is not None else None
        headers = {
            "Accept": "application/vnd.github+json",
            "Authorization": "Bearer " + self.token,
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "qms-ios-push",
        }
        last_err = None
        for attempt in range(4):
            req = urllib.request.Request(url, data=data, headers=headers, method=method)
            try:
                with urllib.request.urlopen(req, timeout=30) as resp:
                    raw = resp.read()
                    return json.loads(raw) if raw else {}
            except urllib.error.HTTPError as exc:
                last_err = exc
                if exc.code in (429, 500, 502, 503, 504) and attempt < 3:
                    time.sleep(2 ** attempt)
                    continue
                raise RuntimeError(f"{method} {path} -> HTTP {exc.code}: {exc.read().decode('utf-8', 'replace')[:400]}")
            except Exception as exc:
                last_err = exc
                if attempt < 3:
                    time.sleep(2 ** attempt)
                    continue
                raise
        raise RuntimeError(f"GitHub request failed: {last_err}")

    def ensure_repo(self, repo: str, private: bool) -> None:
        created = False
        try:
            info = self.request("GET", f"/repos/{repo}")
        except RuntimeError as exc:
            if "HTTP 404" not in str(exc):
                raise
            name = repo.split("/", 1)[1]
            self.request("POST", "/user/repos", {
                "name": name,
                "private": private,
                "auto_init": False,
                "description": "Standalone QMS iOS board + WidgetKit app (Codemagic unsigned IPA)",
            })
            created = True
            info = self.request("GET", f"/repos/{repo}")
            print(f"Created repository: {repo} ({'private' if private else 'public'})")
        self.branch = info.get("default_branch", BRANCH)
        if created or self.head_commit(repo) == "(empty)":
            # GitHub rejects Git Data API blob writes on a completely empty repo.
            # Seed a root commit via the Contents API first.
            self.request("PUT", f"/repos/{repo}/contents/README.md", {
                "message": "init repository",
                "content": base64.b64encode(b"# QMS iOS\n").decode("ascii"),
            })
            info = self.request("GET", f"/repos/{repo}")
            self.branch = info.get("default_branch", BRANCH)
            print(f"Seeded initial commit on {repo} (branch={self.branch})")

    def head_commit(self, repo: str) -> str:
        try:
            info = self.request("GET", f"/repos/{repo}/commits/{self.branch}")
            return info["sha"][:12]
        except RuntimeError as exc:
            if "HTTP 404" in str(exc) or "HTTP 409" in str(exc):
                return "(empty)"
            raise


def collect_files() -> list[Path]:
    files = []
    for path in sorted(ROOT.rglob("*")):
        if not path.is_file():
            continue
        rel = path.relative_to(ROOT)
        if any(part in EXCLUDE_DIRS for part in rel.parts):
            continue
        if path.name.endswith(EXCLUDE_SUFFIXES):
            continue
        files.append(path)
    return files


def ensure_no_leaks(files: list[Path]) -> None:
    banned = ("Generated.xcconfig", "flutter_export_environment.sh",
              "gradle.properties", "loopway-release.jks", "codemagic.yaml.bak")
    for p in files:
        if p.name in banned:
            raise RuntimeError(f"Forbidden file in source tree: {p}")
    required = ["codemagic.yaml", "QMSBoard.xcodeproj/project.pbxproj",
                "QMSBoard/QMSBoardApp.swift", "QMSBoard/ContentView.swift",
                "QMSWidget/QMSWidget.swift"]
    rel_set = {str(p.relative_to(ROOT)).replace("\\", "/") for p in files}
    for item in required:
        if item not in rel_set:
            raise RuntimeError(f"Missing required file: {item}")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dry-run", action="store_true", help="list files only, no push")
    ap.add_argument("--token-stdin", action="store_true", help="read PAT from stdin once (no credential prompt)")
    ap.add_argument("--message", default="QMS iOS board + widget", help="commit message")
    args = ap.parse_args()
    if args.token_stdin:
        global _TOKEN
        _TOKEN = sys.stdin.read().strip()
        if not _TOKEN:
            raise RuntimeError("Empty PAT on stdin")

    files = collect_files()
    ensure_no_leaks(files)
    print(f"Files: {len(files)}, total bytes: {sum(p.stat().st_size for p in files)}")
    for p in files:
        print("  " + str(p.relative_to(ROOT)).replace("\\", "/"))
    if args.dry_run:
        return

    gh = GitHub(get_token())
    for repo in REPOS:
        gh.ensure_repo(repo, private=repo.endswith("/qms-ios"))
    payloads = [(str(p.relative_to(ROOT)).replace("\\", "/"),
                 base64.b64encode(p.read_bytes()).decode("ascii")) for p in files]

    for repo in REPOS:
        # Git blobs are repo-scoped: upload separately for each repository.
        tree = []
        for rel, content_b64 in payloads:
            blob = gh.request("POST", f"/repos/{repo}/git/blobs", {
                "content": content_b64,
                "encoding": "base64",
            })
            tree.append({"path": rel, "mode": "100644", "type": "blob", "sha": blob["sha"]})
        old = gh.head_commit(repo)
        new_tree = gh.request("POST", f"/repos/{repo}/git/trees", {"tree": tree})
        parents = [] if old == "(empty)" else [gh.request("GET", f"/repos/{repo}/commits/{gh.branch}")["sha"]]
        commit = gh.request("POST", f"/repos/{repo}/git/commits", {
            "message": args.message,
            "tree": new_tree["sha"],
            "parents": parents,
        })
        try:
            gh.request("PATCH", f"/repos/{repo}/git/refs/heads/{gh.branch}",
                       {"sha": commit["sha"], "force": False})
        except RuntimeError as exc:
            if "HTTP 404" in str(exc):
                gh.request("POST", f"/repos/{repo}/git/refs",
                           {"ref": f"refs/heads/{gh.branch}", "sha": commit["sha"]})
            else:
                raise
        print(f"Pushed {repo}: {old} -> {commit['sha'][:12]}")


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print("ERROR:", exc, file=sys.stderr)
        sys.exit(1)
