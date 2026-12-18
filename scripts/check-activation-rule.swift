// Evaluates the Quick Action's NSExtensionActivationRule against fake Finder selections.
// Usage: swift scripts/check-activation-rule.swift <built QuickAction.appex>/Contents/Info.plist
import Foundation

guard CommandLine.arguments.count == 2,
      let plist = NSDictionary(contentsOfFile: CommandLine.arguments[1]),
      let rule = plist.value(forKeyPath: "NSExtension.NSExtensionAttributes.NSExtensionActivationRule") as? String
else {
    print("usage: swift check-activation-rule.swift <QuickAction.appex/Contents/Info.plist>")
    exit(2)
}

// Each attachment carries its content type plus the file URL types, as the prototype observed.
func file(_ type: String) -> [String: Any] { ["registeredTypeIdentifiers": [type, "public.file-url", "public.url"]] }
func item(_ types: String...) -> [String: Any] { ["attachments": types.map(file)] }

let cases: [(String, [[String: Any]], Bool)] = [
    ("1 video", [item("public.mpeg-4")], true),
    ("3 photos in one item", [item("public.jpeg", "public.heic", "public.png")], true),
    ("3 items of one file each", [item("public.jpeg"), item("com.apple.quicktime-movie"), item("public.heic")], true),
    ("mixed video and photo", [item("public.mpeg-4", "public.jpeg")], true),
    ("video and PDF", [item("public.mpeg-4", "com.adobe.pdf")], false),
    ("zero items", [], false),
]

let predicate = NSPredicate(format: rule)
var failed = false
for (name, items, expected) in cases {
    let got = predicate.evaluate(with: ["extensionItems": items])
    print("\(got == expected ? "ok  " : "FAIL") \(name): \(got) (expected \(expected))")
    failed = failed || got != expected
}
exit(failed ? 1 : 0)
