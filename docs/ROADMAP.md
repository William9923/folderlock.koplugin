# Folder Lock: Features and Roadmap

This inventory reflects the current implementation. Roadmap items are candidates, not promises.

## Implemented

- **Lock and unlock folders** from File Manager's long-press menu. Setting a lock requires password confirmation; removing one requires the current password.
- **Inherited folder protection:** locking a parent also protects its descendants. Descendants are not separately locked unless explicitly added.
- **Guard folder navigation and book opening:** locked paths prompt for a password when entered from File Manager or when a book is opened from History, Collections, Search, or another folder.
- **Persistent lock registry:** lock entries are saved in KOReader settings; plaintext passwords are not stored.
- **In-app updater:** checks GitHub Releases, verifies the SHA-256 sidecar when available, stages an update with backup/rollback, and recovers interrupted updates on startup.
- **Folder Lock menu:** About, installed version, update check, and management of explicitly locked folders. Listed locks require their folder password to remove and the list refreshes in place; inherited descendants are not duplicated.
- **Attempt throttling:** three incorrect password attempts for a lock start a 30-second cooldown across access and lock removal. Further attempts show the remaining wait; cooldown state is in memory only.
- **Password storage:** use PBKDF2-HMAC-SHA1 with per-lock salts from `/dev/urandom` when KOReader crypto and secure randomness are available; migrate legacy DJB2 entries after successful access. The About screen reports the active storage mode. See the [migration spec](PASSWORD_STORAGE_SPEC.md).

## Current limitations

- This is a **KOReader UI privacy barrier**, not encryption. Files remain accessible outside KOReader, including over USB.
- When KOReader crypto or `/dev/urandom` is unavailable, new locks still use **DJB2**, a non-cryptographic hash. Existing DJB2 entries remain on that format until successfully authenticated on a supported runtime.
- Attempt-throttle counters and cooldowns reset when KOReader restarts; this slows casual repeated guessing but is not a robust brute-force defense.
- A master-password/setup flow is not implemented. Cover and metadata isolation is also not part of the current feature set; the earlier Cover Cache Isolation feature was removed in `0.5.0-alpha`.
- Integration with other KOReader plugins is not specified yet.

## Later candidates

1. **Persistent attempt-throttle state** — retain failed-attempt counts and cooldown deadlines across KOReader shutdown/restart. Design persistence and clock-recovery behavior separately; this is intentionally outside the current implementation.
2. **Cover/metadata privacy** — revisit the removed cache-isolation behavior if hiding titles, covers, and reading-state metadata is a product goal.
3. **Master password** — a broader configuration and recovery design; decide whether it replaces per-folder passwords before starting.
4. **Other-plugin integration** — choose a concrete KOReader plugin/workflow first; the current idea is too broad to implement well.
