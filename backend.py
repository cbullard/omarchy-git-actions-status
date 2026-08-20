#!/usr/bin/env python3
"""Small backend for the Omarchy GitHub Actions bar plugin."""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path


CONFIG_DIR = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config")) / "omarchy"
CONFIG_PATH = CONFIG_DIR / "github-actions.json"
STATE_DIR = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state")) / "omarchy/github-actions"
SEEN_PATH = STATE_DIR / "seen.json"


def load_json(path: Path, fallback):
    try:
        value = json.loads(path.read_text())
        return value
    except (OSError, ValueError):
        return fallback


def save_json(path: Path, value) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(json.dumps(value, indent=2) + "\n")
    temporary.replace(path)


def config() -> dict:
    value = load_json(CONFIG_PATH, {})
    return {
        "roots": [str(item) for item in value.get("roots", []) if item],
        "selected": [str(item) for item in value.get("selected", []) if item],
        "localRepos": {
            str(key): str(path)
            for key, path in value.get("localRepos", {}).items()
            if key and path
        },
    }


def run(command: list[str], *, timeout: int = 20) -> subprocess.CompletedProcess:
    environment = os.environ.copy()
    environment["MISE_QUIET"] = "1"
    return subprocess.run(
        command,
        text=True,
        capture_output=True,
        timeout=timeout,
        env=environment,
    )


def github_name(remote: str) -> str | None:
    value = remote.strip()
    patterns = (
        r"^git@github\.com:([^/]+/[^/]+?)(?:\.git)?$",
        r"^ssh://git@github\.com/([^/]+/[^/]+?)(?:\.git)?$",
        r"^https?://github\.com/([^/]+/[^/]+?)(?:\.git)?/?$",
    )
    for pattern in patterns:
        match = re.match(pattern, value, re.IGNORECASE)
        if match:
            return match.group(1).removesuffix(".git")
    return None


def scan_root(root: str, max_depth: int = 6) -> dict[str, str]:
    base = Path(root).expanduser().resolve()
    if not base.is_dir():
        return {}

    found: dict[str, str] = {}
    for directory, dirs, _files in os.walk(base):
        current = Path(directory)
        try:
            depth = len(current.relative_to(base).parts)
        except ValueError:
            continue
        if depth >= max_depth:
            dirs[:] = []
        if ".git" not in dirs:
            dirs[:] = [name for name in dirs if not name.startswith(".")]
            continue

        dirs.remove(".git")
        result = run(["git", "-C", str(current), "remote", "get-url", "origin"], timeout=4)
        if result.returncode == 0:
            name = github_name(result.stdout)
            if name:
                found[name] = str(current)
        dirs[:] = []
    return found


def accessible_repositories() -> list[dict]:
    result = run(
        [
            "gh", "api", "--method", "GET", "user/repos",
            "-f", "affiliation=owner,collaborator,organization_member",
            "-f", "sort=pushed", "-f", "direction=desc", "-f", "per_page=100",
            "--paginate", "--slurp",
        ],
        timeout=45,
    )
    if result.returncode != 0:
        raise RuntimeError(result.stderr.strip() or "Unable to list GitHub repositories")

    pages = json.loads(result.stdout or "[]")
    repositories = []
    for page in pages:
        for repo in page:
            if repo.get("archived"):
                continue
            repositories.append(
                {
                    "name": repo.get("full_name", ""),
                    "private": bool(repo.get("private")),
                    "pushedAt": repo.get("pushed_at", ""),
                }
            )
    return [repo for repo in repositories if repo["name"]]


def repository_options() -> list[dict]:
    current = config()
    local: dict[str, str] = {}
    for root in current["roots"]:
        local.update(scan_root(root))
    current["localRepos"] = local
    save_json(CONFIG_PATH, current)

    remote = accessible_repositories()
    by_name = {repo["name"]: repo for repo in remote}
    for name in local:
        by_name.setdefault(name, {"name": name, "private": False, "pushedAt": ""})

    ordered = sorted(
        by_name.values(),
        key=lambda repo: (repo["name"] not in local, repo.get("pushedAt", "")),
        reverse=False,
    )
    options = []
    for repo in ordered:
        name = repo["name"]
        if name in local:
            description = f"On this computer · {local[name]}"
        else:
            description = "GitHub · " + ("private" if repo.get("private") else "public")
        options.append({"value": name, "label": name, "description": description})
    return options


def current_branch(path: str) -> str:
    result = run(["git", "-C", path, "branch", "--show-current"], timeout=4)
    return result.stdout.strip() if result.returncode == 0 else ""


def latest_run(repo: str, local_path: str = "") -> dict:
    command = [
        "gh", "run", "list", "--repo", repo, "--limit", "1",
        "--json", "databaseId,status,conclusion,workflowName,headBranch,url,displayTitle,updatedAt",
    ]
    branch = current_branch(local_path) if local_path else ""
    if branch:
        command.extend(["--branch", branch])
    result = run(command, timeout=25)
    if result.returncode != 0:
        return {"repo": repo, "state": "error", "error": result.stderr.strip(), "branch": branch}
    runs = json.loads(result.stdout or "[]")
    if not runs:
        return {"repo": repo, "state": "none", "branch": branch}

    item = runs[0]
    status = item.get("status") or ""
    conclusion = item.get("conclusion") or ""
    state = "running" if status != "completed" else conclusion or "completed"
    return {
        "repo": repo,
        "id": item.get("databaseId"),
        "state": state,
        "status": status,
        "conclusion": conclusion,
        "workflow": item.get("workflowName") or "Workflow",
        "branch": item.get("headBranch") or branch,
        "title": item.get("displayTitle") or "",
        "url": item.get("url") or "",
        "updatedAt": item.get("updatedAt") or "",
    }


def send_completion_notifications(runs: list[dict]) -> None:
    previous = load_json(SEEN_PATH, {})
    current = {}
    for item in runs:
        run_id = str(item.get("id") or "")
        if not run_id:
            continue
        key = item["repo"]
        state = item.get("state", "")
        current[key] = {"id": run_id, "state": state}
        old = previous.get(key, {})
        if old.get("id") == run_id and old.get("state") == "running" and state != "running":
            success = state == "success"
            subprocess.Popen(
                [
                    "notify-send", "-a", "GitHub Actions",
                    "-u", "normal" if success else "critical",
                    "GitHub Actions " + ("passed" if success else "failed"),
                    f"{key} · {item.get('workflow', 'Workflow')}",
                ],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
    save_json(SEEN_PATH, current)


def status() -> dict:
    current = config()
    selected = current["selected"]
    if not selected:
        return {"state": "idle", "runs": [], "message": "Choose repositories to watch"}

    with ThreadPoolExecutor(max_workers=min(4, len(selected))) as pool:
        futures = [
            pool.submit(latest_run, repo, current["localRepos"].get(repo, ""))
            for repo in selected
        ]
        runs = [future.result() for future in futures]

    runs.sort(key=lambda item: item.get("updatedAt", ""), reverse=True)
    send_completion_notifications(runs)
    states = {item.get("state") for item in runs}
    failures = {"failure", "cancelled", "timed_out", "action_required", "startup_failure", "error"}
    if "running" in states:
        overall = "running"
    elif states & failures:
        overall = "failure"
    elif "success" in states:
        overall = "success"
    else:
        overall = "idle"
    return {"state": overall, "runs": runs, "message": f"Watching {len(selected)} repositories"}


def main() -> int:
    command = sys.argv[1] if len(sys.argv) > 1 else "status"
    current = config()
    if command == "config":
        print(json.dumps(current))
    elif command == "options":
        print(json.dumps(repository_options()))
    elif command == "set-root":
        root = str(Path(sys.argv[2]).expanduser().resolve()) if len(sys.argv) > 2 and sys.argv[2] else ""
        current["roots"] = [root] if root else []
        save_json(CONFIG_PATH, current)
    elif command == "set-selections":
        values = json.loads(sys.argv[2]) if len(sys.argv) > 2 else []
        current["selected"] = sorted({str(value) for value in values if value})
        save_json(CONFIG_PATH, current)
    elif command == "status":
        print(json.dumps(status()))
    else:
        raise SystemExit(f"Unknown command: {command}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as error:
        print(json.dumps({"error": str(error)}))
        raise SystemExit(1)
