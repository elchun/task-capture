# Session format (`task-capture/1`)

One folder per session, named by its start time, under the app's `Documents/sessions/`.

```
2026-12-18_14-03-11/
  session.json
  objects/
    red_mug/
      images/            Object Capture images (HEIC, with LiDAR depth and gravity embedded)
      model.usdz         on-device Photogrammetry model: metric scale, its own object frame
  room/
    room.usdz            RoomPlan parametric model
    room.json            RoomPlan CapturedRoom (Codable, RoomPlan's own keys)
    worldmap.arworldmap  ARKit world map saved right after the room scan
  takes/
    take_001/
      rgb.mp4            HEVC video, 1920x1440 landscape (sensor orientation), ~30 fps
      depth/000000.png   16-bit PNG, 256x192, millimetres, 0 = no measurement
      confidence/000000.png  8-bit PNG, 256x192, 0/1/2 (2 = high)
      distortion/000000.bin  lens distortion lookup table, float32 LE (when ARKit provides it)
      odometry.csv       one row per frame
      imu.csv            raw accelerometer + gyroscope
      camera_matrix.csv  3x3 intrinsics of the last frame (kept for Stray Scanner tools)
```

## Coordinate frames

- **World**: the ARKit world frame of the room scan. Gravity-aligned, Y up, metres. `room.usdz`,
  `room.json` and every take's poses are in it.
- **Camera (odometry.csv)**: camera-to-world. The quaternion follows Stray Scanner: ARKit's camera
  rotated 180° about x, i.e. an OpenCV camera (x right, y down, z forward). To get ARKit's camera
  (y up, looking down −z), right-multiply by `diag(1, −1, −1, 1)`.
- **Objects**: each `model.usdz` is in its own frame, metric scale. Its pose in the world is what
  offline tracking recovers.

## Alignment guarantees

A frame is written to rgb.mp4, depth/, confidence/ and odometry.csv together or not at all:
video frame N, `depth/N.png` and odometry row N are the same instant. Frames the encoder could
not keep up with are skipped and counted in `dropped_frames`. Video presentation times are ARKit
timestamps relative to the first frame.

Timestamps in odometry.csv and imu.csv are seconds on the same clock (device uptime).

## session.json

```json
{
  "format": "task-capture/1",
  "id": "2026-12-18_14-03-11",
  "created_at": "2026-12-18T14:03:11Z",
  "device": {"model": "iPhone16,1", "system_version": "26.2", "app_version": "0.1.0"},
  "stage": "finished",
  "objects": [{"name": "red mug", "slug": "red_mug", "images_dir": "objects/red_mug/images",
               "image_count": 112, "model": "objects/red_mug/model.usdz"}],
  "room": {"usdz": "room/room.usdz", "json": "room/room.json", "world_map": "room/worldmap.arworldmap"},
  "takes": [{"id": "take_001", "description": "put the red mug in the sink", "dir": "takes/take_001",
             "started_at": "2026-12-18T14:10:00Z", "duration": 18.4, "frame_count": 552,
             "dropped_frames": 3, "limited_tracking_frames": 0}]
}
```

`stage` is `objects`, `room`, `takes` or `finished`; a reopened session resumes at its stage.

## odometry.csv

| column | meaning |
|---|---|
| timestamp | seconds (device uptime) |
| frame | frame number, matches `depth/NNNNNN.png` |
| x, y, z | camera position in the world, metres |
| qx, qy, qz, qw | camera rotation (OpenCV camera convention, see above) |
| fx, fy, cx, cy | intrinsics for the rgb.mp4 frame, pixels |
| distortion_center_x, distortion_center_y | lens distortion centre, empty when unavailable |
| tracking_state | `normal`, `limited_initializing`, `limited_relocalizing`, `limited_excessive_motion`, `limited_insufficient_features`, `limited_other`, `not_available` |

## imu.csv

`timestamp, a_x, a_y, a_z, alpha_x, alpha_y, alpha_z`: acceleration in m/s² (device frame,
including gravity) and rotation rate in rad/s, about 200 Hz.
