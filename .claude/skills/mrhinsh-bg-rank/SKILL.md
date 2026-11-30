---
name: mrhinsh-bg-rank
description: Rank a list of board games (BGG ids or a club ranked.csv) with the personal rating model trained only on the operator's BGG ratings. Advisory and experimental: it has passed the ranking gate, not the accuracy gate, so present the result as an order, not as ratings. Each run is saved before play. Needs $env:BGG_API_KEY. Use for "would I like X or Y", "rank these games".
---

```powershell
./.agents/skills/mrhinsh-bg-rank/scripts/run.ps1 -Step rank -Games '<bgg ids, comma-separated, or a ranked.csv path>'
```

Full doc: `.agents/skills/mrhinsh-bg-rank/SKILL.md`.
