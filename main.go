//go:build tinygo

package main

import (
	"errors"

	"github.com/extism/go-pdk"
	"github.com/open-wanderer/wanderer/plugins/sdk"
)

func main() {}

//export list_routes_v1
func listRoutesV1() int32 {
	var input sdk.ListInput
	if err := pdk.InputJSON(&input); err != nil {
		return fail("invalid_request", "invalid list_routes input: "+err.Error())
	}
	output, err := listRoutes(newAllureClient(), input)
	if err != nil {
		return failError(err)
	}
	if err := pdk.OutputJSON(output); err != nil {
		return fail("internal_error", err.Error())
	}
	return 0
}

//export get_route_detail_v1
func getRouteDetailV1() int32 {
	var input sdk.DetailInput
	if err := pdk.InputJSON(&input); err != nil {
		return fail("invalid_request", "invalid get_route_detail input: "+err.Error())
	}
	output, err := getRouteDetail(newAllureClient(), input)
	if err != nil {
		return failError(err)
	}
	if err := pdk.OutputJSON(output); err != nil {
		return fail("internal_error", err.Error())
	}
	return 0
}

func failError(err error) int32 {
	var requestErr *requestError
	if errors.As(err, &requestErr) {
		return writePluginError(pluginError{
			Code:              requestErr.Code,
			Message:           requestErr.Error(),
			RetryAfterSeconds: requestErr.RetryAfterSeconds,
		})
	}
	return fail("provider_unavailable", err.Error())
}

func fail(code string, message string) int32 {
	return writePluginError(pluginError{Code: code, Message: message})
}

func writePluginError(pluginErr pluginError) int32 {
	// wanderer 0.21.2 reads business failures from output.error. Setting the
	// PDK error string makes Extism return a fatal call error before the worker
	// can read the export status, losing the structured code and retry delay.
	output := pluginErrorOutput{Error: &pluginErr}
	if err := pdk.OutputJSON(output); err != nil {
		return 1
	}
	return 0
}
