#!/bin/bash
# Builds the OBS-like NDI test sender (needs NDI SDK for Apple 6.4+). Output: build/ndi_obs_sender
set -e
cd "$(dirname "$0")/../.."
SDK="${NDI_SDK:-/Library/NDI SDK for Apple}"
mkdir -p build
cc -std=gnu11 -O2 -Wall -I"$SDK/include" tests/ndi_obs_sender/ndi_obs_sender.c \
   -L"$SDK/lib/macOS" -lndi -Wl,-rpath,"$SDK/lib/macOS" -lpthread -o build/ndi_obs_sender
echo "built build/ndi_obs_sender"
