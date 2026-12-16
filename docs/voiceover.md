# Voiceovers

Build from the repository root on macOS. Use an existing Clip Tool project in place of `./MyCut`.

```sh
swift build --package-path cliptool
export PATH="$PWD/cliptool/.build/debug:$PATH"
clip-tool-voiceover voices
clip-tool-voiceover generate --project ./MyCut --text "Welcome to the workshop."
```

The default provider uses the Mac's local system voice. Pick a name from the `native` list with `--voice`. For longer scripts, replace `--text` with `--file script.txt` for a UTF-8 file or `--file -` for stdin.

Each successful call returns JSON with the project-relative `media` path, duration in seconds, speed, provider and voice. The first take is usually `media/voiceover.wav`. Later takes get numbered filenames. Generation leaves the timeline alone.

## Listen and place

Use the returned path for both commands. This example places the first take two seconds into the active timeline.

```sh
afplay ./MyCut/media/voiceover.wav
clip-tool clips add --project ./MyCut --track audio --media media/voiceover.wav --start 2
```

## OpenAI

Set `OPENAI_API_KEY` in the calling process's environment. Selecting `openai` sends the script and delivery instructions to OpenAI and can incur charges.

```sh
clip-tool-voiceover generate --project ./MyCut --provider openai \
  --voice marin --instructions "Read slowly, with a warm, conversational tone." \
  --text "Welcome to the workshop."
```

The [Realtime API](https://developers.openai.com/api/docs/guides/realtime-conversations) uses `gpt-realtime-2.1-mini` with `marin` by default. The model is instructed to narrate verbatim but can change words. Review the take before placing it. Split longer scripts into short sections if a response is incomplete. [Disclose to listeners that the voice is AI-generated](https://developers.openai.com/api/docs/guides/text-to-speech).

## Delivery and speed

Use instructions for performance and a numeric multiplier for playback speed.

```sh
clip-tool-voiceover generate --project ./MyCut --provider openai --voice marin \
  --instructions "Dry, irreverent, slightly condescending. Deadpan delivery." \
  --speed 1.5 --file script.txt
clip-tool-voiceover retime --project ./MyCut --input ./MyCut/media/voiceover.wav --speed 1.5
```

These commands are alternatives. Use `retime` on a saved original to avoid another speech request. It writes a new take and leaves the original intact. Speed is relative to the input, so applying 1.5 twice gives 2.25 times the original speed.

Both providers support 0.5 through 2.0. The default of 1 needs no extra software. Other speeds use FFmpeg’s pitch-preserving atempo filter locally. Install FFmpeg on PATH or in a standard Homebrew bin directory. Use the returned WAV duration for placement.

## MCP

Start `clip-tool-voiceover mcp` over stdio. Call `voiceover_generate` with a project path and script. The optional string arguments are `provider`, `voice` and `instructions`. Pass an optional numeric `speed` such as `1.5`. File and stdin input are CLI-only.

```json
{"project":"/path/to/MyCut","text":"Welcome to the workshop.","provider":"native"}
```

Pass the returned `media` path to Clip Tool's `clips_add` with `track` set to `audio` and `start` in seconds.
