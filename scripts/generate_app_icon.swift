#!/usr/bin/env swift
import Foundation

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconBundle = root.appendingPathComponent("Resources/AppIcon.icon")
let masterOutput = root.appendingPathComponent("Resources/AppIcon-Master.png")
let docsIconOutput = root.appendingPathComponent("docs/assets/icon.png")

let ictoolCandidates = [
    "/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool",
    "/Applications/Xcode.app/Contents/Developer/usr/bin/ictool"
]
guard let ictool = ictoolCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
    fputs("ERROR: Xcode ictool not found. Install Xcode to export Resources/AppIcon.icon.\n", stderr)
    exit(1)
}
guard FileManager.default.fileExists(atPath: iconBundle.appendingPathComponent("icon.json").path) else {
    fputs("ERROR: Missing authoritative Liquid Glass icon bundle at \(iconBundle.path)\n", stderr)
    exit(1)
}

func exportIcon(width: Int, scale: Int, to output: URL) throws {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: ictool)
    proc.arguments = [
        iconBundle.path,
        "--export-image",
        "--output-file", output.path,
        "--platform", "macOS",
        "--rendition", "Default",
        "--width", "\(width)",
        "--height", "\(width)",
        "--scale", "\(scale)"
    ]
    try proc.run()
    proc.waitUntilExit()
    guard proc.terminationStatus == 0 else {
        throw NSError(domain: "IconExport", code: Int(proc.terminationStatus), userInfo: [
            NSLocalizedDescriptionKey: "ictool exited with status \(proc.terminationStatus) for \(output.path)"
        ])
    }
}

try exportIcon(width: 512, scale: 2, to: masterOutput)
try exportIcon(width: 128, scale: 2, to: docsIconOutput)
print("Exported Resources/AppIcon-Master.png (1024x1024) and docs/assets/icon.png (256x256) from Resources/AppIcon.icon")
