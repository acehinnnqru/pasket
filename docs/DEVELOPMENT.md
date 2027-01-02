# Developing Pasket

[Back to the README](../README.md) · [Release guide](RELEASING.md)

Build instructions, detailed behavior, storage design, and regression checks for contributors.

## Run locally

Open `pasket.xcodeproj` in Xcode, select the `pasket` scheme and My Mac, and run.
Pasket lives in the menu bar. At launch, it checks clipboard collection and automatic-paste
permissions before opening history. Missing access is explained in a setup window; use its
permission button to open System Settings. Clipboard collection needs Always Allow for
Paste from Other Apps, and automatic paste needs Accessibility access. The window rechecks
permissions in place as access is granted. Collection starts after setup finishes.
The setup window uses the same borderless material and buttons as Settings. Drag its
header to move it. Clipboard instructions use two short steps and retain a Check Again action.
The window follows the height of the visible sections, keeping its top edge in place as content
changes. Scrolling is enabled only when the guide content exceeds the available body height.
Accessibility instructions show three steps: open System Settings, enable Pasket, and use the
always-visible Quit & Reopen Pasket button to apply access and continue setup. The Accessibility
page has no Check Again action or collapsed restart instructions. Open System Settings appears
to the right of step 1, and Quit & Reopen Pasket appears to the right of step 3. Both actions
are vertically centered in their rows and share the same right edge.
Permissions and shortcut guidance share one setup page. Each missing permission section appears
independently and disappears once access is detected. The shortcut guidance remains on that page;
after permissions are ready, Use ⇧⌘V prefills the suggested history shortcut in the recording
dialog, and Set Shortcut opens the dialog to record a custom combination. Both require confirmation.
Saving or cancelling returns to the guide. Continue finishes setup, including when no shortcut
is assigned and the user prefers the menu bar. Never ask again is unchecked by default and only
suppresses future shortcut reminders when confirmed with Continue. Skipping without checking it
only dismisses the current launch; the next launch offers setup again if no shortcut is saved.
Every relaunch rechecks both permissions and the saved shortcut. Opting out never suppresses
missing permission sections, and existing saved shortcuts skip unnecessary shortcut guidance.
Its menu bar icon is a fixed monochrome basket with a P monogram. Settings → Appearance → Show in Dock
controls whether Pasket appears in the Dock, including while Settings is open. It is off by default,
applies immediately, and persists across relaunch. Clicking the Dock icon opens history or brings
an open Settings window forward. The Dock icon color options
are Space Silver (the default), Orange, Mint, Blue, Lavender, and Graphite. Selecting a color
updates the running app's Dock icon immediately and saves it for the next launch. The bundled
Finder icon stays Space Silver; the menu bar glyph stays monochrome.
Settings → Appearance → Accent color independently controls interface selections, buttons, and the collection
indicator. Choose System (the default) to follow the macOS accent color, or Blue, Purple, Pink,
Red, Orange, Yellow, Green, or Graphite. Changes apply immediately to history and Settings and
save automatically for the next launch.

Settings → Appearance → Style selects Liquid Glass (the default) or Classic. Liquid Glass uses
the native regular glass material for panels and custom menus and follows the system's
Liquid Glass look and accessibility preferences. Classic preserves the frosted HUD
panel background and regular-material menus. Switching applies immediately to existing
windows and sheets and persists across launches independently of accent and Dock icon colors.
Neither choice overrides the system's light or dark appearance.

Settings → Appearance → Motion defaults to **Follow System**. **Reduced** applies the
macOS Reduce Motion behavior in Pasket even when it is off system-wide. Both choices persist
across launches. The shared preference controls history and pin transitions, menu and
button feedback, toasts, the collection light, and animated GIFs in previews and pins.
Native controls and system dialogs retain their macOS behavior.

The menu bar's Statistics entry opens a separate window with Copies and History opens pages by local date and 7-, 30-, and 90-day
charts, daily counts, and previous/next period navigation. Both pages
include Today, Selected period, and Total summaries. Total covers every recorded date,
including dates outside the selected period. Counts accumulate across launches
and persist in UserDefaults independently of clipboard retention.

Copies initializes once from every saved history item's most recent copy date, before startup
retention cleanup. This is a baseline estimate: deduplicated repeats and already deleted items
cannot be recovered, and old dates are interpreted in the current local time zone. The scan
reads only timestamps from the full database, regardless of the visible page or filter.
An empty baseline also marks initialization complete; a failed history load leaves it pending.
Subsequent accepted external captures and successful writes from history each add one event,
including repeated content. Copying or pasting a combined group counts once; a paste queue
counts each successful item write. The monitor checkpoints Pasket's writes to avoid double
counting. Paused, private, unsupported, oversized, rejected, and missed clipboard changes
are excluded. Metadata updates, save retries, retention, and history deletion do not alter
counts. Clipboard monitoring still polls, so changes overwritten between polls cannot be counted.

History opens starts with its feature version. Each hidden-to-visible
presentation counts once, including startup, shortcuts, menu actions, and Dock reopen.
Focusing an already visible panel, hiding it, or showing setup, Settings, or Statistics does not count.
New events use the local Gregorian calendar when they occur; changing time zones does not
reassign earlier counts. Missing dates display zero, and Today refreshes while the page is open.
Repeatedly choosing Statistics brings the existing window forward. Drag its header to move it;
use its close button, Escape, or Command-W to close it. Settings remains a separate window.

- No global history shortcut is assigned by default. **Clipboard History** in the menu bar
  and **Show Clipboard History** open Timeline. Press the shortcut again to
  close the panel. Keep the existing global binding on upgrade. If it is missing, use the
  previous Show Full binding, then Show Compact as a fallback. Register only one shortcut.
  Saving, clearing or reassigning this shortcut removes both obsolete bindings.
  Recorded combinations remain drafts until confirmed. If another Pasket action uses the
  combination, the recorder names that action and offers **Override Shortcuts** in place
  of **Save Shortcut**. The confirmation shows the keys and both actions. **Cancel**,
  **Return**, or **Escape** returns to the recorder with the draft intact. Only **Override**
  moves the shortcut to the action being edited and leaves the previous action unassigned.
  Recording another combination replaces the draft. Cancelling the recorder preserves
  both bindings. Registration failures leave the dialog open with the draft intact
  and the saved bindings unchanged.
- By default the search field receives focus whenever the panel opens. Search the complete saved content or
  source app and filter by type or app. Arrow keys and row clicks change the selected entry while keeping
  the search field focused, so you can continue typing immediately.
- History opens in Timeline on the screen containing the pointer. Older view and
  cursor preferences are ignored. No database migration is required.
- Timeline opens as close to centered as the available preview space allows.
  Drag either vertical edge of Timeline or its preview to resize that window.
  Double-click the edge to reset its width. The saved
  `timelineWidth` and `timelinePreviewWidth` preferences default to 680 and 360.
- Timeline waits 350 ms before previewing the first selection once results are ready.
  Keyboard navigation and clicks use the same delay. Hovering a row or image waits
  500 ms. The nonactivating child panel fades in over 120 ms unless motion is reduced.
  It shows the item’s content and metadata. Changes to an open temporary preview
  wait 180 ms and skip the fade. Hovering leaves the focused item, marks and paste
  destination alone. When the pointer leaves, allow 180 ms to cross the gap, then
  fade out over 80 ms unless motion is reduced. Re-entering a row or the preview
  cancels dismissal. Entering search, changing filters or opening a menu cancels
  automatic preview immediately.
- The eye or **Shift-V** in Normal mode immediately pins the preview to the focused row
  and follows subsequent selection changes, including within a marked group.
  Repeat to unpin and return to automatic previews. Both controls update
  **Settings → General → Keep Timeline preview open** immediately. The setting
  defaults to off and persists across panel openings and app restarts.
  **Escape** dismisses history and its preview
  together after leaving any active menu, text selection or Insert mode. In numbered
  Timeline rows, the group control appears next to the first item's timestamp.
- Timeline groups adjacent results within a local day, with at most one minute
  between neighbors and five minutes from first to last. The source filter resets
  on each presentation. Filter counts cover all saved items. Filtering uses the
  stored bundle identifier, falling back to name only for records without one.
  Source attribution uses the existing capture metadata. Grouping follows the
  latest saved time for each distinct item. Search keeps dates, groups and image strips in Timeline.
  Click the marker to mark a whole group. The time shares that action outside
  search. In search results, the time clears the query and centers the group's
  first matching ID in the new layout. Numbered rows use their own ID. Keep
  filters and marks, and retain the destination summary across page boundaries.
  Management uses the same jump with its own filters, focus and checked items.
  The Back arrow restores the previous query, match level, focus and viewport
  after the results reload. Each window keeps one return point until the search
  or filters change or the window closes. Keep Escape behavior unchanged.
  Timeline shows individual circles on hover and while any items are marked.
  Filled circles show paste order.
- **Management…** in the menu bar and More actions opens a resizable window with its own
  query, local-day range, focus and checkboxes. It reads from the same persistence actor,
  including every search level in time order. The sidebar and date picker filter the results together.
  Selection spans unloaded pages and drops IDs that no longer match. Confirmed deletion uses
  the store's existing capture cutoffs, queue cancellation and mutation queue. Export writes
  full text with the current masking preference, original copied images and file paths into a
  new folder chosen via a directory picker. It excludes bookmarks and fingerprints.
- **Settings → Shortcuts → Vim mode** is off by default. The switch saves immediately.
  When enabled, each new presentation opens in Normal mode. Press **i** or click the search
  area to enter Insert mode and focus the field immediately. Letters and digits now edit
  the query. **Escape** keeps the query and returns to Normal mode. **Escape** then
  dismisses history and its preview together.
  Closing a menu restores the mode it opened from. Keyboard commands are local to history and leave the configured
  shortcuts, active dialogs and Live Text selection controls in place.
- Enabling Vim mode replaces the navigation hints below the switch with
  editable keymaps in Settings and search results. Click a binding to
  record a letter, a letter with Shift or Control, or an unmodified punctuation
  key such as **/**. The row selector accepts **1–9** or **Control-1–9**.
  Return, Escape, Tab, Shift-Tab, arrows and numbered menu choices stay fixed.
  **Escape** cancels recording first. Leaving the editor stops recording
  and keeps the draft. **Cancel** discards the draft. **Save Keymaps** persists
  overrides, including individual resets and **Restore Defaults**. Turning
  Vim mode off brings back the navigation hints and preserves the saved map.
- History and menu actions can reuse keys. Move up and Move down apply to both.
  Reassigning a key within the same context swaps the actions when unambiguous.
  Active application shortcuts take priority and suppress conflicting hints.
  The following shortcuts describe the defaults.
- In Normal mode **j** moves down and **k** moves up. The arrow keys, **Tab**, **Shift-Tab**
  and **Return** keep their usual functions. **1–9** select a single row for preview, replacing
  any previous selection. The list shows up to nine complete rows in both Normal and Insert
  modes. Only Normal mode numbers the rows. A failed row's number retries loading.
  **b** requests broader matches when available. **Shift-V** pins or unpins the preview.
- **v** opens the focused entry's full, unmasked text in Visual mode. Images,
  files and masked passwords have no Select action. **h/j/k/l** and arrow keys
  extend the selection by character or displayed line. **0** and **$** go to the
  line boundaries. **Space** starts a new selection at the active character,
  **o** switches ends and **Command-A** selects all. **Escape** cancels.
  **Return** has no action in Visual mode. **y** or **Command-C** copies the
  selection, clears the search and any incompatible type filter, and focuses
  the first entry in Normal mode. The source app stays the same. A duplicate
  moves to the top. A subsequent **Return** uses the usual history paste path.
- In Normal mode **Control-D** moves down four entries and **Control-U** moves up
  four. Both repeat when held. Paging keeps marks and preserves the selected
  row's on-screen number when possible, even across dates or with a paste queue.
  At either end, focus can continue moving to the first or last entry. Active custom
  shortcuts take priority. Insert mode leaves these keys to the text editor.
- Moving the wheel over the list changes the visible rows without changing the selection.
  One tick moves one row. A burst accelerates to four rows per tick. Pausing or reversing
  resets the speed. Precise scrolling accumulates trackpad movement into whole rows and
  stops on finger lift. If the selection is offscreen, **j** resumes on the first visible
  row and **k** on the last. Scrolling past the end can request broader search results.
- **f** opens the type and source filters, **r** resets both, **o** opens Options and **m** opens More.
  In a menu, use **j/k** and **Return** or the key shown beside an enabled action.
  Menu shortcuts temporarily take the place of the row numbers. **Escape** backs out one level.
- In the filter menu, **a** or **→** focuses the current source or **All Apps**.
  **t** or **←** focuses the current type. In Normal mode, **j/k** and **↓/↑** wrap
  within that column. **Return** applies the highlighted choice, **Escape** cancels
  and **1–6** choose a type directly. Custom movement keys take precedence over
  the fixed **a** and **t** shortcuts.
- Outside menus, **Shift-D** deletes the selection, with confirmation for multiple entries. Holding it
  does not repeat deletion. **c** toggles collection, **n** pastes the next queued item,
  **x** cancels the queue, **t** dismisses a notification and **a** uses its action.
- Click to select one entry, Command-click to toggle individual entries, and Shift-click to select
  a range across date groups. Command-Shift-click adds a range to existing selections. Shift-Up/Down
  extends or shrinks a range; plain arrows end the keyboard range while preserving mouse selections
  and Tab marks. Tab toggles a mark on the focused entry; a plain click replaces the selection.
  While editing, search keeps keyboard focus, including its normal Command-A behavior. Search and type filters
  remove hidden entries from selection.
  **Select Recent ⇧Tab** in the footer, or Shift-Tab with search focused, selects the latest batch
  of external copies captured since launch. A batch spans at most five minutes and ends at a gap
  greater than 60 seconds. Duplicate entries are selected once; Pasket's own clipboard writes do
  not enter a batch. Search must be empty and the type filter must be All Types. The first use
  freezes the batch until history reopens; subsequent copies do not expand it. Large batches load
  additional history pages before selecting. Tab and arrow keys can adjust the resulting marks.
  The button appears only while a recent batch contains at least two distinct entries and hides
  when that batch expires. The collection indicator and total history count stay at the footer's left.
  With automatic previews enabled, hover over an entry to inspect it without changing the selection.
  **Delete Selected** and the deletion shortcut affect the selection, with confirmation for multiple
  entries. A selected row's Delete context menu uses the full selection; an unselected row uses itself.
- Select one or more entries and choose **Options → Pin** or press **Option-P**. Holding Option shows
  the available actions. Change or clear **Pin** in Settings. Existing shortcuts take precedence
  if Option-P is already assigned. The shortcut only works in history.
  Pinning prepares the whole selection before dismissing history and leaves the clipboard unchanged.
  Each entry gets its own floating window across Spaces, including mixed selections. Windows
  open in history order independently of **Reverse Order** and the merge and separator settings.
  Pinning the same entry again refreshes its window in place.
  Text, links, and email show their full selectable contents. Images and previewable single
  image files fill their window. Drag the image to move it, scroll or pinch to zoom around
  the pointer, and hover to reveal the opacity and close buttons. Resizing keeps the image's aspect ratio.
  Other files appear in a scrollable list. Each row has a magnifying glass for **Quick Look**
  and a folder for **Reveal in Finder**. Drag the header to move a text or file pin.
  Drag a window edge to resize any pin. The half-filled circle opens an opacity slider
  that adjusts the whole window from 20% to 100% in one percentage point steps.
  Each new window starts at 100%. Refreshing an existing window preserves its opacity.
  Pins stay open independently of history until closed or Pasket quits. Use the close button,
  or focus the window and press Escape or Command-W.
- **Options → Share as Image…** or **Option-S** opens a preview of one PNG in
  the numbered selection order. The shortcut works only in the history panel.
  Change or clear it in **Settings → Shortcuts**. An existing binding for
  Option-S takes precedence over the default.
  Text, links and email use their full content with the current password mask.
  Saved images and Finder groups containing only images use the first frame of each
  image, in file order within each group. An unavailable item stops the whole operation.
  Adjacent images share a row in pairs. Changing the gradient redraws the same selection.
  **Copy Image** (Command-C) writes the PNG without recording a new history entry.
  **Save…** (Command-S) opens a PNG save dialog and **Share…** opens the system share menu.
  Escape closes the preview. Loading, changing the background and closing leave the clipboard
  alone. The input bitmaps together and the output canvas each have a 40-million-pixel
  limit. The PNG has a 20 MiB limit.
- With multiple entries selected, **Paste Together** combines text, links, and emails using a new
  line by default, writes images as separate PNG or GIF pasteboard items in one operation, or writes
  file entries as one group of file references. Multiple-image paste requires destination app
  support. **Options** lets you choose New Line, Space, Blank Line, or None as the text separator
  and toggle **Reverse Order**. Numbers beside marked entries reflect that order. All selected content
  is loaded and all files are resolved before writing. An unavailable item stops the action.
- For two or more images, **Options → Merge Images** (Option-3) copies one PNG in the numbered
  order and selects it at the top of history. The panel stays open with the merged image in
  the preview. Press Return to paste it or use **Options → Pin** to open a floating window.
  Merging clears the search and switches Files to Images so the result is visible.
  Repeating the same merge reuses the entry. Saved images and individual image file references can be mixed.
  Layout, background, and corner options replace text separators and reset when the selection changes.
  Two images default to **Side by Side**.
  Larger selections default to **Grid**, filled left to right, then top to bottom.
  **Top to Bottom** stacks images vertically. Images keep their pixel dimensions and are
  centered in their cells. GIFs contribute their first frame.
  **Background → None** leaves a 12-pixel transparent gap between rows and columns with no
  outer border. **Aurora**, **Sunset**, **Mint**, and **Graphite** fill the entire canvas with
  one diagonal gradient. They add a 32-pixel outer inset, 16-pixel gaps, and a soft shadow per image.
  **Round Outer Corners** defaults to off for **None** and on for gradients. Toggling it overrides
  the default across background changes for the current selection. The merged PNG uses a
  32-pixel outer radius limited to half its shorter side, with transparent pixels outside
  the curve. Each source image retains its own silhouette. Transparent areas reveal the
  background, and the shadow follows the source alpha channel. The canvas is limited to
  40 million pixels including gaps and insets, and the PNG to 20 MiB. Originals stay in history.
- **Start Paste Queue** freezes the selection in the displayed order and pastes the first item.
  If no Paste Next shortcut is configured, a dialog first prompts you to record one.
  **Save & Start Queue** checks and saves the shortcut, closes the dialog, and pastes the first item.
  For a conflict with another Pasket action, **Override Shortcuts** opens a confirmation.
  Choosing **Override** moves the shortcut to **Paste Next** and starts the queue after
  the registration check succeeds.
  **Skip for Now** starts with no shortcut; **Cancel** keeps the selection without starting or pasting.
  Move the caret to the next destination, then use **Paste Next** to paste each remaining item.
  Settings → Shortcuts → **Paste Next** provides an optional shortcut with no default binding. Existing custom
  shortcuts skip the prompt. Clearing the shortcut leaves the menu and panel controls available
  and shows the prompt again the next time you start a queue. It does not assign Command-V
  or inspect the destination app's Paste menu.
  A configured shortcut is registered only while a queue is active, temporarily released in Pasket
  Settings, then unregistered on completion or cancellation. A held shortcut triggers only once per
  press. Normal automatic paste and queue delivery send Command-V to the destination application.
  The menu bar shows the remaining count, and the history panel and menu bar show the next item,
  the configured shortcut when present, Paste Next, and Cancel controls.
  Queues support individual text, link, email, image, and file entries without combining their formats.
  Search, type filters, and recency changes do not change the queue order. Each invocation pastes
  into the app active at that invocation; it never inserts Tab or Return automatically.
  Copying new content cancels the queue even when collection is paused. Cancelling, quitting,
  deleting a queued item, an unavailable item, or a failed paste stops the queue without skipping
  ahead or replaying it after a permission change. Opening history alone preserves the queue.
  Progress tracks paste requests sent, not confirmed insertion into the destination: macOS provides
  no general successful-paste receipt, and a pasteboard data request alone is not proof of insertion.
- The filter button shows the selected type and source app. Click the adjacent
  reset button to return to **All Types** and **All Apps** while keeping the search text.
- Settings → General → Remember type filter controls how long a type filter is kept
  after the panel closes: Never, 30 seconds, 1 minute (the default), 5 minutes, or Until Pasket quits.
  Reopening before the interval expires keeps the filter; reopening at or after expiry returns to
  All Types. The filter never resets while the panel is open. This preference saves automatically,
  but the active filter resets when Pasket quits. Every new presentation starts with an
  empty search field and **All Apps**.
- The history panel borrows keyboard focus without activating Pasket, preserving the previous
  application's input focus and caret when it closes.
  Clicking outside history and its preview or switching to another app dismisses both
  without reactivating the original app. An attached sheet keeps history open.
  It opens on the current desktop, including over full-screen apps. Switching away from its Space
  dismisses history without activating the previous application or following onto the destination desktop.
- **Return**, double-click, or **Paste** copies the complete item, closes the panel,
  and sends Command-V to the original application. With motion enabled, the selected rows
  briefly highlight after the clipboard write. Dismissal and Command-V proceed independently
  of this feedback. Automatic paste requires event-posting
  permission, shown in **System Settings → Privacy & Security → Accessibility**. If permission
  is missing, the item is still copied and a native permission dialog offers **Open System Settings…**;
  press **Escape**, then use the original app's Paste command or paste shortcut. After granting permission, reopen
  history from the intended input and select the item again; permission changes never replay a paste.
  If access is already allowed but the permission dialog persists, choose **Quit & Reopen Pasket**
  in that dialog to refresh the running app. Pending history writes finish before quitting;
  failed writes still require a choice before quitting without saving. The replacement waits
  for the previous process to exit before loading history or registering shortcuts. If macOS
  cannot launch the replacement, Pasket stays open and displays an error.
  Pasket waits up to one second for Return and shortcut modifiers to be released before dismissing
  history. On timeout, history stays open. After dismissal, two checks 20 ms apart must confirm
  that the original app is active and Pasket no longer has a key window. Pasket then sends one
  complete Command-V sequence, including Command press and release, directly to the original
  process. Switching apps, reopening history, changing the clipboard, or pressing a modifier
  again during focus restoration cancels the pending paste.
- **Escape** dismisses the panel from the default or Normal mode. With the filter, paste-options,
  or **…** menu open, Escape first closes that menu and restores the previous keyboard mode.
  All menus use the same custom appearance and support
  arrow keys and Return; clicking outside also closes them. Bottom menus open above their buttons.
- Notices float above the footer. In Vim mode they take up space above the footer to keep numbered rows visible.
  Cleanup confirmations disappear after four seconds; other transient messages after eight seconds.
  Hovering or focusing a toast with accessibility tools pauses its timer. Each card has a dismiss button.
  Storage and history-limit problems retain their recovery action until dismissed or
  resolved. New messages appear first; dismissing one reveals any previous unresolved message.
  Reopening history restores unresolved storage and history-limit reminders.
- Startup checks guide users through missing clipboard and Accessibility permissions before
  shortcut setup. Later, automatic paste requests Accessibility if access was revoked, and
  resuming collection while clipboard access is denied offers to open System Settings.
  Opening history and background checks after setup do not display permission dialogs or toasts.
  Cancelling keeps saved history available; granting permission never replays a previous paste.
- Timeline and Management show the clipboard type above the preview. An image copied
  as a file keeps its File badge. Images fit the available space without scrolling.
  Timeline metadata scrolls independently below the content and its action.
  Hover over a truncated value to read it in full.
- In Timeline and Management previews, click a whole HTTP(S) address to open it in
  the default browser or an email address to start a draft in the default mail app.
  Drag to select part of the address. Only the full entry can supply a destination.
  Summaries, concealed entries and addresses inside ordinary text stay inactive.
- **Reveal in Finder** resolves the original files together, including single image files.
  Opening a link, composing a message or revealing files dismisses Timeline without
  reactivating the previous app. Management stays open. Preview actions always use the
  displayed entry, even when hovering over a row outside the paste selection.
- Settings groups preferences under General, Shortcuts, History, Privacy, and Appearance.
  Click the header magnifier or press Command-F to search across groups. The sidebar
  shows counts and can narrow the results. Edit matching controls in place, or press
  Up or Down and Return in the search field to reveal a setting in its category.
  Escape exits search and restores the previous category and scroll position.
- Move Settings by dragging its header title or empty header space. Dragging starts after
  8 points of movement; clicking entries, selecting text, and dragging other content do not
  move the window.
- Open the **…** menu after **Paste** and choose **Settings…** to change the global shortcuts.
  Preferences persist; registration failures are shown.
  Settings opens centered on the history panel's display each time, including when reusing an
  existing settings window. When history is hidden, it uses the display under the pointer.
- **Command + ,** opens Settings from the history panel. Change **Open Settings** in Settings,
  use the reset icon to preview Command + comma, or **Clear Shortcut** in the recording dialog
  to preview disabling it. Confirm with **Save Shortcut** or, if another action uses the
  combination, choose **Override Shortcuts** followed by **Override**. The menu bar uses
  the same binding. On launch, existing history or deletion bindings take priority
  if they already use Command + comma.
- Configure **Delete Selected Item** in Settings to assign a shortcut with Command, Control, or
  Option. It only works in the history panel, preserves search focus, and deletes the selected entries
  per key press, with confirmation for multiple entries. No deletion shortcut is assigned by default;
  use **Clear Shortcut** in the recording dialog and **Save Shortcut** to disable it. Clearing any shortcut requires confirmation;
  each history shortcut can also be cleared independently. The menu bar remains available.
  The history, Settings, Pin, Share as Image, deletion, and Paste Next shortcuts must use different combinations.
- Click the status light in the panel footer to pause or resume collection, or use the menu bar.
  While collecting, a small dot in the app's accent color gently brightens and dims every 2.8 seconds,
  with the Soft glow treatment: a matching halo strengthens and softens in sync. The icon does not move.
  Pausing turns the light gray and stops the animation. The separate item count and basket icon stay still.
  The animation respects Reduce Motion, and hovering over the light shows **Pause** or
  **Resume**. Use **Delete Selected** to delete one
  entry or a confirmed selection, or **… → Delete All Entries…** to clear history with confirmation.
  Rows also have a Delete context menu. Unmodified **Backspace** and **Delete** only edit the search;
  they never delete history entries, even when the search field is empty.
  Deleting the selected entry selects the next entry in the current list, or the previous entry
  if there is no next entry. Deleting the only entry clears the selection.
- Debug builds include a **Debug Mode** toggle in the menu bar. Turn it on to show fictional
  text, links, email, an illustration, and a file reference for screenshots. Dates refresh
  whenever Debug Mode is enabled. Search, filters, and previews use only these
  samples. Collection pauses and history actions are disabled while it is
  on. Turning it off restores your saved history and previous collection state. Samples and the
  toggle state are never saved; Release builds do not include this control or sample data.

macOS may request permission when Pasket first reads a new clipboard entry. Allow clipboard
access for background collection. If access is denied, use the collection control or
**Allow Clipboard Access…** in the menu bar to open the permission dialog and System Settings.
Pasket never changes your system privacy settings.

## Collection and limits

- Clipboard changes are checked every 350 ms while Pasket is running. Copies made and replaced
  between checks can be missed. Starting or resuming collection does not import the existing
  clipboard or replay copies made while paused. The pause state survives relaunch.
  Filtering individual copies leaves collection running.
- **Settings → Privacy → Mask Passwords** is on by default. Pasket saves text with
  the `org.nspasteboard.ConcealedType` or legacy `com.agilebits.onepassword` marker and
  text that resembles a password. History shows a one-time notice on the first match,
  deferred until the next presentation if the panel is hidden. Masking applies to displayed
  text and share images. SQLite stores the searchable original in plain text. Pasting preserves
  the original text and applies the standard concealed marker if any source was marked.
  A duplicate keeps its confidential marker even if the next copy lacks one.
- **Skip Passwords** is off by default. Enabling it skips future matches of both kinds.
  For unmarked text, Pasket checks locally after trimming outer whitespace. A match requires 8–128
  characters without whitespace, uppercase and lowercase letters, a number, and punctuation
  or a symbol. HTTP(S) links and email addresses recognized by the history classifier
  are exempt. Short codes and passphrases can be missed. Other strings may match.
  The filter runs before enqueueing and does not change saved content or inspect images.
- **Settings → Privacy → Excluded Apps** accepts one or more application bundles. The list
  starts empty. UserDefaults stores app names and bundle IDs.
  Matching uses the complete bundle ID, ignoring case. Exclusions apply to new copies only.
  Leaving an excluded app or editing the list skips any unpolled change, so a quick app
  switch or removal cannot replay that copy. A copy near a switch may also be skipped.
- Before reading text, images, or files, the monitor checks the estimated foreground app,
  [pasteboard markers](https://nspasteboard.org/), and any declared `org.nspasteboard.source`
  identifiers. An excluded source on any item skips the whole copy. A declaration cannot
  override a foreground exclusion. Skipped copies do not enter history, recent batches,
  image recognition, or copy counts.
- Text is saved verbatim, including whitespace and line breaks, up to **2,000 Unicode characters**
  (extended grapheme clusters) by default. Change **Maximum text length** in Settings → History
  and click **Apply Limits**. The limit applies to new clipboard captures, including text, links, and email.
  Longer copies are skipped with a visible message. Existing entries keep their full contents.
  Unmasked row titles show up to 120 characters. The unmasked detail view displays the complete saved text,
  with scrolling for longer entries. Search and copying also use the complete saved text.
- An entire HTTP/HTTPS URL is classified as a link; an entire email address as an email.
  Surrounding whitespace is ignored only for classification. Mixed prose remains text.
- Each entry records its latest copy time and an estimated source app name and bundle ID.
  Source attribution uses the frontmost external app at observation time; clipboard data does not
  provide a reliable source identity. Identical text, normalized image data, or the same ordered
  group of file paths updates one record and moves it to the top. Copying from Pasket also moves
  the entry to the top while retaining its original source metadata.
- Transient and automatically generated copies are always skipped, as are confidential
  images and files. A browser's private window shares the app's
  bundle ID. Chromium [handles off-the-record and confidential writes separately](https://chromium.googlesource.com/chromium/src/+/refs/heads/main/ui/base/clipboard/scoped_clipboard_writer.cc#216).
  Pasket does not inspect browser windows. Exclude the entire browser or pause collection
  before copying sensitive material.
- Images are saved as PNG with a thumbnail, with a **20 MiB** per-image limit (including the incoming
  representation) and a 40-million-pixel decode limit. Image processing happens outside the main
  actor; in-memory thumbnails are bounded to 32. History rows fall back to the default image icon
  when a thumbnail is missing or unreadable. The detail pane independently loads a preview from the
  saved original, limited to 1,600 pixels on its longest side; only the current preview is retained.
  Copying restores the saved image data.
- **Save Image…** in the preview, image row's context menu or More Actions menu exports one captured
  image as its full-size PNG or original GIF. **Default Image Save Folder** in Settings → General
  sets the save dialog's starting directory, and each export uses the destination confirmed
  in that dialog.
- A single copied image file, including a screenshot tool's temporary file, remains a file reference.
  Its thumbnail and detail preview are generated in memory from the original while access is available;
  Pasket does not save a copy. Existing image file entries support the same previews. Once the original
  is removed or access expires, the row falls back to the default image icon and the preview is unavailable.
  These entries appear in both Images and Files filters.
- **Delete Unavailable Files** in the bottom-right More menu checks file references across the entire
  history, regardless of the current search or filter. It removes an entry if any referenced file is
  missing or inaccessible, while keeping original files, readable file entries, text, and saved images.
- **Auto Recycle Unavailable Items** in Settings → History performs the same check when you close
  the history window, at most once every **5 minutes** during an app session. It is off by default, including for existing
  installations. Toggle it and choose **Apply Limits** to save; the first check runs on the next close.
  Copying, startup, and hourly or wake maintenance do not trigger this file scan. Checks cover the
  entire history, regardless of search or filter. Manual **Delete Unavailable Files** remains available
  during the cooldown. History age, count, and storage limits keep their existing cleanup schedule.
  This also removes references to temporarily inaccessible files, such as files on disconnected drives.
- Up to 100 file references can be recorded together. Pasket retains paths and read-only
  security-scoped bookmarks when the system grants access, allowing those file references to be
  reopened after relaunch. Existing ordinary bookmarks are upgraded while accessible entries are
  checked, previewed, or copied; refreshed bookmarks are saved with history.
  Debug and Release enable App Sandbox, app-scoped bookmarks, and user-selected read/write access
  for the system save dialog. File references still use read-only bookmarks. Pasket displays the
  original size when known and copies file URLs.
  Groups of files and other file types remain references without a backup of their contents. If an
  original is deleted or can no longer be read, the entry is marked **File unavailable** and cannot
  be copied. Its name and path remain visible; copy the original file again or delete the history
  entry. Access is handled automatically, without folder authorization settings or a restore-access
  prompt. A readable file that cannot be previewed shows **Preview unavailable** and can still be
  copied. Deleting history never deletes the original files.
- By default, keep up to **2,026 entries**, **50 MiB of text bodies**, **500 MiB of images including
  thumbnails**, and **60 days of history**. Settings → History lets you change each limit or choose
  Unlimited independently. These retention limits and the per-copy text length limit are shown together,
  with current record count and text/image usage beside their inputs. Custom input fields align
  numbers and units in fixed columns. Click anywhere in the input surface, including its unit label
  and padding, to start editing.
  Clicking outside an input or pressing Return dismisses input focus. Unsaved edits are labeled,
  and Apply Limits uses the shared accent fill when valid changes are ready to save.
  Text storage includes text, links, and email bodies. File groups count as one entry; their original
  file sizes are excluded. Single-entry collection limits still apply.
- Cleanup first removes expired entries, then the oldest text entries when text storage is over its
  limit, then the oldest images when image storage is over its limit, and finally the oldest remaining
  entries when the record count is over its limit. Age and eviction order use the latest copy time;
  copying an entry renews its age, while searching or viewing it does not. Days are elapsed 24-hour
  periods. An incoming image that cannot fit its entire image budget, including its thumbnail, is
  skipped with a notice without evicting existing history.
- History limit edits remain drafts until **Apply Limits**, even across category changes and searches.
  Closing Settings with an edited draft asks for confirmation. If applying would delete anything, a second
  confirmation shows the number of entries and estimated storage to release, with both numbers in
  bold accent color. **Cancel** keeps the draft and leaves saved settings and history unchanged;
  **Apply and Delete** saves the settings and deletes the confirmed entries in one transaction.
  If the affected entries or storage estimate change before confirmation, review and confirm the
  updated impact again. Restore Defaults only changes the draft and also requires Apply Limits.
- Cleanup runs at startup, after history writes, when limits are applied, every hour while running,
  and after waking from sleep, including while collection is paused. Upgrades without saved history
  limits keep existing entries and ask for review in Settings if adopting the defaults would delete
  anything; automatic cleanup remains disabled until limits are applied. If no deletion is needed,
  the defaults are adopted automatically.
- Saved image files are removed only after updated history is written successfully. Deleting,
  clearing, and skipping oversized entries leave the system clipboard unchanged. Folder grants and
  original files are retained. Text and image quotas measure saved content; database metadata,
  indexes, and free pages add overhead. Cleanup estimates include saved database record contents
  and existing image files, excluding original files, shared images, and in-flight imports. Substantial
  database free space is compacted after successful writes.

## iCloud Drive sync

Under **Settings → General → iCloud**, **Sync Clipboard History** defaults to off.
Each Mac stores the switch in UserDefaults. Enabling sync opens Pasket’s
sole iCloud Documents container via `url(forUbiquityContainerIdentifier: nil)`
on the sync actor. GitHub and TestFlight builds share
`iCloud.com.acehinnnqru.pasket`. The Debug bundle ID gives Debug builds a
separate container. Live sync requires a matching signed build and profile.

Pasket creates `Clipboard/` at the container root, outside the user-visible
`Documents/` directory. It never prompts for a folder or imports files from
previously selected folders. It checks for changes on startup, after local
changes and every 15 seconds. Pausing collection, entering Debug Mode or turning
off sync stops the checks. Re-enabling sync picks up unseen records. macOS
controls when iCloud Drive transfers the files.

Pasket maps the opaque iCloud identity token to a local UUID in UserDefaults.
The `sync_events.folder` column stores this UUID for pending uploads and removals.
Switching accounts cancels the active sync and selects the new account’s queue.
With no identity token, new copies stay local. With a known identity but an
unavailable container, Pasket queues eligible copies and retries automatically.
Settings shows access errors and offers **Retry**.

Each new eligible capture gets a random event ID. A separate binary property
list named `<UUID>.pasketclip` holds the capture time, source app, device ID
and either the full text with its optional confidential marker or the saved
image. File references, confidential images, OCR results and thumbnails stay local.
The transfer limit is 20 MiB per payload plus 64 KiB for the encoded record's
overhead.

Each installation keeps a random device UUID in UserDefaults. Its
`<device UUID>.pasketdevice` file contains its display name in UTF-8. Each
sync checks the current macOS computer name unless the user has entered a
Pasket-specific **Device Name**. Clearing the field restores the system name.
Receivers cache names by ID for offline use. A name change updates the labels
on existing copies without rewriting their files or altering their timestamps.
Local copies and copies awaiting a name show just the source app.

**Settings → Appearance → History rows** controls how Timeline and Management
show the app and device. Both default to **Name** and can independently use
**Icon**. The choices are local and leave search, source filters and preview
metadata unchanged. Each receiving Mac keeps device IDs in discovery order,
sorting IDs already cached on upgrade or first seen in the same sync together.
This order assigns eight cloud colors in rotation and keeps existing colors
stable across renames, new arrivals and restarts.

**Skip Passwords** applies at capture, before sending a pending copy, and when
receiving a copy. Each Mac uses its own setting. When enabled, it skips text
marked confidential or matching the password detector. A skipped event stays
skipped if the filter is later disabled. The switch leaves existing history
and previously published files in place. When disabled, the original text
syncs even with **Mask Passwords** on. The receiver preserves the confidential
marker for local display and paste. It applies its own masking preference and
shows the same one-time notice as for local captures.

SQLite version 3 adds `sync_events`. The capture transaction queues the event
after checking the saved confidential marker, including for offscreen duplicates.
The sender removes its file when a copy is superseded, deleted or evicted by
retention. Receivers retain the event ID after deletion so an old file cannot
restore a removed entry. Each Mac applies its own exclusions and retention limits.
Newer copies win by fingerprint. Imports bypass clipboard writes, paste queues,
recent batches, usage statistics and outbound sync.

The [general pasteboard](https://developer.apple.com/documentation/appkit/nspasteboard/)
participates in Universal Clipboard automatically. While sync is on, the monitor
checks the [remote clipboard marker](https://nspasteboard.org/) before requesting
any payload. This avoids triggering a Handoff fetch or treating a remote copy
as a local one. The marker is a best-effort signal. macOS exposes no public
API to identify the device behind a Universal Clipboard item.

For a two-Mac check, use fictional data and signed builds on Macs with the same
test Apple Account and iCloud Drive enabled. Try a GitHub build on one Mac and
TestFlight on the other. Enable Handoff and turn on sync on both Macs. Verify
that no folder picker appears. Copy text and an image on the first Mac.
Confirm one history entry per copy on the second Mac and test normal system
paste independently. Rename the first Mac in Pasket and check that earlier
copies on the second Mac show the new name. Clear the field to restore
the macOS name. Pause and resume, then turn sync off
and verify that a new local copy produces no sync file.

## Local storage

History uses a versioned SQLite database (`history.sqlite`) and a separate `Images` directory under
the app's Application Support/Pasket directory inside its sandbox. The system SQLite library is
used without third-party dependencies or network services. Timeline initially reads an ordered
index of IDs, dates and image-preview flags for all matches and 50 summaries, with at most
500 characters of text per row. Timeline builds its groups in memory. A read-only aggregate
of the existing kind, image and source columns supplies filter counts.
`ClipboardHistoryLayout` reserves the complete document height, including date headers, before
further summaries load. Timeline and Management share `HistoryTimeline` and a viewport layout
that places each row at its indexed position. The view reserves an extra 132 points (one
Management image strip) on each side and recenters after scrolling 66 points or changing height.
It requests pages covering an extra 264 points on either side to reduce placeholder
updates when crossing page boundaries. Keyboard reveal and search expansion use the exact
visible bounds. Rows shared by successive ranges reuse their views until the
parent supplies a new row builder or an observed value changes. Pending hover requests update
the preview delay separately from the displayed panel.
Each history button receives its own focus, selection and mark state. SwiftUI can reuse
unaffected buttons when focus moves. Changes to the item, password masking, availability,
thumbnails and query still update their rows. Each window keeps its own selection, scroll position,
page requests and cache of up to 32 recent thumbnails. Requests for the same thumbnail share
one decode. The row observes its own image so loading a thumbnail leaves other buttons alone.
During a Timeline search, the viewport can reuse a text row at the same result index.
Commands, thumbnails and accessibility labels use the current item's identity. Image strips,
date headings and Management rows keep their original identities.
Dragging the native scrollbar to an unloaded position reads the corresponding
50-item pages directly by ID. This avoids repeating the search and aggregate queries or
reading intervening pages. The document keeps its original height as summaries arrive.
Concurrent requests for the same page share one read, cancelled viewport tasks do not cancel that
shared read, and results from obsolete queries or writes are discarded. Failed rows offer Retry.
Selection caches the ordered IDs, offsets and loaded IDs until summaries or result references
change. Keyboard navigation and Shift-selection include unloaded gaps. Newly captured items
remain selectable ahead of the saved results until their write completes.
Selected ranges load their summaries before batch actions become available. Copying resolves
all selected identities against full saved records. Reloads refresh retained summaries by identity.
A new search or filter starts with 50 summaries. The input shows edits immediately.
The store starts a read as soon as pending saves allow and keeps the previous highlights
until the corresponding results, selected item and new highlight query can be published
together. A newer request supersedes an older read.
On dismissal the store clears the query and
source filter. When the opening criteria differ, it starts restoring the first page and the
first item's detail while the panel is hidden. It remembers the type filter at dismissal so
that reopening can recheck the current preference and elapsed time. A quick reopen can use
the pending read if the criteria still match. New queries and writes invalidate obsolete reads.
Reopening resets the viewport and reuses the first page when it is current. The layout is
reused across view updates while the ordered references and local calendar stay the same.
Day labels update separately.
Search covers all saved records and their complete bodies, including records outside the
loaded pages. Whitespace separates keywords. Every keyword must match, in any order, across the
title, body, source app name, or bundle identifier. Literal matching remains Unicode-aware and
ignores case and diacritics. The SQLite matcher decodes fields on demand and can finish on a
literal title hit. A single keyword cannot combine characters from different fields or cross
Unicode newline boundaries. Multiple keywords may match different lines or fields.
This applies equally to text and newline-separated file paths.

For histories of 128 to 65,536 items, a dedicated SQLite connection builds a candidate
index in memory after 200 ms of quiet time. It opens the existing database with the same
file access mode as the writer and uses `PRAGMA query_only` to prevent writes. It releases
its read lock every 128 items.
Each bitmap records which rows contain a character or an adjacent pair, including data
from source fields and OCR. Literal search intersects both kinds of bitmap. Initials and
fuzzy search only require individual characters. The original matcher checks every candidate,
so collisions and matches across line boundaries cannot introduce extra results.
The bitmaps use up to 16 MiB. No additional text index is stored on disk.

The index covers ASCII letters and digits and basic Han ideographs. Rows with unsupported
Unicode or fields over 16 KiB always reach the matcher. Queries outside the supported alphabet,
small or very large histories and cold or stale indexes use the normal database search.
The reader checks SQLite's data version and file identity before using indexed row IDs.
Writes invalidate the index, including changes from other connections and OCR updates.

**Search Text in Images** is off by default. Enabling it queues newly copied static images
after history saves them. **Index Existing Images** queues older saved images separately,
with progress and pause or resume in Settings. Jobs resume after relaunch and prioritize new
captures. A single utility task runs Vision on device, and backfill waits for foreground
history activity to finish before claiming another image. The matcher uses completed OCR text for
literal keywords, including keywords combined with source metadata. It merges refreshes
into the active search. Duplicate images reuse completed recognition, including empty
results. Start another backfill to retry failed recognition. The index is cleared when
the feature is disabled. Deleting an image or
removing it through retention removes its recognized text, and discovering a missing
image withdraws its OCR match. OCR text is stored separately from the original image payload.

VisionKit Live Text in the selected static preview runs on demand, independently of search.
Drag over text and press Command-C to copy it. The bottom **Paste** action uses the
original image. Devices without Live Text support use the ordinary image preview.

Search loads progressively: first literal phrases and keyword matches, then word initials, then
bounded ordered subsequences (`hlo` matches `hello`). Each level scans the complete filtered history
before pagination. An empty level automatically falls through to the next nonempty level. Otherwise,
scrolling to the end, pressing Down past the last result, or choosing **Find broader matches** loads
the next nonempty level. Earlier identities keep their order and selection, and stronger matches
are not duplicated. Changing the query, filter, or reopening starts again with literal matches.
The reserved scrollbar range covers the levels discovered so far, not undiscovered broader matches.

Word initials recognize whitespace, punctuation (including underscores and hyphens), camelCase,
and acronym boundaries: `lp` matches `LOKI_PHRASE` or `lokiPhrase`, and `xp` matches `XMLParser`.
Initials may skip words, but total skipped source characters cannot exceed 12 times the keyword
length, and no step may skip more than 24 source characters. Ordinary subsequences may skip at
most as many characters as the keyword contains (at least 50% match density), with no individual
step skipping more than three characters. Counts use Unicode grapheme clusters after folding for
ordinary subsequences; initials retain their positions in the original line. These limits apply
to every field and every query, including punctuation, without file-specific matching rules.

Timeline and Management sort matching records by copy time, newest first, before
pagination. Expanding a search can insert newer matches above the current selection.
The matcher runs on existing text and stays active for the connection's lifetime.

For a single keyword, a database matcher remembers up to 128 rejected lines
of at most 2 KiB each, keyed by exact UTF-8 bytes. This avoids repeating work
on common source metadata and text shared across records. The cache belongs
to one query at one match level. It never includes OCR text and is discarded
when SQLite releases the matcher. Multiple keywords can match across lines,
so a failed row cannot exclude those lines from subsequent rows.

After a literal miss, the matcher checks whether a single keyword could occur
in order before building search fields. This shortcut only rejects ASCII
lines with unambiguous case folding. Non-ASCII characters and locale-sensitive
capital I defer to the full matcher. The initials pass keeps original character
positions and skips constructing the ordinary subsequence array.

Collection, deletion, copy-time updates, and settings changes update individual database records
in serialized transactions. Retention limits apply to the complete database. File bookmarks are
stored with their history entries; legacy folder grants are ignored and omitted when settings are
saved. Quitting waits for queued writes; failed writes show a retry action and require a choice before quitting
with unsaved changes. Media cleanup runs only after database changes commit successfully.

On first use, an existing version-1 `history.json` is validated and imported in one transaction,
including identities, timestamps, source metadata, image references, and pause state.
The original JSON is left unchanged, and subsequent launches use the database without reimporting
it. This retained JSON describes the history at migration time; image files continue to follow the
active database's retention and deletion rules. A damaged or unsupported database or legacy history
is left intact, and collection stops until it can be loaded. An existing database is never replaced
by a fallback import from JSON.

## Validation

[CI](../.github/workflows/ci.yml) runs **Build and test** when a pull request
moves from draft to **Ready for review**. Open the PR as a draft and click
**Ready for review** in its merge box when the changes are ready to test.
The run tests the proposed merge commit and reports its result under **Checks**.

If a new commit is pushed after marking the PR ready, the required check waits
for a result on the new commit. To start CI again, select **Convert to draft**,
then **Ready for review**. Marking a PR ready also requests reviews from any
code owners. A new run cancels an in-progress check for the same pull request.
[GitHub's pull request stage guide](https://docs.github.com/en/pull-requests/how-tos/create-pull-requests/changing-the-stage-of-a-pull-request)

The workflow uses read-only repository permissions. It checks release tooling,
runs the core suite, and compiles the complete Debug app and the direct Release
variant without signing using Xcode 27.1. To validate a branch outside a pull request, use **Actions → CI →
Run workflow** and select the branch. Use the PR's **Ready for review** trigger
to satisfy its required check.

### README screenshots

The [feature tour](../README.md#features) supplies the feature descriptions and
images for the personal site. Read from `## Features` up to the next level-two
heading. Each `###` heading has one paragraph and one Markdown image with alt
text. Keep image paths stable so a site can use the filename to identify a
feature even when its title changes. Copy [docs/images/](images/) from the
same revision as the README to preserve relative paths, including the app icon.
Keep detailed instructions in the [user guide](USAGE.md).

From the repository root on a Mac with Xcode, Metal and a desktop session,
run [render.sh](screenshots/render.sh) with the image names you want to replace.

```sh
docs/screenshots/render.sh history management
```

Omit the names to refresh the full set. The script builds the unsigned Debug
app and [renders its views](screenshots/Render.swift) offscreen in light mode
with the default Liquid Glass appearance. Core Animation composites the window
layers over a fixed background based on Pasket’s Aurora colors using Metal.
This gives the native glass a backdrop to sample without capturing your desktop
or requiring Screen Recording permission. Window shadows are simulated. The
display scale and macOS transparency settings can affect the result.

The renderer uses fictional entries, a temporary database, separate preferences
and a private pasteboard. The sync example has no iCloud connection. The script
copies the app icon from the asset catalog and checks the generated filenames
against the README before replacing any images.

When adding a feature, add its example to the renderer and reference its PNG
in the same change. Inspect the rendered README for clipping, readable controls,
accurate captions and sample data. Check that the glass picks up the wallpaper,
the preview and menus are visible, and switches in the on position show the
accent color. Refresh only affected images when possible because dates and
version labels follow the current build and day.

### Testing direct updates

Normal Debug and TestFlight builds omit the updater. Only the GitHub packaging
script defines `PASKET_DIRECT` and links Sparkle. Its installer and downloader run
as XPC services so the clipboard app needs no outgoing network entitlement.
Automatic checks start enabled and automatic installation starts disabled.
Sparkle persists those settings. Pasket saves **Include test updates** separately,
carrying over the previous beta choice on upgrade. On a fresh installation,
test builds enable this setting and stable builds leave it off. Both manual and
scheduled checks always include stable releases. Enabling the switch also allows
the Sparkle `test` channel. The choice survives installation of a stable update.
Build numbers order updates even when the marketing version is unchanged.

The direct build uses `SPUUpdater` with a [custom user driver](../pasket/AppUpdates.swift).
[UpdateSession](../pasket/UpdateSession.swift) pairs each prompt with the corresponding
Sparkle reply. The [update window](../pasket/UpdateWindowView.swift) shares the Dock
icon, accent, appearance and motion preferences with the other windows. Scheduled
offers open in the background. Choosing **View Update** in the menu brings the same
window forward. Sparkle handles the feed, download, verification, installation and relaunch.

Check both a manual and a scheduled offer, then try Escape and Command-W at each stage.
Closing cancels a manual check or download, defers an offer, and hides progress during
extraction or installation. Once the update is ready, closing leaves it queued for
installation on quit. **Cancel Update** cancels the pending installation without skipping
the version. Verify that a long changelog scrolls independently and that changing
automatic installation in either window updates the other.

To reproduce the extra CI checks locally, run these commands from the repository
root after the standard unsigned Debug build. They use temporary test material
and do not publish anything.

```sh
export SPARKLE_DIR="$PWD/.build/sparkle"
bash .github/scripts/prepare-sparkle.sh
python3 -B .github/scripts/test_updates.py
SPARKLE_PUBLIC_KEY="$(openssl rand -base64 32 | xcrun swift .github/scripts/sparkle-public-key.swift)"
export SPARKLE_PUBLIC_KEY
tag="$(python3 .github/scripts/version.py read | plutil -extract tag raw -o - -)"
bash .github/scripts/build-direct.sh .build/direct "$tag" CODE_SIGNING_ALLOWED=NO
bash .github/scripts/verify-store.sh .build/DerivedData/Build/Products/Debug/pasket.app
```

The test public key cannot authenticate production updates. For a real update
test, follow the [release guide](RELEASING.md#updates-for-github-downloads).

### Runner setup

The macOS workflows run on the GitHub-hosted `xcode-27` image. Jobs that use
Xcode set `DEVELOPER_DIR` to `/Applications/Xcode_27.1.app/Contents/Developer`
and check the version before testing or building. `xcrun swift test` uses the
Swift toolchain from that installation. When upgrading Xcode, update the
selected path and version checks together.

Each signing job runs in its own hosted environment and uses a temporary
keychain. See the [release guide](RELEASING.md) for the required signing secrets.

### App benchmarks

Run `python3 Benchmarks/run.py` on a logged-in Mac for an isolated Release build,
five fresh launches per history size and twenty samples per warm workload. The
benchmark opens real windows and takes keyboard focus. See the
[benchmark guide](../Benchmarks/README.md) for the fixtures, measurement boundaries,
shorter runs and interpretation of the JSON results.

Run `python3 Benchmarks/render.py --scroll-only` to compare native scrolling in Timeline
and Management with the same input rate and synthetic data. This measures main-thread
work without taking keyboard focus or capturing screen frames.

Run `python3 Benchmarks/render.py --gpu` separately for Timeline scrolling, arrow
navigation, search changes and image preview switching. Keep the Mac unlocked and
the windows visible. The [rendering guide](../Benchmarks/RENDERING.md) distinguishes
window frames from main-thread callbacks and explains how to interpret missing
GPU samples. All view probes are conditional on `PASKET_BENCHMARK`.

### Profiling history opens

Record the Pasket process in Instruments with Time Profiler and a Points of Interest track.
Filter the signposts to subsystem `com.acehinnnqru.pasket`. Open and dismiss the panel one time
per sample, leaving enough time for background work to settle. Record the first opening separately
from repeated openings of an existing panel. Keep the history and build configuration consistent
across runs, and compare reopening unchanged history with reopening after a search, filter change,
or new copy.

- `History Panel Show` measures the synchronous AppKit opening path through the return of
  `makeKeyAndOrderFront`. `newPanel` distinguishes construction from reuse of the panel instance.
  Later SwiftUI rendering and asynchronous store work can continue after this interval.
- `History Presentation Result` records the store's decision when opening. The status is
  `reused`, `reload`, `debug`, or `unavailable` while startup or storage prevents a reload.
  A `reload` can continue a matching read started at dismissal.
- `History Layout Build` measures the construction of scroll geometry and records the reference
  count. A view update that reuses geometry produces no build interval.
- `History Result Snapshot` measures one database result read, including its identity/date index,
  summary reads, and counts. Its end records the number of references read and the outcome.
  The interval starts when the persistence actor starts executing the read.

For each opening, count layout and snapshot intervals in the same observation window and compare
their durations alongside the Time Profiler samples. An interval reports elapsed time. CPU time and
first visible frame latency require separate measurements. Signpost details contain counts and
operational status fields.

### Local checks

Run `swift test` for the core suite. Tests use isolated named pasteboards and temporary fixtures;
they do not read or overwrite the real clipboard. They cover text boundaries, deduplication,
full-body search and copy, classification, source persistence, pause/resume, restart, deletion,
retention, damaged history, images and thumbnails, storage failures, and file references. SQLite
coverage includes legacy migration, transaction rollback, incremental writes, pagination, searches
of unloaded bodies, Unicode matching, and stable identities when repeating an unloaded entry.
Retention coverage includes category-specific eviction, overlapping limits, unlimited settings,
confirmation previews, changed victims with identical counts and sizes, expiry during confirmation,
copy renewal, upgrade review, paused maintenance, and rollback that preserves settings and images.
Settings input tests repeatedly switch and edit four fields in isolated AppKit and SwiftUI-hosted
windows. Search and history limits use `SettingsTextField`, a native text field bridged into SwiftUI, so the
Settings window's shared TextKit 1 field editor handles editing. SwiftUI's `TextField` bypasses
the window's editor delegate and uses TextKit 2, where mouse selection while switching numeric
inputs has caused a main-thread hang. Other windows and secure text fields retain their normal editors.
Paste tests inspect the generated keyboard events and their AppKit modifier flags without sending
real keystrokes. They simulate delayed keyboard focus release, held keys, permission denial and
revocation, target exit, app switches, clipboard changes, reopening, task cancellation, and timeout.
Dock icon preference tests cover the defaults, unknown saved colors, persistence across relaunch,
applying a selection only after its preference has been saved, and independent Dock visibility.
Accent color preference tests cover the system default, unknown saved values, every color's
persistence across relaunch, returning to System, and independence from the Dock icon preference.
Motion tests cover the system setting in both modes, unknown saved values, persistence,
and independence from the surface style.

For the desktop smoke test:

- Open history from an editor. Click back in the same editor, click another Pasket window,
  and switch apps with Command-Tab, reopening history between checks. History and its preview
  should disappear immediately and leave focus at the destination. Clicking or resizing the
  preview should keep history open. Repeat with a Save Image sheet open and verify that the
  sheet stays usable. Cancel it and check that clicking outside dismisses history again.
- Open history, then switch desktops with a trackpad gesture and Control-Left/Right. The panel
  must not remain over the destination desktop during the transition, return when switching back,
  or pull focus back to the previous application. Repeat between desktops showing windows from
  the same app, with a history menu or sheet open, and with separate Spaces on multiple displays.
  Switching only another display's desktop must leave history on the unchanged desktop open.
  Reopen history on each desktop and over a full-screen app; it must appear on the invoking display
  without switching desktops, accept search input, and preserve normal Escape and paste behavior.
  Repeat with Reduce Motion enabled. A paste pending during a desktop switch must be cancelled.
- With at least 600 history entries spanning several date groups, drag the scrollbar directly
  near the bottom before scrolling through earlier pages. Its thumb size and range should already
  reflect all matches; loading summaries or thumbnails must not shorten it or move the visible
  rows. Loading placeholders should be replaced in place. Jump back and forth quickly and verify
  only nearby pages load, Retry recovers a failed row, and search/type-filter changes cannot show
  old results. Repeat with search results, a type filter, light/dark appearance, and Reduce Motion.
  Navigate up and down across an unloaded gap with arrows and Shift-arrows, and Shift-click across
  the gap; copying and deletion must include every selected entry. Confirm the focused row stays
  visible, date headers stay aligned, accessible row names remain readable, and reopening starts
  at the top. Resize the panel while scrolled near the end and check that the viewport stays usable.
- Choose **… → Delete Unavailable Files** and verify a green cleanup toast appears above
  the footer without moving the list or covering its controls. Repeat after it disappears, and
  while it is still visible, to check that the notification restarts. Verify hover pauses dismissal,
  the close button works, and light/dark appearance and Reduce Motion remain readable.
  Without paste permission, verify attempting to paste displays a native permission dialog with
  **Cancel** and **Open System Settings…**, and the latter opens Accessibility settings.
  Cancel and reopen history: no permission dialog or toast should appear until another paste attempt.
  Choose **Quit & Reopen Pasket** and verify the app returns with saved history intact and each
  configured shortcut triggers once. If history cannot be saved, Cancel must keep the app running without
  launching a replacement. Granting access and relaunching must not replay the previous paste.
  With clipboard collection denied, verify opening history remains quiet and the collection control
  or **Allow Clipboard Access…** menu action opens the permission dialog. Background polling must
  not reopen it after Cancel. Retry a failed history save and confirm its toast clears when storage recovers.
- In Settings → Appearance → Accent color, select each swatch and verify selections, buttons, the Dock icon
  preview outline, and the history collection indicator use that color. Reopen history and Settings,
  then relaunch to check persistence. Select System to restore the macOS accent and check light
  and dark appearance. Changing the accent must preserve the selected Dock icon.
- With another app in front, choose **Settings…** from Pasket's menu bar icon. Without clicking
  the window, press Command-F and type a query. Verify the text appears in Settings. Press Escape
  to leave search, switch back to the other app, and choose **Settings…** again. Verify the same
  window accepts Escape immediately and stays closed. Repeat with Show in Dock on and off.
- Open Settings and verify Show in Dock is off and no Dock entry appears on a fresh installation.
  Turn it on and verify the Dock entry appears immediately with Space Silver.
  Select each of the six icon previews; the Dock icon and selected preview should update immediately.
  Close Settings with Escape, Command + W, or the close button and verify the Dock entry remains.
  Click the Dock icon to open history; with Settings open, clicking it should bring Settings forward.
  Repeatedly turn Show in Dock off and on and verify the Dock entry updates immediately while
  the same Settings window remains visible, focused, and usable without losing its scroll position
  or unsaved history limit edits. Close Settings immediately after toggling; it must stay closed.
  Close and reopen Settings, then relaunch with each visibility option to confirm both visibility
  and the selected color persist. The P menu bar glyph
  must remain monochrome in light and dark appearance, including while changing icon colors.

1. On a fresh installation, verify missing clipboard access appears before missing Accessibility
   access, and already granted permissions are skipped. Deny access or return from System Settings
   without enabling it: the corresponding permission section must remain visible. Missing permission
   sections must be independent, and the shortcut guide must stay on the same page. Allow access
   and reopen: verify permissions and the saved shortcut are checked again, granted permission
   sections disappear, and shortcut setup is offered when no binding is saved and reminders are
   enabled. No clipboard collection should occur before setup finishes.
   Check the setup window in light and dark appearance: it must have no system title bar, use the
   same material and button styling as Settings, and move only when its header is dragged.
   Accessibility must show the reopen step and button without expanding anything, with no
   Check Again action. Enable access, reopen, and verify setup continues. Expand the clipboard
   permission help and verify all instructions and recovery controls fit without clipping.
   Record a combination and verify its keycaps stay visible without saving. Record another to replace
   the draft, then click Save Shortcut. Test registration conflicts and recovery without losing the
   draft. Saving or cancelling recording must return to the same guide without completing it.
   Continue without a shortcut and without checking Never ask again: confirm no binding is saved,
   and the guide returns after relaunch. Check Never ask again and Continue: confirm shortcut
   reminders stop after relaunch, while revoked permissions still show their sections.
   Existing saved shortcuts must be preserved and skip unnecessary shortcut guidance.
   Dismiss history and copy `Pasket interaction check 2000` from a text editor.
2. With Vim mode off, open history using your shortcut or the menu bar. Search should accept typing immediately.
   Enable Vim mode temporarily. Verify the navigation hints give way to editable keymaps
   below the switch. Assign **f** to Search and check that **Filter by type or app** changes to **i**.
   Choose **Control-1–9**, switch categories and search for `keymaps`. Verify the draft
   survived, click **Save Keymaps**, reopen and verify the keycaps and actions.
   Cancel an edit, reopen, restore defaults and save. Verify **j/k** move the selection without typing and
   **i** immediately followed by `jk1` enters all three characters without a click.
   Check Escape retains the query, then closes.
   On a multiline entry press **v**, move to the middle with **j/l** and start
   a new selection with **Space**. Extend it across a line break and swap ends
   with **o**. Check Return leaves the selection intact and Escape restores
   the list with the same focus and marks. Repeat with **y** and immediately
   press Return. Check only the selected text is pasted and appears first on reopen.
   Reopen from Insert mode and confirm it starts in Normal mode. Turn the wheel one tick
   and verify the preview stays put. Press **1** to select the former second row. Try a
   fast burst, reverse direction and check the new numbers. Verify **Control-D** and
   **Control-U** move four items with and without a paste queue. Check focus, marks
   and numbering at both ends. Open **f** and use a numbered option. Press **f** then
   **a**, move through the apps with **j/k** and press Return. Check the type stays set.
   Reopen with **f**, press **a** and verify the current app is in view. Check both ends
   wrap within the column. Press **t** to switch back and Escape to cancel. Reset with **r**.
   Test **j/k**, Return and Escape in the other menus. Disable Vim mode and
   reopen to confirm search focus returns.
3. Search `interaction check`, select the entry, and press Return.
4. With event-posting permission granted, confirm the panel closes, the item is pasted exactly once
   at the original caret or selection, and continued typing stays in that input without clicking.
   Repeat with double-click and **Paste**. Without permission, confirm the permission message appears,
   **Open System Settings…** opens Accessibility settings, and Cancel followed by Escape and Command + V still works.
   Grant permission and reopen history from the editor to retry; no delayed paste should occur.
5. Repeat with arrow-key selection, type filtering, Escape, and successive invocations. Escape and
   shortcut dismissal must restore the original input without pasting. Repeat in a browser input,
   a native text editor, and a full-screen app. Hold Return or modifiers, then switch apps or reopen
   history before releasing them; no stale paste should occur.
   Command-click separated rows, Shift-click across date groups, and Command-Shift-click to append
   a range. Extend and shrink with Shift-Up/Down, including across the first 50 loaded rows. Confirm
   plain arrows preserve mouse selections and Tab marks while moving focus, filtering drops hidden
   selections, and the numbers on marked rows follow Reverse Order. Check every separator with text,
   links, and emails, and paste multiple file
   entries into Finder. Paste three images together into an app that supports multiple clipboard
   images and check normal and reversed order. Verify Paste Queue remains available.
   Pin two long notes with **Options → Pin**, then select several images and press Option-P.
   Check that each entry opens in its own window, the notes show their full text, and the
   clipboard stays unchanged. Pin a mixed selection that includes an existing pin and
   verify its position and opacity are preserved. Close each window independently.
   Choose **Options → Share as Image…** for a long note. Press Option-S for multiple
   notes, three images and a mixed selection. Check the numbered order and
   password mask. Change backgrounds and verify that Copy Image,
   Save and the macOS share menu use the same picture. Cancel and check the selection.
   Choose **Options → Merge Images** for two images, then four. Check that history stays open
   with the new PNG selected and visible at the top, previewed side by side, then in a grid.
   Confirm no pin opens automatically. Press Option-P to pin the result and check that the
   clipboard still contains the merged PNG.
   Select the originals again. Open **Background** with Right Arrow, choose a gradient with
   Up/Down and Return, and merge. Check the gradient across the gaps and outer inset.
   Repeat with **Round Outer Corners** off and check that the PNG has square outer corners.
   Merge a square-cornered image with a rounded one and verify both retain their shapes.
   With **None**, turn on **Round Outer Corners** and check that the corners are transparent.
   Reopen the menu with a new selection and verify **None** is selected. Check that Escape
   returns from the backgrounds to the main menu before dismissing it.
   Switch to **Top to Bottom** and test Option-3 with reversed order.
   A missing file or image must leave the clipboard unchanged. Mixed types must offer
   Start Paste Queue as the primary action and explain why Paste Together is disabled.
   Start a queue in a text editor without a Paste Next shortcut: verify a shortcut prompt appears
   without changing the clipboard or editor. Cancel must preserve the selection without starting.
   Record a shortcut and choose Save & Start Queue: history must close and the first item must paste
   exactly once after the editor regains focus. A conflict must wait for explicit override.
   Failed registration must keep the prompt open without saving or pasting. Reopen or dismiss
   history during the prompt and verify no pending queue starts later.
   Skip for Now must also paste the first item and leave the shortcut unset. With a saved shortcut,
   Start Paste Queue must paste the first item directly without a prompt. Move between fields,
   then use Paste Next from the shortcut, menu bar, or reopened panel to paste the second item.
   Verify one item per press with no repeats while held. Switch apps and confirm the configured
   trigger stays the same.
   Clear the shortcut during an active queue: the old trigger must stop working, normal Command-V
   must remain unchanged, and menu/panel Paste Next controls must still work. Verify Settings has
   no automatic app-following or paste-fallback controls. Confirm completion and cancellation release
   the configured shortcut, progress and the next title update, and changing search or selection does
   not reorder the queue.
   Verify Cancel, copying new content while collection is paused, deleting a queued entry, quitting,
   missing files, and revoked Accessibility all stop the queue without skipping or delayed replay.
   Check multi-selection and paste-options layouts at minimum panel size in light and dark appearance.
6. With the search field focused, test Backspace, Delete, and Fn + Backspace with both empty and
   nonempty text; verify they only edit the search and never remove history. Press an arrow key
   or click a row, then verify the search caret stays visible and typing and deletion still edit
   the search. Use Delete Selected to remove one entry, and test both Cancel and Clear History
   in the **… → Delete All Entries…** confirmation. Check that **… → Settings…** opens Settings.
   Confirm typing resumes after each action and Return still copies. Check the custom **…** menu's
   placement above its button, hover feedback, arrow-key navigation, Return selection, outside-click
   dismissal, and Escape dismissal. Disabled Delete All Entries must be skipped by keyboard navigation.
7. In Settings, record a Delete Selected Item shortcut. Verify it deletes one selected entry
   while preserving the search text and caret, does not repeatedly delete when held, and does
   nothing in Settings or while a filter menu or confirmation is open. Test cancellation,
   clearing, and restoring defaults. Each change must wait for confirmation.
   Record the Show Clipboard History combination for Delete Selected Item.
   Choose Override Shortcuts and check that the confirmation names both actions.
   Test Cancel, Return and Escape separately. Each must keep both bindings and return
   to the same draft. Choose Override to move the combination to Delete Selected Item.
   Verify the change after relaunch.
   On a fresh profile, verify the menu bar opens Timeline. Set Show Clipboard History
   and check that a second press closes the panel. With the pointer outside the rows,
   reopen Timeline and verify the first preview appears after 350 ms. Check that it
   fades in only when motion is enabled. Repeat after closing during the delay and
   after searching. Search, expand matches and verify that time groups remain.
   Hover over a row for half a second to open a preview, then move to another row
   and check that the content changes without fading again. Verify the preview shows
   full content, the selected row stays put and the search field keeps focus.
   In Timeline and Management, check the arrow follows the last line of a wrapped
   web address when resizing. Hover to highlight the arrow or reveal the email
   envelope. Check that the background fades on exit without shifting the text.
   Drag through the arrow to select only the address, then click it to open
   the full URL. Include a query beyond the first 500 characters.
   Check a mail draft's recipient, revealing a file group in Finder and cancelling
   **Save Image…**. Confirm the clipboard is unchanged and Return still pastes in Timeline.
   Move out and back during the fade to verify the preview stays open. Move out
   again and check that it closes. With Reduce Motion, only the grace period remains.
   Browse quickly with arrow keys, then pin the preview with the eye or **Shift-V**.
   Check that the time gutter, image strips, selection and paste order stay in place.
   Drag and double-click each window edge and verify the widths after reopening.
   Check the secondary display and a narrower screen. Press Escape once with an
   automatic or pinned preview and verify both windows close. Enable **Keep Timeline
   preview open** and reopen history. Verify the preview appears immediately. Press
   **Shift-V** in Normal mode to unpin, check the switch turned off and reopen to verify
   automatic previews. Click the eye and check the switch turned back on.
   On a profile that previously used the two-column view, check that the shortcut
   and menu bar both open Timeline with the saved preview preference and widths.
   Clear the shortcut and check that menu bar access still works.
   Open Management from both entry points. Check independent search, group selection,
   date and source filters, preview and resizing. With disposable sample data, export
   several entries, confirm deletion and verify the paste panel reflects the change.
   Press Command + comma in the history search field to open Settings. Change Open Settings,
   verify the new binding works and the previous one stops working, then test clearing, restoring
   the default, overriding a conflict, and persistence after relaunch. Recording and confirmation
   dialogs must not invoke the settings shortcut.
   Check that the search icon has no resting frame. Click it or press Command-F, then
   click outside the empty field to collapse it. Search for **图片** and verify that General
   has one match and History has three. Filter the results, clear the query and try a term
   with no matches. Use Up, Down and Return to reveal a match. Verify that Escape
   dismisses an open picker before exiting search and restores the earlier scroll position.
   Escape closes Settings when there is no search, picker or pending edit. While recording
   a shortcut, Escape must cancel only recording and leave Settings open.
   Close Settings with its × button, move the pointer away, and reopen it with Command + comma.
   The close button must not flash or retain its previous hover highlight. Repeat by hovering
   another button and closing with Escape or Command + W; only the control currently under the
   pointer should highlight after reopening, and saved shortcuts must remain.
   With multiple displays, open history on each display and invoke Settings with both its shortcut
   and the **…** menu. Settings must follow history even if it was previously opened on another
   display. With history hidden, open Settings from the menu bar and check the pointer's display.
8. Copy fictional mixed-case samples with numbers and symbols and a short confidential
   sample. Check the one-time notice, masked rows, preview, pins, and queue, then paste
   the originals. Toggle **Mask Passwords** and check that existing items update.
   Enable **Skip Passwords** and confirm both kinds of new copies are skipped while an
   ordinary sentence and a link still appear. Pause collection, copy sample text,
   quit, and relaunch. Verify collection remains
   paused and saved history is usable. Resume collection and confirm only the next copy
   appears. Exclude a text editor, copy sample text, and switch apps immediately. Check
   that the copy is absent from history and copy counts. Remove the editor and verify a
   fresh copy is collected. Use fictional data for all privacy checks.
9. Using a trackpad, click and slightly drag both selected and unselected rows, select preview text,
   and interact with search, filters, and footer controls; the window should stay in place.
   In Settings, drag the header title and empty header space less than 8 points and release;
   the window should stay still. Drag farther to move Settings. The close button and settings
   controls must still work without moving the window.
10. Copy image files from different folders, preview and copy them, then quit and relaunch and repeat
    while access remains available. Confirm Settings and the file detail pane have no folder
    authorization or restore-access controls. Delete an original and confirm its preview becomes
    **File unavailable**, copying is disabled, and the entry's name and path remain visible. Delete
    that history entry and confirm other original files remain untouched.
11. Copy a readable file with an image extension whose contents cannot be decoded as an image.
    Confirm its detail pane shows **Preview unavailable**, copying still works, and no permission
    picker or restore-access prompt appears.
12. In Settings → History, verify the four retention limits are visible with their default values (2,026 entries,
    50 MiB text, 500 MiB images, 60 days), independent Unlimited controls, and active usage. Enter
    zero, a negative number, a fraction, or an overflowing value and verify Apply Limits is disabled.
    Reduce a limit enough to delete history and click Apply Limits. Verify the confirmation displays the
    entry count and estimated storage in bold accent color. Cancel with both the button and Escape;
    saved limits and history must stay unchanged, with the draft still present. Confirm with Apply
    and Delete, verify matching cleanup and persistence after relaunch, and test Restore Defaults.
    While confirmation is open, copy content that changes which entries would be deleted; the next
    confirmation must show the updated impact before anything is deleted under the new limits.
    Edit a value and verify that valid changes immediately highlight Apply Limits and show
    Unsaved changes. Search and switch categories, then return and check that the draft
    remains. Cancel the discard prompt and verify that no changes were lost.
    Click blank space between rows or in the header or footer. The input must lose
    its caret and focus border. Clicking another input must transfer focus normally, and clicking
    within an input must still support caret placement and text selection. Return dismisses input
    focus without applying changes. Restore Defaults remains a draft until Apply Limits is clicked.
    Verify that numbers line up across the inputs despite their different units. Clicking a
    unit label or input padding must focus that row's input; disabled Unlimited inputs stay inactive.
    Repeatedly switch directly between the inputs, select and drag over digits, and click their
    unit labels and padding. Editing and selection must remain responsive without a spinning cursor.
    Set Maximum text length to 2,001 and apply. Copy text at and above the new limit, and verify
    that the longer copy is skipped with the new limit in the notice. Lower the limit and confirm
    the previously saved text is still available after relaunch.

Core tests and a successful build do not establish that this desktop smoke test passed.

On October 19, 2026, the user verified the main desktop flow: Hyper + P opened the panel,
search found the entry, Return copied it and returned to the original app, and Command + V
pasted the expected content. That check predates automatic paste and the nonactivating focus fix;
the updated desktop checks above have not yet been reported.

## Structure

- `MyApp.swift`: menu bar entry and application scene.
- `AppSetup.swift`: permission ordering and persisted shortcut setup completion.
- `PasketMenuIcon.swift`: resolution-independent monochrome basket and P menu bar glyph.
- `DockIconPreferences.swift`: saved Dock visibility and icon color selection.
- `ApplicationController.swift`: panel, settings, focus restoration, and termination handling.
- `AppRelaunch.swift`: launches the current app again and waits for the previous process to exit.
- `ContentView.swift` covers search, filters, previews and history controls.
- `ClipboardShareView.swift` presents the share preview and actions.
  `ClipboardShareImage.swift` lays out and renders the PNG.
- `TimelinePreview.swift` manages dwell and pinning. `HistoryWindows.swift` hosts
  the nonactivating preview and applies the frames in `HistoryPanelLayout.swift`.
- `HistoryKeyboard.swift` defines the history keyboard modes and Normal-mode bindings.
- `PasketToast.swift` and `PasketToastView.swift`: shared notifications, recovery actions, and floating toast presentation.
- `SystemAccessController.swift`: permission dialogs requested by blocked user operations.
- `ClipboardModels.swift`: versioned records, classification, fingerprints, and limits.
- `ClipboardMonitor.swift`: polling, sensitive-type exclusions, and source estimation.
- `ClipboardCaptureFilters.swift` manages app exclusions, password matching, masking, and the first-match notice.
- `ClipboardFileAccess.swift`: file bookmarks, availability checks, and scoped access lifecycle.
- `ClipboardPersistence.swift`: SQLite history, migration, paged queries, image normalization, thumbnails, and cleanup.
- `ClipboardDatabase.swift`: system SQLite connection, bound statements, transactions, and Unicode search.
- `ClipboardSearchIndex.swift` filters candidate rows in memory before `ClipboardSearch.swift`
  checks literal, initial and fuzzy matches.
- `ClipboardStore.swift`: collection queues, retention, selection, copying, and management actions.
- `GlobalShortcut.swift`, `SettingsNavigation.swift` and `ShortcutSettingsView.swift` cover shortcut registration, settings navigation and search.
- `Tests/PasketCoreTests`: dependency-free core regression tests, runnable through SwiftPM.
