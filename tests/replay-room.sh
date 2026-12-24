# replay-room.sh <source folder> <program>
cd "$1" && cc -O1 -I Sources/Core tests/replay_room_test.c -o "$2" $(pkg-config --cflags --libs libavcodec libswscale libavutil) -framework CoreVideo -framework CoreMedia -framework VideoToolbox -framework CoreFoundation -lpthread && "$2"
