# Contributing to Tubi Desk

Tubi Desk has a native SwiftUI macOS app and a WinUI 3 Windows implementation. For a change to user-facing behaviour, start with the [platform feature matrix](docs/platform-parity/FEATURE_MATRIX.md) and the [shared data contracts](docs/platform-parity/SHARED_DATA_CONTRACTS.md).

1. Specify the expected behaviour and any platform-specific differences.
2. Implement each affected version using its native controls and services.
3. Update the portable fixtures and both codec tests if the sharing contract changes.
4. Update the parity matrix and record any platform-specific checks that still need to run.
5. Keep GitHub release publication and code signing separate from ordinary CI.

Use British English for base copy. The [Windows testing guide](docs/windows/TESTING.md) distinguishes offline checks, Windows UI Automation and live Tubi tests. The README describes the existing macOS verification and release workflow.
