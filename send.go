package main

import (
	"strings"
	"unicode"

	"github.com/open-wanderer/wanderer/plugins/sdk"
)

func prepareTrailSend(input sdk.TrailSendInput) (sdk.TrailSendPlan, error) {
	trailID := strings.TrimSpace(input.TrailID)
	if trailID == "" {
		return sdk.TrailSendPlan{}, &requestError{
			Code:    "invalid_request",
			Message: "this wanderer version does not tell plugins which trail is sent and must be updated",
		}
	}
	if input.Trail.Format != "gpx" || input.Trail.ContentBase64 == "" {
		return sdk.TrailSendPlan{}, &requestError{Code: "invalid_request", Message: "a GPX trail is required"}
	}

	query := []sdk.QueryParam{{Name: "import_key", Value: allureSentImportKeyPrefix + trailID}}
	if name := trailSendName(input.Name); name != "" {
		query = append(query, sdk.QueryParam{Name: "name", Value: name})
	}

	return sdk.TrailSendPlan{Request: sdk.HostRequestSpec{
		Method: "POST",
		Target: sdk.RequestTarget{
			Type:      "connector",
			Connector: allureConnector,
			Path:      allureRoutesPath,
			Query:     query,
		},
		Auth: allureAuthContext,
		Body: &sdk.HostRequestBody{
			Type: sdk.HostRequestBodyTypeMultipart,
			Parts: []sdk.MultipartPart{{
				Name:        "file",
				Source:      sdk.MultipartSourceTrail,
				Filename:    "trail.gpx",
				ContentType: "application/gpx+xml",
			}},
		},
		Expect: sdk.ResponseExpect{
			ContentTypes: []string{"application/json"},
			MaxBytes:     allureJSONMaxBytes,
		},
	}}, nil
}

func trailSendName(name string) string {
	name = strings.Map(func(r rune) rune {
		if unicode.IsControl(r) {
			return ' '
		}
		return r
	}, name)
	name = strings.TrimSpace(name)
	if name == "" {
		return ""
	}
	runes := []rune(name)
	if len(runes) > 120 {
		name = string(runes[:120])
	}
	return strings.TrimSpace(name)
}
