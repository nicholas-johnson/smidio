# Explainer Tool

Create silent video assets from local HTML, CSS and JavaScript on macOS 15 with Swift 6. Both executables share a WebKit renderer and AVFoundation encoder. Run them in a logged-in macOS session. No browser window opens.

## Try the example

From the repository root, set `project` to an existing Clip Tool project. Choose a new explainer name for each draft.

```sh
swift build --package-path explainer
tool="$PWD/explainer/.build/debug/explainer-tool"
project="/absolute/path/to/Project"
"$tool" create --project "$project" --name flow --source "$PWD/explainer/Examples/request-flow"
"$tool" preview --project "$project" --name flow --times 0,1,2.5,5 --output /tmp/flow-preview
"$tool" render --project "$project" --name flow
"$tool" render --project "$project" --name flow --duration 8 --width 1280 --height 720 --fps 30
```

The commands print JSON. Preview returns PNG paths and frame indices. Render returns the project-relative `media` path, version, dimensions, fps, frame count, effective duration, codec and transparency. Give the path directly to Clip Tool. The renderer leaves timelines unchanged. Clip Tool currently accepts still images on overlay tracks. Playing a transparent video on that track requires separate Clip Tool support.

## Author a scene

Create a folder containing `explainer.json` and `index.html`. The JSON file supplies defaults.

```json
{"duration":5,"transparent":true}
```

Define a function on the page that draws a complete frame. This example moves a label across a transparent canvas.

```html
<style>
  body { margin:0; background:transparent }
  strong { position:absolute; top:40%; font:700 6vmin Helvetica; color:#137258 }
</style>
<strong>Ready</strong>
<script>
  const label = document.querySelector('strong')
  window.render = ({time, progress, duration, frame, fps, width, height}) => {
    label.style.left = (10 + progress * 60) + '%'
    label.style.opacity = Math.min(1, time / 0.3)
  }
</script>
```

- Each frame must work independently. Previews can jump backwards. Drive CSS, SVG or canvas properties from the arguments. Avoid running clocks, unseeded randomness and automatic transitions. Return a promise for asynchronous drawing.
- Frame indices start at zero. Time is the frame index divided by fps in seconds. Progress runs from 0 on the first frame to 1 on the last, or 0 for a single frame. The renderer rounds duration × fps to the nearest whole frame, with a minimum of one. The duration argument reflects that rounding.
- Width, height and fps default to the active timeline preset. Overrides apply to that call only. Use even pixel dimensions from 2 to 8192, integer fps from 1 to 240 and a positive duration up to 86400 seconds. Actual encoder limits depend on hardware. The renderer waits up to 15 seconds for page loading and 10 seconds per frame.
- Use local relative paths for styles, scripts, images and fonts. Bundle dependencies in the folder. The renderer uses a private WebKit data store, a custom asset scheme, navigation restrictions, a content security policy and a network blocking rule. Symbolic links are rejected. Use trusted source folders. These controls are not an OS sandbox for hostile programs.
- Opaque clips use H.264 with a white backing. Transparent clips use HEVC with alpha. Leave the page background clear and put translucent fills on elements inside the body. A painted page background can hide the alpha channel. Both formats use MOV containers.

## Versions and editing

A draft lives at `explainers/flow/draft/`. Each successful render saves a source snapshot under `explainers/flow/v1/source/`, effective settings in `v1/render.json` and a video such as `media/flow-v1.mov`. The next render creates a new version. Keep these folders together when moving the project.

Use `--version 1` on read, preview or render to select saved source. Supply overrides again to reproduce custom settings. Use `--source /absolute/folder` with create, preview or render to supply a standalone folder. A direct render creates a draft if the name is new. A later external render preserves an existing draft. Concurrent operations on the same project return a busy error. Retry once the operation finishes.

## Connect the separate MCP server

Build with `swift build -c release --package-path explainer`. Register the absolute path to `explainer/.build/release/explainer-tool-mcp` as a stdio command in your MCP client. The server speaks newline-delimited JSON-RPC. Give each call the absolute project folder in `project` and, except for list, a `name` of up to 80 letters, digits, hyphens or underscores beginning with a letter or digit.

| MCP tool | CLI command | Inputs and result |
| --- | --- | --- |
| `explainer_create` | `create` | Optional duration and transparent flag. Creates a starter draft. |
| `explainer_write` | `write` | Relative path and either text or base64. Writes a draft file, including nested assets. |
| `explainer_read` | `read` | Optional version and path. Omit path to list files. |
| `explainer_list` | `list` | Lists names and saved version numbers. |
| `explainer_preview` | `preview` | Optional times array of 1–12 seconds values. Returns PNG images directly over MCP. Defaults to first, middle and last. |
| `explainer_render` | `render` | Saves source and video and returns the media path. |

Preview and render accept optional `width`, `height`, `fps`, `duration`, `transparent` and `version`. Inspect the preview before rendering. To revise an older version, read its files and write the desired ones to the draft.

## Verify

```sh
swift test --package-path explainer
swift build --package-path cliptool --product clip-tool
python3 explainer/Tests/Integration/workflow.py
```

The integration test uses a disposable project. It exercises both executables and then calls Clip Tool to add an opaque clip.
