#!/bin/bash
set -euo pipefail
command mkdir -p .build
command swiftc swift/Protocol.generated.swift tests/main.swift -o .build/protocol-tests
command .build/protocol-tests fixtures/contract.json
