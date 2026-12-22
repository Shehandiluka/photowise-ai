# V2 redesign

Also covers `UI_UX_REDESIGN_REPORT.md`. Every screen was looked at after the change, on simulator screenshots.

The idea: a photographer's contact sheet. A green pencil ring means keep, a red cross means delete. Colour is otherwise
kept for actions and data.

| Screen | Problem in v1.0.0 | Now |
|---|---|---|
| All | A large empty space above every title | Title and buttons share one line |
| Home | Long lists of equal weight | Totals first, then what could be freed, then *Worth a look*, shortcuts and a chart by year |
| Clean | Plain list | Cards in three sections, with the number of groups and the size of the extras |
| Review | One picture filled the screen, so pairs couldn't be seen together | Always side by side, with a confidence label and the reason for the recommendation |
| Compare | Soft pictures | Full-size pictures with shared zoom. Videos play in place |
| Library | Blurry grid | Sharp grid, search, filters, a full-screen viewer and details |
| Storage | Totals that seemed to disagree with Home | One total, where the originals are, savings, and the phone's free space |
| Settings | | iCloud previews, access page, device check |
| Delete | The selection bar covered buttons | A slim bar. The delete sheet lets you take items out |

**Design system.** `Theme.swift` holds colours, type, spacing, corner radius and motion. `ContactFrame.swift` holds cards,
rows, tags, picture frames, placeholders and the pencil marks.

**Kept.** Every v1.0.0 feature is still there.

**Tests.** The UI journey opens every tab and the review, compare, viewer, delete and settings screens. A second run uses
dark mode with large text.

**Still open.** Smoothness on a phone, VoiceOver by ear, landscape, and the smallest iPhone sizes.
