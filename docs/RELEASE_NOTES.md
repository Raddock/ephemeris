# Ephemeris release notes

> User-facing "what's new" per released version, newest first. This is the announcement copy of record (GitHub Releases and Sparkle release notes). Per the documentation standard this is a Draft doc: Sidecar drafts, the owner tone-checks before anything reaches users. Ephemeris has seven releases to date.

## 2.1, 2026-12-13

The guide chart is easier to work in when you zoom. The statistics now follow the zoom: while the chart is zoomed, the stats strip, the Statistics card and the scatter inset describe the stretch you are looking at, marked "Visible range". You can move along a zoomed session by scrolling over the chart or dragging the new position bar beneath it. The time axis shows clock time under the elapsed time, and so does the hover readout.

Ephemeris now labels the two scales it works with as "Guide scale" and "Imaging", in place of a bare "Pixel scale". In the rig editor, number fields show only the value and its unit, and the Rig Profiles footer reads correctly for ASIAir rigs.

Connecting an AI assistant is simpler and reaches further. The MCP Server window has a one-click tile each for Claude Code, Codex, and Claude Desktop. Claude Code and Codex now share one connection to Ephemeris on your Mac, so both read the live library while Ephemeris is open. The Codex tile covers Codex in the ChatGPT desktop app, the Codex command line tool, and the Codex IDE extension; an ordinary ChatGPT chat can't reach an app on your Mac. Assistants on that connection can now look up a single rig, night, or observation, and list sessions, targets, annotations, and Guiding Assistant results. Everything an assistant can do is still read-only.

The built-in help has been brought up to date with everything added since 2.0, and now has illustrations: how to read the guide chart, what zooming does to the statistics, and what the five common guiding patterns look like.

Thanks to the ASIAir user whose email led to the chart changes. Requires macOS 15 (Sequoia).

## 2.0.4, 2026-11-18

Ephemeris's advice is more trustworthy, especially for ASIAir users. When a guide star runs away because the mount stopped responding, or because corrections stopped going out, a new "Guiding lost the star" observation now describes what PHD2 measured, and Ephemeris leaves that stretch out of its other advice. Before, it could blame the sky or a cooling telescope instead. The "likely atmospheric" observation no longer fires on good guiding through a short guide scope, or on errors far larger than seeing can cause. On ASIAir logs, Ephemeris no longer suggests multi-star guiding based on a setting the ASIAir doesn't record, and suggestions that name PHD2 settings note that ASIAir settings live in the ASIAir app. Requires macOS 15 (Sequoia).

## 2.0.3, 2026-11-17

Ephemeris no longer quits when an ASIAir guide log's header holds a corrupted focal length. A log like that is now reported as one Ephemeris can't match to a rig, and the rest of the import carries on. Requires macOS 15 (Sequoia).

## 2.0.2, 2026-11-17

Ephemeris now imports guide logs from ZWO's ASIAir into the Log Library. Ephemeris matches each log to a rig by its PHD2 profile name, and the ASIAir leaves that name blank, so ASIAir logs were turned away. Each ASIAir rig is now named after the guide camera, guide focal length, and mount recorded in the log, so every guide setup gets its own rig. Opening one of the ASIAir's Autorun logs now explains that it records the imaging sequence and points you to the guide log from the same night.

A night's RMS now describes the night's typical guiding: half of the guiding time was at or below it. Before, a few minutes of runaway guiding, such as a mount that stopped tracking or a star dragged away before it was lost, could outweigh hours of good guiding. The worst-session figure still shows those stretches. Re-import your log folder to update nights already in the Library.

Resetting the Log Library from Settings no longer crashes when the Library window is open.

Thanks to the ASIAir user who sent in a folder of logs. Requires macOS 15 (Sequoia).

## 2.0.1 — 2026-10-23

Ephemeris now reads guide logs from ZWO's ASIAir more completely. The ASIAir writes a PHD2-compatible log that leaves out the PHD2 version number and the RA position. Ephemeris now recognizes these logs as PHD2 logs straight away, and keeps each guiding session's declination, hour angle, and pier side, which it was dropping. Thanks to the ASIAir user who sent in a log. Requires macOS 15 (Sequoia).

## 2.0 — 2026-07-31

*Distribution note: 1.0 shipped without Sparkle, so 1.0 users will not see an update prompt; the 2.0 announcement must reach them through GitHub, the website, and forums.*

Ephemeris 2.0 grows beyond a single-log viewer. Import your whole PHD2 log archive into a Log Library: nights are deduplicated, organized per rig, and charted across time. A recommender with 25 analysis rules turns your guiding data into plain-language observations ("calibration is 34 days old", "Dec drift at this rate would trail stars on a 5-minute sub at your imaging scale"), each labeled with whether it comes from PHD2's documentation, PHD2's own measurements, or an Ephemeris heuristic. Rig profiles anchor every verdict to your imaging scale. Record equipment changes and rate each night's stars; build a forum help-request post in one click; let Claude analyze your library through an opt-in, loopback-only, read-only MCP server. Adds Shortcuts support, a 39-page Help Book, and in-app updates via Sparkle going forward. Requires macOS 15 (Sequoia).

## 1.0 — 2026-05-01

The first release: a Mac-native analyzer for PHD2 guide logs. Open a night's log and see every guiding and calibration session in a native interface: RMS and drift statistics, an interactive guide chart with zoom and frame exclusion, combined consecutive sessions, an FFT periodogram for periodic error, a calibration plot with orthogonality readouts, star mass and SNR diagnostics, and CSV/PNG export. Includes a searchable Apple Help Book. Universal binary, Developer ID signed and notarized. macOS 14 (Sonoma) or later. Free and open source under GPLv3, as a Mac-native successor to phdlogview.
