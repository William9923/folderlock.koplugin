# Stronger Password Storage: Migration Spec (Draft)

**Status:** implemented in code; physical-device and support-matrix checks remain.

## Goal

Replace the registry's DJB2 password values with a password-specific KDF, while keeping locks created by older plugin versions usable. A plugin update must never silently remove a lock, change its password, or require the password to be re-entered just to start KOReader.

This remains a KOReader UI privacy barrier, not file encryption. A stronger stored verifier does not protect files from access outside KOReader.

## What exists today

- `settings["locks"]` maps normalized folder paths to DJB2 hash strings.
- New locks are hashed in `util/folderlock_hasher.lua`.
- Both folder-access prompts and lock-removal prompts compare the entered password to that hash.
- The plugin has no plaintext password to re-hash on startup or during installation.

Therefore existing entries **cannot be upgraded offline**. They must continue to verify with DJB2 until the user next enters the correct password. At that successful authentication, the plugin can derive and save a modern verifier from the password already in memory. Users who never authenticate an old lock will keep its legacy verifier until they do.

## Proposed design

- **New entries:** at plugin initialization, detect whether `require("ffi/crypto")` succeeds and exposes `pbkdf2_hmac_sha1`, and whether `/dev/urandom` can provide secure bytes. Store a self-describing verifier with a random per-entry salt, KDF name, cost parameters, and derived key only when both capabilities exist. Otherwise use the legacy DJB2 storage/authentication path so locks remain usable. Never use `math.random` for salts.
- **Legacy entries:** keep accepting the current DJB2 string representation. After successful legacy authentication, try to persist a modern verifier for only that entry when both the KDF and secure random source are available. If either is unavailable, or migration/persistence cannot be confirmed, retain the legacy verifier and still allow the authenticated action. Retry silently on a later successful authentication; never warn the user or lock them out because migration failed.
- **Current entries:** verify using the parameters stored with that entry. Do not silently downgrade an unknown or malformed modern record to DJB2.
- **KDF:** use KOReader's existing PBKDF2-HMAC-SHA1 API when `ffi/crypto` is available. The current starting cost is 75,000 iterations, targeting roughly 100 ms per verification; this is a benchmark starting point, not yet validated on the slowest physical device.
- **Salt:** read 16 random bytes from `/dev/urandom`; if salt generation or KDF fails, don't create a modern verifier. Salt is not secret. Confirm this source on the intended device support matrix before release.
- **Cost:** target about 100 ms for one password verification on the slowest supported e-reader. Benchmark to tune the KDF cost; this is local CPU work, not network latency. Store the cost in each verifier so it can be changed later. Validate stored iteration counts against fixed bounds (10,000–1,000,000), independent of the current generation cost, so future tuning does not invalidate existing records.

The serialized shape is intentionally undecided until the KOReader LuaSettings format and compatibility are checked. It must be distinguishable from legacy decimal DJB2 strings and must preserve the existing path-to-entry registry model.

### Initial codebase compatibility check

The vendored KOReader checkout is `v2026.03`. Its `ffi/crypto` wrapper exposes `pbkdf2_hmac_sha1`, but not PBKDF2-HMAC-SHA-256 or a random-bytes function. The implementation uses the exposed PBKDF2-HMAC-SHA1 function and `/dev/urandom` for salt. The plugin repo does not document a minimum KOReader version or device support matrix, so confirm both capabilities on intended targets before release. If crypto is missing, verify legacy DJB2 entries and use DJB2 for new locks. If a versioned modern entry is loaded without crypto support, fail closed with an unsupported-crypto message rather than reporting a wrong password.

LuaSettings also needs care for migration success detection: `saveSetting` only changes the in-memory table. `flush()` calls `util.writeToFile` but ignores its return value and returns the settings object; `util.writeToFile` can return an open error and does not check the file write/close results. So a successful-looking `flush()` return is not proof that the new verifier reached disk. Implementation must establish a reliable persistence check before considering the legacy value retired.

## Step-by-step plan and verifiable outcomes

### 1. Inventory compatibility and crypto primitives

Check real registry files produced by released versions, KOReader's LuaSettings read/write behavior, supported target versions, `ffi/crypto` availability, and `/dev/urandom` availability. Do not alter user data.

**Verify:** record representative legacy values from a fixture; confirm an old plugin fixture loads in the new code path; verify that devices with `ffi/crypto` use PBKDF2-HMAC-SHA1 and devices without it continue with legacy DJB2.

### 2. Define and test the verifier format

Use the versioned PBKDF2-HMAC-SHA1 record with 32-byte derived key, 16-byte salt, and stored iteration count. Tune the starting 75,000 iterations against the 100 ms target on physical devices. Define strict validation and behavior for unknown versions, malformed fields, and unavailable crypto.

**Verify:** deterministic test vectors for the selected KDF; distinct salts produce distinct stored records for the same password; correct password verifies and wrong password does not; malformed and unknown records fail closed without expensive/unbounded work.

### 3. Hash newly created locks with the new format

Change the shared hasher/verification API and the lock-creation path so new locks use the modern verifier when `ffi/crypto` is available, and legacy DJB2 only when it is unavailable. Keep the existing empty-password validation. If crypto is available but a secure salt or KDF cannot be generated, fail lock creation rather than silently storing a weak verifier.

**Verify:** unit tests cover both crypto-present and crypto-unavailable paths; a modern verifier is versioned, salted, and does not contain the plaintext; end-to-end legacy lock authentication migrates and persists; inspect the saved registry fixture.

### 4. Preserve and lazily migrate legacy locks

Verification must explicitly recognize the old DJB2 representation. On a correct legacy password, derive a modern verifier and replace only the matched registry entry. Never attempt a bulk migration at startup: the raw password is unavailable. A failed password must leave the registry unchanged.

**Verify:** seeded DJB2 fixture opens with its existing password; wrong password leaves the exact old entry intact; correct password opens and persists a modern verifier; other lock entries are byte-for-byte/value-for-value unchanged. Include the current legacy hash implementation's known vectors as regression fixtures.

### 5. Cover every password-verification path

Route both access prompts and lock-removal prompts through the same format-aware verification/migration logic. Preserve current cooldown behavior, cancellation behavior, and the rule that lock removal happens only after successful verification.

**Verify:** end-to-end tests cover legacy authentication through access and lock removal, and modern verification through access; removing a legacy lock must not leave a migration record behind; inherited locks still use the entry for the explicitly locked ancestor.

### 6. Handle persistence and crypto failures without lockout or silent weakening

If random generation/KDF fails, do not create or overwrite a verifier. If migrating an existing entry cannot be persisted or persistence cannot be confirmed, retain the legacy verifier and allow the already-authenticated action. Fail silently from the user's perspective and retry migration at a later successful authentication. Do not claim migration succeeded until the modern verifier is confirmed on disk. Because LuaSettings currently does not reliably report write failures, determine a safe persistence check or narrowly improve the storage path without risking the registry.

**Verify:** injected CSPRNG/KDF/save failures leave existing entries usable and unchanged; a failed migration emits no user-facing warning and is retried on the next correct password; no unknown-format entry is accepted via legacy fallback; no migration failure deletes a lock.

### 7. Release and user-facing behavior

Document that existing locks remain usable and upgrade after a successful password entry, not simply on download/restart. Mention that inactive legacy entries remain weak until authenticated. No forced reset or bulk conversion in this feature.

**Verify:** upgrade test starts with a release-format registry, installs/loads the new plugin, and confirms the lock remains usable; after successful auth the registry contains the modern verifier. Run unit tests, simulator end-to-end tests, and lint before release.

## Rollout rules

- Never clear, rename, or rebuild the `locks` table as part of this feature.
- Do not require all passwords to be reset for plugin installation.
- Do not silently accept plaintext, unknown formats, or malformed modern records.
- Keep legacy verification only as long as needed for old entries; remove it only in a separately announced breaking migration after the project has a recovery plan.

## Explicitly out of scope

File encryption, master passwords, password recovery/reset UX, persistent attempt throttling, cover/metadata privacy, and an automatic background migration. Those need separate product decisions.

## Decisions settled

- **Latency target:** about 100 ms per verification on the slowest supported device. This is measured local computation, not network latency. 75,000 PBKDF2-HMAC-SHA1 iterations is the initial setting; physical-device calibration remains to be done.
- **Migration failure:** no warning and no lockout. Allow the already-authenticated action, retain the old verifier unless the modern verifier is confirmed persisted, then retry silently after a later correct authentication.
- **Persistence check:** LuaSettings' current `flush()` return is not a reliable success signal (see the compatibility check above); implementation must solve this before retiring a legacy value.

## Remaining open decision

1. What KOReader versions/devices does the plugin intend to support? The repo has no stated minimum/support matrix, and the vendored `v2026.03` checkout alone does not prove `ffi/crypto` and `/dev/urandom` are available on every intended target.
