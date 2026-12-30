import subprocess
from pathlib import Path

from open_kritt_engine import repository


def _git(cwd: Path, *args: str) -> str:
    completed = subprocess.run(
        ["git", *args],
        cwd=cwd,
        check=True,
        text=True,
        capture_output=True,
    )
    return completed.stdout.strip()


def _sha256_remote(tmp_path: Path) -> tuple[Path, str]:
    remote = tmp_path / "remote.git"
    work = tmp_path / "work"
    work.mkdir()
    _git(work, "init", "--object-format=sha256", "--quiet")
    _git(work, "config", "user.email", "scan@example.test")
    _git(work, "config", "user.name", "Scan")
    (work / "README.md").write_text("sha256 repo\n", encoding="utf-8")
    _git(work, "add", "README.md")
    _git(work, "commit", "--quiet", "-m", "init")
    commit = _git(work, "rev-parse", "HEAD")
    subprocess.run(["git", "clone", "--bare", str(work), str(remote)], check=True, capture_output=True)
    return remote, commit


def test_detect_remote_object_format_reads_sha256(tmp_path):
    remote, _commit = _sha256_remote(tmp_path)
    assert repository.detect_remote_object_format(str(remote)) == "sha256"


def test_checkout_repo_fetches_sha256_commit(monkeypatch, tmp_path):
    remote, commit = _sha256_remote(tmp_path)
    monkeypatch.setattr(repository, "github_clone_url", lambda _repo_full: str(remote))

    repo_dir, checked_out = repository.checkout_repo("owner/sha256-repo", commit, str(tmp_path / "cache"))

    assert checked_out == commit
    assert repository.local_object_format(repo_dir) == "sha256"
    assert (Path(repo_dir) / "README.md").read_text(encoding="utf-8") == "sha256 repo\n"


def test_checkout_repo_replaces_sha1_cache_for_sha256_remote(monkeypatch, tmp_path):
    remote, commit = _sha256_remote(tmp_path)
    monkeypatch.setattr(repository, "github_clone_url", lambda _repo_full: str(remote))
    cache = tmp_path / "cache"
    stale = cache / "owner__sha256-repo"
    stale.mkdir(parents=True)
    _git(stale, "init", "--quiet")

    repo_dir, checked_out = repository.checkout_repo("owner/sha256-repo", commit, str(cache))

    assert checked_out == commit
    assert repository.local_object_format(repo_dir) == "sha256"
