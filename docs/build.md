# Building and installing on an iPhone

Needs a Mac with Xcode 16 or later and an iPhone with LiDAR on iOS 17 or later. The simulator
cannot run ARKit, RoomPlan or Object Capture.

```bash
brew install xcodegen
git clone git@github.com:elchun/task-capture.git && cd task-capture
# Your Apple team id: Xcode > Settings > Accounts > (your Apple ID) > team, or
# developer.apple.com/account > Membership. A free Apple ID works (installs last 7 days).
DEVELOPMENT_TEAM=XXXXXXXXXX xcodegen generate
open TaskCapture.xcodeproj
```

In Xcode, select the iPhone as the run destination and press Run (⌘R). If the bundle id
`com.elchun.TaskCapture` is taken for your team, change `PRODUCT_BUNDLE_IDENTIFIER` in
`project.yml` and regenerate.

On the iPhone, once:

1. Settings → Privacy & Security → Developer Mode → on, then restart.
2. With a free Apple ID: after the first install, Settings → General → VPN & Device Management →
   trust your developer certificate.

Command-line build and install (after the device has been paired once in Xcode):

```bash
xcodebuild -project TaskCapture.xcodeproj -scheme TaskCapture \
  -destination 'generic/platform=iOS' -allowProvisioningUpdates build
xcrun devicectl list devices
xcrun devicectl device install app --device <device id> \
  ~/Library/Developer/Xcode/DerivedData/TaskCapture-*/Build/Products/Debug-iphoneos/TaskCapture.app
```

## Getting data off the phone

- Finished session → **Export session (.zip)** → AirDrop to the Mac, or
- Finder → the iPhone → Files → Task Capture → drag `sessions/<id>`.

Then:

```bash
cd tools && uv sync
uv run taskcapture validate /path/to/<session>
```

## Things to verify on a real device

These depend on Apple runtime behaviour that cannot be checked without hardware:

1. **Room → takes continuity.** After "Save room and continue", the take preview should show
   "Tracking OK" within a second or two, without relocalizing. Check that `room.usdz` and a take
   line up: `uv run taskcapture to-litereality <session> take_001 /tmp/scan` and overlay the
   room on frames in LiteReality-Agent, or project the room's floor corners with the take poses.
2. **Relocalization.** Close and reopen the app on a session in step 3: the record button must stay
   disabled until the pill says "Tracking OK".
3. **Object Capture.** Three passes, then reconstruction completes and `model.usdz` opens in
   Quick Look on the Mac.
4. **Take integrity.** `taskcapture validate` reports equal frame counts for rgb.mp4, depth,
   confidence and odometry.csv, and few dropped frames at 30 fps.
