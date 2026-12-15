.PHONY: help install dev build test lint pack release-check release consumer-check test-runtime swift-check test-swift
help:
	@echo 'install dev build test lint pack consumer-check swift-check test-swift release-check test-runtime ENGINE=/absolute/probe; release is disabled; author-create PROJECT=path LANGUAGE=--javascript; author-check author-build author-pack PROJECT=path; author-test'
dev build test lint pack release-check release consumer-check test-runtime swift-check:
	@npm run $@
install:
	@node scripts/artifact-command.mjs install

.PHONY: lock-check
lock-check:
	@node tests/artifact-lock-check.mjs
	@node tests/artifact-process-group.mjs

.PHONY: author-create author-check author-build author-pack author-test
author-create:
	@node cli/index.mjs create "$(PROJECT)" $(LANGUAGE)
author-check author-build author-pack:
	@node cli/index.mjs $(patsubst author-%,%,$@) "$(or $(PROJECT),.)"
author-test:
	@node scripts/artifact-command.mjs author-test

test-swift:
	@bash scripts/test-swift.sh
