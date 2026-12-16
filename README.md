# Clip Tool

Clip Tool edits video as a folder. The Mac app, the `clip-tool` command, and the `clip-tool-mcp` server all read and write that folder through one library, `ClipToolCore`. An assistant and the app can edit the same project at the same time: the app reloads when the folder changes.

Cliptool is that library and the command. Cliptool UI and CliptoolMCP are separate packages that depend on it.

A project holds one or more timelines. Each timeline is a JSON file. Media stays in `media/` and is referenced by a path such as `media/clip.mp4`. Times in JSON are seconds. Edits snap to the preset's frame grid, which is 30 fps.

## Requirements

macOS 15 and Swift 6.

```sh
swift test --package-path cliptool
swift test --package-path cliptool-ui
swift test --package-path cliptool-mcp
swift run --package-path cliptool-ui ClipToolApp
swift run --package-path cliptool clip-tool --help
```

`swift run --package-path cliptool-mcp clip-tool-mcp` speaks [MCP](https://modelcontextprotocol.io) on stdin and stdout. The app can install that server into Claude, Grok, ChatGPT, and Cursor. See [Commands](docs/commands.md).

## Programs

| Program | Package | What it does |
| --- | --- | --- |
| `ClipToolApp` | `cliptool-ui` | Preview, timeline, import, split, detach, export, and connect an assistant. |
| `clip-tool` | `cliptool` | The same edits from the shell. Every command prints JSON. |
| `clip-tool-mcp` | `cliptool-mcp` | The same edits as MCP tools. |
| `explainer-tool` and `explainer-tool-mcp` | [`explainer`](explainer/README.md) | Author, preview and render local HTML graphics as versioned videos. |
| [`clip-tool-voiceover`](docs/voiceover.md) | `cliptool` | Generate WAV narration with macOS or OpenAI from the CLI or MCP. |
| `ClipToolCore` | `cliptool` | Project files, the timeline, edits, geometry, composition, export, and screenshots. |
| `ClipToolSpeech` | `cliptool` | Whisper transcription. The app does not link this library. |

## A project

```
My Cut/
  project.json
  timelines/
    My Cut.json
  media/
  exports/
  screenshots/
```

`project.json` names the timelines and which one is active. Each timeline file is the cut. `clip-tool project create ./MyCut` makes this layout. Opening a folder that only has the older `timeline.json` still works; the next save writes `project.json` and removes that file.

The on-disk fields are in [Project files](docs/project.md).

## How a cut works

A timeline has four kinds of clip:

- **Video** clips play in order. The track is magnetic: there are no gaps, and reordering changes when later clips start.
- **Split** clips are the second pane. Adding one turns split screen on. The lane is packed from `splitStart` (seconds, default 0). Landscape frames sit side by side. Portrait frames are stacked. `splitTransition` is how long the second pane takes to slide in and out (default 0.4 seconds, at most 3). Zero cuts. The slide is skipped when the split already fills the start or the end of the timeline.
- **Overlay** clips are images or movies. Movies support transparency and start muted. Each one has a start time and a rectangle in 0...1, origin at the top left. Lane 0 sits next to the picture. Higher lanes draw in front. A timeline holds up to eight lanes.
- **Audio** clips can be recordings, [generated voiceovers](docs/voiceover.md), or sound detached from a picture. Detaching silences the picture. Each audio clip moves and trims independently.

Presets set the frame. `youtube` is 1920×1080 and letterboxes. `shorts` and `tiktok` are 1080×1920 and crop to fill. Changing the preset snaps every time to the new grid and does not reflow clip order.

The edit rules, including which times to pass where, are in [Editing](docs/editing.md).

## Commands

`clip-tool` and `clip-tool-mcp` expose the same operations. Pass `--project` (or the MCP `project` argument) as the project folder. It defaults to the current directory for the command-line tool.

A successful command prints JSON with `"ok": true`, the active timeline, every timeline summary, and `spans` (each clip's start and end on the timeline). A failure prints `{"ok": false, "error": "..."}` and the command exits 1. The MCP server returns that same text and sets `isError`.

The full command and tool list is in [Commands](docs/commands.md).

## Animated captions

[The caption tool](docs/captions.md) generates a transparent movie from timed words and project CSS. Preview frames or short ranges and render explicitly with `clip-captions-tool`. Place the result as a regular movie overlay.

## Speech and pictures

`transcript` runs Whisper on the clips that play sound. Each word has timeline `start` and `end` (seconds you can pass to split or shift), source `in` and `out` (seconds you can pass to trim or add), and `timecode` as `HH:MM:SS:FF`. Word edges are pulled onto nearby speech onsets, to about 10 milliseconds. The first call downloads the model. The default model is `base`.

`screenshots` writes composed JPEGs of the active timeline, including split panes and overlays, into `screenshots/`. The MCP tool also returns the images after the JSON.

## The app

`ClipToolApp` opens or creates a project, previews it, and writes the same files the commands do.

- Import copies files into `media/` and places them. Video goes on the selected picture or overlay lane. An image becomes a five-second picture clip when that lane is empty, and an overlay otherwise.
- Split (`S`) cuts the clip under the playhead. Detach Audio (`D`) pulls the selected clip's sound onto the audio lane. Delete removes the selection.
- Space plays and pauses. The preset control switches YouTube, Shorts, and TikTok for the active timeline.
- Export renders `exports/<preset>.mp4` and reveals it in Finder.
- Undo covers clip edits. Switching timelines clears the undo stack.
- The window watches `project.json` and `timelines/`. An assistant's save shows up in the preview.

Connect, on the welcome window, builds `clip-tool-mcp` from the CliptoolMCP package next to Cliptool UI and writes the client's config. Other settings in that file stay in place. The server name is `clip-tool`.
