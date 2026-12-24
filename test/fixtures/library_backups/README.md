# Library backups from shipped releases

Each zip is what that release's own Export Library command wrote, checked in
unchanged. `test/shipped_library_backup_cases.dart` restores every one with
today's build. Never regenerate or edit a zip to make a test pass: a player may
hold the same file.

| File | Built from | Flutter | Why this release |
| --- | --- | --- | --- |
| `icarus-4.0.1.zip` | commit `d43b14851` (4.0.1+55, before releases were tagged) | 3.41.1 | Oldest backup layout: folder icons by font code, no map or colour settings, lineups as a flat list |
| `icarus-4.6.2.zip` | `desktop-stable-v4.6.2+102` | 3.44.4 | Oldest tagged release with backups: folder icons by id, map and colour settings |
| `icarus-5.2.1.zip` | `desktop-stable-v5.2.1+112` | 3.44.4 | Last release that kept the library in Hive; has the dot opacity (from 5.0.0) and view cone opacity (from 5.2.0) |
| `icarus-6.1.0.zip` | `desktop-stable-v6.1.0+114` | 3.44.4 | Library read from the library store |

The content is made up and the same in all four: three folders, one inside
another and one empty, two strategies, a page with one of most kinds of item,
a lineup, two pictures, a map theme and a favourite agent.

## Adding a release

    git worktree add ../icarus-release <tag>
    cp tool/make_library_backup.dart ../icarus-release/tool/
    cd ../icarus-release && fvm flutter pub get
    ICARUS_BACKUP_OUT=$PWD/icarus-<version>.zip fvm flutter test tool/make_library_backup.dart

It fills a library and calls `exportLibrary()`, the method behind the menu
command, answering only the save dialog. The file as it stands runs on 6.1.0.
For the older three it needed that release's API:

- 5.2.1 and older: put the strategies and folders in the Hive boxes instead of
  the store, and define the signed-out `authProvider` override in the script.
- 4.6.2 and older: call `exportLibrary()` on `strategyProvider.notifier`, with
  no signed-out override. Leave out the two opacity settings, and join the
  picture folder's path by hand, as `strategyFolderPath` did not exist.
- 4.0.1: import `map_theme_provider.dart` for the theme and preference types,
  register `ColorAdapter` from `hive_ce_flutter`, and leave out the other
  preferences and both `sizeVersion`s.
