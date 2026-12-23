# Volusia Beach Info

Real-time beach access ramp status, tide data, and weather for Volusia County, Florida — across six platforms from a single codebase.

**Live:** [https://beach.donwb.com](https://beach.donwb.com)

## What It Does

Volusia County operates ~30 vehicle beach access ramps that open and close throughout the day based on tides, weather, capacity, and turtle nesting. This app polls the county GIS system every 60 seconds and serves that data alongside NOAA tide predictions, water temperature, and NWS weather — so you can check conditions before you load up the truck.

### Reading the board

- Horizon puts the selected city’s driving status under the camera. The count on the right includes every ramp in that city, even when a filter hides some. For example, four open ramps and one permit-only ramp show **4/5**.
- Overnight closures show **0/5** for a five-ramp city. A stale feed shows **—/5** because the current open count is unknown.
- The web board checks the oldest ramp observation and the last clean county poll. After 150 seconds it shows the last known status. A successful request to the website alone cannot refresh that timestamp.
- Salty is the local voice for surf and beach commentary. The board keeps closure times, risk and warnings separate from the jokes. The same condition gets the same line across refreshes within each Eastern daypart.
- The wind arrow points where the air travels, with north up. An east wind moves west, so the board reads **Wind to W**. Open [Wind](https://beach.donwb.com/wind) for both directions. Reduce Motion keeps the arrow still. Calm and variable winds have no directional arrow.
- Shoulder-high covers 4.5 ft up to but excluding 5.5 ft. The current surf line uses buoy height. Outlook cards use a forecast maximum. They can differ on the same day.
- Horizon is live on the web and in internal TestFlight 1.4.1 (61) on iPhone, iPad and Apple TV. The iPhone and iPad widgets use their own 30-minute stale threshold.
- On Apple TV, press Left or Right to change cameras and Select to see the camera list. Press Down to browse ramps. The camera stays wide when you change cities.

## Platforms

| Platform | Tech | What You See |
|----------|------|--------------|
| **Website** | Vanilla JS + Tailwind | Responsive dashboard with ramp grid, tide chart, weather, webcam, dark mode |
| **iOS / iPad** | SwiftUI | Universal app with adaptive layout, city/status filtering, pull-to-refresh |
| **Apple Watch** | SwiftUI | Glance-first ramp status — check your wrist before heading out |
| **Apple TV** | SwiftUI | Ambient dashboard for the beach house — leave it on all day |
| **TRMNL** | Liquid template | Monochrome e-ink display (4 NSB ramps + tide + temp) |
| **Tidbyt** | Pixlet | Legacy IoT pixel display — retired August 2026 |

## Architecture

```
Volusia County GIS ──poll 60s──▶ Go Service ◀── NOAA Tides
                                    │          ◀── NWS Weather
                                    │
                                    ├── PostgreSQL (ramp_status + history)
                                    │
                                    ▼
                          REST API (v1 + v2)
                     ╱    │    │     │      ╲
                   Web   iOS  Watch  TV    TRMNL
```

One Go binary does everything: HTTP API, data ingestion, and static file serving. The Apple apps share a Swift package (`BeachStatus`) for models, networking, and utilities — no duplicated code across iOS, watchOS, and tvOS. The TRMNL e-ink display polls the v2 API directly. The v1 endpoints served the Tidbyt device until its retirement in August 2026 and remain live.

## Repository Structure

```
api/          Go API + data ingester (Echo v4, pgx, NOAA/NWS clients)
web/          Website (vanilla HTML/JS + Tailwind CSS, served by the API)
apple/        Xcode workspace — iOS, watchOS, tvOS targets + shared Swift package
trmnl/        TRMNL e-ink display template
```

## Local Development

```bash
# Prerequisites: Go 1.24+, PostgreSQL, Make

cp api/.env.example api/.env    # fill in DATABASE_URL
cd api && make dev               # starts with hot reload (Air)
```

The API serves the website at `localhost:8080` and starts polling GIS data immediately.

## Deployment

Hosted on DigitalOcean App Platform. Push to `main` triggers CI (lint, test, build) then auto-deploys via the app spec in `.do/app.yaml`. Migrations run at startup — no separate migration step.

## Data Sources

- **Ramp status:** Volusia County ArcGIS MapServer (one snapshot of all vehicle ramps every minute)
- **Tides:** NOAA Tides & Currents API — Station 8721120 (Daytona Beach Shores, oceanside)
- **Water temp:** NOAA station 8720218 (Mayport, near Jacksonville). 8721604 (Trident Pier, Canaveral) was averaged in until 2026-12-14; its temperature sensor has reported nothing since at least 2026-11-01
- **Weather:** NWS api.weather.gov — current conditions + 6-period forecast

## API

v1 endpoints are legacy (they served the Tidbyt device, retired August 2026) but remain live:

| Endpoint | Purpose |
|----------|---------|
| `GET /rampstatus` | All ramps (legacy format) |
| `GET /tides` | Tide + water temp (legacy format) |

v2 endpoints power the website, Apple apps, and TRMNL display:

| Endpoint | Purpose |
|----------|---------|
| `GET /api/v2/ramps` | Ramps with filtering |
| `GET /api/v2/tides/chart` | Hourly tide curve + H/L markers |
| `GET /api/v2/weather` | Current conditions + forecast |
| `GET /api/v2/activity` | Recent status changes feed |
| `GET /api/v2/config` | Client configuration |
| `GET /api/v2/health` | Service health, latest polling attempt and last clean poll |
| `GET /api/v2/outlook` | Ramp forecasts, city verdicts with optional commentary and surf report |
| `GET /api/v2/outlook/weekend` | Six-day beach outlook when enabled |

## Built With

Go 1.24 · Echo v4 · pgx · PostgreSQL · SwiftUI · Swift Charts · Tailwind CSS · GitHub Actions · DigitalOcean App Platform

---

*Built for checking the ramps before you hitch up the boat.*
