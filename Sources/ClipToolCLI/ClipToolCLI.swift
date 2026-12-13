import ArgumentParser
import Foundation
import ClipToolCore
import ClipToolSpeech

extension Preset: ExpressibleByArgument {}
extension Track: ExpressibleByArgument {}
extension FrameLayout: ExpressibleByArgument {}
extension CutScope: ExpressibleByArgument {}

@main
struct ClipToolMain {
    static func main() async {
        if NativeSpeech.isWorker {
            await NativeSpeech.runWorker()
            return
        }
        await ClipToolCLI.main()
    }
}

/// Edits a Clip Tool folder project. Every command prints JSON. A failure prints `{"ok": false, "error": "..."}` and exits 1.
struct ClipToolCLI: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "clip-tool",
        abstract: "Edit a Clip Tool folder project.",
        subcommands: [
            ProjectCommand.self,
            TimelinesCommand.self,
            LayoutCommand.self,
            OverlaysCommand.self,
            ImportCommand.self,
            ClipsCommand.self,
            TranscriptCommand.self,
            ScreenshotsCommand.self,
            ExportCommand.self,
        ]
    )
}

struct ProjectOptions: ParsableArguments {
    @Option(name: .long, help: "Project folder. Defaults to the current directory.")
    var project: String?

    func url() -> URL {
        if let project {
            return URL(fileURLWithPath: expand(project), isDirectory: true)
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    }
}

struct ProjectCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "project",
        abstract: "Create or inspect a project folder.",
        subcommands: [Create.self, Info.self]
    )

    struct Create: AsyncParsableCommand {
        @Argument(help: "Folder to create.")
        var directory: String

        @Option(help: "youtube, shorts, or tiktok.")
        var preset: Preset = .youtube

        func run() async throws {
            await runCommand {
                let url = URL(fileURLWithPath: expand(directory), isDirectory: true)
                let project = try ProjectStore.create(at: url, preset: preset)
                return try JSONResult.success(project: project)
            }
        }
    }

    struct Info: AsyncParsableCommand {
        @OptionGroup var options: ProjectOptions

        func run() async throws {
            await runCommand {
                let project = try ProjectStore.open(at: options.url())
                return try JSONResult.success(project: project)
            }
        }
    }
}

struct ImportCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "import",
        abstract: "Copy a file into the project's media folder."
    )

    @OptionGroup var options: ProjectOptions

    @Argument(help: "Video or image file to copy.")
    var file: String

    func run() async throws {
        await runCommand {
            let project = try ProjectStore.open(at: options.url())
            let source = URL(fileURLWithPath: expand(file))
            let media = try ProjectStore.importMedia(from: source, into: project)
            return try JSONResult.success(project: project, media: media)
        }
    }
}

struct ClipsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "clips",
        abstract: "List or edit clips.",
        subcommands: [
            List.self, Add.self, Trim.self, Reorder.self, Shift.self, Place.self, Split.self, Detach.self,
            Sound.self, Cut.self, Remove.self,
        ],
        defaultSubcommand: List.self
    )

    struct List: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List clips and where they sit on the timeline.")

        @OptionGroup var options: ProjectOptions

        func run() async throws {
            await runCommand {
                let project = try ProjectStore.open(at: options.url())
                return try JSONResult.success(project: project)
            }
        }
    }

    struct Add: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Add a media file that is already in the project.")

        @OptionGroup var options: ProjectOptions
        @Option(help: "video, split, overlay, or audio. audio places a recording or a video file's sound.") var track: Track
        @Option(help: "Path relative to the project, such as media/clip.mp4.") var media: String
        @Option(name: .customLong("in"), help: "Source in point, in seconds.") var sourceIn: Double?
        @Option(name: .customLong("out"), help: "Source out point, in seconds.") var sourceOut: Double?
        @Option(help: "Clip length in seconds when --out is omitted.") var duration: Double?
        @Option(help: "Insert index on a video track. On an overlay, the lane when --lane is omitted.") var index: Int?
        @Option(help: "Overlay lane. 0 sits next to the video. Omit to use a free lane.") var lane: Int?
        @Option(help: "Timeline start for an audio clip or an overlay, in seconds.") var start: Double?

        func run() async throws {
            await runCommand {
                var project = try ProjectStore.open(at: options.url())
                let placement = track == .overlay ? (lane ?? index) : index
                let result = try await ProjectStore.apply(
                    .add(
                        track: track,
                        media: media,
                        sourceIn: sourceIn,
                        sourceOut: sourceOut,
                        duration: duration,
                        index: placement,
                        start: start
                    ),
                    to: &project
                )
                return try JSONResult.success(project: project, createdIDs: result.createdIDs)
            }
        }
    }

    struct Trim: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Trim a video clip, detached audio, or set an overlay's duration."
        )

        @OptionGroup var options: ProjectOptions
        @Argument var id: String
        @Option(name: .customLong("in")) var sourceIn: Double?
        @Option(name: .customLong("out")) var sourceOut: Double?
        @Option var duration: Double?

        func run() async throws {
            await runCommand {
                var project = try ProjectStore.open(at: options.url())
                let result = try await ProjectStore.apply(
                    .trim(id: id, sourceIn: sourceIn, sourceOut: sourceOut, duration: duration),
                    to: &project
                )
                return try JSONResult.success(project: project, createdIDs: result.createdIDs)
            }
        }
    }

    struct Reorder: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Move a video clip to a new index.")

        @OptionGroup var options: ProjectOptions
        @Argument var id: String
        @Option var index: Int

        func run() async throws {
            await runCommand {
                var project = try ProjectStore.open(at: options.url())
                let result = try await ProjectStore.apply(.reorder(id: id, index: index), to: &project)
                return try JSONResult.success(project: project, createdIDs: result.createdIDs)
            }
        }
    }

    struct Shift: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Move an overlay, or move detached audio along the timeline.")

        @OptionGroup var options: ProjectOptions
        @Argument var id: String
        @Option(help: "New start time, in seconds.") var start: Double
        @Option(help: "Overlay lane. 0 sits next to the video.") var lane: Int?

        func run() async throws {
            await runCommand {
                var project = try ProjectStore.open(at: options.url())
                let result = try await ProjectStore.apply(
                    .shift(id: id, start: start, duration: nil, lane: lane),
                    to: &project
                )
                return try JSONResult.success(project: project, createdIDs: result.createdIDs)
            }
        }
    }

    struct Place: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Place an overlay. Coordinates are top-left, from 0 to 1."
        )

        @OptionGroup var options: ProjectOptions
        @Argument var id: String
        @Option var x: Double
        @Option var y: Double
        @Option var width: Double
        @Option var height: Double

        func run() async throws {
            await runCommand {
                var project = try ProjectStore.open(at: options.url())
                let result = try await ProjectStore.apply(
                    .place(id: id, x: x, y: y, width: width, height: height),
                    to: &project
                )
                return try JSONResult.success(project: project, createdIDs: result.createdIDs)
            }
        }
    }

    struct Split: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Split a video clip at a timeline time.")

        @OptionGroup var options: ProjectOptions
        @Argument var id: String
        @Option(name: .long, help: "Timeline time, in seconds.") var at: Double

        func run() async throws {
            await runCommand {
                var project = try ProjectStore.open(at: options.url())
                let result = try await ProjectStore.apply(.split(id: id, at: at), to: &project)
                return try JSONResult.success(project: project, createdIDs: result.createdIDs)
            }
        }
    }

    struct Detach: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Pull a video clip's sound onto the audio lane. The picture stays put."
        )

        @OptionGroup var options: ProjectOptions
        @Argument var id: String

        func run() async throws {
            await runCommand {
                var project = try ProjectStore.open(at: options.url())
                let result = try await ProjectStore.apply(.detachAudio(id: id), to: &project)
                return try JSONResult.success(project: project, createdIDs: result.createdIDs)
            }
        }
    }

    struct Sound: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Mute, set the level, or slip the sound. Slip keeps it on the picture: positive plays it later."
        )

        @OptionGroup var options: ProjectOptions
        @Argument var id: String
        @Option(help: "Level from 0 to 2. 1 is the recorded level.") var gain: Double?
        @Option(help: "Seconds to slip attached sound. Positive plays it later.") var slip: Double?
        @Flag(help: "Silence this clip.") var mute = false
        @Flag(help: "Play this clip again.") var unmute = false

        func run() async throws {
            await runCommand {
                if mute, unmute {
                    throw ClipToolError.io("Pass mute or unmute.")
                }
                let muted: Bool? = mute ? true : (unmute ? false : nil)
                var project = try ProjectStore.open(at: options.url())
                let result = try await ProjectStore.apply(
                    .setSound(id: id, muted: muted, gain: gain, slip: slip),
                    to: &project
                )
                return try JSONResult.success(project: project, createdIDs: result.createdIDs)
            }
        }
    }

    struct Cut: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Remove a timeline range from the picture, the sound, or both."
        )

        @OptionGroup var options: ProjectOptions
        @Option(name: .long, help: "Range start, in seconds.") var from: Double
        @Option(name: .long, help: "Range end, in seconds.") var to: Double
        @Option(help: "both, picture, or sound. both closes the gap. picture leaves the sound. sound leaves the picture.")
        var scope: CutScope = .both

        func run() async throws {
            await runCommand {
                var project = try ProjectStore.open(at: options.url())
                let result = try await ProjectStore.apply(.cut(from: from, to: to, scope: scope), to: &project)
                return try JSONResult.success(project: project, createdIDs: result.createdIDs)
            }
        }
    }

    struct Remove: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Remove a clip.")

        @OptionGroup var options: ProjectOptions
        @Argument var id: String

        func run() async throws {
            await runCommand {
                var project = try ProjectStore.open(at: options.url())
                let result = try await ProjectStore.apply(.remove(id: id), to: &project)
                return try JSONResult.success(project: project, createdIDs: result.createdIDs)
            }
        }
    }
}

struct OverlaysCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "overlays",
        abstract: "Add or remove overlay tracks. Lane 0 sits next to the video. Higher lanes draw in front.",
        subcommands: [Add.self, Remove.self]
    )

    struct Add: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Add an empty overlay track.")

        @OptionGroup var options: ProjectOptions

        func run() async throws {
            await runCommand {
                var project = try ProjectStore.open(at: options.url())
                let result = try await ProjectStore.apply(.addOverlayLane, to: &project)
                return try JSONResult.success(project: project, createdIDs: result.createdIDs)
            }
        }
    }

    struct Remove: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Remove an empty overlay track.")

        @OptionGroup var options: ProjectOptions
        @Option(help: "Lane number, starting at 0.") var lane: Int

        func run() async throws {
            await runCommand {
                var project = try ProjectStore.open(at: options.url())
                let result = try await ProjectStore.apply(.removeOverlayLane(lane), to: &project)
                return try JSONResult.success(project: project, createdIDs: result.createdIDs)
            }
        }
    }
}

struct TimelinesCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "timelines",
        abstract: "List, add, switch, or remove timelines in one project.",
        subcommands: [List.self, Add.self, Use.self, Remove.self],
        defaultSubcommand: List.self
    )

    struct List: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List timelines and show which one is active.")

        @OptionGroup var options: ProjectOptions

        func run() async throws {
            await runCommand {
                let project = try ProjectStore.open(at: options.url())
                return try JSONResult.success(project: project)
            }
        }
    }

    struct Add: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Add a timeline and switch to it.")

        @OptionGroup var options: ProjectOptions
        @Argument(help: "Name. Letters, numbers, spaces, hyphens, and underscores.") var name: String
        @Option(help: "youtube, shorts, or tiktok.") var preset: Preset = .youtube

        func run() async throws {
            await runCommand {
                var project = try ProjectStore.open(at: options.url())
                try ProjectStore.addTimeline(named: name, preset: preset, to: &project)
                return try JSONResult.success(project: project)
            }
        }
    }

    struct Use: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Switch the active timeline.")

        @OptionGroup var options: ProjectOptions
        @Argument var name: String

        func run() async throws {
            await runCommand {
                var project = try ProjectStore.open(at: options.url())
                try ProjectStore.activate(name, in: &project)
                return try JSONResult.success(project: project)
            }
        }
    }

    struct Remove: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Remove a timeline. The last one stays.")

        @OptionGroup var options: ProjectOptions
        @Argument var name: String

        func run() async throws {
            await runCommand {
                var project = try ProjectStore.open(at: options.url())
                try ProjectStore.removeTimeline(named: name, from: &project)
                return try JSONResult.success(project: project)
            }
        }
    }
}

struct LayoutCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "layout",
        abstract: "Use one frame, or a split screen. Landscape is side by side. Portrait is stacked.",
        discussion: "The screen is split exactly while the split track has clips. Before and after, the video track fills the frame. The second pane slides in when the split starts after 0, and slides out when it ends before the timeline does."
    )

    @OptionGroup var options: ProjectOptions
    @Argument(help: "single or split.") var layout: FrameLayout

    @Option(help: "Timeline seconds at which the split track, and so the split screen, begins.")
    var start: Double?

    @Option(help: "Seconds the second pane takes to slide in and out, from 0 to 3. 0 is a hard cut.")
    var transition: Double?

    func run() async throws {
        await runCommand {
            var project = try ProjectStore.open(at: options.url())
            var edits: [Edit] = [.setLayout(layout)]
            if start != nil || transition != nil {
                edits.append(.setSplit(start: start, transition: transition))
            }
            let result = try await ProjectStore.apply(edits, to: &project)
            return try JSONResult.success(project: project, createdIDs: result.createdIDs)
        }
    }
}

struct TranscriptCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "transcript",
        abstract: "Transcribe speech. start and end are timeline seconds for clips split and clips shift. in and out are source seconds for clips trim and clips add. timecode is HH:MM:SS:FF."
    )

    @OptionGroup var options: ProjectOptions

    @Option(help: "Transcribe one video or split clip.")
    var clip: String?

    @Option(help: "Transcribe one project file, such as media/clip.mp4.")
    var media: String?

    @Option(help: "base, small, tiny, or an openai_whisper name. Defaults to base.")
    var model: String?

    @Option(help: "Language code, such as en. Native uses the Mac language when this is omitted. Whisper detects the language.")
    var language: String?

    @Option(help: "native or whisper. native is the default and uses Apple Speech. whisper downloads an on-device model.")
    var engine: String?

    func run() async throws {
        await runCommand {
            let project = try ProjectStore.open(at: options.url())
            let transcript = try await TranscriptService.transcribe(
                project: project,
                clipID: clip,
                media: media,
                model: model,
                language: language,
                engine: engine
            )
            return try transcript.json()
        }
    }
}

struct ScreenshotsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "screenshots",
        abstract: "Save JPEG frames of the composed timeline, including split panes and overlays, into screenshots/."
    )

    @OptionGroup var options: ProjectOptions

    @Option(help: "Stay inside this clip.")
    var clip: String?

    @Option(help: "One timeline time, in seconds.")
    var at: Double?

    @Option(name: .long, parsing: .upToNextOption, help: "Timeline times, in seconds.")
    var times: [Double] = []

    @Option(help: "How many frames to spread across the range. Defaults to 4, at most 8.")
    var count: Int?

    func run() async throws {
        await runCommand {
            let project = try ProjectStore.open(at: options.url())
            let shots = try await Screenshots.capture(
                project: project,
                clipID: clip,
                at: at,
                times: times,
                count: count
            )
            return try shots.json()
        }
    }
}

struct ExportCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "export",
        abstract: "Render the timeline. Defaults to exports/<preset>.mp4."
    )

    @OptionGroup var options: ProjectOptions
    @Option(help: "Override the project preset for this render.") var preset: Preset?
    @Option(name: .customLong("out"), help: "Output file.") var out: String?

    func run() async throws {
        await runCommand {
            let project = try ProjectStore.open(at: options.url())
            let output = out.map { URL(fileURLWithPath: expand($0)) }
            let url = try await Exporter.export(project: project, preset: preset, to: output)
            return try JSONResult.success(
                project: project,
                output: ProjectStore.displayPath(url, project: project)
            )
        }
    }
}

private func expand(_ path: String) -> String {
    (path as NSString).expandingTildeInPath
}

private func runCommand(_ body: () async throws -> String) async {
    do {
        let text = try await body()
        FileHandle.standardOutput.write(Data(text.utf8))
    } catch {
        let message = (error as? ClipToolError)?.description ?? error.localizedDescription
        FileHandle.standardOutput.write(Data(JSONResult.failure(message).utf8))
        exit(1)
    }
}
