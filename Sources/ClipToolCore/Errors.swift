import Foundation

/// A failure the app, the command, and the MCP server show as text. `description` is the message a person reads.
public enum ClipToolError: Error, Equatable, CustomStringConvertible {
    case notAProject(String)
    case projectExists(String)
    case clipNotFound(String)
    case mediaNotFound(String)
    case mediaOutsideProject(String)
    case unsupportedMedia(String)
    case imagesOnlyOnOverlay(String)
    case notVideoTrackClip(String)
    case notOverlayClip(String)
    case noAudio(String)
    case audioAlreadyDetached(String)
    case timeOutOfRange
    case splitNotInsideClip
    case emptyTimeline
    case exportFailed(String)
    case io(String)

    public var description: String {
        switch self {
        case .notAProject(let path):
            "No Clip Tool project at \(path). Expected project.json or timeline.json."
        case .projectExists(let path):
            "A project already exists at \(path)."
        case .clipNotFound(let id):
            "No clip with id \(id)."
        case .mediaNotFound(let path):
            "No media file at \(path)."
        case .mediaOutsideProject(let path):
            "Media path \(path) must stay inside the project."
        case .unsupportedMedia(let path):
            "Could not read video from \(path)."
        case .imagesOnlyOnOverlay(let path):
            "Overlay clips only accept images. \(path) is a video."
        case .notVideoTrackClip(let id):
            "Clip \(id) is not on the video track."
        case .notOverlayClip(let id):
            "Clip \(id) is not on the overlay track."
        case .noAudio(let id):
            "Clip \(id) has no audio to detach."
        case .audioAlreadyDetached(let id):
            "Audio is already detached from \(id)."
        case .timeOutOfRange:
            "That time is outside the clip."
        case .splitNotInsideClip:
            "The playhead is not inside a video clip."
        case .emptyTimeline:
            "The timeline is empty."
        case .exportFailed(let reason):
            "Export failed: \(reason)"
        case .io(let reason):
            reason
        }
    }
}

extension ClipToolError: LocalizedError {
    public var errorDescription: String? { description }
}
