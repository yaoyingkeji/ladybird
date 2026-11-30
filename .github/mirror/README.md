# Ladybird mirror automation

This fork mirrors [`LadybirdBrowser/ladybird`](https://github.com/LadybirdBrowser/ladybird)
automatically every day.

| Ref | Behaviour |
| --- | --- |
| `master` | strict mirror of upstream `master` |
| `release/*` | strict mirror (new branches added, old ones removed) |
| tags | upstream tags are added/updated; a tag is removed only if it was previously mirrored from upstream and upstream deleted it. Self-created tags are never touched |
| Releases | notes and assets are created/updated; releases are never deleted |
| `main` | **not mirrored** — hosts this workflow and the sync script |

## How it works

- Workflow: `.github/workflows/ladybird-sync.yml`
  - runs daily at `03:17 UTC` (11:17 Asia/Shanghai)
  - can be triggered manually with `dry_run: true` to only print differences
- Script: `.github/mirror/sync.sh`
  - fetches only `refs/heads/*` and `refs/tags/*` from upstream
    (`refs/pull/*` is intentionally excluded — upstream advertises >13k PR refs)
  - pushes with `+` refspecs, prunes only `release/*` and tags
  - mirrors GitHub Releases through the REST API
- `main` must stay the default branch, because GitHub only schedules workflows
  from the default branch in forks.

## One-time setup

Scheduled workflows are disabled by default in forks. If the schedule is not
running, open the Actions tab and enable **Ladybird mirror sync**, or run:

```bash
gh workflow enable ladybird-sync.yml --repo yaoyingkeji/ladybird
```

## Notes

- Tag ownership is tracked in `state/mirrored-tags.json`. Any tag you create
  yourself in this fork is not in that list, so it is never deleted, even if
  upstream has no tag with the same name. Only tags previously mirrored from
  upstream are deleted when upstream removes them.
- Do not use GitHub's "Sync fork" button: it would move `main` to upstream
  `master` and remove the workflow.
- `main` is a self-owned control branch. If upstream ever creates its own
  `main`, this layout must be revisited.
