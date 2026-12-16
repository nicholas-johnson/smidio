# Commands

`clip-tool` and `clip-tool-mcp` call the same operations. The command column is what you type. The tool column is the MCP name. Shared flags are below. Behavior for each edit is in [Editing](editing.md). The JSON they print is in [Project files](project.md).

```sh
clip-tool <command> --project /path/to/Project
```

`--project` defaults to the current directory. `project create` takes the new folder as an argument and does not use `--project`.

Every MCP tool takes `project`, the absolute path of the project folder, except `project_create`, which takes `directory`.

| Command | Tool | What it does |
| --- | --- | --- |
| `project create <folder> --preset youtube` | `project_create` | Create the folder, `media/`, and one timeline named from the folder. |
| `project info` | `project_info` | Print the active timeline and the timeline list. |
| `timelines` | `timelines_list` | List timelines and which one is active. |
| `timelines add <name> --preset youtube` | `timelines_add` | Add a timeline and switch to it. |
| `timelines use <name>` | `timelines_use` | Switch the active timeline. Later edits and export use it. |
| `timelines remove <name>` | `timelines_remove` | Delete a timeline file. The last timeline stays. |
| `layout <single\|split>` | `layout_set` | Show one frame, or the video and split panes together. `--start` and `--transition` set when the split begins and how long the pane slides. `splitStart` and `splitTransition` come back on the JSON. |
| `overlays add` | `overlays_add` | Add an empty overlay lane. |
| `overlays remove --lane 0` | `overlays_remove` | Remove an empty overlay lane. |
| `import <file>` | `import_media` | Copy a video or image into `media/`. |
| `clips` | `clips_list` | List clips. `spans` is where they sit. |
| `clips add` | `clips_add` | Place a file that is already in `media/`. |
| `clips trim --id c1` | `clips_trim` | Change a source range, or an overlay's duration. |
| `clips reorder --id c1 --index 0` | `clips_reorder` | Move a picture clip within its track. |
| `clips shift --id a1 --start 2` | `clips_shift` | Move detached audio or an overlay. |
| `clips place --id o1 --x 0.1 --y 0.1 --width 0.4 --height 0.2` | `clips_place` | Set an overlay rectangle. |
| `clips split --id c1 --at 3` | `clips_split` | Cut a picture clip at a timeline time. |
| `clips detach --id c1` | `clips_detach` | Pull a picture clip's sound onto the audio lane. |
| `clips remove --id c1` | `clips_remove` | Remove a clip from any track. |
| `transcript` | `transcript` | Transcribe speech into words and phrases. |
| `screenshots` | `screenshots` | Write composed JPEG frames. |
| `export` | `export` | Render `exports/<preset>.mp4`. |

`clips` with no subcommand lists. `clip-tool --help` and `clip-tool <command> --help` print the flags.

## Flags worth knowing

`clips add`:

| Flag | MCP field | Meaning |
| --- | --- | --- |
| `--track video` | `track` | `video`, `split`, or `overlay`. `split` turns split screen on. |
| `--media media/clip.mp4` | `media` | Path relative to the project. |
| `--in`, `--out` | `in`, `out` | Source seconds. |
| `--duration` | `duration` | Length when `--out` is omitted. Stills default to 5. |
| `--index` | `index` | Insert index on a picture track. On an overlay, the lane when `--lane` is omitted. |
| `--lane` | `lane` | Overlay lane. 0 is the lane next to the video. |
| `--start` | `start` | Overlay start, in timeline seconds. Defaults to 0. |

`layout` takes `--start` and `--transition` (MCP `start`, `transition`), both in seconds. `--start` is where the split lane begins. `--transition` is the slide, from 0 to 3, and 0 cuts. Leave one out to keep its value.

`clips trim` takes `--id` plus any of `--in`, `--out`, and `--duration`. An overlay needs `--duration`.

`clips shift` takes `--id` and `--start`. `--duration` resizes the clip. `--lane` moves an overlay to that lane.

`transcript` takes `--clip` or `--media`, plus `--engine`, `--model`, and `--language`. The engine defaults to `native`. `screenshots` takes `--clip`, `--at`, repeatable `--times`, and `--count`. `export` takes `--preset` and `--out`.

MCP field types match the flags: strings for paths, names, tracks, and presets, and numbers for times, indexes, and lanes. `screenshots.times` is an array of numbers.

## MCP server

`clip-tool-mcp` is a stdio server. A message is an ASCII `Content-Length` header, a blank line, and a JSON-RPC body. It answers `initialize`, `ping`, `tools/list`, and `tools/call`. Protocol versions `2024-11-05`, `2025-03-26`, and `2025-06-18` are accepted. The server info name is `clip-tool`, version `1.0.0`.

Tool results are a text content item holding the command JSON. `screenshots` appends one `image/jpeg` content item per frame, in the same order as `frames`. A Clip Tool error comes back as the failure JSON with `isError: true`.

The first native `transcript` call asks for Speech Recognition permission. `engine whisper` downloads a Whisper model on its first call and reuses it for that process.

## Connecting a client

The app writes the server into the client's config and leaves every other setting alone. The installed name is `clip-tool`.

| Client | File | Shape |
| --- | --- | --- |
| Claude | `~/Library/Application Support/Claude/claude_desktop_config.json` | `mcpServers.clip-tool` with `command` and `args` |
| Cursor | `~/.cursor/mcp.json` | `mcpServers.clip-tool` |
| Grok | `~/.grok/config.toml` | `[mcp_servers.clip-tool]` |
| ChatGPT | `~/.codex/config.toml` | `[mcp_servers.clip-tool]` |

Opened from the repository, the app runs `swift build --package-path cliptool-mcp --product clip-tool-mcp` and points the config at `cliptool-mcp/.build/debug/clip-tool-mcp`. A binary named `clip-tool-mcp` beside the app is used when that package is not found. Restart the client after connecting so it loads the server.

To point a client at a binary yourself:

```json
{
  "mcpServers": {
    "clip-tool": {
      "command": "/absolute/path/to/clip-tool-mcp",
      "args": []
    }
  }
}
```

The TOML form is:

```toml
[mcp_servers.clip-tool]
command = "/absolute/path/to/clip-tool-mcp"
args = []
```
