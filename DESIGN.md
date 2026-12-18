# Design

Smol's visual world is macOS itself. The author pinned "native macOS" in the brief, so the category standard is the commitment: Smol should look like an app Apple shipped with the system, at the craft level of System Settings, Finder's Get Info window and Preview's Export sheet.

## Rules

- **Controls.** SwiftUI and AppKit system controls only: `Form` with `.formStyle(.grouped)`, menu `Picker`, `Slider`, `DisclosureGroup`, `ProgressView`, bordered and prominent buttons. No custom-drawn buttons, cards, or color fills.
- **Type.** The system font through semantic styles (`.headline`, `.body`, `.callout`, `.caption`). Use `.monospacedDigit()` wherever numbers change live: sizes, percentages, times, progress.
- **Color.** System semantic colors only (`.primary`, `.secondary`, `.tint`, `.red` for errors, `.orange` for warnings). The accent follows the user's system accent color. Light and dark mode come from the system.
- **Icons.** SF Symbols, one weight, used sparingly: a symbol marks the media kind or a status. It does not decorate labels.
- **Materials.** The standard window background. No custom blur, glass, gradients, or shadows.
- **Motion.** Only system animations: disclosure, progress, and a short cross-fade between the configure, progress, and result phases.
- **Window.** One compact, non-resizable-height window, about 480 pt wide. Return triggers Compress (`.keyboardShortcut(.defaultAction)`). Escape cancels or closes.
- **Copy.** Outcomes, not settings: "Balanced", "≈ 42 MB (−78%)", "About 1 min". Errors name the problem and what to do next. Sentence case labels, title case only for the menu item "Compress with Smol".

## Surfaces

1. **Compress window.** It has three phases. Configure shows the file summary, a Videos section and/or a Photos section, and the estimate with the Compress button. Progress shows per-file and overall bars, time remaining, and Cancel. Result shows before and after sizes and Show in Finder.
2. **Welcome window.** It opens when the app launches without files and has one screen: how to enable the Quick Action, a button that opens System Settings, and Choose Files….
3. **App icon.** A macOS-style rounded-square icon, drawn to the macOS icon grid, with one simple mark for shrinking. No text in the icon.
