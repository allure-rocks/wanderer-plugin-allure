//go:build tinygo

package main

import "github.com/open-wanderer/wanderer/plugins/sdk"

func hostRequest(spec sdk.HostRequestSpec) (sdk.HostResponse, []byte, error) {
	return sdk.HostRequest(spec)
}
