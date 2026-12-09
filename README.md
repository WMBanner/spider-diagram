# Spider Diagram

Make spider diagrams (mind maps) quickly with the keyboard, then export them as pictures or as notes for Word, Google Docs or Markdown.

![An example spider diagram](examples/spider-diagram-tour.png)

## Download

| Your computer | Download | Then |
|---|---|---|
| **Windows** | [spider-diagram-windows.cmd](https://github.com/WMBanner/spider-diagram/releases/latest/download/spider-diagram-windows.cmd) | Double-click it. If Windows says "Windows protected your PC", click **More info → Run anyway**. |
| **Mac** | [spider-diagram-mac.zip](https://github.com/WMBanner/spider-diagram/releases/latest/download/spider-diagram-mac.zip) | Unzip it and double-click `spider-diagram-mac.command`. The first time, right-click it and choose **Open**. |
| **Linux** | [spider-diagram-linux](https://github.com/WMBanner/spider-diagram/releases/latest/download/spider-diagram-linux) | Make it runnable (`chmod +x spider-diagram-linux`) and run it. |
| **Chromebook, phone, tablet** (or any browser) | [wmbanner.github.io/spider-diagram](https://wmbanner.github.io/spider-diagram/) | Open it, then install it: **Install** in the app (or the browser's install button); on an iPhone or iPad, **Share → Add to Home Screen**. It works offline and always has the newest version. Saving works best in Chrome on a computer or Chromebook; elsewhere, Save downloads the diagram file. |

The Windows, Mac and Linux versions need **Python 3.8 or newer** ([python.org](https://www.python.org/downloads/); on Windows, tick "Add python.exe to PATH" while installing). They open the app in your web browser and give it proper Save / Open dialogs and a homepage of all your diagrams.

The app's homepage offers to **install** it, adding it to your Start menu (Windows), Applications and Launchpad (Mac) or apps menu (Linux), and making `.spider` files open with it. Installed copies **update themselves**: when a new version comes out, the app offers to update in one click.

All versions: [releases page](https://github.com/WMBanner/spider-diagram/releases).

### For advanced users: Android app

On Android, the web app above is the way to go. If you'd like more, there's also [spider-diagram-android.apk](https://github.com/WMBanner/spider-diagram/releases/latest/download/spider-diagram-android.apk): an app that gives your phone the same homepage of diagrams as the computer versions, from folders you choose (Syncthing, Nextcloud and rclone folders work), saves straight back to the file, and opens `.spider` files from other apps. To install it, open the download and allow your browser or file manager to install apps when Android asks. Like the computer versions, it **updates itself**: when a new version comes out, it offers to update, and Android asks you to confirm (the first time, it also asks you to allow Spider Diagram to install updates).

## What it can do

- <kbd>Tab</kbd> adds a branch, <kbd>Enter</kbd> adds a sibling, and you just type to fill them in
- Auto-tidy keeps everything neatly arranged, in rainbow colours that fade along each branch
- Pictures in bubbles, and notes with headings, lists, tables and pictures for anything longer
- Fold branches away, several main ideas in one file, and free-floating bubbles
- Links between any two bubbles, with labels, arrows, and dashed or dotted lines
- Export as a PNG picture, a Word document, Markdown or plain text
- Light and dark mode, and a step-by-step tutorial the first time you open it

## Privacy

Spider Diagram doesn't send anything unless you choose to. It asks once whether to send **system info and
errors**, **errors only**, or **nothing**, and you can change that any time from the version button in the
bottom-right corner (or the homepage). Your diagrams, notes, file names and anything you type are never sent.

Errors are also kept on your own computer, in the same place (Reports and error log…), and in a log file
next to the app's settings, so you can send them along with a bug report yourself.

## For developers

`index.html` is the whole app and `spider-diagram.py` is the launcher. Run `python3 spider-diagram.py` to try your changes (refresh the page to see edits to `index.html`).

`python3 build.py` packs them into the four single-file versions, in `build/`. These are development builds: they say "Development copy" and never update themselves, so they can't overwrite your work with the published version. Running from the source folder is the same, unless it's exactly a published release.

To publish a new version: `python3 release.py "One-sentence summary" "More detail"`. It adds the version to the changelog (shown in the app's version menu, and the summary in the update notice), makes the release build in `dist/` (stamped with a version, and set to update from this repository), commits, pushes, and creates the GitHub release.
