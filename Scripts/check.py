"""Independent end-to-end checks against the packaged CLI, using disposable files."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
from time import monotonic


def verify(source, backup, status, *flags):
    proc = subprocess.run(
        [args.bin, "verify", *flags, source, backup], capture_output=True, timeout=180
    )
    assert proc.returncode == status, (proc.returncode, proc.stderr)
    return json.loads(proc.stdout) if proc.stdout else None


def snapshot(root):
    return {
        path: (path.stat().st_mtime_ns, hashlib.sha256(path.read_bytes()).digest())
        for path in root.rglob("*") if path.is_file() and not path.is_symlink()
    }


def run(root):
    source, backup = root / "Original", root / "Copy"
    source.mkdir()
    backup.mkdir()
    assert verify(source, backup, 3)["entries"] == []
    assert verify(source, source, 2) is None
    assert verify(root, source, 2) is None
    assert verify(backup, root / "Absent", 2) is None
    (source / "a").write_bytes(b"abc")
    (backup / "a").write_bytes(b"abc")
    (source / ".private").write_bytes(b"hidden")
    assert verify(source, backup, 0)["entries"][0]["sourceHash"] == hashlib.sha256(b"abc").hexdigest()
    assert verify(source, backup, 1, "--hidden")["counts"]["missing"] == 1
    (backup / "link").symlink_to(source, target_is_directory=True)
    assert verify(source, backup, 2)["counts"]["issue"] == 1
    (backup / "link").unlink()

    expected = {"a": "identical"}
    for i in range(args.files):
        name = f"旅程 {i % 64}/item-{i}.txt"
        a, b = source / name, backup / name
        a.parent.mkdir(exist_ok=True)
        b.parent.mkdir(exist_ok=True)
        mode = i % 10
        payload = str(i).encode() + b"-" * 1024
        if mode != 1:
            a.write_bytes(payload)
        if mode != 0:
            b.write_bytes({2: payload[:-1] + b"!", 3: payload[:-1]}.get(mode, payload))
        expected[name] = {0: "missing", 1: "extra", 2: "changed", 3: "changed"}.get(mode, "identical")
    before = snapshot(root)
    started = monotonic()
    report = verify(source, backup, 1)
    elapsed = monotonic() - started
    actual = {entry["path"]: entry["verdict"] for entry in report["entries"]}
    assert actual == expected and len(actual) == len(report["entries"])
    assert snapshot(root) == before
    print(f"{len(expected)} visible paths in {elapsed:.3f}s. Counts: {report['counts']}. Inputs unchanged.")

    big = root / "Large"
    twin = root / "Twin"
    big.mkdir()
    twin.mkdir()
    for directory, byte in ((big, b"a"), (twin, b"b")):
        with (directory / "tail.bin").open("wb") as f:
            f.seek(args.mib * 1024 * 1024 - 1)
            f.write(byte)
    started = monotonic()
    item = verify(big, twin, 1)["entries"][0]
    assert item["verdict"] == "changed" and item["sourceHash"] != item["backupHash"]
    print(f"Last-byte mismatch in two {args.mib} MiB sparse files in {monotonic() - started:.3f}s.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--bin", default="dist/TwinHarbor.app/Contents/MacOS/TwinHarbor")
    parser.add_argument("--files", type=int, default=1000)
    parser.add_argument("--mib", type=int, default=32)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as directory:
        run(Path(directory))
