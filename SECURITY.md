# Security

## Deleting

`DeletionManager` is the only code that can delete. It requires a `DeletionConfirmation`, which is created from the exact
plan the user saw.

1. The selection is checked against the live library. Missing, locked and edited items are left out.
2. Favorites, hidden items, recent items and last copies each need their own acknowledgement.
3. The plan is checked again at the moment of deletion. If a warning is new, or an item changed, nothing is deleted.
4. iOS shows its own confirmation. The app cannot skip it.
5. The library is asked what is really gone. Only that is reported as deleted.

Nothing is ever selected without a tap. "Keep recommended" leaves out favorites, hidden, recent and undated items.

## Data

- The index is stored with `completeUntilFirstUserAuthentication` protection and is excluded from backups.
- Logs contain counts and states only.
- The app has no credentials, accounts, tokens or server, and makes no network requests of its own. Apple's Photos may fetch previews from the user's iCloud.
- SQL values are always bound, never built into the statement.

## Reporting a problem

Open a GitHub issue without personal photos or data, or write to Swift Labs.
