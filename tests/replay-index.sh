# replay-index.sh <source folder> <program> [older mc_replay.c to compare with: it must fail]
# Tiny chunks for the borders (also with the address checker), then 6 h of 9 streams as shipped (about a minute or two).
cd "$1" || exit 2
OLD=""; TINY="-DRP_CHUNK_BITS=4 -DRP_DIR_BITS=8"
[ -n "$3" ] && OLD="-DRP_OLD -DRP_SRC=\"$3\""
LIBS="$(pkg-config --cflags --libs libavcodec libswscale libavutil) -framework CoreVideo -framework CoreMedia -framework VideoToolbox -framework CoreFoundation -lpthread"
r=0
cc -std=gnu11 -O1 -g -fsanitize=address,undefined $TINY $OLD -I Sources/Core tests/replay_index_test.c -o "$2-tiny" $LIBS && "$2-tiny" || r=1
cc -std=gnu11 -O2 $OLD -I Sources/Core tests/replay_index_test.c -o "$2" $LIBS && "$2" || r=1
exit $r
