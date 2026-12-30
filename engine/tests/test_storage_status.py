from open_kritt_engine.storage_status import (
    collect_storage_status,
    consume_cleanup_request,
    write_storage_snapshot,
)


def test_storage_alert_when_free_space_is_below_floor(tmp_path, monkeypatch):
    monkeypatch.setattr(
        "open_kritt_engine.storage_status.shutil.disk_usage",
        lambda _path: type("U", (), {"total": 100, "used": 90, "free": 10})(),
    )
    status = collect_storage_status(data_dir=str(tmp_path), min_free_bytes=20)
    assert status["alert"] is True
    write_storage_snapshot(str(tmp_path), status)
    assert (tmp_path / "engine-storage.json").is_file()


def test_cleanup_request_is_consumed_once(tmp_path):
    request = tmp_path / "engine-cleanup.request"
    request.write_text("now\n", encoding="utf-8")
    assert consume_cleanup_request(str(tmp_path)) is True
    assert consume_cleanup_request(str(tmp_path)) is False
    assert not request.exists()
