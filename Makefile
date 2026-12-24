PLUGIN_ID := allure
IMAGE ?= tinygo/tinygo:0.45.0@sha256:55310a4043437608fe15e75b8dfbd4df2681664e9d563b38d3e9d60f138a1353
DIST_DIR := dist/$(PLUGIN_ID)
PACKAGE_STAGING := dist/package
PACKAGE_ARCHIVE := dist/wanderer-plugin-allure.tar.gz
PACKAGE_SUMS := dist/SHA256SUMS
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

.PHONY: tidy test vet manifest build package integration-test integration-rate-test integration-send-test check-signoff clean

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

package: build
	rm -rf $(PACKAGE_STAGING)
	mkdir -p $(PACKAGE_STAGING)/allure
	cp $(DIST_DIR)/plugin.json $(DIST_DIR)/plugin.wasm $(DIST_DIR)/icon.svg $(PACKAGE_STAGING)/allure/
	chmod 0755 $(PACKAGE_STAGING)/allure
	chmod 0644 $(PACKAGE_STAGING)/allure/*
	$(DOCKER_RUN) env GZIP=-n tar --sort=name --format=gnu --owner=0 --group=0 --numeric-owner --mtime='UTC 2026-12-24' --mode='u=rwX,go=rX' -czf /src/$(PACKAGE_ARCHIVE) -C /src/$(PACKAGE_STAGING) allure
	$(DOCKER_RUN) sh -c 'cd /src/dist && sha256sum wanderer-plugin-allure.tar.gz > SHA256SUMS'

integration-test: build
	sh integration/run.sh default

integration-rate-test: build
	sh integration/run.sh rate

integration-send-test:
	@if [ -z "$(WANDERER_DB_IMAGE)" ] || [ -z "$(ALLURE_IMAGE)" ]; then \
		printf '%s\n' 'integration-send-test requires WANDERER_DB_IMAGE and ALLURE_IMAGE to be set to the unreleased images' >&2; \
		exit 2; \
	fi
	$(MAKE) build
	sh integration/run.sh send

check-signoff:
	sh script/check-signoff

clean:
	rm -rf dist
