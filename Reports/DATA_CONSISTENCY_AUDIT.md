# Data consistency

## 1. 7,742 photos on Home, 7,614 in Storage

**Cause.** Not a wrong count, but confusing. Home counted screenshots as photos, and Storage listed them apart. The
screenshots of the app were also added to the library in between: 7,614 + 130 = 7,744, two more than on Home.

**Fix.** Storage shows a total and says that screenshots are listed apart. Its slices always add up to that total.

**Tests.** `testAllSlicesAddUp`. The simulator report compares the slices with PhotoKit's own count: 49 and 49.

## 2. Large files looked like space on the iPhone

**Cause.** 162 GB was the size of the originals, most of them possibly in iCloud.

**Fix.** The size is labelled as originals "wherever they are kept". Storage splits it into *On this iPhone* and *In
iCloud only*, as last checked, and shows the phone's free space separately.

**Limit.** PhotoKit has no property for where an original is. The app tries to read its first bytes with the network off.
This was tested only with local files.

## 3. Items counted twice

**Cause.** Group sizes were added up, so an item in two groups could count twice.

**Fix.** Totals count distinct items. An item has one category, and one year.

**Tests.** `testGroupTotalsCountDistinctAssetsAndKinds`, `testCategoriesAndYearsCountEachAssetOnce`.

## 4. "Exact: 1" in a library of 8,755

**Cause.** Exact means the same bytes, and originals in iCloud can't be compared byte by byte without downloading them.

**Fix.** Such pairs are shown as near duplicates marked *possible*. *Compare originals* downloads just those, when you ask.

## 5. ID papers and notes under Memes

**Cause.** Any picture without camera data and with some text counted as a meme.

**Fix.** Memes now need the look of one, and papers, tickets and photos of screens are ruled out first. You can still
correct a category, and corrections are kept.

**Tests.** Unit tests of the rules. Accuracy on real memes is not measured.

## 6. Savings

*Could be freed* counts only extra copies in exact and near groups, never similar shots. *Deleted* counts only what the
library confirmed is gone. Space returns once Recently Deleted is emptied.

## Database change

Version 2 only adds: `analysis.preview_edge`, `groups.level`, `groups.kind` and the table `video_signatures`. After the
update every item is checked again. Marks, reviews, corrections and history stay (`testUpgradeFromVersion1KeepsUserData`).

**Files.** `PhotoIndex.swift`, `LibraryQuery.swift`, `Grouping.swift`, `Classification.swift`, `StorageView.swift`, `DashboardView.swift`.
