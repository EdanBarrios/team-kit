# team-kit UI: design system

## Brief

- **What:** the live team page for a hackathon team where each person runs their own coding agent.
- **Who:** the team, glancing at it between prompts; judges watching it on a projector; people seeing screenshots.
- **Its one job:** show, at a glance, where every agent is working, what's moving between them, who has seen
  what, and what needs a human.
- **The memorable thing:** the map. The codebase is drawn as a place: areas are islands of glass on a dark
  floor, interfaces are paths between them, agents sit where they're editing, and messages travel as light.
  Everything else stays quiet.

## Anchor references

- **Look:** "Lifestats": dark frosted glass over a deep blue room, soft lamp light, desaturated panels, two
  accents. When in doubt, look like that.
- **Layout:** the classroom seating map (map in the middle, roster at the side, detail panel on select) and
  "Golfio" (the spatial view is the foundation, data floats over it).
- **Data:** the financial and "OpsPulse" dashboards for headline numbers, small charts and tables.

## Tokens (source of truth: `tokens.css`)

| Role | Value | Notes |
|---|---|---|
| Floor | `#0b1726` → `#12273b` | Deep night blue, never black |
| Lamp light | warm `#e9c53a` at 7%, cool `#4f9fd8` at 9% | Two soft radial lights on the floor, fixed; not decoration on panels |
| Glass 1 / 2 / 3 | white at 5% / 8% / 12%, blur 28px | 1 = islands on the map, 2 = panels, 3 = selected / raised |
| Glass edge | white at 14% top edge, 6% elsewhere | The only border style |
| Ink | `#eef2f6` / `#b4c0cd` / `#8796a7` | Primary / secondary / muted, all ≥ 4.5:1 on glass 2 |
| People | blue `#3987e5`, orange `#d95926`, aqua `#199e70` | Validated together (dataviz, dark, all pairs). Avatars always carry initials too. A 4th person gets a silver ring. |
| Needs a human / stale | `#e9c53a` | Reserved. Always with an icon and words. |
| Done / passing | `#7bd389` | Reserved. Always with an icon and words. |
| Failing | `#f2766b` | Reserved. Rare. Always with an icon and words. |
| Messages | white light | Pulses on paths. Never a person's color. |

**Type:** Manrope for everything. Big numbers in weight 300 with tabular figures; headings 600; body 400.
JetBrains Mono only for real code identifiers (file paths, fact ids like `results.score@2`), never for labels.

**Scale:** 12 / 13 / 15 / 18 / 24 / 32 / 56. Line length under 80 characters.

**Radius, by level:** window 28, panel 20, island 24, row 12, avatar round, status chip 8. Never one radius
for everything.

**Spacing:** 4px base; panels pad 20, gaps 16, rows 12.

## Layout: Live

```
┌──┬──────────────────────────────────────────────────────────────┬──────────────┐
│◉ │ Project name               1h 18m left   ships  contract  …  │              │
│◎ ├──────────────────────────────────────────────────────────────┤ Needs a      │
│▣ │                                                              │ human        │
│  │     [ scorer/ ]━━━━━ results.score@2 ━━━━━[ web/ ]           │              │
│  │        (A)  ·                                  (B)(E)        │──────────────│
│  │            ╲                                                 │ People       │
│  │             [ sandbox/ ]━━━━ sandbox.fork@3 ━━[ orchestrator/ ]              │
│  │                 (K)                                          │              │
│  ├──────────────────────────────────────────────────────────────┴──────────────┤
│  │ ▁▂▅▃▁▇▂▁▃▅  timeline: drag to replay                                         │
└──┴─────────────────────────────────────────────────────────────────────────────┘
```

Left-aligned throughout. The map gets the most space; the right column is two stacked panels.

## Principles

1. **The map is the hero.** Spend boldness there; panels are calm, flat glass.
2. **Glass needs something under it.** Panels sit over the map and the lit floor, never over flat color.
3. **Readable first.** Text on glass meets 4.5:1. If blur makes text hard to read, raise the glass level.
4. **Color means something.** People colors identify people; yellow, green and coral mean state. Nothing
   else gets color.
5. **Real data, densely.** No round placeholder numbers, no empty panels.

## Don't (the critique checklist for every screenshot)

- Cards for everything; identical rounded boxes in a grid.
- Gradients or glows as decoration. Light comes only from the two floor lamps and from messages.
- One radius on everything; huge radii on small things.
- An icon on every label. Icons only in the nav rail and on status.
- Pills and badges with no state behind them.
- ALL-CAPS eyebrow labels; "A · B · C" meta strings; "→" on links; monospace for labels.
- Accenting one word in a heading.
- Text that's hard to read over blur.
- A second accent family, or a person color used for anything but that person.
- Fade-and-slide entrances on every section. One motion only: messages traveling on the map.
- Fake round numbers and empty states with no direction.
