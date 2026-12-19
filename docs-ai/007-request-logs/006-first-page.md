# 007.006 — First scroll into Request Logs

[005](005-empty-header.md) fixed the opaque strip, but the header still showed widths based on titles alone. Fitting the first page moved the titles sideways. The recording also shows the dashboard moving from 174 to 181 points just before the rows appear. In an AppKit panel, 181 points was the scroll limit with the three-row placeholder.

`RequestLogView` now shows the loading message directly below the section title. The native header appears with the rows, after sizing to their values. The first read still waits for the section to enter the viewport.

Reserve one viewport while waiting so a scroll can reach the section title without hitting a short-lived bottom. If the result is short or empty, give back unused space as it leaves the screen. Removing visible space on completion would pull the dashboard back under the pointer.
