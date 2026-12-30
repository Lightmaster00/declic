# Changelog

## 1.5.0

- **Declic is now called Phos.** Same app: your settings and permissions are kept, and so are your
  history and projects. Links now start with `phos://`; `declic://` still works.
  The file in *Applications* renames itself at the first launch.

## 1.4.0

- Editor: **resize any annotation** with its handles (ends of an arrow, corners of a shape, size of a
  text or a number), **correct a text** with a double click, duplicate with ⌘D, move with the arrow keys.
- New tools: **pen** (D) and **spotlight** (S), which dims everything around an area. Rectangles and
  ellipses can be filled: a filled rectangle hides for good what is under it.
- Closing the editor or quitting with annotations that were neither saved nor copied now asks first.
- The editor remembers the last color and line width. Selecting an annotation shows its own.
- New: **links** such as `declic://capture-area?then=copy` start a capture from Raycast, Shortcuts or a
  script (Settings › Shortcuts › Copy a Link).
- New: **annotate the clipboard image** (menu), and *Open With › Declic* on an image in the Finder.
- New: sort saved captures into one folder per month (Settings › General).

## 1.3.0

- Safer updates: a download that failed, or an older signed version, is never installed; the temporary files are always removed.
- New: **hide personal data** in one click (eye button of the editor). E-mail addresses, phone
  numbers, IBANs and card numbers read in the capture are pixelated, on your Mac. One undo puts
  them back.
- New: **pin to the screen** (button of the thumbnail). The capture stays above every window,
  where it was taken: drag it, resize it, change its opacity or copy it from its menu, close it
  with a double click or Escape.

## 1.2.0

- New: **All-in-One** (⌥⇧A). One selection, then every capture from the same bar: image, text,
  window, full screen, scrolling, video or GIF. Self-timer, exact size in pixels, locked aspect
  ratio, ⌘C to copy and ⌘S to save straight away.
- New: **Capture Text** (⌥⇧T). The text in the selected area is recognized on your Mac and copied.
- New: **sound and camera** in recordings. Microphone, system sound, and a round camera bubble you
  can move, in three sizes (options button of the recording bar).
- New: **Studio mode**. The cursor is recorded apart, then the video opens in the Studio editor:
  trim, cuts, speed, automatic zooms on clicks, smoothed and enlarged cursor with click ripples,
  backgrounds, padding, rounded corners, shadow, aspect ratios, and export as MP4 or GIF up to 4K60.
- New: **automatic captions** in Studio, transcribed on your Mac. Edit them, burn them into the
  video, or export them as an `.srt` file.
- New: **Beautify** in the editor. Background, padding, rounded corners, shadow and aspect ratio
  around any screenshot, shown live.
- The size shown while adjusting an area is now in pixels, like the one shown while drawing it.

## 1.1.1

- Menu bar icon redrawn to match the other Lightmaster apps (Relief, Overdrive): same stroke weight and size, same spacing in the menu bar.

## 1.1.0

- New: **Capture Previous Area** (⌥⇧P, also in the menu) captures the last selected area
  again, without selecting it. If there is none yet, it starts a normal area capture.
- Installer window: the arrow is now exactly aligned with the icons.

## 1.0.2

- Much lower memory use with many Quick Access thumbnails, and no pause right after a capture.
- Pressing a capture shortcut again cancels the current selection, so a capture can't get stuck.
- History files can only be read and deleted inside the history folder.
- The scrolling capture log no longer stores screenshots in release builds.
- Cleaner installer window, with a centred arrow.

## 1.0.1

- Cleaner installer: the Declic icon, large, on the left and the Applications folder on the right.

## 1.0.0

First public release of Declic, a free and open-source screenshot app for macOS 14+.

- Area, window and full-screen capture, with a magnifier and a window picker.
- Scrolling capture that follows the pane under the pointer, scrolling down or up.
- Video (MP4) and GIF recording of an area, the screen or an app.
- Quick Access thumbnails with copy, save, keep and drag and drop.
- Annotation editor with zoom.
- Capture history.
- Automatic updates from GitHub releases.
- Interface in English, French, Spanish, German and Japanese.
