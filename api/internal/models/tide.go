package models

import "time"

// TidePrediction represents a single high or low tide prediction from NOAA.
// Height is the predicted water level in feet (MLLW); nil when NOAA omits it
// or the value fails to parse.
type TidePrediction struct {
	Time   time.Time `json:"time"`
	Type   string    `json:"type"` // "H" for high, "L" for low
	Height *float64  `json:"height,omitempty"`

	// DisplayTime is when the same extreme arrives at the oceanside display
	// station (NOAA_DISPLAY_TIDE_STATION), set only when the predictions
	// come from a different station than that one. The model runs on the
	// display station itself since 2026-12-06, so this is normally nil; it
	// is the backstop for a deployment whose model station is a river or
	// inlet gauge (prod ran 8721164, ~57 min behind the beach, until then):
	// copy that names a high tide's clock time must name the beach's.
	// Nil = name Time.
	DisplayTime *time.Time `json:"-"`
}

// TidePredictionPoint represents a single point on the tide curve with a
// timestamp and predicted water height. Used for rendering smooth tide charts.
type TidePredictionPoint struct {
	Time   time.Time `json:"time"`
	Height float64   `json:"height"`
}

// WaterTemp represents a water temperature reading from a single NOAA station.
type WaterTemp struct {
	StationID   string  `json:"station_id"`
	StationName string  `json:"station_name"`
	TempF       float64 `json:"temp_f"`
}

// TideInfo is the combined tide and water temperature data for the current moment.
type TideInfo struct {
	Direction         string                `json:"tide_direction"`
	Percentage        int                   `json:"tide_percentage"`
	WaterTempAvg      float64               `json:"water_temp_avg"`
	WaterTemps        []WaterTemp           `json:"water_temps"`
	Predictions       []TidePrediction      `json:"predictions"`
	HourlyPredictions []TidePredictionPoint `json:"hourly_predictions,omitempty"`
	RetrievedAt       time.Time             `json:"retrieved_at"`
}
