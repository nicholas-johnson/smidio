# Editing

`TimelineEditor.apply` is the edit. The app, `clip-tool`, and `clip-tool-mcp` all call it, then `ProjectStore` writes the folder. Times snap to whole frames at the timeline's frame rate before they are stored.

## Presets

| Preset | Frame | Fit |
| --- | --- | --- |
| `youtube` | 1920×1080 landscape | Letterbox. The whole source stays visible. |
| `shorts` | 1080×1920 portrait | Fill. The source covers the frame and the overflow is cropped. |
| `tiktok` | 1080×1920 portrait | Fill, same as Shorts. |

Every preset is 30 fps. Video is encoded around 8 Mbps and audio around 192 kbps. `orientation` on command output is `landscape` or `portrait` from that frame size.

`setPreset` stores the new preset and snaps existing times onto its grid. Clip order and source ranges stay as they are.

## Layout

`single` shows the video lane full frame. `split` shows the video and split lanes together while the split lane has clips. Landscape frames sit side by side. Portrait frames are stacked. The video lane is the first pane.

Adding a clip to the split lane sets the layout to `split`. Setting the layout back to `single` hides the second pane and leaves its clips in the file.

The split lane is packed from `splitStart`, in timeline seconds. The default is 0. `splitTransition` is how long the second pane takes to arrive, and to leave. The default is 0.4 seconds. The maximum is 3. Zero cuts instead of sliding.

The entrance is skipped when the split begins at the start of the timeline. The exit is skipped when the split runs through the end. A lane shorter than both slides meets in the middle. Progress 0 is one full frame. Progress 1 is the settled split, half the frame each. In between, the second pane pushes in from the right, or from the bottom in a portrait preset, and the first pane gives up that space. The curve is smoothstep. The frame is black before a late split lane, and anywhere else no picture is playing.

`Edit.setSplit` stores `splitStart`, `splitTransition`, or both. `layout split --start 12 --transition 0.4` sets them with the layout (MCP `start` and `transition` on `layout_set`). A value that is left out stays as it is. The layout and the timing are saved together, so a bad value changes nothing. The command prints both values.

In the app, Split Screen starts an empty split lane at the playhead and sends the next import to it. A lane that already has clips keeps its start. The Split in handle at the front of the lane drags the start, and snaps to the playhead and to cuts on the video lane. The ramp on each end of the lane is the slide, and its grip drags `splitTransition`. Clip > Start Split Screen at Playhead moves the start to the playhead.

## Time

JSON stores seconds. `Timebase` rounds a second to the nearest frame, then writes the frame back as seconds with microsecond precision. A 30 fps project snaps 1.016 seconds to frame 30, which is 1.0.

Two clocks show up in transcripts and in edit arguments:

| Name | Clock | Pass it to |
| --- | --- | --- |
| `start`, `end`, `at` | Timeline seconds | `clips split --at`, and `clips shift --start` for audio and overlays |
| `in`, `out` | Seconds inside the media file | `clips add` and `clips trim` |
| `timecode` | `HH:MM:SS:FF` | Reading. This is the frame `start` snaps to. |

Picture clips do not take a timeline start. Their start is derived. To move one earlier, trim or reorder. To move its sound, detach first.

The timeline duration is the latest end among the video track, the split track when the layout is split, detached audio, and overlays.

## Tracks

### Video and split

Clips are an ordered list. Each clip's timeline start is the sum of the lengths before it, and the length is `out - in` in frames. The video lane starts at time 0. The split lane starts at `splitStart`. Reorder changes that sum. Removing a clip closes the gap.

`clips add` inserts at `--index`. Omit it to append. A video uses the whole file when `--in` and `--out` are omitted. `--duration` sets the length from `--in` (or from 0). The out point is pulled back to the last whole frame that fits in the file.

`clips split --at` cuts a picture clip at a timeline time. The time has to fall strictly inside the clip. The left piece keeps the id. The right piece is a new `c` id. Both keep the attached flag, so a detached clip stays detached across the cut.

`clips reorder` moves a picture clip to an index on its own track. Overlays and audio are rejected.

### Overlay

Overlays are images or movies with their own start, duration, lane, and rectangle. They can overlap in time when they sit on different lanes. On one lane, a new clip whose time overlaps an existing clip is placed on a free lane. When every lane overlaps, a lane is added, up to 8. Pass `--lane` (MCP `lane`, or `index` when `lane` is omitted) to choose one. A lane past the current count is created, still capped at 8.

The default rectangle keeps the image aspect and sits in the top right, about 28% of the frame wide, with a small margin. Each lane above 0 steps that box down, then left if it would leave the frame.

`clips place` sets `x`, `y`, `width`, and `height` in 0...1, top left. The box is clamped inside the frame. `clips shift` sets `start`, and can set `duration` and `lane`. Image overlays require `--duration` for trimming. Movie overlays also accept `--in` and `--out`. Movies fill the overlay rectangle and start muted. Use `clips sound o1 --unmute` to include audio. Movie overlay audio moves with the picture.

`overlays add` appends an empty lane. `overlays remove` deletes an empty lane and shifts higher lanes down. The last lane stays. A lane that still holds clips has to be cleared first.

### Audio

Detach copies the picture clip's source range onto an audio clip that starts where the picture starts, marks the picture `attached: false`, and gives the sound a new `a` id. The picture stays in its track and plays silent. Detach requires a video file with an audio track, and it refuses a clip that is already detached.

After that, `clips shift` moves the audio clip's `start`. `clips trim` changes its source range. Trimming the in point shifts `start` by the same amount, so the sound that remains stays where it was on the timeline. Removing the audio clip silences that stretch. The picture does not pick the sound back up.

## Transcripts

`TranscriptService` sends each media file through Apple Speech, then `Transcripts` places the words onto the clips that play that file. Pass `--engine whisper` to use Whisper instead.

- Omit the clip and the media path to transcribe every file that plays sound.
- `--clip` limits placement to that picture clip, or to that audio clip. A detached picture places words on the audio clips that overlap its source range.
- `--media` transcribes one project file. When nothing on the timeline plays it, `start` and `end` stay in file seconds and `clip` is omitted.
- Pass a clip or a media path, not both.
- Silent videos are skipped. An image, including an overlay, has nothing to transcribe.
- `--engine` is `native` or `whisper`. The default is `native` (Apple Speech on this Mac). The first native call asks for Speech Recognition permission.
- `--model` applies to `whisper`: `tiny`, `base`, `small`, or a full `openai_whisper-*` name. `base` and `openai_whisper-base` are the same model. The default is `base`.
- `--language` is a language code such as `en`. Native uses the Mac language when this is omitted. Whisper detects the language.

Each word object:

| Field | Meaning |
| --- | --- |
| `text` | The word. |
| `start`, `end` | Timeline seconds when `clip` is set. File seconds when it is not. |
| `in`, `out` | Source seconds. These match `clips trim` and `clips add`. |
| `timecode`, `endTimecode` | `HH:MM:SS:FF` for `start` and `end`. |
| `clip`, `track` | The clip the word landed on. Omitted for a file that is not on the timeline. |
| `confidence` | 0...1. |
| `media` | Project path. |

`utterances` group words into phrases. A gap of more than 0.35 seconds, or a change of clip, starts a new phrase. The phrase has the same time fields and a joined `text`.

Word times are then pulled to the nearest speech onset and offset within about 0.4 seconds. Continuous speech with no silence nearby keeps the recognizer's time. The recognizer sees an m4a extract, so the video file stays closed.

## Screenshots

`Screenshots.capture` builds the same composition as playback and export, then writes a JPEG per time into `screenshots/`. The file name is the timecode with colons turned into hyphens, such as `00-00-01-15.jpg`. Frames are at most 960 pixels on a side. Stills are drawn on top of the video frame, so overlays and still picture clips appear.

Choose times with one of:

- `--times` (MCP `times`): those timeline seconds, at most 12. Duplicates that land on the same frame collapse.
- `--at`: one timeline second.
- `--count`: spread that many frames across the range. The default is 4 and the cap is 8. Explicit times win over the count.

`--clip` limits the range to that clip. A time outside the range is an error. The JSON lists `time`, `timecode`, `file`, `path`, and the picture clips visible at that instant. The MCP tool returns the JPEG bytes after the JSON, in the same order as `frames`.

## Export

`Exporter.export` renders the active timeline to H.264 in an mp4. The default path is `exports/<preset>.mp4`, and an existing file there is replaced. `--preset` renders as that frame without saving it onto the timeline. `--out` is an absolute path or a path relative to the project.

An empty timeline does not render. The app reveals the finished file in Finder.
