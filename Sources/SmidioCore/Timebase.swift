import Foundation

/// Frame grid for the project preset. JSON stores seconds; edits snap to frames.
public enum Timebase {
    /// Nearest frame index for a time in seconds.
    public static func frames(_ seconds: Double, fps: Int) -> Int {
        guard seconds.isFinite, fps > 0 else { return 0 }
        return Int((seconds * Double(fps)).rounded())
    }

    /// Seconds for a frame index, rounded to microseconds.
    public static func seconds(_ frames: Int, fps: Int) -> Double {
        guard fps > 0 else { return 0 }
        let exact = Double(frames) / Double(fps)
        return (exact * 1_000_000).rounded() / 1_000_000
    }

    /// Round to the nearest frame and return that frame as seconds.
    public static func snap(_ seconds: Double, fps: Int) -> Double {
        self.seconds(frames(seconds, fps: fps), fps: fps)
    }
}
