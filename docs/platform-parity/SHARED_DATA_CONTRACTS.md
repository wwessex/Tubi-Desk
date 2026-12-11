# Shared data contracts

Catalogue identity is the Tubi route plus its catalogue ID, for example `movies/1234`. The optional locale, slug, query and fragment are outside the identity. URL validation requires HTTPS on the exact Tubi domain, without credentials or a non-standard port. The identity distinguishes films, series and episodes.

Portable backups use UTF-8 JSON with `format: "tubi-desk-library"`. Version 1 includes `titles`, `collections` and `savedViews`. Version 2 adds `watchNextTitleIDs`. Version 3 adds `viewingDiary`. Export uses version 2 when the diary is empty. Dates are Swift Codable's numeric seconds from 2001-01-01 00:00:00 UTC. Collection, view and viewing IDs are UUID strings. `collectionID`, `titleIDs`, `imdbID` and `titleID` spellings are significant. See the [Swift codec](../../Sources/TubiDesk/Library/LibraryBackup.swift) for field definitions and the 16,000,000-byte limit.

A merge retains local title name, URL and date, fills absent metadata, and joins favourite and watched flags with OR. Collections match by UUID first, then by case-insensitive trimmed name, and union memberships. Local saved view content wins by UUID, and an incoming pin can promote a local view. New views with colliding names receive deterministic numeric suffixes and remapped collection IDs. Queue order retains the local prefix and appends unseen IDs in backup order. Diary entries match by viewing UUID and keep local edits. Older formats leave absent data intact.

Website sessions, settings, credentials, ratings caches and Continue Watching belong to separate stores. Future shared-data changes need round-trip fixtures and compatibility checks in both languages.

The [JSON schema](../../Shared/Schemas/library-backup.schema.json) documents the wire shape. The runtimes enforce cross-record references, exact Tubi URL identity, the 16 MB cap and valid IMDb numbers when importing.
