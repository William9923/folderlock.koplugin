# Folder Lock: Features and Roadmap

This inventory reflects the current `0.5.1` code and documentation. Roadmap items are candidates, not promises.

## Implemented

- **Lock and unlock folders** from File Manager's long-press menu. Setting a lock requires password confirmation; removing one requires the current password.
- **Inherited folder protection:** locking a parent also protects its descendants. Descendants are not separately locked unless explicitly added.
- **Guard folder navigation and book opening:** locked paths prompt for a password when entered from File Manager or when a book is opened from History, Collections, Search, or another folder.
- **Persistent lock registry:** lock entries are saved in KOReader settings; plaintext passwords are not stored.
- **In-app updater:** checks GitHub Releases, verifies the SHA-256 sidecar when available, stages an update with backup/rollback, and recovers interrupted updates on startup.
- **Folder Lock menu:** About, installed version, update check, and management of explicitly locked folders. Listed locks require their folder password to remove and the list refreshes in place; inherited descendants are not duplicated.

## Current limitations

- This is a **KOReader UI privacy barrier**, not encryption. Files remain accessible outside KOReader, including over USB.
- Passwords currently use **DJB2**, a non-cryptographic hash; this is not suitable for protecting data against a determined attacker.
- There is **no limit or delay on repeated password attempts** (`TODO` in `main.lua`).
- A master-password/setup flow is not implemented. Cover and metadata isolation is also not part of the current feature set; the earlier Cover Cache Isolation feature was removed in `0.5.0-alpha`.
- Integration with other KOReader plugins is not specified yet.

## Later candidates

1. **Attempt throttling** — limit or slow repeated failed password attempts. Decide the recovery behavior before implementing a lockout.
2. **Stronger password storage** — replace DJB2 with a password-specific KDF and migrate existing registry entries safely.
3. **Cover/metadata privacy** — revisit the removed cache-isolation behavior if hiding titles, covers, and reading-state metadata is a product goal.
4. **Master password** — a broader configuration and recovery design; decide whether it replaces per-folder passwords before starting.
5. **Other-plugin integration** — choose a concrete KOReader plugin/workflow first; the current idea is too broad to implement well.
