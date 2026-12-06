package noaa

import (
	"context"
	"encoding/json"
	"fmt"
	"log/slog"
	"math"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"github.com/donwb/beach/api/internal/models"
)

const baseURL = "https://api.tidesandcurrents.noaa.gov/api/prod/datagetter"

// eastern is the IANA timezone for US Eastern, used to parse NOAA's
// "lst_ldt" timestamps regardless of the server's local timezone.
var eastern *time.Location

func init() {
	var err error
	eastern, err = time.LoadLocation("America/New_York")
	if err != nil {
		panic(fmt.Sprintf("failed to load America/New_York timezone: %v", err))
	}
}

// Client fetches tide predictions and water temperature from the NOAA
// Tides & Currents API.
type Client struct {
	httpClient     *http.Client
	tideStationID  string
	tempStationIDs []string
	predCache      predictionCache
	levels         levelsCache

	// display, when set, tags each extreme FetchTidePredictionsRange returns
	// with the matching extreme's time at the display station.
	display *Client
}

// WithDisplayTimes makes FetchTidePredictionsRange tag every extreme with
// the time the same extreme reaches display's station (DisplayTime). Pass the
// client the tide endpoints serve from, so the two share one cache.
func (c *Client) WithDisplayTimes(display *Client) {
	if display != nil && display.tideStationID != c.tideStationID {
		c.display = display
	}
}

// TideStation is the station ID this client's tide predictions come from.
func (c *Client) TideStation() string {
	return c.tideStationID
}

// NewClient creates a NOAA API client.
//   - tideStation is the NOAA station ID used for tide predictions (e.g. "8721120").
//   - tempStations is a slice of NOAA station IDs used for water temperature readings.
func NewClient(tideStation string, tempStations []string) *Client {
	return &Client{
		httpClient: &http.Client{
			Timeout: 15 * time.Second,
		},
		tideStationID:  tideStation,
		tempStationIDs: tempStations,
	}
}

// noaaPredictionResponse is the raw JSON shape returned by the NOAA predictions endpoint.
type noaaPredictionResponse struct {
	Predictions []struct {
		T    string `json:"t"`    // "2026-03-09 11:24"
		V    string `json:"v"`    // tide height in feet, e.g. "-0.123"
		Type string `json:"type"` // "H" or "L"
	} `json:"predictions"`
}

// noaaTempResponse is the raw JSON shape returned by the NOAA water_temperature endpoint.
type noaaTempResponse struct {
	Metadata struct {
		ID   string `json:"id"`
		Name string `json:"name"`
	} `json:"metadata"`
	Data []struct {
		V string `json:"v"` // temperature value as string
	} `json:"data"`
}

// FetchTidePredictions retrieves today's high/low tide predictions from the
// configured NOAA tide station.
func (c *Client) FetchTidePredictions(ctx context.Context) ([]models.TidePrediction, error) {
	today := time.Now().In(eastern)
	return c.FetchTidePredictionsRange(ctx, today, today)
}

// FetchTidePredictionsRange retrieves high/low tide predictions covering the
// Eastern calendar days from begin through end (inclusive). Results are
// served from the prediction cache when fresh.
func (c *Client) FetchTidePredictionsRange(ctx context.Context, begin, end time.Time) ([]models.TidePrediction, error) {
	noaaResp, err := c.fetchPredictionsCached(ctx, "hilo", begin, end)
	if err != nil {
		return nil, fmt.Errorf("fetching tide predictions from NOAA: %w", err)
	}
	preds := predictionsFromResponse(noaaResp)
	if c.display != nil {
		// A day of margin either side: an oceanside display station leads a
		// river gauge by ~an hour, so a model extreme just after midnight
		// matches one the day before.
		// Best-effort — without it, copy names the model's own times.
		shown, err := c.display.fetchPredictionsCached(ctx, "hilo", begin.AddDate(0, 0, -1), end.AddDate(0, 0, 1))
		if err != nil {
			slog.Warn("display tide predictions unavailable, naming model station times", "station", c.display.tideStationID, "err", err)
		} else {
			matchDisplayTimes(preds, predictionsFromResponse(shown))
		}
	}
	return preds, nil
}

// maxDisplayShift bounds how far apart the same extreme can land at the two
// stations. Extremes of one type are ~12h apart, so the nearest within 3h
// is unambiguous; the river-to-ocean lag (8721164 vs 8721120) is ~57 min.
const maxDisplayShift = 3 * time.Hour

// matchDisplayTimes sets each prediction's DisplayTime to the nearest
// display extreme of the same type within maxDisplayShift.
func matchDisplayTimes(preds, display []models.TidePrediction) {
	for i := range preds {
		var best *time.Time
		bestGap := maxDisplayShift + 1
		for j := range display {
			if display[j].Type != preds[i].Type {
				continue
			}
			gap := display[j].Time.Sub(preds[i].Time)
			if gap < 0 {
				gap = -gap
			}
			if gap <= maxDisplayShift && gap < bestGap {
				t := display[j].Time
				best, bestGap = &t, gap
			}
		}
		preds[i].DisplayTime = best
	}
}

// fetchPredictions performs the raw predictions request for the given
// interval ("hilo" or "h") and Eastern date range.
func (c *Client) fetchPredictions(ctx context.Context, interval string, begin, end time.Time) (noaaPredictionResponse, error) {
	params := url.Values{
		"product":    {"predictions"},
		"datum":      {"MLLW"},
		"time_zone":  {"lst_ldt"},
		"units":      {"english"},
		"format":     {"json"},
		"interval":   {interval},
		"station":    {c.tideStationID},
		"begin_date": {begin.In(eastern).Format("20060102")},
		"end_date":   {end.In(eastern).Format("20060102")},
	}

	reqURL := fmt.Sprintf("%s?%s", baseURL, params.Encode())

	var noaaResp noaaPredictionResponse

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, reqURL, nil)
	if err != nil {
		return noaaResp, fmt.Errorf("creating predictions request: %w", err)
	}

	resp, err := c.httpClient.Do(req)
	if err != nil {
		return noaaResp, fmt.Errorf("requesting predictions: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		return noaaResp, fmt.Errorf("NOAA predictions returned status %d", resp.StatusCode)
	}

	if err := json.NewDecoder(resp.Body).Decode(&noaaResp); err != nil {
		return noaaResp, fmt.Errorf("decoding predictions: %w", err)
	}

	return noaaResp, nil
}

// predictionsFromResponse maps the raw NOAA payload to domain predictions,
// skipping entries with unparseable times and carrying heights when present.
func predictionsFromResponse(noaaResp noaaPredictionResponse) []models.TidePrediction {
	predictions := make([]models.TidePrediction, 0, len(noaaResp.Predictions))
	for _, p := range noaaResp.Predictions {
		t, err := time.ParseInLocation("2006-01-02 15:04", p.T, eastern)
		if err != nil {
			slog.Warn("skipping unparseable tide prediction time", "raw", p.T, "err", err)
			continue
		}
		pred := models.TidePrediction{
			Time: t,
			Type: p.Type,
		}
		if h, err := strconv.ParseFloat(strings.TrimSpace(p.V), 64); err == nil {
			pred.Height = &h
		}
		predictions = append(predictions, pred)
	}

	return predictions
}

// FetchHourlyPredictions retrieves today's hourly tide height predictions from
// the configured NOAA tide station. These provide the granular data points
// needed to render a smooth tide chart curve.
func (c *Client) FetchHourlyPredictions(ctx context.Context) ([]models.TidePredictionPoint, error) {
	today := time.Now().In(eastern)
	return c.FetchHourlyPredictionsRange(ctx, today, today)
}

// FetchHourlyPredictionsRange retrieves hourly tide height predictions
// covering the Eastern calendar days from begin through end (inclusive).
// Results are served from the prediction cache when fresh.
func (c *Client) FetchHourlyPredictionsRange(ctx context.Context, begin, end time.Time) ([]models.TidePredictionPoint, error) {
	noaaResp, err := c.fetchPredictionsCached(ctx, "h", begin, end)
	if err != nil {
		return nil, fmt.Errorf("fetching hourly predictions from NOAA: %w", err)
	}

	points := make([]models.TidePredictionPoint, 0, len(noaaResp.Predictions))
	for _, p := range noaaResp.Predictions {
		t, err := time.ParseInLocation("2006-01-02 15:04", p.T, eastern)
		if err != nil {
			slog.Warn("skipping unparseable hourly prediction time", "raw", p.T, "err", err)
			continue
		}

		var height float64
		if _, err := fmt.Sscanf(p.V, "%f", &height); err != nil {
			slog.Warn("skipping unparseable hourly prediction height", "raw", p.V, "err", err)
			continue
		}

		points = append(points, models.TidePredictionPoint{
			Time:   t,
			Height: height,
		})
	}

	return points, nil
}

// FetchWaterTemps retrieves the latest water temperature from each configured
// NOAA temperature station.
func (c *Client) FetchWaterTemps(ctx context.Context) ([]models.WaterTemp, error) {
	temps := make([]models.WaterTemp, 0, len(c.tempStationIDs))

	for _, stationID := range c.tempStationIDs {
		wt, err := c.fetchSingleTemp(ctx, stationID)
		if err != nil {
			slog.Error("failed to fetch water temp", "station", stationID, "err", err)
			continue
		}
		temps = append(temps, *wt)
	}

	if len(temps) == 0 {
		return nil, fmt.Errorf("failed to fetch water temperature from any station")
	}

	return temps, nil
}

func (c *Client) fetchSingleTemp(ctx context.Context, stationID string) (*models.WaterTemp, error) {
	params := url.Values{
		"product":   {"water_temperature"},
		"date":      {"latest"},
		"units":     {"english"},
		"time_zone": {"lst_ldt"},
		"format":    {"json"},
		"station":   {stationID},
	}

	reqURL := fmt.Sprintf("%s?%s", baseURL, params.Encode())

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, reqURL, nil)
	if err != nil {
		return nil, fmt.Errorf("creating temp request for station %s: %w", stationID, err)
	}

	resp, err := c.httpClient.Do(req)
	if err != nil {
		return nil, fmt.Errorf("fetching temp from station %s: %w", stationID, err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("NOAA temp station %s returned status %d", stationID, resp.StatusCode)
	}

	var noaaResp noaaTempResponse
	if err := json.NewDecoder(resp.Body).Decode(&noaaResp); err != nil {
		return nil, fmt.Errorf("decoding temp for station %s: %w", stationID, err)
	}

	if len(noaaResp.Data) == 0 {
		return nil, fmt.Errorf("no temperature data returned for station %s", stationID)
	}

	var tempF float64
	if _, err := fmt.Sscanf(noaaResp.Data[0].V, "%f", &tempF); err != nil {
		return nil, fmt.Errorf("parsing temp value %q for station %s: %w", noaaResp.Data[0].V, stationID, err)
	}

	return &models.WaterTemp{
		StationID:   stationID,
		StationName: noaaResp.Metadata.Name,
		TempF:       tempF,
	}, nil
}

// GetTideInfo combines tide predictions and water temperature data into a
// single TideInfo response. It calculates tide direction (Rising/Dropping) and
// the percentage between the previous and next tide events.
func (c *Client) GetTideInfo(ctx context.Context) (*models.TideInfo, error) {
	predictions, err := c.FetchTidePredictions(ctx)
	if err != nil {
		return nil, fmt.Errorf("fetching tide predictions: %w", err)
	}

	temps, err := c.FetchWaterTemps(ctx)
	if err != nil {
		return nil, fmt.Errorf("fetching water temps: %w", err)
	}

	// Hourly predictions are non-critical — log and continue if they fail.
	hourly, err := c.FetchHourlyPredictions(ctx)
	if err != nil {
		slog.Warn("failed to fetch hourly predictions, continuing without them", "err", err)
	}

	now := time.Now().In(eastern)
	direction, pct := calculateTidePosition(predictions, now)

	var tempSum float64
	for _, wt := range temps {
		tempSum += wt.TempF
	}
	avg := tempSum / float64(len(temps))

	return &models.TideInfo{
		Direction:         direction,
		Percentage:        pct,
		WaterTempAvg:      avg,
		WaterTemps:        temps,
		Predictions:       predictions,
		HourlyPredictions: hourly,
		RetrievedAt:       now,
	}, nil
}

// calculateTidePosition determines the tide direction and percentage between
// the previous and next tide events relative to the given time.
//
// Direction: If the next event is High → "Rising"; if Low → "Dropping".
// Percentage: Uses cosine interpolation to model the natural sinusoidal
// tide curve. At the midpoint of a cycle, this returns ~50% rather than
// the linear 50%, but near the start and end of a cycle the curve
// accelerates/decelerates realistically (tides change fastest at mid-cycle
// and slowest near the extremes).
func calculateTidePosition(predictions []models.TidePrediction, now time.Time) (direction string, percentage int) {
	if len(predictions) == 0 {
		return "Unknown", 0
	}

	// Find the previous and next tide events bracketing "now".
	var prev, next *models.TidePrediction
	for i := range predictions {
		if predictions[i].Time.After(now) {
			next = &predictions[i]
			if i > 0 {
				prev = &predictions[i-1]
			}
			break
		}
		prev = &predictions[i]
	}

	// Determine direction from the next tide event.
	if next == nil {
		// All predictions are in the past — use last known direction.
		if prev != nil && prev.Type == "H" {
			return "Dropping", 100
		}
		return "Rising", 100
	}

	if next.Type == "H" {
		direction = "Rising"
	} else {
		direction = "Dropping"
	}

	// Calculate percentage between prev and next using cosine interpolation.
	if prev == nil {
		// No previous event today — treat as 0%.
		return direction, 0
	}

	totalDuration := next.Time.Sub(prev.Time).Seconds()
	elapsed := now.Sub(prev.Time).Seconds()

	if totalDuration <= 0 {
		return direction, 0
	}

	// Cosine interpolation: maps linear progress [0,1] through a half-cosine
	// curve to produce a value that starts slow, accelerates through the
	// middle, and decelerates at the end — matching natural tide behavior.
	linearPct := elapsed / totalDuration
	pct := int(math.Round((1 - math.Cos(linearPct*math.Pi)) / 2 * 100))
	if pct < 0 {
		pct = 0
	}
	if pct > 100 {
		pct = 100
	}

	return direction, pct
}
