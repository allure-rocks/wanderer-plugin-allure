PLUGIN_ID := allure
IMAGE ?= tinygo/tinygo:0.45.0@sha256:55310a4043437608fe15e75b8dfbd4df2681664e9d563b38d3e9d60f138a1353
DIST_DIR := dist/$(PLUGIN_ID)
CACHE_DIR := .cache
DOCKER_RUN = mkdir -p $(CACHE_DIR)/home $(CACHE_DIR)/gomod $(CACHE_DIR)/go-build $(CACHE_DIR)/xdg && \
	docker run --rm --user $$(id -u):$$(id -g) \
	-v $(CURDIR):/src -w /src \
	-e HOME=/src/$(CACHE_DIR)/home \
	-e GOMODCACHE=/src/$(CACHE_DIR)/gomod \
	-e GOCACHE=/src/$(CACHE_DIR)/go-build \
	-e XDG_CACHE_HOME=/src/$(CACHE_DIR)/xdg \
	-e GOFLAGS=-modcacherw \
	$(IMAGE)

.PHONY: tidy test vet manifest build integration-test integration-rate-test check-signoff clean

tidy:
	$(DOCKER_RUN) go mod tidy

test:
	$(DOCKER_RUN) go test ./...

vet:
	$(DOCKER_RUN) go vet ./...

manifest:
	mkdir -p $(DIST_DIR)
	$(DOCKER_RUN) go run github.com/open-wanderer/wanderer/plugins/sdk/cmd/manifestcheck > $(DIST_DIR)/plugin.json
	cp assets/icon.svg $(DIST_DIR)/icon.svg

build: manifest
	$(DOCKER_RUN) tinygo build -target=wasi -scheduler=none -no-debug -o $(DIST_DIR)/plugin.wasm .

integration-test: build
	sh integration/run.sh default

integration-rate-test: build
	sh integration/run.sh rate

check-signoff:
	sh script/check-signoff

clean:
	rm -rf dist
