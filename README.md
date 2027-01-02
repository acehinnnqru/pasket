<p align="center">
  <img src="docs/images/icon.png" width="96" alt="Pasket app icon">
</p>

<h1 align="center">Pasket</h1>

<p align="center">A little basket for everything you copy.</p>

<p align="center">A clipboard manager for macOS. Search past copies and paste them together or one at a time.</p>

<p align="center">
  <a href="https://github.com/acehinnnqru/pasket/releases/latest">Download for macOS</a> ·
  <a href="https://testflight.apple.com/join/zmTpjDWR">Join TestFlight Beta</a> ·
  <a href="#features">Features</a> ·
  <a href="#getting-started">Getting started</a> ·
  <a href="docs/USAGE.md">User guide</a>
</p>

## Features

### Find and preview earlier copies

Search by keyword or use **Filter** to narrow the timeline by content type
and source app. Click a timestamp to see nearby copies, then use the back
arrow to return to your results. From the preview, open a link, draft an email,
reveal files in Finder or save an image. Press **Return** to paste the entry
into the app you were using. Turn on **Search Text in Images**
to find screenshots by the words in them. Recognition runs on your Mac.

![Timeline after a timestamp jump with a back arrow beside search and Save Image below the blue Dock icon](docs/images/history.png)

### Paste several things together

Copy a name, job title and email address separately, then paste them as a
signature. Mark each line with **Tab** and check the numbers for paste order.
**Paste Together** also works with groups of files or, in supported apps,
multiple images.

![Mail search results with clickable timestamps and three lines numbered in signature order](docs/images/paste-together.png)

### Fill one field at a time

To fill out a form, mark the entries you need and choose **Start Paste Queue**.
Pasket pastes the first item and shows what comes next. Move to the next field
or app and use **Paste Next**. Copying something new ends the queue.

![Paste Queue with Product Designer next and two items remaining](docs/images/paste-queue.png)

### Merge images into one PNG

Select two or more images. In **Options**, arrange them side by side, stack
them vertically or make a grid. Keep the gaps transparent or choose a gradient
background. **Merge Images** copies the PNG and keeps the originals in history.

![Merge Images options with three numbered icons and the Grid layout selected](docs/images/merge-images.png)

### Keep a copy in view

Press **Option-P** to pin a note, image or file above your other windows.
Keep a design brief beside a mockup, zoom in on an image or adjust each
pin’s opacity. Pinning leaves your clipboard unchanged.

![A pinned design brief beside two icons merged on an Aurora background](docs/images/pins.png)

### Share text and images as a picture

Select a note, several images or a mix of both and press **Option-S**.
Pasket puts each note on a frosted card and pairs adjacent images side by side.
Choose a background, then copy the PNG, save it or share it from the preview.

![Share as Image preview with a Dock icon review note on a frosted card over the Aurora gradient](docs/images/share-as-image.png)

### Navigate with Vim keys

Turn on **Vim mode** in **Settings → Shortcuts**. Move with **j** and **k**,
jump to a visible row with **1–9**, or press **i** to search. Press **f** to
open Filter, then **a** to jump to source apps or **t** to return to content
types. Key hints follow your custom bindings as you move between history and menus.

![Vim Normal mode with nine numbered rows and key hints for search, navigation and actions](docs/images/vim.png)

### Copy part of an entry

Pull a meeting link out of a long email without reopening Mail. In Vim mode,
press **v** to enter Visual mode and use the arrow keys or **h/j/k/l** to
select the link. Press **y** to copy it to the top of history, then **Return**
to paste it.

![Visual mode with just the meeting link selected in an email](docs/images/vim-visual.png)

### Sync new copies between Macs

Turn on **Sync Clipboard History** to share new text, links, email addresses
and images through iCloud Drive on Macs using the same Apple Account. Incoming
copies show their source app and Mac without replacing your clipboard. Sync is
off by default. **If you enable it, masked text syncs in full unless you turn
on Skip Passwords.**

![An iCloud search in Settings showing Sync Clipboard History enabled and the device name Home Mac](docs/images/sync.png)

### Manage saved history

Filter by date, type or source app in **Management**. To make room for long
entries, show apps as icons and other Macs as colored clouds. Open a link
from the preview without changing which entries are checked. Export the
selection as JSON with saved images or delete it from history. Original
files stay in place.

![Management with app and type filters, three images checked for export and a link with an arrow in the preview](docs/images/management.png)

### Keep control of your history

Pause collection before copying sensitive information, exclude apps or set
limits on history size and age. By default, Pasket masks detected passwords
and confidential text on screen. **The full text stays searchable in the
local database.** On each Mac, you can opt into **Skip Passwords** to skip
future matches during collection and sync. Detection can miss passwords.

![Privacy settings with Mask Passwords on, Skip Passwords off and an option to exclude apps](docs/images/privacy.png)

### See your daily usage

Track copies and history opens over **7, 30 or 90 days**. Compare a week
with an earlier one or look up a single day. Counts stay on your Mac even
when older entries expire.

![Statistics showing seven days of copy counts, daily bars and totals](docs/images/statistics.png)

## Getting started

Requires **macOS 26 or later**. Release builds support **Apple Silicon and Intel**.

Choose one way to install Pasket on your Mac.

- **GitHub** — Download the DMG or ZIP from [GitHub Releases](https://github.com/acehinnnqru/pasket/releases/latest)
  and move **pasket.app** to **Applications**.
- **TestFlight** — [Join the Pasket beta](https://testflight.apple.com/join/zmTpjDWR)
  and install Pasket through TestFlight. TestFlight manages updates for this version.

1. Open Pasket and follow the setup guide to allow clipboard collection and grant **Accessibility**
   access for automatic paste. If prompted, quit and reopen Pasket to apply access.
2. Set a history shortcut, or continue with menu bar access. No history shortcut
   is assigned by default.
3. Copy something, open **Clipboard History** from the menu bar, and press
   **Return** on an entry to paste it.

In **Settings**, press **Command-F** to search in English or Chinese. You can
customize shortcuts, choose Liquid Glass or Classic, and change the accent
color and Dock icon. The [user guide](docs/USAGE.md) covers search, paste
options, iCloud sync, privacy and keyboard controls.

Choose **About Pasket** from the menu bar to see your installed version or open
the GitHub repository. The version also appears at the bottom left of **Settings**.
GitHub builds show the release date when available from an update check.
TestFlight builds include the build number.

### Updates for GitHub downloads

Choose **Check for Updates…** from the menu bar, or choose **Updates…** in the footer of **Settings → General**
to manage automatic checks and installation. If your version has no update controls,
install a newer GitHub release manually once to get them.

In **Settings → General → Updates…**, turn on **Include test updates** and click
**Check for Updates…** to look for the latest test build. Automatic checks use
the same setting. Turning it off keeps your current version until a newer stable
release is available.

If you still see **Include beta updates**, install a stable release with test
support or download a test build from [GitHub Releases](https://github.com/acehinnnqru/pasket/releases).
Pasket carries your previous choice over to the new setting.

## Development

For building from source, detailed behavior, storage, and validation, see the
[development guide](docs/DEVELOPMENT.md). Maintainers can find versioning,
signing, notarization, and publishing instructions in the
[release guide](docs/RELEASING.md).

## License

[MIT](LICENSE)

<sub>Screenshots show Liquid Glass in light mode with fictional data and a sample wallpaper.</sub>
