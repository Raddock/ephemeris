# Ephemeris feedback ledger

> The triaged record of user feedback. Ephemeris is a public open-source repo, so **intake happens in [GitHub issues](https://github.com/Raddock/ephemeris/issues)**: bug reports, feature requests, and parse-failure logs arrive there (README § Contributing asks reporters to attach the offending PHD2 log or a redacted excerpt). This file is the owner-triaged ledger built from those issues: what was accepted, what was deferred with reasons, what shipped. It is a Manual document per the documentation standard (`docs/README.md`); automation may cross-link entries to `CHANGELOG.md` but never writes the triage.

Format per entry, once items exist:

```
## FB-001 — short title
- **Source:** issue #NN (reporter), date
- **Report:** what was reported, in one or two sentences
- **Triage:** accepted / deferred (why) / declined (why)
- **Status:** open / shipped in X.Y (commit) / closed
```

## Open

FB-002 to FB-008 come from one email to the owner from an ASIAir user (not a GitHub issue), with one screenshot of the Summary view and the Rig Profiles window, triaged 2026-12-12. The app version was not stated; the log in the screenshot is dated 2026-12-05, so 2.0.4 is likely. The owner accepted all seven on 2026-12-12 and they were built the same day. They are on `main`, uncommitted and not yet in a release, so each stays open until it ships.

## FB-002: Summary "Pixel scale" read as wrong (1.98 shown, 1.86 expected)
- **Kind:** knowledge gap, caused by unclear labels
- **Report:** for one rig (416 mm, off-axis guider, ZWO ASI220MM Mini guide camera) the Summary shows `Pixel scale 1.980 "/px`, and the user expected 1.86, the figure the Rig Profiles window shows for that rig.
- **Finding:** both numbers are right; they measure different things. The Summary shows the guide scale from the log header (`LogSummaryView.swift:92`): 206.265 × 4.0 μm / 416 mm = 1.98, the ASI220MM Mini having 4.0 μm pixels. The rig list and editor show the imaging scale: 206.265 × 3.76 μm / 416 mm = 1.864. With an off-axis guider the two share a focal length, so they land close enough to look like one number computed wrongly. Neither place says which scale it is: "Pixel scale" appears unqualified in the Summary, the session stats strip (`SessionDetailView.swift:416`) and the inspector (`SessionInspectorView.swift:195`, `:319`), and the rig list shows a bare `1.86"/px`. The help page "Pixel scale and imaging resolution" explains the difference, but the user has to suspect it first. The user said another rig "displayed correctly"; not checked, since that log was not sent.
- **Triage:** accepted (owner, 2026-12-12).
- **Built:** the header value is now labeled "Guide scale" in the Summary, the stats strip and the inspector, with a tooltip saying where it comes from; the rig list shows `Imaging 1.86"/px`. The help page names both labels. No calculation changed.
- **Status:** open; built on `main` 2026-12-12, released in 2.1 on 2026-12-13

## FB-003: Statistics for a zoomed range
- **Kind:** feature request (parity with phdlogview)
- **Report:** in phdlogview, selecting a range of frames updates RMS and the other statistics for that range. In Ephemeris the statistics update when frames are excluded but not when a range is zoomed.
- **Finding:** confirmed. A zoom drag only sets the chart's visible range (`GuideGraphView.swift:162`); the stats strip and inspector always cover the whole session less exclusions. The scatter inset already follows the zoom, so the app is inconsistent with itself. The help page "Zoom and manual exclusions" does not say that statistics ignore the zoom.
- **Triage:** accepted (owner, 2026-12-12).
- **Built:** while the chart is zoomed, the stats strip (frames, duration, RMS, peak, verdict), the inspector's Statistics card and the scatter inset cover the visible range, and a "Visible range" entry says so. The Summary, frequency analysis, exports and the Library still use the whole session. A range with no usable frames shows no verdict and no figures. `SessionStatsCalculator.calculate` takes an optional `timeRange`; the range lives in one `ChartViewport` per window.
- **Status:** open; built on `main` 2026-12-12, released in 2.1 on 2026-12-13

## FB-004: Pan along the session while zoomed
- **Kind:** feature request (parity with phdlogview)
- **Report:** zoom the time axis, then pan across the whole log at that zoom.
- **Finding:** zoom exists (drag a range, ⌘0 to reset) but there is no pan: seeing the next stretch means resetting and dragging again.
- **Triage:** accepted (owner, 2026-12-12).
- **Built:** scrolling over a zoomed chart (trackpad or wheel) slides it along the session, and a position bar under the chart can be dragged or clicked. Statistics catch up when the pan pauses, and the chart rebuilds only when the view leaves a wider cached window, so a pan does not rescan the session on every scroll event. Pinch to zoom was not added.
- **Status:** open; built on `main` 2026-12-12, released in 2.1 on 2026-12-13

## FB-005: Clock time on the guide graph's time axis
- **Kind:** feature request
- **Report:** show the actual clock time along the bottom of the guide graph as well as time elapsed in the session.
- **Finding:** the axis shows elapsed time only (`GuideGraphView.formatTime`). Each session already carries its start time (`GuideSession.startedAt`), and the session list and Summary table show clock start times, so the data is there.
- **Triage:** accepted (owner, 2026-12-12).
- **Built:** each time-axis tick shows elapsed time with the clock time under it (seconds appear once the view is under fifteen minutes), and the hover readout shows both. Both are always shown; there is no toggle. Logs with no session start time show elapsed time only.
- **Status:** open; built on `main` 2026-12-12, released in 2.1 on 2026-12-13

## FB-006: What MCP is, and whether connecting Claude needs a paid service
- **Kind:** knowledge gap (help)
- **Report:** the user uses Claude through another product, is not familiar with MCP, and asked whether a paid service is needed to connect Claude to Ephemeris.
- **Finding:** the help page "Connecting Claude (MCP)" covers the tools, setup and privacy. It never says in plain words what MCP is, what the user needs on their side (the Claude Desktop app or Claude Code, and an account with Anthropic), or what it costs. Ephemeris's side is free and local. What Anthropic charges, and which plans allow a local connector, is theirs to state and can change, so the page should point there instead of quoting it.
- **Owner's answer (2026-12-12):** the feature is built for Claude. Turn it on and it makes a local connection to the Claude app; from there the user can ask Claude to explore their data, about guiding in general, and how to improve. This is the plain-words framing the help page lacks. On cost, the owner's belief is that a free Claude account is enough. Anthropic's 2024 MCP announcement says every Claude plan can connect local servers to the desktop app; no current page was found that restates it (checked 2026-12-12). The setup steps on the help page still apply, and they are short.
- **Triage:** accepted (owner, 2026-12-12).
- **Built:** the help page gained "What this is" and "What you need" sections using the owner's framing. On cost it says Ephemeris's side is free and points to Anthropic for what each plan includes. The direct answer to the user is in a reply drafted 2026-12-12; whether it was sent is not recorded here.
- **Status:** open; built on `main` 2026-12-12, released in 2.1 on 2026-12-13

## FB-007: Rig editor shows example values beside the number fields
- **Kind:** bug, found in the screenshot (not reported by the user)
- **Report:** in the Imaging train section, "OTA focal length" reads `416 2800 mm` and "Imaging camera pixel size" reads `3.76 3.76 μm`. "Reducer factor" shows "leave blank for none" wrapped over four lines beside an empty field.
- **Finding:** `doubleField` and `optionalDoubleField` (`RigProfileEditorView.swift:191`, `:204`) pass the example text as the text field's title, which this form draws as a visible label, where it was meant as placeholder text inside an empty field. The "Mount model" field in the same form passes its example as `prompt:` and looks right. The guide train fields use the same helpers, so they have the same fault. Not yet reproduced in a build.
- **Triage:** accepted (owner, 2026-12-12).
- **Built:** the number fields now show only the value and its unit (`mm`, `μm`, `×`); the example values are gone at the owner's direction (they were his own rig). An empty reducer field reads "None" and no longer wraps. Checked in a rendered image of the editor.
- **Status:** open; built on `main` 2026-12-12, released in 2.1 on 2026-12-13

## FB-008: Rig Profiles footer is wrong for ASIAir rigs
- **Kind:** copy bug, found in the screenshot (not reported by the user)
- **Report:** with an ASIAir rig selected, the note under the rig list says "The PHD2 profile name is the matching key", while the editor beside it says, correctly, that ASIAir rigs match by guide camera, guide focal length and mount.
- **Finding:** the footer in `RigProfilesWindow.swift:81` predates the guide-train identity added in 2.0.2 and was not updated with it. It also contains an em dash.
- **Triage:** accepted (owner, 2026-12-12).
- **Built:** the footer now reads "Each rig is matched to its logs by the PHD2 profile name, or for ASIAir logs by the guide train, so that part can't be edited. Everything else on the right can."
- **Status:** open; built on `main` 2026-12-12, released in 2.1 on 2026-12-13

## FB-001: ASIAir guide log reported as failing to open
- **Source:** email to the owner from an ASIAir user (not a GitHub issue), 2026-10-19, with one ASIAir log attached
- **Report:** Ephemeris would not open the "PHD2 compatible" `.txt` guide logs the ASIAir writes, and showed an error.
- **Triage:** accepted. The attached log opened in 2.0 without an error (1 calibration, 2 sessions, 0 malformed fields), so the reported error is not reproduced. The log did expose two parse gaps, fixed in 2.0.1: the banner has no PHD2 version number (`PHD2 version, Log version 2.5`), and the pointing line has no `RA = ` field, which dropped Dec, hour angle, and pier side. A reply asking for the exact error text, their macOS version, and how they opened the file was sent (drafted 2026-10-19; send date not recorded). Leading guesses, unconfirmed: a non-guide `.txt` from the ASIAir log folder, or macOS older than 15.
- **Follow-up (2026-11-16):** after 2.0.1, ASIAir logs were reported as still not importing. A customer's folder (11 guide logs, 8 Autorun logs) showed the cause: parsing was fine, but the blank `Equipment Profile =` line made bulk import reject every file with "no `Equipment Profile = …` line in header" (very likely the error originally reported), and single-file open never ingested. Fixed by building a rig key from the guide train (`RigIdentity`); Autorun logs now get a specific open error. All 11 logs import. Record: `decisions/2026-11-16-asiair-rig-identity.md`.
- **Status:** shipped in 2.0.2 (tag `v2.0.2`, 2026-11-17). Parse gaps shipped in 2.0.1 (`91de94a`). Customer logs are not in the repo; `ASIAirFormatTests` uses synthetic logs in the same layout.

