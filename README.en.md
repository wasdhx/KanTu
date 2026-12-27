<p align="center">
  <a href="./README.md">简体中文</a> &nbsp; | &nbsp; <strong>English</strong>
</p>

<img src="Assets/AppIcon.png" alt="KanTu app icon" width="96" align="right">

# KanTu

**看图** · macOS · Swift + AppKit · [MIT license](LICENSE) · By zmo

Open one photo and browse the entire folder with your trackpad or arrow keys. KanTu preloads nearby images so you can quickly browse RAW files, mark favorites and compare shots side by side. It also displays HDR photos, plays animated GIFs and recognizes text on your Mac.

**[Download KanTu 1.8.0](https://github.com/wasdhx/KanTu/releases/download/v1.8.0/KanTu-1.8.0-macOS-arm64.zip)** · Apple silicon · macOS 11 or later · 1.11 MB · Choose English or 简体中文 on first launch

[Installation](#installation) · [Language](#choose-a-language) · [Shortcuts](#keyboard-shortcuts) · [RAW and HDR](#full-resolution-raw-and-hdr) · [Build from source](#build-from-source) · [Feedback](mailto:cnczmo@gmail.com)

![Wheat Field with Cypresses in KanTu, with the selected image centered in the thumbnail strip and marked as a favorite](Docs/Screenshots/en/browse.webp)

Press **←** or **→** to browse. The current photo stays centered in the thumbnail strip. Press **Space twice** to add it to Favorites or **T** to hide the strip.

| Press ⌘0 to inspect the brushwork in *Irises* at 100% | Press I to see file and camera details for *The Flowering Orchard* |
| :---: | :---: |
| [![A detail from Irises at actual size](Docs/Screenshots/en/actual-size.webp)](Docs/Screenshots/en/actual-size.webp) | [![Photo Info showing file size, dimensions and camera details](Docs/Screenshots/en/photo-info.webp)](Docs/Screenshots/en/photo-info.webp) |

The screenshots feature Vincent van Gogh’s paintings from [The Metropolitan Museum of Art](https://www.metmuseum.org/hubs/open-access). [See the artwork credits](#artwork-and-credits).

## Get started

### Installation

Download the ZIP file from the [1.8.0 release page](https://github.com/wasdhx/KanTu/releases/tag/v1.8.0). Unzip it and drag **看图.app** (KanTu) to your Applications folder. The same app includes both languages. It is signed locally and has not been notarized by Apple. macOS may block it on first launch.

### Choose a language

Click **English** or **简体中文** the first time you open KanTu 1.8.0. If you opened an image from Finder, it appears as soon as you choose. Close the window without choosing and KanTu will ask again next time.

<img src="Docs/Screenshots/language.webp" alt="KanTu offers Simplified Chinese and English on first launch" width="432">

To switch later, click the gear in the upper-right corner or press `⌘,` and select **Language**. In Chinese, look for **界面语言**. The change applies immediately to all viewer windows. Your favorites, current zoom, edits and browsing history stay in place. Some controls in system file dialogs follow the macOS language.

[Settings in English](Docs/Screenshots/en/settings.webp) · [Settings in Simplified Chinese](Docs/Screenshots/settings.webp)

## Browse and compare photos

Drag an image or folder into the window. Click a thumbnail or scroll over the strip to pick a photo. Open a second window with **⌘N** or duplicate the current one with **⇧⌘N** to compare photos side by side.

- **Match Window to Photo** adjusts the window to the proportions of each new image. Turn it off to keep the same window size when paging.
- **Open at Actual Size** starts each image at 100%. Choose **Blur Background** to fill the gaps around a smaller photo, or **Zoom to Fill** to enlarge it proportionally. Press **⌘0** for exact 100% zoom.
- Pinch to zoom around the pointer. When zoomed in, pan with two fingers or drag the image. With the whole photo in view, swipe left for the next image and right for the previous one. You can reverse vertical panning and horizontal swiping independently in Settings.
- KanTu remembers your place in each folder and in Favorites. Launch the app directly to restore the previous session. Opening a specific image from Finder takes priority.
- Favorites and browsing history are stored locally by file path. Renaming a file or disconnecting a drive can make a favorite temporarily unavailable.

### View photos without controls

The toolbars hide when you use the arrow keys or leave the pointer still for three seconds. Move the pointer or press **Esc** to bring them back. Hide the thumbnails with **T** to keep the entire window clear as you browse.

Press **Space** to hide all controls temporarily, even when you move the pointer. Press **Space** again, click the photo or press **Esc** to leave immersive mode.

### Full resolution, RAW and HDR

KanTu starts with a preview that matches the window size. When you zoom in, crop, recognize text or export a copy, it loads the original pixels as needed. Supported formats include JPEG, PNG, TIFF, HEIC, HEIF, AVIF, WebP, JPEG XL, JPEG 2000 and BMP, depending on your version of macOS.

For supported RAW files such as ARW and CR3, KanTu looks for an embedded camera preview. When you pause on a photo for about a quarter of a second, KanTu starts developing the RAW file in the background. The colors may shift slightly as the developed image replaces the preview. Press **⌘0** to request the original immediately.

<details>
<summary>How preloading works and how we tested RAW browsing</summary>

KanTu prioritizes nearby images in the direction you’re browsing. With thumbnails visible, it prepares the photos in the strip plus two on either side. With the strip hidden, it prepares three in each direction. All windows share the preview cache. Each window keeps its own zoom, rotation and crop.

In a local test on December 22, 2026, an M4 Mac mini with 16 GB of memory paged through copies of four 24-megapixel ARW and CR3 files with thumbnails visible. The test advanced 16 times and went back 8 times, allowing 80 ms per step. Version 1.7.3 had a preview ready within that interval on all 24 steps, compared with 1 of 24 in version 1.7.2. The system file cache was warm. Reading directly from a memory card may take longer.

</details>

On macOS 14 or later, open **Photo Info** to select **High HDR**, **Medium HDR** or **SDR**. HDR brightness depends on the image and display. The panel shows the original file size and dimensions, plus any available camera, lens, exposure and capture information. Hover over the file size for the exact byte count.

### Crop, rotate and save a copy

Press **C** to crop. Drag a corner to resize the selection or drag inside it to move it. Choose Free, Original, 1:1, 4:3 or 16:9. Press **Return** to apply or **Esc** to cancel.

<img src="Docs/Screenshots/en/crop.webp" alt="A 16:9 crop of Olive Trees with a rule-of-thirds grid" width="714">

Edits stay in the current window while you browse. Save a PNG copy with **⇧⌘S** before closing the window to keep the result. The original file stays untouched. PNG export captures the current frame and may omit metadata or HDR gain maps.

### Text recognition and GIFs

Press **L** to recognize text across the entire edited image. Select text in the results panel and press **⌘C**, or choose **Copy All**. On supported Macs with macOS 13 or later, you can also select text directly in the image. Press **Esc** or **L** to return to browsing.

Animated GIFs play automatically. Press **P** to pause, resume or replay. Playback pauses while you crop, recognize text or minimize the window.

## Keyboard shortcuts

| Keys | Action |
| --- | --- |
| ⌘O / ⇧⌘O | Open an image / folder |
| ⌘N / ⇧⌘N | New window / duplicate window |
| ⌘W | Close the current window |
| ← / → | Previous / next image at any zoom |
| ⌘0 / ⌘9 | Actual size / zoom to fit |
| T or ⌘T | Toggle thumbnails |
| Space | Enter or leave immersive mode |
| Space twice | Add the image to Favorites |
| ⌘D / ⇧⌘D | Toggle favorite / open Favorites |
| I | Show or hide Photo Info |
| C | Start cropping |
| R / ⇧R | Rotate left / right |
| ⌘Z | Revert to the original |
| ⇧⌘S | Save a PNG copy |
| L or ⌘L | Show or hide text recognition |
| P | Pause, resume or replay a GIF |
| `⌘,` | Open Settings and change language |

## Build from source

Use a Mac with the Swift compiler, the macOS 26 SDK or later and `make`. Run these commands in the project folder.

```sh
make build
open ".build/看图.app"
```

The build targets the current Mac’s architecture and macOS 11 or later. Some features depend on the hardware and macOS version. For example, KanTu uses Liquid Glass on macOS 26 or later.

Run `make test` to exercise the native windows with temporary preferences and test files. To include camera RAW files with embedded previews, run `KANTU_RAW_FIXTURES=/path/to/raw make test` with at least two supported images in the folder.

## Artwork and credits

The screenshots show public-domain paintings by Vincent van Gogh from The Metropolitan Museum of Art’s [Open Access collection](https://www.metmuseum.org/hubs/open-access). The paintings are used for demonstration and are separate from the app.

- [Wheat Field with Cypresses](https://www.metmuseum.org/art/collection/search/436535) · browsing, favorites and settings
- [Irises](https://www.metmuseum.org/art/collection/search/436528) · actual size
- [The Flowering Orchard](https://www.metmuseum.org/art/collection/search/436527) · photo information. The capture date belongs to the digital photograph.
- [Olive Trees](https://www.metmuseum.org/art/collection/search/437998) · crop preview
- [Cypresses](https://www.metmuseum.org/art/collection/search/437980), [Self-Portrait with a Straw Hat](https://www.metmuseum.org/art/collection/search/436532) and [Roses](https://www.metmuseum.org/art/collection/search/436534) · other images in the folder

Copyright © 2026 zmo. KanTu is distributed under the [MIT license](LICENSE). Portions are adapted from [SimpView](https://github.com/jdpurcell/SimpView/tree/v2026-12-06.848bd89/SimpView) by J.D. Purcell. The app includes the [original license and attribution](Sources/Vendor/SimpView/LICENSE.txt).

## Feedback

For help or feedback, email [cnczmo@gmail.com](mailto:cnczmo@gmail.com).

[Back to top](#kantu) · [简体中文](./README.md)
