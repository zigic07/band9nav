.DEFAULT_GOAL := help
PYTHON ?= python3
TEST_SCOPE ?= full

.PHONY: test-ios
test-ios:
	@bash tools/ios/test-app.sh "$(DEVICE)" "$(RESULT_BUNDLE)" "$(TEST_SCOPE)"

.PHONY: help doctor bootstrap test test-swift test-rpk test-lab test-ios-metadata test-vietmap-smoke vietmap-smoke-route vietmap-smoke-style test-handoff lint clean

help:
	@echo "BlueBand Map development targets"
	@echo "  make doctor       Check the Ubuntu host without changing it"
	@echo "  make bootstrap    Pull pinned container images"
	@echo "  make test         Run every Linux-capable test suite"
	@echo "  make test-swift   Test portable Swift packages"
	@echo "  make test-rpk     Test and build the Band 10 RPK"
	@echo "  make test-lab     Test the protocol laboratory"
	@echo "  make test-vietmap-smoke Test provider smoke script with fake curl"
	@echo "  make vietmap-smoke-route One bounded Vietmap Route v4 request"
	@echo "  make vietmap-smoke-style One bounded Vietmap TileMap style request"
	@echo "  make test-handoff Test immutable POC handoff packaging"
	@echo "  make lint         Run local static checks"
	@echo "  make clean        Remove explicit generated project paths"

doctor:
	@bash tests/scripts/doctor.test.sh

bootstrap:
	docker compose pull swift node-rpk node-lab

test: test-perf test-swift test-rpk test-lab test-ios-metadata test-ios-syntax test-location-runtime test-vietmap-smoke test-handoff

.PHONY: test-ios-syntax
test-ios-syntax:
	docker compose run --rm swift bash -lc 'find /workspace/apps/ios/App /workspace/apps/ios/Adapters /workspace/apps/ios/Tests -name "*.swift" -print0 | xargs -0 swiftc -frontend -parse'

.PHONY: test-location-runtime
test-location-runtime:
	bash tools/ios/test-location-runtime.sh

test-swift:
	docker compose run --rm -e SWIFT_TEST_ARGS="$(SWIFT_TEST_ARGS)" swift bash -lc 'swift test $${SWIFT_TEST_ARGS}'

test-rpk:
	docker compose run --rm node-rpk bash -lc 'npm ci && npm test'

.PHONY: test-rpk-runtime
test-rpk-runtime:
	docker compose run --rm node-rpk node --test --test-concurrency=1 test/envelope-page.test.mjs

.PHONY: test-corridor
test-corridor:
	docker compose run --rm node-rpk node --test test/corridor-map.test.mjs

.PHONY: test-rpk-contract
test-rpk-contract:
	docker compose run --rm node-rpk node --test --test-concurrency=1 test/bundle-contract.test.mjs

test-lab:
	docker compose run --rm node-lab bash -lc 'npm ci && npm test'

test-ios-metadata:
	bash tools/ios/test-project-metadata.sh

test-vietmap-smoke:
	bash tests/scripts/vietmap-smoke.test.sh

vietmap-smoke-route:
	scripts/vietmap-smoke.sh route local/vietmap-service-key

vietmap-smoke-style:
	scripts/vietmap-smoke.sh style local/vietmap-tilemap-key

test-handoff:
	bash tests/scripts/prepare-poc-handoff.test.sh

lint:
	bash -n scripts/*.sh tests/scripts/*.sh tools/ios/*.sh
	bash tests/scripts/verify-no-secrets.test.sh
	bash tests/scripts/ios-build.test.sh
	scripts/verify-no-secrets.sh
	git diff --check

clean:
	docker compose run --rm node-rpk npm run clean
	rm -rf -- packages/BlueBandKit/.build apps/ios/BlueBandMap.xcodeproj tools/protocol-lab/.coverage

.PHONY: test-perf perf-report perf-packet test-gps-replay
test-perf:
	$(PYTHON) -m unittest discover -s tools/perf -p 'test_*.py'

perf-report:
	$(PYTHON) tools/perf/report.py "$(RUN)" $(if $(SESSION),--session "$(SESSION)")

perf-packet:
	$(PYTHON) tools/perf/packet.py "$(PACKET)"

test-gps-replay:
	$(MAKE) -C ../blueband-map-route-test test
