# Pasket Design Guidelines

## Purpose and status

Pasket uses compact macOS panels with quiet surfaces, clear hierarchy, and consistent
controls. Equivalent controls should share their geometry and behavior across screens.
Different roles, such as a control and its surrounding container, may use different sizes.
All dimensions in this document are logical points, not screenshot pixels.

This document records the implemented baseline for the history panel, Settings, Statistics,
Management, About, Pasket Update, setup, recording and confirmation dialogs, and notifications. The latest
shared component changes still need an in-app visual and interaction review. Treat these values as
the current implementation standard, subject to deliberate revision after review.

## Shared components

Reuse these components when adding or changing equivalent UI. Extend a shared component
when the change belongs to every instance; avoid copying its implementation into a new view.

| Component | Location | Responsibility |
| --- | --- | --- |
| `PasketShape` | [PasketShape.swift](pasket/PasketShape.swift) | Compact, control, card, menu and panel geometry |
| `ClipboardBackgroundSwatch` | [ContentView.swift](pasket/ContentView.swift) | Gradient samples for merging and sharing |
| `PasketBadgeStyle`, `ClipboardKindBadge` | [ContentView.swift](pasket/ContentView.swift) | Noninteractive badges for Setup and the item type in both history previews |
| `PasketButtonStyle` | [ContentView.swift](pasket/ContentView.swift) | Standard buttons and their interaction states |
| `pasketButtonIcon()` | [PasketShape.swift](pasket/PasketShape.swift) | Centered icon frame for buttons, independent of symbol dimensions |
| `PasketPicker`, `PasketPickerMenu`, `PasketPickerOverlay` | [ContentView.swift](pasket/ContentView.swift) | Single-selection dropdowns and their window-level presentation |
| `PasketPickerLabel`, `PasketPickerOption` | [ContentView.swift](pasket/ContentView.swift) | Shared dropdown triggers and options for Timeline, Management, Settings, and Statistics |
| `PasketCloseButton` | [ContentView.swift](pasket/ContentView.swift) | Window and notification close controls |
| `HistoryTimeline`, `HistoryButtonContent` | [HistoryTimelineView.swift](pasket/HistoryTimelineView.swift) | Shared Timeline and Management dates, groups, image strips and row labels |
| `HistorySourceIcon` | [HistoryTimelineView.swift](pasket/HistoryTimelineView.swift) | Source app icons for history rows, filters and the Management inspector, with the macOS generic app icon as a fallback |
| `PasketWindow` | [ApplicationController.swift](pasket/ApplicationController.swift) | Transparent, borderless windows that can take keyboard focus and stay open when the app deactivates |
| `PasketWindowHeader`, `PasketWindowIcon`, `onWindowEscape` | [PasketWindowViews.swift](pasket/PasketWindowViews.swift) | Draggable heading, icon, close button and Escape handling for standalone windows |
| `PasketMenuItemStyle` | [ContentView.swift](pasket/ContentView.swift) | Custom menu item geometry, colors, feedback, and selected traits |
| `PasketAppearance` | [AppearancePreferences.swift](pasket/AppearancePreferences.swift) | Shared, persisted surface and motion preferences across windows and sheets |
| `PasketSurface` | [ContentView.swift](pasket/ContentView.swift) | Main panel material, outline, and clipping |
| `ClipboardMenuSurface` | [ContentView.swift](pasket/ContentView.swift) | Custom menu material, outline, shadow, and opening transition |
| `SettingsToggleRow` | [ShortcutSettingsView.swift](pasket/ShortcutSettingsView.swift) | Settings switch size, alignment, title, and explanation |
| `SettingsControlRow`, `SettingsLabel` | [ShortcutSettingsView.swift](pasket/ShortcutSettingsView.swift) | Settings title and explanation layout for switches, pickers, shortcuts, and limits |
| `SettingsTextField` | [SettingsTextField.swift](pasket/SettingsTextField.swift) | Native search, device-name and numeric-input editing and focus, using the Settings window's compatible field editor |
| `SettingsSectionHeader`, `SettingsCard` | [ShortcutSettingsView.swift](pasket/ShortcutSettingsView.swift) | Settings headings and cards in About, setup and sheets |
| `ShortcutKeycap`, `ShortcutKeycaps` | [ShortcutSettingsView.swift](pasket/ShortcutSettingsView.swift) | Individual keycaps and keyboard shortcut groups |

Some helpers are file-private. If another screen needs one, expose or extract the shared
component instead of introducing another independent definition.

## Shape hierarchy

| Role | Radius | Implementation and use |
| --- | --- | --- |
| Compact element | 6 | `PasketShape.compact`: keycaps and small numbered markers |
| Control or selectable item | 8 | `PasketShape.control`: buttons, input outlines, menu items, history rows, and Dock icon options |
| Grouped content | 10 | `PasketShape.card`: About, setup and sheet cards, including the shortcut recording area |
| Custom menu container | 14 | `PasketShape.menu`: control radius plus the 6-point `menuInset` |
| Main panel | 20 | `PasketShape.panelRadius` for `PasketSurface` and sheet-presenting window frames |

Shared shapes use `RoundedRectangle` with `.continuous` corners. Use the same shape
for an element's background, border, and rounded hit region. Hover, focus, selection,
and press states must not change the corner geometry. Dock icon options use the same
control shape for the selected outline and hover background; their full label remains
clickable, including the caption.

History, Settings, Management, and setup use the same continuous corners on their borderless
window frames. AppKit places the sheet dimming overlay alongside the SwiftUI content,
so clipping their common parent keeps all four corners transparent while a sheet is open.

Custom menus use `PasketShape.menuInset` on all sides. Keep the outer radius derived
from the item radius and inset so changes preserve the relationship between the curves.

Native switches, checkboxes, and system context menus retain macOS geometry.
Dropdowns use the shared control shape for triggers and option highlights. Their menu
containers use the menu shape and `ClipboardMenuSurface`, sharing the material, outline,
and shadow of paste and more-action menus.
Accent-color swatches remain circular, and status pills may use a capsule. Do not force
these semantic shapes into the rounded-rectangle scale.

Use `PasketBadgeStyle` for the Setup and preview type badges. Its capsule uses
11-point medium text, 8-point horizontal padding and a 22-point height to keep
content steady when the symbol changes. Use a neutral primary fill at 0.08 opacity
on Liquid Glass for contrast and 0.045 in Classic. Keep Setup secondary and use
primary text for the preview type with a 4-point gap after its symbol.

Existing specialized surfaces are outside the shared shape migration:
toast cards use 14 points with a 9-point icon background; chart
bars have their own geometry. These are existing local treatments, not additional defaults
for ordinary controls. Reassess them when changing those components and document any
new shared role here.

## Standalone windows

Settings, Statistics, About, Pasket Update and Management use a transparent `PasketWindow` with a single
`PasketSurface`. The content header provides the window title, drag region and close button.
Keep the AppKit title for window identification without adding a second visible title bar.
Use `PasketWindowHeader` for a heading and optional subtitle with a 4-point gap, an 18-point leading
inset, 12-point vertical insets and a 14-point trailing inset for the close button.
Use a 16-point secondary symbol in a 20-point column, 10 points from the title.
Keep interactive controls outside `PasketWindowDragRegion`. The single-line Settings header
reserves 54 points for its drag region and expandable search field. Place header
accessories 6 points from the close control to group the two actions.

About uses the 420-point dialog width and sizes its height to the content. Use the
standard information symbol in the header so its title aligns with Statistics.
Group the 64-point Dock icon preview, selectable version details and small prominent
GitHub link in one `SettingsCard` with 12-point padding and spacing. Use the dialog
content insets of 18 points horizontally and 16 vertically. Let the version wrap in
`SettingsLabel` and show the build number or release date on a second line when available.
Omit that line and its gap when neither is available.

[Pasket Update](pasket/UpdateWindowView.swift) follows About's 420-point width, 64-point
Dock icon, status card and content insets. Keep the status or progress beside the icon
and the actions in a fixed footer. Use the same automatic installation row as Settings.
Release notes use selectable 13-point text with 4 points of line spacing. Let short
notes fit their content and give longer notes up to 420 points before scrolling.
Leave 16 points above and below the window within the current screen's visible frame.
On smaller screens, shrink the notes viewport first so the version, preference and
actions remain visible. With reduced motion, show status text in place of
indeterminate progress and retain measurable progress.

## Settings layout

Settings uses one 600-by-520 `PasketSurface`. Keep the draggable title and
window controls above the two columns and the contextual footer below them.
A thin vertical divider separates the fixed category sidebar from the scrolling
content. Flat groups with headings and subtle row dividers leave room for
explanations and controls beside the sidebar.

| Relationship | Points |
| --- | --- |
| Header | 54 high, 18 leading, 14 trailing by the close control |
| Sidebar | 160 wide, 8 inset, 3 between category buttons |
| Category button | 34 high, 16 icon column, 8 between icon and title |
| Scroll content inset | 18 horizontal, 12 vertical |
| Between sections | 24 normally, 12 between search groups with breadcrumb headings |
| Section heading to rows | 6 |
| Row inset | 10 vertical, 9 for shortcut rows with taller keycap buttons |
| Setting title or title row to explanation | 4 |
| Between supporting blocks in a row | 12 |
| Footer | 46 high, 18 horizontal inset |

Use `PasketButtonStyle(isActive:)` and the selected accessibility trait for the
current category. General rows have a 28-point control-shaped icon tile and
10-point gap. Start dividers under the text, inset 38 points for these rows and
28 for shortcut rows. Align switches and controls to the trailing content edge.
Let explanations wrap. Arrange the six Dock icon choices in three columns to
keep 64-point previews and captions legible within this narrower content area.

Keep Settings search collapsed to a magnifying glass with no resting fill or
border. Clicking it or pressing Command-F reveals a focused 226-by-28 field
next to the close button, leaving room for the title and drag region. Respect
Reduce Motion when revealing the field. Collapse an empty field on focus loss.
Reuse the same editable rows in results, with category counts in the sidebar
and matching title text highlighted. Up and Down navigate categories, or matches
when typing a query. Return reveals a match in its category. Escape dismisses
a picker first, then exits search and restores the previous page and position.

Keep history limit drafts at window scope. Mark unsaved changes beside History
and its section heading. Keep Apply Limits in the fixed footer while editing
limits so long pages never hide the action. Restore Defaults affects all limits
and is available on the full History page. Ask before closing with edited limits.

Use `SettingsToggleRow` for Start at Login, Show in Dock, automatic cleanup, and equivalent
Settings switches. It defines:

- A leading title and a trailing native switch, vertically centered in a title row with
  a minimum height of 24.
- `.toggleStyle(.switch)`, `.controlSize(.small)`, and `.fixedSize()` on the switch.
- A 12-point horizontal stack spacing and a spacer with a minimum length of 12.
- An explanation below the title row, separated by 4 points.
- A full-width layout with insets supplied by the containing row or sheet card.

Use one **Show Clipboard History** shortcut to open Timeline. Keep the search field
and filter controls together. With a single history view, the space previously
used by the view switcher is available for search and navigation hints.
Management opens as a separate window from the menu bar or More actions.

Use the space below **Vim mode** for either the standard navigation hints or
the editable Vim keymaps. When the switch turns on, bring the switch and
first group of keys into view together. Keep all groups in the Settings scroll
view so the list has one scroll position. Use flat sections, the shortcut row
insets, shared keycaps and aligned reset buttons. Disable resets for unchanged
defaults. Keep recording feedback and draft actions in the fixed footer so
they remain available while scrolling. Mark pending edits in the sidebar and
section heading and keep them across searches and category changes.

Do not mix a standalone labeled switch with a manually aligned switch row for equivalent
settings. Keep native checkboxes for inline choices such as Unlimited; they serve a
different layout role and do not need to become switches.

Use `SettingsControlRow` for a title with a trailing control and an explanation below,
including switches and the type-filter picker. Use `SettingsLabel` for stacked title and
explanation text beside a shortcut or numeric input. Both use 13-point medium titles,
11-point secondary explanations, and a 4-point gap. Additional notes remain
separate blocks with 12-point spacing. Use `PasketPicker` for dropdown controls.

When a settings title and control explain the action, omit the explanation and its gap.
For limitations such as source detection in Excluded Apps, place a secondary
`exclamationmark.circle` beside the title at the title's font size. Give the symbol
4 points of padding for a larger hover target. Use a descriptive accessibility label
and native help so the same details are available on hover and through VoiceOver.

## Setup and dialog layout

Setup and shortcut-recording panels share the horizontal alignment of Settings.

| Region | Insets or spacing |
| --- | --- |
| Header and footer | 18 horizontal, 12 vertical |
| Content | 18 horizontal, 16 vertical |
| Setup sections | 24 between sections |
| Setup introduction, card, and supporting blocks | 16 between blocks |
| Setup card rows | 12 on each side |
| Recording content blocks | 12 between blocks |
| Standalone cleanup and shortcut override confirmations | 18 on each side, 16 between blocks |

Both confirmation panels are 420 points wide. They have no separate header or footer
bands, so a single inset applies to the title, explanatory content, and actions.
The shortcut override panel emphasizes **Cancel** as the safe default and keeps
**Override** red because it clears another action's binding. Setup permission-row dividers
start at 44 points: 12-point inset plus a 22-point number marker and a 10-point gap.
The recording area's 64-point height remains a deliberate content presentation size.
Setup section introductions may use 18-point headings to explain a step; they are not
ordinary setting labels. Statistics retains its chart-oriented content layout and
18-point content inset, while its navigation actions use the standard button style.
Its Copies and History opens page controls reuse `PasketButtonStyle(isActive:)`, with
selected accessibility traits, a 10-point gap, an 18-point horizontal inset, and a
16-point top inset. Both pages share the same summary, date controls, chart, and daily list
layout; the page controls stay above the scrolling content for stable navigation.

## Typography and control sizing

Use the system font and semantic foreground styles. Use monospaced text for shortcut
keycaps and numeric history-limit inputs where stable character widths help scanning.

| Role | Size and weight |
| --- | --- |
| Main panel heading | 16, medium |
| Settings section heading | 12, medium, secondary foreground |
| Settings title | 13, medium |
| Settings explanation | 11, regular, secondary foreground |
| Standard button label | 12, regular, supplied by `PasketButtonStyle` |
| Menu item label | 13, medium |
| History row title / metadata | 13 regular / 11 regular, secondary metadata |
| Shortcut keycap | 12, medium, monospaced |

With Vim mode off, history reserves document height using the full list of matching
identities, dates and image-preview flags for the discovered search levels. A search starts with ordinary matches and expands to
initials and fuzzy results only when requested at the end; an empty level advances automatically.
A **Find broader matches** footer uses `PasketButtonStyle` and reserves 50 points
outside the identity index. It provides a keyboard and accessibility alternative to scrolling past
the end, shows progress during expansion and preserves selection. Timeline inserts new
matches by copy time. The scrollbar grows when a broader level is discovered, while
loading summaries within a level keeps its range fixed.

`ClipboardHistoryLayout` reserves space for every day, group, row and image strip
with a 3-point gap and an 8-point outer inset. Only rows near the viewport are
instantiated. `HistoryTimeline` uses the indexed geometry to place them in both
windows. Keep the panel's inline time gutter and Management's separate group
headers in their reserved spaces so loading a page cannot displace a row.
Loading and retry placeholders occupy the same space as the loaded content.
Thumbnail arrival must not resize it. Keep the title and source on one line
and preserve selection, hover, focus, keyboard navigation and accessible labels.

In **Appearance → History rows**, use separate `PasketPicker` controls for the
source app and source device. Both default to **Name**. In Timeline, numbered
rows and Management, keep the trailing source within 120 points. Join two names
with a middle dot. When either is an icon, use a 4-point gap and the same
16-point icon frame as the source filter. This gives more room to the copied
text without moving the leading type symbol or changing the row height.
Show a filled cloud only for a known remote Mac. Its color helps distinguish
devices. Keep the full names in hover help, accessible row labels and previews
so identifying a device does not depend on color.

- Timeline starts at 680 by 520 so the default preview fits alongside a centered
  timeline on a 1440-point display. Cap the Filter title at 168 points so a long
  app name leaves space for search. Keep the trigger active while either filter
  is applied and align the adjacent reset button with it.
- Timeline keeps the date headers, time gutter and image strips during search.
  Use a 22-point first day header and 32 points for later days, with a thin rule.
  Reserve 96 points for a localized time and a 7-point marker. Center the line under
  that marker within the button's 32-point trailing area. While browsing, the
  timestamp and marker select the group together. During a search, use a separate
  accent-colored time button to reveal nearby copies. Keep the group action in
  place and show the dotted circle from numbered rows so it reads as a separate
  control. Use the same time button in Management headers and on
  each numbered row, where it includes the date. The panel needs only a 3-point
  spacer in place of a group toolbar.
  After a jump, replace the magnifying glass with a Back arrow in Timeline
  and Management. Center the regular icon button over the existing search icon
  so the text and neighboring controls stay still. Keep the input focused
  in standard mode and preserve the search progress indicator.
  One-line rows use 36 points and a 24-point icon area without a backing tile.
  A 90-point strip holds up to three 115-point aspect-fit previews, left aligned
  to leave small images at a glanceable size.
- Timeline and its floating detail window use separate `PasketSurface` panels.
  Both stay 520 points tall. Align their tops with a 12-point horizontal gap to keep
  the item under the pointer stable while previewing. Reserve room on the right
  when opening history, using the left if a resize leaves more room there.
  Timeline has a minimum width of 600 to fit three thumbnails and the time gutter.
  The preview starts at 360 with a minimum of 280 for the information table.
  Each window has a 6-point drag target on either side, clear of the rounded corners.
  Remember their widths separately. A smaller display can constrain either width
  without changing the saved preference.
- Keep `ClipboardKindBadge` above the scrolling content so the type stays visible.
  Use the clipboard kind's symbol and title. In Timeline, align the badge with
  the leading edge of the preview content and omit the duplicate Type row.
  Use 20-point horizontal and 16-point vertical insets with 16 points between
  blocks to align the badge with search and preserve room for the preview.
  In Management, keep the badge at the trailing end of the source row.
- Below 760 points in Timeline, prioritize search and the primary footer actions.
  Hide paging hints, shorten Select Recent and Options to their shortcuts, and in
  Normal mode show the selection count in place of the history count when multiple
  items are selected. If the selection summary would truncate, show a checkmark and
  the count. Keep the full summary in help and the accessibility label. Preserve the
  full accessible action names. The active eye means the preview stays open and follows
  focus. The eye, the Vim preview command and the History panel switch share one saved
  preference.
  A temporary preview leaves the eye inactive and keeps the selected row and paste
  order unchanged. Escape dismisses history and its preview together.
- Timeline reserves a small button at the row end or over an image.
  Show its 18-point circle on hover or when marks exist. The filled state carries
  the paste position. Hiding the label keeps text aligned and the action accessible.
  Keep Vim keycaps in the row and group controls next to the time in numbered rows.
- Management stays open alongside other apps and retains its resizable, borderless frame.
  Keep the heading, search, filters, actions and close button in one row. Only the heading
  above the sidebar moves the window so dragging in the search field selects text.
  Place the small **Select All** checkbox and selected/total count between the date filter
  and Export. They act on all matching items, so keep them with the bulk actions and let
  the list start directly with its first date. Reserve the full selection count's width
  so the checkbox stays under the pointer and show progress in the same space.
  Start at 1120 by 700 with a minimum of 940 by 520. A 196-point filter sidebar and a
  280–420-point inspector leave room for browsing at minimum width. Reserve 32 points
  per group action row and 132 points per image strip. Use the same history rows and
  32-point rail as the group header. Keep text row checkboxes after the source.
  Fill three equal columns from the leading edge, leaving unused columns empty.
  Fit each image inside its column with 6 points of padding. Keep a minimum content
  area of 48 by 48 so narrow images and placeholders leave room for the checkbox.
  Anchor the checkbox 8 points inside the fitted tile's bottom trailing corner.
  A 2-point compact material backing keeps it legible over varied image colors.
  Checked images use a 2-point accent outline. Keep the lighter 1-point focus
  outline on unchecked previews and the stronger fill on focused, checked items.

`PasketButtonStyle` uses 9-point horizontal padding except for mini timestamp
buttons. Their 4-point horizontal inset fits a localized time beside the group
marker. The two-line date and time in numbered rows need the full label height
within a 30-point row, so mini buttons omit vertical padding. Choose the control
size for the row so its buttons share the same top and bottom edges across
interaction states.

| Control size | Vertical padding | Minimum height | Use |
| --- | --- | --- | --- |
| Mini | 0 | 26 | Search result timestamps |
| Small | 4 | 26 | Settings content, inline history controls |
| Regular | 6 | 28 | Standard actions, window controls, Timeline toolbars |
| Large or extra large | 6 | 34 | Timeline filter and footer actions alongside Vim keycaps |

Apply `pasketButtonIcon()` to the icon inside the label. Its 14-by-16 frame centers
the symbol at its original font size and gives icon-only buttons a 32-by-28 regular
or 32-by-26 small target. This keeps the hover outline and click area stable when
switching between symbols such as `eye` and `eye.fill`. Put text and keycaps outside
that frame so they can add width. `PasketButtonStyle` applies the same icon frame
to a SwiftUI `Label`, with a 6-point gap to its title. Use the same gap between
Timeline actions and their shortcut hints. The numbered paste mark retains its 18-point
circle to fit the order.

Settings scroll content uses `.controlSize(.small)` to align text actions and picker
triggers with numeric inputs. Shortcut buttons retain their 22-point keycaps and grow
to 30 points with this padding. Native inline checkboxes also use the small control
size. Settings header controls retain their regular geometry.

Device names and history limits share the `settingsInput` outline, 26-point height
and 8-point horizontal padding. The device name uses the available width and the
same 13-point system font and left alignment as search to accommodate longer names.
History-limit inputs are 108 points wide, with regular-weight
13-point monospaced values and the existing 11-point units. Leave 8 points between the input
and its 88-point Unlimited column. This lets the explanation wrap without shifting controls.
Reserve the Unlimited column on the per-copy text length row to align its input with the
retention inputs.
Use `PasketButtonStyle(isProminent: true)` for the History Apply Limits button, matching other
primary actions such as Paste. It uses the standard small sizing: minimum height 26,
horizontal padding 9, and a 12-point regular label, matching Restore Defaults in height.
Primary actions share a subtle accent fill and outline instead of a separate solid-fill style.

Grouped action menus use a minimum row height of 32 and 8-point horizontal content padding.

The image merge **Background** submenu replaces the paste action rows in place so all
presets fit within the history panel. It uses the same menu surface and row style.
A 32 × 16 point gradient sample uses `PasketShape.compact` and the exported colors.
The sample matches the icon height and spans twice its width to show the color transition.
Keep the preset name and selected checkmark visible so color alone never conveys selection.
**Round Outer Corners** uses the same checkmark treatment as **Reverse Order**. It affects
only the outer contour of the exported PNG. Source images retain their own corner shapes.
The exported PNG uses pixel dimensions independent of these menu measurements.

Place **Share as Image…** directly under **Pin** in both Options menus. Show
its configured shortcut (Option-S by default) without changing the numbered
paste and merge actions. Keep **Reverse Order** below a divider and describe
its scope in the accessibility hint so the full image menu fits in Timeline.

The **Share as Image** sheet uses a 520-by-472 frame with dialog insets and
fixed actions. This leaves room for the full preview toolbar inside the narrowest
Timeline panel. Show all four gradient swatches in the header
with a checkmark on the active choice. Each uses the merge menu sample inside
a standard button with the background name available on hover and to VoiceOver.
Fit the preview into the available area. When fitting would shrink it below
Timeline's minimum preview width, scroll vertically at full width for legibility.

The PNG uses three pixels per layout point. Match the text pin's 360-point width,
type, line spacing, insets and 20-point panel corners. A single short line can
shrink to the pin's 220-point minimum. Blur the generated background under each
card so the exported glass stays independent of the desktop. Use light glass
on the colorful backgrounds and dark glass on Graphite. Leave a 36-point outer
margin and 16-point gaps. Center short selections on a 16:9 canvas and grow
vertically for longer ones. Pair adjacent images at a common height and limit
that height to 1.5 times the card width so a narrow portrait cannot dominate
the composition. Preserve the source aspect ratios and transparency.

Use `PasketPicker` for date ranges in Statistics and Management, type-filter memory
in Settings and equivalent single-selection dropdowns. They share `PasketPickerLabel`
and `PasketPickerMenu`. Triggers use `PasketButtonStyle(isActive:)`. Opening the menu
applies the accent fill and outline and turns the chevron upward. The shared label uses
13-point medium text, an 8-point gap, a 10-point semibold chevron, a 5-point horizontal
inset inside standard button padding and an 18-point minimum label height. Reserve the
longest option's width to prevent layout shifts in single-selection dropdowns.
Use tabular digits in selector labels. The statistics date-range selector aligns values
to the trailing edge of the text column in both the trigger and menu. Its shared `days`
suffix stays in one position, with 7, 30, and 90 aligned by their units digit. Other
selectors retain leading alignment; the numeric alignment does not move the indicator column.

Dropdowns use `PasketPickerOption` with the picker variant of `PasketMenuItemStyle`
and a 2-point gap between rows. Each option matches its trigger's measured height
(26 points in Settings, normally 30 elsewhere, 34 with a shortcut keycap).
A 14-point horizontal content inset matches the trigger's combined 9 + 5 inset.
Use `ClipboardMenuSurface` for the continuous background around the options: native regular
Liquid Glass in the Liquid Glass appearance, or regular material with a subtle outline and
shadow in Classic. The background covers the spaces between options as well
as the rows. Keep labels, icons, selection highlights, and hit regions sharp, and the
decorative outline noninteractive.
Use a 6-point menu inset on all sides. In a single-column menu, match each option's
width to the trigger and offset the menu 6 points toward the leading edge to align
the option column with the trigger, subject to window bounds.

Timeline's Filter menu needs two columns for independent content and source choices.
Align the trailing option edge with the trigger. Allow 178 points for content types
and 208 for app names, counts and checkmarks. In Normal mode the type column also
uses 208 points to fit each 22-point number keycap and its 8-point gap.
Keep counts and number keycaps in the system secondary text color so they remain
legible over the accent highlight.
In Normal mode, place **t** beside **Content** and **a** beside **Source app**.
Hide the hint when a shortcut or custom movement binding owns the key. Give both
headings the 22-point keycap height so rows stay aligned even with a hidden hint.
Outline the keyboard target in the accent color and mark the applied filters
with checkmarks so moving focus keeps the current choices visible.
Show all six types and keep both headings in place while the source list scrolls
within the same row area. Management uses the same filter data with sidebar buttons.

Selected options have accent text, a 0.08 accent fill, and a right-aligned checkmark.
Picker options also use accent text and icons on hover, with an additional 0.12 accent
fill (0.18 while pressed). Selection remains distinguishable by its persistent checkmark.
Do not substitute a native menu for these dropdowns. Keep accessible titles, values, and
selected traits. Up/Down move the highlight, Return selects, and Escape dismisses before
the containing window can close. Clicking outside dismisses without changing selection.

Apply `PasketPickerOverlay` to the containing window after `PasketSurface`, outside scroll
views, so option menus are not clipped by cards or scroll content. Place the menu 4 points
below its trigger, or above when space below is insufficient. Restore focus to the trigger
after dismissal. History retains its existing overlay and search-focus handling while
using the same label, menu, and interaction styles as the other screens.

Picker, Options, and more-action menus fade in with their backdrops from 94% vertical scale and a
6-point offset toward the trigger, with a spring response of 0.28 seconds and damping
fraction 0.88. Anchor this motion to the menu edge closest to the trigger. The picker chevron
rotates over 0.18 seconds. With Reduce Motion enabled, both changes happen immediately.
The final geometry and keyboard selection behavior are independent of the animation.

Use `PasketCloseButton` in Settings, Statistics, Management, About, pins, and notifications.
It has a 12-point medium close icon in a 14-by-16 label frame. Standard button padding
makes the control 32 by 28.
Provide a context-specific accessible label and help text. Window callers add Command-W;
notifications do not acquire a window-close shortcut.

Text and file pins use a resizable `PasketSurface` with a single-line draggable header and shared
button styling for the opacity and close controls. A 220-by-112 minimum keeps the controls and one line of content usable.
Text and file pins start 360 points wide, with the standard 18-by-16 content inset.
Limit the initial viewport to 240 points of text or six file rows and scroll the rest
so a long entry leaves room for the app underneath. File rows use separate magnifying glass
and folder buttons for Quick Look and Reveal in Finder. Stagger new pins by 24 points.
For a batch, align the stagger to the top-left corners across text, image, and file
windows so a larger window leaves the previous one reachable. Keep existing pins in place.

An image pin is a borderless reference image. Its window follows the image aspect ratio
and starts within 480 by 400 points. Omit the header, material, clipping, shadow, and
history preview inset to preserve the whole bitmap, including transparent edges.
The image itself is the drag region. On hover, keyboard focus, or while adjusting opacity,
show the opacity and close buttons over regular material in the upper trailing corner.
Use a 6-point inset and gap. Stack the buttons with close first on portrait images
to keep the minimum width small. Reserve 44 by 74 points when stacked or 82 by 40
side by side, subject to the initial fit limit.

The half-filled circle on every pin matches the close button size. Its native popover
uses the minimum text pin width and a 12-point inset to keep the slider usable even on
small images. Show a tabular percentage and keep at least 20% opacity so the window
remains visible.

Use `ShortcutKeycap` for both shortcut groups and inline navigation hints. Each keycap uses
12-point medium monospaced text, a minimum content width of 12, horizontal padding of 5,
height 22, the compact shape, a primary fill at 0.045 opacity, and a primary border at 0.08.
`ShortcutKeycaps` groups these with a 4-point gap and a combined accessible shortcut name.

In history, Vim mode uses the shared keycaps beside controls and at the trailing edge
of numbered rows. Show the mode name in the footer so the distinction is readable
without color. In Normal mode the search area shows the query as a plain, clickable
label with the current Search binding (**i** by default). It keeps the search field's alignment without inviting text
entry until activated. Insert mode restores the editable field and an **esc** hint.
Group the four-row shortcuts with the single-row navigation hints. Hide shortcuts
claimed by another action and hide the paging hints while a menu owns navigation.
Reserve the number column while a menu is open to keep titles stable.

For selectable text, show **Select text** and its keycap beside the Normal mode
navigation hints. Visual mode temporarily uses the full panel for the focused
entry so wrapped lines have room and list shortcuts stay out of the way.
Keep the preview preference intact. Use the preview's 14-point text and
3-point line spacing, the native text selection highlight and an underline
on the moving endpoint. Show movement hints in the header and keep Visual,
selection controls, Cancel and Copy in the footer.

Vim mode uses up to nine fixed positions for the nine digit keys. Numbered rows keep
the same 8-point inset and 3-point gaps. Divide the available height evenly,
allowing at least 30 points per row for the date and time. Reduce the number of
positions if space is tight.
Show dates in the rows so date headers never displace numbered entries. Reserve
the search expansion control below the list while broader matches are available.
Where the footer shows an item count, display the visible range and matching total
to indicate position without a scrollbar. On narrow footers, show the range alone
and keep the total in the accessibility label. Keep preview scrolling independent.

In Normal mode, use `.controlSize(.large)` for the filter and footer groups. This fits
the 22-point keycap with regular padding and keeps adjacent actions 34 points tall
even when a hint is hidden. The Options menu gains 30 points of width to keep labels and
keycaps together. In Vim mode, reserve space for notifications above the footer
to keep the numbered rows visible.

Keep specialized emphasis intentional. A primary action may differ in fill or weight,
but equivalent controls should not acquire unrelated sizing or alignment per screen.

## Color, surfaces, and interaction states

Use `Color.accentColor` for selection, active controls, and focus feedback so the user's
accent preference applies consistently. Use primary and secondary semantic colors for
content hierarchy, red for destructive actions even at rest, and explanatory text with warning colors.
Do not rely on color alone to communicate state.

Reuse `PasketSurface` for main panels and `ClipboardMenuSurface` for custom menus.
The Interface section in Appearance groups Style and Motion using `SettingsControlRow` and `PasketPicker`.
Style offers Liquid Glass (the default) and Classic. Both preferences apply immediately,
persist across launches, and are independent of each other, accent, and Dock icon colors.

Liquid Glass uses the native `.glassEffect(.regular, in:)` on the complete panel or menu,
so the system handles both its material and foreground legibility. Preserve the existing
20-point panel and 14-point menu shapes. Let the native material respond to the system's
Liquid Glass look, Reduce Transparency, and Increase Contrast preferences; do not map
Clear and Tinted to hard-coded opacity values or read private system preference keys.
Do not add the Classic white wash, decorative border, or custom menu shadow over native
glass. These would obscure its adaptive material and duplicate its edge treatment.
History rows, cards, and buttons retain their subtle content and interaction fills instead
of acquiring individual glass layers. Floating menus remain outside `PasketSurface` so
their material and option labels are not part of the main panel's glass content.

Classic retains the existing behind-window HUD material, white wash, and panel outline.
Its custom menus use `.regularMaterial` without an additional solid color fill or tint,
with the existing outline and shadow. Both appearances preserve view identity when
switching, so changing the material does not rebuild content, reset scroll positions,
or discard input focus. Reserve accent fills for option selection and interaction feedback.
About, setup and grouped content inside Settings sheets use `SettingsCard`. In Liquid Glass, use a
primary-color fill at 0.08 opacity to separate grouped content from the glass panel.
Classic keeps the 0.035 primary fill. Both appearances use the same card shape and
geometry, with fill alone defining the group boundary. The shortcut-recording target
shares this fill through `SettingsCard` and retains its existing dashed outline as
a distinct recording affordance.
Reuse the existing state treatments in `PasketButtonStyle` rather than choosing new
opacity values for each button. Decorative outlines must not intercept input.

Keep history selection, focus, and hover distinct: selected rows use an accent fill;
the focused row receives an accent outline; hover feedback must not obscure selection.
Preserve menu checkmarks, selected accessibility traits, and disabled interaction behavior.
When changing state appearance, review all states of the component together.

When **Mask Passwords** is enabled, use the same masked text in history rows,
previews, pins, share images, the paste queue, and accessibility labels.
Render the mask as nonselectable text so copying a selection cannot substitute
the displayed asterisks for the original. Preserve ordinary text selection elsewhere.

In Timeline and Management previews, keep web and email addresses in primary
text without an underline. A secondary arrow after the last line of a web address
signals that it opens even before hover. On hover, tint the arrow or show the
email envelope in the accent color and add a 0.12 accent fill in `PasketShape.control`.
Use regular button padding and reserve the symbol's space so wrapping stays stable.
Keep the symbol outside the selectable text. Preserve the link pointer, accessible
action and native drag selection. For files and captured images, place a single
labeled `PasketButtonStyle` button below the preview content, aligned to its
leading edge and outside the scroll area. This keeps the action visible without
covering the image or its Live Text selection.

History image previews and loaded thumbnails have no added background fill, so image
transparency and aspect-fit margins reveal the surrounding panel or row surface.
Keep the preview's 12-point content inset. Use the same 24-point icon area for
numbered row thumbnails and fallback symbols. Row selection, hover and focus
treatments remain independent of image presentation.
Animated GIFs play in the selected item's visible preview. Row thumbnails use the first
frame, and Reduce Motion shows that frame in the preview as well. Playback stops when
the preview is removed or its window is hidden or fully covered.

Supported static previews use system Live Text to select recognized text directly on the
bitmap. The selection uses the same aspect-fit rectangle as the bitmap. Hovering over
selectable text shows the system I-beam cursor. Command-C copies the selected text.
Escape clears the selection and restores the prior keyboard mode. Return pastes
the selected history item. Keep the selection scoped to the current preview.

Custom picker, paste, and more-action menus share `PasketMenuItemStyle`. Grouped menus
use a primary hover fill at 0.04 opacity and a pressed fill at 0.08; picker
options use the accent interaction treatment described above. Selected options also have an
accent fill at 0.08, accent text, a checkmark, and the selected accessibility trait.
Disabled rows use 0.35 opacity and do not show hover or press feedback. Mouse exit clears
the highlighted row in these menus; arrow keys can establish a highlight again.
The paste menu retains the last active row for Return and continued arrow navigation after
mouse exit, so clearing a hover cannot unexpectedly switch the action to Paste Together.
The filter and more-action menus retain their existing selection/default fallbacks. Keep number shortcuts
and Escape dismissal intact. Menu separators use the same 8-point horizontal inset.

Prominent buttons use accent text, a 0.08 accent fill, and a 0.12 accent outline at rest.
Hover increases the fill to 0.12 and the outline to 0.2; pressing increases the fill to 0.2.
Disabled prominent and active buttons use secondary gray instead of the accent color and
the shared 0.35 disabled opacity, with no hover or press feedback. Destructive actions
retain their red tint. Apply Limits is disabled until valid changes or a required history-limit
review can be saved; loading, storage restrictions, and an in-progress apply also disable it.
Ordinary buttons retain their existing subtle fill and outline treatments. All buttons
share hover tracking, press handling, corner geometry, and Reduce Motion behavior.

## Motion

Motion defaults to **Follow System**, which tracks macOS Reduce Motion and shows its
current state below the picker. **Reduced** keeps
that behavior enabled in Pasket regardless of the system setting. Use `pasketReduceMotion`
in SwiftUI and resolve the same `MotionOption` with the current workspace setting in AppKit.
With either source of reduction, skip custom transitions and pulses, keep selection and
focus feedback immediate, and show the first frame of GIFs in history and pins.

History, new pins and temporary Timeline previews fade in over 0.12 seconds with ease-out
at their final size and position. Animate the content layer so the window accepts input
immediately and pin opacity stays independent. Skip the fade when refreshing a visible
pin, switching preview content or opening a pinned Timeline preview.
Use AppKit's utility-window dismissal for explicit history actions. Order out
immediately when losing focus or leaving a Space. Never wait for an animation
before restoring focus or delivering a paste.

Ease the selected row fill over 0.08 seconds. Keep the focus outline and scrolling
immediate. Update pinned previews immediately during keyboard navigation.
A temporary Timeline preview waits 350 ms on initial focus, keyboard navigation or
a click. Allow 500 ms on hover so passing over a row does not open a window.
Once visible, use 180 ms for changes and for crossing the gap between windows.
After that grace period, fade a departing hover preview out over 80 ms with ease-in.
Keep the window interactive during the fade so moving back over a row or the
preview restores it immediately. Dismissing history or pasting skips the fade.

After copying for Paste or Paste Together, briefly add a 0.12 accent fill to the
selected rows and ease it out over 0.12 seconds. The panel may close earlier.
This acknowledges the clipboard write without implying the destination accepted the paste.

Use the existing short button transitions (0.12 seconds for interaction and 0.08 seconds
for press feedback). Respect Reduce Motion. Visual changes must preserve keyboard focus,
menu navigation and dismissal, and the ability to select text inside inputs.

The history collection button centers a 7-point status dot in `pasketButtonIcon()`. While
collecting, Core Animation pulses the dot and its fixed-radius glow without scheduling
SwiftUI layout on each frame. The accent dot is steady with Reduce Motion or when the
window is hidden or fully covered. An inactive dot is secondary gray without a glow.

## Accessibility and validation

Preserve accessible names, values, hints, and stable identifiers when extracting controls.
An icon-only control needs an accessible label. A switch whose visible native label is
hidden must retain its accessible title; `SettingsToggleRow` also supplies its explanation
as a hint. Disabled controls must remain visibly distinguishable and noninteractive.

For UI changes, build the full app using the unsigned command in [AGENTS.md](AGENTS.md).
Compilation is separate from visual and interaction validation. When UI inspection is
available, review affected components in light and dark appearance, including hover,
pressed, selected, focused, and disabled states as applicable. Check wrapping, keyboard
operation, accessible labels, and Reduce Motion when the change affects them.
Check Follow System with macOS Reduce Motion on and off, then Reduced with the system
setting off. Try rapid history reopening, pasting with Return, and refreshing a translucent pin.
For animated image previews, verify playback, transparency, and aspect-fit resizing.
Check static thumbnails, selection changes, window dismissal, and the Reduce Motion fallback.
Check Settings with a collapsed search icon, an empty field, long queries, no matches
and results across multiple categories. Verify field selection, picker keys, Escape,
scroll restoration and pending History edits across searches and category changes.
Check the Timeline footer at 600 points with multiple marks in both keyboard modes.
Open Filter at that width with a long app name and enough sources to scroll.
Check both columns against the trigger height with and without keycaps, then verify
the checkmarks, arrow keys, number shortcuts, Return, Escape and reset.
Check **Options → Share as Image…** and Option-S with a short note, wrapped
paragraphs, three images and a mixed selection. Verify that the menu fits and
compare the full PNG with the preview after switching backgrounds.
Verify both window widths at their minimum and after closing and reopening history.
Check that Management has one toolbar at minimum width with Reset visible and a selection.
Check one, two and three images in Management at both window widths. Verify that
checkboxes follow portrait and landscape thumbnails. After clicking a thumbnail,
use Up and Down to change the preview without changing the checked items.
Timeline should retain its fixed-width tiles.
Verify that Select All covers filtered results across pages and the window retains its frame after reopening.
Verify that Escape dismisses its date picker before the window. In About, check the selected
Dock icon, both version formats, and the GitHub link. In Pasket Update, check short
and scrolling notes, including notes loaded after the window opens. Verify that the
footer stays visible when moving the window between screens of different heights.
For Live Text previews, verify the I-beam over recognized text, direct dragging and
Command-C, aspect-fit alignment after resizing, and that clicking search or changing
items clears the preview selection.
For surface changes, also review both app appearances and the system's Clear/Tinted,
Reduce Transparency, and Increase Contrast settings. Check that switching appearances
keeps open-window content and keyboard focus intact, and that menus remain readable.

Report which checks were actually performed and any remaining visual or interaction checks.
Do not describe a layout as visually verified based only on compilation. Documentation-only
changes need a consistency and link review, not another app build.

## Evolving the guidelines

Before adding a new visual value, check whether an existing role and component fit.
For a justified new role or a deliberate change to the baseline, update the shared
implementation and this document in the same change. Record the role and rationale for
exceptions. Do not copy unrelated legacy values into new controls or silently establish
a competing standard. Keep behavioral details in [DEVELOPMENT.md](docs/DEVELOPMENT.md).
