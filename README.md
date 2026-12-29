# Aerial Queue

**Enjoy Apple's Aerial wallpapers without letting them fill up your disk.**

Aerial Queue is a small menu bar app for **macOS Tahoe** that keeps just the next few Aerial videos downloaded on your Mac. When macOS moves on to the next wallpaper, Aerial Queue downloads what's coming up and (if you want) clears out the ones you're done with.

## Why does this exist?

macOS can shuffle through Apple's Aerial wallpapers: slow, beautiful drone footage of cities, coastlines and landscapes that plays on your desktop and lock screen. Each video is a large download, and macOS keeps every one it has fetched. Over time that cache quietly grows to many gigabytes.

Aerial Queue gives you a simple rule: **keep the next _N_ videos, and nothing else.** For example, if your wallpaper changes every 12 hours, keeping 14 videos gives you a full week of Aerials ready to go, even offline, without hoarding the whole catalog.

## What it does (and doesn't do)

**It does:**

- Read the shuffle order macOS has already picked, so it knows which videos are coming up next.
- Download upcoming videos ahead of time, straight from Apple's own catalog.
- Optionally remove downloaded Aerials that aren't in your queue, either by moving them to the Trash or deleting them outright.
- Run from the menu bar and react when the wallpaper changes, even with the window closed.

**It doesn't:**

- Change your wallpaper, the shuffle order, or any wallpaper settings. macOS stays fully in charge of what plays and when.
- Install a background service. Launch at Login is optional and off by default. When you quit the app, it stops completely.
- Delete anything until you explicitly turn that on.

## Getting started

### 1. Set up your wallpaper

Open **System Settings → Wallpaper** and choose:

- **Shuffle All Aerials**, applied to all Spaces and all displays
- The matching **Automatic** screen saver
- A shuffle interval of **Every 12 Hours** or **Continuously** (these are the two the app currently understands)

If the app says **Aerials unavailable**, click **Open Wallpaper Settings**. Aerial Queue checks again a few seconds after you leave System Settings. You can also click **Check Again**.

### 2. Pick how many videos to keep

Open Aerial Queue and set **Videos to keep**.

- On a 12-hour shuffle, the app suggests **1 day** (2 videos) or **1 week** (14 videos, recommended).
- On a continuous shuffle there's no fixed timing, so you just pick a number.
- Use the stepper for a custom amount, or right-click **Videos to keep** and choose **Keep All** if you want the entire catalog.

The count includes the video that's playing right now. The built-in Tahoe Day wallpaper ships with macOS, so it doesn't use up a slot.

### 3. Download what's missing

If some upcoming videos aren't on your Mac yet, click **Download missing**. Only the missing ones are fetched. If a download fails, nothing else changes.

### 4. Choose how to clean up

Pick a **Removal method**:

- **Move to Trash** (default): safe and reversible until you empty the Trash yourself.
- **Delete permanently**: frees space immediately, but can't be undone.

Either way, macOS may download a removed video again later if it comes back around in the shuffle. Just changing this setting doesn't touch any files.

### 5. Choose manual or automatic

**Manual mode** (the default) only shows you what's going on. When your queue is full and there are extra videos on disk, a button appears to move or delete them once. You'll see the count and size first, and can cancel with **Cancel** or Escape.

**Maintain automatically** keeps things tidy for you. After you confirm, Aerial Queue fills the queue and then removes **every** downloaded Aerial outside of it, including ones that were already on your Mac before you installed the app. It repeats this each time the wallpaper moves on. A few safety rails:

- Cleanup waits until the queue is fully downloaded.
- Changing the video count or removal method turns automatic mode back off, so you always re-confirm.

## Using the menu bar

Close the window and Aerial Queue keeps running. By default it stays out of the Dock and the Command-Tab switcher. To reopen the dashboard, choose **Show Aerial Queue** from the menu bar or open the app again from Spotlight or Finder.

The mountain icon is outlined in manual mode and filled when automatic maintenance is on. A down arrow means a download is in progress. A warning triangle means something needs your attention.

Click the icon to see the current Aerial, queue, disk usage, and next check. You can refresh, download missing videos in manual mode, or turn automatic maintenance off. Turning it on opens the dashboard for confirmation.

Click the gear in the dashboard to change these settings.

- **Launch at Login** starts Aerial Queue quietly the next time you log in. If macOS asks for approval, click **Approve in Login Items**. This setting is independent of automatic maintenance.
- **Show in Menu Bar** lets you hide the icon. It temporarily returns for errors and pending confirmations. You can always reopen the app from Spotlight or Finder and use the gear to restore the icon or quit.
- **Show in Dock** adds Aerial Queue to the Dock and the Command-Tab switcher. You can change it independently of the menu bar icon.

## A note on disk space

- Files moved to the Trash **still take up space** until you empty it. Aerial Queue never empties the Trash for you.
- Sizes shown are decimal (1 GB = 1,000,000,000 bytes), so your actual savings may look a little different in Finder.

## How it decides when to check

You don't need to know any of this to use the app, but here's what happens behind the scenes:

- **On launch**, it reads the current queue.
- **While running**, it watches the files macOS uses to track the wallpaper shuffle. When they change, it waits a few seconds for things to settle, then checks again.
- **As a backup**, it also schedules its own checks: just after the next 12-hour change on a 12-hour shuffle, or after 15 minutes without any activity on a continuous shuffle.
- **After sleep**, any overdue check runs when your Mac wakes.
- **If a check fails**, it retries after 15 seconds, then 2 minutes, 15 minutes, and then hourly until it works.

In manual mode a check only updates what you see. In automatic mode it may also download or remove videos.

## Things to know

- **It relies on undocumented macOS files.** Apple doesn't provide an official way to read the Aerial shuffle order, so a future macOS update could break the app. If anything looks unexpected (an update, denied permissions, multiple Aerials playing, or a wallpaper mid-transition), Aerial Queue pauses rather than guessing. Wait for the desktop to settle and click **Refresh**.
- **It double-checks before removing anything.** Before each removal it confirms again which video is playing and where it sits in the shuffle.
- **Downloads are verified.** New videos must match the expected file size and contain a playable video, and existing files are never overwritten.
- **The count is a target, not a guarantee.** macOS can download Aerials on its own, and near the end of a shuffle the next order isn't known yet, so cleanup waits until it is.
- **It only works while it's running.** Nothing happens while the app is quit or your Mac is asleep. If you're about to go offline for a while, keep more videos or use **Keep All** first.

Videos live in `~/Library/Application Support/com.apple.wallpaper/aerials/videos` if you want to look for yourself.

## Install from source

There's no prebuilt download yet, so you'll build it yourself. You'll need **macOS Tahoe**, **Swift 6**, and Apple's **Command Line Tools**. There are no other dependencies.

```sh
git clone https://github.com/jer-k/aerial-queue.git
cd aerial-queue
./test.sh    # optional: run the tests
./build.sh   # builds .build/Aerial Queue.app
```

Copy `.build/Aerial Queue.app` into `~/Applications` and open it. The app is signed only for your own Mac. If macOS asks whether Aerial Queue can access data from other apps, allow it: that's how it reads the wallpaper shuffle order.

The tests only use temporary files they create themselves, so they never touch your real wallpapers.

## Command line (optional)

The app also includes a command-line tool for previewing your queue and downloading videos. It can't remove anything.

```sh
binary="$HOME/Applications/Aerial Queue.app/Contents/MacOS/aerial-queue"

"$binary" --count 14              # preview the next 14 videos
"$binary" --count 14 --download   # ...and download any that are missing
"$binary" --self-test             # run built-in checks
```

If you leave out `--count`, it uses the `AERIAL_COUNT` environment variable, or 14.
