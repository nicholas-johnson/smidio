# Project files

A Clip Tool project is a folder. `ProjectStore` is the only writer. Paths stored in the timeline are relative to that folder and begin with `media/`.

## Layout

```
Project/
  project.json
  timelines/
    Main.json
    Shorts.json
  media/
    interview.mp4
    title.png
  exports/
    youtube.mp4
  screenshots/
    00-00-01-15.jpg
```

`media/` is created with the project. `exports/` appears on the first render. `screenshots/` appears on the first capture. Import copies a file into `media/` and adds `-2`, `-3`, and so on when the name is taken. Import does not place the file on a timeline. The app's Import button copies and then adds.

## project.json

```json
{
  "version": 1,
  "active": "Main",
  "timelines": ["Main", "Shorts"]
}
```

`version` is 1. `timelines` is the file list: each name is `timelines/<name>.json`. `active` is which of those the app and the commands edit. Names are letters, numbers, spaces, hyphens, and underscores, at most 80 characters, compared without case. A project keeps at least one timeline.

A folder with `timeline.json` and no `project.json` still opens. That file is the single timeline. The next save writes the layout above and deletes `timeline.json`.

## Timeline JSON

`timelines/Main.json`:

```json
{
  "version": 1,
  "name": "Main",
  "preset": "youtube",
  "layout": "single",
  "splitStart": 0,
  "splitTransition": 0.4,
  "video": [
    { "id": "c1", "media": "media/interview.mp4", "in": 1.5, "out": 8 }
  ],
  "split": [],
  "overlay": [
    {
      "id": "o1",
      "media": "media/title.png",
      "start": 0,
      "duration": 5,
      "x": 0.68,
      "y": 0.04,
      "width": 0.28,
      "height": 0.22,
      "lane": 0
    }
  ],
  "audio": [],
  "overlayLanes": 1
}
```

`preset` is `youtube`, `shorts`, or `tiktok`. `layout` is `single` or `split`. Omitted `layout` means `single`.

`splitStart` is the timeline time, in seconds, where the split lane begins. Omitted means 0. `splitTransition` is how long the second pane takes to slide in, and to slide out. Omitted means 0.4. The value is clamped to 0...3. Zero is a cut.

Omitted `overlayLanes` means 1, and the value grows to fit the highest lane in use. Lanes are clamped to 0...7.

Clip ids are `c1`, `c2` for picture clips, `o1` for overlays, and `a1` for detached audio. The next id is the smallest unused number for that prefix.

### Picture clips

`video` and `split` hold the same object.

| Field | Meaning |
| --- | --- |
| `id` | Stable id. |
| `media` | Path under the project, such as `media/interview.mp4`. |
| `in`, `out` | Source range, in seconds. The clip length is the whole frames from `in` to `out`. |
| `attached` | Present and `false` after the clip's sound has been detached. Omitted means the sound still plays with the picture. |

Picture clips have no `start`. Their timeline position is the sum of the lengths before them on that track. The video lane starts at 0. The split lane starts at `splitStart`.

An image on a picture track is a still. Its `in` and `out` are a duration on the timeline, not a range inside the file. The default length is 5 seconds.

### Audio clips

```json
{ "id": "a1", "media": "media/interview.mp4", "in": 1.5, "out": 8, "start": 0 }
```

`start` is the timeline time where the clip begins. `in` and `out` are the source range. These clips are created by detach. Adding straight onto the audio lane is rejected.

### Overlay clips

`x`, `y`, `width`, and `height` are fractions of the frame, from 0 to 1. The origin is the top left. The rectangle is kept inside the frame, and each side is at least 0.02. `start` and `duration` are timeline seconds. `lane` is the overlay track. Movies also store `sourceIn` in source seconds and `sound` with mute and gain settings. The defaults are zero source offset and muted playback. Images keep the original layout.

## Command JSON

`clip-tool` and the MCP tools print one JSON object. Edit commands include the timeline they just saved.

```json
{
  "ok": true,
  "active": "Main",
  "layout": "single",
  "orientation": "landscape",
  "duration": 6.5,
  "splitStart": 0,
  "splitTransition": 0.4,
  "timelines": [
    { "name": "Main", "preset": "youtube", "layout": "single", "orientation": "landscape", "duration": 6.5 }
  ],
  "timeline": {},
  "spans": [
    { "id": "c1", "track": "video", "start": 0, "end": 6.5, "lane": 0 }
  ]
}
```

`timeline` is the timeline file. `spans` is where each clip sits after magnetic packing. `createdIDs` appears when a command made clips. `media` is the path import stored. `output` is the rendered file, relative to the project when it lives inside it.

A failure is `{"ok": false, "error": "..."}`. The command exits 1. The MCP tool returns that text with `isError: true`.

Transcript and screenshot commands use their own objects. Both still set `"ok": true`. See [Editing](editing.md).
