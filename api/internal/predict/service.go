package predict

import (
	"context"
	"fmt"
	"log/slog"
	"sync"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
	"golang.org/x/sync/singleflight"

	"github.com/donwb/beach/api/internal/database"
	"github.com/donwb/beach/api/internal/models"
	"github.com/donwb/beach/api/internal/noaa"
	"github.com/donwb/beach/api/internal/nwsfc"
	"github.com/donwb/beach/api/internal/weather"
)

// outlookTTL is how long a computed outlook is served before recomputing.
// Inputs move slowly (ramp statuses every minute, tides deterministically),
// so ten minutes keeps the endpoint effectively free.
const outlookTTL = 10 * time.Minute

// Service computes and caches the outlook on demand.
type Service struct {
	pool    *pgxpool.Pool
	noaa    *noaa.Client
	station string // NDBC buoy for serve-time sea state; empty = tide-only

	// Surf report inputs (nil/empty = no surf line). surfStation is
	// deliberately separate from station: PREDICT_WAVES_ENABLED gates the
	// tide model's wave conditioning, SURF_REPORT_ENABLED gates the copy,
	// and killing one must not kill the other.
	weather     *weather.Client
	surfStation string
	// Optional private history sink. Set once at startup. Never receives user data.
	RecordSurf func(SurfIssue)
	// Optional NWS grids for the regional surface estimate. Set only at startup.
	SurfaceGrid *nwsfc.Client

	// noPersistence is the PREDICT_PERSISTENCE_ENABLED=false kill switch:
	// the prior is neither loaded nor applied, and the learned params are
	// left alone.
	noPersistence bool

	// levelStations are the CO-OPS gauges whose recent residuals feed the
	// water-level anomaly; empty serves on predicted heights
	// (PREDICT_WATER_LEVEL_ENABLED=false).
	levelStations []string

	mu       sync.Mutex
	cached   *Outlook
	cachedAt time.Time
	group    singleflight.Group

	// ramps is the roster read by the "at" path (see at.go), cached for
	// rampsTTL under the same mutex.
	ramps   []models.RampStatusWithSince
	rampsAt time.Time
}

// NewService creates an outlook Service. ndbcStation names the buoy whose
// latest wave_observations row conditions the risk calls; pass "" to serve
// tide-only (the PREDICT_WAVES_ENABLED kill switch).
func NewService(pool *pgxpool.Pool, noaaClient *noaa.Client, ndbcStation string) *Service {
	return &Service{pool: pool, noaa: noaaClient, station: ndbcStation}
}

// DisablePersistence serves memoryless risk calls (no "did it close
// yesterday?" prior) without touching training.
func (s *Service) DisablePersistence() {
	s.noPersistence = true
}

// loadPriorDay reads yesterday's status events for every ramp and derives
// each ramp's PriorDay. Best-effort: the outlook must never fail because
// the history read did, so any error logs and returns nil (memoryless).
func loadPriorDay(ctx context.Context, pool *pgxpool.Pool, now time.Time, preds []models.TidePrediction, params Params, label string) map[string]PriorDay {
	prior, _ := loadPriorWithHistory(ctx, pool, now, preds, params, label)
	return prior
}

func loadPriorWithHistory(ctx context.Context, pool *pgxpool.Pool, now time.Time, preds []models.TidePrediction, params Params, label string) (map[string]PriorDay, map[string][]models.StatusEvent) {
	et := now.In(eastern)
	since := time.Date(et.Year(), et.Month(), et.Day(), 0, 0, 0, 0, eastern).AddDate(0, 0, -1)
	events, err := database.GetAllRampStatusEventsSince(ctx, pool, since)
	if err != nil {
		slog.Warn(label+": reading yesterday's history, serving memoryless", "err", err)
		return nil, nil
	}
	var excludedDays map[string]bool
	if raw, err := database.GetSetting(ctx, pool, ExcludedDaysKey); err != nil {
		slog.Warn(label+": reading excluded days, ignoring", "err", err)
	} else {
		excludedDays = ParseExcludedDays(raw)
	}
	return priorDayFacts(now, events, preds, params.hardOpen(), excludedDays), events
}

// EnableWaterLevel turns on the water-level anomaly, read from the given
// CO-OPS gauges.
func (s *Service) EnableWaterLevel(stations []string) {
	s.levelStations = stations
}

// loadRecentLevels fetches the recent gauge residuals. Best-effort: the
// outlook must never fail because NOAA's gauges did, and nil is read as
// normal water (predicted heights).
func loadRecentLevels(ctx context.Context, client *noaa.Client, stations []string, label string) []models.WaterLevelSample {
	if len(stations) == 0 {
		return nil
	}
	levels, err := client.RecentWaterLevels(ctx, stations)
	if err != nil {
		slog.Warn(label+": water levels unavailable, assuming normal water", "err", err)
		return nil
	}
	return levels
}

// SetWeatherClient hands the service the NWS client used for surf-report
// wind and the Surf Zone Forecast. Additive so either feature wanting it
// can land first.
func (s *Service) SetWeatherClient(w *weather.Client) {
	s.weather = w
}

// EnableSurfReport turns on the surf line, reading sea state from the given
// buoy's wave_observations rows.
func (s *Service) EnableSurfReport(ndbcStation string) {
	s.surfStation = ndbcStation
}

// Get returns the current outlook, recomputing at most every outlookTTL.
func (s *Service) Get(ctx context.Context) (*Outlook, error) {
	s.mu.Lock()
	if s.cached != nil && time.Since(s.cachedAt) < outlookTTL {
		out := s.cached
		s.mu.Unlock()
		return out, nil
	}
	s.mu.Unlock()

	v, err, _ := s.group.Do("outlook", func() (interface{}, error) {
		out, err := s.build(ctx)
		if err != nil {
			return nil, err
		}
		s.mu.Lock()
		s.cached = out
		s.cachedAt = time.Now()
		s.mu.Unlock()
		return out, nil
	})
	if err != nil {
		// Serve a stale outlook over an error if one exists.
		s.mu.Lock()
		defer s.mu.Unlock()
		if s.cached != nil {
			slog.Warn("serving stale outlook", "err", err)
			return s.cached, nil
		}
		return nil, err
	}
	return v.(*Outlook), nil
}

// build assembles the outlook's inputs and computes it.
func (s *Service) build(ctx context.Context) (*Outlook, error) {
	now := time.Now()

	// Start the optional grids alongside the other upstream reads. Only a
	// fresh, non-flat report waits for them. Early exits cancel the request.
	var gridReady chan *nwsfc.SurfaceInputs
	if s.surfStation != "" && s.SurfaceGrid != nil {
		fetchCtx, cancel := context.WithCancel(ctx)
		defer cancel()
		gridReady = make(chan *nwsfc.SurfaceInputs, 1)
		go func() { gridReady <- s.SurfaceGrid.Surface(fetchCtx, now) }()
	}

	ramps, err := database.GetRampsWithStatusSince(ctx, s.pool, "", "")
	if err != nil {
		return nil, fmt.Errorf("loading ramps: %w", err)
	}

	params, err := LoadParams(ctx, s.pool, s.noaa.TideStation(), "outlook")
	if err != nil {
		return nil, err
	}

	// Yesterday through +2 days: enough behind for a closure-time height,
	// enough ahead for tomorrow's peaks.
	preds, err := s.noaa.FetchTidePredictionsRange(ctx, now.AddDate(0, 0, -1), now.AddDate(0, 0, 2))
	if err != nil {
		return nil, fmt.Errorf("fetching tide predictions: %w", err)
	}

	// Latest sea state, best-effort: the outlook must never fail because the
	// buoy or its table is unavailable — BuildOutlook treats nil (and stale
	// observations) as tide-only. The surf report reads the same row, so the
	// fetch happens when either consumer wants it — but the tide model only
	// ever sees it through its own station gate.
	var wave *models.WaveSample
	if s.station != "" || s.surfStation != "" {
		station := s.station
		if station == "" {
			station = s.surfStation
		}
		wave, err = database.GetLatestWaveObservation(ctx, s.pool, station)
		if err != nil {
			slog.Warn("outlook: reading latest wave observation", "err", err)
			wave = nil
		}
	}

	modelWave := wave
	if s.station == "" {
		modelWave = nil // PREDICT_WAVES_ENABLED=false: tide-only risk calls
	}

	levels := loadRecentLevels(ctx, s.noaa, s.levelStations, "outlook")

	// Yesterday is labeled on the water that arrived, the same effective
	// heights the params were trained on.
	var prior map[string]PriorDay
	var events map[string][]models.StatusEvent
	if !s.noPersistence {
		water, _ := params.withSurge(preds, levels, now)
		prior, events = loadPriorWithHistory(ctx, s.pool, now, water, params, "outlook")
	}

	out := BuildOutlook(now, ramps, params, preds, modelWave, levels, prior)

	// The surf line rides on top — best-effort, never fails the outlook.
	var cond *weather.Conditions
	if s.surfStation != "" {
		var srf *weather.SurfZone
		if s.weather != nil {
			if cond, err = s.weather.GetCurrentConditions(ctx); err != nil {
				slog.Warn("outlook: surf report conditions unavailable", "err", err)
				cond = nil
			}
			if srf, err = s.weather.GetSurfZone(ctx); err != nil {
				slog.Warn("outlook: surf zone forecast unavailable", "err", err)
				srf = nil
			}
		}
		baseline := BuildSurfReport(now, wave, cond, srf)
		out.SurfReport = baseline
		var grid *nwsfc.SurfaceInputs
		if baseline != nil && baseline.HeightLabel != "" && gridReady != nil {
			grid = <-gridReady
			out.SurfReport = applySurface(now, baseline, grid)
		}
		if s.RecordSurf != nil {
			issue := SurfIssue{IssuedAt: time.Now(), Station: s.surfStation, Report: out.SurfReport}
			if out.SurfReport != baseline {
				issue.Inputs.Baseline = baseline
				issue.Inputs.SurfaceGrid = grid
			}
			issue.Inputs.Tide = out.Tide
			issue.Inputs.ForecastAt = now
			if out.SurfReport != nil && out.SurfReport.ObservedAt != nil {
				issue.Inputs.Wave = wave
			}
			if cond != nil {
				issue.Inputs.WindAt, issue.Inputs.WindRetrieved = cond.ObservedAt, &cond.RetrievedAt
				issue.Inputs.WindDeg, issue.Inputs.WindMph = cond.WindDirDeg, cond.WindSpeedMph
			}
			if srf != nil {
				issue.Inputs.ZoneIssued = &srf.IssuedAt
				issue.Inputs.ZoneHeight = srf.SurfHeight
			}
			s.RecordSurf(issue)
		}
	}

	addBoardAsides(&out, ramps, events, cond)
	return &out, nil
}
