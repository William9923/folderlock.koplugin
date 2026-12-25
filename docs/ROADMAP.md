# Folder Lock: Features and Roadmap

This inventory reflects the current implementation. Roadmap items are candidates, not promises.

## Implemented

- **Lock and unlock folders** from File Manager's long-press menu. Setting a lock requires password confirmation; removing one requires the current password.
- **Inherited folder protection:** locking a parent also protects its descendants. Descendants are not separately locked unless explicitly added.
- **Guard folder navigation and book opening:** locked paths prompt for a password when entered from File Manager or when a book is opened from History, Collections, Search, or another folder.
- **Persistent lock registry:** lock entries are saved in KOReader settings; plaintext passwords are not stored.
- **In-app updater:** checks GitHub Releases, verifies the SHA-256 sidecar when available, stages an update with backup/rollback, and recovers interrupted updates on startup.
- **Folder Lock menu:** About, installed version, update check, preview-privacy opt-in, and management of explicitly locked folders. Listed locks require their folder password to remove and the list refreshes in place; inherited descendants are not duplicated.
- **Optional locked-preview hiding:** when enabled, native History, Collections, and File Search replace protected file previews with a generic locked row. The public `isPathLocked(path)` query lets other UI plugins implement their own presentation independently.
- **Attempt throttling:** three incorrect password attempts for a lock start a 30-second cooldown across access and lock removal. Further attempts show the remaining wait; cooldown state is in memory only.
- **Password storage:** use PBKDF2-HMAC-SHA1 with per-lock salts from `/dev/urandom` when KOReader crypto and secure randomness are available; migrate legacy DJB2 entries after successful access. The About screen reports the active storage mode. See the [migration spec](PASSWORD_STORAGE_SPEC.md).

## Current limitations

- This is a **KOReader UI privacy barrier**, not encryption. Files remain accessible outside KOReader, including over USB.
- When KOReader crypto or `/dev/urandom` is unavailable, new locks still use **DJB2**, a non-cryptographic hash. Existing DJB2 entries remain on that format until successfully authenticated on a supported runtime.
- Attempt-throttle counters and cooldowns reset when KOReader restarts; this slows casual repeated guessing but is not a robust brute-force defense.
- A master-password/setup flow is not implemented. Preview masking does not erase cached covers or metadata; the earlier Cover Cache Isolation implementation was removed in `0.5.0-alpha`.
- Third-party UI plugins must adopt the query API themselves; their previews are not hidden automatically.

## Later candidates

1. **Master password** — a broader configuration and recovery design; decide whether it replaces per-folder passwords before starting.
2. **Other-plugin integration** — choose a concrete KOReader plugin/workflow first; the current idea is too broad to implement well.
