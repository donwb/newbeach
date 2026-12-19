package ingester

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"time"
)

// gisResponse is the top-level JSON response from the ArcGIS MapServer.
type gisResponse struct {
	Error *struct {
		Code int `json:"code"`
	} `json:"error"`
	ExceededTransferLimit bool         `json:"exceededTransferLimit"`
	Features              []gisFeature `json:"features"`
}

// gisFeature represents a single ramp feature from the GIS endpoint.
type gisFeature struct {
	Attributes gisAttributes `json:"attributes"`
}

// gisAttributes holds the fields extracted from each GIS feature.
type gisAttributes struct {
	AccessName   string `json:"AccessName"`
	AccessStatus string `json:"AccessStatus"`
	ObjectID     int64  `json:"OBJECTID"`
	City         string `json:"City"`
	AccessID     string `json:"AccessID"`
	GeneralLoc   string `json:"GeneralLoc"`
}

// Query the whole ramp layer so a new county status cannot silently drop a ramp.
func (ing *Ingester) queryGIS(ctx context.Context) ([]gisFeature, error) {
	fullURL := "https://" + ing.gisHost + "/arcgis/rest/services/Beaches/MapServer/7/query?where=1%3D1" +
		"&outFields=AccessName,AccessStatus,OBJECTID,City,AccessID,GeneralLoc&returnGeometry=false&f=json"

	var lastErr error
	for attempt := 0; attempt < 3; attempt++ {
		if attempt > 0 {
			backoff := time.Duration(1<<uint(attempt-1)) * time.Second
			ing.logger.Info("retrying GIS query", "attempt", attempt+1, "backoff", backoff)

			select {
			case <-ctx.Done():
				return nil, ctx.Err()
			case <-time.After(backoff):
			}
		}

		features, err := ing.doGISRequest(ctx, fullURL)
		if err == nil {
			return features, nil
		}
		lastErr = err
		ing.logger.Warn("GIS query failed", "attempt", attempt+1, "err", err)
	}

	return nil, fmt.Errorf("querying GIS after 3 attempts: %w", lastErr)
}

// doGISRequest performs a single HTTP request to the GIS endpoint.
func (ing *Ingester) doGISRequest(ctx context.Context, reqURL string) ([]gisFeature, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, reqURL, nil)
	if err != nil {
		return nil, fmt.Errorf("creating GIS request: %w", err)
	}

	resp, err := ing.httpClient.Do(req)
	if err != nil {
		return nil, fmt.Errorf("executing GIS request: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("GIS returned status %d", resp.StatusCode)
	}

	var gisResp gisResponse
	if err := json.NewDecoder(resp.Body).Decode(&gisResp); err != nil {
		return nil, fmt.Errorf("decoding GIS response: %w", err)
	}

	if gisResp.Error != nil {
		return nil, fmt.Errorf("ArcGIS error %d", gisResp.Error.Code)
	}
	if gisResp.ExceededTransferLimit || len(gisResp.Features) == 0 {
		return nil, fmt.Errorf("incomplete GIS response: %d features, transfer limit exceeded: %t", len(gisResp.Features), gisResp.ExceededTransferLimit)
	}
	return gisResp.Features, nil
}
