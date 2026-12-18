# Contributing

## Build from source

You need Xcode 26 or later. Open `Smol.xcodeproj`, pick the `Smol` scheme and press Run.

The project signs with the author's team (`7466LTZAX8`). To build on your own Mac, set your team under Signing & Capabilities for both targets, or build ad-hoc from the command line:

```sh
xcodebuild build -project Smol.xcodeproj -scheme Smol -destination 'generic/platform=macOS' \
  CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=
```

Files you add under `Smol/` or `QuickAction/` join their target automatically.

## Run tests

```sh
cd Packages/SmolCore && swift test
swift scripts/check-activation-rule.swift <path to Smol.app>/Contents/PlugIns/QuickAction.appex/Contents/Info.plist
```

The second command checks which Finder selections show the Quick Action.

## Try the Quick Action

Run the app once, then right-click a video or photo in Finder and choose Quick Actions > Compress with Smol. If it is missing, search System Settings for "Extensions" and enable it under Finder.

Xcode registers the extension from its build folder, so a development build stays in Finder's menu. To remove it:

```sh
pluginkit -m -v -i io.github.rgurov.smol.QuickAction   # list registered copies
pluginkit -r <path printed above>
```

## App icon

The icon sources live in `design/icon/`. `design/icon/tools/build.sh design/icon` renders them (it needs ImageMagick) into `design/icon/AppIcon.appiconset`. Copy that folder to `Smol/Assets.xcassets/` and `glyph.svg` to `QuickAction/Assets.xcassets/QuickActionIcon.imageset/`.
