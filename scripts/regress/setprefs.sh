#!/bin/bash
# Clean test prefs for the regression run. This DELETES the main app's defaults domain:
# back up both domains (main + Backstage) and Application Support first, restore byte-for-byte afterwards.
if [ "$HONGMIX_PREFS_BACKED_UP" != "1" ]; then echo "back up the operator's settings first, then HONGMIX_PREFS_BACKED_UP=1 $0" >&2; exit 1; fi
D=${HONGMIX_BUNDLE:-com.hongseunghoon.HongMix}   # QC copy: its own domain (operator settings untouched)
LANGV=${1:-ko}
defaults delete $D >/dev/null 2>&1
defaults write $D apiEnabled -bool true
defaults write $D apiAccessMode -string local
defaults write $D appLanguage -string $LANGV
defaults write $D AppleLanguages -array $LANGV
defaults write $D stressSilent -bool true
defaults write $D backstageEnabled -bool false
defaults write $D migratedFromBraceletStudio -bool true
defaults write $D migratedLegacyDefaults -bool true
defaults write $D focusInfoShown -bool true
defaults write $D focusAutoOn -bool false
defaults write $D startupCheckShow -bool false
defaults write $D hyperdeckEnabled -bool false
defaults write $D videohubEnabled -bool false
defaults write $D remoteGuestsEnabled -bool false
defaults write $D lastLaunchTime -float $(date +%s)
