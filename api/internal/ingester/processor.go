package ingester

import (
	"context"
	"fmt"
	"strings"

	"github.com/donwb/beach/api/internal/database"
	"github.com/donwb/beach/api/internal/models"
)

// processFeatures upserts each GIS feature into the database and records
// status changes in the history table. A failure on one feature must not
// block the rest of the batch, so errors are logged per feature; the count
// of failed features is returned so poll can track ingestion health.
func (ing *Ingester) processFeatures(ctx context.Context, features []gisFeature) int {
	// Read once for both change detection and identifying missing ramps.
	ramps, err := database.GetAllRamps(ctx, ing.pool)
	if err != nil {
		ing.logger.Error("loading known ramps failed", "err", err)
		return len(features)
	}
	previous := make(map[string]string, len(ramps))
	for _, ramp := range ramps {
		previous[ramp.AccessID] = ramp.AccessStatus
	}
	counts := make(map[string]int, len(features))
	for _, f := range features {
		counts[f.Attributes.AccessID]++
	}
	failed := 0
	for id := range previous {
		if counts[id] == 0 {
			failed++
			ing.logger.Error("known ramp missing from GIS snapshot", "access_id", id)
		}
	}

	for _, f := range features {
		ramp := models.RampStatus{
			RampName:       f.Attributes.AccessName,
			AccessStatus:   f.Attributes.AccessStatus,
			StatusCategory: models.StatusToCategory(f.Attributes.AccessStatus),
			ObjectID:       f.Attributes.ObjectID,
			City:           f.Attributes.City,
			AccessID:       f.Attributes.AccessID,
			Location:       f.Attributes.GeneralLoc,
		}

		if counts[ramp.AccessID] != 1 || strings.TrimSpace(ramp.AccessID) == "" ||
			strings.TrimSpace(ramp.RampName) == "" || strings.TrimSpace(ramp.AccessStatus) == "" {
			failed++
			ing.logger.Error("invalid or duplicate GIS feature", "access_id", ramp.AccessID)
			continue
		}
		if err := ing.processFeature(ctx, ramp, previous[ramp.AccessID]); err != nil {
			failed++
			ing.logger.Error("processing feature failed",
				"access_id", ramp.AccessID,
				"ramp_name", ramp.RampName,
				"err", err,
			)
		}
	}

	return failed
}

// processFeature upserts a single ramp and records a history entry when its
// status changed.
func (ing *Ingester) processFeature(ctx context.Context, ramp models.RampStatus, previousStatus string) error {
	// Upsert the ramp status.
	if err := database.UpsertRampStatus(ctx, ing.pool, ramp); err != nil {
		return fmt.Errorf("upserting ramp %s: %w", ramp.AccessID, err)
	}

	// Record in history if status changed.
	if previousStatus != ramp.AccessStatus {
		if err := database.InsertRampHistory(ctx, ing.pool, ramp.AccessID, ramp.AccessStatus); err != nil {
			return fmt.Errorf("recording history for ramp %s: %w", ramp.AccessID, err)
		}
		ing.logger.Info("ramp status changed",
			"access_id", ramp.AccessID,
			"ramp_name", ramp.RampName,
			"new_status", ramp.AccessStatus,
		)
		if ing.onStatusChange != nil {
			ing.onStatusChange()
		}
	}

	return nil
}
