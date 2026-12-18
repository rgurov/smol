# Smol

Smol — compress and convert videos and photos on macOS right from Finder's Quick Actions (right-click menu). Free, open source, offline.

<img src="Smol/Assets.xcassets/AppIcon.appiconset/icon_512x512@2x.png" alt="Smol app icon" width="128">

<!-- TODO: demo GIF: right-click → preset → progress → smaller file, for a video and a batch of photos -->

## What it does

Smol is a video compressor and image compressor for macOS. You right-click to compress a video or compress photos on your Mac, and the smaller files appear next to the originals.

- Reduces video file size on your Mac with HEVC (H.265) or H.264, using the hardware encoder.
- Compresses photos and converts them to JPEG, HEIC, or PNG. It can convert HEIC to JPG and resize images in bulk.
- Runs as a Finder Quick Action. Select files, right-click, and choose **Compress with Smol**.
- Offers five presets named by outcome: **Best quality**, **Balanced**, **Small**, **Tiny**, and **Fit under…** a size you type.
- Saves the result next to the original and never changes the original file.
- Works offline. Your files never leave your Mac.

## Install

Smol needs macOS 14 or later. The app is universal, so it runs on Apple silicon and Intel Macs.

1. Download `Smol-<version>.zip` from the [latest release](https://github.com/rgurov/smol/releases/latest).
2. Unzip it and move `Smol.app` to your **Applications** folder.
3. Open Smol once. Opening it registers the **Compress with Smol** Quick Action with Finder. If macOS blocks it, see [If macOS says Smol can't be opened](#if-macos-says-smol-cant-be-opened-gatekeeper).

### If macOS says Smol can't be opened (Gatekeeper)

Releases are notarized by Apple when the project's signing secrets are configured. Early releases may not be notarized, and Gatekeeper then blocks the first launch. The release notes say when a build is not notarized. Use one of these ways to open it:

- On macOS 14, right-click `Smol.app` in **Applications** and choose **Open**, then choose **Open** again in the dialog.
- On any version, try to open Smol once. Then go to **System Settings > Privacy & Security**, scroll to **Security**, and click **Open Anyway**. macOS 15 removed the right-click override, so on macOS 15 and later use this option or the Terminal command.
- In Terminal, remove the quarantine flag:

	```sh
	xattr -dr com.apple.quarantine /Applications/Smol.app
	```

### Turn on the Quick Action

Smol adds a Finder extension named **Compress with Smol**. If it is missing from the **Quick Actions** menu, turn it on:

- On macOS 15 and later, open **System Settings > General > Login Items & Extensions**, then open **Finder** in the extensions list.
- On macOS 14, open **System Settings > Privacy & Security > Extensions > Finder**.

Then turn on **Compress with Smol**.

## Usage

1. Select one or more videos or photos in Finder.
2. Right-click the selection and choose **Quick Actions > Compress with Smol**. The action is also in the Finder preview pane.
3. Pick a preset. The window shows the estimated size and time before you start.
4. Click **Compress**. Smol shows progress for each file and for the whole batch.
5. Find the smaller file next to the original. Click **Show in Finder** to reveal it. If the Smol window is in the background, a notification tells you when it finishes.

Smol opens one window for each selection and processes the files in one queue. Each output is named `name (smol).ext`. If that name is taken, Smol adds a number, such as `name (smol 2).ext`. If Smol can't write to the original's folder, it asks you to choose another folder.

## Presets

Each preset sets a format, a quality, and a size limit. You can change the format in the window and change quality and size under **Advanced**. **Fit under…** sets the quality itself to reach the size, so it has no quality slider.

The sizes below come from one run on a Mac with an M4 chip. The test files are synthetic: a camera-like 1080p clip with iPhone rotation, a rendered 2560×1600 60 fps screen-like clip, a 12 MP JPEG, and a PNG screenshot. Your files will give different numbers.

### Video presets

| Preset | Use it for | Settings |
|---|---|---|
| Best quality | Keeping the most detail | MP4 (HEVC), quality 0.80, original resolution |
| Balanced (default) | Most videos | MP4 (HEVC), quality 0.65, original resolution |
| Small | Sharing in a messenger or by email | MP4 (HEVC), quality 0.50, short side up to 1080 px |
| Tiny | A fixed low bitrate in the widely supported H.264 format | MP4 (H.264), 1 Mbps, short side up to 720 px |
| Fit under… | A hard size limit, such as an email attachment cap | MP4 (H.264), bitrate set from the target size, short side steps down through 1080, 720, and 540 px if needed |

Measured sizes in MB:

| Source | Original | Best quality | Balanced | Small | Tiny | Fit under… |
|---|---|---|---|---|---|---|
| Camera-like 1080p clip | 23.9 | 17.0 | 3.5 | 1.5 | 3.7 | 9.1 (target 10) |
| Screen-like 2560×1600 60 fps clip | 3.9 | 4.9 | 2.9 | 1.8 | 2.7 | 1.8 (target 2) |
| Real iPhone video | TODO: measure on real iPhone footage | | | | | |

The screen clip got bigger with **Best quality** because the source was already well compressed. **Small** beat **Tiny** on both clips, because **Tiny** uses a fixed 1 Mbps H.264 bitrate and **Small** uses HEVC at a constant quality. The hardware encoder ran at about 7 times real time for 1080p HEVC, and about 2 times real time for 4K or 2560×1600 at 60 fps.

### Photo presets

| Preset | Use it for | Settings |
|---|---|---|
| Best quality | Keeping the most detail | Same format as the original, quality 0.85, original size |
| Balanced (default) | Most photos | HEIC, quality 0.70, original size |
| Small | Sharing and web pages | JPEG, quality 0.70, long edge up to 2048 px |
| Tiny | Thumbnails and previews | JPEG, quality 0.60, long edge up to 1280 px |
| Fit under… | A hard size limit, such as an upload form | JPEG, lowers quality from 0.75 to 0.50, then shrinks the image until it fits |

Measured sizes in MB:

| Source | Original | Best quality | Balanced | Small | Tiny | Fit under… |
|---|---|---|---|---|---|---|
| 12 MP JPEG | 2.7 | 2.6 | 1.4 | 0.29 | 0.09 | 0.46 (target 0.5) |
| PNG screenshot | 0.59 | 0.59 | 0.39 | 0.50 | 0.22 | 0.18 (target 0.2) |
| Real iPhone HEIC photo | TODO: measure on real iPhone footage | | | | | |

PNG is lossless, so **Best quality** ignores the quality setting for a PNG source and the screenshot stays at 0.59 MB. When the estimate shows that photos may not get smaller, the window offers **Skip photos that don't get smaller**. With it on, Smol encodes each photo in memory first and saves nothing for a photo that doesn't come out smaller.

### Estimates

The window shows a size estimate before you compress. For video, Smol encodes short samples of the file, and the estimate was within ±30% in testing. On **Balanced** it was 7% and 8% above the real size. For photos, Smol encodes up to 10 photos in memory, so for those the estimate matches the real output. Larger batches extrapolate from a sample of 10.

## Supported formats

| | Input | Output |
|---|---|---|
| Video | Any file AVFoundation can read: MOV, MP4, M4V, and most phone and screen recordings | MP4 (H.264), MP4 (HEVC), MOV (HEVC) |
| Photo | Any file ImageIO can read: JPEG, HEIC and HEIF, PNG, TIFF, WebP, BMP, single-frame GIF, and camera RAW | JPEG, HEIC, PNG, or the original format |

Smol keeps this information:

- Video keeps audio, rotation, creation date, and location. A MOV output keeps all iPhone metadata keys.
- Photos keep EXIF data, GPS location, the color profile, and file dates.
- HDR video stays HDR when the output is HEVC. H.264 output is converted to SDR (BT.709).

### Known limits

- Smol can't write WebP or AVIF.
- Animated GIF, animated PNG, and multi-page TIFF files are rejected in this version.
- Smol reads only video that AVFoundation can decode. It does not bundle ffmpeg, so files that QuickTime Player can't open won't work.
- MP4 output keeps the date and location but drops the camera make and model. Choose MOV (HEVC) to keep them.
- With **Best quality**, a JPEG, HEIC, or PNG source keeps its format. Any other source, such as TIFF, WebP, or RAW, becomes a JPEG.
- **Tiny** encodes at a fixed 1 Mbps, so **Small** can produce a smaller file. It did on both test clips.
- A source that is already well compressed can come out bigger, as the screen clip did with **Best quality**.
- Size estimates are approximate for video and for batches of more than 10 photos.

## FAQ

### How do I compress a video on Mac without uploading it anywhere?

Install Smol, right-click the video in Finder, and choose **Quick Actions > Compress with Smol**. Smol encodes on your Mac with Apple's VideoToolbox and makes no network connections.

### How do I make a video smaller to send by email or messenger on Mac?

Choose **Small** to reduce video file size for messengers. For an email limit, choose **Fit under…** and type the limit, such as 20 MB. Smol picks the bitrate and resolution that fit that size.

### How do I convert MOV to MP4 on Mac from the right-click menu?

Right-click the MOV file, choose **Quick Actions > Compress with Smol**, and keep the format set to MP4 (HEVC) or MP4 (H.264). QuickTime Player's **Export As** writes only MOV files, so it can't do this conversion.

### How do I convert HEIC to JPG on Mac in bulk?

Select all the HEIC photos in Finder and open **Compress with Smol**. Choose a preset and set the format to JPEG. Smol converts the whole selection in one queue and keeps the EXIF data and GPS location.

### How do I reduce photo file size or resize many images on Mac?

Select the images and choose **Small** to resize them to 2048 px on the long edge, or **Tiny** for 1280 px. Under **Advanced** you can set the long edge to 4096, 2048, or 1280 px and change the quality.

### How do I shrink a screen recording on Mac?

Right-click the recording and compress it with **Balanced** or **Small**. In the test above, a 3.9 MB screen-like clip went to 2.9 MB with **Balanced** and to 1.8 MB with **Small**.

### Is there a free HandBrake alternative for Mac that is simpler?

Smol is a free, open source alternative to HandBrake for everyday compression. It has five presets and one window, and it starts from the Finder right-click menu. HandBrake has far more options, such as filters, subtitles, and many more formats.

### Does it reduce quality?

Yes. Smol uses lossy compression, so the output has less detail than the original, and **Small** and **Tiny** lose more than **Best quality**. The original stays untouched, so you can compare the two files.

### Which preset should I use?

Start with **Balanced**, which is the default. Use **Small** to send a file, **Fit under…** when a service has a size limit, and **Best quality** to save space while you keep the detail.

### Does it work on Apple silicon?

Yes. Smol is a universal app for Apple silicon and Intel Macs with macOS 14 or later.

### Does it use hardware encoding?

Yes. Video encodes through Apple's VideoToolbox, which uses the Mac's hardware HEVC and H.264 encoders.

## Comparison

| App | Free | Open source | Finder integration | Offline | Presets |
|---|---|---|---|---|---|
| Smol | Yes | Yes, MIT | Quick Action in the right-click menu | Yes | 5 for video, 5 for photos |
| HandBrake | Yes | Yes, GPLv2 | — | Yes | Yes |
| Permute | No, paid app | No | — | Yes | Yes |
| Clop | Free tier, paid Pro | Yes, GPLv3 | Keyboard shortcut and preview pane button | Yes | — |
| QuickTime Player **Export As** | Yes, built in | No | No | Yes | 4K, 1080p, 720p, 480p, MOV output only |
| Preview **Export** | Yes, built in | No | No | Yes | No, manual format and quality |
| Finder **Convert Image** Quick Action | Yes, built in | No | Quick Action, images only | Yes | Image size only |
| Online compressors | Varies | Varies | No | No, files are uploaded | Varies |

A "—" means the fact was not confirmed.

## Privacy

Smol makes no network connections. It has no telemetry, no accounts, and no auto-updater. Files are read and written only on your Mac.

## Build from source

You need Xcode 26 or later.

```sh
git clone https://github.com/rgurov/smol.git
cd smol
open Smol.xcodeproj
```

Pick the `Smol` scheme and click **Run**. To sign with your own team or build ad hoc, follow [CONTRIBUTING.md](CONTRIBUTING.md).

Run the tests:

```sh
cd Packages/SmolCore && swift test
```

## License

MIT. See [LICENSE](LICENSE).

## Contributing

Open an issue or a pull request on GitHub. [CONTRIBUTING.md](CONTRIBUTING.md) explains how to build, test, and try the Quick Action.
