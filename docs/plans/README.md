# Multi-phase plans

Put every multi-phase piece of work in `docs/plans/<name>.md` while it is
in progress on `nightly`.

```md
Status: in-progress

- [x] Phase 1: ...
- [ ] Phase 2: ...
```

The `Promotion flow` check blocks any pull request `nightly → rc` while a plan
here has `Status:` other than `complete` or has an unchecked `- [ ]` item.
When every phase is done, set `Status: complete`, tick all boxes, and move the
file to `docs/plans/archive/` (or delete it). Then promote to `rc`.
