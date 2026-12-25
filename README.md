# folderlock.koplugin

## Overview

`folderlock.koplugin` adds password protection to folders in KOReader's File Manager, so locked folders ask for a password before they can be opened.

## Demo / Screenshot

![Folder Lock menu entrypoint](docs/screenshots/menu-entrypoint.png)

*Screenshots of the full workflow are in the [Usage](#usage) section below.*

## Philosophy & Scope

folderlock.koplugin is designed to be a privacy barrier, not a software fortress. Its primary goal is to keep casual snoopers (friends, family, or kids) out of specific folders with zero configuration overhead, while ensuring your library remains fundamentally safe.

**Intuitively Native:** No complex dashboards. It integrates seamlessly into KOReader's existing long-press menus and standard keyboard prompts.

**Fail-Safe Security:** Your files are never encrypted or modified. This eliminates any risk of file corruption or permanent lockouts if the plugin is uninstalled or encounters an error.

**Invisible Performance:** Completely event-driven. It uses lightweight path-matching logic that won't drain your e-reader's battery or slow down navigation.

⚠️ **Note on Security:** This is an application-level UI lock. It blocks access entirely within KOReader, but files will still be visible normally if you connect your e-reader to a computer via USB.

## Features

- Lock any folder directly from FileManager's long-press context menu
- Remove a folder lock from the same long-press menu
- Password prompt when opening locked folders
- **Stronger password storage where supported:** salted PBKDF2-HMAC-SHA1 with `/dev/urandom`; existing DJB2 entries migrate after successful access. If KOReader crypto or secure randomness is unavailable, new locks use legacy DJB2. The About screen shows the active mode.
- Parent locks cascade to subfolders automatically
- **Auto-update** — check for and install new versions from inside KOReader (**Folder Lock → Check for updates**)
- **File-level access protection** — opening a book that lives inside a locked folder from History, Collections, File Search, or another folder prompts for the folder password before the book opens.
- **Optional locked-preview hiding** — Folder Lock can replace titles, covers, and reading-state details with a generic **Locked** row in KOReader History, Collections, and File Search. This is off by default; changing it requires a restart. Other UI plugins can independently use the path-lock query API.

## Installation

1. Download the latest `folderlock.koplugin-*.zip` from the [Releases](https://github.com/William9923/folderlock.koplugin/releases) page.
2. Extract the archive.
3. Copy the `folderlock.koplugin/` folder into your KOReader `plugins/` directory.
4. Restart KOReader.

### Updating

Once installed, you can update from inside KOReader:

1. Open the menu → **Folder Lock** → **Check for updates**.
2. If a new version is available, confirm the install.
3. Restart KOReader when prompted.

## Usage

### Locking/Unlocking a folder

Lock or unlock a folder directly from FileManager's long-press menu:

1. In FileManager, long-press a folder.
2. Tap **Lock folder** (if the folder is unlocked) or **Remove Lock** (if the folder is locked).

   ![Long-press lock](docs/screenshots/long-press-lock-folder.png)
   ![Long-press unlock](docs/screenshots/long-press-unlock-folder.png)

3. Enter your password and confirm (lock) or enter your password (unlock).

Parent locks cascade to subfolders automatically. To open a subfolder of a locked parent, enter the parent's password; the subfolder itself is not locked unless you lock it separately.

### Accessing locked files from History, Collections, or Search

Books inside a locked folder remain protected even when they appear in other places:

1. Open **History**, a **Collection**, or **File Search**.
2. Tap a book that is stored inside a locked folder.
3. Enter the password for the folder that contains the book.
4. The book opens after the password is accepted.

If you cancel the password prompt, the book does not open.

### Hiding previews for locked files

Open **Folder Lock → Hide previews for locked folders**, enable it, and restart KOReader. History, Collections, and File Search then show a generic locked row for protected files; long-press book details are unavailable for those rows. This setting affects Folder Lock's KOReader list integration only. Other UI plugins must opt in separately through the [plugin integration API](#plugin-integration).

This only changes what those screens display. It does not erase cached covers or metadata, encrypt files, or hide them outside KOReader. Generic rows still reveal that a locked item exists and may retain its list position; this is preview masking, not complete metadata isolation.

## Plugin integration

Other KOReader plugins can query whether a path is protected and choose how to hide its preview:

```lua
local folder_lock = self.ui.folderlock
if folder_lock and folder_lock:isPathLocked(file_path) then
	-- Render a generic locked item; keep file_path for the open action.
end
```

`isPathLocked` accepts a file or folder path, includes inherited locks, and never prompts for a password. It reports lock state regardless of Folder Lock's own preview settings; each UI integration controls its presentation independently.

## Roadmap

See [docs/ROADMAP.md](docs/ROADMAP.md) for implemented features, current limitations, and prioritized candidates.

## License

This project is licensed under the GNU Affero General Public License v3.0. See the [LICENSE](LICENSE) file for details.
