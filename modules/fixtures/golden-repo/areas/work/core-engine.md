---
title: Focal Core Engine
area: work
owner: focal-team
---

<!-- leading comment must survive lossless patching unchanged -->

## Architecture
- [x] Freeze domain value types !p0 @core due:2026-12-22 done:2026-12-22 est:60m act:45m [module:: domain] ^0a1b2c
  > Must keep zero third-party SPM dependencies.
  - [x] Verify Crockford Base32 alphabet !p1 @core est:20m act:15m [module:: domain] ^0a1b2d
  - [~] Drop deprecated flat stub layout !p3 @cleanup est:10m act:0m [module:: domain] ^0a1b2e
- [-] Implement zero-alloc UTF-8 scanner !p0 @codec sched:2026-12-22 remind:2026-12-22T09:00 est:120m act:30m [module:: codec] ^1c2d3e
  > Never use NSRegularExpression inside hot loops.
  - [ ] Handle CRLF line endings without diff noise !p1 @codec est:30m [module:: codec] ^1c2d3f
  - [!] Benchmark 10k lines under 3ms !p0 @perf due:2026-12-23 est:45m [module:: bench] ^1c2d40

## Privacy & Recurrence
- [ ] Rotate local API token #private !p0 @security due:2026-12-25 est:15m [module:: ai] ^2e3f4g
  > Trips physical circuit breaker; zero outbound bytes.
- [ ] Backup local todo repo @local !p2 due:2026-12-26 rec:weekly est:10m [module:: ops] ^2e3f4h
- [ ] Plain task with minimal fields ^3g4h5j
