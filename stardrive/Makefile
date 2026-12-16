APP = StarDrive.app/Contents
BIN = $(APP)/MacOS/StarDrive
RES = $(APP)/Resources
all: demo.m column.s flight.h titles.h copper.h story.h joy.wav pilots.png Info.plist
	mkdir -p $(APP)/MacOS $(RES)
	clang -arch arm64 -O3 -fobjc-arc -framework Cocoa -framework AVFoundation demo.m column.s -o $(BIN)
	cp Info.plist $(APP)
	cp joy.wav $(RES)
	ffmpeg -loglevel error -y -i pilots.png -vf scale=960:480:flags=area -pix_fmt bgr0 -f rawvideo $(RES)/pilots.raw
	codesign --force --sign - StarDrive.app

joy.wav: score.py
	python3 score.py

movie: all
	$(BIN) --frames 3200 | ffmpeg -loglevel error -f rawvideo -pixel_format bgr0 -video_size 544x306 -framerate 50 -i - -i joy.wav -vf scale=1088:612:flags=neighbor -pix_fmt yuv420p -preset veryfast -crf 15 -af volume=-5dB -c:a aac -b:a 160k -movflags +faststart -y StarDrive.mp4
	ffmpeg -loglevel error -ss 32 -i StarDrive.mp4 -frames:v 1 -y preview.png
