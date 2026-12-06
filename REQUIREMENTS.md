# Volusia Beach Info — Rebuild Requirements

**Version:** 1.0
**Date:** March 11, 2026
**Author:** Don Browning + Claude

---

## 1. Project Overview

Volusia Beach Info is an application that provides real-time beach access ramp status, tidal information, and water temperature data for Volusia County, Florida — with a primary focus on New Smyrna Beach. The system collects data from Volusia County GIS and NOAA, stores it in a database, and serves it across multiple platforms: a website, iOS app, Apple Watch, Apple TV, and legacy IoT devices.

This document defines the requirements for a complete ground-up rebuild of the application using modern tooling while maintaining backward compatibility for legacy devices.

---

## 2. Current System Summary

The existing system is a monorepo (`donwb/beach`) containing:

- **Python data ingester** (`ramps/`) — cron job polling Volusia County GIS every minute, upserting ramp status into PostgreSQL
- **Go API service** (`svc/`) — Echo framework REST API serving ramp status, tide predictions, and water temperature; also serves the website as server-rendered HTML
- **iOS app (UIKit)** (`BeachInfo/`) — mature app showing 5 NSB ramps, tide table, water temp, and webcam
- **iOS app (SwiftUI)** (`BeachLife/`) — newer prototype, simpler feature set
- **Tidbyt display** (`tidbyt/`) — Pixlet script for Tidbyt IoT display (discontinued hardware)
- **Website** (`svc/view/`) — vanilla HTML/JS/CSS dashboard at donwb.com
- **TRMNL device** — separate codebase (not in repo), to be provided and rewritten

### What works well and should be preserved

- The data pipeline concept: GIS polling → database → API → clients
- NOAA integration for tides and water temperature
- The color-coded status system (green/yellow/red)
- City and status filtering on the website
- Backward compatibility with the Tidbyt device API

### What should be improved

- Two separate iOS apps should be unified into one SwiftUI app
- The website is functional but dated — needs a modern responsive redesign
- Hardcoded NOAA station IDs and API URLs should be configurable
- No Apple Watch or Apple TV support exists
- No push notifications for ramp status changes
- No historical data or trends
- Error handling is minimal in the Python ingester
- No automated tests
- No CI/CD pipeline

---

## 3. System Architecture (Rebuild)

### 3.1 High-Level Architecture

```
┌─────────────────────┐
│  Volusia County GIS  │
│  (ArcGIS MapServer)  │
└──────────┬──────────┘
           │ poll every 60s
           ▼
┌──────────────────────────────────────┐
│  Go Service (single binary)         │
│  ┌──────────────┐ ┌───────────────┐ │    ┌──────────────┐
│  │ API Server   │ │ Data Ingester │ │───▶│  PostgreSQL   │
│  │ (HTTP)       │ │ (goroutine)   │ │    │  (DO Managed) │
│  └──────────────┘ └───────────────┘ │    └──────┬───────┘
│         ▲                           │           │
│         │    ┌──────────────────┐   │           │
│         └────│  NOAA Tides &    │   │           │
│              │  Currents API    │   │           │
│              └──────────────────┘   │           │
└──────────────────┬──────────────────┘           │
                   │         ┌────────────────────┘
     ┌─────┬──────┬┘────┬────┘
           │
     ┌─────┼─────┬──────────┬──────────┐
     │     │     │          │          │
     ▼     ▼     ▼          ▼          ▼
   Web   iOS   Watch       TV       Legacy
   App   App   App         App      (Tidbyt/
                                    TRMNL)
```

### 3.2 Technology Decisions

| Component | Current | Rebuild |
|-----------|---------|---------|
| API | Go (Echo) | Go (Echo v4) |
| Data ingester | Python | Go (consolidate into one language) |
| Database | PostgreSQL | PostgreSQL (schema improvements) |
| Website | Vanilla HTML/JS/CSS | Vanilla HTML/JS + Tailwind CSS |
| iOS app | UIKit + SwiftUI (two apps) | SwiftUI only (single unified app) |
| Apple Watch | N/A | SwiftUI (new) |
| Apple TV | N/A | SwiftUI (new) |
| Tidbyt | Pixlet/Starlark | Frozen — no changes |
| TRMNL display | Liquid template + plugin webhook | Rewrite template, polling plugin using existing v2 endpoints |

---

## 4. Data Sources

### 4.1 Volusia County GIS (Ramp Status)

**Source:** Volusia County ArcGIS MapServer endpoint
**Host:** `maps5.vcgov.org` (configured via `GIS_HOST` environment variable)
**Endpoint:** `https://{GIS_HOST}/arcgis/rest/services/Beaches/MapServer/7/query`
**Polling frequency:** Every 60 seconds
**Data returned per ramp:** AccessName, AccessStatus, OBJECTID, City, AccessID, GeneralLoc

**Status values:**

| Status | Category | Color |
|--------|----------|-------|
| OPEN | Open | Green |
| 4X4 ONLY | Limited | Yellow |
| CLOSING IN PROGRESS | Limited | Yellow |
| OPEN - ENTRANCE ONLY | Limited | Yellow |
| CLOSED | Closed | Red |
| CLOSED FOR HIGH TIDE | Closed | Red |
| CLOSED - AT CAPACITY | Closed | Red |
| CLOSED - CLEARED FOR TURTLES | Closed | Red |

**Cities covered:** Daytona Beach, Daytona Beach Shores, New Smyrna Beach, Ormond Beach, Ponce Inlet

### 4.2 NOAA Tides & Currents

**Base URL:** `https://api.tidesandcurrents.noaa.gov/api/prod/datagetter`

**Tide predictions:**
- Station: 8721120 (Daytona Beach Shores, Sunglow Pier — oceanside; river and inlet gauges run up to an hour behind the beach)
- Product: predictions
- Datum: MLLW
- Timezone: lst_ldt (local) — parsed explicitly in America/New_York to avoid server timezone mismatch
- Units: english
- Tide percentage: cosine interpolation between high/low events (models natural sinusoidal tide curve)

**Water temperature:**
- Station 8721604 (Canaveral)
- Station 8720218 (Jacksonville)
- Product: water_temperature
- Displayed as average of both stations

### 4.3 Webcam Feed

**Current source:** WESH Orlando tower camera
**URL:** `https://kubrick.htvapps.com/htv-prod-media.s3.amazonaws.com/images/dynamic/wesh/CAM13.jpg`
**Note:** This URL may change. The rebuild should make the webcam URL configurable rather than hardcoded.

---

## 5. API Service Requirements

### 5.1 Existing Endpoints (v1 — must maintain exact backward compatibility)

These endpoints are consumed by the Tidbyt device and the current website. The JSON field names, casing, and structure must remain identical.

| Endpoint | Method | Response | Notes |
|----------|--------|----------|-------|
| `/rampstatus` | GET | JSON array of ramp objects | Used by Tidbyt, iOS apps, website |
| `/tides` | GET | JSON tide/temp response | Used by Tidbyt, iOS apps |
| `/ramps` | GET | Plain text ramp status | Legacy text format |
| `/` | GET | HTML website | Serves the rebuilt website |

**`/rampstatus` — exact response contract:**

```json
[
  {
    "id": 1,
    "rampName": "BEACHWAY AV",
    "accessStatus": "OPEN",
    "objectID": 123,
    "city": "New Smyrna Beach",
    "accessID": "NSB-001",
    "location": "1400 N ATLANTIC AV"
  }
]
```

All fields required. Field names are camelCase. The Tidbyt device filters by exact `rampName` match: "CRAWFORD RD", "BEACHWAY AV", "FLAGLER AV", "3RD AV".

**`/tides` — exact response contract:**

```json
{
  "currentTideHighOrLow": "Rising",
  "tideLevelPercentage": 54,
  "waterTemp": 72,
  "tideInfo": [
    {
      "tideDateTime": "2026-03-09T11:24:00Z",
      "highOrLow": "H"
    },
    {
      "tideDateTime": "2026-03-09T17:48:00Z",
      "highOrLow": "L"
    }
  ],
  "waterTemps": [
    {
      "stationID": "8721604",
      "stationName": "Canaveral",
      "waterTemp": 73
    },
    {
      "stationID": "8720218",
      "stationName": "Jacksonville",
      "waterTemp": 71
    }
  ]
}
```

Field name notes: `currentTideHighOrLow` values are "Rising" or "Dropping" (derived from the direction to the next high/low). `tideLevelPercentage` is 0–100. `waterTemp` at the top level comes from Canaveral station. `highOrLow` is "H" or "L".

**`/ramps` — plain text format:**
```
BEACHWAY AV is : OPEN
CRAWFORD RD is : CLOSED
```

### 5.2 New/Enhanced Endpoints

| Endpoint | Method | Purpose |
|----------|--------|---------|
| `/api/v2/ramps` | GET | Versioned API — same data with filtering by city/status |
| `/api/v2/ramps/:id` | GET | Individual ramp detail |
| `/api/v2/ramps/:id/history` | GET | Historical status changes for a specific ramp (`?limit=100`) |
| `/api/v2/activity` | GET | Recent status changes across all ramps (`?limit=50`, max 200) |
| `/api/v2/tides` | GET | Enhanced tide data with high/low predictions + hourly curve |
| `/api/v2/tides/chart` | GET | Dedicated chart endpoint: hourly curve, H/L markers, current time |
| `/api/v2/weather` | GET | Current conditions (incl. wind speed/gust) + forecast from NWS API (api.weather.gov) |
| `/api/v2/health` | GET | Health check endpoint for monitoring |
| `/api/v2/config` | GET | Client configuration (webcam URL, feature flags) |
| `/api/v2/chat` | POST | "Ask" (2026-09-27): a natural-language question over the prediction engine. Body `{messages:[{role,text}], context?:{access_id, city}, voice?}` (stateless — the client sends the whole transcript); reply `{reply, spoken, sources[], model, usage}`. Common shapes (city now / city at a time / best day) are answered from engine copy with no model (`model: "quick"`); `voice: true` runs free-form on the faster voice model. A model picks from deterministic engine tools and relays the engine's copy verbatim; `sources` are server-built facts for the client's card. Locked behind `X-Chat-Key` = `CHAT_API_KEY`; route absent when `CHAT_ENABLED=false` or no `ANTHROPIC_API_KEY`. v1 answers future "open at T" (≤7 days) and weekend day verdicts; past and current-status questions are declined. |

### 5.3 Response Models

**RampStatus (v2):**
```json
{
  "id": 1,
  "ramp_name": "BEACHWAY AV",
  "access_status": "OPEN",
  "status_category": "open",
  "object_id": 123,
  "city": "New Smyrna Beach",
  "access_id": "NSB-001",
  "location": "1400 N ATLANTIC AV",
  "last_updated": "2026-03-09T14:30:00-04:00"
}
```

**TideInfoResponse (v2):**
```json
{
  "tide_direction": "Rising",
  "tide_percentage": 54,
  "water_temp_avg": 72,
  "water_temps": [
    { "station_id": "8721604", "station_name": "Canaveral", "temp_f": 73 },
    { "station_id": "8720218", "station_name": "Jacksonville", "temp_f": 71 }
  ],
  "predictions": [
    { "time": "2026-03-09T11:24:00-04:00", "type": "H" },
    { "time": "2026-03-09T17:48:00-04:00", "type": "L" }
  ],
  "retrieved_at": "2026-03-09T14:30:00-04:00"
}
```

### 5.4 Non-Functional Requirements

- Response time: < 200ms for cached data
- Availability: 99.5% uptime target
- CORS: Allow all origins (public API)
- Rate limiting: 100 requests/minute per IP
- Graceful degradation: If NOAA is unreachable, serve last-known tide/temp data
- Structured logging (JSON format)
- Environment-based configuration (no hardcoded values)

---

## 6. Database Requirements

### 6.1 Schema (Revised)

**Table: `ramp_status`**

| Column | Type | Constraints | Notes |
|--------|------|-------------|-------|
| id | BIGSERIAL | PRIMARY KEY | Auto-increment |
| ramp_name | VARCHAR(255) | NOT NULL | Display name |
| access_status | VARCHAR(100) | NOT NULL | Raw status string |
| status_category | VARCHAR(20) | NOT NULL | open, limited, closed |
| object_id | BIGINT | NOT NULL, UNIQUE | GIS object ID |
| city | VARCHAR(100) | NOT NULL | City name |
| access_id | VARCHAR(50) | NOT NULL, UNIQUE | GIS access ID (upsert key) |
| location | VARCHAR(255) | NOT NULL | Street address |
| updated_at | TIMESTAMPTZ | NOT NULL, DEFAULT NOW() | Last status change |

**Table: `ramp_status_history`** (new)

| Column | Type | Constraints | Notes |
|--------|------|-------------|-------|
| id | BIGSERIAL | PRIMARY KEY | Auto-increment |
| access_id | VARCHAR(50) | NOT NULL, FK | References ramp_status |
| access_status | VARCHAR(100) | NOT NULL | Status at this point in time |
| recorded_at | TIMESTAMPTZ | NOT NULL, DEFAULT NOW() | When this was recorded |

**Rationale:** The history table enables future features like "how long has this ramp been closed?" and trend analysis, without complicating the primary table.

### 6.2 Migration Strategy

- Provide SQL migration scripts (up/down)
- Maintain backward compatibility: the old `rampstatus` table query pattern must still work for the v1 endpoints

---

## 7. Website Requirements

### 7.1 Technology

- Vanilla HTML, CSS, JavaScript (no framework)
- Tailwind CSS for styling
- Served by the Go API (same as today)

### 7.2 Features (carry forward)

- **Header bar** showing: app title, default city, current tide info (direction, percentage), water temperature
- **Summary cards** showing counts: total ramps shown, open, limited, closed
- **City filter** — pill/chip buttons for each city, with "All Cities" default or user preference
- **Status filter** — pill/chip buttons: All Statuses, Open, Limited, Closed, Other
- **Ramp cards** — two-column responsive grid, each card showing:
  - Ramp name (bold, uppercase)
  - City
  - Status badge (color-coded: green/yellow/red)
  - Location address
  - Left border color matching status
- **Default city** — New Smyrna Beach pre-selected on load

### 7.3 Features (new)

- **Responsive mobile-first design** — works well on phones without needing the native app
- **Dark mode** — respects system preference, with manual toggle
- **Last updated timestamp** — visible in the header or footer
- **Webcam embed** — optional section showing the live webcam image (configurable URL)
- **Tide chart** — simple visual showing today's tide curve with current position marked
- ~~**Favorites**~~ — *removed 2026-08-21: favorites never synced across web/iOS/tvOS, so a star read as a shared feature it was not. No starring on any surface; the iOS widget's "Pin to widget" covers the "my ramp" case on-device.*
- **PWA support** — installable on mobile home screens, offline-capable with cached last-known data

### 7.4 Design Direction

The current warm gradient (cream/sand tones) with teal header is pleasant and beach-appropriate. The rebuild should refine this aesthetic with Tailwind — cleaner typography, better card shadows, smoother transitions — while keeping the overall feel.

---

## 8. iOS App Requirements

### 8.1 Technology

- SwiftUI exclusively
- Minimum deployment target: iOS 17
- Swift 5.9+
- SwiftData for local persistence/caching
- Universal app (iPhone + iPad)
- Support both landscape and portrait orientations
- Match web app color scheme and visual design (sand/cream tones, teal accents, status colors)

### 8.2 Features (carry forward from BeachInfo + BeachLife)

- **Ramp status list** — shows ramps with color-coded status indicators
- **Default view** — 5 NSB ramps (Beachway, Crawford, Flagler, 3rd Ave, 27th Ave)
- **Tide information** — current direction (rising/dropping), percentage, next high/low times
- **Water temperature** — display from both stations plus average
- **Webcam view** — live image with tap-to-fullscreen
- **Pull-to-refresh**
- **Last refreshed timestamp**

### 8.3 Features (new)

- **All cities view** — browse all Volusia County ramps (matching website)
- **City filtering** — same filter pills as website
- **Status filtering**
- ~~**Favorites**~~ — *removed 2026-08-21 (see §7.3). What remains: "Pin to widget" on the ramp detail screen, feeding the widget's "Pinned ramps" mode on that device only.*
- **Push notifications** — alert when a pinned ramp changes status (requires backend support)
- **Widgets** — iOS home screen widgets showing pinned-ramp status ✅ shipped; medium and large carry an Ask mic button (2026-09-29) that deep-links (`beachinfo://ask?listen=1`) into the board with the mic listening. Refresh cadence (2026-09-30, `WidgetRefreshPlan`): every 15 min through the driving day plus a 3h evening margin, one refresh 10 min before the next open overnight — WidgetKit's daily budget spent where ramps can change. **Push-triggered reloads** ✅ 2026-10-01 (iOS 26 widget push): the extension registers its token, the ingester pushes `content-changed` on every status flip, the widget reloads in seconds; verified on device.
- **Live Activities** — show ramp status on Dynamic Island / Lock Screen (when at the beach)
- **Haptic feedback** on status changes
- **Settings screen** — default city, notification preferences, units (°F/°C)
- **Ask** ✅ 2026-09-28 — an ask bar inline on the board (after the weekend outlook, `Views/Board/AskSectionView.swift`) over `POST /api/v2/chat`: three suggested questions for the selected city as text links, free text, and the answer in the board's voice (kicker · headline · detail, `AskPresentation`) with only the rows that carry news. Not a chat — only the latest answer shows; follow-ups keep context server-side. Locked behind the chat key, entered once and kept in the Keychain (`BeachStatus/Chat/ChatSession`). DEBUG: `--ask-preview` seeds a canned answer. **Spoken** (2026-09-29): a mic in the bar (Speech framework) and Siri via App Intents — "Ask Beach Info", "Is the beach open in ⟨city⟩ with Beach Info", "Which beach day is best with Beach Info" — reading the reply's `spoken` form.

### 8.4 App Architecture

- MVVM pattern
- Networking layer with async/await
- Shared Swift package for models and networking (used by iOS, watchOS, tvOS)

---

## 9. Apple Watch App Requirements

### 9.1 Technology

- SwiftUI
- watchOS 10+
- Shares networking/model code with iOS via shared `BeachStatus` package

### 9.2 Features

- **Glance-style main screen** — shows NSB ramps with color-coded status indicators at a glance (optimized for 2-second wrist check)
- **Drill-down list** — ability to browse all Volusia County ramps with scrollable list
- **Ramps only** — no tide or weather data on watch (phone/iPad handles that)
- **Complications (both styles):**
  - Count-based: show open/closed/limited counts (e.g., "8 Open")
  - Single ramp: show a chosen ramp's name and current status
- **Background refresh** — update data on a schedule (every 15 min)
- **Works independently** — does not require iPhone nearby (uses WiFi/cellular)

### 9.3 Design Considerations

- Large, legible text
- Minimal interaction — glance first, drill-down second
- Green/yellow/red color coding should be distinguishable on small display
- Use SF Symbols for status icons (checkmark.circle, exclamationmark.triangle, xmark.circle)

---

## 10. Apple TV App Requirements

### 10.1 Technology

- SwiftUI
- tvOS 18+
- Shares networking/model code via shared `BeachStatus` package

### 10.2 Features

> Redesigned twice since the v1 spec below was written. Current design (August
> 2026, implemented): **two modes, one D-pad press apart** — the detailed specs
> live in `design-review/design_handoff_tvos_v3/` (the board and its states)
> and `design-review/design_handoff_tvos_modes/` (the mode switch).

- **Cam mode (resting state)** — the beach cam at its native height (680pt for
  the 3222×680 relay stream — 1:1, never upscaled), with the verdict, a
  one-line surf read, and the five ramp cards below. Nothing else.
- **Board mode** — the cam settles into a 405pt full-width band (100% of the
  panorama, 0.596× downscale) and the full board fills in: ramp city heading,
  five ramp cards, surf panel, two weekend day panels, daylight bar.
- **The verdict never moves** — brand row, weather cluster, clock, and verdict
  hold identical coordinates in both modes; only the video's bottom edge
  travels, with the cam caption strip fixed to it.
- **Remote model** — Down from Cam mode opens the board; Up from the caption
  strip (nowhere further to go) closes it; Left/Right belong to the focused
  row (cam switching on the caption strip, city switching on the heading);
  Menu returns to Cam mode from the board and exits the app from Cam mode.
- **Mode memory** — opens in the mode it was last left in; falls back to Cam
  mode after 10 minutes with no remote activity.
- **Status carried by card fields**, never tinted text — `open` / `limited` /
  `closed` / `overnight` (an expected end-of-driving close is neutral; red is
  reserved for a closure nobody planned).
- **Server-owned prose** — verdict copy, per-ramp outlook hints, the surf
  line, and weekend headlines all come from `/api/v2/outlook` +
  `/api/v2/outlook/weekend` and render verbatim.
- **Time-of-day ambient sky** — the background tracks the real sun (see §10.4)
- **Ask** ✅ 2026-09-28 — header "Ask ›" opens a pull surface (`TVSurface.chat`)
  over `POST /api/v2/chat`: left, the latest answer in the board's voice
  (kicker · headline · detail + only the rows that carry news); right, three
  suggested questions for the board's city and a text field (system keyboard →
  Siri Remote dictation / iPhone keyboard). Chat key entered once per Apple TV
  (no iCloud Keychain on tvOS). Dictation: select the field, hold the remote's
  mic. DEBUG: `--surface-chat[=ID]`, `--ask-preview`, `--chat-key <k>`.
- **Default to New Smyrna Beach** — matches phone/web behavior
- **Auto-refresh** — data updates every 60 seconds; the sky/clock tick every 30 seconds
- **No Top Shelf extension** — just the main dashboard app

### 10.3 Design Considerations

- Optimized for 1080p / 4K displays
- Large fonts, high contrast — 22pt is the type floor, readable from 10 feet
- Flat surfaces: 2pt borders and rules, zero corner radius, no materials
  (the frosted-glass card language of v1 was retired in the 2026-08 redesign)
- Safe area awareness for TV overscan (64pt side gutters)

### 10.4 Time-of-Day Ambient Sky

The full-screen background gradient is computed from the **real position of the sun** for New Smyrna Beach, so a dashboard left on a wall all day visibly moves through the day rather than showing one static color.

- **Sun model:** `SolarCalculator` in the shared `BeachStatus` package — a pure, unit-tested value type that computes the sun's altitude (degrees above the horizon) and the day's sunrise/sunset for NSB's fixed coordinates (≈29.03°N, 80.93°W). No backend or network dependency; sunrise/sunset also drive the times shown under the clock.
- **Sixteen phases** (grown from the original seven in the 2026-08 redesign — three twilights on each side): anchor palettes from night through the twilights, sunrise, morning, noon and back down. Each phase is a gradient plus a dimming factor (night dims the board below the cam band; the live feed is already dark at night and is never dimmed further).
- **Continuous, not snapping:** phases are anchor palettes keyed by sun altitude; the active palette is linearly interpolated between the two bracketing anchors, and changes are animated (2s ease) so transitions are imperceptible.
- **Morning ≠ afternoon:** altitude alone is symmetric (8am and 4pm sit at the same height), so the palette also uses the sun's **direction** (`SolarCalculator.isRising`). A rising track (`night → sunrise → morning → noon`) and a falling track (`noon → afternoon → sunset → evening → night`) share identical endpoints at noon and night, so the rising↔falling switch — which only occurs at the solar-noon and solar-midnight extremes — is seamless, while dawn and dusk get distinct personalities (cool fresh mornings, warm afternoons; soft peach sunrises, saturated orange sunsets).

Implementation: `SkyPalette` in the shared `BeachStatus` package (moved from `TVTheme.swift` in the 2026-08 redesign so iOS/web render pixel-identical skies); phase selection and animation in `BeachRampTV/ContentView.swift`.

### 10.5 Beach Cam Stream

> **The v1 mechanism this section originally specified — client-triggered
> yt-dlp URL re-resolution plus a home-cron URL push
> (`scripts/update-stream-url.sh`) — was retired in August 2026** when
> YouTube IP-locked its HLS URLs. Full current architecture and runbook:
> `docs/CAM-RELAY.md`; summary in `CLAUDE.md` § Beach Cam Relay.

Current model (August 2026):

- A home Mac runs `scripts/cam-restreamer.sh` (launchd), which downloads each
  roster camera's YouTube live stream via yt-dlp and republishes it over
  authenticated RTMP to a MediaMTX relay droplet.
- The relay serves **stable HLS URLs** at
  `https://cams.donwb.com/<camera-id>/index.m3u8` — stream URLs no longer
  rotate, so there is nothing to refresh on a timer.
- Clients read the camera roster from `GET /api/v2/cameras` (south→north
  order, per-cam stream URL or `null` when offline).
- **Client recovery (tvOS):** `TVVideoPlayerView` still observes
  `AVPlayerItem.status == .failed`, `AVPlayer.error`,
  `failedToPlayToEndTimeNotification`, plus a stall watcher (no time progress
  for 15s while playing). Any signal calls `TVViewModel.refreshVideoStream()`,
  which re-fetches the camera roster and rebuilds the player — throttled to
  one attempt per 30 seconds.
- A server-side health poller (`CAM_HEALTH_*` env vars) probes the relay and
  clears a camera's URL in the roster while its stream is dark; relay hooks
  (`/api/v2/hooks/*`, `CAM_HOOK_KEY`) provide the instant path.

---

## 11. Data Ingester Requirements (Rebuild)

### 11.1 Technology

- Rewritten in Go (consolidating from Python)
- Runs as a standalone binary or within the same service binary

### 11.2 GIS Query Details

**URL pattern:**
```
https://{GIS_HOST}/arcgis/rest/services/Beaches/MapServer/7/query?where=AccessStatus='{status}'&outFields=*&f=json
```

**URL encoding note:** The GIS server requires spaces in the status value to be URL-encoded as `%20`, but single quotes must remain as raw literal characters (not percent-encoded). For example: `where=AccessStatus='closed%20for%20high%20tide'`. Using standard URL encoding libraries will break the query because they encode single quotes as `%27`.

The ingester queries for each status value separately in a loop. The status values are **lowercase** in the query (the GIS server handles case matching):

```
open, closed, closed for high tide, 4x4 only, closing in progress,
closed - cleared for turtles, closed - at capacity, open - entrance only
```

**Note:** Not all status values will have ramps at any given time. A query returning zero features is normal (the GIS server returns `{"features": []}` with HTTP 200), not an error. The ingester must continue processing all remaining statuses even if some return empty results or fail.

**GIS response fields extracted:** `AccessName`, `AccessStatus`, `OBJECTID`, `City`, `AccessID`, `GeneralLoc` — found in `features[].attributes`.

### 11.3 Behavior

- Poll Volusia County GIS endpoint every 60 seconds
- Query each status type separately (loop through all known status values)
- Upsert into `ramp_status` table on `access_id` conflict
- On status change, insert a row into `ramp_status_history`
- Log all polling activity with structured logging
- Retry on GIS endpoint failure (3 attempts, exponential backoff)
- Report health status to the API health endpoint

### 11.3 Configuration

All values via environment variables:

| Variable | Purpose |
|----------|---------|
| `DATABASE_URL` | Full PostgreSQL connection string |
| `GIS_HOST` | Volusia County GIS server hostname (default: `maps5.vcgov.org`) |
| `POLL_INTERVAL` | Seconds between polls (default: 60) |
| `LOG_LEVEL` | Logging verbosity: debug, info, warn, error (default: info) |
| `WEB_DIR` | Path to web static files directory (auto-detected in dev, set to `/web` in Docker) |

---

## 12. IoT Device Support

### 12.1 Tidbyt (Legacy — Frozen)

**Status:** Discontinued hardware. No new development.

**Requirements:**
- The existing `/rampstatus` and `/tides` endpoints must continue to return the same JSON shape
- The Tidbyt Pixlet script (`tidbyt/main.star`) remains in the repo unchanged
- No testing or CI coverage needed for the Tidbyt code

### 12.2 TRMNL OG E-Ink Display (Active Platform)

**Status:** ✅ Complete. Template rewritten for the v2 API and migrated to TRMNL Framework v2.

**Device:** TRMNL OG — a low-power e-ink dashboard display (800×480, 1-bit) that renders HTML/CSS via Liquid templates. The TRMNL platform polls configured URLs on a schedule and injects the JSON responses as Liquid variables into the template for rendering. (The larger TRMNL X device has its own template and endpoint — see §12.3. The OG plugin is untouched by the X work.)

**Implementation:**
- Liquid template (HTML + CSS) rendered by the TRMNL platform
- TRMNL Framework v2 structure: `layout` + `title_bar` wrappers required; custom CSS uses `nsb-` prefixed classes to avoid collisions with framework built-in classes (`title`, `label`, `value`, `description`)
- Monochrome design optimized for e-ink (no color, high contrast, no gradients)
- Ramp name and status font size: 52px (weight 800) for readability at a distance
- Inter font via Google Fonts (falls back to system sans-serif)
- NSB-focused: 4 ramps ordered top-to-bottom: 3rd Ave, Flagler Ave, Crawford Rd, Beachway Ave
- Header: title + water temperature (rounded) + local clock
- Tide bar: direction arrow (↑/↓) + label + visual percentage bar + numeric percentage
- Ramp rows: human-readable name + abbreviated status with visual differentiation
- No footer — maximizes vertical space for ramp display
- Time hardcoded to US Eastern (EDT, UTC-4) — `trmnl.user.utc_offset` was unreliable in preview/render contexts

**TRMNL polling plugin configuration (two URLs, line-break separated):**

| URL | Endpoint | Template variable |
|-----|----------|-------------------|
| URL 1 | `https://beach.donwb.com/api/v2/ramps?city=NEW%20SMYRNA%20BEACH` | `IDX_0.data[]` (array wrapped by TRMNL) |
| URL 2 | `https://beach.donwb.com/api/v2/tides` | `IDX_1.*` (object keys directly) |

**Variable paths used in template:**

| Variable | Type | Example |
|----------|------|---------|
| `IDX_0.data[].ramp_name` | string | "3RD AV" |
| `IDX_0.data[].access_status` | string | "OPEN", "CLOSED FOR HIGH TIDE" |
| `IDX_0.data[].status_category` | string | "open", "limited", "closed" |
| `IDX_1.tide_direction` | string | "Rising" or "Dropping" |
| `IDX_1.tide_percentage` | number | 54 |
| `IDX_1.water_temp_avg` | float | 72.5 |
| *(time offset)* | hardcoded | UTC-4 (EDT) — hardcoded, not from platform variable |

**Status abbreviation (≤12 chars, handled in Liquid template):**

| Full Status | Abbreviated |
|-------------|-------------|
| OPEN | OPEN |
| CLOSED | CLOSED |
| 4X4 ONLY | 4X4 ONLY |
| CLOSED FOR HIGH TIDE | CLOSED-TIDE |
| CLOSED - AT CAPACITY | CLOSED-FULL |
| CLOSED - CLEARED FOR TURTLES | CLOSED-TRTL |
| CLOSING IN PROGRESS | CLOSING |
| OPEN - ENTRANCE ONLY | ENTER ONLY |

**Status differentiation (no color — e-ink monochrome):**
- Open → **bold** (font-weight 800)
- Limited → *italic* (font-weight 600, font-style italic)
- Closed → ~~strikethrough~~ (font-weight 300, text-decoration line-through)
- Category determined from `status_category` field (not string matching)

**Key decisions:**
- No dedicated endpoint for the OG — uses existing v2 endpoints with TRMNL's multi-URL polling plugin (the X later got a dedicated `/api/v2/trmnl` aggregate endpoint, see §12.3)
- Polling plugin (not webhook): TRMNL fetches from our URLs on a schedule; data accessed via `IDX_0`, `IDX_1` index-based namespacing
- Root array response (`/api/v2/ramps`) automatically wrapped in `data` key by TRMNL → accessed as `IDX_0.data`
- City filtering via query parameter (`?city=NEW%20SMYRNA%20BEACH`) — no template-side filtering needed
- Template loops through ramps array and matches by `ramp_name` to assign display variables — avoids hardcoded array indices
- All status abbreviation handled in Liquid template logic (no backend changes)
- Template pasted into TRMNL dashboard (not served from URL)
- Pure CSS layout (flexbox), no JavaScript — e-ink displays don't execute JS
- Template requires TRMNL Framework v2 CSS (set in plugin dashboard); custom CSS classes prefixed with `nsb-` to avoid framework collisions
- Template file location: `trmnl/template.html` in the monorepo

### 12.3 TRMNL X E-Ink Display (Active Platform)

**Status:** ✅ Complete. Shipped June 10, 2026. Separate private plugin alongside the OG (§12.2), which is untouched.

**Device:** TRMNL X — 10.3" e-ink dashboard display, 1872×1404 panel, 16-level (4-bit) grayscale.

> **Critical sizing fact:** the TRMNL platform renders X templates on a **1040×780 CSS pixel canvas** (the `screen--v2` size); the firmware upscales 1.8× to the physical panel. All template CSS must be sized for 1040×780, *not* 1872×1404. Sizing for the panel resolution makes everything render 1.8× too large and wrap.

**Backend — dedicated `/api/v2/trmnl` aggregate endpoint** (`api/internal/handlers/trmnl.go`):
- Single polling URL returns everything the template needs, pre-formatted server-side so the Liquid stays near logic-free
- Ramps: all 5 NSB ramps (27th Ave included — the OG dropped it for space) in fixed display order (3rd, Flagler, Crawford, Beachway, 27th), with pretty display names ("3RD AV" → "3rd Ave") and **status-since times** computed from the latest `ramp_status_history` entry per ramp (lateral join); formatted as "6:02 AM" / "Yest 4:11 PM" / "Jun 8"
- Tide: direction, percentage, rounded water temp, next high/low times, plus a **server-rendered SVG tide curve** — Catmull-Rom-smoothed path + closed area path in a 1000×260 viewBox, now-marker coordinates, and high/low event markers positioned on the chart (from today's NOAA hourly predictions)
- Weather: rounded current conditions (temp, wind, humidity, UV) + up to 3 abbreviated NWS forecast periods
- Activity: today's status changes for the city, newest first, capped at 6
- Graceful degradation: tide/weather/activity are null/empty if their upstream fetch fails — ramps still render; ramps DB failure is the only 500
- `?city=` query param, defaults to `NEW SMYRNA BEACH`
- Times formatted in `America/New_York` (proper tz database, not a hardcoded offset like the OG template)

**TRMNL polling plugin configuration (single URL):**
- `https://beach.donwb.com/api/v2/trmnl`
- Single-URL polling with an object root → JSON keys exposed directly as Liquid variables (`ramps`, `tide`, `weather`, `activity`, `local_time`, `local_date`) — no `IDX_` namespacing

**Template** (`trmnl/template-x.html`, custom CSS prefixed `xb-`):
- Two-column layout: ramp rows (left, ~55%) with full un-abbreviated statuses and since-times; tide chart, weather, and activity cards (right, ~45%)
- Status differentiation uses the X's grayscale: closed → inverted black chip on gray-tinted row; limited → outlined italic chip; open → plain bold
- Long status chips wrap below the ramp name (`flex-wrap`) instead of overflowing
- Grays for secondary text and chart fill; never grays for small thin type (muddy on e-paper)

**Dev tooling** (`trmnl/preview-x.html`):
- Local preview harness reproducing the 1040×780 canvas; fetches the real template, renders the Liquid with sample data via liquidjs (CDN), no build step
- Serve `trmnl/` with any static server (`.claude/launch.json` has a `trmnl-preview` config)

---

## 13. Monorepo Structure (Rebuild)

```
beach/
├── api/                    # Go API service
│   ├── cmd/
│   │   └── server/
│   │       └── main.go     # Entry point
│   ├── internal/
│   │   ├── handlers/       # HTTP handlers
│   │   ├── models/         # Data models
│   │   ├── services/       # Business logic
│   │   ├── ingester/       # GIS data polling
│   │   ├── noaa/           # NOAA API client
│   │   └── database/       # DB connection & queries
│   ├── migrations/         # SQL migration files
│   ├── Dockerfile
│   ├── Makefile
│   └── go.mod
├── web/                    # Website (served by API)
│   ├── index.html
│   ├── app.js
│   └── styles.css          # Tailwind
├── apple/                  # Xcode workspace
│   ├── BeachStatus/        # Shared Swift package
│   │   ├── Models/
│   │   ├── Networking/
│   │   └── Utilities/
│   ├── BeachStatusApp/     # iOS app target
│   ├── BeachStatusWatch/   # watchOS app target
│   ├── BeachStatusTV/      # tvOS app target
│   └── BeachStatus.xcworkspace
├── trmnl/                  # TRMNL e-ink displays
│   ├── template.html       # Liquid template for TRMNL OG plugin (800×480)
│   ├── template-x.html     # Liquid template for TRMNL X plugin (1040×780 canvas)
│   └── preview-x.html      # Local dev preview harness for template-x (liquidjs)
├── tidbyt/                 # Frozen — legacy Tidbyt code
│   └── main.star
├── .do/
│   └── app.yaml            # App Platform app spec
├── .github/
│   └── workflows/
│       └── ci.yml          # Lint, test, build on PR; deploy to App Platform on push to main
├── docker-compose.yml      # Local dev environment
├── README.md
├── REQUIREMENTS.md         # This document
└── LICENSE
```

---

## 14. DevOps & Infrastructure

### 14.1 Local Development

- `docker-compose.yml` providing PostgreSQL for local development (optional — can also use an external database by setting `DATABASE_URL`)
- Single `make dev` command to start the API with hot reload
- Hot reload via [Air](https://github.com/air-verse/air) with `.air.toml` config in `api/`
- **Credentials:** All environment variables live in `api/.env` (git-ignored). Copy `api/.env.example` to `api/.env` and fill in real values. The Makefile auto-loads `.env` via `include` + `export` — no credentials are hardcoded in committed files.
- Seed data for local testing

### 14.2 CI/CD — GitHub Actions

**Workflow: `ci.yml`** (single file, two jobs)

| Job | Trigger | Steps |
|-----|---------|-------|
| `lint-test-build` | All pushes to main + PRs | `go vet`, `staticcheck`, `go test -race`, `go build` (with PostgreSQL 16 service container) |
| `deploy` | Push to main only (after `lint-test-build` passes) | `doctl` deploy to DigitalOcean App Platform + 30-second smoke test of `/api/v2/health` |

### 14.3 Dockerfile

The Dockerfile lives at `api/Dockerfile` and uses a multi-stage build:

```
Stage 1 (builder): golang:1.24-alpine
  - Copy go.mod, go.sum → download dependencies
  - Copy api/ source + web/ directory → build static binary

Stage 2 (runtime): alpine:latest
  - Copy binary from builder
  - Copy migrations/ directory
  - Copy web/ directory to /web
  - Set WEB_DIR=/web
  - Expose $PORT
  - ENTRYPOINT: the single Go binary
```

**Static file serving:** Website files (`web/`) live at the project root and are served from the filesystem at runtime. The Go binary locates them via the `WEB_DIR` environment variable (defaulting to auto-detection of `./web`, `../web`, or `../../web` for local dev). In Docker, the Dockerfile copies `web/` to `/web` and sets `WEB_DIR=/web`. Database migration SQL files are embedded into the Go binary via `go:embed` (defined at the `api/` module root in `embed.go`).

### 14.4 Database Migrations

Migrations run automatically at application startup, before the HTTP server begins accepting traffic. This keeps the deployment model simple — no separate migration step or CI job needed.

**How it works:**
- Migration files live in `api/migrations/` as numbered pairs: `001_create_ramp_status.up.sql` / `001_create_ramp_status.down.sql`
- On boot, the Go binary checks a `schema_migrations` table to see which migrations have run
- Pending migrations execute in order inside a transaction
- If a migration fails, the transaction rolls back and the service exits with an error (App Platform will show this in logs and not route traffic to the failed instance)
- Custom lightweight migration runner in `api/internal/database/migrate.go` — reads embedded SQL files from `go:embed`, tracks applied versions in `schema_migrations` table, runs pending migrations in transactions. No external migration library needed.

**Safety rules for migrations:**
- Never drop columns or tables that v1 endpoints depend on
- Always provide both up and down scripts
- Test migrations against a local Docker PostgreSQL before pushing to main
- For destructive changes, use a two-phase approach: Phase A deploys code that stops using the column; Phase B (next deploy) drops it

### 14.5 Hosting — DigitalOcean App Platform

**Current:** App Platform (API service) + Managed PostgreSQL. Domain: beach.donwb.com

**Rebuild — same platform, refined configuration:**

The rebuild architecture maps directly to App Platform components:

| App Platform Component | Type | What It Runs |
|------------------------|------|-------------|
| `beach-api` | Web Service | Go API binary — serves REST endpoints + website |
| (managed) | Database | DigitalOcean Managed PostgreSQL 15+ |

**Deployment model:** The Go API binary is a single service that includes the data ingester as an internal goroutine. This keeps the App Platform configuration simple — one web service, one database — with no need for a separate worker component. The ingester starts its polling loop when the server boots.

**App spec file (`.do/app.yaml`):**

The App Platform app spec is a declarative YAML file checked into the repo that defines the entire deployment. This is the bridge between "code in GitHub" and "running on App Platform":

```yaml
# .do/app.yaml
name: beach-ramp-status
region: nyc
services:
  - name: beach-api
    github:
      repo: donwb/newbeach
      branch: main
      deploy_on_push: true
    dockerfile_path: api/Dockerfile
    source_dir: /
    http_port: 8080
    instance_count: 1
    instance_size_slug: basic-xxs
    health_check:
      http_path: /api/v2/health
    envs:
      - key: GIS_HOST
        value: "maps5.vcgov.org"
      - key: POLL_INTERVAL
        value: "60"
      - key: LOG_LEVEL
        value: "info"
      - key: WEBCAM_URL
        value: "https://kubrick.htvapps.com/htv-prod-media.s3.amazonaws.com/images/dynamic/wesh/CAM13.jpg"
      - key: NOAA_TIDE_STATION
        value: "8721120"
      - key: NOAA_TEMP_STATIONS
        value: "8721604,8720218"
databases:
  - name: beach-db
    engine: PG
    version: "16"
    size: db-s-dev-database
    production: false
```

Note: `DATABASE_URL` is automatically injected by App Platform when a managed database is attached — no need to set it manually.

**App Platform configuration notes:**
- Build: Dockerfile-based (from `api/Dockerfile`)
- HTTP port: `8080` (mapped to `$PORT` internally)
- Health check: `/api/v2/health`
- Environment variables: set via App Platform's encrypted env var UI or via the app spec
- Auto-deploy: enabled on push to `main` branch
- Domain: `beach.donwb.com` (custom domain; declared in the `domains:` block of `.do/app.yaml`)
- Run command: single binary, no process manager needed

### 14.6 Deployment Flow — From Local to Production

**First-time setup (one-time):**

1. Create the App Platform app: `doctl apps create --spec .do/app.yaml`
2. App Platform provisions the managed PostgreSQL instance and injects `DATABASE_URL`
3. First deploy builds the Docker image, runs migrations (creating all tables from scratch), and starts the service
4. Configure custom domain `beach.donwb.com` in App Platform dashboard
5. Verify v1 endpoints return expected JSON shape before pointing DNS

**Ongoing development cycle:**

```
Local machine                    GitHub                    DigitalOcean
─────────────                    ──────                    ────────────
1. Write code
2. Run locally
   (make dev)
3. Run tests
   (make test)
4. git push ──────────────────▶ 5. PR created
                                6. CI runs (lint,
                                   test, build)
                                7. Merge to main ───────▶ 8. Auto-deploy
                                                            triggered
                                                          9. Docker build
                                                         10. Migrations run
                                                         11. Health check
                                                             passes
                                                         12. Traffic routed
                                                             to new instance
```

**Rollback:** App Platform keeps previous deployments. Rolling back is one click in the dashboard or `doctl apps create-deployment --app-id <id> --force-rebuild`.

**What lives outside App Platform:**
- Apple apps → Apple App Store
- TRMNL templates → hosted by TRMNL platform (polling URLs currently point at the app's default ondigitalocean.app hostname)
- Tidbyt → retired August 2026 (device powered off; the Pixlet script called `donwb.com/rampstatus`)

---

## 15. Testing Requirements

### 15.1 API

- Unit tests for all business logic (tide calculations, status categorization)
- Integration tests for database operations
- API endpoint tests (request/response validation)
- Target: 80% code coverage

### 15.2 Website

- Manual testing across browsers (Chrome, Safari, Firefox)
- Mobile responsive testing (iPhone, Android viewport sizes)

### 15.3 iOS / watchOS / tvOS

- Unit tests for shared networking and model layer
- UI tests for critical flows (launch, refresh, filter)
- Preview-driven development in Xcode

---

## 16. In-Scope Additions & Future Considerations

### In scope for the rebuild

These items should be included in the initial rebuild:

1. **Historical analytics** — Dashboard (website + iOS) showing ramp open/close patterns over weeks/months. Enabled by the `ramp_status_history` table (Section 6.1). Visualize trends like busiest closure days, average open hours, seasonal patterns.
2. **Weather integration** — Current weather conditions, UV index, wind speed displayed alongside tide data. Source: NOAA Weather API or OpenWeatherMap. Show on website header, iOS detail view, and Apple TV dashboard.

### Deferred — consider in architecture but not built initially

These items are not in scope for the initial rebuild but the architecture should not preclude them:

1. **Multi-region support** — Could this expand beyond Volusia County to other beach areas?
2. **Surf conditions** — Integration with surf forecast APIs (Surfline, Magic Seaweed)? *Update 2026-08-16: free NDBC buoy wave data (station 41113) is now snapshotted to `beach_conditions` every 30 min by the API's conditions logger, as future training input for the tide-closure prediction feature (`/api/v2/outlook`, see CLAUDE.md "Prediction"). No paid surf API planned.*
3. **User accounts** — Would persistent pins across devices (via iCloud or API) be valuable? *Update 2026-08-21: favorites were pulled rather than synced; the site stays anonymous.*
4. **Android app** — Is there interest in an Android version, or is Apple-only sufficient?
5. **Notification backend** — APNs infrastructure for push notifications (requires server-side work)

---

## 17. Implementation Phases (Suggested)

### Phase 1 — Foundation ✅
- New Go API with v1 backward-compatible endpoints + v2 endpoints
- Go-based data ingester (replacing Python)
- Updated database schema with migrations (including `ramp_status_history`)
- `.do/app.yaml` App Platform spec, Docker Compose local dev setup

### Phase 2 — Website ✅
- Rebuild website with Tailwind CSS
- All existing features + dark mode, tide chart (favorites later removed, 2026-08-21)
- Weather conditions display (NWS API, including wind speed/gusts)
- PWA support

### Phase 3 — Production Deploy & CI/CD ✅
- Merged CI/CD into single GitHub Actions workflow (lint, test, build → deploy)
- Deploy to DigitalOcean App Platform with smoke test
- Migrations run automatically at startup in production

### Phase 4 — iOS App ✅
- Universal SwiftUI app (iPhone + iPad), landscape + portrait
- Shared Swift package (`BeachStatus/`) for models, networking, utilities
- Match web app look/feel (sand/cream, teal header, status colors)
- All carry-forward features + city/status filtering
- Weather + wind display, tide chart, webcam
- MVVM architecture, async/await networking

### Phase 5 — Apple Watch & Apple TV ✅
- Watch glance-first app with NSB default and drill-down to all cities
- TV ambient dashboard with ramps, tide chart, weather, auto-refresh
- Programmatic app icons for all three platforms (iOS, watchOS, tvOS)

### Phase 6 — TRMNL Device ✅
- TRMNL e-ink template rewrite for 800×480 monochrome display
- Polling plugin using existing v2 endpoints (index-based `IDX_0`/`IDX_1` access)
- 4 NSB ramps + abbreviated status strings + monochrome visual differentiation (bold/italic/strikethrough)

---

---

## 18. Implementation Status

### Phase 1 — Foundation ✅ Complete (March 9, 2026)

**Delivered:**
- Go API service with Echo v4 — v1 backward-compatible endpoints (`/rampstatus`, `/tides`, `/ramps`) + v2 endpoints (`/api/v2/ramps`, `/api/v2/tides`, `/api/v2/health`, `/api/v2/config`)
- Go data ingester replacing Python — polls GIS every 60s with 3-retry exponential backoff, upserts to DB, tracks status changes in history table
- PostgreSQL schema with auto-running migrations (`ramp_status`, `ramp_status_history`, `settings`, `schema_migrations`)
- NOAA client for tide predictions and water temperature with direction/percentage calculation (cosine interpolation, explicit Eastern timezone parsing)
- Dockerfile (multi-stage), docker-compose.yml, `.do/app.yaml`, GitHub Actions CI/CD
- Makefile with `dev` (Air hot reload), `test`, `lint`, `build` targets
- Unit tests for models and ingester with table-driven tests and httptest mocks

**Key decisions made:**
- Echo v4 chosen as HTTP framework (over Chi)
- Custom migration runner (no external library) using `go:embed` for SQL files
- Web files served from filesystem (not embedded) — `WEB_DIR` env var controls path
- GIS host: `maps5.vcgov.org` (not `vcgis.vcgov.org`)
- Ingester runs as a goroutine inside the API binary (not a separate process)
- Database: pgx v5 with connection pool (max 10 conns, min 2)
- Credentials managed via `api/.env` (git-ignored) with `api/.env.example` committed as template

**Deferred to later phases (now complete):** Weather integration (delivered in Phase 2), CI/CD pipeline and production deploy (delivered in Phase 3)

### Phase 2 — Website ✅ Complete (March 10, 2026)

**Backend additions:**
- NWS weather client (`internal/weather/client.go`) — current conditions + forecast from api.weather.gov, cached grid/station lookups, concurrent fetches, Celsius→Fahrenheit and km/h→mph conversion, wind gust support
- Hourly tide predictions (`FetchHourlyPredictions` in NOAA client) — `interval=h` for ~24 data points per day, enabling smooth tide chart rendering
- History endpoint (`/api/v2/ramps/:id/history`) — per-ramp status change history from `ramp_status_history` table
- Activity feed endpoint (`/api/v2/activity`) — recent changes across all ramps with joined ramp name/city
- Tide chart endpoint (`/api/v2/tides/chart`) — dedicated endpoint returning hourly curve, H/L markers, and server time
- Weather endpoint (`/api/v2/weather`) — current conditions + 6-period forecast

**Website delivered (6 files in `web/`):**
- `index.html` — Tailwind CSS via CDN (Play CDN for JIT), responsive layout, all sections
- `app.js` — ~500 lines vanilla JS: API fetching, DOM rendering, canvas tide chart, filters, favorites, dark mode, auto-refresh
- `styles.css` — minimal custom CSS (card animation, scrollbar styling)
- `manifest.json` + `sw.js` — PWA support with network-first API caching and cache-first static assets
- `icons/icon.svg` — SVG app icon

**Features delivered:**
- Header bar with tide direction/percentage, water temperature, weather conditions, wind speed/gusts pill, dark mode toggle
- Summary cards with color-coded counts (total/open/limited/closed)
- City filter pills (title case display, New Smyrna Beach pre-selected)
- Status filter pills (All/Open/Limited/Closed)
- Ramp cards in two-column responsive grid with color-coded left borders, status badges
- *(Favorites removed 2026-08-21 — never synced across platforms.)*
- Dark mode with system preference detection + manual toggle (persisted)
- Canvas-rendered tide chart with hourly curve, H/L markers, "NOW" indicator, axis labels
- Live webcam with 60-second auto-refresh
- 6-period weather forecast cards with wind speed/direction and gust warnings (NWS data)
- Recent activity feed with relative timestamps and color-coded status dots
- Mobile-first responsive design (tested at 390px iPhone width)
- PWA installable with offline-capable service worker
- Auto-refresh all data every 60 seconds
- Last updated timestamp in footer

**Key decisions made:**
- Tailwind via CDN (no build step) — `@apply` not supported, all classes applied inline via JS
- Canvas API for tide chart (no charting library)
- NWS API (api.weather.gov) chosen over OpenWeatherMap — free, no API key required, already in NOAA ecosystem
- GIS city names arrive uppercase; `titleCase()` utility converts for display while preserving exact-match filtering
- Weather client caches grid point and station lookups (they never change for fixed coordinates)

**Not yet built from Phase 2 requirements:** Historical analytics dashboard (ramp open/close pattern visualization), PWA offline page

### Phase 3 — Production Deploy & CI/CD ✅ Complete (March 10, 2026)

**Infrastructure fixes:**
- Aligned Go version to 1.24 across `go.mod`, Dockerfile (`golang:1.24-alpine`), and GitHub Actions
- Fixed repo name in `.do/app.yaml` (`donwb/beach` → `donwb/newbeach`)
- Fixed `GIS_HOST` in `docker-compose.yml` (`maps5.vcgov.org`)
- Merged separate `ci.yml` and `deploy.yml` into single workflow with dependency chain

**CI/CD pipeline (`.github/workflows/ci.yml`):**
- Single workflow with two jobs: `lint-test-build` → `deploy`
- `lint-test-build` runs on all pushes to main + PRs: go vet, staticcheck, `go test -race`, go build (with PostgreSQL 16 service for integration tests)
- `deploy` runs only on push to main, only after CI passes: doctl deploy to DigitalOcean App Platform + 30-second smoke test of `/api/v2/health`
- PR-triggered runs skip the deploy job entirely

**DigitalOcean App Platform (`.do/app.yaml`):**
- Service: `beach-api` — Dockerfile build, 1x basic-xxs instance, health check at `/api/v2/health`
- Database: external AWS RDS (PostgreSQL) — `DATABASE_URL` set as encrypted secret in DO dashboard
- Auto-deploy on push to main via GitHub integration
- Production URL: `https://beach.donwb.com`

**Production verification:**
- v1 endpoints (`/rampstatus`, `/tides`) — working, Tidbyt compatible
- v2 endpoints (`/api/v2/ramps`, `/api/v2/weather`, `/api/v2/tides/chart`, `/api/v2/activity`) — all returning live data
- Website served at root (`/`) with all Phase 2 features
- Migrations run automatically at startup
- GIS ingester polling every 60 seconds, ramp data populating

**Key decisions made:**
- External AWS RDS database instead of DO managed PostgreSQL (same instance for dev and prod)
- Single GitHub Actions workflow file (not separate CI and deploy files) — deploy job uses `needs:` to depend on CI passing
- Smoke test uses DO app ingress URL (not custom domain) for reliability
- Docker image validated locally before first push (`docker build -f api/Dockerfile`)

### Phase 4 — iOS App ✅ Complete (March 11, 2026)

**BeachStatus shared Swift package (`apple/BeachRamp/BeachStatus/`):**
- SPM package targeting iOS 17, watchOS 10, tvOS 17, macOS 13
- Models: `Ramp`, `TideInfo`, `TideChartData`, `WaterTempReading`, `TidePrediction`, `WeatherInfo`, `CurrentConditions`, `ForecastPeriod`, `AppConfig` — all Codable/Sendable with snake_case CodingKeys matching API
- Networking: `APIClient` actor with async/await, custom date decoding (ISO 8601 + fractional seconds + time-only), all five v2 endpoints
- Utilities: `String.titleCased` for GIS data normalization (uppercase → Title Case)

**App architecture:**
- SwiftUI with `@Observable` view model (MVVM)
- Universal app (iPhone + iPad) with adaptive layout: single-column scroll on iPhone, two-column split on iPad
- Landscape and portrait orientation support
- `BeachViewModel` fetches all data concurrently via `TaskGroup`
- Foreground refresh: `scenePhase` observer triggers data reload when app becomes active
- Pull-to-refresh support

**Views created:**
- `HeaderView` — ocean gradient header with weather/wind/tide info pills and water temp badge
- `FilterBarView` — horizontal scrolling city picker + status filter pills with count badges
- `RampCardView` — card with status icon, ramp name, location, and colored status badge
- `TideChartView` — Swift Charts tide graph with area fill, high/low point markers, "now" rule line, and prediction labels
- `WeatherSectionView` — horizontally scrolling forecast cards with SF Symbol weather icons, temperature, wind, and gust display
- `WaterTempView` — NOAA station temperature readings with average
- `WebcamView` — AsyncImage webcam feed with loading/error states
- `ContentView` — main view orchestrating layout, data loading, and refresh

**Theme (`AppTheme.swift`):**
- Ocean palette (teal): ocean50–ocean900 matching web Tailwind config
- Sand palette: sand50–sand300 for warm backgrounds
- Status colors: emerald/amber/red for open/limited/closed
- Tide chart colors: ocean-600 high, indigo-500 low, amber-600 now marker
- `StatusCategory` extensions for color, label, and SF Symbol icon name

**Key decisions:**
- Default city filter set to "New Smyrna Beach" on first launch (matching web app behavior, driven by `/api/v2/config` `default_city`)
- No UIKit dependency — pure SwiftUI + Color extensions for adaptive colors
- Xcode project scaffolding managed manually; all Swift source written by Claude Code (pbxproj never edited by agent)
- `Item.swift` (SwiftData template) left in project for user to remove in Xcode
- `.gitignore` updated with Xcode/Swift exclusions (xcuserdata, DerivedData, .build, .swiftpm, Package.resolved)

**Not yet built from Phase 4 requirements:** Push notifications, Live Activities, haptic feedback, settings screen, SwiftData caching

### Phase 5 — Apple Watch & Apple TV ✅ Complete (March 11, 2026)

**watchOS app (`BeachRampWatch Watch App/`):**
- Glance-first design — main screen shows NSB ramp count summary (colored status dots) with scrollable ramp list below
- Drill-down toggle: "Show All Cities" expands from NSB-only to all Volusia County ramps
- `WatchViewModel` fetches ramps + config only (no tide/weather — phone handles that)
- `WatchTheme.swift` with watch-specific color definitions and `StatusCategory` extensions (`watchColor`, `label`, `iconName`)
- NavigationStack with List-based UI: `WatchRampRow` cards with SF Symbol status icons, ramp name, location, and colored status text
- `StatusDot` summary row at top for quick open/limited/closed counts
- Foreground refresh on app activation
- Works independently via WiFi/cellular (no iPhone dependency)

**tvOS app (`BeachRampTV/`):**
- Ambient dashboard — full-screen status board designed to stay on screen (beach house / surf shop display)
- Ocean gradient background (ocean800 → ocean700 → ocean600)
- Screensaver disabled (`isIdleTimerDisabled = true`) — stays on screen indefinitely as ambient display
- Top bar (2 rows): "What's Up at the Beach" title + live clock (Eastern time, updated every 30s); city name + `TVStatusBadge` counts (open/limited/closed) with navigation hint
- 3-column layout:
  - Left (2/3 width): 3-column ramp tile grid with compact cards (icon + name top, status below); custom display order for NSB (Beachway Av, Crawford Rd, 3rd Av, Flagler Av, 27th Av); scrollable for cities with more ramps
  - Right (1/3 width): combined tide+weather card — tide (chart, H/L predictions, water temp) on left, weather (current temp, conditions, wind, 3-day forecast) on right, separated by divider
  - Bottom: panoramic beach cam banner (1280x270 ~4.7:1 aspect ratio) spanning full width; HLS stream from YouTube via `yt-dlp` extraction script (`scripts/update-stream-url.sh`), URL stored in database settings table, autoplay on launch
- Video stream URL loaded from API config (`video_stream_url` in `settings` table), with hardcoded fallback in `TVViewModel.fallbackVideoStreamURL`; updates within 60s of a change via auto-refresh
- Siri Remote navigation: left/right `onMoveCommand` cycles through cities
- Default to New Smyrna Beach on first load (via `/api/v2/config`)
- Auto-refresh every 60 seconds via `Task.sleep` loop with cancellation support
- `TVViewModel` loads all data concurrently via `TaskGroup` (ramps, tides, tideChart, weather, config)
- `TVTheme.swift` with TV-optimized color palette and `StatusCategory` extensions (`tvColor`, `tvLabel`, `tvIcon`)
- No Top Shelf extension

**App icons (all three platforms):**
- Programmatic icon generation via Swift/AppKit scripts (`generate_icons.swift`, `generate_tv_icons.swift`)
- Design: teal ocean wave on sand/cream background with white wave crests
- iOS: 1024×1024 single icon in `AppIcon.appiconset` (Xcode auto-generates all sizes)
- watchOS: 1024×1024 single icon in `AppIcon.appiconset`
- tvOS: layered imagestack with landscape icons — Front + Back layers at 400×240 (1x), 800×480 (2x) for home screen; 1280×768 for App Store

**Key decisions:**
- Separate theme files per platform (AppTheme, WatchTheme, TVTheme) with platform-specific `StatusCategory` extensions to avoid UIKit/AppKit cross-compilation issues
- Watch was originally created as a "Watch-only App" since it fetches data directly from
  the API, but was later re-wired as an iPhone companion (commit 8891a27) — it now carries
  `WKCompanionAppBundleIdentifier` and the bundle ID `com.donwb.BeachRampTV.watchkitapp`.
  **Out of scope for 1.0:** the target still builds, but the "Embed Watch Content" phase was
  removed from the iOS app so it does not ride into the submitted archive.
- TV auto-refresh uses structured concurrency (`Task` with `while !Task.isCancelled` loop) instead of `Timer` for better lifecycle management
- `NSImage(size:)` creates Retina (2x) images on macOS — icons resized to correct pixel dimensions via `sips`
- tvOS icons are landscape (5:3 ratio), not square — separate generation script for correct aspect ratios

**Runtime settings system:**
- `settings` table in PostgreSQL — key-value store for runtime-configurable values (e.g., `video_stream_url`)
- `GET /api/v2/admin/settings` — returns all settings (requires `X-Api-Key` header)
- `POST /api/v2/admin/settings` — upserts a setting with `{"key": "...", "value": "..."}` body (requires `X-Api-Key` header)
- `ADMIN_API_KEY` env var controls admin endpoint access
- `GET /api/v2/config` now merges database settings with env-var config, exposing `video_stream_url` to all clients
- tvOS app picks up URL changes within 60s via auto-refresh cycle
- **Bug fix:** `AppConfig.waterTempAvg` changed from `Double?` to `Bool` with custom decoder — Go API returns a boolean `true` but Swift expected a number, causing the entire config decode to silently fail (video URL, default city, etc. all fell back to hardcoded defaults)

**Not yet built from Phase 5 requirements:** Watch complications (count-based and single-ramp), watch background refresh (15-min schedule)

### Phase 6 — TRMNL Device ✅ Complete (March 11, 2026)

**TRMNL e-ink template (`trmnl/template.html`):**
- Clean monochrome design for 800×480 e-ink display
- Inter font via Google Fonts (falls back to system sans-serif)
- NSB-focused: 4 ramps ordered top-to-bottom: 3rd Ave, Flagler Ave, Crawford Rd, Beachway Ave
- Header: title + water temperature (rounded from `water_temp_avg`) + local clock (hardcoded EDT)
- Tide bar: direction arrow (↑/↓) + label + visual percentage bar (CSS fill) + numeric percentage
- Ramp rows: 52px bold text for both name and status — optimized for at-a-distance readability
- No footer — vertical space maximized for ramp display

**Status differentiation (no color — e-ink monochrome):**
- Open → **bold** (font-weight 800)
- Limited → *italic* (font-weight 600, font-style italic)
- Closed → ~~strikethrough~~ (font-weight 300, text-decoration line-through)
- Category determined from `status_category` field (not string matching)

**Status abbreviation (Liquid logic in template):**
- Long GIS strings abbreviated to ≤12 characters per requirements table
- `CLOSED FOR HIGH TIDE` → `CLOSED-TIDE`, `CLOSED - AT CAPACITY` → `CLOSED-FULL`, `CLOSED - CLEARED FOR TURTLES` → `CLOSED-TRTL`, `CLOSING IN PROGRESS` → `CLOSING`, `OPEN - ENTRANCE ONLY` → `ENTER ONLY`
- Short statuses (`OPEN`, `CLOSED`, `4X4 ONLY`) pass through unchanged

**TRMNL polling plugin configuration (two URLs, line-break separated):**
- URL 1: `https://beach.donwb.com/api/v2/ramps?city=NEW%20SMYRNA%20BEACH` → `IDX_0`
- URL 2: `https://beach.donwb.com/api/v2/tides` → `IDX_1`

**Variable paths used in template (polling → index-based access):**
- `IDX_0.data[]` — ramp array (root array auto-wrapped in `data` key by TRMNL), looped and matched by `ramp_name`
- `IDX_0.data[].access_status` — raw status string (abbreviated in template)
- `IDX_0.data[].status_category` — `"open"`, `"limited"`, `"closed"` (drives CSS class)
- `IDX_1.tide_direction` — `"Rising"` or `"Dropping"`
- `IDX_1.tide_percentage` — 0–100
- `IDX_1.water_temp_avg` — float, rounded in template with `| round`
- Time offset hardcoded to UTC-4 (EDT) — `trmnl.user.utc_offset` was unreliable in preview/render contexts

**Key decisions:**
- No dedicated `/api/v2/trmnl` endpoint — uses existing v2 endpoints with TRMNL's multi-URL polling plugin
- Polling plugin (not webhook): TRMNL fetches from our URLs on a schedule; data accessed via `IDX_0`, `IDX_1` index-based namespacing
- Root array response (`/api/v2/ramps`) automatically wrapped in `data` key by TRMNL → accessed as `IDX_0.data`
- City filtering done via query parameter (`?city=NEW%20SMYRNA%20BEACH`) rather than template-side filtering
- Template loops through ramps array and matches by `ramp_name` to assign display variables — avoids hardcoded array indices
- Uses `status_category` field for CSS class selection (cleaner than string-matching `access_status`)
- All status abbreviation handled in Liquid template logic (no backend changes needed)
- Template pasted into TRMNL dashboard (not served from URL)
- Pure CSS layout (flexbox), no JavaScript — e-ink displays don't execute JS
- 27th Ave removed for space — 4 ramps displayed (3rd Ave, Flagler, Crawford, Beachway)
- Footer and title_bar removed to maximize space for ramp status display

---

### Phase 7 — Ask, voice, and widget push ✅ Complete (October 1, 2026)

**Delivered (2026-09-27 → 10-01, builds 34–42):**
- `POST /api/v2/chat` — a model over deterministic engine tools (`resolve_ramp`, `ramp_outlook_at`, `city_now`, `city_outlook_at`, `weekend_outlook`) relaying engine copy verbatim; copy guard; server-built `sources`; `predict.Service.OutlookAt` / `CityOutlookAt` replays; dedicated `CHAT_API_KEY`
- Quick path: the common question shapes answered from engine copy with no model; `voice: true` → faster model; `spoken` form on every reply
- Web: Ask bar in the board's voice (kicker · headline · detail · only rows with news), Web Speech mic, App Store links + Smart App Banner
- iOS: inline Ask section, Speech-framework mic, four Siri App Shortcuts (free-form, city, ramp-by-name, best day; clarifying exchanges inside the shortcut; remembered city), widget Ask mic button (`beachinfo://ask?listen=1`), `WidgetRefreshPlan`, iOS 26 widget push registration
- tvOS: Ask pull surface with suggested questions and remote dictation
- Server: `api/internal/widgetpush` (APNs client + coalescing notifier) fed by the ingester's status-change hook; migration 014
- Jev (TypeSafe) router spike behind `JEV_MODE`, evaluated and left off (`docs/JEV-SPIKE.md`)

**Key decisions:**
- Ask is not a chat: one ask bar, the latest answer only, follow-ups keep context server-side
- City questions are the design center; the ramp-by-name path exists but is secondary
- Siri phrases are a bonus, not the promise — Siri's matcher is a coin flip; the widget mic deep link is the reliable voice path
- Action Button / Control Center controls deliberately deferred

---

## 19. v1 Milestone — All Platforms Shippable (March 11, 2026)

All six implementation phases are complete. Every platform has reached a shippable baseline:

| Platform | Status | What's Live |
|----------|--------|-------------|
| **Go API** | ✅ Production | v1 + v2 endpoints, GIS ingester, NOAA tides/temp, NWS weather — running on DigitalOcean App Platform |
| **Website** | ✅ Production | Responsive dashboard with ramp grid, server verdict + per-ramp outlook, weekend outlook, surf line, tide chart, weather, multi-cam, PWA |
| **iOS** | ✅ Released (App Store; 1.2 live 2026-09-02) | Public build is 1.2 (28) — the parity design: "Volusia Beach Info" wordmark, server verdict, weekend outlook, surf line, multi-cam, widgets with Pin to widget. (1.0 (18) went live 2026-09-01; the 1.2 update cleared review overnight.) |
| **watchOS** | ✅ Buildable | Glance-first ramp status with NSB default and all-cities drill-down (out of scope for 1.0 — excluded from the iOS archive) |
| **tvOS** | ✅ Released (App Store 2026-09-01) | Public build is 1.2 (28) — the video-first board (Aug 2026): panorama never covered, verdict + surf + weekend ledger below, pull surfaces for outlook and ramp detail, sun-following sky. 1.3 (30) on TestFlight adds sunrise/sunset header + verdict tide wave |
| **TRMNL OG** | ✅ Live | Monochrome e-ink template: 4 NSB ramps, tide bar, water temp, local clock |
| **TRMNL X** | ✅ Live (June 2026) | Grayscale dashboard: 5 NSB ramps with since-times, SVG tide curve, weather + forecast, activity feed — via `/api/v2/trmnl` aggregate endpoint |

**Known loose ends (not blocking v1):**
- Historical analytics dashboard (ramp open/close pattern visualization)
- iOS: push notifications, Live Activities, settings screen, SwiftData caching
- watchOS: complications, background refresh
- PWA offline page
- Apple apps RELEASED on the App Store 2026-09-01 — iOS 1.0 (18) and tvOS 1.2 (28),
  first public release for the record; iOS 1.2 (28) followed 2026-09-02 — both platforms on one consolidated App Store
  Connect record (Apple ID 6761724123, bundle ID `com.donwb.BeachRampTV`);
  https://apps.apple.com/us/app/volusia-beach-info/id6761724123 — `make flight`
  handles archive + upload

**What's next:** Submit tvOS 1.3 (30) — gallery recaptured 2026-09-09, listing copy in docs/APP-STORE-LISTING.md; iterate on TRMNL template after live testing.

---

*This document tracks the Volusia Beach Info rebuild from requirements through implementation. All phases are complete as of v1.*
