<div align="center">

# Croisquessein

A native macOS dispatcher for AI coding agents.

<p>
    <img src="https://img.shields.io/badge/SwiftUI-native-FF2D78?style=flat-square&amp;labelColor=24292f" alt="SwiftUI native">
    <img src="https://img.shields.io/badge/macOS-14%2B-00C2FF?style=flat-square&amp;labelColor=24292f" alt="macOS 14 and later">
    <img src="https://img.shields.io/badge/status-planning-FFB000?style=flat-square&amp;labelColor=24292f" alt="Status: planning">
    <img src="https://img.shields.io/badge/licence-MIT-3DDC84?style=flat-square&amp;labelColor=24292f" alt="MIT licence">
</p>

[Documentation](docs/README.md) · [Design](SPEC.md) · [Roadmap](ROADMAP.md) · [Contributing](CONTRIBUTING.md)

</div>

---

Croisquessein runs your backlog across AI coding accounts. It gives each agent one job, tracks
its usage, and stops it before the account reaches its limit, then hands the work to another
account.

- **Shared config:** your rules and skills are written in the format each CLI reads, and a canary
  check confirms each CLI loaded them.
- **Usage rules:** reserves, pacing and cooldowns on top of each provider's limits.
- **Checkpoints and hand-offs:** when an account reaches its limit, the session is checkpointed
  and the work moves to another account.
- **Board:** one window shows the queue, the accounts and every live session.

### Planning preview

Nothing is built yet. The [specification](SPEC.md) is settled and the work is cut into
[slices](SLICES.md) arranged in [lanes](LANES.md), several of them open to contributors now:
see [CONTRIBUTING.md](CONTRIBUTING.md). A designed README, mark and app icon are slices of
their own.
