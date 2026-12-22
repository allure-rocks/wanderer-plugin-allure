package main

import (
	"encoding/base64"
	"errors"
	"strings"
	"testing"

	"github.com/open-wanderer/wanderer/plugins/sdk"
)

func TestGetRouteDetailMapsRouteAndGPX(t *testing.T) {
	detail := readFixture(t, "route-detail.json")
	gpx := readFixture(t, "planned.gpx")
	var requests []sdk.HostRequestSpec
	client := clientWithResponses(t, &requests,
		fakeResponse{status: 200, body: detail},
		fakeResponse{status: 200, body: gpx},
	)

	output, err := getRouteDetail(client, sdk.DetailInput{Summary: sdk.TrailSummary{
		Source: sdk.TrailImportSource{ExternalID: strings.Repeat("2", 22)},
	}})
	if err != nil {
		t.Fatalf("getRouteDetail: %v", err)
	}
	item := output.Item
	if item.Source.Provider != "allure" || item.Source.ExternalID != strings.Repeat("2", 22) || item.Kind != "planned" {
		t.Fatalf("unexpected source: %#v", item.Source)
	}
	if item.Privacy == nil || *item.Privacy != "private" {
		t.Fatalf("route is not private: %v", item.Privacy)
	}
	if item.Name != "Synthetic col" || item.Description != "A synthetic planned route" || item.StartedAt != "2026-12-01T10:00:00Z" {
		t.Fatalf("unexpected route text: %#v", item)
	}
	if item.ActivityType != "biking" {
		t.Fatalf("activity type = %q, want biking", item.ActivityType)
	}
	decoded, err := base64.StdEncoding.DecodeString(item.Track.ContentBase64)
	if err != nil || string(decoded) != string(gpx) {
		t.Fatalf("GPX round trip failed: %v", err)
	}
	if item.Metadata["distance"] != 1234.5 || item.Metadata["elevationGain"] != 125.0 || item.Metadata["elevationLoss"] != 25.0 {
		t.Fatalf("unexpected metrics: %#v", item.Metadata)
	}
	if item.Metadata["providerCategory"] != "cycling_road" {
		t.Fatalf("provider category missing: %#v", item.Metadata)
	}
	if _, present := item.Metadata["duration"]; present || item.Difficulty != "" {
		t.Fatalf("planned route gained activity-only fields: %#v", item)
	}
	if len(requests) != 2 || requests[0].Target.Path != allureRoutesPath+"/"+strings.Repeat("2", 22) || requests[1].Target.Path != allureRoutesPath+"/"+strings.Repeat("2", 22)+"/gpx" {
		t.Fatalf("unexpected detail requests: %#v", requests)
	}
}

func TestActivityTypeForSport(t *testing.T) {
	tests := []struct {
		sport *string
		want  string
	}{
		{sport: stringPointer("cycling_road"), want: "biking"},
		{sport: stringPointer("mountain_biking_electric"), want: "biking"},
		{sport: stringPointer("halfbike"), want: "biking"},
		{sport: stringPointer("trail"), want: "running"},
		{sport: stringPointer("hiking"), want: "hiking"},
		{sport: stringPointer("snowshoes"), want: "walking"},
		{sport: stringPointer("mountaineering"), want: "climbing"},
		{sport: stringPointer("skiing_touring"), want: "skiing"},
		{sport: stringPointer("kayaking_whitewater"), want: "canoeing"},
		{sport: stringPointer("rowing"), want: ""},
		{sport: stringPointer("quidditch"), want: ""},
		{sport: nil, want: ""},
	}
	for _, test := range tests {
		if got := activityTypeForSport(test.sport); got != test.want {
			t.Errorf("activityTypeForSport(%v) = %q, want %q", test.sport, got, test.want)
		}
	}
}

func TestNewTrailImportKeepsUnknownSportWithoutInventingMetrics(t *testing.T) {
	zero := 0.0
	route := allureRoute{
		ID:       strings.Repeat("2", 22),
		Name:     "Unknown sport",
		Sport:    stringPointer("quidditch"),
		Distance: 0,
		Ascent:   &zero,
	}
	item := newTrailImport(route, []byte("<gpx/>"))
	if item.ActivityType != "" || item.Metadata["providerCategory"] != "quidditch" {
		t.Fatalf("unknown sport was not preserved: %#v", item)
	}
	for _, key := range []string{"distance", "elevationGain", "elevationLoss", "duration"} {
		if _, present := item.Metadata[key]; present {
			t.Errorf("unexpected %s in metadata: %#v", key, item.Metadata)
		}
	}
	if item.StartedAt != "" {
		t.Fatalf("unexpected start time: %q", item.StartedAt)
	}
}

func TestGetRouteDetailRejectsInvalidIDBeforeHTTP(t *testing.T) {
	_, err := getRouteDetail(&allureClient{}, sdk.DetailInput{Summary: sdk.TrailSummary{
		Source: sdk.TrailImportSource{ExternalID: "../secret"},
	}})
	var requestErr *requestError
	if !errors.As(err, &requestErr) || requestErr.Code != "invalid_request" {
		t.Fatalf("expected invalid_request, got %v", err)
	}
}

func TestGetRouteDetailRejectsMismatchedRoute(t *testing.T) {
	detail := readFixture(t, "route-detail.json")
	mismatched := []byte(strings.Replace(string(detail), strings.Repeat("2", 22), strings.Repeat("3", 22), -1))
	var requests []sdk.HostRequestSpec
	client := clientWithResponses(t, &requests, fakeResponse{status: 200, body: mismatched})

	_, err := getRouteDetail(client, sdk.DetailInput{Summary: sdk.TrailSummary{
		Source: sdk.TrailImportSource{ExternalID: strings.Repeat("2", 22)},
	}})
	if err == nil || !strings.Contains(err.Error(), "id mismatch") {
		t.Fatalf("expected id mismatch, got %v", err)
	}
	if len(requests) != 1 {
		t.Fatalf("GPX was fetched for a mismatched route: %#v", requests)
	}
}

func TestGetRouteDetailPropagatesNotFound(t *testing.T) {
	var requests []sdk.HostRequestSpec
	client := clientWithResponses(t, &requests, fakeResponse{status: 404, body: []byte(`{"code":"not_found"}`)})
	_, err := getRouteDetail(client, sdk.DetailInput{Summary: sdk.TrailSummary{
		Source: sdk.TrailImportSource{ExternalID: strings.Repeat("2", 22)},
	}})
	var requestErr *requestError
	if !errors.As(err, &requestErr) || requestErr.Code != "not_found" {
		t.Fatalf("expected not_found, got %v", err)
	}
}
