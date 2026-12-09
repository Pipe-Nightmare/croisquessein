<div align="center">

# Pitwall

**Every agent on track. None of them running dry.**

A native macOS pit wall for AI coding agents.

<p>
    <img src="https://img.shields.io/badge/SwiftUI-native-FF2D78?style=flat-square&amp;labelColor=24292f" alt="SwiftUI native">
    <img src="https://img.shields.io/badge/macOS-14%2B-00C2FF?style=flat-square&amp;labelColor=24292f" alt="macOS 14 and later">
    <img src="https://img.shields.io/badge/status-planning-FFB000?style=flat-square&amp;labelColor=24292f" alt="Status: planning">
    <img src="https://img.shields.io/badge/licence-MIT-3DDC84?style=flat-square&amp;labelColor=24292f" alt="MIT licence">
</p>

[Documentation](docs/README.md) · [Design](SPEC.md) · [Roadmap](ROADMAP.md) · [Contributing](CONTRIBUTING.md)

</div>

---

Pitwall runs your backlog across AI coding accounts the way a pit wall runs a race: it sends
each agent out with one job, watches its usage, and brings it in before it runs dry, handing
the work to the next account without losing a line.

- **One config, every agent** — your rules and skills reach each CLI in the form it reads, proved by a canary.
- **Your own usage rules** — reserves, pacing and cooldowns on top of each provider's limits.
- **No lost work** — mechanical checkpoints and hand-offs when an account hits its limit.
- **A board worth watching** — the queue, the accounts and every live session, in colour.

### Planning preview

Nothing is built yet. The [specification](SPEC.md) is settled and the work is cut into
[slices](SLICES.md) arranged in [lanes](LANES.md), several of them open to contributors now:
see [CONTRIBUTING.md](CONTRIBUTING.md). A designed README, mark and app icon are slices of
their own.
