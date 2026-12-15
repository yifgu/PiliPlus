# Playback integration

- Enforce foreground-only playback at the native session boundary, not just in
  Flutter UI callbacks. Check delayed opens and play commands as well as pausing
  on lifecycle transitions. Returning to the foreground must not implicitly
  resume a foreground-only session.
- Keep playback events distinct from periodic snapshots. Native seeks must
  update shared progress bookkeeping, including the heartbeat baseline, without
  treating normal position updates as seeks or bypassing heartbeat throttling.
- Route shared controls and keyboard shortcuts through the active playback
  backend. Do not change only the Flutter mirror of native lock state. Await
  native unlock and orientation restoration before changing fullscreen state.
- Cover these invariants through the real entry points in regression tests:
  lifecycle callbacks and platform commands, native seek events, and keyboard
  events. A command-serialization test alone does not verify end-to-end state
  synchronization. Preserve mpv behavior when changing Media3 integration.
