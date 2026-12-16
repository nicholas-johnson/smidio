# StarDrive — The Last Gate

Run StarDrive.app on Apple Silicon. F toggles fullscreen, click the speaker or press M to toggle sound,
Esc exits. The 64-second sequence loops on the soundtrack clock.

Build with make (Apple command line tools, Python 3 with NumPy and FFmpeg).
Use make movie for the 50 fps video. The movie and app share the same
480×270 framebuffer, ARM64 text column blitter and triangle rasterizer.
The two comms portraits in pilots.png were generated with OpenAI image generation.

Music is a synthesized stereo adaptation of the Joy theme from the finale
of Ludwig van Beethoven's Symphony No. 9, Op. 125 (Schott, Mainz, 1826).
score.py renders the arrangement from notes and oscillators.

The pilot cut-ins and warp tunnel open the 480×270 playfield into a
544×306 software overscan buffer. copper.h controls per-line borders,
palette gradients and one-bit sprite overlays. These simulate Amiga
effects on Apple Silicon. scenes.png previews the twelve shots.
