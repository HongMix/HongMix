# builds the Encoder Test of the app for the command line: encoder-test.sh <folder with Sources> <output>
cd "$1" || exit 1; O=$(mktemp -d)
cc -O2 -Wall -c Sources/Core/mc_enctest.c -o "$O/e.o" && cp tests/encoder_test_cli.swift "$O/main.swift" && swiftc -O -swift-version 5 -import-objc-header Sources/Core/mc_enctest.h Sources/App/Engine/EncoderTest.swift Sources/App/Engine/EncodeLoad.swift "$O/main.swift" "$O/e.o" -o "$2" -framework VideoToolbox -framework CoreVideo -framework CoreMedia -framework CoreFoundation && echo "encoder-test built"
