package main

import (
	"encoding/json"
	"os"
	"testing"
)

func TestPluginManifestLabelsEveryMappedSport(t *testing.T) {
	data, err := os.ReadFile("plugin.json")
	if err != nil {
		t.Fatalf("read plugin.json: %v", err)
	}
	var manifest struct {
		HostConfig struct {
			CategoryMapping map[string]string `json:"categoryMapping"`
		} `json:"hostConfig"`
		Metadata struct {
			ProviderCategories map[string]struct {
				Labels map[string]string `json:"labels"`
			} `json:"providerCategories"`
		} `json:"metadata"`
	}
	if err := json.Unmarshal(data, &manifest); err != nil {
		t.Fatalf("parse plugin.json: %v", err)
	}
	if len(manifest.HostConfig.CategoryMapping) == 0 {
		t.Fatal("plugin.json has no category mappings")
	}

	for sport := range manifest.HostConfig.CategoryMapping {
		category, ok := manifest.Metadata.ProviderCategories[sport]
		if !ok {
			t.Errorf("mapped sport %q has no provider category", sport)
			continue
		}
		for _, locale := range []string{"en", "fr", "de", "es", "nl"} {
			if category.Labels[locale] == "" {
				t.Errorf("mapped sport %q lacks a %s label", sport, locale)
			}
		}
	}
}
