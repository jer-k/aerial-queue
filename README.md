# Aerial Queue

Keep a week of Apple’s Aerial wallpapers on your Mac and download the next video as the queue advances. Choose how many videos to keep. macOS handles the shuffle, playback and lock screen transitions. Aerial Queue never writes to wallpaper preferences or the shuffle database.

Built with SwiftUI for **macOS Tahoe**. [Build and install](#build-and-install) from source.

## First use

1. In Wallpaper, use Shuffle All Aerials on all Spaces and displays, with the linked Automatic screen saver. This build recognizes Every 12 Hours and Continuously.
2. Open Aerial Queue. The count includes the current movie when downloadable. The built-in Tahoe Day costs no download slot. For a 12-hour schedule, choose **1 day** (2 videos) or **1 week** (14 videos, recommended). The suggestion follows the shuffle setting and leaves your saved count alone. Continuous shuffle offers fixed counts because the time between changes varies. Use the stepper for a custom number or right-click **Videos to keep** and choose **Keep All** for the full catalog.
3. If needed, choose **Download missing**. The app requests only missing movies from Apple's catalog. A failed download leaves the old selection in place.
4. Choose a **Removal method**. **Move to Trash** is the default and keeps files recoverable until removed in Finder. **Delete permanently** skips Trash and cannot be undone. Future shuffles may download those movies again. Changing the method alone leaves videos untouched.
5. Turn on **Maintain automatically** and confirm once. Aerial Queue fills the queue immediately, then removes every eligible downloaded Aerial outside it using the selected method. This includes videos already on the Mac. The same rule applies on future checks. If the queue is incomplete, cleanup waits. Changing the count or removal method turns automatic maintenance off. If an earlier version only had permission to remove past queue members, the app asks once for the expanded permission before resuming.
6. For a one-time cleanup in manual mode, use the button below the picker. The count, size and final action appear below the queue. Choose **Cancel** or press Escape to leave the videos in place. This button appears only in manual mode with a full queue and extras to remove.

Closing the window leaves a mountain icon in the menu bar. Quit there to stop. No login item or scheduled job is installed. Stopping midway leaves completed changes in place.

Trash still uses disk space. The app never empties Trash or removes files previously moved there. Sizes are decimal file sizes, and actual disk savings may differ.

## When the app checks

The app reads the current queue on launch. While running, it listens for changes to macOS’s shuffle database, its write-ahead log and the Wallpaper settings file. It waits three seconds for related writes to settle before checking. In manual mode this only updates the preview. In automatic mode it requests a video from Apple only when it is missing.

- **Every 12 Hours** schedules a backup check just after the next 12-hour boundary, based on the more recent of the active shuffle record and the last time you set the wallpaper. macOS can reuse an old record after you change intervals. This is an estimate. Only the verified active movie and native order determine the queue.
- **Continuously** has no fixed interval, so the backup check runs after 15 minutes without a refresh.
- An overdue timer runs after wake. A failed check retries after 15 seconds, then 2 minutes, 15 minutes and finally once an hour until recovery. Changes to the native shuffle can trigger an earlier check. The automatic maintenance prompt defers checks until dismissed. A fresh check dismisses any pending one-time cleanup confirmation.

Open the mountain menu to see the next scheduled check. Refresh updates the preview in manual mode and runs a sync in automatic mode.

## Limitations

The app reads undocumented local files in the user Library. It matches the movie open in WallpaperAerials with a single record in ShuffleOrder.db, checks the catalog and settings, then checks again before each removal. The file cache is in `~/Library/Application Support/com.apple.wallpaper/aerials/videos`. Existing nonempty regular files are counted by ID. Newly downloaded movies must match the expected byte count and have a playable video track. Downloads never overwrite existing files.

A macOS update, access denial, multiple active movies or a transition can prevent verification. If the app pauses, wait for a stable desktop and refresh. Near the end of a shuffle the next order is unknown. Cleanup waits for enough known entries. macOS can download movies independently, so the count is a target. Keep more videos or use Keep All before traveling offline. No service runs while the app is quit or the Mac is asleep.

## Build and install

Requires Swift 6 and Apple’s Command Line Tools. There are no external dependencies.

```sh
git clone https://github.com/jer-k/aerial-queue.git
cd aerial-queue
./test.sh
./build.sh
```

The tests cover timing, file notifications, permanent deletion and simulated Trash using only generated temporary files. The build produces a locally ad-hoc signed `.build/Aerial Queue.app` for this Mac. Copy the app to `~/Applications` and open it. If macOS asks for access to other apps’ data, Aerial Queue uses it to read the native wallpaper shuffle order.

The installed app also supports a command-line preview and optional downloads. There is no command-line cleanup action.

```sh
binary="$HOME/Applications/Aerial Queue.app/Contents/MacOS/aerial-queue"
"$binary" --self-test
"$binary" --count 14
"$binary" --count 14 --download
```
