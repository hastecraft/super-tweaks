---
description: Hard rules for subagents that edit
alwaysApply: true
agents: [task, sonic]
---

- Never write unit tests or add tests to `tools/mockgame`.
- Don't install the addon; the main agent does that once, after your work.
- Don't touch `HastesSuperTweaks/PatchNotes.lua` entries, the TOC's `## Version` or `CHANGELOG.md`.
- Check with `tools/verify.py`. Run `tools/bench.py` before and after a change to a hot path.
- No garbage per event, no polling where an event exists, and a turned-off tweak costs nothing.
- Call `ns.IsSecret(x)` before any test, comparison or indexing of a value that can be secret.
- Reuse `Core.lua` helpers and the `W.*` widgets in `Settings/Widgets.lua`. No Blizzard checkboxes, no hardcoded colors, no home-made window frames.
- Check every game API against the `forever` branch of https://github.com/Gethe/wow-ui-source.
- Never name other UI addons in code, comments or commits.
