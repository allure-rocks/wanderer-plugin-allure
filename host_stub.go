//go:build !tinygo

package main

import (
	"errors"

	"github.com/open-wanderer/wanderer/plugins/sdk"
)

func hostRequest(sdk.HostRequestSpec) (sdk.HostResponse, []byte, error) {
	return sdk.HostResponse{}, nil, errors.New("host HTTP is only available in the TinyGo runtime")
}
