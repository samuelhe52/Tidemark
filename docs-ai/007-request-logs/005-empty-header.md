# 007.005 — Opaque header on first scroll

The white strip in the maintainer’s recording appeared before the first page arrived. Unlike the [sticky-header issue](003-ui-and-model-names.md), the header was in the right place.

`RequestLogView` reserved three rows in the dashboard but gave the inner scroll view only the height of the loaded rows. In an AppKit panel with the first read paused, the native header was opaque with a zero-height content clip. Increasing the clip to three rows restored the glass background with the same empty table.

Both layouts reserved those three rows. Only real rows counted toward the sticky header’s travel. The first read still waited for the section to enter the viewport.

Superseded by [006](006-first-page.md): even a transparent header moved when the first rows changed the column widths.
