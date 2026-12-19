package ingester

import (
	"context"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func TestQueryGIS_Success(t *testing.T) {
	body := `{
		"features": [
			{
				"attributes": {
					"AccessName": "BEACHWAY AV",
					"AccessStatus": "OPEN",
					"OBJECTID": 123,
					"City": "New Smyrna Beach",
					"AccessID": "NSB-001",
					"GeneralLoc": "1400 N ATLANTIC AV"
				}
			},
			{
				"attributes": {
					"AccessName": "CRAWFORD RD",
					"AccessStatus": "OPEN - PERMIT HOLDER ONLY",
					"OBJECTID": 124,
					"City": "New Smyrna Beach",
					"AccessID": "NS-108",
					"GeneralLoc": "2000 S ATLANTIC AV"
				}
			}
		]
	}`

	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		assert.Equal(t, "/arcgis/rest/services/Beaches/MapServer/7/query", r.URL.Path)
		assert.Equal(t, "1=1", r.URL.Query().Get("where"))
		assert.Equal(t, "false", r.URL.Query().Get("returnGeometry"))
		assert.Equal(t, "json", r.URL.Query().Get("f"))
		w.Header().Set("Content-Type", "application/json")
		w.Write([]byte(body))
	}))
	defer server.Close()

	ing := &Ingester{
		gisHost:    server.Listener.Addr().String(),
		httpClient: server.Client(),
		logger:     slog.Default(),
	}

	features, err := ing.queryGIS(context.Background())
	require.NoError(t, err)
	require.Len(t, features, 2)
	assert.Equal(t, "OPEN - PERMIT HOLDER ONLY", features[1].Attributes.AccessStatus)
	assert.Equal(t, "BEACHWAY AV", features[0].Attributes.AccessName)
	assert.Equal(t, "OPEN", features[0].Attributes.AccessStatus)
	assert.Equal(t, int64(123), features[0].Attributes.ObjectID)
	assert.Equal(t, "New Smyrna Beach", features[0].Attributes.City)
	assert.Equal(t, "NSB-001", features[0].Attributes.AccessID)
	assert.Equal(t, "1400 N ATLANTIC AV", features[0].Attributes.GeneralLoc)
}

func TestGISRejectsIncompleteSnapshots(t *testing.T) {
	for _, body := range []string{
		`{"features":[]}`,
		`{"error":{"code":400},"features":[{}]}`,
		`{"exceededTransferLimit":true,"features":[{}]}`,
	} {
		server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			w.Write([]byte(body))
		}))
		ing := &Ingester{httpClient: server.Client()}
		features, err := ing.doGISRequest(context.Background(), server.URL+"/query")
		server.Close()
		assert.Error(t, err)
		assert.Empty(t, features)
	}
}

func TestQueryGIS_ServerError(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusInternalServerError)
	}))
	defer server.Close()

	ing := &Ingester{
		httpClient: server.Client(),
		logger:     slog.Default(),
	}

	_, err := ing.doGISRequest(context.Background(), server.URL+"/query")
	assert.Error(t, err)
	assert.Contains(t, err.Error(), "status 500")
}

func TestQueryGIS_MalformedJSON(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.Write([]byte(`{invalid json`))
	}))
	defer server.Close()

	ing := &Ingester{
		httpClient: server.Client(),
		logger:     slog.Default(),
	}

	_, err := ing.doGISRequest(context.Background(), server.URL+"/query")
	assert.Error(t, err)
	assert.Contains(t, err.Error(), "decoding GIS response")
}

func TestQueryGIS_RetryOnFailure(t *testing.T) {
	callCount := 0
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		callCount++
		if callCount < 3 {
			w.WriteHeader(http.StatusServiceUnavailable)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		w.Write([]byte(`{"features": [{"attributes": {"AccessName": "TEST", "AccessStatus": "OPEN", "OBJECTID": 1, "City": "Test", "AccessID": "T-001", "GeneralLoc": "123 Main"}}]}`))
	}))
	defer server.Close()

	ing := &Ingester{
		gisHost:    server.Listener.Addr().String(),
		httpClient: server.Client(),
		logger:     slog.Default(),
	}

	features, err := ing.queryGIS(context.Background())
	require.NoError(t, err)
	assert.Len(t, features, 1)
	assert.Equal(t, 3, callCount)
}
