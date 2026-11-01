# macOS 27 Overflow Implementation Plan

> **For agentic workers:** Use superpowers:executing-plans to implement and verify each task in sequence.

**Goal:** Restore the existing folder workflow on macOS 27 using the system menu-bar overflow, with minimal controls and safe recovery.

**Architecture:** Preserve the current macOS 26 backend. Introduce a separate macOS 27 accessibility-based backend that verifies actual hosted items and overflow state before reporting success. Keep selection, folder panel, and settings shared; do not fabricate window IDs.

**Tech Stack:** Swift, AppKit, SwiftUI, Accessibility, CoreGraphics; no new dependencies.

**Spec:** `docs/superpowers/specs/2026-10-27-macos-27-design.md`

## Global Constraints

- Preserve existing selected IDs and existing macOS 26 behavior.
- Keep the UI simple: existing folder, edit/finish, and only actionable error/recovery information.
- Never claim folding, menu activation, or recovery without observing the actual state.
- Remove temporary reservations on failure, editing, or termination.
- Avoid continuous full accessibility scans; retain existing scan throttling and cache.
- Single display first; record unverified configurations and fail safely on ambiguous geometry.

## Review Focus

- A selected item is absent or the AX tree is incomplete: preserve selection and fail open.
- The system also overflows an unselected item: reject the layout and release reservations.
- A menu is cancelled or its owner exits: restore a usable expanded layout and clear transient state.
- Permission, display, or foreground-app menu changes during operation: revalidate or fail open.
- Multiple items from one app or multiple displays: do not confuse identities or click the wrong item.

## Tasks

### 1. Establish feasibility and observability

**Files:** `scripts/inspect-hosted-menu.swift`, `docs/verification.md`.

- [ ] Read MenuBarAgent accessibility windows, each hosted slot's frame, owner PID and control role; report errors separately from an empty bar, without modifying menu layout.
- [ ] Run the diagnostic on macOS 27.2 and correlate the Fold Menu button and current selected apps with the existing AX scan.
- [ ] Determine experimentally, with reversible changes, whether a controlled reservation can hide exactly the selected items while keeping the folder accessible. Restore the original state after each attempt.
- [ ] Record actual measured geometry and stop before shipping if identification or safe restoration cannot be established.

### 2. Hosted item discovery and safety policies

**Files:** `Sources/FoldMenu/HostedMenuSnapshot.swift`, `Sources/FoldMenu/HostedOverflowPolicy.swift`, `Tests/FoldMenuTests/HostedOverflowTests.swift`, `scripts/test.sh`.

- [ ] Write failing tests for incomplete snapshots, mismatched selection, unintended overflow, and valid contiguous selection.
- [ ] Implement a snapshot with explicit read failures and an overflow policy which accepts only verified matching selection.
- [ ] Run focused tests and the existing suite; preserve the macOS 26 path.

### 3. Folding and recovery

**Files:** `Sources/FoldMenu/HostedOverflowController.swift`, `Sources/FoldMenu/main.swift`, `Tests/FoldMenuTests/HostedOverflowTests.swift`.

- [ ] Write failing state-transition tests covering verified folding, timeout, permissions, editing and termination.
- [ ] Implement reversible, bounded space reservation based on task 1 measurements; enable only after verifying the observed layout.
- [ ] Verify live folding, editing, refolding and shutdown with the original selection unchanged. Fail open on mismatch.

### 4. Folder activation and minimal UI

**Files:** `Sources/FoldMenu/main.swift`, `Sources/FoldMenu/HostedOverflowController.swift`, `Tests/FoldMenuTests/HostedOverflowTests.swift`.

- [ ] Test ambiguous or vanished target, cancellation and menu close transitions.
- [ ] Show and identify the real item, perform supported AX action, observe actual menu, then restore the folded layout; never click an ambiguous target.
- [ ] Keep the existing compact folder and settings; show only a short actionable error if operation fails. Use cached app icons if live capture is unavailable.
- [ ] On at least three different apps, verify menu opens and closes, layout returns, pointer is restored, and selections remain unchanged.

### 5. Regression and documentation

**Files:** `README.md`, `docs/verification.md`.

- [ ] Run `bash scripts/test.sh`, `bash scripts/build.sh`, `git diff --check`, and validate signature.
- [ ] Record real macOS 27 test results, unsupported cases and macOS 26 regression scope without claiming untested scenarios.
