<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/brand/croisquessein-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/brand/croisquessein-light.png">
  <img src="docs/brand/croisquessein-light.png" alt="Croisquessein's pit-lane C: a pink track curled into a C with one blue car in its gap" width="112" height="112">
</picture>

# Croisquessein

**Every agent on track. None of them running dry.**

A native macOS dispatcher for AI coding agents.

<p>
    <img src="https://img.shields.io/badge/SwiftUI-native-F0206E?style=flat-square&amp;labelColor=221A5A" alt="SwiftUI native">
    <img src="https://img.shields.io/badge/macOS-14%2B-00C2FF?style=flat-square&amp;labelColor=221A5A" alt="macOS 14 and later">
    <img src="https://img.shields.io/badge/status-in%20development-FF6B35?style=flat-square&amp;labelColor=221A5A" alt="Status: in development">
    <img src="https://img.shields.io/badge/licence-MIT-3DDC84?style=flat-square&amp;labelColor=221A5A" alt="MIT licence">
</p>

[Documentation](docs/README.md) · [Design](SPEC.md) · [Roadmap](ROADMAP.md) · [Lanes](LANES.md) · [Contributing](CONTRIBUTING.md)

</div>

---

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/banner-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/banner-light.png">
  <img src="docs/images/banner-light.png" alt="The Croisquessein mark and its line beside four columns of coloured cards, a hint of the board" width="100%">
</picture>

Croisquessein runs your backlog across AI coding accounts. It gives each agent one job, tracks
its usage, and stops it before the account reaches its limit, then hands the work to another
account. The bookkeeping is code, so tokens are spent only on the work itself.

- **Shared config:** your rules and skills are written in the format each CLI reads, and a canary
  check confirms each CLI loaded them.
- **Usage rules:** reserves, pacing and cooldowns on top of each provider's limits.
- **Checkpoints and hand-offs:** when an account reaches its limit, the session is checkpointed
  and the work moves to another account.
- **Board:** one window shows the queue, the accounts and every live session.

Version 1 drives Claude Code and Codex through their own CLIs.

### Development preview

The first pieces are built and tested against fixtures: the app and its background service, the
Claude Code and Codex adapters with their clean stop, config rendering with canaries, a worktree
and snapshots per item, the usage rules (cooldowns, reserve, weekly pacing and resets), and the
board drawn from a fixture queue. Croisquessein does not yet dispatch real work. The picture above is a designed banner; a capture of the running board
replaces it once the board shows live sessions.

### Contributing

1. Pick a slice marked ready in [LANES.md](LANES.md). The DESIGN lane needs no Swift.
2. Say you are taking it: open an issue titled `S-NN: <slice title>`, or a draft pull request.
3. Build it as its brief in [SLICES.md](SLICES.md) says, run `./test/run.sh`, and open a pull
   request. [CONTRIBUTING.md](CONTRIBUTING.md) has the details.

MIT licensed; see [LICENSE](LICENSE).
