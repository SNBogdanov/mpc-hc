# Changelog

Changes in this fork of MPC-HC (`SNBogdanov/mpc-hc`) relative to upstream
`clsid2/mpc-hc`. Newest first. The commit hashes refer to the fork history.

## [Unreleased]

### Added

- Global boss keys: Options -> Keys -> "Global Boss Keys" makes the boss key
  and the new "Boss key restore" shortcut work while another application is
  active and in every running MPC-HC instance. The boss key hides and pauses
  the player, remembering its fullscreen or windowed mode; "Boss key restore"
  returns it to that mode and resumes playback if it was playing.
- Optional forced 1x playback for 50-60 fps videos: the advanced setting
  "Force 1x playback for 50-60 fps videos" plays such files at normal speed,
  locks speed changes while they play and restores the previous speed for the
  next file.
- Trusted playlist duration: a fixed total time taken from MediaInfo or a saved
  playlist can be shown instead of the filter graph's own duration. (`09901cfd2`)
- Background probe that waits for a paused file to become readable again before
  the long-pause reload rebuilds the graph. (`d48d02707`)

### Changed

- Resume after a long pause now probes the file first and reloads only once it
  answers, so the rebuild no longer blocks the UI on a stale network session.
  (`d48d02707`)
- A repeated playlist is no longer stopped after five failed opens. Every item is
  tried once, and playback stops only when a whole pass fails to open, with an
  on-screen notice. (`d48d02707`)
- x64 LAV ffmpeg is linked statically, so no MinGW runtime DLLs are shipped.
  (`56cae05db`)
- The platform toolset is forced through `MPCHC_FORCE_TOOLSET`. (`56cae05db`)
- Ignore rules were added for local build output, tooling and settings backups.
  (`56cae05db`)

### Fixed

- Editing the extension list of an enabled format category (e.g. Playlist) now
  registers all extensions in the edited list and removes the stale "Play" /
  "Add to MPC-HC playlist" registrations of extensions dropped from the list.
- "Add to MPC-HC playlist" from the Explorer context menu now shows the
  running-instance chooser when several players are open, just like running
  `mpc-hc64.exe /add <file>` from the command line, instead of always appending
  to the instance that COM happened to activate.
- Boss key restore now brings the restored window (fullscreen or windowed) to
  the foreground and gives it keyboard focus, including when another
  application was active when the restore key was pressed. Activation uses
  AttachThreadInput (with a temporary foreground lock timeout fallback) instead
  of injecting a synthetic Alt press, which could open and leave the player's
  menu bar active, especially when several instances were restored at once; the
  instances now serialize the activation so only the first restored player takes
  the foreground.
- `/add /play` on a playlist with loaded media now just appends the new items
  and keeps the current item playing (`/play` resumes it if paused or stopped)
  instead of jumping to the first or last item of the added list. The first
  added item is started only when nothing is loaded.
- A newly started instance (no running player or no window with the requested
  `/windowpreset:N`) opens `/add` files as a new playlist instead of appending
  them to the restored one.
- A repeated playlist whose every item is unopenable no longer loops through the
  list indefinitely. (`d48d02707`)
- The seek bar, OSD and LCD ranges use the graph's own duration again; the
  trusted duration is only the status bar total time, so the ranges stay in step
  with the live position. (`d48d02707`)
- The wait cursor is held across a whole run of failed opens instead of being
  shown again for each item. (`09901cfd2`)

[Unreleased]: https://github.com/SNBogdanov/mpc-hc/commits/develop
