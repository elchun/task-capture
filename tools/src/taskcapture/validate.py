"""Check that a session is complete and internally consistent before processing it."""
from __future__ import annotations

from dataclasses import dataclass, field

import numpy as np

from .session import Session, Take

# Below this share of normally-tracked frames, a take's camera poses are not trustworthy.
MIN_NORMAL_TRACKING = 0.9


@dataclass
class Report:
    errors: list[str] = field(default_factory=list)
    warnings: list[str] = field(default_factory=list)

    @property
    def ok(self) -> bool:
        return not self.errors


def validate(session: Session, decode_video: bool = True) -> Report:
    report = Report()
    if session.stage != "finished":
        report.warnings.append(f"session stage is {session.stage!r}, not 'finished'")

    if not session.objects:
        report.errors.append("no objects were scanned")
    for obj in session.objects:
        if obj.model is None or not obj.model.is_file():
            report.errors.append(f"object {obj.name!r}: model.usdz missing")
        if not obj.images_dir.is_dir() or not any(obj.images_dir.iterdir()):
            report.errors.append(f"object {obj.name!r}: no capture images")

    room = session.room
    if room is None:
        report.errors.append("no room scan")
    else:
        for label, path in (("room.usdz", room.usdz), ("room.json", room.json), ("world map", room.world_map)):
            if not path.is_file():
                report.errors.append(f"room: {label} missing ({path})")

    if not session.takes:
        report.errors.append("no takes recorded")
    for take in session.takes:
        _validate_take(take, report, decode_video)
    return report


def _validate_take(take: Take, report: Report, decode_video: bool) -> None:
    p = f"{take.id}"
    if not take.dir.is_dir():
        report.errors.append(f"{p}: folder missing")
        return
    for name in ("rgb.mp4", "odometry.csv", "imu.csv", "camera_matrix.csv"):
        if not (take.dir / name).is_file():
            report.errors.append(f"{p}: {name} missing")
    if report.errors and any(e.startswith(f"{p}:") for e in report.errors):
        return

    n = len(take)
    if n == 0:
        report.errors.append(f"{p}: odometry.csv has no frames")
        return
    if n != take.entry["frame_count"]:
        report.errors.append(f"{p}: odometry.csv has {n} rows, session.json says {take.entry['frame_count']}")

    for sub in ("depth", "confidence"):
        count = len(list((take.dir / sub).glob("*.png")))
        if count != n:
            report.errors.append(f"{p}: {sub}/ has {count} frames, odometry.csv has {n}")

    if decode_video:
        frames = take.video_frame_count()
        if frames != n:
            report.errors.append(f"{p}: rgb.mp4 has {frames} frames, odometry.csv has {n}")

    ts = take.timestamps
    if np.any(np.diff(ts) <= 0):
        report.errors.append(f"{p}: timestamps are not strictly increasing")

    normal = float(np.mean(take.tracking_state == "normal"))
    if normal < MIN_NORMAL_TRACKING:
        report.warnings.append(f"{p}: only {normal:.0%} of frames had normal ARKit tracking")

    dropped = take.entry.get("dropped_frames", 0)
    if dropped and dropped > 0.05 * (n + dropped):
        report.warnings.append(f"{p}: {dropped} frames dropped while recording ({n} saved)")
