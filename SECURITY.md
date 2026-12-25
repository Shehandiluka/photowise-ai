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
- The app has no accounts or server. The only secret is the key to the paired computer, in the keychain, on this device only.
- It makes requests only to addresses on private networks, and only to a paired computer. Apple's Photos may fetch previews from the user's iCloud.
- SQL values are always bound, never built into the statement.

## PhotoWise Backup on the computer

- Answers only messages sealed with a paired phone's key. Everyone else gets "not found". It never hands out files.
- A pairing code works once, for 15 minutes, and a newer one ends it.
- File names are cleaned, so nothing can be written outside the chosen folder.
- Its page opens only on the computer itself, checks the Host header, and needs a token for every action.
- The firewall rule covers this one program and the local network only.
- The keys are in the user's own profile folder, readable by programs that run as that user.
- The program isn't code-signed yet, so Windows SmartScreen warns when it is first opened.

## Reporting a problem

Open a GitHub issue without personal photos or data, or write to Swift Labs.
