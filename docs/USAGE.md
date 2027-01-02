# Using Pasket

[Feature tour](../README.md#features) · [Installation and setup](../README.md#getting-started)

## Find and preview earlier copies

Keep text, links, email addresses, images, and file references in one searchable
history. Search saved text or the source app with keywords, initials, or fuzzy
matches (`hlo` finds `hello`). Ordinary matches appear first. Scroll to the end or choose
**Find broader matches** to expand the search. Empty levels expand automatically, and fuzzy
matches stay within a line with limited character gaps. Filter by content type or source app,
browse entries grouped by date, and preview text and images before choosing what to paste.

When you copy a web address on its own, click the address or the **↗** in
the Timeline or Management preview to open it in your browser. Click a
copied email address to start a draft. Drag across either address to select
text without opening it.

Choose **Reveal in Finder** for copied files, including image files, or
**Save Image…** for a captured image. Preview actions apply to the entry
on display and leave your clipboard unchanged.

On Macs that support Live Text, drag over words in a static image preview to copy
them as text. Turn on **Search Text in Images** in Settings → History to find newly saved
images by their text. Choose **Index Existing Images** to search older images too.
Recognition runs on your Mac.

Open Pasket from the menu bar or your own shortcut. Start typing to search, use
the arrow keys to choose an entry, and press **Return** to paste into the app you
were using. **Escape** closes history and its floating preview together.

## Browse history

Open **Clipboard History** from the menu bar or use **Show Clipboard History**.
Press the shortcut again to close the panel. **Timeline** groups nearby copies by
day and time, newest first. Search keeps the time groups and image strips.
Copying or reusing an entry can move it to a newer group.

For more room in Timeline and Management, open **Settings → Appearance → History rows**.
Set **Source app**, **Source device**, or both to **Icon**. Pasket shows the app
icon and uses colored clouds for other Macs. Hover over an icon to see the names.

During a search, click a timestamp to clear the keywords and see what you copied
around that time. Pasket focuses the first result in the group and keeps your
filters and paste marks. In Vim mode, each timestamp takes you to its own row
and returns you to Normal mode.

Click the **←** beside the search field to return to your results. Pasket restores
your search text, selection and scroll position, including any broader matches
you opened. Starting a new search, changing a filter or closing the panel
removes the arrow.

Click the marker next to a timestamp to mark a group. In the scrolling timeline,
you can also click the time itself when the search field is empty. To mark one
entry, click its circle or press **Tab** while it's focused. Numbers show the
paste order.

When you open Timeline, the first entry previews automatically after a brief pause.
Hover over another entry or use the arrow keys to preview it. Hovering leaves
your paste selection alone. Use the eye button or **Shift-V** in Vim Normal mode
to keep the preview open as you move through entries.
Use either control again to return to automatic previews. Both update
**Settings → General → Keep Timeline preview open**.

Drag either side of the timeline or its preview to resize that window. Pasket
remembers both widths. Double-click a side to reset that window's width.

## Paste several things together

Select multiple entries with **Command-click**, **Shift-click**, or **Tab**,
or use **Select Recent** (**Shift-Tab**) to select your latest batch of copies,
then choose **Paste Together**. The result depends on what you selected.

- Combine text, links, and emails with a new line, space, blank line, or no separator.
- Paste multiple file entries as a group.
- Paste several images together in apps that support multiple clipboard images.

**Reverse Order** is on by default for Paste Together, Merge Images, Share as Image and Paste Queue.
The numbers beside marked entries show the order. Turn it off in **Options** to start at the top.

## Fill one field at a time

Use **Start Paste Queue** to work through a selection in order. Pasket pastes the
first item. Move to the next field or app and use **Paste Next** for the next one.
If no Paste Next shortcut is set, Pasket offers to configure one before starting.
You can also use the panel and menu bar controls.

Queues support text, links, emails, images, and files individually, so a selection
can contain different types. Use a queue for mixed content or when an app needs
images pasted one at a time. The next item and remaining count stay visible.
Copying something new cancels the queue.

## Merge images into one PNG

Select two or more images and choose **Options → Merge Images** (**Option-3**).
Pasket selects the merged PNG at the top of history, shows its preview, and copies it to
the clipboard. Press **Return** to paste it or **Option-P** to pin it.
Two images go side by side by default. Three or more use a grid. You can also stack
them vertically with **Top to Bottom**. By default, images have a 12-pixel transparent gap.
For a framed PNG, choose **Options → Background** and select **Aurora**, **Sunset**,
**Mint**, or **Graphite** before merging. Each preset adds a continuous gradient and soft shadows.
Use **Options → Round Outer Corners** to switch between rounded and square corners on the merged PNG.
Each source image keeps its own shape. Outer corners default to square with **None** and rounded
with a gradient. Changing the selection resets both options.

To keep a copy on disk, choose **Save Image…** in the preview or right-click
the merged image and choose the same command.
You can set the **Default Image Save Folder** in **Settings → General**.

## Keep a copy in view

Select one or more entries and choose **Options → Pin** or press **Option-P**.
Use **Command-click** to pick individual entries or **Shift-click** to select a range.
Each entry opens in its own floating window, even when you select text and images together.
Drag a window edge to resize it. Use the half-filled circle beside the close
button to adjust each pin’s opacity from 20% to 100%. Hover over an image
to reveal both buttons. Drag the image to move it, or scroll or pinch to zoom.
Text and file pins have a draggable header. Scroll and select
long text, or use the magnifying glass to preview a file and the folder to reveal
it in Finder. Pinning leaves the clipboard unchanged. Pins close when you close
their windows or quit Pasket.

## Share text and images as a picture

Select one or more entries in Timeline and press **Option-S** or choose
**Options → Share as Image…**. You can mix text, links, email addresses
and images. Each text entry appears on a frosted card. Adjacent images
share a row in pairs. The numbers beside the entries show their order.
GIFs use the first frame.

Choose a background in the preview. Use **Copy Image** (**Command-C**) to
copy the PNG, **Save…** (**Command-S**) to save it to a file, or **Share…**
to open the macOS share menu. Press **Escape** to close the preview.
Opening the preview leaves your clipboard unchanged.

## Navigate with Vim keys

Turn on **Settings → Shortcuts → Vim mode** to open history in Normal mode.
It’s off by default. With the default keys, **j** moves down and **k** moves up. **Control-D**
moves down four entries and **Control-U** moves up four. Press **1–9** to select
a numbered entry and **Return** to paste.

Vim mode shows up to nine complete rows. Turn the wheel slowly to move one row
at a time or spin faster to cover more ground. The numbers follow the visible
entries while the current selection stays put.

Press **i** or click the search field to start typing immediately. **Escape** keeps your search and
returns to Normal mode. Press **Escape** again to close history.

Press **f** to filter. Press **a** to focus the source apps, move with **j/k** or
**↓/↑**, then press **Return** to apply. **t** returns to content types.
You can also press **1–6** directly after **f** to pick a type. **Escape** cancels
the menu and **r** resets both filters. Use **o** for Options or **m** for more actions.

When you turn on **Vim mode**, editable keymaps replace the navigation hints
below the switch. Click a key and press its replacement. For example, assigning
**f** to Search swaps it with **Filter by type or app**. Choose **1–9** or
**Control-1–9** for row selection. Click **Save Keymaps** to apply your changes.
Turning Vim mode off keeps your saved keymap.

## Copy part of an entry

In Vim Normal mode, press **v** on text, a link or an email address to enter
Visual mode. Use **h/j/k/l** or the arrow keys to extend the selection.
Press **Space** to start again at the underlined character, **0** or **$** to
reach the start or end of the line, or **o** to move the other end.

Press **y** to copy the selection. Pasket returns to Normal mode with the
excerpt at the top of history. Press **Return** to paste it. To cancel
without copying, press **Escape** while still in Visual mode.

## Sync new copies between Macs

Sign in to the same Apple Account on each Mac and enable iCloud Drive for Pasket.
Then turn on **Settings → General → iCloud → Sync Clipboard History** on each Mac.
Sync is off by default. Pasket uses its own private iCloud container automatically.
There’s no folder to choose or manage in Finder.

By default, each synced copy on another Mac shows the app and device names, such as
**Safari · Studio Mac**. **Device Name** follows your Mac’s computer name by
default. Enter a name to use just in Pasket, or clear the field to follow
macOS again. After sync, the new name also appears on earlier copies.

Pasket sends new text, links, email addresses, and images. Earlier local history
and file references stay local. Pause collection to pause sync as well.

**Skip Passwords** in **Settings → Privacy** applies separately on each Mac.
When it’s on, that Mac skips confidential text and detected passwords when
sending and receiving copies. Detection can miss sensitive content.
**With Skip Passwords off (the default), iCloud Drive receives the original
text even when Mask Passwords is on.** Masking controls how each Mac displays
the copy. Changing these settings leaves previously synced copies in place.

Incoming copies appear in history without replacing your clipboard. You can
continue using Handoff to paste normally. While syncing, Pasket skips items
marked as coming from Universal Clipboard, including copies from phones.
Each Mac manages its own history. Deleting an entry on the originating Mac
removes its sync file during sync and leaves copies already received elsewhere
in place. Turning off sync leaves existing history and sync files intact.

## Manage saved history

Open **Management…** from the menu bar or the panel's **…** menu. The window stays
open while you work in other apps. Filter by date, content type or source app.
Click a timestamp in search results to see nearby copies with the same filters.
Use **←** beside search to return. Checked entries stay checked while they match.
Click a row to preview it. Use checkboxes, **Select Group** or **Select All** to
export or delete matching entries. Filtering removes hidden items from the selection.

**Export…** creates a folder with `history.json` and copied images. Text follows
your password masking setting. File entries include their paths, and the original
files stay in place. Deletion requires confirmation and cannot be undone.

## Keep control of your history

By default, Pasket saves both text marked as confidential and text that looks
like a password. The first match triggers a one-time notice in history.
**The full text stays searchable in the local SQLite database.** Pasket skips
transient and automatically generated copies.

In **Settings → Privacy**, you can change these options independently.

- **Mask Passwords** is on by default. History, pins, share images and the paste queue
  show a mask like `abc***xyz`. Pasting the original entry always uses its full text.
- **Skip Passwords** is off by default. Turn it on to skip future matches of
  both kinds during collection and iCloud sync. Detection can miss passwords
  or flag other text.
- **Excluded Apps** starts empty. Pasket skips new copies when a listed app is
  in front or identifies itself as the source. It may still save items copied
  in the background by an excluded app that doesn’t identify itself. Switching
  apps quickly can also cause Pasket to skip items from other apps.

Pasket can’t reliably tell a private browser window from a regular one.
For sensitive copies, choose **Pause Collection** in the menu bar or click the
collection light in history. You can still paste from saved history. Resuming
collection skips anything copied during the pause.

Choose your own retention limits for entry count, age, and text or image storage.
The defaults keep up to **2,026 entries** for **60 days**, within **50 MiB of text**
and **500 MiB of images**. Each limit can also be set to Unlimited.

Pasket stores references to files in their original locations. Removing an
entry from Pasket never deletes the original file.

## See your daily usage

Open **Statistics** from the menu bar to view **Copies** and **History opens**.
Each page shows today's count, the selected period, and an overall total, with
**7-, 30-, or 90-day** charts and daily counts. Browse earlier periods to see how
your usage changes over time.

Counts are saved on your Mac independently of history retention. Copies starts
with an estimate from existing saved entries. Earlier repeats and deleted items
cannot be recovered. New captured copies and successful clipboard writes from
history count each time, including repeats.

## Find a setting

Open **Settings** and click the magnifying glass or press **Command-F**.
Search in English or Chinese, then choose a category to narrow the results.
You can edit a setting directly or use the arrow keys and **Return** to
open its category. Press **Esc** to leave search and return to your previous view.

## Choose your appearance

**Liquid Glass**, the default, uses native macOS glass and follows the system's
appearance and transparency preferences. Choose **Classic** in Settings for
frosted surfaces. Both follow your system's light or dark appearance.

Choose the system accent color or your own, and pick from six Dock icon colors.
Appearance changes apply immediately and stay saved across launches.

Pasket follows the macOS **Reduce Motion** setting by default. Choose **Settings → Appearance
→ Motion → Reduced** to skip transitions, keep the collection light steady, and show
the first frame of animated GIFs in Pasket.

## Fit Pasket into your workflow

- **Menu bar access**, with an optional Dock icon and **Start at Login**.
- **Custom shortcuts** for history, Settings, Pin, Share as Image, deleting selections, and Paste Next.
  If another Pasket action uses the same keys, choose **Override Shortcuts** to review
  the change, then **Override** to move the shortcut to the action you're editing.
- **Remembered type filters** for a duration you choose.
- **History cleanup**, including an optional setting to recycle unavailable file references.
