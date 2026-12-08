# mediaporter — Findings History

Chronological log of trace-level findings during the ATC reverse-engineering work. The current actionable rules are summarized in `/CLAUDE.md`; this file is the long-form evidence behind them.

If a finding here was later corrected, the correction is noted inline (or at the bottom under "Resolved questions"). When in doubt, `/CLAUDE.md` is the source of truth.

---

## 2026-12-08 — `disable-library-validation` is not needed

**Question.** `MediaPorter.entitlements` carried `com.apple.security.cs.disable-library-validation` on the theory that the hardened runtime refuses to `dlopen` the Apple-signed `MobileDevice.framework` and `AirTrafficHost.framework`. Is that true?

**No.** Library validation admits Apple platform code and code signed with the process's own Team ID. Measured on macOS 27.2 (m5x), Developer ID signing, `--options runtime`, no entitlements:

- A probe binary `dlopen`ed MobileDevice, AirTrafficHost and a BKY9R5336T-signed `libcig.dylib`: all OK.
- Control: the same `libcig.dylib` re-signed ad-hoc was refused — `mapping process and mapped file (non-platform) have different Team IDs`. So validation was really enforced; with the entitlement the ad-hoc copy loaded.
- `mediaporterctl smoke-test` on AkmDuo (USB): PASS twice (synced, row bound, file on device, deleted).
- The app built by `build-app.sh` and signed by `release.sh`'s `sign_app` with an empty entitlements dict: `vmmap` shows all three libraries mapped, no `prereq.frameworks` error, AkmDuo shown connected.

**Consequence.** The entitlement is gone (next release after 0.9.1). The one thing that now matters is that `release.sh` signs `libcig.dylib` with our Developer ID: an unsigned or other-team copy fails to load and the app shows the framework-compatibility alert. `release.sh` stops if it can't find `libcig.dylib`; Swift 6.4 moved it to `MediaPorter_MediaPorterCore.bundle/Contents/Resources/`, which the old hard-coded path would have missed. Not measured: a notarized, quarantined copy (library validation does not depend on notarization), and any macOS older than 27.2 — the app supports macOS 14+, so run the smoke test on an older macOS before the release that drops the entitlement if one is at hand.

## 2026-08-20 — `delete_track` destroys the bound file (no-reupload repair is dead)

**Question.** A collapsed season (CLAUDE.md #6) is repaired by deleting the wrongly-keyed rows and re-syncing them, because `album_order` is stamped from the row's own `season_number` at INSERT time. That needs the source files. Can the repair be done without them, reusing the bytes already on the device — the trick `recoverOrphansEndToEnd` uses ("No re-upload — purely reuses bytes already on the device", `OrphanRecovery.swift:56`)?

**Design tested.** Read the row's metadata off the device DB, `deleteFromDevice(syncIDs:, mediaPaths: [], artworkSyncIDs: [])` — empty lists, so our own AFC cleanup removes nothing — then `registerUploadedFiles` against the same `devicePath`/`slot` with a fresh asset ID.

**Result: the bytes do not survive the delete.** Measured on AkmPad12 with the disposable fixture `Mediaporter.Alpha.S01E01.mp4` at `/iTunes_Control/Music/F10/QUKJ.mp4` (65731 bytes):

- Before: row bound, `afc.fileSize` returns the size, so the pre-flight "bytes present" guard passed.
- After the round trip: the new row reads **BOUND** at the same path, and `mediaporterctl verify` reports it as healthy — but `AFC open '/iTunes_Control/Music/F10/QUKJ.mp4'` fails with **error 8**. A 1 GB control file in `/iTunes_Control/Music/F15/` pulled fine in the same session, so AFC itself was healthy and the file is genuinely gone.

**Cause, already documented in our own delete path.** `mediaporterctl delete` prints it: *"AFC cleanup: 0 media file(s) … (zero is normal — medialibraryd typically deletes the bound file itself when delete_track commits)."* Passing empty `mediaPaths` only suppresses OUR AFC cleanup; medialibraryd sweeps the file on its own when the row that binds it goes away. There is no "delete the row, keep the bytes" primitive.

**Worse, it fails silently.** The re-registered row is `base_location_id != 0` and passes every bind check we have, so `pipeline.verify` and `mediaporterctl verify` both call it BOUND. This is the "title in TV.app that won't play" state of CLAUDE.md #14, reached from a new direction — bind-ness does not imply the bytes exist. Any future repair that deletes a row must assume the file dies with it.

**Consequence.** Repairing a collapsed season always costs a re-upload. When the original sources are gone, the only route is to recover them FROM the device first (`mediaporterctl pull` each `/iTunes_Control/Music/Fxx/*.mp4`), and only then delete and re-sync. The experiment code was reverted; nothing shipped.

---

## 2026-04-01

- Finder sync creates TV app entries with `media_type=8192`, `media_kind=1024` ("Home Video") — later confirmed wrong target; correct values are 2048/2/4.
- The `integrity` field (57 bytes) is a Grappa-signed hash, not a simple file hash.
- socat usbmux capture does NOT work on iOS 17+ (Finder uses RemoteXPC tunnels).
- The ATC conversation gets to `SyncAllowed` but `BeginSync` fails with ErrorCode 12 (Grappa auth missing).
- All previously synced movies were lost during DB experimentation — DO NOT push modified DBs.
- `cfgutil` has NO media sync commands (dead end).
- `ATMD5SignatureProvider` exists as legacy fallback — DOES NOT work on iOS 26 (still ErrorCode 12).
- AMPDevicesAgent runs as USER (not root) and handles all ATC/Grappa internally.

## 2026-04-02 — LLDB Trace Capture (BREAKTHROUGH)

- Grappa is used by all sync tools — 84-byte blob in `RequestingSync.Params.HostInfo.Grappa`, generated by AirTrafficHost.framework internally.
- Correct ATC flow: `SendHostInfo → ReadMessage(×4) → SendMessage(RequestingSync with Grappa) → ReadMessage(×3) → SendMetadataSyncFinished → ReadMessage(×3) → SendFileBegin → [FileProgress] → SendAssetCompleted`.
- Our process gets Grappa=0 — `ATHostConnectionGetGrappaSessionId` stays 0 throughout; framework never initializes Grappa for unsigned processes.
- HostInfo must be minimal: `{LibraryID, SyncHostName, Version="12.8"}` — NO HostID, NO HostName.
- RequestingSync includes: `{DataclassAnchors={Media=0}, Dataclasses=(Media, Keybag), HostInfo={Grappa=<84 bytes>, LibraryID, SyncHostName, SyncedDataclasses=(), Version="12.8"}}`.
- ErrorCode 12 = no Grappa; ErrorCode 4 = invalid Grappa blob; ErrorCode 23 = wrong message sequence.
- Only 3 services needed: `com.apple.afc`, `com.apple.atc`, `com.apple.mobile.notification_proxy`.
- Finder uses low-level Send/Receive directly (322 Send, 133 Receive) — does NOT use ATHostConnectionSendSyncRequest etc.
- Third-party tools use the high-level ATHostConnection API — framework generates Grappa blob internally.
- Trace logs in `traces/`, analysis in `TRACE_ANALYSIS.md`.

## 2026-04-02 — AirTrafficHost PoC

- MobileDevice.framework works WITHOUT sudo/tunnel — `AMDCreateDeviceList()` + `AMDeviceConnect()` + `AMDeviceSecureStartService("com.apple.atc")` all succeed from an unsigned Python process via usbmuxd.
- AirTrafficHost.framework loads and connects — `ATHostConnectionCreateWithLibrary()` returns valid handle, receives InstalledAssets/AssetMetrics/SyncAllowed.
- Both ATC and ATC2 services start via `AMDeviceSecureStartService` with SSL contexts.
- Grappa fails because CoreFP needs `com.apple.private.fpsd.client` entitlement — fairplayd rejects requests from unsigned processes.
- AMPDevicesAgent XPC confirmed BLOCKED — `NSCocoaErrorDomain Code=4097` when calling `fetchDeviceIdentifiersWithReply:` (needs `com.apple.amp.devices.client` entitlement).
- AMPDevicesClient class works via PyObjC — `connect()` succeeds but XPC calls are rejected.
- ATC2 service connects but sends no initial message — may use request-based protocol.

## 2026-04-02 — Grappa Replay & CIG

- Grappa replay WORKS — replaying the 84-byte blob (from `yinyajiang/go-tunes`) in our `RequestingSync` gets `ReadyForSync` (not `SyncFailed`).
- Same blob found in `yinyajiang/go-tunes` — hardcoded as `deviceGrapa` constant.
- CIG engine compiled — `scripts/cig/libcig.dylib` (from go-tunes `cig.cpp`, 10K lines), produces 21-byte signatures.
- CIG input: device Grappa (83 bytes from `ReadyForSync`) + plist bytes → 21-byte output.
- Device Grappa extraction from `ReadyForSync.Params.DeviceInfo.Grappa` via CFDictionaryGetValue.
- Sync anchor is a CFString — `ReadyForSync.Params.DataclassAnchors.Media` returns string "12" not number.

## 2026-04-02 — Sync Plist Experiments

- Two sync approaches: (A) high-level ATHostConnection API (framework handles everything), (B) go-tunes writes sync plists manually via AFC.
- Finder does NOT write sync plists — AFC diff before/after Finder sync shows none. Uses ATC protocol messages internally.
- Our high-level API calls fail — `SendFileBegin` returns garbage (framework state uninitialized, Grappa=0).
- go-tunes sync plist approach partially works: device consumes `/iTunes_Control/Sync/Media/Sync_XXXX.plist` (with CIG), but does NOT consume dataclass plist from `/iTunes_Control/Media/Sync/`.
- Device processes `update_db_info` from consumed plist — `Progress` message observed (0.4% progress).
- `insert_track` initially not processed — later fixed via go-tunes video plist format (see breakthrough).
- Our sync plists accidentally deleted existing movies — `Movie._Count` dropped from 2 to 0 after `update_db_info` ran without proper insert operations.
- After `SyncFinished`, manual `FileBegin`/`FileComplete` messages are accepted (return 1) but have no visible effect — session already closed.

## 2026-04-02 — Wire-Level Protocol & AssetManifest Breakthrough

- File format is NOT the issue — byte-level comparison confirmed transferred files are identical regardless of tool.
- Wire command name mismatch: "MetadataSyncFinished" is `FinishedSyncingMetadata` on the wire. Wrong name caused device to silently ignore the message.
- All ATC values are STRINGS on the wire — anchors, AssetIDs (e.g., "12", "349645419467270165"), not integers.
- AssetManifest breakthrough achieved by combining three fixes:
  1. go-tunes video plist format: `insert_track` with `video_info` dict, NO `update_db_info`, NO `track_info`.
  2. `ATHostConnectionSendPowerAssertion(conn, true)` before `FinishedSyncingMetadata`.
  3. Anchor passed as STRING not int in `FinishedSyncingMetadata`.
- Notification proxy required — separate connection for `ObserveNotification("com.apple.atc.idlewake")`.
- Wire-level FileBegin params: `{AssetID: string, FileSize: int, TotalSize: int, Dataclass: "Media"}`.
- Wire-level FileComplete params: `{AssetID: string, AssetPath: string, Dataclass: "Media"}`.
- FileProgress messages: progress floats only; actual file data goes via internal AFC channel.
- File path convention: `/iTunes_Control/Music/F23/ACER.mp4` (F00–F49 subdirs, 4-char random name).

## 2026-04-02 — go-tunes Video End-to-End

- go-tunes approach works end-to-end — video appeared in TV app — but creates entry as Music (AssetType=Music), not Video.
- Attempted DB patch with Finder values: `media_type=8192, media_kind=1024, location_kind_id=4`. Later confirmed WRONG; correct values are 2048/2/4.
- medialibraryd reverts DB changes — same problem as direct DB modification.
- Resolved 2026-04-06 via `is_movie: True` + `location.kind`.

## 2026-04-02 — Dead Ends

- Grappa struct patch (offset 0x5C): `ATHostConnectionGetGrappaSessionId` reads from offset 92. Patching to non-zero triggers CoreFP/fairplayd pipeline but fails because "1" is not a real session ID.
- Code-signed .app is a dead end — even with ad-hoc entitlement `com.apple.private.fpsd.client`, macOS kills the process. `DYLD_INSERT_LIBRARIES` blocked by library validation. Would need a real Apple Developer cert with private entitlements.
- Raw ATC MetadataSyncFinished was ignored — wrong wire name (see 2026-04-02 wire findings).

## 2026-04-03 — Complete End-to-End Sync Protocol

- Full ATC sync flow now works: handshake with replayed Grappa, sync plist with CIG, SendPowerAssertion + MetadataSyncFinished (STRING anchor), AssetManifest received, FileComplete + FileError for stale assets, SyncFinished.
- DB entries created with correct title, sort_name, total_time_ms, file_size, location, in_my_library=1.
- Initially `media_type=0, media_kind=0, location_kind_id=0` — invisible in TV app. Solved 2026-04-06.

## 2026-04-03 — Correct DB Values (CORRECTION)

- Correct: `media_type=2048, media_kind=2, location_kind_id=4` (deep trace + DB inspection).
- Finder's `8192/1024` is its "Home Video" classification — wrong target.
- 2048/2 = the values that make video entries appear correctly in TV app.

## 2026-04-03 — Wire Trace Details

- Wire command for MetadataSyncFinished = `FinishedSyncingMetadata`.
- All DataclassAnchors values are STRINGS on wire.
- AssetID is STRING in FileBegin/FileComplete.
- FileProgress contains only progress floats (AssetProgress, OverallProgress); file data goes via internal AFC.
- Notification proxy: ObserveNotification for `com.apple.atc.idlewake` (separate connection).
- File path example: `/iTunes_Control/Music/F23/ACER.mp4`.

| High-level API call      | Wire command name          |
|--------------------------|----------------------------|
| SendMetadataSyncFinished | `FinishedSyncingMetadata`  |
| SendFileBegin            | `FileBegin`                |
| SendAssetCompleted       | `FileComplete`             |
| SendFileProgress         | `FileProgress`             |

## 2026-04-03 — Finder AFC Diff

- Finder does not write sync plists for video — uses framework's internal mechanism.
- Finder rearranges MP4 atoms (faststart) — not required for sync to work.
- Files are byte-identical between different sync tools and our source.

## 2026-04-03 — Grappa Struct Patch Deep Dive

- `ATHostConnectionGetGrappaSessionId` reads from offset 0x5C (arm64).
- `ATHostConnectionSendFileBegin` reads flag at offset 0x4C, then sends via `[conn+0x40]` (ATHostMessageLinkSendMessage).
- `ATHostConnectionSendMessage` uses the same path.
- Patching 0x5C to 1 triggers CoreFP/fairplayd pipeline but fails (not a real session).
- With patched Grappa: SendFileBegin returns non-null but creates entry with empty location.
- Ad-hoc signing with `com.apple.private.fpsd.client` → OS kills the process.
- DYLD_INSERT_LIBRARIES blocked by library validation even with SIP debug disabled.

## 2026-04-06 — COMPLETE WORKING SOLUTION (BREAKTHROUGH)

End-to-end video sync to iPad TV app from Python is WORKING.

Three breakthroughs from LLDB AFC tracing:
1. `is_movie: True` in the item dict of insert_track plist.
2. `location.kind: "MPEG-4 video file"` — file type descriptor in the location dict.
3. (Originally a third: `/Airlock/Media/<AssetID>` staging path — later corrected; Airlock NOT needed.)

Single upload to `/iTunes_Control/Music/Fxx/name.mp4` is sufficient. FileBegin/FileComplete use the FINAL path (not Airlock). AssetManifest now returns AssetType=Movie. DB entries: `media_type=2048, media_kind=2, location_kind_id=4`. Binary plist required (not XML).

### Full insert_track plist format (from AFC trace)

```python
{
    'operation': 'insert_track',
    'pid': asset_id,
    'item': {
        'title': 'Title',
        'sort_name': 'title',
        'total_time_ms': 125,
        'date_created': now,
        'date_modified': now,
        'is_movie': True,           # KEY: media_type=2048
        'remember_bookmark': True,
        'album_artist': '...',
        'album': '...',
        'artist': '...',
        'sort_artist': '...',
        'sort_album': '...',
        'sort_album_artist': '...',
        'artwork_cache_id': 143,
    },
    'location': {
        'kind': 'MPEG-4 video file',  # KEY: location_kind_id
    },
    'video_info': {
        'has_alternate_audio': False,
        'is_anamorphic': False,
        'has_subtitles': False,
        'is_hd': False,
        'is_compressed': False,
        'has_closed_captions': False,
        'is_self_contained': False,
        'characteristics_valid': False,
    },
    'avformat_info': {'bit_rate': 160, 'audio_format': 502, 'channels': 2},
    'item_stats': {
        'has_been_played': False,
        'play_count_recent': 0,
        'play_count_user': 0,
        'skip_count_user': 0,
        'skip_count_recent': 0,
    },
}
```

### Working sync flow

```
1. ATC handshake with replayed 84-byte Grappa blob → ReadyForSync
2. AFC: write binary plist + CIG to /iTunes_Control/Sync/Media/Sync_XXXXXXXX.plist[.cig]
3. ATC: SendPowerAssertion(conn, true)
4. ATC: FinishedSyncingMetadata (anchor as STRING)
5. Device: AssetManifest (AssetType=Movie) — respond to Ping with Pong
6. AFC: upload file to /iTunes_Control/Music/Fxx/name.mp4 (single upload, no Airlock)
7. ATC: FileBegin { AssetID: str, FileSize: int, TotalSize: int, Dataclass: "Media" }
8. ATC: FileComplete { AssetID: str, AssetPath: ..., Dataclass: "Media" }
9. ATC: FileError for any stale pending assets from AssetManifest
10. ATC: respond to Ping with Pong while waiting
11. Device: SyncFinished → entry visible in TV app
```

Critical elements:
1. `ATHostConnectionSendPowerAssertion(conn, true)` before MetadataSyncFinished.
2. Anchor as STRING in MetadataSyncFinished.
3. `is_movie: True` (or `is_tv_show: True`) in item dict.
4. `location.kind: "MPEG-4 video file"` in location dict.
5. MetadataSyncFinished BEFORE file upload (avoids ATC session timeout for large files).
6. Ping/Pong keepalive during long operations.
7. FileError for stale pending assets parsed from AssetManifest.

Status: FULLY WORKING. Tested with 5 GB+ files.

## 2026-04-06 — TV Series Support WORKING

- `is_tv_show: True` in item dict creates `AssetType = TVEpisode` (vs `is_movie: True` → `AssetType = Movie`).
- TV series fields confirmed working: `tv_show_name`, `sort_tv_show_name`, `season_number`, `episode_number`, `episode_sort_id`.
- Episode appears correctly under "TV Shows", grouped by show name, with S01E01 metadata.
- Album/artist convention: `artist` = show name, `album` = "Show Name, Season N" (matches iTunes).
- `is_hd: True` in `video_info` for 1080p content.
- Test script: `scripts/atc_tv_series_test.py` — Breaking Bad S01E01.

## Grappa Blob — replayable, known in open source

- 84-byte static blob — identical to `yinyajiang/go-tunes` `deviceGrapa`.
- Format: `0x0101` (version) + `0x11`×16 (CIG engine init state) + 66 bytes real crypto.
- Generated by `AirFairSyncGrappaCreate` inside AirTrafficHost.framework — requires CoreFP/fairplayd.
- Replayable — same blob works across sessions.
- CIG (signature) engine from go-tunes `cig.cpp` (10K lines) — signs individual plist messages after Grappa handshake.
- `Kerrbty/IpaInstall` (GitHub) — calls real Apple DLL functions at hardcoded offsets via fake ATHostConnection struct.

## 2026-05-14 — `SyncAllowed` is NOT terminal-equivalent to `SyncFinished`

Symptom: large-file syncs (Violet HEVC: 1.5 GB transcode, 6 GB original) landed the row in TV.app but the row was unbound (`base_location_id=0`, `location=''`, `file_size=0`) and the bytes vanished from `/iTunes_Control/Music/Fxx/...mp4` within seconds. Mini-clip (141 MB, 4 s upload) worked perfectly with identical metadata + flags.

Initial wrong hypothesis: `Variant = { AssetParts = 3 }` in AssetManifest implied medialibraryd expected V + alt-audio + sub sidecars and got just one combined MP4. Disproven — mini-clip got `AssetParts = 3` too and bound fine. The flag is informational, not a contract.

Real cause (found via side-by-side log diff): `ATCSession.finishSync` treated `SyncAllowed` as terminal-equivalent to `SyncFinished`. The device sends `SyncAllowed` early in the post-MetadataSyncFinished phase (right after FileBegin / AssetManifest exchange) as "you may proceed". During a long upload it accumulates in the drainer inbox alongside `InstalledAssets` / `AssetMetrics`. When finishSync starts after FileComplete, it grabs the stale `SyncAllowed` immediately (via `drainInbox()` in insertion order) and returns. medialibraryd never gets the chance to commit our asset → row stays unbound → background sweep deletes the orphan file.

Why mini-clip always worked: upload finished in <4 s, so `SyncFinished` and the early `SyncAllowed` both landed within ~35 ms of FileComplete. `SyncFinished` was first in the inbox, `finishSync` accepted it.

Side-by-side log evidence (single MacApp session, same anchor sequence):

| File | Upload | finishSync result | TV.app outcome |
|------|--------|-------------------|---------------|
| mini-clip 141 MB | 4 s | `via=SyncFinished elapsed=0s` | plays |
| Violet 1.5 GB | 49 s | `via=SyncAllowed elapsed=0s` (stale `SyncAllowed`+`InstalledAssets`+`AssetMetrics` in inbox) | row visible, `base_location_id=0`, file swept |
| Violet 6 GB (post-fix) | 3:06 | `via=SyncFinished elapsed=0s` (no early `SyncAllowed` arrived this run) | plays |

Fix: `finishSync` (1) drops anything already in inbox on entry (stale upload-phase noise), (2) waits strictly for `SyncFinished` for up to 120 s, (3) falls back to `SyncAllowed` only after a 30 s grace period with no `SyncFinished` (safety net for misbehaving devices). New log markers: `atc.finishSync.discard_stale`, `atc.finishSync.syncallowed`, `atc.finishSync.done via=SyncFinished|SyncAllowed_fallback`.

Likely also explains the open "re-uploaded deleted episode doesn't bind on first sync" item from commit 00450b4 — same family of symptoms, same root cause class.

## 2026-05-15 — `insert_album`/`insert_artist` regression: file binding lost

Symptom: dropped `Breaking.Bad.S01E02.mkv` after a build that added explicit `insert_artist` + `insert_album` ops (deterministic SHA-derived pids) ahead of `insert_track`, plus an Airlock JPEG upload at `/Airlock/Media/Artwork/<album_pid>` paired by `artwork_cache_id` in the album's `item` sub-dict. Goal: drive the TV.app show-detail big-portrait slot off our show-poster JPEG.

What landed:
- `series_name`, `season_number`, `episode_sort_id` all correct — header / "Season 1" / "2. Cat's in the Bag…" rendered cleanly.
- Two album rows for the show: ours (`album_pid=83358639`, `season_number=1`, `sync_id=417498584087636346`) AND a stale auto-derived row (`album_pid=82795155`, `album="Breaking Bad, Season 1"`, `season_number=0`, `sync_id=0`).
- `artwork_token` rows for our album entity (`entity_type=4`) but the token (`138`) is a dangling reference — NO `artwork` row → no blob ingested → portrait slot rendered empty (TV.app drew a black portrait frame with the latest episode's landscape preview centered, its "no album poster" fallback).
- **`item.base_location_id = 0`** for the episode — the MP4 was uploaded but never bound to the row. Same class as the 2026-05-14 SyncAllowed-as-terminal bug, but post-fix this time: `finishSync` waited for the real `SyncFinished` and still didn't bind. Compare side-by-side with the prior Fleabag sync (before insert_album landed): `item.base_location_id=3848`, path `iTunes_Control/Music/F08` → file bound, plays. Identical handshake/upload/finishSync code path; only difference was the additional ops in the plist.

What this rules out:
- `kind: 8` for kAlbumKind_TVShow was an empirical guess, but the album row DID get created with the right shape, so it wasn't rejected outright.
- `album_pid` linkage on insert_track DID land — track row points at our album.
- Token=138 having no `artwork` row → the `/Airlock/Media/Artwork/<album_pid>` upload path is NOT how album artwork is sourced. AMPDevicesAgent strings only mention "getting artwork from track / playlist" — no "album" code path. Album/series artwork must be derived from a representative track's artwork via `album.representative_item_pid`.

What probably caused base_location loss: the extra plist ops (insert_artist + insert_album) changed medialibraryd's commit ordering — by the time SyncFinished arrives, the new entity rows are committed but the per-file FileComplete → base_location bind is dropped on the floor. The exact mechanism is unconfirmed; reverted commit `fd07348` to restore single-op file binding.

Future direction for portrait poster: don't go through insert_album. Track-class artwork is the only path that ingests blobs. To get a portrait in the album slot without breaking the episode-row thumb, the options are:
1. Send portrait as the episode's `posterData` and accept that episode-row thumbs will also be portrait (UX tradeoff).
2. Add a synthetic "show poster" virtual track with `base_location_id=0` and portrait artwork; set the album's `representative_item_pid` to it. Risk: TV.app may render it as a (broken) episode.
3. Investigate `artwork_variant_type` — currently always 0 in the DB; maybe a non-zero variant on the same entity can hold portrait separately. No evidence yet that medialibraryd ingests multiple variants per entity.

## 2026-05-16 — Phantom-rep_pid test matrix closed (T1–T5 done, approach dead)

Full T-matrix run on device, branch `phantom-portrait-two-phase-delete`. Detail per test: `research/docs/PHANTOM_REP_PID_TESTS.md`. Strings-table evidence: `research/docs/AMPDEVICES_AGENT_STRINGS.md`.

What we learned (key facts):
- `album.representative_item_pid` IS settable via `insert_album` — the wire key is `artwork_item_pid` (NOT `representative_item_pid`; that name is silently dropped). Confirmed by literal `INSERT INTO album (pid, kind, artwork_status, artwork_item_pid, all_compilations, user_rating, name_order, season_number)` SQL mined out of AMPDevicesAgent at strings line 23125.
- Wire pid ≠ DB pid. medialibraryd renumbers item pids on insert and maintains a *session-local* wire→DB resolution map for FK references in the same plist. `item` table has no `sync_id` column (unlike `album`/`item_artist`), so wire pids can't be reconciled across syncs — phantoms must SURVIVE in the item table for `artwork_item_pid` to bind.
- T1 (.baseline, no phantom, no insert_album) — `album.representative_item_pid` AUTO-DERIVES to the first inserted item's DB pid. Album row gets created without any explicit op; `album.sync_id` reuses our prior wire pid.
- T2 (.explicitAlbumOnly, no phantom, insert_album with rep_pid=real_ep) — explicit op honored, `representative_item_pid` lands correctly via wire-pid → DB-pid resolution.
- T3 (.phantomNoDelete, phantom + insert_album rep_pid=phantom) — rep_pid binds to phantom's DB pid ✓, BUT `artwork_token` for `entity_type=4` (album) points at the REAL episode's token, not phantom's. TV.app show-detail header reads off album-level artwork → renders the landscape ep still letterboxed.
- T3b (phantom `episode_sort_id=0` < real `episode_sort_id=1`) — album artwork NOW points at phantom's portrait token. Portrait renders correctly in show-detail. But phantom shows up in the episode list as a zero-sort sentinel row → cosmetically broken.
- T4 (.phantomTwoPhase, same-plist `insert_track`+`delete_track`) — both phantom AND real episode missing in DB; real MP4 swept by GC. Same-plist delete corrupts the batch. Dead.
- T5 (.phantomSeparateDelete, fresh session after main sync to delete phantom) — phantom deleted cleanly, BUT medialibraryd's daemon-layer rebind logic rewrites `album.artwork_token` to the surviving real episode's landscape token. `PRAGMA foreign_keys=0` doesn't matter — the rebind happens above SQL layer. Phantom's portrait blob becomes unreferenced and gets swept by background GC. Dead.

Other findings from strings dump:
- `insert_album` has NO `artwork_cache_id` and NO direct-blob path. Album artwork always routes through `artwork_item_pid` → an item that owns the JPEG. Earlier Codex/CigGenerator extract showing `artwork_cache_id` was correct that the literal exists but wrong about which dict it lives in (it's a track-level key).
- `is_hidden` is playlist-only — silently dropped on `insert_track`. The viable item-level hiding candidates are `is_user_disabled`, `exclude_from_shuffle`, `chosen_by_auto_fill` — but TV.app's episode-list partial index `ItemSeries WHERE in_my_library` doesn't filter on those. `item.in_my_library` is set by trigger from `item_store.sync_in_my_library`; no wire key surfaced for `sync_in_my_library`.
- `libts` is NOT an Apple service — zero hits in AirTrafficHost/AMPDevicesAgent/MobileDevice strings. Confirms libts/TSAppManagerImpl are Tenorshare vendor symbols (iCareFone), irrelevant to our reverse engineering.

Decision: ship portrait via each episode's `posterData` (item.posterData = showPosterData ?? perEpisodeStill). Trade-off: episode-row thumbs are portrait tiles instead of landscape stills, but the show-detail big header renders correctly. This is option (1) from 2026-05-15; phantom approach (option 2) is closed.

## CLI Improvements (2026-04-10) — Python v0.3.1

Real-world two-file run (Send.Help 4.7 GB + Avatar 15 GB) exposed and fixed:

1. **ffmpeg stderr pipe deadlock** — long transcodes froze partway. Cause: `subprocess.Popen(stderr=PIPE)` with only stdout drained; once ffmpeg's stderr filled the ~64 KB OS pipe, ffmpeg blocked on `write(2)`. Fix: background stderr-drain thread in `transcode.py` with rolling 200-line tail.
2. **Ctrl+C didn't kill ffmpeg** — `ThreadPoolExecutor.__exit__` blocked on workers stuck on ffmpeg output. Fix: module-level Popen registry + `cancel_all()`; `transcode_and_sync` / `transcode_all` catch `KeyboardInterrupt` → cancel pending futures → `cancel_all()` → executor shutdown.
3. **Sequential upload waited for all transcodes** — old `transcode_all → sync_all` not pipelined. Fix: `transcode_and_sync()` runs a single-threaded uploader alongside the ThreadPoolExecutor. Split `sync_files()` into `make_sync_file_info()` + `afc_upload_one()` + `register_uploaded_files()`.
4. **Mixed-codec files always re-encoded to AAC** — wasteful (AC3/EAC3 play natively). Fix: `pick_normalization_codec()` picks best codec already in file (EAC3 > AC3 > AAC), uses `-c:a copy` for matching tracks. `_partition_jobs` promotes mixed-codec files to `needs_remux=True` even for MP4.
5. **No disk-space preflight** — could fill `/tmp` or device mid-run. Fix: `_check_disk_space()` queries `shutil.disk_usage(tempfile.gettempdir())` for Mac and `query_device_disk_space()` for device; compares against `sum(source_sizes) * 1.1`.
6. **No run summary** — added `PipelineStats` + `_print_summary()` (wall clocks, bytes, peak/avg speed, free-space deltas).
7. **`mediaporter` with no args printed --help** — now routes `[]` → `["sync"]` → `prompt_for_files()`.
8. **`devices` showed only UDID** — now queries lockdown `AMDeviceCopyValue` for DeviceName/ProductType/etc. and prints friendly model + native resolution + recommended target. ~60 ProductType mappings in `sync/device.py`.

### Observed throughput

USB-C iPad Pro 12.9" (3rd gen / iPad8,7): ~176 MB/s (1.41 Gbps) sustained AFC upload over usbmuxd. USB 3.1 Gen 1 practical limit ~450–500 MB/s. Lightning iPads cap at 30–40 MB/s.

## MacApp (Swift) — at parity as of 2026-04-20

The SwiftUI MacApp (`MacApp/MediaPorter`) caught up with the Python reference. Landed:

- Pipelined transcode+upload with cancellable detached upload task.
- ffmpeg stderr drain + `standardInput = nullDevice`.
- AC3 → AAC rule + track disposition + AC3 excluded from compatible-audio set.
- Disk-space preflight (Mac tempdir + device via `com.apple.disk_usage`).
- Run summary card with `PipelineStats` deltas.
- Device model table (iPad7→iPad16, iPhone11→iPhone17) + `optimalTranscodeResolution`.
- Device → Clean Up Staged Media Files (⇧⌘K) walks `/iTunes_Control/Music/F00..F49` via AFC.
- Cross-language audio drop prompt — inline banner offers to skip AAC re-encode when mix of copy-able + transcode-only tracks detected.

Reference policy: land fixes in Python first, port to Swift after validation.

## Resolved questions

- **How to set media_type=2048?** — `is_movie: True` + `location.kind: "MPEG-4 video file"` in insert_track plist. Airlock staging NOT required.
- **Is Airlock staging needed?** — NO. Single upload to `/iTunes_Control/Music/Fxx/` is sufficient.
- **Are media_type/media_kind settable via sync plists?** — YES, with `is_movie` + `location.kind`.
- **Why do large file syncs fail?** — Two causes: (1) ATC session timeout if MetadataSyncFinished sent after long upload — send before. (2) Ping/Pong keepalive — must respond or session drops.
- **Why does device never send SyncFinished?** — Stale pending assets. Device waits for ALL assets in AssetManifest. Send FileError for stale ones.

## 2026-05-18 — AFC chunk-size bench at 1.21 GB + adaptive default

Followup to the 2026-05-17 bench on a 139 MB file (4 MB chunk won at 34.9 MB/s, 16 MB tied at 34.8). Re-ran against `HBPD-2026-RU.mp4` (1.21 GB, akm16pro) with the wider sweep 4M/8M/16M/32M, 2 passes each:

```
chunk   median   MB/s
4 MB    34.03s   35.6
8 MB    34.08s   35.5
16 MB   33.45s   36.2  ← winner
32 MB   33.77s   35.8
```

16 MB beats 4 MB by **+1.7%** on a 1+ GB file but ties on a small file (~140 MB). 32 MB doesn't help — USB plateau at ~36 MB/s, consistent with the 30–40 MB/s Lightning cap from 2026-04-10 (akm16pro cable in use is Lightning-class — actual USB-3 cable should re-bench much higher per the line 317 note).

Action: `AFCClient.recommendedChunkSize(forFileBytes:)` — ≥300 MB → 16 MB, else 4 MB. Wired into `writeFileStreaming` via per-call `chunkSizeOverride`, so a single long-lived AFC connection can pick the right chunk per file in a mixed batch. No regression on small files; +1.7% throughput on movies. Re-bench when a USB-3 cable is on the desk.

## 2026-05-18 — Release-readiness test layer

Added two pre-tag gates:

1. **Plist invariant unit tests** (`Tests/MediaPorterCoreTests/SyncPlistTests.swift`, 12 tests). Pins CLAUDE.md rule #6 — TV-episode wire keys in `video_info` (`series_name`, `sort_series_name`, `season_number`, `episode_id`, `episode_sort_id`), `item` dict carries artist/album/album_artist/sort_* + `episode_sort_id` at item top-level (current iOS schema), no kebab-case keys anywhere, no snake-case TV keys at item top-level. Also pins `buildDeletePlist` to delete-only ops with no `update_db_info`. Runs in 5 ms with `swift test`, no device.

2. **End-to-end smoke command** (`mediaporterctl smoke-test`). Sync the bundled fixture `Mediaporter.Alpha.S01E01.mp4` → verify the DB row landed bound with `base_location_id != 0` and the MP4 is on device → delete → verify the row + file are gone. One process, exit 0/1. Validates the full ATC + AFC + delete pipeline against a connected device. Verified PASS on akm16pro 2026-05-18.

Release recipe in `research/docs/RELEASE_TESTING.md`.

## 2026-06-07 — Wi-Fi AFC: the secure-service path (F1 root cause)

Enumeration + lockdown already worked over Wi-Fi; the blocker was AFC. The legacy `AMDeviceStartService` skips the SSL service handshake that network lockdown sessions require → `0xE8000012` over Wi-Fi (fine over USB). Proven the OS supports AFC-over-Wi-Fi first: libimobiledevice `afcclient -n ls /` listed the AFC root over the same link.

Fix is a three-step secure path in `Sync/AFC.swift::AFCClient.init` (now CLAUDE.md rule #15):

1. `AMDeviceSecureStartService("com.apple.afc")` — performs the SSL handshake.
2. `AFCConnectionOpen` on the service connection's **socket fd** (`AMDServiceConnectionGetSocket`) — passing the `AMDServiceConnectionRef` itself → AFC error 11 (service-not-connected) on the first file op. Matches `research/scripts/afc_plus_atc.py:153`.
3. `AFCConnectionSetSecureContext(conn, AMDServiceConnectionGetSecureIOContext(svc))` — routes AFC I/O through the SSL context. Without it, Wi-Fi I/O pushes plaintext into the SSL stream → 60 s stalls/hangs. Over USB the context is nil → harmless no-op, so one code path serves both transports.

Verified end-to-end (`mediaporterctl smoke-test`) on akm16pro over both transports. Wi-Fi throughput ~56–63 MB/s on this link (1 MB chunk wins) — above the ~30 MB/s Lightning-class USB baseline. Caveat: a sleeping device stops advertising `_apple-mobdev2._tcp` and drops off within ~2 min (0.8.1 surfaces a user-facing hint).

## 2026-06-07 — ATC send return codes are meaningless as a liveness signal (A2)

Throwaway telemetry (438eeb5, since removed) logged the rc of every ATC send across successful syncs: must-ack sends return wild nonzero codes on perfectly healthy sessions — `MetadataSyncFinished` → `0xf69a43c0`, `Pong` → `1`. The originally planned "throw on rc != 0" would have aborted every sync.

The correct liveness signal is the **drainer**: its blocking read returning nil for an unexpected reason (transport error / peer death, distinguished from our own `stopDrainer`) sets `connectionDead`; `checkOrThrow` then throws `SyncError.connectionLost` at the next must-ack send (`FileBegin`/`FileComplete`/`MetadataSyncFinished`). Result: mid-sync connection death aborts at the next send instead of stalling to the 120 s `finishSync` deadline. Shipped in 1810ae0 (0.8.0).

## 2026-08-14 — A season synced in two sittings draws two "Season N" headers (`album_order`)

Started as an investigation into a different complaint — deleting an episode in TV.app clears its progress bar but leaves the row on screen until the app is force-quit. That one is **unsolved**; see the dead ends at the bottom of this entry. What the experiments turned up instead is a real, deterministic, now-fixed bug.

**Symptom.** A show synced across two batches renders in TV.app as two identical "Season 1" sections, *each listing every episode of the season*. Cold-launch reproducible; not a cache artifact.

**Mechanism.** `item.album_order` is a per-row sort key resolved through `sort_map`. medialibraryd stamps it two different ways:

- the batch that **creates** the album stamps it from the album's `sort_album` string, verbatim;
- every **later** batch into that now-existing album stamps it from the **item's own** `video_info.season_number`.

It did not backfill the earlier rows in any case measured. `album_order` is the second column of TV.app's `ItemSeries` index (`series_name_order, album_order, episode_sort_id, …`), and the screenshot shows both headers listing E01–E04 — eight cells for four rows — so TV.app is taking its **section count** from the distinct values while populating each section by series+season, not by `album_order` membership.

> **Corrected later the same day.** The first write-up said the later batches read `album.season_number`. They read the *item's*. The two are indistinguishable in a single-season test and were separated by the multi-season run below — where one album row carried `season_number = 2` while its rows stamped "1", "2" and "10" according to each item. This is not a nitpick: the wrong version led directly to the detector bug described further down.

**Measurements** (AkmPad12, four shows, each cold-launched):

| show | `sort_album` sent | batch 1 key | batch 2 key | sections |
|---|---|---|---|---|
| Order Test | `order test` (show name, old default) | `423559686531` → `"order test"` | `848256040960` → `"1"` | **2** |
| Order Test C | `zzzmarker` | `840410080601` → `"zzzmarker"` | — | 1 |
| Order Test D | `1` | `848256040960` | `848256040960` | **1** |

Order Test C is the control that pins the source: the key follows `sort_album` verbatim, not the show name, not the album name.

**Fix** (`PipelineController.makeSyncItem`, and `OrphanRecovery.makeSyncItem` which had drifted): send `sort_album = String(season)` for TV episodes. The album-creating batch then resolves to the same key medialibraryd picks for every later batch. Season numbers collide across shows — every `"1"` maps to one `sort_map` row — which is expected to be harmless because `series_name_order` is the index's first column, so `album_order` is only ever compared within one series; Apple's own rows do the same (Attack on Titan carries `"2"` here). Do **not** zero-pad: `"01"` would disagree with the later-batch key and recreate the split.

Two claims here are *not* measured, and are flagged rather than fixed: that `sort_album` is never rendered by any Apple UI (we only know our own code never displays it, and the `zzzmarker` control was deleted before anyone checked TV.app's chrome for it); and that section *ordering* for a 10-season show is numeric rather than lexical on `"10"` vs `"2"`. The second is not a regression risk — every later batch already used the bare decimal before this change — but it is unverified.

**One album row holds every season.** Because `item.album` is the show name with no season suffix, medialibraryd keys one album row per SHOW. Seasons 1, 2 and 10 of a test show all landed in `album_pid` 73837194, whose own `season_number` was simply whichever season arrived first (2). This is also why Attack on Titan's S2 and S3 share one album row with duplicate `episode_sort_id`s. Season separation in TV.app therefore rests **entirely** on `album_order`. A useful corollary: under the old `sort_album = showName` behaviour, two seasons each synced in a single sitting would both stamp the *same* key (the show name) and collapse into one section — so the fix repairs that case too.

**Repair for rows already shipped.** `mediaporterctl heal` now reports split seasons (`findSeasonOrderSplits`) and names the episodes to re-sync. It does not repair automatically — that needs the rows re-inserted, i.e. re-uploaded, which is the user's call. The recipe was validated, not assumed: deleting the two minority rows of "Order Test" and re-syncing them merged the season, and notably the re-sync sent the **old** `sort_album` and still landed on the season key, because the album already existed. Report-only chooses the season-number key as the survivor regardless of row counts — raw majority would, on an even split, name the half that is already correct.

**The detector's grain is `(album_pid, item season)`, and getting that wrong was actively harmful.** The first version grouped by `album.album` text — every season of a show shares that string, so seasons merged. The second grouped by `album_pid` — but as above, every season shares one album ROW, so a correct three-season show (`album_order` "1"/"2"/"10") was reported as a three-way split and `heal` advised deleting and re-uploading two good seasons. Both were caught before shipping: the first by review, the second by running the multi-season fixture. Pinned by `SeasonOrderSplitTests`.

**Also fixed in the same pass.** `SyncEngine.deleteFromDevice` removed `/Airlock/Media/Artwork/<syncID>` but never the `<syncID>_show` companion that `prepareSync` uploads alongside it, so every deleted TV episode stranded its show portrait forever. Both are removed now, and `sweepOrphanAirlockArtwork` (wired into `heal`) clears blobs whose row is already gone — 5 found and removed on AkmPad12. The DB-side `artwork_token` orphans need no help: medialibraryd GC'd all four within one session.

**Dead ends on the original ghost-row complaint**, all falsified by measurement (DB pulled with `-wal`/`-shm` before and after each of 5 real TV.app deletes and 2 host `delete_track`s):

- *The delete is not a data bug.* Every `item_*` row goes, the file is reclaimed, a class-0 `entity_revision` tombstone is written, and a force-quit always clears the ghost. The database is never wrong — it is purely TV.app's live view.
- *Empty-album husk* — falsified: an album left with 33 healthy items ghosted identically to one emptied to zero.
- *Artwork / Airlock orphans* — falsified: an episode shipped with **no artwork at all** ghosted identically.
- *Container (class-4) revisions* — falsified: insert into an existing album does publish class 4 (55436→55450) and delete does not (3 reproductions), but a host `delete_track` cleared the cell **with class 4 still frozen**.
- *"Any ATC session refreshes TV.app"* — falsified by replication: host `delete_track` cleared the row live once (E05) and ghosted once (E06) under identical conditions. Non-deterministic; no reliable lever.
- `entity_revision.deleted ∈ {0,1,2}` marks the *kind* of removal (1 = individual, 2 = mass purge), not a progression.
- The premise "other upload tools remove instantly" does not hold: Apple TV+ downloads are FairPlay `.movpkg` inside TV.app's own container, absent from `MediaLibrary.sqlitedb` and unreachable over AFC. There is no non-MediaPorter sideloaded video on the device to compare against.

Remaining lever would be reverse-engineering `VideosUI.framework` out of an IPSW's dyld shared cache to find what the episode-list fetch controller actually observes. Not attempted — best case is knowing which notification TV.app watches, which we still could not post, since we are not running when the user taps delete. A filtered `idevicesyslog` capture during a cold launch (`-p "TV|medialibraryd|…"`) was tried and yielded only RunningBoard churn and `<private>` redaction; un-redacting needs a logging profile on the device.

## 2026-08-10 — The expiry clock is SILENCE, not elapsed time (corrects 2026-08-03)

The 2026-08-03 entry below is right about the symptom and the fix, and wrong about the mechanism. It reads the measurement as a *delivery window*: assets announced in the plist die N seconds after the manifest, full stop. Everything written on top of that — "ack window", "bind window", `manifestAge` thresholds, the claim that batch size is bounded — inherits the error.

**The disproof.** A 39-file / 73.6 GB batch (Attack on Titan S2+S3 plus five movies) over USB. Uploads are strictly serialized, so `manifestAge` at `FileBegin(i)` is setup plus the cumulative upload time of everything before it:

| file | manifestAge at FileBegin |
|---|---|
| 1 | 0.0 s |
| 2 | 72.6 s |
| 10 | 154.6 s |
| 20 | 241.0 s |
| 39 | 371.3 s |

Under the absolute-age model, 38 of 39 assets are past the 45 s bind threshold and should land unbound with no ack. Actual result: **39/39 BOUND, 0 UNBOUND, `SyncFinished` via the real terminal ack, `elapsed=0s`.** Not one failure.

**What the original experiment actually measured.** `idle-test` varies *dead air* after the manifest — it holds the session open and sends nothing. So the quantity under test was never asset age; it was how long the device tolerates a silent session. A session that keeps working (`FileBegin`, bytes, `FileProgress`, `FileComplete`, `Ping`/`Pong`) stays alive indefinitely. Six minutes of continuous transfer is fine; twenty-six seconds of nothing is not. The numbers in the table below stand — only their meaning changes, from *age* to *idle*.

**Consequences.**

- Thresholds now compare against `ATCSession.lastActivityAt`, stamped in `sendMsg` and `readMsg` so any message in either direction resets the clock. Renamed `manifestAckSeconds`/`manifestBindSeconds` → `idleAckSeconds`/`idleBindSeconds`. `atc.FileBegin` logs both `idle=` and `manifestAge=`, and only `idle=` drives severity — the age-based check fired `.error` on 38 of 39 healthy files, which is worse than no check at all.
- **Chunking the batch across several sessions is a UX choice, not a correctness requirement.** Earlier first byte and less work lost to an interruption are real benefits; safety is not one of them. Two outside design reviews recommended `K=1` sessions on the strength of the absolute-age framing supplied to them — that recommendation was downstream of the bad premise.
- The full `readyGates` barrier before `RegisterSession.open` stays. Its job is to keep an encode from stalling an *open* session, which is exactly the silence the device punishes. It is not load-bearing for batch size.

## 2026-08-10 — `Progress` messages exhausted the AssetManifest read budget

Symptom: syncs of ~39 files failed in ~1 s with "No AssetManifest received from device", while a 1-file smoke test and a 2-movie batch both passed. It looked like a device-side scale limit on announced assets.

It was our reader. The manifest wait was `for _ in 0..<30`, handling `Ping`, `SyncFailed`, `AssetManifest` and `SyncFinished` — but not `Progress`, which fell through the `if` chain and silently consumed an iteration. medialibraryd streams `Progress` while scanning its library to build the manifest, roughly one per announced asset: the failing run logged **40 `Progress` messages for 39 assets**, so the budget was gone before the manifest could arrive. Small batches never reached 30 and so never showed it.

Fixed by budgeting on wall clock (120 s) instead of message count, counting `Progress` without spending budget, and bailing after three consecutive 15 s silences. Waiting longer costs nothing — the expiry clock starts at manifest *receipt*, so time spent before that is free.

Diagnosing this needed a second fix first: `RegisterSession` is constructed with `verbose: false` in the GUI, so the `<< MessageName` wire trace went to a stdout nobody reads, and a dropped connection and a stalled device produced an identical one-line error. The manifest wait now writes its trace, elapsed time and `Progress` count to `DebugLog` regardless of `verbose`.

## 2026-08-03 — Announced assets expire if the session idles before the first FileBegin

> **Corrected 2026-08-10 — see the entry above.** The measurements here are sound; the interpretation is not. The clock counts *silence*, not time since the manifest, so "delivery window" / "ack window" / "bind window" below should be read as idle thresholds throughout.

Symptom: a two-movie batch (Amélie 1.06 GB HEVC re-encode, Seven Years in Tibet 5.94 GB copy+AAC) landed **both** rows in TV.app unbound — `base_location_id=0`, `item_extra.location=''`, `file_size=0`, `in_my_library=1` — so both titles showed under Movies with no artwork, wouldn't play, and never appeared under Downloaded. Both uploads had completed and size-verified; both `FileComplete`s went out; `finishSync` then burned its full 120 s and returned `.timeout`. The uploaded MP4s were GC-swept from `/iTunes_Control/Music/Fxx/` within minutes; the Airlock artwork blobs survived as orphans.

What the trace ruled out: the AssetManifest held exactly our two assets (no stale third to `FileError`), message order was correct (`FileBegin` → upload → `FileProgress` → `FileComplete`), `FileProgress` heartbeats were dense (~every 2 s on the 5.94 GB file), the socket stayed alive (Ping→Pong throughout), the device had 306 GB free, and the same device had bound a 6.07 GB movie on 2026-07-20 and a 15.45 GB one in April.

The one anomaly: the pipelined path opened the register session **before** starting ffmpeg, so **179 s** passed between the AssetManifest and the first `FileBegin` with nothing but Ping/Pong on the wire.

Isolated with `mediaporterctl idle-test` (new; one small pre-encoded fixture, production message order, only the post-manifest idle varies):

| post-manifest idle | row after FileComplete | finishSync |
|---|---|---|
| 0 s | **BOUND** to `/iTunes_Control/Music/F38/LYCI.mp4` | real `SyncFinished` |
| 60 s | **UNBOUND** (`base_location_id=0`, location `''`) | timeout |
| 120 s | **UNBOUND** | timeout |
| 180 s | **UNBOUND** | timeout |

So the assets announced in the plist carry a delivery window that opens at `MetadataSyncFinished`; miss it and `FileBegin`/`FileComplete` are accepted on the wire but bind nothing.

**Corrected 2026-08-05 — it's two timers, and the tighter one is half as long.** Filling in 15/20/25/30/45/50/55 s (AkmPad12, USB, `manifest count=1` on every point, so no stale-asset confound):

| post-manifest idle | row binds | `SyncFinished` |
|---|---|---|
| 0 / 15 / 20 / **25 s** | BOUND | **yes, instant** |
| **30** / 45 s | BOUND | **no — timeout** |
| **50** / 55 / 60 / 120 / 180 s | **UNBOUND** | no — timeout |

- **Ack window, (25 s, 30 s]:** the device stops sending `SyncFinished`. The row still binds and plays, so the run looks successful — but the terminal ack never lands, so *our own asset stays pending* and blocks `SyncFinished` on every later sync. This is the poisoning mechanism, and it fires ~20 s before anything is visibly broken. Direct evidence in the 30 s run: the cleanup's *delete* session then timed out at 120 s, blocked by the asset the sync had just stranded.
- **Bind window, (45 s, 50 s]:** the row stops binding at all.

The original entry conflated the two and reported "under a minute", which is right for binding and badly wrong for the ack. Code carries both: `ATCSession.manifestAckSeconds` (25) and `manifestBindSeconds` (45).

Watch for a false negative when re-running this: an unbound row still yields a non-nil path from the usual `bl.path || '/' || e.location` query, because `base_location_id=0` is a real row whose `path` is `''` — the result collapses to `"//"`, and `NSString.lastPathComponent` of `"//"` is `"/"`, not `""`. The first sweep reported "all bound" for that reason. Match the basename you actually shipped instead.

**Second-order damage, worse than the first:** an expired asset stays pending on the device forever. Every later sync's AssetManifest still lists it, and medialibraryd waits for all manifest assets before emitting `SyncFinished` (rule #8) — so *every subsequent sync* timed out at `finishSync`, including a 65 KB fixture. `FileError(ErrorCode=0)` did **not** clear them (sent on two separate sessions, both times they came back in the next manifest). What did clear them: `delete_track` on the unbound rows (`mediaporterctl delete <title> --yes`). Immediately after, manifest count dropped to 1 and `finishSync.done via=SyncFinished elapsed=0s` returned instantly.

Note the decoupling that made this confusing: per-`FileComplete` binding still worked the whole time (smoke test bound and verified its row while `finishSync` was timing out). A missing `SyncFinished` does **not** retroactively unbind rows that did bind — it only means the session never closed.

Fixes: `runPipelined` awaits **all** `readyGates` before `RegisterSession.open` (the AFC uploader is opened there too, instead of minutes early) — waiting for only the first encode isn't enough with a sub-minute cliff, since file N+1's encode outlasts file N's upload and every file behind the first would expire in turn. Uploads are the cheap half (5.94 GB in 21 s over USB3), so serializing them after the encodes costs seconds. Also: transcoded outputs are no longer deleted when the finish outcome is unconfirmed, so a re-sync doesn't re-encode; and `finishSync` no longer discards a `SyncFinished` that landed in the inbox before it was called (it still discards the `SyncAllowed`/`InstalledAssets`/`AssetMetrics` noise).

### Detection and self-heal (same day, second pass)

The reordering prevents the bug; it doesn't make it *visible* if it ever comes back by another route. Nothing in the trace said "this asset is dead" — every message was accepted, no error was returned, and the only evidence was an unplayable row discovered days later. So, three layers:

**1. Instrument the window.** `ATCSession.manifestReceivedAt` is stamped when the AssetManifest lands (not at `open()` — the clock starts at the manifest). Every `beginFile` logs `manifestAge=`, at `.notice` normally and at `.error` past `ATCSession.manifestAckSeconds` (25 s) or `manifestBindSeconds` (45 s). `RegisterSession.logUploadPreflight` writes one `pipeline.preflight` line before the first byte: session open, drainer alive/dead, file count, total bytes, manifest age. Grep either from `/tmp/mediaporter-debug.log`.

**2. Verify instead of trusting `FileComplete`.** After `finish()`, `pipeline.verify` reads every shipped row back in a single DB pull keyed on `item_store.sync_id` (the wire pid we generated — exact, unlike titles which shape-shift between the movie/TV/filename paths) and reports BOUND / UNBOUND / NO ROW per file. Unbound jobs are marked `.failed` with a re-send hint, `confirmed` is forced false so their transcodes survive, and the rows are `delete_track`-ed on the spot — they're provably ours and provably broken, so there's nothing to preserve, and leaving them is what poisons the device.

The bind check reads `i.base_location_id` and `e.location` as their own columns (`DeleteCandidate.isBound`). Do not reuse the `"//"` false negative described above: `findDeleteCandidates`/`findDeleteCandidate(bySyncID:)` used to derive path-ness from the join alone and would have called every unbound row bound.

**3. Heal a device poisoned by an earlier build.** `StuckAssetLedger` persists, per device UDID, the stale asset IDs each `prepareSync` tried to clear. An ID absent from the next manifest is retired (the `FileError(0)` worked); an ID that comes back has, by construction, survived a `FileError(0)`. At ≥2 sightings it becomes escalatable, and `healStuckAssets` runs *before* `RegisterSession.open` on the next run — it must, because `delete_track` needs its own delete-only session and two ATC sessions don't coexist. It's kicked off concurrently with transcoding, so it costs no wall clock. Four gates before anything is deleted: seen ≥2×, not an asset the current run is shipping, a row with that `sync_id` exists, and that row is unbound. A bound row is logged and left alone. Manual equivalents: `mediaporterctl heal [--dry-run]` and `mediaporterctl verify <syncID>…`.

Still open: the cliff's low end (15/30/45 s) is unmeasured, and whether the clock starts at `MetadataSyncFinished` or at manifest delivery is untested — they're ~1.5 s apart in practice, so it doesn't change the fix.

## 2026-06-07 — All transcode outputs coexist until end-of-run (A8 correction)

Preflight assumption "the Mac keeps ~1 transcoded output in flight" is false: `cleanupTempOutputs` only deletes temp `.m4v` files once *every* job is `.synced` — there is no per-file delete in the upload loop and transcode lookahead has no upload backpressure. So Mac-temp requirement is a **sum** over transcode/remux jobs (`Σ(source × 1.1)` + mux-sidecar bytes + one largest-source reserve), with copy-only jobs excluded entirely (they stream from the source, zero temp). Device side is sized on predicted *output* bytes (`Σ × 1.05`), backstopped by the per-file mid-sync poll. Shipped in f7c5c28 (0.8.0).
