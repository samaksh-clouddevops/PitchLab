# UI design exploration

## Directions evaluated

| Direction | Strength | Tradeoff for PitchLab |
|---|---|---|
| Apple Music Studio | Clear editorial hierarchy and inviting Home | Artwork and a durable multi-song catalog do not exist yet |
| Logic Pro Learning | Precise timeline, technical clarity, efficient workspace | Needs approachable entry points for new singers |
| Apple Learning Experience | Guided, low-pressure progression | Progress, achievements, and mastery data are not implemented |

## Decision

Use Logic Pro Learning for the Practice Studio and timeline, with a restrained Home entry point from Apple Music Studio. Keep learning guidance factual and lightweight until lesson completion data exists. Use a compact native toolbar switcher to keep the pitch timeline as the primary workspace; use system colors and controls, with custom drawing reserved for the pitch timeline.

## Rejected patterns

No invented song art, example scores, fake completion states, lock states, mastery percentages, or permanent inspector. No broad gradient surfaces or card grid. Current screens communicate the imported analysis and the evaluated takes that actually exist in this session.
