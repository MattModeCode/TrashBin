#!/bin/bash
# Makes a pretend disk with a made-up home folder, for screenshots and for testing cleanup.
# The files are sparse: they claim a size but take no space.
#   scripts/demo-home.sh /path/to/new-folder
#   TRASHBIN_DEMO_ROOT=/path/to/new-folder dist/TrashBin.app/Contents/MacOS/TrashBin
set -euo pipefail
[[ -e "$1" ]] && { echo "$1 already exists" >&2; exit 1; }
python3 - "$1" <<'PY'
import os, sys
root = sys.argv[1]
def file(path, gb):
    full = os.path.join(root, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "wb") as f: f.truncate(int(gb * 10**9))
home = "Users/alex/"
apps = {"Xcode": 11.8, "Final Cut Pro": 6.4, "Logic Pro": 4.1, "Blender": 1.3, "Figma": 0.6, "Slack": 0.5, "Notion": 0.4, "Spotify": 0.4}
for name, gb in apps.items(): file(f"Applications/{name}.app/Contents/MacOS/{name}", gb)
for path, gb in {
    "Movies/Iceland trip/Drone day 1.mov": 24.6, "Movies/Iceland trip/Drone day 2.mov": 18.2, "Movies/Iceland trip/Interviews.mov": 9.7,
    "Movies/Iceland trip/Edit v3.mp4": 3.1, "Movies/Short film.fcpbundle/media.mov": 31.5, "Movies/Screen recordings/Demo.mov": 2.4,
    "Pictures/Photos Library.photoslibrary/originals/a.heic": 48.3, "Pictures/Raw/Portraits.dng": 6.8, "Pictures/Raw/Street.dng": 4.2,
    "Music/Samples/Drums.wav": 5.6, "Music/Samples/Strings.wav": 3.9,
    "Documents/Thesis/Dataset.csv": 7.4, "Documents/Thesis/Figures.zip": 1.2, "Documents/Archive 2024.zip": 9.1, "Documents/Clients/Assets.zip": 3.3,
    "Downloads/Ubuntu.iso": 5.8, "Downloads/Course videos.zip": 8.4, "Downloads/Blender.dmg": 0.4, "Downloads/Docker.dmg": 0.6, "Downloads/Audio driver.pkg": 0.3,
    "Projects/weather-app/node_modules/deps.bin": 1.9, "Projects/weather-app/assets.zip": 0.4, "Projects/robotics/models.bin": 4.6, "Projects/robotics/logs.bin": 0.9,
    ".ollama/models/llama.bin": 14.2, ".ollama/models/embed.bin": 1.1,
    ".cache/huggingface/hub.bin": 9.6, ".cache/whisper/large.bin": 3.1, ".cache/uv/archive.bin": 6.2, ".npm/_cacache/index.bin": 3.4,
    "Library/Developer/Xcode/DerivedData/WeatherApp-abc/build.bin": 8.7, "Library/Developer/Xcode/DerivedData/Notes-def/build.bin": 3.2,
    "Library/Developer/Xcode/iOS DeviceSupport/iPhone17,1/symbols.bin": 5.9, "Library/Developer/CoreSimulator/Devices/sim.bin": 12.4,
    "Library/Caches/com.example.Player/data.bin": 7.9, "Library/Caches/com.example.Sketchpad/data.bin": 1.6, "Library/Caches/Vivaldi/data.bin": 2.3,
    "Library/Caches/Homebrew/bottles.bin": 2.8, "Library/Application Support/Chatter/Cache/data.bin": 1.4,
    "Library/Application Support/Steam/games.bin": 21.7, "Library/Application Support/Logic/library.bin": 8.8, "Library/Messages/Attachments/all.bin": 6.1,
    "Library/Mail/V10/mail.bin": 3.7, "Library/Logs/DiagnosticReports/reports.bin": 0.2, ".Trash/Old backup.zip": 4.3, ".Trash/Untitled.mov": 1.8,
}.items(): file(home + path, gb)
file("private/var/db/system.bin", 9.4)
file("Library/Updates/update.bin", 3.6)
PY
echo "Made $1"
