package main

import (
	"encoding/base64"
	"strings"

	"github.com/open-wanderer/wanderer/plugins/sdk"
)

func newTrailImport(route allureRoute, gpx []byte) sdk.TrailImport {
	privacy := "private"
	metadata := map[string]any{}
	if route.Distance > 0 {
		metadata["distance"] = route.Distance
	}
	if route.Ascent != nil && *route.Ascent > 0 {
		metadata["elevationGain"] = *route.Ascent
	}
	if route.Descent != nil && *route.Descent > 0 {
		metadata["elevationLoss"] = *route.Descent
	}
	if sport := stringValue(route.Sport); sport != "" {
		metadata["providerCategory"] = sport
	}

	return sdk.TrailImport{
		Source: sdk.TrailImportSource{
			Provider:   allureConnector,
			ExternalID: route.ID,
			URL:        route.Links.Web,
		},
		Kind:         "planned",
		Name:         route.Name,
		Description:  stringValue(route.Description),
		StartedAt:    route.CreatedAt,
		ActivityType: activityTypeForSport(route.Sport),
		Privacy:      &privacy,
		Track: sdk.Track{
			Format:        "gpx",
			ContentBase64: base64.StdEncoding.EncodeToString(gpx),
		},
		Metadata: metadata,
	}
}

func activityTypeForSport(sport *string) string {
	switch strings.ToLower(strings.TrimSpace(stringValue(sport))) {
	case "cycling", "cycling_electric", "cycling_gravel", "cycling_road", "cycling_trekking", "cycling_virtual",
		"mountain_biking", "mountain_biking_electric", "halfbike":
		return "biking"
	case "running", "running_virtual", "trail":
		return "running"
	case "hiking":
		return "hiking"
	case "walking", "snowshoes":
		return "walking"
	case "mountaineering":
		return "climbing"
	case "skiing_alpine", "skiing_cross_country", "skiing_touring", "snowboarding":
		return "skiing"
	case "canoeing", "canoeing_whitewater", "kayaking", "kayaking_whitewater":
		return "canoeing"
	default:
		return ""
	}
}

func stringValue(value *string) string {
	if value == nil {
		return ""
	}
	return strings.TrimSpace(*value)
}
