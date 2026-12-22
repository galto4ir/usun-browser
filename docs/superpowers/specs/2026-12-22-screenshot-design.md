# Screenshots — design

Date: 2026-12-22. Status: approved by the user; built on `feature/screenshot`.

## Goal

Capture an area, the visible page or the full page without leaving Usun. No drawing tools.

## Use

- **⇧⌘2** or View › Capture Page… freezes and dims the focused pane's page.
- Drag to select an area (its size in points shows beside the pointer); releasing captures it.
- A bar at the bottom has **Visible Page**, **Full Page** and **✕**. Return captures the
  visible page, Esc cancels. ⇧⌘2 again cancels too.
- The PNG is copied to the clipboard and saved to the downloads folder as
  `example.com 2026-12-22 at 14.05.09.png`, so the Library lists it.
- A thumbnail shows in the corner for 5 seconds (longer under the pointer): click opens the
  file, dragging it drags the file, and a button shows it in Finder.

Usun's own interface is never in the picture. The command is off on the start page, the
History page, and crashed or unloaded tabs.

## How

Chromium captures the page itself (DevTools `Page.captureScreenshot`): no Screen Recording
permission, and it can reach beyond the viewport. Rejected: ScreenCaptureKit (asks for a
permission, no full page) and scroll-and-stitch (slow, repeats sticky headers).

- `UBTab` (engine): measures the page and captures the visible part or one rectangle.
- `Screenshot` (UsunCore, unit-tested): file name, crop rectangle, slices of a long page.
- `ScreenshotController`: one per window; runs a capture, joins, crops, copies and saves.
- `ScreenshotOverlay`: the frozen picture, the selection and the bar.
- `ScreenshotThumbnail`: the confirmation.

An area is cropped from the frozen picture, so what is captured is what was shown.

A full page is captured scrolled to the top, unseen under the frozen picture, and scrolled
back afterwards: a sticky header would otherwise be in the middle of the picture.

A long page is captured in slices and joined. Above 100 megapixels it is captured at 1x
instead of the screen's 2x; what still doesn't fit is cut off, and the thumbnail says so.

## Failure

- The tab changes, closes, crashes, navigates or resizes: the capture ends, nothing is saved.
- Chromium doesn't answer (15 s) or refuses: an alert says the page couldn't be captured.
- Saving fails: the picture is still copied, and the thumbnail says it wasn't saved.
- Images a page loads only on scroll may be blank in a full-page picture.

## Tests

Unit tests for `Screenshot`; a `screenshot` smoke scenario captures a page of known colours
(visible, area, full; with DevTools open too) and checks sizes and pixels of the saved files.
