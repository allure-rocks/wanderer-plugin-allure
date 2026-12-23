package main

import (
	"bytes"
	"fmt"
	"regexp"
	"strconv"
	"strings"

	"github.com/open-wanderer/wanderer/plugins/sdk"
)

var allureRouteIDPattern = regexp.MustCompile(`^[2-9A-HJ-NP-Za-km-z]{22}$`)

func listRoutes(client *allureClient, input sdk.ListInput) (sdk.ListOutput, error) {
	limit := sdk.SyncLimit(input)
	if limit > 100 {
		limit = 100
	}
	cursor := strings.TrimSpace(sdk.StringField(input.State, "cursor"))
	query := []sdk.QueryParam{{Name: "limit", Value: strconv.Itoa(limit)}}
	if cursor != "" {
		query = append(query, sdk.QueryParam{Name: "cursor", Value: cursor})
	}

	var page allureRoutePage
	if err := client.getJSON(allureRoutesPath, query, &page); err != nil {
		return sdk.ListOutput{}, err
	}

	items := make([]sdk.TrailSummary, 0, len(page.Data))
	for _, route := range page.Data {
		if isWandererSentRoute(route) {
			continue
		}
		if route.ID == "" {
			return sdk.ListOutput{}, fmt.Errorf("Allure returned a route without an id")
		}
		items = append(items, sdk.TrailSummary{
			Source: sdk.TrailImportSource{
				Provider:   allureConnector,
				ExternalID: route.ID,
				URL:        route.Links.Web,
			},
			Kind: "planned",
		})
	}
	if len(items) > limit {
		return sdk.ListOutput{}, fmt.Errorf("Allure returned %d routes for a limit of %d", len(items), limit)
	}

	nextCursor := ""
	if page.NextCursor != nil {
		nextCursor = strings.TrimSpace(*page.NextCursor)
	}
	if nextCursor != "" && nextCursor == cursor {
		return sdk.ListOutput{}, fmt.Errorf("Allure pagination cursor did not advance")
	}
	state := map[string]any{}
	if nextCursor != "" {
		state["cursor"] = nextCursor
	}
	return sdk.ListOutput{Items: items, State: state, HasMore: nextCursor != ""}, nil
}

func getRouteDetail(client *allureClient, input sdk.DetailInput) (sdk.DetailOutput, error) {
	id := strings.TrimSpace(input.Summary.Source.ExternalID)
	if !allureRouteIDPattern.MatchString(id) {
		return sdk.DetailOutput{}, &requestError{Code: "invalid_request", Message: "invalid Allure route id"}
	}

	var route allureRoute
	if err := client.getJSON(allureRoutesPath+"/"+id, nil, &route); err != nil {
		return sdk.DetailOutput{}, err
	}
	if route.ID != id {
		return sdk.DetailOutput{}, fmt.Errorf("Allure route id mismatch: requested %s, got %s", id, route.ID)
	}
	if isWandererSentRoute(route) {
		return sdk.DetailOutput{}, &requestError{Code: "invalid_request", Message: "Allure route was sent from wanderer and is not imported"}
	}
	gpx, err := client.getGPX(allureRoutesPath + "/" + id + "/gpx")
	if err != nil {
		return sdk.DetailOutput{}, err
	}
	if len(bytes.TrimSpace(gpx)) == 0 {
		return sdk.DetailOutput{}, fmt.Errorf("Allure returned an empty GPX track for route %s", id)
	}
	return sdk.DetailOutput{Item: newTrailImport(route, gpx)}, nil
}

func isWandererSentRoute(route allureRoute) bool {
	return route.ImportKey != nil && strings.HasPrefix(*route.ImportKey, allureSentImportKeyPrefix)
}
