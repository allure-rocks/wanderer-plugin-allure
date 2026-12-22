package main

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/open-wanderer/wanderer/plugins/sdk"
)

type fakeResponse struct {
	status  int
	body    []byte
	headers map[string][]string
}

func clientWithResponses(t *testing.T, requests *[]sdk.HostRequestSpec, responses ...fakeResponse) *allureClient {
	t.Helper()
	index := 0
	return &allureClient{request: func(spec sdk.HostRequestSpec) (sdk.HostResponse, []byte, error) {
		if index >= len(responses) {
			t.Fatalf("unexpected Allure request: %s", spec.Target.Path)
		}
		*requests = append(*requests, spec)
		response := responses[index]
		index++
		return sdk.HostResponse{Status: response.status, HeaderValues: response.headers}, response.body, nil
	}}
}

func readFixture(t *testing.T, name string) []byte {
	t.Helper()
	content, err := os.ReadFile(filepath.Join("fixtures", name))
	if err != nil {
		t.Fatalf("read fixture %s: %v", name, err)
	}
	return content
}

func stringPointer(value string) *string  { return &value }
func floatPointer(value float64) *float64 { return &value }
