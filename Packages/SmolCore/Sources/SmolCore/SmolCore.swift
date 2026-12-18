import Foundation

/// Media kinds Smol accepts from Finder.
public enum MediaKind: Sendable {
    case video, photo
}

/// Outcome-named presets shared by videos and photos. `fitUnder` carries its own limit, so a limit
/// cannot exist without the preset that uses it.
public enum Preset: Hashable, Sendable {
    case bestQuality, balanced, small, tiny
    case fitUnder(bytes: Int64)
}

public enum VideoFormat: String, CaseIterable, Hashable, Sendable {
    case mp4H264, mp4HEVC, movHEVC
}

public enum PhotoFormat: String, CaseIterable, Hashable, Sendable {
    case jpeg, heic, png, original
}

/// Video size limit, applied to the short side of the displayed (rotated) frame. Never upscales.
public enum VideoResolution: Int, CaseIterable, Hashable, Sendable {
    case original = 0, p1080 = 1080, p720 = 720, p480 = 480
}

/// Photo size limit, applied to the long edge of the displayed (rotated) image. Never upscales.
public enum PhotoLongEdge: Int, CaseIterable, Hashable, Sendable {
    case original = 0, px4096 = 4096, px2048 = 2048, px1280 = 1280
}

/// What the user picked for the videos in one window. `nil` advanced values mean "the preset's own".
public struct VideoOptions: Hashable, Sendable {
    public var preset: Preset
    public var format: VideoFormat
    public var quality: Double?
    public var resolution: VideoResolution?

    public init(preset: Preset = .balanced, format: VideoFormat = .mp4HEVC, quality: Double? = nil, resolution: VideoResolution? = nil) {
        self.preset = preset
        self.format = format
        self.quality = quality
        self.resolution = resolution
    }
}

/// What the user picked for the photos in one window. `nil` advanced values mean "the preset's own".
public struct PhotoOptions: Hashable, Sendable {
    public var preset: Preset
    public var format: PhotoFormat
    public var quality: Double?
    public var longEdge: PhotoLongEdge?

    public init(preset: Preset = .balanced, format: PhotoFormat = .heic, quality: Double? = nil, longEdge: PhotoLongEdge? = nil) {
        self.preset = preset
        self.format = format
        self.quality = quality
        self.longEdge = longEdge
    }
}

public struct PixelSize: Hashable, Sendable {
    public var width: Int
    public var height: Int
    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// A probed, readable video. Sizes are as displayed, after rotation.
public struct VideoSource: Hashable, Sendable {
    public var url: URL
    public var fileSize: Int64
    public var pixelSize: PixelSize
    public var duration: Double
    public var frameRate: Double
    public var videoBitrate: Int
    public var audioBitrate: Int
    public var isTenBit: Bool
}

/// A probed, readable single-frame image. Sizes are as displayed, after EXIF orientation.
public struct PhotoSource: Hashable, Sendable {
    public var url: URL
    public var fileSize: Int64
    public var pixelSize: PixelSize
    public var typeIdentifier: String
}

public enum MediaSource: Hashable, Sendable {
    case video(VideoSource)
    case photo(PhotoSource)
}

/// Errors a user can read. `message` is the text the window shows.
public enum SmolError: Error, Hashable, Sendable {
    case unsupportedFormat(fileName: String)
    case unreadable(fileName: String)
    case animatedImage(fileName: String)
    case multiPageImage(fileName: String)
    case destinationNotWritable(folder: String)
    case encodingFailed(fileName: String, reason: String)

    public var message: String {
        switch self {
        case .unsupportedFormat(let name):
            "“\(name)” isn't a format Smol can read. Smol reads videos that QuickTime can play and images that Preview can open."
        case .unreadable(let name):
            "Smol couldn't read “\(name)”. The file may be damaged, still downloading, or not readable by your account."
        case .animatedImage(let name):
            "“\(name)” is animated. Smol compresses still images only."
        case .multiPageImage(let name):
            "“\(name)” has several pages. Smol compresses single-page images only."
        case .destinationNotWritable(let folder):
            "Smol can't save files in “\(folder)”. Check that the folder exists and that you can write to it."
        case .encodingFailed(let name, let reason):
            "Smol couldn't compress “\(name)”. \(reason)"
        }
    }
}

public enum VideoCodec: Hashable, Sendable { case h264, hevc }
public enum VideoContainer: Hashable, Sendable { case mp4, mov }

public enum VideoRate: Hashable, Sendable {
    /// VideoToolbox constant quality, 0...1.
    case quality(Double)
    /// Average bits per second, for Tiny and Fit under.
    case bitrate(Int)
}

/// Everything the video encoder needs, derived from a source and the user's options by a pure function.
public struct VideoPlan: Hashable, Sendable {
    public var codec: VideoCodec
    public var container: VideoContainer
    public var outputSize: PixelSize
    public var rate: VideoRate
    public var fileExtension: String
    /// Set for the Fit under preset: the encoder re-encodes once at a lower bitrate if the file lands over it.
    public var fitUnderBytes: Int64?
}

/// Everything the photo encoder needs, derived from a source and the user's options by a pure function.
public struct PhotoPlan: Hashable, Sendable {
    public var typeIdentifier: String
    /// Lossy quality 0...1, ignored for PNG.
    public var quality: Double
    /// `nil` keeps the original size.
    public var maxLongEdge: Int?
    /// Set for the Fit under preset: the encoder searches quality, then size, to land under it.
    public var fitUnderBytes: Int64?
    public var fileExtension: String
}

public struct Estimate: Hashable, Sendable {
    public var bytes: Int64
    public var seconds: Double
}
