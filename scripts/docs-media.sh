#!/bin/zsh
# Makes the pictures of docs/images from the app itself: built-in samples only, Simulated mode, so no tracker is sent.
# The app records its own window (macOS 14.4 or later, no Screen Recording permission); leave the Mac alone while it runs.
#
#   scripts/docs-media.sh            all of them
#   scripts/docs-media.sh hero fold  some of them
set -euo pipefail
cd "${0:A:h}/.."

swift build
app="$(swift build --show-bin-path)/CcinnOpenRTB"
out=docs/images
mkdir -p "$out"
wanted=("$@")

# media <name> <file> <arguments…>
media() {
  local name=$1 file=$2
  shift 2
  (( ${#wanted} == 0 || ${wanted[(Ie)$name]} )) || return 0
  "$app" -appearance Dark -adExplanation.hintDismissed YES "$@" --no-update-check --record "$out/$file"
}
window() { media "$@" --record-area window }
device() { media "$@" --network off --record-window 1300x900 }

# The window: click to the store and back, with every request as it happens.
window hero hero.gif --sample ortb26-app-install --network bottom --record-window 1440x900 --record-width 960 --record-seconds 12 \
  --record-steps "wait 3; tap 201,760; wait 4; back; wait 2"

# The device.
device skip video.gif --sample ortb26-vast30-skippable --record-width 280 --record-seconds 13 \
  --record-steps "wait 5.6; tap 340,90; wait 2; tap 200,430; wait 2.2; back; wait 1.2"
device store store.gif --sample ortb26-app-install --device galaxy-s24 --record-width 280 --record-seconds 10 \
  --record-steps "wait 2; tap 180,690; wait 4; back; wait 1.5"
device feed feed.gif --sample ortb26-native12-eventtrackers --record-width 280 --record-seconds 9 \
  --record-steps "wait 1.5; scroll 420; wait 1.2; scroll -420; wait 1; tap 200,431; wait 2; back"
device rotate rotate.gif --sample ortb26-mraid-interstitial --device galaxy-s24 --record-width 400 --record-background black --record-seconds 8 \
  --record-steps "wait 1.8; rotate; wait 2; rotate; wait 1.5"
device fold fold.gif --sample ortb26-native12-eventtrackers --device galaxy-z-fold --folded --record-width 400 --record-background black \
  --record-seconds 8 --record-steps "wait 2; fold; wait 2.2; scroll 160; wait 1; fold; wait 1.5"
device reward reward.mp4 --sample ortb26-vast30-skippable --placement rewarded --record-seconds 24 \
  --record-steps "wait 6.5; tap 377,87; wait 1.5; tap 268,490; wait 12.7; tap 377,87; wait 1.5"

# The window, still.
window explain explain.png --sample ortb26-vast30-skippable --placement rewarded --network off --record-window 1440x900 --record-seconds 3 \
  --record-steps "wait 1; press 331,75"
window timeline timeline.png --sample ortb26-vast30-skippable --network off --record-window 1440x900 --record-seconds 1 \
  --record-steps "wait 6; press 1234,73; wait 1"
window network network.png --sample ortb26-vast30-wrapper-chain --network bottom --record-window 1440x900 --record-seconds 8
window ctv ctv.png --sample ortb26-vast41-ctv-pod --device apple-tv-4k --network off --record-window 1440x900 --record-seconds 5
window light light.png --sample ortb26-native12-eventtrackers --network right -appearance Light --record-window 1440x900 --record-seconds 3
