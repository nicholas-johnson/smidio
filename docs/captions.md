# CSS captions

`clip-captions-tool` reads the active timeline and writes a silent ProRes 4444 movie with transparency. The agent places it with the same Clip Tool commands as any other movie overlay. Clip Tool has no caption settings or render checks.

## Try a short example

From the repository root, run these commands on macOS 15 or later in a logged-in desktop session.

```sh
swift build --package-path cliptool
export PATH="$PWD/cliptool/.build/debug:$PATH"
python3 cliptool/Examples/captions.py
```

The optional example requires Python 3 and ffmpeg. It creates separate YouTube and Shorts projects in a temporary directory, prints their paths and exports both. It uses silent footage with hand-timed words so it needs no speech permission or model download. The Swift tools themselves use WebKit and AVFoundation.

## Caption an existing cut

Run the following commands from a project folder, or pass `--project PATH` to each command.

```sh
clip-captions-tool configure --mode phrase --max-words 6 --pause 0.4
clip-captions-tool preview --at 1.2
clip-captions-tool preview --from 0 --to 2 --transparent
clip-captions-tool render
```

Use times inside the current cut. Preview and render pick up the current stylesheet. A single frame yields a PNG. A range yields a silent MOV with an exclusive end time. Omit the range to preview up to three seconds from the start. Both show the current cut unless you specify `--transparent`. Previews live in `captions/previews/` and never replace the full movie or edit the saved cut.

The full render returns a project-relative `media` path and a `replace` field. Inspect the result before editing the timeline. For a first render, use the returned path in place of the example below.

```sh
clip-tool clips add --track overlay --media media/overlays/EXAMPLE.mov --start 0
clip-captions-tool status
clip-tool export
```

If `replace` names an existing overlay, note its lane and rectangle, remove it with `clip-tool clips remove o1` using its actual ID, and add the new movie on that lane with `--lane`. Reapply any custom rectangle with `clips place`. Choose a lane above any graphics that should sit behind the text. Old movies remain available for recovery. Keep only one generated caption overlay per timeline.

**Before exporting**, the agent should verify that status is `current` and `placed` is true. A current movie can still be unplaced. A missing or stale movie needs a fresh explicit render. A shifted or trimmed overlay needs its placement restored. Use the same output dimensions as the active timeline. Direct Clip Tool export applies ordinary media rules regardless of caption status.

## Transcript editing

The first configure, preview, render or transcribe operation recognises missing audible recordings. Native speech recognition may ask for permission. Pass `--engine whisper --model base` to use Whisper, or specify `--language en`. A silent video with no audio track is skipped. Use `transcribe --force` only to deliberately replace saved words for the audible sources, including corrections.

```sh
clip-captions-tool words --media media/interview.mov
clip-captions-tool words --media media/interview.mov --action insert --text Hello --start 1 --end 1.4
clip-captions-tool words --media media/interview.mov --action update --id WORD_ID --text Hi --end 1.3
clip-captions-tool words --media media/interview.mov --action delete --id WORD_ID
```

Times here are **source seconds**. List words to find the ID. Inserting into an untranscribed file starts a manual transcript. Each media path has one JSON file under `transcripts/`, shared by every cut. If you replace a recording at the same path, explicitly transcribe it again. Corrected words follow the audible clips on the next render. Detached sound follows its audio lane. Muted overlays contribute no words.

## Styles and timing

Edit `captions/styles/default.css` or duplicate it and run `clip-captions-tool configure --style interview.css`. The name is relative to that directory. Put local fonts and images under `captions/styles/assets/`. The page restricts network access. Keep rules in the selected CSS file so changes are detected. The tool checks the selected CSS and shared assets, grouping, words, audible placements, duration, dimensions and frame rate. Settings and render records live in `captions/` keyed by timeline name.

The default `phrase` mode breaks on sentence punctuation, pauses above the configured seconds, clip boundaries or the word limit. `fixed` ignores punctuation. For one word at a time set `--max-words 1`.

The generated page contains `.captions > .caption[data-source][data-clip] > .word`. Each simultaneous source has its own element. The default style stacks them near the bottom. Source is the project media path and clip is the timeline clip ID. Each word has one of `.upcoming`, `.active` or `.spoken`.

```css
.caption[data-source="media/interview.mov"] .active {
  color: #92ffce;
  animation: lift var(--word-duration) ease-out;
}
@keyframes lift {
  from { transform: translateY(.1em); }
  to { transform: translateY(0); }
}
```

Word elements expose zero-based `--word-index`, timeline time `--word-start`, `--word-duration`, and inherited `--caption-duration` and `--word-count`. Time values include the seconds unit. Animations follow video time, including a seek into the middle of a phrase.

## MCP

Register the absolute path to `clip-captions-tool` with the single argument `mcp` as a separate stdio server alongside `clip-tool-mcp`. Its tools are `captions_configure`, `captions_transcribe`, `captions_words`, `captions_preview`, `captions_render` and `captions_status`. Supply `project` as the project folder and use CLI option names without leading dashes, including `max-words`. Flags are booleans. Frame previews include the PNG inline. Movies return local paths. Use the ordinary Clip Tool MCP operations to place and export the result.
