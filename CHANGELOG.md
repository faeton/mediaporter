# Changelog

The Swift MacApp under `MacApp/` is the shipping target. Versions starting with 0.4.0 track the MacApp; the 0.1.x – 0.3.x entries describe the now-frozen Python CLI under `python-reference/`.

## 0.9.2 — 2026-12-08

The iPhone Duo is recognised and drawn as the foldable it is, launch no longer claims "No device" while a plugged-in device is still being read, and the app ships without its last hardened-runtime exception.

### Changed

- **No hardened-runtime exception any more** — the app no longer carries `disable-library-validation`. It was never needed: Apple's frameworks and our own team-signed `libcig.dylib` both pass library validation. Device sync verified on an iPhone without it.
- **`release.sh` signing and notarization** — defaults come from `~/.config/mac-release/env` (`CODESIGN_IDENTITY`, `APPLE_TEAM_ID`, `NOTARY_PROFILE`); the identity is resolved to one certificate SHA-1 and the script refuses when two match; the signed app's Team ID is checked; the notary profile (`notary`, an App Store Connect API key) is checked before building; and waiting on Apple gives up after `NOTARY_TIMEOUT_MIN` (60) minutes or `NOTARY_MAX_FAILURES` (5) failed status checks in a row, printing the submission IDs to resume by hand.

### New

- **iPhone Duo drawn as a foldable** — the destination panel shows the Duo opened, landscape, its halves angled at the hinge, instead of a bar iPhone, and names it "iPhone Duo".

### Fixed

- **"No device" at launch with a device plugged in** — the panel claimed there was no device for the first seconds while an attached one was still being read. It now says "Looking for devices…" until one turns up or 6 s pass, and polls faster meanwhile, so a USB device appears in under a second.
- **Release builds broke on Swift 6.4** — SwiftPM moved its output to `.build/out/Products/Release` and gave the resource bundle a `Contents/Resources/` layout; `build-app.sh` now asks SwiftPM for the path and `release.sh` finds `libcig.dylib` in either layout.

## 0.9.1 — 2026-08-20

Subtitles and season folders. External subtitle files that sit next to a video are now found and labelled properly — including the single most common naming layout, which was skipped entirely — you can attach one by hand, and Russian-language season folders are understood.

### Fixed

- **A subtitle named exactly like its video was ignored** — `Show.srt` sitting beside `Show.avi` is the most common sidecar layout there is, and it was skipped; only tagged names like `Show.en.srt` were picked up. Nothing else caught these either, so the subtitle simply never appeared.
- **Untagged subtitles were labelled "Unknown"** — when the filename carries no language, the language is now identified from the subtitle text itself, so a bare `.srt` next to a Russian rip arrives as Russian. Files saved in Windows Cyrillic or Western encodings and UTF-16 are read correctly. A file with too little text to judge stays "Unknown" rather than being given a language at random.
- **Compound language tags were thrown away** — `movie.en.forced.srt` and `movie.rus.full.srt` came out as "Unknown" instead of English and Russian.
- **`.vtt` subtitles weren't recognized** at all.
- **Chosen subtitles disappeared when a file was remuxed** — on the transcode-reuse path every external subtitle you had ticked was dropped from the finished file.
- **Russian and Ukrainian season folders weren't understood** — `Фонари (Сезон 1)` and `1 сезон` now read as season 1, in either word order, and a trailing episode count (`Сезон 1, 8 серий`) no longer blocks the match.
- **Every episode in a season folder landed in season 1** — `Фонари (Сезон 2)` was read as season 1 no matter what the folder said. This is not cosmetic: a wrong season makes TV.app draw a second, duplicate season header, the same fault fixed above.
- **`Show 1.WEB-DLRip.avi` wasn't recognized as an episode** — filenames that repeat the show name, then the episode number, then release tags matched no pattern and were treated as films. Resolutions and files carrying their own year are excluded, so `Dune 2.2024.1080p.mkv` stays a film.
- **A folder that names its season now needs only one episode in it** — dropping a single file into `Show (Season 1)` works, provided the filename backs the folder up by repeating the show name. Where the folder name is the only evidence, three episodes are still required so a stray file can't rename itself after its parent directory.
- **Re-asking for a match repeated the search that had just failed** — the sheet was pre-filled with the raw filename, which is exactly the string that missed. It now offers cleaned-up guesses, best first.
- **A show synced in two sittings showed the same season twice** — adding a few episodes now and the rest later drew two identical "Season 1" headers in TV.app, each listing every episode. iOS derives each episode's season sort key from the album's sort string when the album is first created, but from the episode's own season number every time after, and never revisits the earlier rows — so the two batches disagreed forever. Episodes now carry the season number as their sort key from the start, which is what iOS itself uses. The same fault could split a show two other ways: two seasons each synced in one sitting used to collapse into a *single* section, and orphan recovery re-registered episodes into a different album than the pipeline did. Both are fixed alongside.
- **Deleting a TV episode left its show poster on the device forever** — each episode uploads two artwork files and the delete removed only one. Both go now, and `mediaporterctl heal` sweeps any left behind by earlier versions.
- **A failed delete could remove the file of a title that still existed** — cleanup ran even when the device never confirmed the deletion, which strands a title in TV.app that can't play. Files are now removed only after the device confirms; otherwise the bytes stay put and can be reclaimed later.

### New

- **Attach a subtitle by hand** — drop a `.srt`, `.ass`, `.ssa`, or `.vtt` onto a file row, or use "Add subtitle…". It behaves exactly like one found next to the video, including having its language worked out, and it survives re-analysis.
- **Set a subtitle's language yourself** — external subtitle rows have a language menu for when the guess is wrong or the file gives nothing to go on.
- **"Not a show…" when picking a series** — a film misfiled as a TV episode used to be stuck, because that picker only searches TV shows and no query typed there could ever reach the film. It now hands the file back to the movie editor.

### Diagnostics

- **`mediaporterctl heal` reports split seasons** — names the exact episodes to delete and re-sync to merge a duplicated season header, and leaves genuine multi-season shows alone.
- **`mediaporterctl heal` also reports collapsed seasons** — the opposite fault, where two seasons of one show share a single sort key and the TV app lists them as one season with the episode numbers repeating. The previous check looked only for a season spread across two keys, so a collapsed pair was reported as healthy. Found on a real library: two seasons of one show, 33 episodes in a single section, passed as clean.

## 0.9.0 — 2026-08-10

Large-batch release. Whole seasons now sync in one go: a 39-file / 73.6 GB batch (two Attack on Titan seasons plus five movies) landed 39/39 bound and playable on a real iPad. Getting there fixed a hard failure that made any sizeable batch impossible, taught us that the asset-expiry rule we'd been designing around measured the wrong thing, and closed several ways the app quietly wasted your time.

### Fixed

- **Syncing more than a few dozen files failed outright** — a batch of ~39 files died after about a second with "No AssetManifest received from device", while one or two files worked fine. It looked like a device limit; it was ours. While the device scans its library it streams progress messages — roughly one per file — and the code that waited for the manifest counted those against a 30-message budget it hadn't accounted for. Big batches exhausted the budget before the manifest arrived. The wait is now bounded by time rather than message count, and tolerates a device that goes quiet for minutes while indexing a large import.
- **Attack-on-Titan-style folders got no recognition at all** — files that lead with the episode number and carry no show name (`E1 «Beast Titan».mkv` inside `Shingeki no Kyojin S2 60 FPS/`) matched none of the filename patterns and fell through to being treated as movies. The show name and season are now read from the folder, with release noise (`60 FPS`, `1080p`, `WEB-DL`, `[Group]`) stripped off. Needs three or more episodes in the folder, so a stray file can't rename itself after its parent directory.
- **Wrong movie matched with full confidence** — `E5 «Historia».mkv` resolved to *Pirates of the Caribbean: Dead Men Tell No Tales*, poster and all, because the first TMDb search result was taken unconditionally. Matches are now ranked by how closely the title matches what was searched for, so `Rambo.First.Blood…` lands on *First Blood* (1982) instead of *Rambo: First Blood Part II*. Titles that are plainly just an episode marker skip the movie search entirely. Cross-language matching is untouched — a Russian title still resolves through TMDb's alternative titles.
- **`GoldenEye (1995)BDRip720p.mkv` lost its year** — the year pattern required a separator after the closing parenthesis, which this name doesn't have, so the whole filename became the search query. A year in brackets no longer needs anything after it.
- **Scene release tags polluted searches** — `Rambo.First.Blood.HDRip.Kubik.v.Kube.mkv` has no year and uses the same separator inside and outside the title, so the release group's name went to TMDb along with the title. Titles are now cut at the first unambiguous release tag. The vocabulary is deliberately narrow, so *A Complete Unknown* and *The Web* survive intact.

### New

- **Finished transcodes are reused instead of re-encoded** — if a run is interrupted after encoding, re-adding the same files now adopts the existing output and goes straight to ready. Previously every output was named with a fresh random name and nothing could match it back to a source, so an interrupted run meant re-encoding everything. Reuse requires the source to be unchanged and every encode setting to match; files are still re-tagged, so metadata edits take effect without a re-encode.
- **Pick a different film when TMDb isn't sure** — rows whose match was a judgement call show an amber "N matches" badge. Clicking it lists the alternatives with year and synopsis, plus a search box, and applying one costs a poster download rather than a re-lookup.
- **Clear all** — one button to empty the file list, instead of removing an accidental 40-file folder drop one row at a time.
- **TMDb responses are cached on disk** — searches, show and episode data, and posters are reused across launches (a week for data, a month for posters), so repeat imports don't re-query the API. The cache key excludes your API key, and only successful responses are stored.

### Reliability

- **The leftover-transcodes banner no longer promises what it can't deliver** — it used to say "ready to register without re-uploading" whenever a device was connected, without checking whether the device still had the matching bytes. Clicking Recover then reported "nothing to recover". It now asks the device first and says what's actually true, and the Recover button is hidden when there's nothing to recover rather than sitting there greyed out.
- **Interrupted transcodes are visible and reclaimable** — a killed encode leaves a file with no index that the scanner silently discarded, so the space couldn't be freed from the UI (3.8 GB in one case). These are now counted and cleared by Discard, while an encode in progress is left alone.
- **Corrected the asset-expiry rule** — the device drops announced files after a period of *silence*, not after a fixed time. A 39-file run had files starting more than six minutes after the manifest and every one of them bound. The previous reading would have flagged 38 of 39 healthy files as failures. Warnings now measure time since the last exchange with the device.
- **Status line no longer flickers between files** — the line fell through to a differently worded sentence for a frame after every upload.

### Diagnostics

- **Protocol failures say why** — the manifest wait now records what the device actually sent and how long it waited, in the app's normal log. A dropped connection and a slow device previously produced an identical one-line error, which is what made the large-batch failure hard to place.
- **Run separators in the log** — each run writes a dated banner, so a long session stays navigable.

## 0.8.2 — 2026-07-26

Reliability release. Hardening from a full code audit — graceful behavior when Apple's private frameworks or the device aren't in the expected state, clearer messaging when a sync can't be confirmed, and cold-start handshake tolerance so the first Send after plugging in doesn't fail spuriously. Verified on-device (AkmPad12 over USB) — a real transcode-and-sync of a 240 MB file plus the end-to-end smoke test.

### New

- **File list follows the active job** — during a run, the middle column auto-scrolls to keep the currently transcoding/uploading file in view (652a0f6).

### Reliability

- **Graceful failure on an incompatible macOS** — MediaPorter loads Apple's private device frameworks at runtime. If a future macOS renames or removes one of those APIs, the app now shows "MediaPorter isn't compatible with this version of macOS yet" (with a link to porter.md) and keeps analyze/transcode working, instead of crashing on launch. `mediaporterctl` exits with a clear message. A one-line diagnostic is sent so we hear about the breakage.
- **No more mid-sync crashes on unexpected device data** — malformed values from the device during the ATC handshake (a non-numeric sync anchor, a missing message field, an odd file attribute) now fail the sync with an error instead of hard-crashing the app.
- **Clear result when a sync can't be confirmed** — if the device drops the connection or never confirms the final commit, the run now says so ("device didn't confirm the final commit — check TV.app") rather than reporting success.
- **Duplicate check tells you when it's off** — if the device's library can't be read at the start of a run, the device panel now shows an amber note that already-on-device files won't be flagged, instead of silently treating everything as new.
- **Fixed a Wi-Fi stall path** — a failure to attach the SSL context to the AFC connection over Wi-Fi is now caught immediately instead of stalling ~60 s.
- **Fixed a possible hang reading large device libraries** — the on-device SQLite query now drains its output while the query runs, avoiding a pipe-buffer deadlock on very large libraries.
- **Cold-start handshake tolerance** — right after a device is connected or unlocked, its media daemon can take tens of seconds to answer the sync handshake (it's still waking up / scanning). The first Send used to fail here with a bare "handshake failed" after only two quick tries. It now retries up to four times with a growing back-off (~26 s of settle across attempts), shows "Device still waking up — retrying (N/4)…" so the wait reads as progress, and if it still can't connect explains the likely cause plainly ("still waking up or indexing… unlock the device, wait a few seconds, then Send again") instead of dumping the raw protocol reason. Verified on-device (AkmPad12, USB).

### Diagnostics

- **Framework logging preserved** — private-framework stderr now goes to `/tmp/mediaporter-stderr.log` (and rides along with Send Diagnostic) instead of `/dev/null`, so crash reasons are no longer lost after the first device connection.

## 0.8.1 — 2026-06-08

Patch release. A few quality-of-life touches on top of 0.8.0.

### New

- **Audio loudness normalization** — Settings → Transcode → "Normalize audio loudness (EBU R128)" applies the ffmpeg `loudnorm` filter to even out quiet-dialogue / loud-action mixes. Off by default, persisted. Only affects tracks that are being re-encoded (it needs a decode+encode); tracks copied as-is keep their original levels, and track disposition/codec/metadata are untouched.
- **Pre-Send size estimate** — the Send button now shows "≈ N GB to send", the summed predicted output size across the files about to sync (same estimator as the per-file resolution-picker "≈").

### Fixed

- **Clearer Wi-Fi sync failures** — when a sync to a Wi-Fi device fails, the status now hints that the device may have gone to sleep (a sleeping/locked iPhone or iPad stops advertising over the network and drops the connection); wake and unlock it, or use a cable for large syncs. Shown only for genuine transport failures on Wi-Fi targets — not for cancels, disk-full aborts, or USB.

## 0.8.0 — 2026-06-08

Minor release. **Sync over Wi-Fi** — no cable required — plus a multi-device picker that shows each attached iPhone/iPad's transport, a batch of pipeline reliability and performance hardening (fast abort on mid-sync connection loss, smarter disk preflight, probe/analyze no longer starves the async pool), and UI polish (bitrate hints, verified poster fallbacks). Every change was verified on-device (akm16pro) over both USB and Wi-Fi.

### New

- **Wi-Fi sync (USB-less)** — the full transcode → upload → register flow now works with the device on Wi-Fi, no cable. The blocker was a single API choice: the legacy `AMDeviceStartService` skips the SSL service handshake that network lockdown sessions require (`0xE8000012` over Wi-Fi). `AFCClient.init` now uses a three-step secure path — `AMDeviceSecureStartService` for the SSL handshake, `AFCConnectionOpen` on the service connection's socket fd (not the ref — that yields AFC error 11), and `AFCConnectionSetSecureContext` to route AFC I/O through the SSL context (without it Wi-Fi I/O stalls 60 s; over USB the context is nil so one code path serves both transports). Verified end-to-end over Wi-Fi via `mediaporterctl smoke-test`. Note: a sleeping device stops advertising `_apple-mobdev2._tcp` and drops off Wi-Fi within ~2 min.
- **Multi-device USB/Wi-Fi picker** — when more than one iPhone/iPad is attached, the device column shows a picker; each device carries a real per-transport badge (USB / Wi-Fi) from `AMDeviceGetInterfaceType`, replacing the old global USB heuristic. `DeviceMonitor` tracks transports per UDID (prefers USB, promotes Wi-Fi if USB drops). The incorrect "Wi-Fi not supported" hint is gone. `mediaporterctl devices` lists every attached device with its transport.
- **Bitrate hints (#12)** — the per-file row shows the measured source bitrate, and the recommendation banner now adds "These files run ~N Mbps at full resolution" when a downscale is on the table — the concrete "why downscale" signal.

### Fixed

- **Mid-sync connection loss now aborts fast (A2)** — the ATC send return code was proven meaningless as a liveness signal (must-ack sends return wild nonzero codes on perfectly successful syncs). The session now keys on the drainer thread observing transport death and aborts the next must-ack send (`checkOrThrow`) instead of uploading into a dead connection and stalling 120 s.
- **Disk preflight no longer over-rejects, and accounts for the real footprint (A8)** — copy-only files (which stream straight from the source) are excluded from the Mac-temp requirement; transcode/mux outputs are summed (they all coexist until end-of-run) with a separate reserve for the transient mux intermediates; the device side is sized on predicted *output* bytes (downscale/HEVC/AC3→AAC shrink them), backstopped by the existing per-file mid-sync poll. Also fixes a false "Not enough free space on Mac" when `volumeAvailableCapacityForImportantUsage` flakily reported 0 on a near-full volume.
- **Analyze no longer starves other async work (A5)** — `probeFile` ran its blocking ffprobe subprocess on a Swift cooperative-pool worker; four concurrent probes pinned the whole pool on a quad-core. It now runs off-pool, and a cancellation handler terminates the ffprobe child when analyze is cancelled.

### Performance

- **VideoToolbox capability is probed once, not per file (A6)** — the hardware-encoder check is cached for the app run instead of spawning a subprocess on every transcode.
- **Debug-only output probe gated (A7)** — the post-transcode `ffprobe` that fed the debug log is compiled out of release builds.
- **Cluster-extras list cached (A9)** — the show-extras sections no longer re-sort (locale-aware compare) on every 0.25 s progress tick; they recompute only when their content actually changes.

### Diagnostics

- **`bench-upload` reports the transport** — so a Wi-Fi-vs-USB throughput comparison self-labels. Measured on akm16pro: ~56–63 MB/s over Wi-Fi (1 MB chunk), above the older ~30 MB/s USB-2 baseline.
- **Poster-fallback branch logging** — `resolveEpisodePoster` logs which artwork branch fired (TMDb still / ffmpeg-extract / synthetic landscape). Verified end-to-end on device that a no-TMDb-match episode falls through to a generated synthetic landscape poster.
- **Faster Wi-Fi discovery** — `discoverDevice` waits longer for a Bonjour re-announce (15 s vs 5 s; USB still resolves in the first 100 ms) and returns the always-on monitor's device the moment it appears.

### Packaging

- **Plain DMG install window** — the install DMG ships an intentionally plain, background-free Finder window with the AppleScript as the single source of truth for icon positions; the unused placeholder background asset was removed.

## 0.7.0 — 2026-05-18

Minor release. TV-episode metadata finally renders correctly (series name, season number, episode order), pipeline reliability gets stat-verify + graceful cancel + adaptive AFC chunk on big files, and a new `mediaporterctl` CLI plus end-to-end smoke test add the first release-readiness gate.

### Fixed

- **TV.app header / season / episode-row prefix** — `series_name`, `sort_series_name`, `season_number`, `episode_id`, `episode_sort_id` now live in the `video_info` sub-dict of `insert_track` (snake_case), per the AMPDevicesAgent string-table cluster at 0x784603-0x784711. Previously these keys sat at `item` top-level and were silently dropped: TV.app header label went blank, every season card read "Season 0", and episode rows were prefixed `0.`. `item.episode_sort_id` is also emitted at item top-level (current iOS schema needs the duplicate). The kebab variants `show-name` / `season-number` route through a different code path (iTunes Store metadata, 0x770800) and are now explicitly avoided. Detail: CLAUDE.md rule #6 + `research/docs/HISTORY.md` 2026-05-15.
- **Unbound row → swept file** — `AFCUploader.upload` now re-stats the remote path after AFC write and throws `AFCError.sizeMismatch` if the device reports a different size than the local file. The pipeline catches that and emits `FileError(0)` for the asset, unblocking `SyncFinished` and preventing a broken row from binding. Matches the post-write verification in libimobiledevice / pymobiledevice3.
- **Detached-task assets blocked `SyncFinished`** — when the upload task threw inside the detached helper (e.g. `AFCError.sizeMismatch`, `cancelled`), the asset stayed in the device's pending-manifest forever and the foreground flow's `finishSync` timed out at 120 s. Now the catch path emits `FileError(0)` for that asset before propagating the error.
- **Cluster-extras lost on Apply-to-all** — re-analyzing a TV cluster after a metadata change (TMDb pick, show rename) wiped each job's `selectedExternalSubs` / `externalTracksToMux` / `burnInSubLang` because the captured `ClusterSelectionState` only stored audio + sub indexes. Cluster intent now snapshots the full extras set and restores it post-resolve. Regression tests in `ClusterSelectionCaptureTests`.

### New

- **Show portrait per-episode** — TV episodes now ship the show's portrait poster as `item.posterData` (falling back to the per-episode landscape still). The TV.app show-detail hero renders the portrait correctly; episode-row thumbs become portrait tiles. Phantom-`representative_item_pid` approach explored and closed — `research/docs/PHANTOM_REP_PID_TESTS.md` documents the T1–T5 matrix.
- **Graceful cancel finalization** — Cancel during a sync now flushes pending `FileError(0)` abandons through a short-deadline `finishSync` before tearing down the ATC session. Previously the session closed with abandoned assets still pending, which left the device's drainer thread waiting on a `SyncFinished` that never arrived for the next session.
- **Adaptive AFC chunk size** — `AFCClient.recommendedChunkSize(forFileBytes:)` picks 16 MB for files ≥ 300 MB, 4 MB below. Bench on a 1.21 GB file (akm16pro, 2026-05-18): 16 MB chunk wins at 36.2 MB/s vs 35.6 for 4 MB. Plateau ~36 MB/s — Lightning cap; USB-3 cable should re-bench higher. Per-call override on `writeFileStreaming` so one long-lived AFC connection picks the right chunk per file in a mixed batch.
- **`mediaporterctl` CLI** — new headless driver for the core pipeline. Commands: `sync <file>` (full transcode + upload + register, live progress bar), `delete <title> [--yes]` (lists matches by title-LIKE, deletes via `delete_track` + AFC remove), `bench-upload <file> [--chunks 1M,4M,16M,32M] [--passes N]` (AFC throughput sweep), `smoke-test [--fixture path] [--keep]` (release-readiness end-to-end check), `pull <remote>` (now auto-pulls `-wal` / `-shm` sidecars when remote ends `.sqlitedb`), plus existing `devices`, `analyze`, `recover`, `ls`, `stat`, `gate-test`, `streaming-test`.
- **TMDb proxy support** — the TMDb client honors `HTTPS_PROXY` / `HTTP_PROXY` env vars so users behind corporate proxies or geo-restricted networks can reach `api.themoviedb.org`. Set via launchd plist, shell profile, or `launchctl setenv`.
- **TMDb missing-key vs no-match** — banners now distinguish "no API key configured" from "key valid but no match", so users with a blank Settings field stop chasing a "the show doesn't exist" path.
- **Show-picker UX polish** — the multi-choice TMDb show picker scrolls with the keyboard, lands focus on the first row, and Enter confirms. USB pill filter now suppresses the iPhone-only Wi-Fi hint when the attached device is an iPad; iPhone-attached users get the right copy.

### Diagnostics

- **Send Diagnostic → self-hosted Bugsink** — Help → Send Diagnostic uploads the debug log tail + device + OS + ffmpeg-source to `https://bugs.porter.md` (self-hosted Bugsink). Default-on, toggleable in Settings. Replaces the GitHub-issue prefill path for bug triage. Privacy doc lists exactly what's sent.
- **Anonymous heartbeat** — bucketed daily counters (sync attempts, success/fail tallies, transcode-vs-copy split, device class) sent to the same Bugsink endpoint. No file names, no titles, no UDIDs. Default-on toggle in Settings. Privacy doc rewritten with the full data inventory.
- **Release-readiness test layer** — `swift test` now covers `buildSyncPlist` / `buildDeletePlist` wire-key invariants (12 new tests, run in 5 ms, no device). `mediaporterctl smoke-test` runs the full sync → verify → delete → verify cycle against a connected iPhone and exits 0/1. Recipe in `research/docs/RELEASE_TESTING.md`. 75/75 unit tests green; smoke verified PASS on akm16pro.

### Polish

- **CLI `pull` auto-pulls SQLite WAL/SHM** — when the remote is `.sqlitedb`, also fetches `-wal` and `-shm` siblings so the local snapshot reflects uncommitted writes. WAL is iOS MediaLibrary's journal mode; reading the main file alone gives a stale view.
- **Plan + research docs** — `research/docs/AMPDEVICES_AGENT_STRINGS.md` (canonical insert_track key cluster), `research/docs/ATC_PIPELINE_OPTIMIZATION.md` (punch-list vs external implementations), `research/docs/PHANTOM_REP_PID_TESTS.md` (show-detail header investigation), `research/docs/RELEASE_TESTING.md` (pre-tag recipe).

## 0.6.2 — 2026-05-14

Patch release. Phantom-device fix + observability overhaul + the long tail of post-0.6.1 polish: folder drops, AVI passthrough, USB-speed hint, "Auto" appearance, ffmpeg source in Settings, and Cyrillic / CJK audio-language inference for embedded AVI dubs.

### Fixed

- **Phantom "iOS Device · 1024p"** — when MobileDevice.framework reports an attach event but lockdown values are unreadable (Wi-Fi-discovered device with stale trust, or USB device mid-handshake), the UI used to render placeholders ("iOS Device", `1024p`, fabricated disk numbers) as if a real device was attached. `DeviceMonitor.allDevices` now hides devices with empty `deviceClass`; pending ones are re-queried by the polling loop and surface automatically once trust completes.
- **AVI / MPEG-4 ASP (DivX / Xvid) → matroska copy** failed with `Error submitting a packet to the muxer: Invalid argument (-22)`. Fix: `-fflags +genpts` synthesises PTS from AVI's DTS-only timeline, `-avoid_negative_ts make_zero` normalises the start offset, and the codec-gated `mpeg4_unpack_bframes` bitstream filter splits packed-bitstream compound packets that matroska rejects.
- **External-mux failure tail** — `ExternalMux` now reuses `Transcoder`'s `StderrTail` + termination-handler pattern, so failure messages carry the last 8 stderr lines and the 64 KB pipe can't deadlock.

### New

- **Folder drop** — drag a season directory and Mediaporter walks the tree (depth 6) to find the videos. Previously the folder was silently filtered (no video extension on the directory itself).
- **Plain-numbered TV detection** — files like `Show Name 01.mkv` parse as `S01E01` when ≥3 siblings share the prefix. Single-file drops in a populated folder enrich the sibling set with the parent dir's on-disk listing, so dropping `Jujutsu Kaisen 01.avi` still picks up the Rus subs/ sidecars nearby. False-positive guard keeps lone `Apollo 13.mkv` as a movie.
- **Audio-language inference for AVI dubs** — embedded streams with no `TAG:language` but Cyrillic / Hiragana-Katakana / Hangul / CJK bytes in the title now infer `rus` / `jpn` / `kor` / `chi`. Covers AVI releases whose only dub marker is the translator credit. New per-row audio-language picker (14-language shortlist) lets users override; the pick propagates across the cluster.
- **USB-speed hint** — the connection pill under the silhouette reads `● CONNECTED over USB-C 2.0 🐢` when the device's bus capability beats the negotiated speed; the turtle opens a popover naming the cable bottleneck and the device's actual USB ceiling (iPhone 15/16 Pro = 10 Gbps, iPad Pro M1+ = Thunderbolt, etc.). USB-2-only devices suppress the hint — the cable can't help. Read-only IOKit walk, no entitlements.
- **Settings → Appearance "Auto"** — `Tweaks.appearance` (`auto` / `light` / `dark`) replaces the binary toggle. Auto follows the macOS Appearance setting. Migration translates the legacy `tweaks.dark` `UserDefaults` key on first launch.
- **Settings → FFmpeg source** — new section showing `.bundled` / `.system` / `.missing` with a stateful icon, the resolved ffmpeg path (monospaced, truncating middle), and a `How to install ffmpeg` link to porter.md/setup#ffmpeg when missing.
- **Parallel transcode lookahead** — `runPipelined` spawns transcodes via `TaskGroup` with `K=max(2, min(4, cores/4))`. Upload loop awaits each file's `TranscodeReadyGate` so order is preserved, but transcodes run ahead of uploads.
- **Multi-device picker copy** — when ≥2 devices are attached, the picker leads with a disabled `Sync target — other devices stay idle` header so users with e.g. two iPads + an iPhone understand `Send` doesn't fan out.

### Diagnostics

- **Apple Unified Logging** — every `DebugLog` event mirrors to `os_log` under subsystem `md.porter.MediaPorter` (matches `CFBundleIdentifier`), category derived from the tag prefix (`afc`, `atc`, `cleanup`, `device`, `extracts`, `ffmpeg`, `ffprobe`, `opensubs`, `prereq`, `tmdb`, `zombie`). Inspect with `log stream --predicate 'subsystem == "md.porter.MediaPorter"' --info`, filter by category in Console.app, or `log show --info --last 1h`. The `/tmp/mediaporter-debug.log` plaintext mirror is preserved for `tail -f` and bug-report attachments. Scattered `NSLog` call sites routed through the same pipe so they show up under the subsystem too.
- **Severity levels** — `DebugLog.write` now takes a `level:` parameter (`.debug` / `.info` / `.notice` / `.error`, default `.info`) with convenience wrappers. Recovery actions emit at `.notice` (stale-asset clears, abandoned assets, SyncAllowed fallback, lockdown-trust recovery, zombie-ffmpeg kills) and hard failures at `.error` (`atc.finishSync.timeout`, `tmdb.refresh` fetch threw) so they survive `log show --last 1h` without `--info`. The `/tmp` plaintext mirror prefixes non-info entries with `NOTICE ` / `ERROR ` / `DEBUG ` so existing consumers keep working.

### Polish

- **In-DMG `.app` name** — both DMG variants now contain `MediaPorter.app` (was `MediaPorter-with-ffmpeg.app` for the bundled variant); the install shortcut and Spotlight see one canonical name. The DMG filename keeps `-with-ffmpeg` for download discoverability.
- **DMG window layout** — Finder icon view, 540×380 content area, `.app` on the left, `Applications` shortcut on the right, no background image. Plain by design.
- **In-app glyph matches the brand** — `AppGlyph` in the titlebar now renders the same pink film-strip mark used by the dock and DMG icons (was a procedural play-triangle gradient).
- **File → New Window removed** — a second window has no purpose for a singleton-pipeline app.
- **Plan + research updates** — F1 (Wi-Fi sync feasibility), F2 (Vision Pro investigation, concluded "don't ship"), R1 / R2 / R3 / R4 release-polish items shipped or spun out.

## 0.6.1 — 2026-05-14

Hotfix: large-file syncs (>~10 s upload) landed the row in TV.app but the row was unbound and the file got swept — title visible, Play did nothing.

### Fixed

- **Large-file binding** — `ATCSession.finishSync` was treating `SyncAllowed` as terminal-equivalent to `SyncFinished`. The device sends `SyncAllowed` early (right after MetadataSyncFinished / FileBegin) as "you may proceed" and it accumulates in the drainer inbox during long uploads; finishSync grabbed the stale message and returned before medialibraryd committed the asset, leaving the row with `base_location_id=0` and the bytes orphaned for background GC. Mini-clips worked because their upload finished before `SyncAllowed` arrived. Fix: drop pre-existing inbox entries on entry, wait strictly for `SyncFinished` (up to 120 s), fall back to `SyncAllowed` only after a 30 s grace period. Detail: `research/docs/HISTORY.md` "2026-05-14 — SyncAllowed is NOT terminal" + new CLAUDE.md rule #14.
- **`Send N to iPhone` button no-op when all files were skip-on-device** — button now counts files matching the actual `runPipelined` filter; if zero remain it shows a disabled "N file(s) already on device" with a hint to use the per-row badge to override. Skipped rows are dimmed.
- **`atc.FileProgress` heartbeat during upload** — sent every 5 s or 10 % during the AFC upload to keep medialibraryd's asset slot warm. (Turned out the binding bug was elsewhere, but the heartbeat is correct protocol behaviour and matches what real iTunes/Finder do.)

## 0.6.0 — 2026-05-14

The cluster-extras release. Drop a folder of episodes with dub / sub subfolders, pick studios / labels once at cluster level, and Mediaporter muxes each episode's extras into the transcode pass — with the user-chosen default audio surviving into the TV app. Plus the long tail of post-0.5.0 reliability + UX work, signing + notarization, and the first signed DMG shipping from porter.md.

### New

- **TV-show clustering** — episodes from the same drop are grouped by parsed (show name, year). One TMDb lookup per cluster (not per file), one show-pick re-applies across every episode. A pending-pick is surfaced as a single resolvable conflict instead of N modal prompts.
- **Cluster-scoped selection (#11a / 11b)** — audio / sub / resolution / burn-in changes on one episode raise an "Apply to all N other episodes?" popover that auto-dismisses after 5 s. "Always" toggle silences the prompt entirely; reachable from both the popover and Settings → TV shows.
  - Intent is stored as `(lang, codec)` pairs, not stream indices — survives across episodes where track order differs.
  - When a sibling has no matching `(lang, codec)` for the cluster's audio intent, fall back to selecting every audio track instead of bricking the output with an empty audio map.
- **External-track scanner (#11c)** — walks the source directory (depth ≤ 4) for `.mka / .ac3 / .eac3 / .flac / .aac / .m4a / .opus` (dubs) and `.srt / .ass / .ssa / .vtt` (subs). Groups by parent folder = label, infers language from path tokens, detects "forced" subs by token (`forced`, `signs`, `songs`, `надписи`, `форсированные`). Scanner runs once per directory, not once per file.
- **ClusterExtrasSection UI (#11d)** — collapsible section at the top of the file list, one per cluster with extras. Per-studio audio checkbox + Default radio (CLAUDE.md #10 compliant: exactly one default at output); per-label sub checkbox + "Burn in" radio that auto-includes the sub in the mux and flags the file for transcode.
- **External-track mux pass (#11e)** — pre-transcode ffmpeg pass combines source video + selected dubs / subs into an intermediate MKV (codec-copy, chapters + data streams stripped, ASS / SSA pre-converted to SRT, exactly one default audio). The existing transcode stage runs against the intermediate unchanged.
- **Burn-in on cluster-extras subs** — selecting Burn-in on a cluster-extras sub label is now end-to-end: the sub is auto-included for the mux, the burn-in language is carried through the mux, and the post-mux re-probe rewrites the burn-in target to the newly embedded subtitle stream index. Works for direct picks and for propagated burn-in language from a sibling.
- **OpenSubtitles auto-fetch** — when API key + login + languages are set in Settings, analyze fetches missing-language SRTs via moviehash / TMDb id into `~/Library/Caches/MediaPorter/opensubtitles` and includes them in the next pipeline run.
- **Burn-in subtitles** — embedded text (libass via `-vf subtitles=`), sidecar SRT, and bitmap (PGS / VOBSUB via `filter_complex overlay`) are all burnable. Bitmap canvas size is picked per codec (1920×1080 for PGS, 720×576 for DVD); downscale is applied after overlay so burned glyphs scale with the picture.
- **Anime episode handling** — filename parser learned `S01 - E01`, `Show.S01E01-Final`, and friends; episode picker race fix prevents stale TMDb responses from clobbering current selections; tagger drops the "0." prefix on TV episodes by writing `episode_sort_id` to the insert_track plist.
- **Duplicate skip (#10b)** — analyze pulls a snapshot of the device's `MediaLibrary.sqlitedb` via AFC and flags files whose (title, durationMs ±2 s) already exist. Skipped by default; per-row override puts them back into the queue.
- **Streaming registration (#8)** — ATC session opens before the upload loop; per-file `FileBegin/FileComplete` fires the moment AFC finishes a file; medialibraryd commits rows continuously. Replaces the previous "one big register call at the end" path. Failed registration leaves bytes on the device with a "Retry Registration" menu item that re-runs just the ATC step.
- **Mid-sync disk watchdog (#5 / #9)** — background poll every 10 s queries device free space and aborts cleanly if it drops below 256 MB during a long upload; per-file preflight checks file size + 256 MB headroom before each FileBegin. Previously a runaway Photos / iCloud sync mid-upload surfaced as a cryptic AFC write error several minutes in.
- **Parallel analyze (#10)** — analyzeAll runs probe + decision + TMDb resolve in waves of up to 4. Cluster resolution is deduped per cluster id so 8 episodes of the same show fire one TMDb search instead of 8.
- **Storage-aware recommendation banner (#3)** — banner respects the device's panel resolution by default; Settings → Transcode → "I AirPlay or cast to a 4K display" toggle flips it to keep originals.
- **Zombie ffmpeg sweep (#6)** — at launch, sweep system ffmpeg processes whose command line references the app's temp prefix and SIGKILL them. Recovers cleanly from a previous SIGKILL / panic that bypassed `ActiveProcesses.cancelAll()`.
- **Orphan-aware cleanup (#2)** — "Clean Up Staged Media Files" cross-references the device's `AssetManifest` and removes only true orphans under `/iTunes_Control/Music/F*/`. Surfaces leftover transcoded `.m4v` outputs from previous failed runs with a one-click cleanup banner.
- **Help menu — bug report + diagnostic info** — one-click captures a redacted report (app version, OS, device, last debug log tail) and opens a pre-filled GitHub issue.
- **ffmpeg precheck at launch** — surfaces a one-shot dialog with `brew install ffmpeg` guidance when ffmpeg is missing on $PATH; verdict logged to the debug log. Release builds will bundle ffmpeg inside the `.app`.
- **Cancel + Retry per row** — Cancel button on the bottom timeline kills every in-flight ffmpeg (mux pass, ass→srt pre-pass, main transcode all participate now), unwinds the AFC upload at the next 1 MB chunk, and abandons in-flight ATC asset registrations. Retry button on a failed row re-runs only that file.
- **Hold-to-preview poster** — hold any row's poster thumbnail to see the full-size artwork (show portrait + episode still side by side for TV).
- **Multi-device support** — picks iPad first when multiple devices are attached; explicit override is persisted across launches.
- **CLI 'pull' command** — `mediaporterctl pull <devicepath>` reads any file off the device via AFC, mirroring Apple's Finder behaviour. Useful for protocol debugging and inspecting on-device state.
- **Sign-and-notarize pipeline** — `MacApp/scripts/build-app.sh` + `release.sh` produce a signed + notarized + stapled DMG via Developer ID. Hardened runtime with `disable-library-validation` for the bundled `libcig.dylib`. First public DMG hosted on [porter.md](https://porter.md).
- **AppIcon generation** — `AppIcon.icns` is built from the runtime brand mark composition; same artwork used in dock, Finder, and Spotlight.

### Changed

- **Default audio is preserved through transcode** — the final ffmpeg pass now pins the input's existing `default` disposition (set by the cluster-extras mux step on the user's chosen dub) instead of always forcing track 0 as default. The Default radio in ClusterExtrasSection is now wired all the way to the TV app.
- **Burn-in forces a transcode** — `needsReencode` / `videoBeingReencoded` return true when `burnInSubtitle` is set or a deferred `pendingBurnInExtraLang` is staged. Previously a sibling that received a propagated burn-in onto otherwise-compatible video would skip ffmpeg and silently drop the burn-in.
- **`reclusterJobs` migrates cluster state** — when "Set show…" reassigns a job to a new cluster, `clusterExtras` and `clusterSelections` move with it. Old keys are GC'd when no remaining job references them.
- **TMDb `original_language` fallback for untagged audio** — embedded audio with no `language` tag (or `und`) inherits the title's `original_language` so the iPad TV-app switcher doesn't surface every untagged anime track as "Unknown".
- **Two-artwork sync** — every TV episode gets both a show portrait (used as the Library tile) and an episode still. Movie posters stay single-artwork.
- **Honest UX during the post-upload register wait** — finishing-sync stage no longer flashes "0 synced" while medialibraryd commits; the timeline reads "X on device" until rows actually land, then flips to "X synced" + Clear button. Transcode / tag no longer clobber the device-card status while uploads run in parallel.
- **Selection-aware work classification** — deselecting an incompatible track flips `needsReencode` off if it was the only reason to transcode. AC3-only files where the user dropped the AC3 track now copy through without any ffmpeg pass.
- **Cmd-Q guard while syncing** — confirms before quitting during an active run so half-uploaded files don't leak as orphans.
- **Dock icon set programmatically** — no .icns dependency at debug-build time; release builds use the icns bundled into Resources.
- **Cleanup confirmation shows total size** — Device → Clean Up surfaces "Free up X GB" instead of just a file count.
- **Same-language sub warning** — when two subs share a language code, the row warns that the iOS picker dedupes them into a single entry regardless of `title` / `handler_name` / disposition. Verified on iPhone 16 Pro / iOS 26.4.2 via `scripts/test_subtitle_picker.py`.
- **Tagger no longer hangs** — `ffmpeg` stdin is detached from the tty and tagging waits on `terminationHandler` continuations instead of `waitUntilExit`. Long tagging operations on big files don't freeze the UI.

### Fixed

- **Cancel during mux leaked a zombie ffmpeg** — `ExternalMux.mux` and `convertAssToSrt` now register their `Process` with the shared `ActiveProcesses` registry, so `Transcoder.cancelAll()` reaches them. SIGTERM then SIGKILL after a 2 s grace, identical to the main transcode pass.
- **Burn-in on cluster-extras subs silently dropped** — fixed end-to-end (see "New" → Burn-in on cluster-extras subs).
- **Always-apply toggle was a roach motel** — once enabled in the popover, the popover never resurfaced (because Always silently propagates) so the toggle was unreachable. Now also in Settings → TV shows.
- **Burn-in chip disappeared on siblings after propagation** — sibling jobs with compatible video had `videoBeingReencoded == false`, so the UI hid the burn-in flame. Now any non-nil burn-in (resolved or deferred) makes the chip render.
- **PGS burn-in on a 4K → 1080p downscale** — bitmap subtitle was overlaid at the source canvas then ignored on scale, leaving subs in the top-left corner. Now scales to source dims before overlay, then downscales the composite. Sub text scales with the picture.
- **Stale assets bricking SyncFinished** — parse `AssetManifest`, send `FileError` (ErrorCode 0) for any AssetID that isn't ours. Prevents the device from waiting forever for assets from a previous failed run.
- **TV episode "0." prefix in TV.app** — `insert_track` plist was missing `episode_sort_id`. Without it the TV app couldn't sort and prefixed every title with "0.".
- **852p banner copy** — the recommendation banner was extracting the device's panel height (852 for iPhone 16 Pro) and reporting it as the target. Now reports a ResolutionLimit name ("1080p", "Original") instead.
- **Misleading "recommend 1080p" banner on AirPlay setups** — replaced by the storage-aware + AirPlay-to-4K logic.
- **Hung transcoder after a previous run** — `unwedge` path clears `isAnalyzing / isRunning` flags and the cancel state when a previous run died unexpectedly; "Clear" button on the bottom timeline reaches `synced` jobs only.

### Protocol / framework

- `dlopen` Apple's `MobileDevice.framework` and `AirTrafficHost.framework` at runtime — no admin prompts, no `SMAppService` dialog, no sudo. The `pymobiledevice3 remote start-tunnel` step is Python-reference-only.
- Wired `ATHFileError`, fixed `AT*` return-type signatures in the ctypes shim, ported stale-asset `FileError` flow from the Python reference.
- Per-stream `disposition.default` propagated from `ffprobe` through `StreamInfo.isDefault`; final transcode pins exactly one default at output (mp4 muxer forces ≥1 default).

## 0.3.2 — 2026-04-13

Corrects the iPad audio-language-switcher rule and drops a lot of incidental re-encoding along the way. Previous versions believed "every audio track must share a codec or the switcher disappears" and normalized the whole track set; the real rule is codec-specific and much cheaper.

### Changed

- **AC3 → AAC transcode, AAC + EAC3 copy.** The iPad TV app decodes AC3 but silently drops AC3 tracks from the audio-language selector. AAC and EAC3 are both listable and can coexist freely. The pipeline now transcodes only the AC3 tracks (stereo 256k / 5.1 384k AAC) and copies AAC + EAC3 through untouched, so a typical `ac3 + eac3` release gets its 5.1 EAC3 preserved bit-perfect instead of being re-encoded. `compat.COMPATIBLE_AUDIO_CODECS` drops `ac3`.
- **Exactly one default audio track, enforced at ffmpeg invocation.** A track that carries `default` disposition on every audio stream (or inherits multiple defaults from a careless source) kills the switcher entirely. `build_ffmpeg_command` now always emits `-disposition:a:0 default` plus `-disposition:a:N 0` for the rest, regardless of source state. The MP4 muxer still forces at least one default, so "no defaults" is not a failure mode.
- **`_partition_jobs` no longer force-remuxes mixed-codec files.** Per-stream codec decisions in `compat.evaluate_compatibility` are authoritative — files with AC3 partition into `needs_transcode` naturally, files with only compatible codecs in different flavors (e.g. `aac + eac3`) pass through as copy.

### Removed

- `mediaporter.audio.pick_normalization_codec()` and `target_bitrate_for()` — both existed only to implement the incorrect "pick the best codec and normalize everything to it" rule. Their callers in `transcode.py`, `pipeline.py`, and `progress.py` have been simplified accordingly.

### Research

- **`research/docs/AUDIO_SWITCHER_RULE.md`** — full experimental matrix (11 variants A–K) proving the codec-specific rule. Source file: `The.Luckiest.Man.in.America.2024.AMZN.WEB-DL.1080p.mkv` with 4 audio tracks (2× RU AC3, 1× UK AAC, 1× EN EAC3 5.1). Every outcome is explained by "AAC/EAC3 listable, AC3 silently filtered, need ≥2 listable tracks, exactly one default."
- **`scripts/test_audio_switcher.py`** — reproducible test harness. Builds all 11 variants from one MKV, generates distinct labeled cover JPEGs per variant (so they're identifiable on-device by color and big letter), and syncs them via `mediaporter.sync.sync_files`. Supports `--only A,B,C`, `--no-build`, `--no-sync` for iterative workflows.
- **CLAUDE.md finding #15** rewritten. The 2026-04-06 "all tracks must share a codec" assumption was conflating the AC3-specific filter with a codec-uniformity requirement.

## 0.3.1 — 2026-04-10

Pipelined transcode+upload, smarter audio normalization, safer ffmpeg handling, and disk-space-aware runs with a full summary at the end.

### New

- **Pipelined transcode + upload** — each file streams to the device via AFC as soon as its transcode finishes, instead of waiting for the entire batch. A dedicated uploader thread drains a queue fed by the transcode workers; the short ATC registration session still runs once at the end. Two progress displays (transcode above, upload below) render simultaneously via `rich.Live` + `Group`.
- **Smart audio normalization** — mixed-codec files now normalize to the best codec already present in the file (EAC3 > AC3 > AAC) instead of always AAC. Tracks that already match the target use `-c:a copy`, so an `ac3 + eac3` file re-encodes only the AC3 track and preserves the EAC3 surround bit-perfect. New helpers: `mediaporter.audio.pick_normalization_codec()` and `target_bitrate_for()`.
- **Disk space preflight** — before launching any ffmpeg, checks Mac temp (`shutil.disk_usage`) and device free space (lockdown `com.apple.disk_usage` domain) against an upper bound of `sum(source_sizes) * 1.1`. Fails fast with a clear error instead of filling temp or the device mid-transcode.
- **End-of-run summary** — total time, transcode wall clock (parallel), upload wall clock, bytes transferred, peak per-file speed, average sustained speed, Mac + device free space before/after with deltas.
- **Richer `devices` command** — shows device name, model friendly name (iPad Pro 12.9" (3rd gen) etc.), iOS/iPadOS version, model number, native display resolution, and optimal transcode target. Added ~60 iPad/iPhone ProductType → model mappings (iPad7–16, iPhone XS through 16). Queries via `AMDeviceCopyValue` on a short lockdown session.
- **Interactive mode with no args** — `mediaporter` by itself now routes to interactive drag-and-drop mode (was printing `--help`).
- **Verbose ffmpeg passthrough** — `-v` mode now tags each stderr line with the output filename, so you can see what both parallel transcodes are doing side by side.

### Changed

- **Forced remux on mixed-codec audio** — `_partition_jobs` now promotes files with mixed audio codecs to `needs_remux=True` even when the container is already MP4, so the iPad audio switcher stays functional.
- **Split sync module** — `mediaporter.sync` exposes `make_sync_file_info()`, `afc_upload_one()`, and `register_uploaded_files()` so the pipeline can drive upload and registration independently. `sync_files()` is now a thin wrapper around these helpers.
- **Python version** — bumped to 0.3.1 (the 0.3.0 tag was the native SwiftUI app release; this is the Python CLI catching up with its own minor version).

### Fixed

- **ffmpeg stderr pipe deadlock** — long transcodes (2h+ 1080p files) would freeze partway through with a stuck progress percentage. Root cause: `subprocess.Popen(..., stderr=PIPE)` with only stdout being drained; once ffmpeg's stderr filled the ~64 KB OS pipe buffer, ffmpeg blocked on its `write(2)` and stopped emitting stdout progress. Now `transcode()` drains stderr on a background thread into a rolling 200-line tail for error reporting (and live passthrough in `-v` mode).
- **Ctrl+C doesn't kill ffmpeg** — the old `ThreadPoolExecutor` shutdown would hang waiting for workers that were themselves blocked on ffmpeg output. A new module-level process registry in `transcode.py` and a `cancel_all()` helper let the pipeline explicitly `terminate()` every in-flight ffmpeg on `KeyboardInterrupt`, then wait 5 s before escalating to `kill()`. Workers unblock cleanly and the executor shuts down.
- **`sync_all()` removed** — the old dead helper was replaced by the pipelined `transcode_and_sync()` path.

### Protocol / framework additions

- `AMDeviceCopyValue` and `AMDeviceStopSession` wired into the ctypes bindings.
- `CFNumberGetValue` added with a `cfnumber_to_int()` helper for reading numeric lockdown values (disk capacity/free bytes).
- `query_device_details(device)` and `query_device_disk_space(device)` — short-session lockdown queries that return device name, ProductType, iOS version, model number, and `(free_bytes, total_bytes)`.

## 0.2.1 — 2026-04-06

Reliability improvements for large file transfers and interactive UX enhancements.

### New

- **Upload-first sync architecture** — files are uploaded via AFC before the ATC session starts. The ATC session is now seconds instead of minutes, eliminating timeouts for multi-GB files. Interrupted uploads no longer leave ghost entries in the TV app.
- **Interactive subtitle selection** — checkbox multi-select for which subtitle tracks to embed (space to toggle, enter to confirm).
- **Interactive metadata correction** — when TMDb can't match a filename, prompts for manual title/year input and re-searches.
- **Fallback poster generation** — auto-generates a dark poster with title text (via Pillow) when TMDb has no poster art. Every file gets a poster.
- **Verbose upload progress** — `-v` mode now shows upload percentage every 10% during AFC transfer.

### Changed

- **Analysis display moved after selection** — stream actions now reflect the actual plan (selected tracks, force-AAC normalization) instead of showing all streams as "copy" before the user chooses.
- **Thread-based ATC message reading** — replaced SIGALRM with daemon threads for read timeouts. Ctrl+C now works reliably during sync (previously trapped in native ctypes calls).
- **SyncAllowed as sync-complete signal** — for large files, the device may send SyncAllowed (idle handshake) instead of explicit SyncFinished. Both are now recognized as success.

### Fixed

- **5GB+ file sync** — previously failed due to ATC session timeout during long AFC uploads. Upload-first architecture eliminates this entirely.
- **Ghost entries on failed sync** — metadata was registered before file upload, leaving unplayable entries in Movies tab. Now metadata is only registered after files are on device.
- **Ctrl+C hanging** — native `ATHostConnectionReadMessage` blocked Python signal delivery. Thread-based reads allow clean interruption.
- **Stale sync plists** — accumulated plists from failed experiments could confuse the device. Cleanup integrated into sync flow.

### Protocol discoveries

- ATC session goes stale during long AFC uploads (>5min) — device resets sync state
- Device sends InstalledAssets/AssetMetrics/SyncAllowed cycle as idle heartbeat after processing sync
- Opening new AFC connection (AMDeviceConnect+StartSession) during active ATC session can interfere with ATC state
- FileBegin before AFC upload keeps ATC session aware of in-progress transfer

## 0.2.0 — 2026-04-06

Complete rebuild of mediaporter. Replaced pymobiledevice3-based transfer with native ATC protocol implementation via ctypes. Full end-to-end video sync to iPad TV app from Python.

### New

- **Native ATC sync engine** — pure ctypes implementation using Apple's MobileDevice, AirTrafficHost, and CoreFoundation frameworks. No pymobiledevice3 dependency.
- **TV series support** — episodes appear in TV Shows tab grouped by show/season. Automatic detection from filename via guessit.
- **TMDb metadata lookup** — automatic title, year, genre, overview, and poster art from The Movie Database.
- **Poster artwork in TV app** — poster JPEG uploaded via Airlock and referenced in sync plist. Displayed in TV app browse view.
- **Fallback poster generation** — when TMDb has no poster, generates a simple dark poster with title text using Pillow. Every file gets a poster.
- **Interactive audio selection** — per-language track picker when multiple dubs exist (e.g., three Russian translations). Arrow-key navigation, auto-selects single-track languages.
- **Interactive subtitle selection** — checkbox multi-select for which subtitle tracks to embed. Space to toggle, enter to confirm.
- **Interactive metadata correction** — prompts for title/year when TMDb can't match the filename. Re-searches with corrected input.
- **Mixed audio codec normalization** — detects mixed codecs (e.g., AAC + EAC3) and normalizes all to AAC so iPad shows the audio language switcher.
- **Parallel transcoding** — `-j N` flag for ThreadPoolExecutor-based multi-file transcoding.
- **Rich progress UI** — multi-file progress bars for transcoding, transfer speed display for sync.
- **VideoToolbox hardware acceleration** — automatic detection and use of Apple's hardware HEVC encoder.
- **Convenience launcher** — `./mediaporter` shell script at project root for quick access.
- **Ping/Pong keepalive** — handles device keepalive during large file transfers (5GB+).
- **Stale asset cleanup** — parses AssetManifest and sends FileError for pending assets from previous failed syncs.
- **Config file support** — `~/.config/mediaporter/config.toml` with .env file auto-loading for API keys.

### Changed

- **CLI redesign** — `mediaporter movie.mkv` works directly without a subcommand. Custom Click group routes unknown args to the default sync command.
- **Version bumped to 0.2.0** — reflects the complete rebuild.
- **MP4 track naming** — uses `handler_name` instead of `title` metadata (title doesn't survive MP4 muxer).
- **Subtitle embedding** — subrip/ASS/SSA auto-converted to mov_text for MP4 container.
- **Audio channel mapping** — >6ch downmixed to 5.1 (384k), stereo at 256k AAC.

### Removed

- **pymobiledevice3 dependency** — replaced by native ctypes calls to Apple frameworks.
- **Direct SQLite DB modification** (`mediadb.py`) — confirmed dead end; medialibraryd reverts changes.
- **Old transfer module** (`transfer.py`) — replaced by `sync/` package.
- **Old device module** (`device.py`) — replaced by `sync/device.py`.

### Fixed

- **MetadataSyncFinished ordering** — must be sent before file upload to avoid ATC session timeout on large files.
- **Wire command name** — `FinishedSyncingMetadata` on the wire, not `MetadataSyncFinished`.
- **String anchors** — all DataclassAnchors and AssetIDs must be strings, not integers.
- **Binary plist format** — sync plists must be FMT_BINARY, not XML.
- **HEVC copy tag** — `-tag:v hvc1` required even when copying HEVC streams.
- **ffmpeg M4V muxer** — uses `-f mp4` to avoid the ipod muxer which doesn't support HEVC.

### Protocol discoveries

- `is_movie: True` in sync plist sets `media_type=2048` (visible in TV app Movies tab)
- `is_tv_show: True` with `tv_show_name`/`season_number`/`episode_number` creates TV episode entries
- `location.kind: "MPEG-4 video file"` sets `location_kind_id=4`
- Airlock staging (`/Airlock/Media/Artwork/<AssetID>`) needed only for poster artwork, not for video files
- `artwork_cache_id` in plist item dict links uploaded poster to the media entry
- iPad requires same audio codec across all tracks for the language switcher to appear

## 0.1.0 — 2026-04-01

Initial implementation with pymobiledevice3-based file transfer. Transcoding pipeline working, but sync created entries with incorrect media_type (invisible in TV app).
