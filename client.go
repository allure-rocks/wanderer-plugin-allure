package main

import (
	"encoding/json"
	"fmt"
	"strconv"
	"strings"

	"github.com/open-wanderer/wanderer/plugins/sdk"
)

func newAllureClient() *allureClient {
	return &allureClient{request: hostRequest}
}

func (c *allureClient) getJSON(path string, query []sdk.QueryParam, out any) error {
	_, body, err := c.get(path, query, "application/json", []string{"application/json"}, allureJSONMaxBytes)
	if err != nil {
		return err
	}
	if err := json.Unmarshal(body, out); err != nil {
		return fmt.Errorf("invalid Allure JSON response: %w", err)
	}
	return nil
}

func (c *allureClient) getGPX(path string) ([]byte, error) {
	_, body, err := c.get(path, nil, "application/gpx+xml", []string{"application/gpx+xml"}, allureGPXMaxBytes)
	return body, err
}

func (c *allureClient) get(path string, query []sdk.QueryParam, accept string, contentTypes []string, maxBytes int64) (sdk.HostResponse, []byte, error) {
	if c.request == nil {
		return sdk.HostResponse{}, nil, fmt.Errorf("Allure host request function is not configured")
	}

	response, body, err := c.request(sdk.HostRequestSpec{
		Method: "GET",
		Target: sdk.RequestTarget{
			Type:      "connector",
			Connector: allureConnector,
			Path:      path,
			Query:     query,
		},
		Auth: allureAuthContext,
		Headers: map[string]string{
			"Accept": accept,
		},
		Expect: sdk.ResponseExpect{
			ContentTypes: contentTypes,
			MaxBytes:     maxBytes,
		},
	})
	if err != nil {
		return response, body, err
	}
	if err := allureResponseError(response, body); err != nil {
		return response, body, err
	}
	return response, body, nil
}

func allureResponseError(response sdk.HostResponse, body []byte) error {
	if response.Status >= 200 && response.Status < 300 {
		return nil
	}

	message := strings.TrimSpace(string(body))
	var problem allureProblem
	problemDocument := false
	if json.Unmarshal(body, &problem) == nil {
		problemDocument = len(problem.Errors) > 0 || problem.Detail != "" || problem.Code != ""
		switch {
		case len(problem.Errors) > 0:
			details := make([]string, 0, len(problem.Errors))
			for _, fieldError := range problem.Errors {
				detail := strings.TrimSpace(fieldError.Detail)
				if detail == "" {
					detail = fieldError.Code
				}
				details = append(details, fieldError.Field+": "+detail)
			}
			message = strings.Join(details, "; ")
		case problem.Detail != "":
			message = problem.Detail
		case problem.Code != "":
			message = problem.Code
		}
	}
	if message == "" {
		message = fmt.Sprintf("Allure request failed with status %d", response.Status)
	}
	message = truncateErrorMessage(message)

	requestErr := &requestError{Message: message}
	switch {
	case response.Status == 401:
		requestErr.Code = "unauthorized"
		requestErr.Message = "Allure rejected the API token or its scopes: " + message
	case response.Status == 403 && problemDocument:
		requestErr.Code = "unauthorized"
		requestErr.Message = "Allure rejected the API token or its scopes: " + message
	case response.Status == 403:
		requestErr.Code = "provider_unavailable"
		requestErr.Message = "Allure returned HTTP 403 without a problem document; check the connector baseURL and Allure allowed hosts (ALLOWED_HOSTS)"
	case response.Status == 429:
		requestErr.Code = "rate_limited"
		if seconds, err := strconv.Atoi(strings.TrimSpace(headerValue(response.HeaderValues, "Retry-After"))); err == nil && seconds >= 0 {
			requestErr.RetryAfterSeconds = &seconds
		}
	case response.Status == 404:
		requestErr.Code = "not_found"
	case response.Status == 400 || response.Status == 422:
		requestErr.Code = "invalid_request"
	case response.Status >= 500:
		requestErr.Code = "temporary_unavailable"
	default:
		requestErr.Code = "provider_unavailable"
	}
	return requestErr
}

func headerValue(headers map[string][]string, name string) string {
	for key, values := range headers {
		if strings.EqualFold(key, name) && len(values) > 0 {
			return values[0]
		}
	}
	return ""
}

func truncateErrorMessage(message string) string {
	runes := []rune(message)
	if len(runes) <= maxErrorMessageLength {
		return message
	}
	return string(runes[:maxErrorMessageLength-1]) + "…"
}
