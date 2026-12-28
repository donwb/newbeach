#!/bin/bash
# Continuously restreams every camera in the roster from YouTube to the relay
# droplet, which serves stable HLS URLs to all platforms.
#
# Why this exists: YouTube's googlevideo HLS URLs became IP-locked and
# client-checked (Aug 2026), so the old model — resolve a URL at home and hand
# it to viewers — silently broke: manifests load but every segment fetch 403s,
# giving players a black screen. Now this host (residential IP) downloads the
# video itself and re-publishes it over RTMP to MediaMTX on the relay, which
# serves it at a STABLE per-camera URL:
#
#     https://<relay>/<camera-id>/index.m3u8
#
# Pipeline per camera: yt-dlp (mweb player client — its HLS URLs sustain where
# the default web client's get cut off after the DVR window) -> ffmpeg remux
# (-c copy, no transcode) -> RTMP publish. A watchdog restarts a camera's
# pipeline if ffmpeg's progress file stops advancing (YouTube cut the session),
# and the whole roster is refreshed + restarted every ROSTER_REFRESH seconds.
#
# The roster comes from GET /api/v2/admin/cameras, so adding/removing a camera
# is a database change, never an edit to this script. A camera whose stream is
# offline (e.g. Ormond Beach) retries with exponential backoff, RETRY_SECS
# doubling up to RETRY_MAX — resolving a dead video every 2 minutes is exactly
# the anonymous-automation pattern that got the home IP bot-checked. A pipeline
# that was streaming and dropped (the common YouTube session cut) recovers at
# a flat RETRY_STREAMED — kept short because every second of it is viewer-
# visible downtime, and a host that just streamed for minutes is not the
# bot-check-drawing pattern that dead-video polling is.
#
# Stutter cutoff (2026-12-28): a county encoder that feeds YouTube in bursts
# (nsb that day: 16-40s gaps, ~30-45% of real time delivered) plays as a
# picture that runs a few seconds and freezes, on every client. A still is
# better (Don), so a pipeline that passes along less than STUTTER_MIN_PCT of
# real time over STUTTER_WINDOW is taken off air and retried on a backoff
# (STUTTER_RETRY doubling to RETRY_MAX) -- no extra YouTube traffic, the
# measure is ffmpeg's own out_time. Healthy feeds run 99-103%. While a cam is
# held, $LOG_DIR/<id>.held exists so the watchdog doesn't count it as an
# outage. Raising the relay/stall timeouts to ride the gaps out instead keeps
# the jerky stream on air -- that was considered and rejected.
#
# Logs: one $LOG_DIR/<id>.log per camera (yt-dlp + both ffmpegs' stderr, plus
# this script's lifecycle lines). yt-dlp's internal downloader ffmpeg is run
# at -loglevel warning -nostats — its default chatter (every HLS manifest
# fetch with its 1.5 KB googlevideo URL, plus a frame= line every half second)
# was ~99% of the volume and put 2 GB per camera on disk in a month. As a
# backstop, a log past LOG_MAX_MB is truncated, its last LOG_MAX_MB kept in
# <id>.log.1 (one generation); truncating in place is safe because every writer opened
# the file with >> (O_APPEND), so they carry on at the new end.
#
# Requires: yt-dlp, ffmpeg, jq, curl   (brew install yt-dlp ffmpeg jq)
#
# Config via environment or ~/.cam-restreamer.env:
#   API_BASE        beach API base URL
#   API_KEY         admin API key (roster fetch)
#   RELAY_HOST      relay droplet host/IP (RTMP ingest)
#   RELAY_PUB_PASS  MediaMTX publisher password
#   YTDLP_COOKIES   optional path to a Netscape cookies.txt exported from a
#                   browser signed into YouTube. Needed since Aug 2026:
#                   YouTube bot-checks anonymous yt-dlp resolves ("Sign in to
#                   confirm you're not a bot"), so without cookies a dropped
#                   pipeline can never re-resolve its stream.
#   QUIET_HOURS     local-time window with no live video, "START-END" in whole
#                   hours (default 22-6; empty = stream around the clock).
#                   Every pipeline stops and nothing touches YouTube; the
#                   relay goes dark, the API's health poller marks the cams
#                   offline, and clients fall back to the still (`still_url`).
#                   Why: 2026-11-20 YouTube refused media to the home IP for
#                   days. Eight fewer hours of five round-the-clock pulls is
#                   less of the pattern that got it blocked, and nobody needs
#                   live video of a dark beach at 3am.
#
# Runs under launchd: see scripts/com.donwb.cam-restreamer.plist

set -uo pipefail

ENV_FILE="$HOME/.cam-restreamer.env"
[ -f "$ENV_FILE" ] && . "$ENV_FILE"

API_BASE="${API_BASE:-https://beach.donwb.com}"
API_KEY="${API_KEY:?set API_KEY (admin api key)}"
RELAY_HOST="${RELAY_HOST:?set RELAY_HOST (relay droplet ip/host)}"
RELAY_PUB_PASS="${RELAY_PUB_PASS:?set RELAY_PUB_PASS (mediamtx publisher password)}"
YTDLP_COOKIES="${YTDLP_COOKIES:-}"
LOG_DIR="${LOG_DIR:-$HOME/Library/Logs/cam-restreamer}"
# Where the relay serves the streams it receives — the ground truth for
# whether a publish is actually reaching viewers (see the half-open check).
RELAY_HLS_BASE="${RELAY_HLS_BASE:-https://cams.donwb.com}"

STALL_SECS=45        # restart if ffmpeg goes quiet or its frame count freezes this long
                     # (above the 10–30s home→relay RTMP stalls it must ride out)
RETRY_STREAMED=30    # retry after a stream that was up and dropped
MIN_STREAMED_SECS=180 # a stream shorter than this that dies counts as a failure (backs off)
RETRY_SECS=120       # base delay for resolve-failure backoff + roster retries
RETRY_MAX=1800       # backoff cap for streams that fail to resolve at all
STUTTER_WINDOW="${STUTTER_WINDOW:-120}"    # seconds of delivery the stutter cutoff judges
STUTTER_MIN_PCT="${STUTTER_MIN_PCT:-70}"   # off air below this % of real time; 0 disables
STUTTER_RETRY=300    # first retry after a stutter cut (each retry airs ~2 min of it)
STUTTER_FRESH_SECS=600 # a run this long before stuttering starts the backoff over
ROSTER_REFRESH=21600 # full roster re-fetch + clean restart (6h)
RELAY_CHECK_TICKS=1  # relay liveness probe every N watchdog ticks (15s; our relay, never YouTube)
RELAY_DEAD_CHECKS=3  # consecutive probe misses before declaring half-open
LOG_MAX_MB=64        # copy-truncate a camera log past this size (keeps one .1)
QUIET_HOURS="${QUIET_HOURS-22-6}"  # no live video in this local window (see header)
QUIET_TICK=60        # how often the running loop checks for the window opening

mkdir -p "$LOG_DIR"

log() { echo "$(date '+%F %T') $*"; }

# Quiet window bounds (whole local hours). START == END, or an empty/garbled
# QUIET_HOURS, disables it.
QUIET_START="" QUIET_END=""
if [[ "$QUIET_HOURS" =~ ^([0-9]{1,2})-([0-9]{1,2})$ ]]; then
    QUIET_START=$(( 10#${BASH_REMATCH[1]} % 24 ))
    QUIET_END=$(( 10#${BASH_REMATCH[2]} % 24 ))
    [ "$QUIET_START" -eq "$QUIET_END" ] && QUIET_START="" QUIET_END=""
elif [ -n "$QUIET_HOURS" ]; then
    log "WARNING: QUIET_HOURS=$QUIET_HOURS isn't START-END hours, streaming around the clock"
fi

# True inside the quiet window (handles windows that wrap midnight).
in_quiet_hours() {
    [ -n "$QUIET_START" ] || return 1
    local h=$(( 10#$(date +%H) ))
    if [ "$QUIET_START" -lt "$QUIET_END" ]; then
        [ "$h" -ge "$QUIET_START" ] && [ "$h" -lt "$QUIET_END" ]
    else
        [ "$h" -ge "$QUIET_START" ] || [ "$h" -lt "$QUIET_END" ]
    fi
}

# Seconds from now until the quiet window closes (QUIET_END:00 local).
secs_until_quiet_end() {
    local h m sec now
    h=$(( 10#$(date +%H) )); m=$(( 10#$(date +%M) )); sec=$(( 10#$(date +%S) ))
    now=$(( h * 3600 + m * 60 + sec ))
    echo $(( (QUIET_END * 3600 - now + 86400) % 86400 ))
}

# Copy-truncate $1 once it passes LOG_MAX_MB. Runs from the camera's own
# stream_one, so no two rotations ever race on one file.
rotate_log() {
    local f="$1" size
    [ -f "$f" ] || return 0
    size=$(stat -f %z "$f" 2>/dev/null) || return 0
    [ "$size" -gt $(( LOG_MAX_MB * 1024 * 1024 )) ] || return 0
    # tail, not cp: the kept generation is itself capped at LOG_MAX_MB, so
    # disk per camera is bounded at 2x the cap however large the log got.
    tail -c $(( LOG_MAX_MB * 1024 * 1024 )) "$f" > "$f.1" && : > "$f"
    log "log rotated at ${size} bytes (last ${LOG_MAX_MB} MB kept in $(basename "$f").1)" >> "$f"
}

# Optional YouTube cookies for yt-dlp (empty array when unset). Expanded with
# the ${arr[@]+...} idiom so set -u survives an empty array on bash 3.2.
COOKIE_ARGS=()
if [ -n "$YTDLP_COOKIES" ]; then
    if [ -r "$YTDLP_COOKIES" ]; then
        COOKIE_ARGS=(--cookies "$YTDLP_COOKIES")
    else
        log "WARNING: YTDLP_COOKIES=$YTDLP_COOKIES not readable, resolving without cookies"
    fi
fi

# Kill one camera's whole pipeline: the remux ffmpeg, yt-dlp, and yt-dlp's
# internal downloader ffmpeg (its cmdline contains the googlevideo URL with
# the video id, which plain child-killing misses once orphaned).
kill_pipeline() {
    local id="$1" vid="$2" pid="$3"
    kill -TERM "$pid" 2>/dev/null
    pkill -TERM -f "watch\?v=$vid" 2>/dev/null
    pkill -TERM -f "/id/$vid" 2>/dev/null
    sleep 2
    kill -KILL "$pid" 2>/dev/null
    pkill -KILL -f "watch\?v=$vid" 2>/dev/null
    pkill -KILL -f "/id/$vid" 2>/dev/null
}

# Restream one camera forever. $1=camera id, $2=youtube watch URL
stream_one() {
    local id="$1" yt="$2"
    local vid="${yt##*v=}"
    local log_f="$LOG_DIR/$id.log"
    local prog="$LOG_DIR/$id.progress"
    local held="$LOG_DIR/$id.held"
    local delay=$(( RETRY_SECS / 2 ))  # doubled before first use

    while true; do
        rotate_log "$log_f"
        log "[$id] starting pipeline ($yt)" >> "$log_f"
        local started
        started=$(date +%s)
        rm -f "$prog"
        # -4: YouTube bot-walls live-stream resolves from this connection's
        # IPv6 egress (2026-09-04: every player client walled, PO tokens and
        # cookies-free fixes exhausted) while IPv4 resolves clean. VODs are
        # unaffected, so test against a live stream before removing this.
        # --downloader-args: quiet yt-dlp's internal ffmpeg (see Logs above);
        # errors still surface, "Opening ..." and frame= chatter does not.
        yt-dlp -4 --no-warnings --no-part \
            --extractor-args "youtube:player_client=mweb" \
            --downloader-args "ffmpeg_i:-loglevel warning -nostats" \
            ${COOKIE_ARGS[@]+"${COOKIE_ARGS[@]}"} \
            -f "best[protocol^=m3u8]" -o - "$yt" 2>> "$log_f" \
            | ffmpeg -hide_banner -loglevel error -nostdin \
                -i pipe:0 -c copy -f flv -progress "$prog" \
                "rtmp://$RELAY_HOST:1935/$id?user=publisher&pass=$RELAY_PUB_PASS" \
                >> "$log_f" 2>&1 &
        local pid=$!

        # Watchdog: ffmpeg rewrites $prog every ~1s while data flows. That
        # alone is not enough — a network event can leave the RTMP publish
        # half-open (2026-08-19: a sunset router blip orphaned every publish;
        # the droplet timed the sessions out while the Studio-side pipelines
        # kept "streaming" into the void for 45+ minutes with the progress
        # file happily advancing). RTMP publish is write-only with no
        # app-level ack, so nothing local ever errors. The relay's HLS
        # manifest is the ground truth (hlsAlwaysRemux: 200 ⟺ publisher
        # present): if it goes missing RELAY_DEAD_CHECKS probes in a row
        # while the local pipeline looks healthy, the publish is dead in a
        # way only the relay can see — restart the pipeline.
        # Two stall signals. The progress file going stale catches a hung
        # ffmpeg; a frozen frame count catches the commoner case — the input
        # stops but ffmpeg keeps rewriting progress with the same frame=
        # (2026-10-08: nsb sat at one frame number with a seconds-old file
        # until the relay probe caught it minutes later).
        local ticks=0 relay_misses=0 last_frame="" frame_at
        # Stutter cutoff state: (wall clock, out_time_us) samples spanning the
        # last STUTTER_WINDOW. The first sample lands a tick after startup, so
        # the DVR backlog yt-dlp delivers in its opening burst is not counted.
        local stuttered=0 st_t=() st_o=()
        frame_at=$(date +%s)
        while kill -0 "$pid" 2>/dev/null; do
            sleep 15
            rotate_log "$log_f"
            if [ -f "$prog" ]; then
                local now age frame frozen
                now=$(date +%s)
                age=$(( now - $(stat -f %m "$prog") ))
                frame=$(tail -n 40 "$prog" | sed -n 's/^frame=//p' | tail -1)
                if [ -n "$frame" ] && [ "$frame" != "$last_frame" ]; then
                    last_frame="$frame"
                    frame_at=$now
                fi
                frozen=$(( now - frame_at ))
                if [ "$age" -gt "$STALL_SECS" ]; then
                    log "[$id] stalled (${age}s without progress), restarting" >> "$log_f"
                    break
                fi
                if [ -n "$last_frame" ] && [ "$frozen" -gt "$STALL_SECS" ]; then
                    log "[$id] stalled (frame count frozen ${frozen}s), restarting" >> "$log_f"
                    break
                fi
                local out
                out=$(tail -n 40 "$prog" | sed -n 's/^out_time_us=//p' | tail -1)
                case "$out" in ''|*[!0-9]*) out="" ;; esac
                if [ "$STUTTER_MIN_PCT" -gt 0 ] && [ -n "$out" ]; then
                    local n=${#st_t[@]}
                    # Timestamps went backwards (stream discontinuity): start over.
                    if [ "$n" -gt 0 ] && [ "$out" -lt "${st_o[$(( n - 1 ))]}" ]; then
                        st_t=() st_o=()
                    fi
                    st_t+=("$now"); st_o+=("$out")
                    # Keep one sample at or past the window's far edge.
                    while [ "${#st_t[@]}" -gt 2 ] && [ $(( now - st_t[1] )) -ge "$STUTTER_WINDOW" ]; do
                        st_t=("${st_t[@]:1}"); st_o=("${st_o[@]:1}")
                    done
                    local span=$(( now - st_t[0] ))
                    if [ "$span" -ge "$STUTTER_WINDOW" ]; then
                        local pct=$(( (out - st_o[0]) / (span * 10000) ))
                        if [ "$pct" -lt "$STUTTER_MIN_PCT" ]; then
                            log "[$id] upstream stuttering (${pct}% of real time over ${span}s), taking off air" >> "$log_f"
                            stuttered=1
                            touch "$held"
                            break
                        fi
                        # A full steady window: no longer held.
                        rm -f "$held"
                    fi
                fi
            fi
            ticks=$(( ticks + 1 ))
            if [ $(( ticks % RELAY_CHECK_TICKS )) -eq 0 ] && [ -s "$prog" ]; then
                if curl -sfL --max-time 8 "$RELAY_HLS_BASE/$id/index.m3u8" 2>/dev/null \
                        | head -c 16 | grep -q '#EXTM3U'; then
                    relay_misses=0
                else
                    relay_misses=$(( relay_misses + 1 ))
                    if [ "$relay_misses" -ge "$RELAY_DEAD_CHECKS" ]; then
                        log "[$id] relay stopped serving the stream (${relay_misses} probes) while the local pipeline looked healthy — half-open publish, restarting" >> "$log_f"
                        break
                    fi
                fi
            fi
        done
        # Reap every stage before waiting, however the loop ended. $pid is the
        # remux ffmpeg, but bash's `wait` blocks until the whole pipeline job
        # exits — and when the relay drops the publish, ffmpeg dies while
        # yt-dlp's downloader sits retrying a failing googlevideo edge without
        # ever writing, so it never takes the SIGPIPE that would end it.
        # 2026-10-08: nsb and ormond-beach hung here for hours, dark, with no
        # retry and nothing logged.
        kill_pipeline "$id" "$vid" "$pid"
        wait "$pid" 2>/dev/null

        # ffmpeg CREATES $prog at startup but only WRITES to it once data
        # moves, so the streamed-vs-never-streamed test must be -s (non-empty),
        # not -f: with -f a dead camera looks "streamed" on every attempt and
        # the exponential backoff never engages (this is how ormond-beach spent
        # days re-resolving every 2 minutes). Streamed-then-dropped gets a flat
        # fast retry; never-streamed doubles its delay up to RETRY_MAX.
        # "Streamed" also needs MIN_STREAMED_SECS of runtime: a county feed
        # frozen upstream connects, sends a frame or two, then stalls, and
        # with the flat retry that re-resolved it with YouTube every ~90s
        # (Ormond-By-The-Sea, 2026-11-23; also its online/offline flapping).
        # A stutter cut backs off too, from STUTTER_RETRY: the feed was up,
        # so the flat fast retry would put it straight back on air, jerky,
        # every couple of minutes. A run that was steady for a good while
        # first starts that backoff over rather than inheriting an old delay.
        local ran=$(( $(date +%s) - started ))
        if [ "$stuttered" -eq 1 ]; then
            if [ "$ran" -ge "$STUTTER_FRESH_SECS" ] || [ "$delay" -lt "$STUTTER_RETRY" ]; then
                delay="$STUTTER_RETRY"
            else
                delay=$(( delay * 2 ))
                [ "$delay" -gt "$RETRY_MAX" ] && delay="$RETRY_MAX"
            fi
        elif [ -s "$prog" ] && [ "$ran" -ge "$MIN_STREAMED_SECS" ]; then
            delay="$RETRY_STREAMED"
        else
            delay=$(( delay * 2 ))
            [ "$delay" -gt "$RETRY_MAX" ] && delay="$RETRY_MAX"
        fi
        log "[$id] pipeline down, retrying in ${delay}s" >> "$log_f"
        sleep "$delay"
    done
}

[ -n "$QUIET_START" ] && log "quiet hours ${QUIET_START}:00-${QUIET_END}:00 local (no live video; clients show stills)"
log "fetching roster from $API_BASE"
while true; do
    if in_quiet_hours; then
        wake=$(secs_until_quiet_end)
        log "quiet hours: all pipelines stopped, resuming in ${wake}s"
        sleep "$wake"
        continue
    fi

    ROSTER=$(curl -sf -H "X-Api-Key: $API_KEY" "$API_BASE/api/v2/admin/cameras") || {
        log "ERROR: roster fetch failed, retrying in ${RETRY_SECS}s"
        sleep "$RETRY_SECS"
        continue
    }

    PIDS=()
    VIDS=()
    while IFS=$'\t' read -r ID YT; do
        [ -z "$ID" ] && continue
        stream_one "$ID" "$YT" &
        PIDS+=($!)
        VIDS+=("${YT##*v=}")
        log "spawned restreamer for $ID"
    done < <(echo "$ROSTER" | jq -r '.cameras[] | [.id, .youtube_url] | @tsv')

    if [ "${#PIDS[@]}" -eq 0 ]; then
        log "ERROR: roster empty, retrying in ${RETRY_SECS}s"
        sleep "$RETRY_SECS"
        continue
    fi

    # Let everything run, then do a clean restart to pick up roster changes —
    # or stop early when the quiet window opens (the loop top sleeps it out).
    elapsed=0 reason="roster refresh"
    while [ "$elapsed" -lt "$ROSTER_REFRESH" ]; do
        sleep "$QUIET_TICK"
        elapsed=$(( elapsed + QUIET_TICK ))
        if in_quiet_hours; then reason="quiet hours"; break; fi
    done
    log "$reason: stopping all pipelines"
    for i in "${!PIDS[@]}"; do
        kill -TERM "${PIDS[$i]}" 2>/dev/null
        pkill -TERM -f "watch\?v=${VIDS[$i]}" 2>/dev/null
        pkill -TERM -f "/id/${VIDS[$i]}" 2>/dev/null
    done
    sleep 3
    for i in "${!PIDS[@]}"; do
        kill -KILL "${PIDS[$i]}" 2>/dev/null
        pkill -KILL -f "watch\?v=${VIDS[$i]}" 2>/dev/null
        pkill -KILL -f "/id/${VIDS[$i]}" 2>/dev/null
    done
done
