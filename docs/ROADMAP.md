# Folder Lock: Features and Roadmap

This inventory reflects the current `0.5.1` code and documentation. Roadmap items are candidates, not promises.

## Implemented

- **Lock and unlock folders** from File Manager's long-press menu. Setting a lock requires password confirmation; removing one requires the current password.
- **Inherited folder protection:** locking a parent also protects its descendants. Descendants are not separately locked unless explicitly added.
- **Guard folder navigation and book opening:** locked paths prompt for a password when entered from File Manager or when a book is opened from History, Collections, Search, or another folder.
- **Persistent lock registry:** lock entries are saved in KOReader settings; plaintext passwords are not stored.
- **In-app updater:** checks GitHub Releases, verifies the SHA-256 sidecar when available, stages an update with backup/rollback, and recovers interrupted updates on startup.
- **Folder Lock menu:** About, installed version, and update check.

## Current limitations

- This is a **KOReader UI privacy barrier**, not encryption. Files remain accessible outside KOReader, including over USB.
- Passwords currently use **DJB2**, a non-cryptographic hash; this is not suitable for protecting data against a determined attacker.
- There is **no limit or delay on repeated password attempts** (`TODO` in `main.lua`).
- Locks can only be managed from each folder's long-press menu; there is no overview of all locked folders.
- A master-password/setup flow is not implemented. Cover and metadata isolation is also not part of the current feature set; the earlier Cover Cache Isolation feature was removed in `0.5.0-alpha`.
- Integration with other KOReader plugins is not specified yet.

## Recommended next feature: Manage locks from the Folder Lock menu

This is the best next step: it is already listed as upcoming in the README and called out in `main.lua`, and it improves day-to-day usability without changing the existing lock model.

### Small first version

- Add **Manage locked folders** to the Folder Lock menu.
- List explicitly locked folder paths (not duplicate inherited entries).
- Let a user select a listed folder and remove its lock using the existing password prompt.
- Show a clear empty state when no folders are locked.

### Acceptance checks

- Empty registry shows the empty state.
- Every explicit lock appears once; inherited descendants are not presented as separate locks.
- Correct password removes the selected lock and refreshes the list.
- Wrong password or cancel leaves the registry unchanged.
- Removing a parent lock does not break the existing navigation and file-open checks.

## Later candidates

1. **Attempt throttling** — limit or slow repeated failed password attempts. Decide the recovery behavior before implementing a lockout.
2. **Stronger password storage** — replace DJB2 with a password-specific KDF and migrate existing registry entries safely.
3. **Cover/metadata privacy** — revisit the removed cache-isolation behavior if hiding titles, covers, and reading-state metadata is a product goal.
4. **Master password** — a broader configuration and recovery design; decide whether it replaces per-folder passwords before starting.
5. **Other-plugin integration** — choose a concrete KOReader plugin/workflow first; the current idea is too broad to implement well.
