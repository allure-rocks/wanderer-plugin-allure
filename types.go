package main

import "github.com/open-wanderer/wanderer/plugins/sdk"

const (
	allureConnector           = "allure"
	allureAuthContext         = "allure_bearer"
	allureRoutesPath          = "/api/rest/v1/routes"
	allureSentImportKeyPrefix = "wanderer:"

	allureJSONMaxBytes    int64 = 4 * 1024 * 1024
	allureGPXMaxBytes     int64 = 16 * 1024 * 1024
	maxErrorMessageLength       = 500
)

type hostRequestFunc func(sdk.HostRequestSpec) (sdk.HostResponse, []byte, error)

type allureClient struct {
	request hostRequestFunc
}

type allureRoute struct {
	ID                   string           `json:"id"`
	Name                 string           `json:"name"`
	Description          *string          `json:"description"`
	Sport                *string          `json:"sport"`
	Distance             float64          `json:"distance"`
	Ascent               *float64         `json:"ascent"`
	Descent              *float64         `json:"descent"`
	MinElevation         *float64         `json:"min_elevation"`
	MaxElevation         *float64         `json:"max_elevation"`
	AverageGrade         *float64         `json:"average_grade"`
	MatchToleranceMeters int              `json:"match_tolerance_meters"`
	Active               bool             `json:"active"`
	Imported             bool             `json:"imported"`
	ImportKey            *string          `json:"import_key"`
	CreatedAt            string           `json:"created_at"`
	UpdatedAt            string           `json:"updated_at"`
	Links                allureRouteLinks `json:"links"`
}

type allureRouteLinks struct {
	Self string `json:"self"`
	GPX  string `json:"gpx"`
	Web  string `json:"web"`
}

type allureRoutePage struct {
	Data       []allureRoute `json:"data"`
	NextCursor *string       `json:"next_cursor"`
}

type allureProblem struct {
	Code   string             `json:"code"`
	Detail string             `json:"detail"`
	Errors []allureFieldError `json:"errors"`
}

type allureFieldError struct {
	Field  string `json:"field"`
	Code   string `json:"code"`
	Detail string `json:"detail"`
}

type requestError struct {
	Code              string
	Message           string
	RetryAfterSeconds *int
}

func (e *requestError) Error() string { return e.Message }

type pluginError struct {
	Code              string `json:"code"`
	Message           string `json:"message,omitempty"`
	RetryAfterSeconds *int   `json:"retryAfterSeconds,omitempty"`
}

// pluginErrorOutput is accepted for both list and detail calls by wanderer
// 0.21.2. Keeping the envelope here also preserves RetryAfterSeconds, which is
// not present in the SDK's smaller PluginError type.
type pluginErrorOutput struct {
	Error *pluginError `json:"error"`
}
