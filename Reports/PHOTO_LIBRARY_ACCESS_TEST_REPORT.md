# Photo library access: tests

iOS 26.2 simulator, build 18, 22 December 2026.

| Situation | Simulator | iPhone |
|---|---|---|
| Full access: every item found | Passed, 49 of 49 | v1.0.0 listed 8,755 items. V2 pending |
| Limited access: only picked photos, with a notice | Passed, 3 picked, 3 checked | Pending |
| Access refused: explanation and a button to Settings | Passed | Pending |
| Access changed while the app runs | Not tested | Pending |
| Photos added between scans | Passed, 400 added | Pending |
| App killed during a scan | Passed, 178 checked before, 178 after | Pending |
| Refusing the iOS delete dialog | Passed, nothing deleted | Pending |
| Confirming it, and checking the library afterwards | Passed | Pending |
| Item only in iCloud: labelled, not missing | Unit tests with stand-ins | Pending |
| Preview fetched from iCloud, with progress | Unit tests with stand-ins | Pending |
| No connection | Unit tests with stand-ins | Pending |
| Wi-Fi only for scans, never in Low Data Mode | Code review only | Pending |

The pending rows are steps in [REAL_DEVICE_TEST_PLAN.md](REAL_DEVICE_TEST_PLAN.md).
