"""Builds a synthetic session exactly as the iOS app writes one, then reads it back."""
from __future__ import annotations

import json
from pathlib import Path

import cv2
import numpy as np
import pytest
from PIL import Image

from taskcapture import Session
from taskcapture.cli import main
from taskcapture.litereality import export_take, projection_from_intrinsics
from taskcapture.session import quat_to_matrix
from taskcapture.validate import validate

W, H = 192, 144          # small stand-in for the 1920x1440 video
DW, DH = 64, 48          # stand-in for the 256x192 depth map
N = 6
K = np.array([[150.0, 0, 96.0], [0, 150.0, 72.0], [0, 0, 1]])


def rot(axis: str, deg: float) -> np.ndarray:
    a = np.radians(deg)
    c, s = np.cos(a), np.sin(a)
    return {
        "x": np.array([[1, 0, 0], [0, c, -s], [0, s, c]]),
        "y": np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]]),
        "z": np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]]),
    }[axis]


def matrix_to_quat(R: np.ndarray) -> np.ndarray:
    """(x, y, z, w), like simd_quatf(transform)."""
    w = np.sqrt(max(0.0, 1 + R[0, 0] + R[1, 1] + R[2, 2])) / 2
    x = np.copysign(np.sqrt(max(0.0, 1 + R[0, 0] - R[1, 1] - R[2, 2])) / 2, R[2, 1] - R[1, 2])
    y = np.copysign(np.sqrt(max(0.0, 1 - R[0, 0] + R[1, 1] - R[2, 2])) / 2, R[0, 2] - R[2, 0])
    z = np.copysign(np.sqrt(max(0.0, 1 - R[0, 0] - R[1, 1] + R[2, 2])) / 2, R[1, 0] - R[0, 1])
    return np.array([x, y, z, w])


def quat_mul(a: np.ndarray, b: np.ndarray) -> np.ndarray:
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return np.array([
        aw * bx + ax * bw + ay * bz - az * by,
        aw * by - ax * bz + ay * bw + az * bx,
        aw * bz + ax * by - ay * bx + az * bw,
        aw * bw - ax * bx - ay * by - az * bz,
    ])


def arkit_poses() -> list[np.ndarray]:
    poses = []
    for i in range(N):
        T = np.eye(4)
        T[:3, :3] = rot("y", 10 * i) @ rot("x", -15)
        T[:3, 3] = [0.1 * i, 1.4, 2.0 - 0.05 * i]
        poses.append(T)
    return poses


@pytest.fixture()
def session_dir(tmp_path: Path) -> Path:
    root = tmp_path / "2026-12-18_14-03-11"
    obj = root / "objects" / "red_mug"
    (obj / "images").mkdir(parents=True)
    (obj / "images" / "IMG_0001.HEIC").write_bytes(b"x")
    (obj / "model.usdz").write_bytes(b"usdz")
    room = root / "room"
    room.mkdir()
    for name in ("room.usdz", "room.json", "worldmap.arworldmap"):
        (room / name).write_bytes(b"x")

    take = root / "takes" / "take_001"
    (take / "depth").mkdir(parents=True)
    (take / "confidence").mkdir()
    video = cv2.VideoWriter(str(take / "rgb.mp4"), cv2.VideoWriter_fourcc(*"mp4v"), 30, (W, H))
    rows = ["timestamp, frame, x, y, z, qx, qy, qz, qw, fx, fy, cx, cy, distortion_center_x, distortion_center_y, tracking_state"]
    q_AC = np.array([1.0, 0.0, 0.0, 0.0])
    for i, T in enumerate(arkit_poses()):
        frame = np.full((H, W, 3), (i * 40) % 255, np.uint8)
        video.write(frame)
        depth_mm = np.full((DH, DW), 1000 + 100 * i, np.uint16)
        Image.fromarray(depth_mm).save(take / "depth" / f"{i:06d}.png")
        Image.fromarray(np.full((DH, DW), 2, np.uint8)).save(take / "confidence" / f"{i:06d}.png")
        q = quat_mul(matrix_to_quat(T[:3, :3]), q_AC)  # OdometryEncoder: simd_quatf(transform) * q_AC
        state = "normal" if i else "limited_initializing"
        rows.append(f"{100 + i / 30}, {i:06d}, {T[0,3]}, {T[1,3]}, {T[2,3]}, {q[0]}, {q[1]}, {q[2]}, {q[3]}, "
                    f"{K[0,0]}, {K[1,1]}, {K[0,2]}, {K[1,2]}, , , {state}")
    video.release()
    (take / "odometry.csv").write_text("\n".join(rows) + "\n")
    (take / "imu.csv").write_text("timestamp, a_x, a_y, a_z, alpha_x, alpha_y, alpha_z\n100.0, 0, -9.8, 0, 0, 0, 0\n")
    (take / "camera_matrix.csv").write_text("150.0, 0.0, 96.0\n0.0, 150.0, 72.0\n0.0, 0.0, 1.0")

    manifest = {
        "format": "task-capture/1",
        "id": root.name,
        "created_at": "2026-12-18T14:03:11Z",
        "device": {"model": "iPhone16,1", "system_version": "26.2", "app_version": "0.1.0"},
        "stage": "finished",
        "objects": [{"name": "red mug", "slug": "red_mug", "images_dir": "objects/red_mug/images",
                     "image_count": 1, "model": "objects/red_mug/model.usdz"}],
        "room": {"usdz": "room/room.usdz", "json": "room/room.json", "world_map": "room/worldmap.arworldmap"},
        "takes": [{"id": "take_001", "description": "put the red mug in the sink", "dir": "takes/take_001",
                   "started_at": "2026-12-18T14:10:00Z", "duration": (N - 1) / 30, "frame_count": N,
                   "dropped_frames": 0, "limited_tracking_frames": 1}],
    }
    (root / "session.json").write_text(json.dumps(manifest))
    return root


def test_reads_manifest(session_dir: Path) -> None:
    s = Session(session_dir)
    assert [o.slug for o in s.objects] == ["red_mug"]
    assert s.objects[0].model.is_file()
    assert s.room.world_map.name == "worldmap.arworldmap"
    take = s.take("take_001")
    assert len(take) == N
    assert take.description == "put the red mug in the sink"
    assert take.tracking_state[0] == "limited_initializing"


def test_pose_roundtrip_matches_arkit(session_dir: Path) -> None:
    take = Session(session_dir).takes[0]
    for i, T in enumerate(arkit_poses()):
        np.testing.assert_allclose(take.pose_arkit(i), T, atol=1e-6)
        # OpenCV camera: z forward is ARKit's -z.
        np.testing.assert_allclose(take.pose_cv(i)[:3, 2], -T[:3, 2], atol=1e-6)


def test_depth_and_intrinsics(session_dir: Path) -> None:
    take = Session(session_dir).takes[0]
    assert take.depth(3).shape == (DH, DW)
    assert take.depth(3)[0, 0] == pytest.approx(1.3)
    assert take.confidence(0).max() == 2
    np.testing.assert_allclose(take.K(0), K)
    np.testing.assert_allclose(take.K_depth(0)[0, 0], K[0, 0] * DW / W)


def test_rgb_frames_align_with_odometry(session_dir: Path) -> None:
    take = Session(session_dir).takes[0]
    assert take.video_frame_count() == N
    assert take.rgb(4).mean() == pytest.approx(160, abs=3)
    assert take.rgb(1).mean() == pytest.approx(40, abs=3)  # backwards seek


def test_validate_ok_and_catches_missing_depth(session_dir: Path) -> None:
    assert validate(Session(session_dir)).ok
    (session_dir / "takes/take_001/depth/000005.png").unlink()
    report = validate(Session(session_dir))
    assert not report.ok
    assert any("depth/ has 5 frames" in e for e in report.errors)


def test_projection_matches_intrinsics(session_dir: Path) -> None:
    """LiteReality projects with projectionMatrix @ inv(cameraPoseARFrame); it must agree with K."""
    take = Session(session_dir).takes[0]
    i = 2
    point_cam_cv = np.array([0.2, -0.1, 1.5, 1.0])
    world = take.pose_cv(i) @ point_cam_cv
    u = K[0, 0] * 0.2 / 1.5 + K[0, 2]
    v = K[1, 1] * -0.1 / 1.5 + K[1, 2]
    clip = projection_from_intrinsics(K, W, H) @ np.linalg.inv(take.pose_arkit(i)) @ world
    ndc = clip[:3] / clip[3]
    px = (0.5 + ndc[0] * 0.5) * W
    py = (1.0 - (0.5 + ndc[1] * 0.5)) * H
    assert (px, py) == pytest.approx((u, v), abs=1e-6)


def test_export_litereality(session_dir: Path, tmp_path: Path) -> None:
    out = tmp_path / "scan"
    n = export_take(Session(session_dir), "take_001", out, stride=2)
    assert n == 3
    assert (out / "roomplan" / "room.usdz").is_file()
    meta = json.loads((out / "frame_00001.json").read_text())
    assert meta["source_frame"] == 2
    np.testing.assert_allclose(np.array(meta["cameraPoseARFrame"]).reshape(4, 4), arkit_poses()[2], atol=1e-6)
    assert cv2.imread(str(out / "frame_00002.jpg")).shape == (H, W, 3)
    assert np.asarray(Image.open(out / "depth_00001.png")).dtype == np.uint16


def test_cli(session_dir: Path, capsys) -> None:
    assert main(["validate", str(session_dir)]) == 0
    assert "OK" in capsys.readouterr().out
    assert main(["info", str(session_dir)]) == 0


def test_rejects_unknown_format(session_dir: Path) -> None:
    m = json.loads((session_dir / "session.json").read_text())
    m["format"] = "stray/0"
    (session_dir / "session.json").write_text(json.dumps(m))
    with pytest.raises(ValueError):
        Session(session_dir)


def test_quat_identity() -> None:
    np.testing.assert_allclose(quat_to_matrix(0, 0, 0, 1), np.eye(3))
