package main

import (
	"encoding/json"
	"errors"
	"strings"
	"testing"

	"github.com/open-wanderer/wanderer/plugins/sdk"
)

func TestListRoutesPaginatesAndIncludesInactiveRoutes(t *testing.T) {
	firstPage := []byte(`{
		"data": [
			{"id":"4444444444444444444444","name":"Active","active":true,"links":{"web":"https://allure.example/segments/4444444444444444444444"}},
			{"id":"2222222222222222222222","name":"Inactive","active":false,"links":{"web":"https://allure.example/segments/2222222222222222222222"}}
		],
		"next_cursor": "cursor-2"
	}`)
	secondPage := []byte(`{
		"data": [{"id":"3333333333333333333333","name":"Last","active":true,"links":{}}],
		"next_cursor": null
	}`)
	var requests []sdk.HostRequestSpec
	client := clientWithResponses(t, &requests,
		fakeResponse{status: 200, body: firstPage},
		fakeResponse{status: 200, body: secondPage},
	)

	first, err := listRoutes(client, sdk.ListInput{Limits: sdk.SyncLimits{MaxItems: 2}})
	if err != nil {
		t.Fatalf("first listRoutes: %v", err)
	}
	if !first.HasMore || first.State["cursor"] != "cursor-2" {
		t.Fatalf("unexpected first page state: %#v", first)
	}
	if len(first.Items) != 2 || first.Items[1].Source.ExternalID != "2222222222222222222222" {
		t.Fatalf("inactive route missing from items: %#v", first.Items)
	}
	if first.Items[0].Source.Provider != "allure" || first.Items[0].Kind != "planned" {
		t.Fatalf("unexpected source: %#v", first.Items[0])
	}

	second, err := listRoutes(client, sdk.ListInput{
		State:  map[string]any{"cursor": "cursor-2"},
		Limits: sdk.SyncLimits{MaxItems: 2},
	})
	if err != nil {
		t.Fatalf("second listRoutes: %v", err)
	}
	if second.HasMore || len(second.State) != 0 || len(second.Items) != 1 {
		t.Fatalf("unexpected second page: %#v", second)
	}
	if len(requests) != 2 {
		t.Fatalf("got %d requests, want 2", len(requests))
	}
	firstQuery := requests[0].Target.Query
	if len(firstQuery) != 1 || firstQuery[0].Name != "limit" || firstQuery[0].Value != "2" {
		t.Fatalf("unexpected first query: %#v", firstQuery)
	}
	secondQuery := requests[1].Target.Query
	if len(secondQuery) != 2 || secondQuery[1].Name != "cursor" || secondQuery[1].Value != "cursor-2" {
		t.Fatalf("cursor not forwarded: %#v", secondQuery)
	}
	for _, request := range requests {
		if request.Target.Connector != "allure" || request.Auth != "allure_bearer" {
			t.Fatalf("request does not use the restricted connector and bearer: %#v", request)
		}
	}
}

func TestListRoutesClampsLimitAndRejectsRepeatedCursor(t *testing.T) {
	body := []byte(`{"data":[],"next_cursor":"stuck"}`)
	var requests []sdk.HostRequestSpec
	client := clientWithResponses(t, &requests, fakeResponse{status: 200, body: body})

	_, err := listRoutes(client, sdk.ListInput{
		State:  map[string]any{"cursor": "stuck"},
		Limits: sdk.SyncLimits{MaxItems: 500},
	})
	if err == nil || !strings.Contains(err.Error(), "did not advance") {
		t.Fatalf("expected repeated-cursor error, got %v", err)
	}
	query := requests[0].Target.Query
	if query[0].Value != "100" {
		t.Fatalf("limit was not clamped to Allure's maximum: %#v", query)
	}
}

func TestAllureResponseErrorMapping(t *testing.T) {
	tests := []struct {
		name        string
		status      int
		body        string
		headers     map[string][]string
		wantCode    string
		wantMessage string
		wantRetry   *int
	}{
		{name: "unauthorized", status: 401, body: `{"code":"invalid_token","detail":"Token expired"}`, wantCode: "unauthorized", wantMessage: "Token expired"},
		{name: "forbidden", status: 403, body: `{"code":"insufficient_scope"}`, wantCode: "unauthorized", wantMessage: "insufficient_scope"},
		{name: "rate limited", status: 429, body: `{"code":"rate_limited"}`, headers: map[string][]string{"Retry-After": {"120"}}, wantCode: "rate_limited", wantRetry: intPointer(120)},
		{name: "missing", status: 404, body: `{"code":"not_found"}`, wantCode: "not_found"},
		{name: "validation", status: 422, body: `{"code":"validation_failed","errors":[{"field":"file","code":"too_many_points","detail":"Too many points"}]}`, wantCode: "invalid_request", wantMessage: "file: Too many points"},
		{name: "server", status: 500, body: `{"code":"internal"}`, wantCode: "temporary_unavailable"},
		{name: "other", status: 418, body: `teapot`, wantCode: "provider_unavailable", wantMessage: "teapot"},
	}

	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			err := allureResponseError(sdk.HostResponse{Status: test.status, HeaderValues: test.headers}, []byte(test.body))
			var requestErr *requestError
			if !errors.As(err, &requestErr) {
				t.Fatalf("expected requestError, got %T: %v", err, err)
			}
			if requestErr.Code != test.wantCode {
				t.Fatalf("code = %q, want %q", requestErr.Code, test.wantCode)
			}
			if test.wantMessage != "" && !strings.Contains(requestErr.Message, test.wantMessage) {
				t.Fatalf("message %q does not contain %q", requestErr.Message, test.wantMessage)
			}
			if test.wantRetry != nil && (requestErr.RetryAfterSeconds == nil || *requestErr.RetryAfterSeconds != *test.wantRetry) {
				t.Fatalf("retry = %v, want %v", requestErr.RetryAfterSeconds, *test.wantRetry)
			}
		})
	}
}

func TestAllureResponseErrorExplainsForbiddenWithoutProblemDocument(t *testing.T) {
	err := allureResponseError(sdk.HostResponse{Status: 403}, []byte("<html>Blocked host</html>"))
	var requestErr *requestError
	if !errors.As(err, &requestErr) {
		t.Fatalf("expected requestError, got %T: %v", err, err)
	}
	if requestErr.Code != "provider_unavailable" {
		t.Fatalf("code = %q, want provider_unavailable", requestErr.Code)
	}
	want := "Allure returned HTTP 403 without a problem document; check the connector baseURL and Allure allowed hosts (ALLOWED_HOSTS)"
	if requestErr.Message != want {
		t.Fatalf("message = %q, want %q", requestErr.Message, want)
	}
	if strings.Contains(requestErr.Message, "API token") {
		t.Fatalf("host rejection blamed the API token: %q", requestErr.Message)
	}
}

func TestListRoutesSkipsWandererSentRoutes(t *testing.T) {
	body := []byte(`{"data":[
		{"id":"2222222222222222222222","name":"Sent","import_key":"wanderer:trail123"},
		{"id":"3333333333333333333333","name":"Keep","import_key":"another-provider"}
	],"next_cursor":null}`)
	var requests []sdk.HostRequestSpec
	client := clientWithResponses(t, &requests, fakeResponse{status: 200, body: body})

	output, err := listRoutes(client, sdk.ListInput{Limits: sdk.SyncLimits{MaxItems: 50}})
	if err != nil {
		t.Fatalf("listRoutes: %v", err)
	}
	if len(output.Items) != 1 || output.Items[0].Source.ExternalID != "3333333333333333333333" {
		t.Fatalf("sent route was not filtered: %#v", output.Items)
	}
}

func TestGetRouteDetailRefusesWandererSentRouteBeforeGPX(t *testing.T) {
	detail := readFixture(t, "route-detail.json")
	detail = []byte(strings.Replace(string(detail), "planned-route-1", "wanderer:trail123", 1))
	var requests []sdk.HostRequestSpec
	client := clientWithResponses(t, &requests, fakeResponse{status: 200, body: detail})

	_, err := getRouteDetail(client, sdk.DetailInput{Summary: sdk.TrailSummary{
		Source: sdk.TrailImportSource{ExternalID: strings.Repeat("2", 22)},
	}})
	var requestErr *requestError
	if !errors.As(err, &requestErr) || requestErr.Code != "invalid_request" || !strings.Contains(requestErr.Message, "wanderer") {
		t.Fatalf("expected sent-route refusal, got %v", err)
	}
	if len(requests) != 1 {
		t.Fatalf("GPX was downloaded for a sent route: %#v", requests)
	}
}

func TestErrorMessageIsBounded(t *testing.T) {
	err := allureResponseError(sdk.HostResponse{Status: 500}, []byte(strings.Repeat("x", 1_000)))
	if len([]rune(err.Error())) > maxErrorMessageLength {
		t.Fatalf("error message is too long: %d", len([]rune(err.Error())))
	}
}

func TestPluginErrorOutputPreservesRetryAfter(t *testing.T) {
	body, err := json.Marshal(pluginErrorOutput{Error: &pluginError{
		Code: "rate_limited", Message: "Wait before retrying", RetryAfterSeconds: intPointer(60),
	}})
	if err != nil {
		t.Fatalf("marshal plugin error output: %v", err)
	}
	want := `{"error":{"code":"rate_limited","message":"Wait before retrying","retryAfterSeconds":60}}`
	if string(body) != want {
		t.Fatalf("plugin error output = %s, want %s", body, want)
	}
}

func intPointer(value int) *int { return &value }
