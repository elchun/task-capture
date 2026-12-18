# Task Capture

An iPhone app for recording demonstrations of manipulation tasks, built for **object tracking**.
It is a heavily modified fork of [Stray Scanner](https://github.com/strayrobots/scanner) (MIT).

Each session follows one path:

1. **Scan objects** — every object the task will move is scanned with Apple's Object Capture
   (three orbits) and reconstructed on device into a metric-scale `model.usdz`. The capture images
   are kept so the model can be rebuilt at higher detail on a Mac.
2. **Scan the room** — RoomPlan produces `room.usdz` / `room.json`, and the ARKit world map is saved.
3. **Record takes** — one person films while another does the task, or the operator films with one
   hand and works with the other. Each take records HEVC RGB video, LiDAR depth and confidence,
   per-frame camera pose and intrinsics, and IMU data, plus a short task description.

The room scan and the takes run on **one ARSession**, so every camera pose is in the room scan's
coordinate frame. If the app is relaunched between takes, recording is blocked until ARKit has
relocalized against the saved world map. Offline, a model-based tracker (e.g. FoundationPose) can
use each object's `model.usdz` with the RGB-D frames and camera poses to recover object
trajectories in room coordinates.

Requires an iPhone with LiDAR (iPhone 12 Pro or later Pro model) on iOS 17 or later.

- [docs/format.md](docs/format.md) — the session folder format
- [docs/build.md](docs/build.md) — building and installing on an iPhone
- [tools/](tools/) — Python reader, validator and LiteReality exporter (`uv run taskcapture --help`)

## Layout

```
project.yml            XcodeGen spec (the .xcodeproj is generated, not committed)
TaskCapture/
  App/                 entry point, device support check
  Session/             session.json model, on-disk store, shared ARSession controller
  Objects/             Object Capture + on-device Photogrammetry
  Room/                RoomPlan scan on the shared ARSession
  Takes/               take recorder and UI
  Encoding/            rgb.mp4 / depth / confidence / odometry / IMU writers (from Stray Scanner)
  Support/             lodepng 16-bit depth PNG encoder, assets
tools/                 Python package `taskcapture`
```
