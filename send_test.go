package main

import (
	"errors"
	"strings"
	"testing"
	"unicode/utf8"

	"github.com/open-wanderer/wanderer/plugins/sdk"
)

func TestPrepareTrailSendBuildsMultipartPlan(t *testing.T) {
	plan, err := prepareTrailSend(sdk.TrailSendInput{
		Instance: sdk.InstanceRef{ID: "instance-must-not-be-used"},
		TrailID:  "trail123",
		Name:     "  Lunch\nLoop  ",
		Trail:    sdk.Track{Format: "gpx", ContentBase64: "not-base64"},
	})
	if err != nil {
		t.Fatalf("prepareTrailSend: %v", err)
	}
	request := plan.Request
	if request.Method != "POST" || request.Auth != allureAuthContext {
		t.Fatalf("unexpected request method or auth: %#v", request)
	}
	if request.Target.Type != "connector" || request.Target.Connector != allureConnector || request.Target.Path != allureRoutesPath {
		t.Fatalf("unexpected target: %#v", request.Target)
	}
	wantQuery := []sdk.QueryParam{
		{Name: "import_key", Value: "wanderer:trail123"},
		{Name: "name", Value: "Lunch Loop"},
	}
	if len(request.Target.Query) != len(wantQuery) {
		t.Fatalf("query = %#v, want %#v", request.Target.Query, wantQuery)
	}
	for i, want := range wantQuery {
		if request.Target.Query[i] != want {
			t.Errorf("query[%d] = %#v, want %#v", i, request.Target.Query[i], want)
		}
	}
	if request.Body == nil || request.Body.Type != sdk.HostRequestBodyTypeMultipart || len(request.Body.Parts) != 1 {
		t.Fatalf("unexpected body: %#v", request.Body)
	}
	part := request.Body.Parts[0]
	if part.Name != "file" || part.Source != sdk.MultipartSourceTrail || part.Filename != "trail.gpx" || part.ContentType != "application/gpx+xml" {
		t.Fatalf("unexpected multipart part: %#v", part)
	}
	if request.Expect.MaxBytes != allureJSONMaxBytes || len(request.Expect.ContentTypes) != 1 || request.Expect.ContentTypes[0] != "application/json" {
		t.Fatalf("unexpected response expectations: %#v", request.Expect)
	}
}

func TestTrailSendNameSanitizesAndLimitsCharacters(t *testing.T) {
	if got := trailSendName(" \n\t "); got != "" {
		t.Fatalf("blank name = %q", got)
	}
	if got := trailSendName("  A\x00B\nC  "); got != "A B C" {
		t.Fatalf("control characters were not replaced: %q", got)
	}
	name := trailSendName(strings.Repeat("é", 121))
	if utf8.RuneCountInString(name) != 120 {
		t.Fatalf("name has %d characters, want 120", utf8.RuneCountInString(name))
	}
	if len(name) != 240 {
		t.Fatalf("name has %d bytes, want 240", len(name))
	}
}

func TestPrepareTrailSendOmitsBlankName(t *testing.T) {
	plan, err := prepareTrailSend(sdk.TrailSendInput{
		TrailID: "trail123",
		Name:    " \n ",
		Trail:   sdk.Track{Format: "gpx", ContentBase64: "eA=="},
	})
	if err != nil {
		t.Fatalf("prepareTrailSend: %v", err)
	}
	if len(plan.Request.Target.Query) != 1 || plan.Request.Target.Query[0].Name != "import_key" {
		t.Fatalf("blank name was not omitted: %#v", plan.Request.Target.Query)
	}
}

func TestPrepareTrailSendRequiresTrailID(t *testing.T) {
	_, err := prepareTrailSend(sdk.TrailSendInput{
		Trail: sdk.Track{Format: "gpx", ContentBase64: "eA=="},
	})
	assertSendError(t, err, "this wanderer version does not tell plugins which trail is sent and must be updated")
}

func TestPrepareTrailSendRequiresGPX(t *testing.T) {
	for _, track := range []sdk.Track{
		{},
		{Format: "gpx"},
		{Format: "tcx", ContentBase64: "eA=="},
	} {
		_, err := prepareTrailSend(sdk.TrailSendInput{TrailID: "trail123", Trail: track})
		assertSendError(t, err, "a GPX trail is required")
	}
}

func assertSendError(t *testing.T, err error, message string) {
	t.Helper()
	var requestErr *requestError
	if !errors.As(err, &requestErr) {
		t.Fatalf("expected requestError, got %T: %v", err, err)
	}
	if requestErr.Code != "invalid_request" || requestErr.Message != message {
		t.Fatalf("error = %#v, want invalid_request %q", requestErr, message)
	}
}
