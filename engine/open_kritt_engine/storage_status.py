import json
import logging
import os
import shutil
import time
from pathlib import Path

LOGGER = logging.getLogger("open_kritt_engine.storage_status")
SNAPSHOT_NAME = "engine-storage.json"
CLEANUP_REQUEST_NAME = "engine-cleanup.request"
ALERT_USED_RATIO = 0.85


def snapshot_path(data_dir: str) -> Path:
    return Path(data_dir) / SNAPSHOT_NAME


def cleanup_request_path(data_dir: str) -> Path:
    return Path(data_dir) / CLEANUP_REQUEST_NAME


def _usage(path: str | None) -> dict[str, int] | None:
    if not path:
        return None
    try:
        usage = shutil.disk_usage(path)
    except OSError as exc:
        LOGGER.warning("could not read storage for %s: %s", path, exc)
        return None
    return {
        "path": path,
        "total_bytes": int(usage.total),
        "used_bytes": int(usage.used),
        "free_bytes": int(usage.free),
    }


def collect_storage_status(
    *,
    data_dir: str,
    checkout_cache_dir: str | None = None,
    min_free_bytes: int = 0,
) -> dict[str, object]:
    data = _usage(data_dir)
    checkout = _usage(checkout_cache_dir) if checkout_cache_dir and checkout_cache_dir != data_dir else None
    free_bytes = None if data is None else int(data["free_bytes"])
    used_ratio = None
    if data and data["total_bytes"]:
        used_ratio = data["used_bytes"] / data["total_bytes"]
    alert = bool(
        (free_bytes is not None and min_free_bytes > 0 and free_bytes < min_free_bytes)
        or (used_ratio is not None and used_ratio >= ALERT_USED_RATIO)
        or (
            checkout is not None
            and checkout["total_bytes"]
            and checkout["used_bytes"] / checkout["total_bytes"] >= ALERT_USED_RATIO
        )
    )
    return {
        "checked_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "data": data,
        "checkout_cache": checkout,
        "min_free_bytes": int(min_free_bytes),
        "alert": alert,
    }


def write_storage_snapshot(data_dir: str, status: dict[str, object]) -> None:
    path = snapshot_path(data_dir)
    tmp = path.with_suffix(".json.tmp")
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp.write_text(json.dumps(status, indent=2) + "\n", encoding="utf-8")
        os.replace(tmp, path)
    except OSError as exc:
        LOGGER.warning("could not write storage snapshot %s: %s", path, exc)


def consume_cleanup_request(data_dir: str) -> bool:
    path = cleanup_request_path(data_dir)
    try:
        if not path.exists():
            return False
        path.unlink()
        return True
    except OSError as exc:
        LOGGER.warning("could not consume cleanup request %s: %s", path, exc)
        return False
