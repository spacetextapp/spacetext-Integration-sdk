.PHONY: help install dev build test lint pack release-check release consumer-check test-runtime swift-check
help:
	@echo 'install dev build test lint pack consumer-check swift-check release-check test-runtime ENGINE=/absolute/probe; release is disabled'
dev build test lint pack release-check release consumer-check test-runtime swift-check:
	@npm run $@
install:
	@node scripts/artifact-command.mjs install

.PHONY: lock-check
lock-check:
	@node tests/artifact-lock-check.mjs
	@node tests/artifact-process-group.mjs
