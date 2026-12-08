# Notes for Claude

See `AGENTS.md` for the operating guide.

## Martin's game preferences

Stated directly by Martin. These outrank any model prediction.

- **Dislikes:** Mansions of Madness, A Feast for Odin. Never recommend them as club votes or
  purchases, whatever they score.
- **Not his type (by look, unplayed):** Dark Omen (club nomination, 2026-10-21).
- **Looks interesting (unplayed):** ZhanGuo (club nomination, 2026-10-21).

## Operating notes

- Writes to BGG go only through the repo's scripts, never through a browser session. If a script
  can't do it, fix or add the script first.

- Club sign-up sheet: the Drive connector `read_file_content` can return only the sheet layout,
  without cell values. Fallback: export the tab as CSV with
  `https://docs.google.com/spreadsheets/d/<driveFileId>/gviz/tq?tqx=out:csv&headers=0&sheet=Sign%20Up%20Here`,
  then turn each row into a `| a | b | ... |` line (keep empty cells) for `-SheetDumpPath`.
  `signUpTabGid` in `systems/prediction/club-nominations/config.json` actually points at the
  Vote Stats tab.
- If Docker Desktop is not running, start the native MCP server:
  `./tools/bgg-mcp/bgg-mcp.exe -mode http -port 8080`.
