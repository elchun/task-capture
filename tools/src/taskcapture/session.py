"""Read a Task Capture session folder exported from the iPhone app.

    from taskcapture import Session
    s = Session("2026-12-18_14-03-11")
    s.objects                 -> [ObjectScan(name, slug, images_dir, model)]
    s.room.usdz               -> Path to the RoomPlan room.usdz
    take = s.takes[0]
    take.description          -> "put the red mug in the sink"
    len(take)                 -> number of frames
    take.rgb(i)               -> HxWx3 uint8, 1920x1440 landscape (sensor orientation)
    take.depth(i)             -> 192x256 float32 metres (0 = no measurement)
    take.confidence(i)        -> 192x256 uint8, 0..2 (2 = high)
    take.K(i)                 -> 3x3 intrinsics for the rgb image
    take.K_depth(i)           -> the same intrinsics scaled to the depth map
    take.pose_cv(i)           -> 4x4 camera->world, OpenCV camera (x right, y down, z forward)
    take.pose_arkit(i)        -> 4x4 camera->world, ARKit camera (x right, y up, looks down -z)
    take.timestamps           -> (N,) seconds, same clock as imu.csv
    take.tracking_state       -> (N,) str, "normal" or "limited_*"

World frame: the ARKit world of the room scan (gravity-aligned, Y up, metres). room.usdz,
every take and every pose share it. Object models are in their own metric frame.
"""
from __future__ import annotations

import csv
import json
from dataclasses import dataclass
from functools import cached_property
from pathlib import Path

import numpy as np

FORMAT = "task-capture/1"

# Stray Scanner's quaternion is ARKit's camera rotated 180 degrees about its x axis.
FLIP_YZ = np.diag([1.0, -1.0, -1.0, 1.0])


def quat_to_matrix(qx: float, qy: float, qz: float, qw: float) -> np.ndarray:
    q = np.array([qw, qx, qy, qz], dtype=np.float64)
    q /= np.linalg.norm(q)
    w, x, y, z = q
    return np.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)],
    ])


@dataclass(frozen=True)
class ObjectScan:
    name: str
    slug: str
    images_dir: Path
    model: Path | None
    image_count: int


@dataclass(frozen=True)
class Room:
    usdz: Path
    json: Path
    world_map: Path


class Take:
    def __init__(self, session_dir: Path, entry: dict):
        self.id: str = entry["id"]
        self.description: str = entry["description"]
        self.dir = session_dir / entry["dir"]
        self.entry = entry
        self._video = None
        self._video_pos = 0

    # -- per-frame tables -----------------------------------------------------------------------
    @cached_property
    def _rows(self) -> list[dict[str, str]]:
        with open(self.dir / "odometry.csv", newline="") as fh:
            reader = csv.reader(fh, skipinitialspace=True)
            header = [h.strip() for h in next(reader)]
            return [dict(zip(header, (v.strip() for v in row))) for row in reader if row]

    def __len__(self) -> int:
        return len(self._rows)

    @cached_property
    def timestamps(self) -> np.ndarray:
        return np.array([float(r["timestamp"]) for r in self._rows])

    @cached_property
    def tracking_state(self) -> np.ndarray:
        return np.array([r.get("tracking_state", "normal") for r in self._rows])

    @cached_property
    def poses_cv(self) -> np.ndarray:
        out = np.zeros((len(self), 4, 4))
        for i, r in enumerate(self._rows):
            out[i, :3, :3] = quat_to_matrix(*(float(r[k]) for k in ("qx", "qy", "qz", "qw")))
            out[i, :3, 3] = [float(r[k]) for k in ("x", "y", "z")]
            out[i, 3, 3] = 1.0
        return out

    def pose_cv(self, i: int) -> np.ndarray:
        return self.poses_cv[i]

    def pose_arkit(self, i: int) -> np.ndarray:
        return self.poses_cv[i] @ FLIP_YZ

    def K(self, i: int) -> np.ndarray:
        r = self._rows[i]
        return np.array([
            [float(r["fx"]), 0.0, float(r["cx"])],
            [0.0, float(r["fy"]), float(r["cy"])],
            [0.0, 0.0, 1.0],
        ])

    def K_depth(self, i: int) -> np.ndarray:
        k = self.K(i).copy()
        dh, dw = self.depth(i).shape
        h, w = self.rgb_size[1], self.rgb_size[0]
        k[0] *= dw / w
        k[1] *= dh / h
        return k

    # -- images ---------------------------------------------------------------------------------
    def depth(self, i: int) -> np.ndarray:
        from PIL import Image
        return np.asarray(Image.open(self.dir / "depth" / f"{i:06d}.png"), dtype=np.float32) / 1000.0

    def confidence(self, i: int) -> np.ndarray:
        from PIL import Image
        return np.asarray(Image.open(self.dir / "confidence" / f"{i:06d}.png"), dtype=np.uint8)

    @cached_property
    def rgb_size(self) -> tuple[int, int]:
        import cv2
        cap = cv2.VideoCapture(str(self.dir / "rgb.mp4"))
        size = (int(cap.get(cv2.CAP_PROP_FRAME_WIDTH)), int(cap.get(cv2.CAP_PROP_FRAME_HEIGHT)))
        cap.release()
        return size

    def rgb(self, i: int) -> np.ndarray:
        """Frame i of rgb.mp4 as RGB. Sequential access is fast; random access seeks."""
        import cv2
        if self._video is None or i < self._video_pos:
            if self._video is not None:
                self._video.release()
            self._video = cv2.VideoCapture(str(self.dir / "rgb.mp4"))
            self._video_pos = 0
        while self._video_pos < i:
            if not self._video.grab():
                raise IndexError(f"rgb.mp4 has only {self._video_pos} frames")
            self._video_pos += 1
        ok, bgr = self._video.read()
        if not ok:
            raise IndexError(f"rgb.mp4 has no frame {i}")
        self._video_pos += 1
        return cv2.cvtColor(bgr, cv2.COLOR_BGR2RGB)

    def frames(self):
        """Yield (i, rgb) for every frame in order, decoding the video once."""
        import cv2
        cap = cv2.VideoCapture(str(self.dir / "rgb.mp4"))
        i = 0
        while True:
            ok, bgr = cap.read()
            if not ok:
                break
            yield i, cv2.cvtColor(bgr, cv2.COLOR_BGR2RGB)
            i += 1
        cap.release()

    def video_frame_count(self) -> int:
        """Decoded frame count (exact; CAP_PROP_FRAME_COUNT is only an estimate)."""
        return sum(1 for _ in self.frames())


class Session:
    def __init__(self, path: str | Path):
        self.dir = Path(path).expanduser().resolve()
        with open(self.dir / "session.json") as fh:
            self.manifest: dict = json.load(fh)
        fmt = self.manifest.get("format")
        if fmt != FORMAT:
            raise ValueError(f"{self.dir}: unsupported format {fmt!r}, expected {FORMAT!r}")

    @property
    def id(self) -> str:
        return self.manifest["id"]

    @property
    def stage(self) -> str:
        return self.manifest["stage"]

    @cached_property
    def objects(self) -> list[ObjectScan]:
        return [
            ObjectScan(
                name=o["name"],
                slug=o["slug"],
                images_dir=self.dir / o["images_dir"],
                model=self.dir / o["model"] if o.get("model") else None,
                image_count=o["image_count"],
            )
            for o in self.manifest.get("objects", [])
        ]

    @cached_property
    def room(self) -> Room | None:
        r = self.manifest.get("room")
        if not r:
            return None
        return Room(usdz=self.dir / r["usdz"], json=self.dir / r["json"], world_map=self.dir / r["world_map"])

    @cached_property
    def takes(self) -> list[Take]:
        return [Take(self.dir, t) for t in self.manifest.get("takes", [])]

    def take(self, take_id: str) -> Take:
        for t in self.takes:
            if t.id == take_id:
                return t
        raise KeyError(f"no take {take_id!r} in {self.dir}; have {[t.id for t in self.takes]}")
