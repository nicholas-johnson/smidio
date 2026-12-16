import Foundation
import ClipToolCore
import ClipToolSpeech

/// MCP server over stdin and stdout. Tool calls edit a project folder and return the same JSON as `clip-tool`.
@main
struct ClipToolMCP {
    static func main() async {
        if NativeSpeech.isWorker {
            await NativeSpeech.runWorker()
            return
        }
        let server = MCPServer()
        do {
            try await server.run()
        } catch {
            FileHandle.standardError.write(Data("clip-tool-mcp: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}

/// Speaks MCP `initialize`, `ping`, `tools/list`, and `tools/call`. Screenshot calls append JPEG content after the JSON.
struct MCPServer {
    func run() async throws {
        while let body = try readMessage() {
            guard let object = try JSONSerialization.jsonObject(with: body) as? [String: Any] else { continue }
            await handle(object)
        }
    }

    private func handle(_ object: [String: Any]) async {
        if let message = await response(for: object) {
            write(message)
        }
    }

    /// The JSON-RPC message to write, or nil when the request is a notification.
    func response(for object: [String: Any]) async -> [String: Any]? {
        let method = object["method"] as? String ?? ""
        let id = object["id"]
        let params = object["params"] as? [String: Any] ?? [:]
        if id == nil || id is NSNull {
            return nil
        }
        switch method {
        case "initialize":
            let requested = (params["protocolVersion"] as? String) ?? "2024-11-05"
            let version = supported.contains(requested) ? requested : "2024-11-05"
            return envelope(id: id, result: [
                "protocolVersion": version,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "clip-tool", "version": "1.0.0"],
            ])
        case "ping":
            return envelope(id: id, result: [:])
        case "tools/list":
            return envelope(id: id, result: ["tools": toolDefinitions])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            let outcome = await call(name, args)
            var content: [[String: Any]] = [["type": "text", "text": outcome.text]]
            if !outcome.isError {
                for image in outcome.images {
                    content.append([
                        "type": "image",
                        "data": image.base64EncodedString(),
                        "mimeType": "image/jpeg",
                    ])
                }
            }
            return envelope(id: id, result: [
                "content": content,
                "isError": outcome.isError,
            ])
        default:
            return envelopeError(id: id, code: -32601, message: "Method not found: \(method)")
        }
    }

    private struct Outcome {
        var text: String
        var images: [Data]
        var isError: Bool
    }

    private func call(_ name: String, _ args: [String: Any]) async -> Outcome {
        do {
            if name == "screenshots" {
                let project = try ProjectStore.open(at: try projectURL(args))
                let shots = try await Screenshots.capture(
                    project: project,
                    clipID: optionalString(args["clip"]),
                    at: optionalDouble(args["at"]),
                    times: doubleList(args["times"]),
                    count: optionalInt(args["count"])
                )
                return Outcome(text: try shots.json(), images: shots.frames.map(\.jpeg), isError: false)
            }
            let text = try await dispatch(name, args)
            return Outcome(text: text, images: [], isError: false)
        } catch {
            let message = (error as? ClipToolError)?.description ?? error.localizedDescription
            return Outcome(text: JSONResult.failure(message), images: [], isError: true)
        }
    }

    private func dispatch(_ name: String, _ args: [String: Any]) async throws -> String {
        switch name {
        case "project_create":
            let directory = try requiredString(args, "directory")
            let preset = try optionalPreset(args["preset"]) ?? .youtube
            let project = try ProjectStore.create(at: pathURL(directory, directory: true), preset: preset)
            return try JSONResult.success(project: project)
        case "project_info":
            let project = try ProjectStore.open(at: try projectURL(args))
            return try JSONResult.success(project: project)
        case "import_media":
            let project = try ProjectStore.open(at: try projectURL(args))
            let file = try requiredString(args, "file")
            let media = try ProjectStore.importMedia(from: pathURL(file, directory: false), into: project)
            return try JSONResult.success(project: project, media: media)
        case "clips_list":
            let project = try ProjectStore.open(at: try projectURL(args))
            return try JSONResult.success(project: project)
        case "transcript":
            let project = try ProjectStore.open(at: try projectURL(args))
            let transcript = try await TranscriptService.transcribe(
                project: project,
                clipID: optionalString(args["clip"]),
                media: optionalString(args["media"]),
                model: optionalString(args["model"]),
                language: optionalString(args["language"]),
                engine: optionalString(args["engine"])
            )
            return try transcript.json()
        case "clips_add":
            var project = try ProjectStore.open(at: try projectURL(args))
            let track = try requiredTrack(args["track"])
            let media = try requiredString(args, "media")
            let requestedLane = optionalInt(args["lane"]) ?? (track == .overlay ? optionalInt(args["index"]) : nil)
            let result = try await ProjectStore.apply(
                .add(
                    track: track,
                    media: media,
                    sourceIn: optionalDouble(args["in"]),
                    sourceOut: optionalDouble(args["out"]),
                    duration: optionalDouble(args["duration"]),
                    index: track == .overlay ? requestedLane : optionalInt(args["index"]),
                    start: optionalDouble(args["start"])
                ),
                to: &project
            )
            return try JSONResult.success(project: project, createdIDs: result.createdIDs)
        case "clips_trim":
            var project = try ProjectStore.open(at: try projectURL(args))
            let result = try await ProjectStore.apply(
                .trim(
                    id: try requiredString(args, "id"),
                    sourceIn: optionalDouble(args["in"]),
                    sourceOut: optionalDouble(args["out"]),
                    duration: optionalDouble(args["duration"])
                ),
                to: &project
            )
            return try JSONResult.success(project: project, createdIDs: result.createdIDs)
        case "clips_reorder":
            var project = try ProjectStore.open(at: try projectURL(args))
            let result = try await ProjectStore.apply(
                .reorder(id: try requiredString(args, "id"), index: try requiredInt(args, "index")),
                to: &project
            )
            return try JSONResult.success(project: project, createdIDs: result.createdIDs)
        case "clips_shift":
            var project = try ProjectStore.open(at: try projectURL(args))
            let result = try await ProjectStore.apply(
                .shift(
                    id: try requiredString(args, "id"),
                    start: try requiredDouble(args, "start"),
                    duration: optionalDouble(args["duration"]),
                    lane: optionalInt(args["lane"])
                ),
                to: &project
            )
            return try JSONResult.success(project: project, createdIDs: result.createdIDs)
        case "clips_place":
            var project = try ProjectStore.open(at: try projectURL(args))
            let result = try await ProjectStore.apply(
                .place(
                    id: try requiredString(args, "id"),
                    x: try requiredDouble(args, "x"),
                    y: try requiredDouble(args, "y"),
                    width: try requiredDouble(args, "width"),
                    height: try requiredDouble(args, "height")
                ),
                to: &project
            )
            return try JSONResult.success(project: project, createdIDs: result.createdIDs)
        case "clips_split":
            var project = try ProjectStore.open(at: try projectURL(args))
            let result = try await ProjectStore.apply(
                .split(id: try requiredString(args, "id"), at: try requiredDouble(args, "at")),
                to: &project
            )
            return try JSONResult.success(project: project, createdIDs: result.createdIDs)
        case "clips_detach":
            var project = try ProjectStore.open(at: try projectURL(args))
            let result = try await ProjectStore.apply(
                .detachAudio(id: try requiredString(args, "id")),
                to: &project
            )
            return try JSONResult.success(project: project, createdIDs: result.createdIDs)
        case "clips_sound":
            var project = try ProjectStore.open(at: try projectURL(args))
            let result = try await ProjectStore.apply(
                .setSound(
                    id: try requiredString(args, "id"),
                    muted: optionalBool(args["muted"]),
                    gain: optionalDouble(args["gain"]),
                    slip: optionalDouble(args["slip"])
                ),
                to: &project
            )
            return try JSONResult.success(project: project, createdIDs: result.createdIDs)
        case "clips_cut":
            var project = try ProjectStore.open(at: try projectURL(args))
            let result = try await ProjectStore.apply(
                .cut(
                    from: try requiredDouble(args, "from"),
                    to: try requiredDouble(args, "to"),
                    scope: try optionalScope(args["scope"]) ?? .both
                ),
                to: &project
            )
            return try JSONResult.success(project: project, createdIDs: result.createdIDs)
        case "clips_remove":
            var project = try ProjectStore.open(at: try projectURL(args))
            let result = try await ProjectStore.apply(.remove(id: try requiredString(args, "id")), to: &project)
            return try JSONResult.success(project: project, createdIDs: result.createdIDs)
        case "overlays_add":
            var project = try ProjectStore.open(at: try projectURL(args))
            let result = try await ProjectStore.apply(.addOverlayLane, to: &project)
            return try JSONResult.success(project: project, createdIDs: result.createdIDs)
        case "overlays_remove":
            var project = try ProjectStore.open(at: try projectURL(args))
            let result = try await ProjectStore.apply(
                .removeOverlayLane(try requiredInt(args, "lane")),
                to: &project
            )
            return try JSONResult.success(project: project, createdIDs: result.createdIDs)
        case "timelines_list":
            let project = try ProjectStore.open(at: try projectURL(args))
            return try JSONResult.success(project: project)
        case "timelines_add":
            var project = try ProjectStore.open(at: try projectURL(args))
            try ProjectStore.addTimeline(
                named: try requiredString(args, "name"),
                preset: try optionalPreset(args["preset"]) ?? .youtube,
                to: &project
            )
            return try JSONResult.success(project: project)
        case "timelines_use":
            var project = try ProjectStore.open(at: try projectURL(args))
            try ProjectStore.activate(try requiredString(args, "name"), in: &project)
            return try JSONResult.success(project: project)
        case "timelines_remove":
            var project = try ProjectStore.open(at: try projectURL(args))
            try ProjectStore.removeTimeline(named: try requiredString(args, "name"), from: &project)
            return try JSONResult.success(project: project)
        case "layout_set":
            var project = try ProjectStore.open(at: try projectURL(args))
            let layout = try requiredLayout(args["layout"])
            let start = try optionalSeconds(args, "start")
            let transition = try optionalSeconds(args, "transition")
            var edits: [Edit] = [.setLayout(layout)]
            if start != nil || transition != nil {
                edits.append(.setSplit(start: start, transition: transition))
            }
            let result = try await ProjectStore.apply(edits, to: &project)
            return try JSONResult.success(project: project, createdIDs: result.createdIDs)
        case "export":
            let project = try ProjectStore.open(at: try projectURL(args))
            let preset = try optionalPreset(args["preset"])
            let output = optionalString(args["out"]).map { pathURL($0, directory: false) }
            let url = try await Exporter.export(project: project, preset: preset, to: output)
            return try JSONResult.success(
                project: project,
                output: ProjectStore.displayPath(url, project: project)
            )
        default:
            throw ClipToolError.io("Unknown tool \(name).")
        }
    }

    private let supported = ["2024-11-05", "2025-03-26", "2025-06-18"]

    private var toolDefinitions: [[String: Any]] {
        [
            tool(
                "project_create",
                "Create a Clip Tool project folder with media/ and one timeline.",
                [
                    "directory": stringProp("Absolute path of the new project folder."),
                    "preset": stringProp("youtube, shorts, or tiktok. Defaults to youtube."),
                ],
                ["directory"]
            ),
            tool(
                "project_info",
                "Read the active timeline, its layout and orientation, and the list of timelines.",
                ["project": stringProp("Absolute path of the project folder.")],
                ["project"]
            ),
            tool(
                "import_media",
                "Copy a video or image into the project's media folder. Does not add it to the timeline.",
                [
                    "project": stringProp("Absolute path of the project folder."),
                    "file": stringProp("Absolute path of the file to copy."),
                ],
                ["project", "file"]
            ),
            tool(
                "clips_list",
                "List clips. spans gives each clip's start and end on the timeline.",
                ["project": stringProp("Absolute path of the project folder.")],
                ["project"]
            ),
            tool(
                "transcript",
                "Transcribe speech into words with precise timecodes. start and end are timeline seconds; pass start to clips_split at, or to clips_shift for a detached audio clip. in and out are source seconds; pass them to clips_trim or clips_add. timecode and endTimecode are HH:MM:SS:FF at the timeline frame rate, the frame those seconds snap to. Word edges are aligned to about 10 milliseconds. utterances group words into phrases with the same fields. Omit clip and media to transcribe every clip that plays sound, including detached audio. The default engine is native, Apple Speech on this Mac. The first native call asks for Speech Recognition permission. Pass engine whisper to download an on-device Whisper model instead.",
                [
                    "project": stringProp("Absolute path of the project folder."),
                    "clip": stringProp("Transcribe one video, split, or detached audio clip."),
                    "media": stringProp("Transcribe one project file, such as media/clip.mp4. File times when it is not on the timeline."),
                    "model": stringProp("base, small, tiny, or an openai_whisper-* name. Defaults to base. Used by engine whisper."),
                    "language": stringProp("Language code such as en. Native uses the Mac language when this is omitted, or en-US when you pass en. Whisper detects the language when this is omitted."),
                    "engine": stringProp("native or whisper. native is the default and uses Apple Speech. whisper downloads an on-device model."),
                ],
                ["project"]
            ),
            tool(
                "screenshots",
                "Capture JPEG frames of the composed timeline so you can see what is on screen, including split panes and overlays. Pass times (timeline seconds) to shoot specific moments, such as transcript word starts. Pass at for one time, or clip to stay inside one clip. Omit them to spread a few frames across the timeline. time is seconds, timecode is HH:MM:SS:FF, and path is the JPEG. The images follow this JSON in the same order as frames.",
                [
                    "project": stringProp("Absolute path of the project folder."),
                    "clip": stringProp("Sample inside this clip."),
                    "at": numberProp("One timeline time, in seconds."),
                    "times": [
                        "type": "array",
                        "items": ["type": "number"],
                        "description": "Timeline times, in seconds. At most 12.",
                    ],
                    "count": numberProp("How many frames to spread across the range. Defaults to 4, at most 8."),
                ],
                ["project"]
            ),
            tool(
                "clips_add",
                "Add a file that already lives in media/. Videos can use picture or overlay tracks. Movie overlays support alpha and start muted. Use clips_sound to unmute. Images can go on either picture track or the overlay. Audio files, and a video's sound, go on the audio track: pass track audio and start. Overlay images get a default rectangle. Omit lane and a free overlay track is used, adding one when the others overlap. The screen is split exactly while the split track has clips: they play back to back from splitStart, which layout_set start moves, and the video track fills the frame before and after.",
                [
                    "project": stringProp("Absolute path of the project folder."),
                    "track": stringProp("video, split, overlay, or audio. audio places a recording on the audio lane."),
                    "media": stringProp("Project-relative path, such as media/clip.mp4."),
                    "in": numberProp("Source in point, in seconds."),
                    "out": numberProp("Source out point, in seconds."),
                    "duration": numberProp("Length in seconds when out is omitted. Stills default to 5."),
                    "index": numberProp("Insert index on a video track. On an overlay, the lane when lane is omitted."),
                    "lane": numberProp("Overlay lane. 0 sits next to the video. Higher lanes draw in front."),
                    "start": numberProp("Overlay start time, in seconds. Defaults to 0."),
                ],
                ["project", "track", "media"]
            ),
            tool(
                "clips_trim",
                "Trim a video clip, a detached audio clip, or set an overlay duration. Trimming the in point of detached audio keeps the rest of the sound where it is.",
                [
                    "project": stringProp("Absolute path of the project folder."),
                    "id": stringProp("Clip id."),
                    "in": numberProp("New source in point, in seconds."),
                    "out": numberProp("New source out point, in seconds."),
                    "duration": numberProp("New length in seconds. Required for image overlays."),
                ],
                ["project", "id"]
            ),
            tool(
                "clips_reorder",
                "Move a video clip to an index. The video track stays magnetic, with no gaps.",
                [
                    "project": stringProp("Absolute path of the project folder."),
                    "id": stringProp("Video clip id."),
                    "index": numberProp("Index in the final video list."),
                ],
                ["project", "id", "index"]
            ),
            tool(
                "clips_shift",
                "Move an overlay, or move a detached audio clip, along the timeline. Pass lane to move an overlay onto another track.",
                [
                    "project": stringProp("Absolute path of the project folder."),
                    "id": stringProp("Overlay clip id, or a detached audio clip id such as a1."),
                    "start": numberProp("New start time, in seconds."),
                    "duration": numberProp("Optional new duration, in seconds."),
                    "lane": numberProp("Overlay lane. 0 sits next to the video."),
                ],
                ["project", "id", "start"]
            ),
            tool(
                "clips_place",
                "Place an overlay on the canvas. x, y, width, and height are fractions of the frame, origin top-left.",
                [
                    "project": stringProp("Absolute path of the project folder."),
                    "id": stringProp("Overlay clip id."),
                    "x": numberProp("Left edge, 0 to 1."),
                    "y": numberProp("Top edge, 0 to 1."),
                    "width": numberProp("Width, 0 to 1."),
                    "height": numberProp("Height, 0 to 1."),
                ],
                ["project", "id", "x", "y", "width", "height"]
            ),
            tool(
                "clips_split",
                "Split a video clip at a timeline time. The time must sit strictly inside the clip.",
                [
                    "project": stringProp("Absolute path of the project folder."),
                    "id": stringProp("Video clip id."),
                    "at": numberProp("Timeline time, in seconds."),
                ],
                ["project", "id", "at"]
            ),
            tool(
                "clips_detach",
                "Detach a video clip's sound onto the audio lane. The picture stays. Move or trim the new audio clip on its own, or remove it to silence the clip.",
                [
                    "project": stringProp("Absolute path of the project folder."),
                    "id": stringProp("Video clip id."),
                ],
                ["project", "id"]
            ),
            tool(
                "clips_sound",
                "Mute, set the level, or slip the sound without detaching it. slip is seconds: positive plays the sound later, negative plays it sooner. The picture stays. gain is 0 to 2, and 1 is the recorded level. On movie overlays and detached or imported audio clips, set muted or gain and move the clip instead of slipping it.",
                [
                    "project": stringProp("Absolute path of the project folder."),
                    "id": stringProp("Picture clip id, or an audio clip id such as a1."),
                    "muted": ["type": "boolean", "description": "Silence this clip."],
                    "gain": numberProp("Level from 0 to 2. 1 is the recorded level."),
                    "slip": numberProp("Seconds to slip attached sound. Positive plays it later."),
                ],
                ["project", "id"]
            ),
            tool(
                "clips_cut",
                "Remove a timeline range, using transcript word start and end. both closes the gap in the picture and the sound. picture removes the picture and leaves the sound where it was. sound silences that range and leaves the picture.",
                [
                    "project": stringProp("Absolute path of the project folder."),
                    "from": numberProp("Range start, in timeline seconds."),
                    "to": numberProp("Range end, in timeline seconds."),
                    "scope": stringProp("both, picture, or sound. Defaults to both."),
                ],
                ["project", "from", "to"]
            ),
            tool(
                "clips_remove",
                "Remove a clip from the video, split, overlay, or audio lane.",
                [
                    "project": stringProp("Absolute path of the project folder."),
                    "id": stringProp("Clip id."),
                ],
                ["project", "id"]
            ),
            tool(
                "overlays_add",
                "Add an empty overlay track. Lane 0 sits next to the video. Higher lanes draw in front.",
                ["project": stringProp("Absolute path of the project folder.")],
                ["project"]
            ),
            tool(
                "overlays_remove",
                "Remove an empty overlay track. Delete or move its clips first.",
                [
                    "project": stringProp("Absolute path of the project folder."),
                    "lane": numberProp("Lane number, starting at 0."),
                ],
                ["project", "lane"]
            ),
            tool(
                "timelines_list",
                "List every timeline in the project and which one is active.",
                ["project": stringProp("Absolute path of the project folder.")],
                ["project"]
            ),
            tool(
                "timelines_add",
                "Add a named timeline and switch to it. Use a shorts or tiktok preset for a portrait cut, and youtube for landscape.",
                [
                    "project": stringProp("Absolute path of the project folder."),
                    "name": stringProp("Timeline name. Letters, numbers, spaces, hyphens, and underscores."),
                    "preset": stringProp("youtube, shorts, or tiktok. Defaults to youtube."),
                ],
                ["project", "name"]
            ),
            tool(
                "timelines_use",
                "Switch the active timeline. Later clip and export calls edit that timeline.",
                [
                    "project": stringProp("Absolute path of the project folder."),
                    "name": stringProp("Timeline name."),
                ],
                ["project", "name"]
            ),
            tool(
                "timelines_remove",
                "Remove a timeline. The project keeps at least one.",
                [
                    "project": stringProp("Absolute path of the project folder."),
                    "name": stringProp("Timeline name."),
                ],
                ["project", "name"]
            ),
            tool(
                "layout_set",
                "Set the active timeline to a single frame or a split screen. Landscape splits left and right. Portrait splits top and bottom. The screen is split exactly while the split track has clips; before and after, the video track fills the frame. The split track begins at start and its clips follow one another from there. When it begins after 0 the second pane slides in, and when it ends before the timeline does the pane slides out; each takes transition seconds. Results report splitStart and splitTransition.",
                [
                    "project": stringProp("Absolute path of the project folder."),
                    "layout": stringProp("single or split."),
                    "start": numberProp("Timeline seconds at which the split track, and so the split screen, begins. Keeps its current value when omitted; a new timeline starts at 0."),
                    "transition": numberProp("Seconds the second pane takes to slide in and out, from 0 to 3. 0 is a hard cut. Keeps its current value when omitted; a new timeline uses 0.4."),
                ],
                ["project", "layout"]
            ),
            tool(
                "export",
                "Render the timeline to an mp4. Defaults to exports/<preset>.mp4.",
                [
                    "project": stringProp("Absolute path of the project folder."),
                    "preset": stringProp("youtube, shorts, or tiktok. Defaults to the project preset."),
                    "out": stringProp("Output file path. Absolute, or relative to the project."),
                ],
                ["project"]
            ),
        ]
    }

    private func tool(_ name: String, _ description: String, _ properties: [String: Any], _ required: [String]) -> [String: Any] {
        [
            "name": name,
            "description": description,
            "inputSchema": [
                "type": "object",
                "properties": properties,
                "required": required,
            ],
        ]
    }

    private func stringProp(_ description: String) -> [String: Any] {
        ["type": "string", "description": description]
    }

    private func numberProp(_ description: String) -> [String: Any] {
        ["type": "number", "description": description]
    }
}

extension MCPServer {
    fileprivate func readMessage() throws -> Data? {
        let stdin = FileHandle.standardInput
        let delimiter = Data("\r\n\r\n".utf8)
        var header = Data()
        while header.count < delimiter.count || header.suffix(delimiter.count) != delimiter {
            let byte = stdin.readData(ofLength: 1)
            if byte.isEmpty { return nil }
            header.append(byte)
            if header.count > 16_384 { throw ClipToolError.io("MCP header is too large.") }
        }
        let headerText = String(decoding: header, as: UTF8.self)
        let length = try Self.contentLength(in: headerText)
        var body = Data()
        while body.count < length {
            let chunk = stdin.readData(ofLength: length - body.count)
            if chunk.isEmpty { return nil }
            body.append(chunk)
        }
        return body
    }

    static func contentLength(in headerText: String) throws -> Int {
        guard let lengthLine = headerText.split(separator: "\r\n").first(where: {
            $0.lowercased().hasPrefix("content-length:")
        }) else {
            throw ClipToolError.io("MCP message is missing Content-Length.")
        }
        let raw = lengthLine.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        guard let length = Int(raw), length >= 0 else {
            throw ClipToolError.io("MCP Content-Length is invalid.")
        }
        return length
    }

    private func envelope(id: Any?, result: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id ?? NSNull(), "result": result]
    }

    private func envelopeError(id: Any?, code: Int, message: String) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": id ?? NSNull(),
            "error": ["code": code, "message": message],
        ]
    }

    private func write(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
        let header = "Content-Length: \(data.count)\r\n\r\n"
        FileHandle.standardOutput.write(Data(header.utf8))
        FileHandle.standardOutput.write(data)
    }
}

private func projectURL(_ args: [String: Any]) throws -> URL {
    pathURL(try requiredString(args, "project"), directory: true)
}

private func pathURL(_ path: String, directory: Bool) -> URL {
    URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: directory)
}

private func requiredString(_ args: [String: Any], _ key: String) throws -> String {
    guard let value = optionalString(args[key]), !value.isEmpty else {
        throw ClipToolError.io("Missing \(key).")
    }
    return value
}

private func optionalString(_ value: Any?) -> String? {
    value as? String
}

private func requiredDouble(_ args: [String: Any], _ key: String) throws -> Double {
    guard let value = optionalDouble(args[key]) else { throw ClipToolError.io("Missing \(key).") }
    return value
}

private func doubleList(_ value: Any?) -> [Double] {
    if let list = value as? [Any] {
        return list.compactMap { optionalDouble($0) }
    }
    if let one = optionalDouble(value) { return [one] }
    return []
}

private func optionalDouble(_ value: Any?) -> Double? {
    if let number = value as? NSNumber { return number.doubleValue }
    if let text = value as? String, let number = Double(text) { return number }
    return nil
}

/// A number of seconds that may be left out, but not sent as something else.
private func optionalSeconds(_ args: [String: Any], _ key: String) throws -> Double? {
    guard let raw = args[key], !(raw is NSNull) else { return nil }
    guard let value = optionalDouble(raw), value.isFinite else {
        throw ClipToolError.io("\(key) must be a number of seconds.")
    }
    return value
}

private func requiredInt(_ args: [String: Any], _ key: String) throws -> Int {
    guard let value = optionalInt(args[key]) else { throw ClipToolError.io("Missing \(key).") }
    return value
}

private func optionalBool(_ value: Any?) -> Bool? {
    if let bool = value as? Bool { return bool }
    if let text = value as? String {
        switch text.lowercased() {
        case "true": return true
        case "false": return false
        default: return nil
        }
    }
    return nil
}

private func optionalScope(_ value: Any?) throws -> CutScope? {
    guard let raw = value as? String, !raw.isEmpty else { return nil }
    guard let scope = CutScope(rawValue: raw) else {
        throw ClipToolError.io("scope must be both, picture, or sound.")
    }
    return scope
}

private func optionalInt(_ value: Any?) -> Int? {
    if let number = value as? NSNumber { return number.intValue }
    if let text = value as? String, let number = Int(text) { return number }
    return nil
}

private func requiredTrack(_ value: Any?) throws -> Track {
    guard let raw = value as? String, let track = Track(rawValue: raw) else {
        throw ClipToolError.io("track must be video, split, overlay, or audio.")
    }
    return track
}

private func requiredLayout(_ value: Any?) throws -> FrameLayout {
    guard let raw = value as? String, let layout = FrameLayout(rawValue: raw) else {
        throw ClipToolError.io("layout must be single or split.")
    }
    return layout
}

private func optionalPreset(_ value: Any?) throws -> Preset? {
    guard let raw = value as? String, !raw.isEmpty else { return nil }
    guard let preset = Preset(rawValue: raw) else {
        throw ClipToolError.io("preset must be youtube, shorts, or tiktok.")
    }
    return preset
}
