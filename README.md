<p align="center"><img src="docs/icon.png" width="128" alt=""></p>

<h1 align="center">TrashBin</h1>

<p align="center">See what's filling your Mac, and clear the safe stuff.</p>

![The Overview screen: free space, a bar split by category, and how much is safe to clear](docs/overview.png)

TrashBin is a Mac app you open when you need space. It measures the whole disk in seconds, shows where the space went, and helps you take some back. It doesn't run in the background, and nothing leaves your Mac.

## What it does

- **Overview** splits the disk into apps, developer files, app data, documents, media, caches and macOS, and shows what changed since an earlier scan.
- **Explore** draws every folder as a block sized by the space it takes. Click to go deeper.
- **Clean up** finds caches, logs, build files and old installers, and explains each one.
- **Large files** lists everything over 100 MB, with the date you last opened it.

![The Explore screen: folders drawn as blocks sized by the space they take](docs/explore.png)

## How it stays safe

- Clean up only touches [a fixed list of locations](Sources/TrashBinCore/Cleanup.swift). Each path is checked again right before it moves, and links that lead elsewhere are refused.
- You see the exact items and the total before anything happens.
- Items go to the Trash, so you can put them back. Only emptying the Trash is permanent.
- Caches of apps that are open are locked until you quit them.
- Items that need judgement, like old installers, are never selected for you.
- It never asks for your password and never touches system files.

![The Clean up screen: groups marked safe to clear or review first](docs/clean-up.png)

## Install

You need macOS 26 or later.

1. Download the `.dmg` from the [latest release](https://github.com/MattModeCode/TrashBin/releases/latest) and drag TrashBin to Applications.
2. Open it. macOS will say it can't check the app, because TrashBin isn't signed with a paid Apple developer certificate.
3. Go to **System Settings > Privacy & Security**, scroll down, and choose **Open Anyway**.
4. Click **Turn on Full Disk Access** in TrashBin and switch it on in the list that opens. The scan starts by itself. Without it, some folders can't be measured.

After an update, macOS can show the switch as on but ignore it, because the new version has a new signature. Select TrashBin in that list, click **−**, open TrashBin again and switch it back on.

If you'd rather not trust a download, build it yourself.

## Build it yourself

With Xcode 26 or later:

```bash
git clone https://github.com/MattModeCode/TrashBin.git
cd TrashBin
scripts/build.sh
open dist
```

`swift test` runs the tests. They only use throwaway folders. To try cleanup without touching your own files, make a pretend disk:

```bash
scripts/demo-home.sh /tmp/demo
TRASHBIN_DEMO_ROOT=/tmp/demo dist/TrashBin.app/Contents/MacOS/TrashBin
```

## Good to know

- **Space may not come back right away.** Time Machine keeps local snapshots for about a day, and deleted files stay in them until macOS removes them. TrashBin tells you when that happens.
- **Some sizes can add up to more than the disk.** Copies made on an APFS disk share the same space, but each one is counted in full.

## Licence

[MIT](LICENSE)
