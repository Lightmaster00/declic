# How Declic is built

Declic is one Swift package (`Package.swift`): an executable target in `Sources/Declic`
and its tests in `Tests/DeclicTests`. `build.sh` turns the executable into a signed
`Declic.app` with `Resources/Info.plist`.

## Source files

| File | Lines | Role |
|------|------:|------|
| `AllInOne.swift` | 421 | All-in-One bar: one selection, then image, text, window, full screen, scrolling, video or GIF. |
| `App.swift` | 16 | Entry point. |
| `AppDelegate.swift` | 282 | Menu bar item, shortcuts and the entry points of every capture. |
| `Backdrop.swift` | 295 | Beautify: background, padding, corners, shadow, aspect ratio. |
| `Brand.swift` | 46 | Colours and the app icon drawn in code. |
| `Capturer.swift` | 442 | Screenshots through ScreenCaptureKit. |
| `Editor.swift` | 868 | Annotation editor window. |
| `EditorModel.swift` | 690 | Annotations (arrows, shapes, text, highlighter, pixelate, steps, crop) and undo. |
| `History.swift` | 418 | Capture history. |
| `HotKeys.swift` | 67 | Global shortcuts through the Carbon hot-key API (needs no Accessibility permission). |
| `Links.swift` | 56 | `declic://` links, to start a capture from another app. |
| `Localization+Editor.swift` | 34 | Strings of the editor and of the links. |
| `Localization+AllInOne.swift` | 61 | Strings of the All-in-One bar. |
| `Localization+More.swift` | 193 | More interface strings. |
| `Localization+Studio.swift` | 71 | Strings of Studio mode. |
| `Localization.swift` | 135 | Interface strings in English, French, Spanish, German and Japanese, picked from the system language. |
| `MissionControl.swift` | 87 | Window list for the gallery. |
| `Overlay.swift` | 859 | Area selection overlay (drag, window pick, square, exact size). |
| `Prefs.swift` | 283 | Settings. |
| `Preview.swift` | 241 | Preview of a capture. |
| `QuickAccess.swift` | 549 | Quick Access thumbnails (copy, save, keep, drag and drop). |
| `Recording.swift` | 935 | Screen recording (area, full screen, app) to MP4 or GIF, with cursor, clicks, sound and camera. |
| `RecordingMedia.swift` | 299 | Microphone, system sound and camera bubble. |
| `ScrollCapture.swift` | 1187 | Scrolling capture: finds the scrolling area, auto-scrolls, stitches the frames. |
| `SelectionGeometry.swift` | 82 | Geometry of a selection (aspect ratio, exact size). |
| `Settings.swift` | 433 | Settings window. |
| `Shortcuts.swift` | 251 | Shortcut recorder and the list of actions that can get a shortcut. |
| `UIComponents.swift` | 337 | Shared controls. |
| `Updater.swift` | 325 | In-app updates: reads the latest GitHub release, downloads the `.zip`, checks that the new app satisfies the running app's code-signing requirement, then swaps it in and relaunches. |
| `Util.swift` | 320 | Helpers. |
| `WindowGallery.swift` | 455 | Window capture: windows spread out, one click captures. |
| `Studio/Captions.swift` | 154 | On-device captions (burned in or `.srt`). |
| `Studio/StudioEditor.swift` | 836 | Studio editor window. |
| `Studio/StudioModel.swift` | 377 | Studio project: trims, cuts, speed, zooms, background. |
| `Studio/StudioRecorder.swift` | 173 | Studio mode recording, with the cursor recorded apart. |
| `Studio/StudioRenderer.swift` | 392 | Renders a Studio project to MP4 or GIF. |

## Tests

`swift test` runs `AllInOneTests.swift`, `EditorTests.swift`, `StitcherTests.swift`, `StudioTests.swift`, `Synthetic.swift`, `UpdaterTests.swift`. They cover the logic that runs without the
interface; screens are checked by hand.

## Continuous integration

- `.github/workflows/ci.yml`: on every push and pull request, builds the app and runs the tests on a Mac.
- `.github/workflows/release.yml`: on a push to `main` whose `CFBundleShortVersionString` has no
  release yet, tests, builds, signs and publishes `Declic.dmg` (downloads) and `Declic.zip`
  (in-app updates). Without the signing secrets it stops with a notice.

## Updates

`Updater.swift` reads the latest release of this repository, downloads the `.zip`, checks with
`codesign` that the new app satisfies the running app's designated requirement (same certificate),
then replaces the app and relaunches it.
