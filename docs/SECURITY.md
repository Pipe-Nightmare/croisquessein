# Security

Croisquessein is a planning preview with no release yet. It will launch AI coding CLIs on your
machine and handle their output, so its process, environment and file boundaries matter.

## Report a vulnerability privately

Use [GitHub's private vulnerability report](https://github.com/Pipe-Nightmare/croisquessein/security/advisories/new).
Include the affected revision, reproduction steps and the impact you observed. Remove live
credentials, provider tokens and unrelated private data from your report.

Keep security-sensitive details out of public issues. Ordinary defects and proposals belong in
[Issues](https://github.com/Pipe-Nightmare/croisquessein/issues/new/choose).

## What Croisquessein must never do

Read, copy or store provider tokens; call a model API directly; or pass its own environment to
an agent beyond each adapter's allowlist. A change that would do any of these is a security
defect, whatever it is for.
