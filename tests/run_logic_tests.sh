#!/bin/sh
# Compiles Sources/BubbleLogic.swift with the tests (no Cocoa) and runs them.
cd "$(dirname "$0")/.." || exit 1
out="${TMPDIR:-/tmp}/touchbar-claude-logic-tests"
swiftc Sources/BubbleLogic.swift tests/LogicTests/main.swift -o "$out" && "$out"
