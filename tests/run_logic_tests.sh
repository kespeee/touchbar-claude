#!/bin/sh
# Compiles Sources/BubbleLogic.swift and PanelLogic.swift with the tests (no Cocoa) and runs them.
cd "$(dirname "$0")/.." || exit 1
out="${TMPDIR:-/tmp}/touchbar-claude-logic-tests"
swiftc Sources/BubbleLogic.swift Sources/PanelLogic.swift tests/LogicTests/main.swift -o "$out" && "$out"
