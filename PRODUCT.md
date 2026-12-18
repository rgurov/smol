# Product

<!-- impeccable:product-schema 1 -->

## Platform

macos

Native macOS app. This value is outside the template's `web | ios | android | adaptive` set on purpose: Smol follows the macOS Human Interface Guidelines, not iOS or web conventions.

## Stack

Swift and SwiftUI, AVFoundation and VideoToolbox for video, ImageIO for photos. macOS 14 or later, Apple silicon and Intel. No third-party dependencies.

## Users

People on a Mac who need a smaller video or photo right now: to email it, send it in a messenger, upload it, or save disk space. They already have the files selected in Finder and do not want to open a separate app, drag files around, or learn codec settings. The first user is the author, who uses it daily.

## Product Purpose

Smol compresses and converts videos and photos from Finder's Quick Actions menu. Select files, right-click, choose Quick Actions > Compress with Smol, pick a preset, and get smaller files next to the originals. The originals are never modified.

Success means it works reliably every day for the author, and that someone searching GitHub or asking an AI assistant for this kind of tool finds the repo and understands it in 10 seconds.

## Positioning

Free, open source (MIT), offline, and launched from the Finder right-click menu. HandBrake is powerful but heavy. Paid apps need a purchase or subscription. Online compressors upload your files. Smol does one job in one small window.

## Operating Context

- Entry point: Finder > right-click > Quick Actions > Compress with Smol, also in the Finder preview pane and Touch Bar.
- One window per invocation, with presets, a format picker, an Advanced disclosure collapsed by default, live size and time estimates, and one Compress button.
- Progress per file and overall, Cancel, then a result with Show in Finder. A system notification fires when the window is in the background.
- Opened without files (for example from Launchpad), it shows one screen explaining how to enable and use the Quick Action, plus a Choose files button.

## Capabilities and Constraints

- Video: Best quality, Balanced (default), Small, Tiny, and Fit under a size in MB. Outputs MP4 (H.264), MP4 (HEVC), MOV (HEVC). Inputs are whatever AVFoundation reads. No ffmpeg.
- Photo: Best quality, Balanced (default), Small, Tiny, and Fit under a size. Outputs JPEG, HEIC, PNG, or the original format. Inputs are whatever ImageIO reads. Animated images and multi-page TIFF are rejected in v1.
- Keeps audio, orientation, EXIF, color profile, and dates where the APIs allow.
- Output goes next to the original as `name (smol).ext`, with collisions numbered.
- No network, no analytics, no accounts, no auto-updater, no settings screens.
- Non-goals: trimming, cropping, filters, editing, metadata editing, GIF export, audio extraction, cloud upload, a menu bar app.

## Brand Commitments

- Name: Smol.
- Everything is in English: UI, code, comments, docs, commit messages.
- Presets are named by outcome, never by codec jargon.

## Evidence on Hand

No real before/after numbers, screenshots, or demo GIF exist yet. README numbers for phone video and iPhone photos stay marked TODO until the author supplies sample files. Do not invent them.

## Product Principles

1. Simplicity is the feature. When unsure, leave it out.
2. Never touch the original file.
3. Speak in outcomes ("Small", "≈ 42 MB") rather than settings.
4. Feel like part of macOS: native controls, native behavior.
5. Fail with a readable message, never a crash.
