package handlers

import (
	"net/http"
	"os"
	"strings"

	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/labstack/echo/v4"
	"github.com/labstack/echo/v4/middleware"

	"github.com/donwb/beach/api/internal/chat"
	"github.com/donwb/beach/api/internal/ingester"
	"github.com/donwb/beach/api/internal/noaa"
	"github.com/donwb/beach/api/internal/predict"
	"github.com/donwb/beach/api/internal/videostream"
	"github.com/donwb/beach/api/internal/weather"
	"github.com/donwb/beach/api/internal/widgetpush"
)

// RegisterRoutes wires all HTTP routes onto the Echo instance.
// It configures CORS, request logging, and registers both v1 (backward-compatible)
// and v2 endpoints.
// noaaClient serves what users see (the display tide station); modelTides is
// the prediction model's station, for the admin scorecard's replay.
func RegisterRoutes(e *echo.Echo, pool *pgxpool.Pool, noaaClient, modelTides *noaa.Client, weatherClient *weather.Client, videoRefresher *videostream.Refresher, ing *ingester.Ingester, outlookSvc *predict.Service, weekendSvc *predict.WeekendService, chatRunner *chat.Runner, widgetNotifier *widgetpush.Notifier, widgetBundleID string, ndbcStation string, levelStations []string) {
	// --- Middleware ---

	// CORS: allow all origins (public API).
	e.Use(middleware.CORSWithConfig(middleware.CORSConfig{
		AllowOrigins: []string{"*"},
		AllowMethods: []string{"GET", "POST", "PUT", "HEAD", "OPTIONS"},
	}))

	// Request logging.
	e.Use(middleware.RequestLoggerWithConfig(middleware.RequestLoggerConfig{
		Skipper: func(c echo.Context) bool {
			return strings.HasPrefix(c.Request().URL.Path, "/api/v2/field-reports")
		},
		LogStatus:   true,
		LogURI:      true,
		LogError:    true,
		LogLatency:  true,
		LogMethod:   true,
		HandleError: true,
		LogValuesFunc: func(c echo.Context, v middleware.RequestLoggerValues) error {
			if v.Error != nil {
				e.Logger.Errorf("method=%s uri=%s status=%d latency=%s error=%v",
					v.Method, v.URI, v.Status, v.Latency, v.Error)
			} else {
				e.Logger.Infof("method=%s uri=%s status=%d latency=%s",
					v.Method, v.URI, v.Status, v.Latency)
			}
			return nil
		},
	}))

	// Recover from panics.
	e.Use(middleware.Recover())

	// First-party page-view log (HTML navigations only, async, best-effort).
	// Registered before the static middleware in main.go so it sees page
	// requests like /county/ that no route matches.
	e.Use(pageViewLogger(pool))

	// --- v1 endpoints (exact backward compatibility for Tidbyt) ---

	e.GET("/rampstatus", HandleV1RampStatus(pool))
	e.GET("/tides", HandleV1Tides(noaaClient))
	e.GET("/ramps", HandleV1Ramps(pool))

	// --- v2 endpoints ---

	v2 := e.Group("/api/v2")
	v2.GET("/ramps", HandleV2Ramps(pool))
	v2.GET("/ramps/:id", HandleV2RampByID(pool))
	v2.GET("/ramps/:id/history", HandleV2RampHistory(pool))
	v2.GET("/ramps/:id/intervals", HandleV2RampIntervals(pool))
	v2.GET("/ramps/:id/outlook", HandleV2RampOutlook(outlookSvc))
	v2.GET("/outlook", HandleV2Outlook(outlookSvc))
	// Weekend outlook is optional — nil service (WEEKEND_OUTLOOK_ENABLED=false)
	// means the route simply doesn't exist and clients hide the section.
	if weekendSvc != nil {
		v2.GET("/outlook/weekend", HandleV2WeekendOutlook(weekendSvc))
	}
	v2.GET("/activity", HandleV2RecentActivity(pool))
	v2.GET("/tides", HandleV2Tides(noaaClient))
	v2.GET("/tides/chart", HandleV2TideChart(noaaClient))
	v2.GET("/weather", HandleV2Weather(weatherClient))
	v2.GET("/trmnl", HandleV2Trmnl(pool, noaaClient, weatherClient))
	v2.GET("/health", HandleV2Health(pool, ing))
	v2.GET("/config", HandleV2Config(pool))
	v2.GET("/cameras", HandleV2Cameras(pool))
	v2.GET("/cameras/health", HandleV2CamerasHealth(pool))
	v2.POST("/video/refresh", HandleV2VideoRefresh(videoRefresher))

	// Ask: natural-language questions over the prediction engine. Optional —
	// nil runner (CHAT_ENABLED=false or no ANTHROPIC_API_KEY) means the route
	// does not exist. Locked behind its own key: the apps store it and the
	// endpoint spends real money per call.
	if chatRunner != nil {
		chatGroup := v2.Group("/chat")
		chatGroup.Use(chatKeyAuth())
		chatGroup.POST("", HandleV2Chat(chatRunner))
	}

	// Widget push tokens (iOS 26 WidgetKit push): the widget extension
	// registers here; the ingester pushes on every status flip.
	v2.POST("/widgets/push-token", HandleV2RegisterWidgetPushToken(pool, widgetBundleID))

	// Relay hooks (hook key protected) — MediaMTX on the cam relay droplet
	// reports stream up/down transitions here (see docs/CAM-RELAY.md).
	hooks := v2.Group("/hooks")
	hooks.Use(hookKeyAuth())
	hooks.POST("/camera-health", HandleCameraHealthHook(pool))

	// --- Admin endpoints (API key protected) ---

	admin := v2.Group("/admin")
	admin.Use(apiKeyAuth())
	admin.GET("/settings", HandleAdminGetSettings(pool))
	admin.POST("/settings", HandleAdminUpdateSetting(pool))
	admin.GET("/cameras", HandleAdminGetCameras(pool))
	admin.POST("/cameras/:id/stream", HandleAdminUpdateCameraStream(pool))
	admin.PUT("/ramps/:id/metadata", HandleAdminUpsertRampMetadata(pool))
	admin.GET("/pageviews", HandleAdminPageViews(pool))
	admin.GET("/prediction/params", HandleAdminPredictionParams(pool))
	admin.GET("/prediction/scorecard", HandleAdminPredictionScorecard(pool, modelTides, ndbcStation, levelStations))
	admin.POST("/widgets/push", HandleAdminWidgetPush(widgetNotifier, pool))
}

// apiKeyAuth returns middleware that validates the X-Api-Key header
// against the ADMIN_API_KEY environment variable.
func apiKeyAuth() echo.MiddlewareFunc {
	return func(next echo.HandlerFunc) echo.HandlerFunc {
		return func(c echo.Context) error {
			expected := os.Getenv("ADMIN_API_KEY")
			if expected == "" {
				return c.JSON(http.StatusServiceUnavailable, map[string]string{"error": "admin API not configured"})
			}
			key := c.Request().Header.Get("X-Api-Key")
			if key != expected {
				return c.JSON(http.StatusUnauthorized, map[string]string{"error": "invalid API key"})
			}
			return next(c)
		}
	}
}

// chatKeyAuth returns middleware that validates the X-Chat-Key header
// against the CHAT_API_KEY environment variable. Same shape as apiKeyAuth:
// an unset key never means open.
func chatKeyAuth() echo.MiddlewareFunc {
	return func(next echo.HandlerFunc) echo.HandlerFunc {
		return func(c echo.Context) error {
			expected := os.Getenv("CHAT_API_KEY")
			if expected == "" {
				return c.JSON(http.StatusServiceUnavailable, map[string]string{"error": "chat not configured"})
			}
			key := c.Request().Header.Get("X-Chat-Key")
			if key != expected {
				return c.JSON(http.StatusUnauthorized, map[string]string{"error": "invalid chat key"})
			}
			return next(c)
		}
	}
}
