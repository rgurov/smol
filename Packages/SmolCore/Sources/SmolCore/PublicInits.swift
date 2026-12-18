import Foundation

// Public initializers, so the app can build sources by hand for snapshots. The unlabeled URL keeps
// them apart from the synthesized internal memberwise ones, which an extension cannot redeclare.

extension VideoSource {
    public init(_ url: URL, fileSize: Int64, pixelSize: PixelSize, duration: Double, frameRate: Double, videoBitrate: Int, audioBitrate: Int, isTenBit: Bool) {
        self.url = url
        self.fileSize = fileSize
        self.pixelSize = pixelSize
        self.duration = duration
        self.frameRate = frameRate
        self.videoBitrate = videoBitrate
        self.audioBitrate = audioBitrate
        self.isTenBit = isTenBit
    }
}

extension PhotoSource {
    public init(_ url: URL, fileSize: Int64, pixelSize: PixelSize, typeIdentifier: String) {
        self.url = url
        self.fileSize = fileSize
        self.pixelSize = pixelSize
        self.typeIdentifier = typeIdentifier
    }
}
