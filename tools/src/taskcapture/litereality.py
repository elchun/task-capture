"""Write a take as a LiteReality scan folder, so LiteReality-Agent can reconstruct the room.

Output layout (what LiteReality-Agent's read_scan / scanner_capture code reads):

    out/
      frame_00000.jpg   frame_00000.json   depth_00000.png   conf_00000.png
      ...
      roomplan/room.usdz

frame_NNNNN.json holds `cameraPoseARFrame` (row-major 4x4 camera->world, ARKit camera
convention), `intrinsics` (row-major 3x3 for the jpg), `projectionMatrix` (row-major 4x4,
OpenGL-style, derived from the intrinsics), `frame_index` and `time`.
"""
from __future__ import annotations

import json
import shutil
from pathlib import Path

import numpy as np

from .session import Session

NEAR, FAR = 0.001, 1000.0


def projection_from_intrinsics(K: np.ndarray, width: int, height: int) -> np.ndarray:
    """OpenGL projection for a camera looking down -z with y up, matching ARKit's projectionMatrix."""
    fx, fy, cx, cy = K[0, 0], K[1, 1], K[0, 2], K[1, 2]
    return np.array([
        [2 * fx / width, 0.0, 1 - 2 * cx / width, 0.0],
        [0.0, 2 * fy / height, 2 * cy / height - 1, 0.0],
        [0.0, 0.0, -(FAR + NEAR) / (FAR - NEAR), -2 * FAR * NEAR / (FAR - NEAR)],
        [0.0, 0.0, -1.0, 0.0],
    ])


def export_take(session: Session, take_id: str, out: str | Path, stride: int = 1, jpeg_quality: int = 95) -> int:
    """Write every `stride`-th frame of a take. Returns the number of frames written."""
    import cv2

    take = session.take(take_id)
    room = session.room
    if room is None or not room.usdz.is_file():
        raise FileNotFoundError(f"{session.dir}: session has no room.usdz")
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    (out / "roomplan").mkdir(exist_ok=True)
    shutil.copy2(room.usdz, out / "roomplan" / "room.usdz")

    written = 0
    for i, rgb in take.frames():
        if i % stride:
            continue
        if i >= len(take):
            break
        h, w = rgb.shape[:2]
        K = take.K(i)
        cv2.imwrite(str(out / f"frame_{written:05d}.jpg"), cv2.cvtColor(rgb, cv2.COLOR_RGB2BGR),
                    [cv2.IMWRITE_JPEG_QUALITY, jpeg_quality])
        shutil.copy2(take.dir / "depth" / f"{i:06d}.png", out / f"depth_{written:05d}.png")
        shutil.copy2(take.dir / "confidence" / f"{i:06d}.png", out / f"conf_{written:05d}.png")
        meta = {
            "frame_index": written,
            "source_frame": i,
            "time": float(take.timestamps[i]),
            "cameraPoseARFrame": take.pose_arkit(i).reshape(-1).tolist(),
            "intrinsics": K.reshape(-1).tolist(),
            "projectionMatrix": projection_from_intrinsics(K, w, h).reshape(-1).tolist(),
            "tracking_state": str(take.tracking_state[i]),
        }
        with open(out / f"frame_{written:05d}.json", "w") as fh:
            json.dump(meta, fh)
        written += 1
    return written
