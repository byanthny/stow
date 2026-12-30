# Maintaining

Notes for the repository owner. Each command below changes a GitHub setting; review it before running it.

## Repository settings

These keep outside contributions safe once the repository is public: private vulnerability reports for [SECURITY.md](../SECURITY.md), Dependabot alerts, GitHub-owned actions only, a read-only workflow token, approval before any outside contributor's workflow runs on macOS runners, and deleting a pull request's branch once it merges. Dependabot security updates stay off; `.github/dependabot.yml` proposes action updates in one pull request a month instead.

```sh
repo=byanthny/stow
gh api -X PUT "repos/$repo/private-vulnerability-reporting"
gh api -X PUT "repos/$repo/vulnerability-alerts"
gh api -X PUT "repos/$repo/actions/permissions" -F enabled=true -f allowed_actions=selected
gh api -X PUT "repos/$repo/actions/permissions/selected-actions" -F github_owned_allowed=true -F verified_allowed=false
gh api -X PUT "repos/$repo/actions/permissions/workflow" -f default_workflow_permissions=read -F can_approve_pull_request_reviews=false
gh api -X PUT "repos/$repo/actions/permissions/fork-pr-contributor-approval" -f approval_policy=all_external_contributors
gh api -X PATCH "repos/$repo" -F delete_branch_on_merge=true
```

If the `fork-pr-contributor-approval` call is rejected, set **Settings → Actions → General → Approval for running fork pull request workflows** to require approval for all outside contributors.

Protect `main` with a ruleset: changes through pull requests with no required approvals, merge commits only, signed commits, no force-push or deletion, and the `checks` workflow's `secrets` and `build` jobs as required checks. Docs-only changes skip `build`, which still satisfies the rule. The `acceptance` workflow's jobs are named `acceptance-build` and `acceptance-smoke`, so a skipped acceptance run can't stand in for `build`. The jobs of the `release` and `ship` workflows are named `build DMG`, `publish DMG`, `check release`, and `tag and publish`, so they can't stand in for it either. Merge commits keep each commit's own signature, and GitHub signs the merge commit.

```sh
gh api -X POST "repos/$repo/rulesets" --input - <<'JSON'
{
  "name": "main",
  "target": "branch",
  "enforcement": "active",
  "conditions": { "ref_name": { "include": ["~DEFAULT_BRANCH"], "exclude": [] } },
  "bypass_actors": [{ "actor_id": 5, "actor_type": "RepositoryRole", "bypass_mode": "pull_request" }],
  "rules": [
    { "type": "deletion" },
    { "type": "non_fast_forward" },
    { "type": "required_signatures" },
    {
      "type": "pull_request",
      "parameters": {
        "required_approving_review_count": 0,
        "dismiss_stale_reviews_on_push": false,
        "require_code_owner_review": false,
        "require_last_push_approval": false,
        "required_review_thread_resolution": false,
        "allowed_merge_methods": ["merge"]
      }
    },
    {
      "type": "required_status_checks",
      "parameters": {
        "strict_required_status_checks_policy": false,
        "required_status_checks": [{ "context": "secrets" }, { "context": "build" }]
      }
    }
  ]
}
JSON
```

## Going public

Check the roadmap's public-development items first, then change visibility. Secret scanning and push protection are free for public repositories, so turn them on right after the switch:

```sh
gh repo edit "$repo" --visibility public --accept-visibility-change-consequences
gh api -X PATCH "repos/$repo" --input - <<'JSON'
{ "security_and_analysis": { "secret_scanning": { "status": "enabled" }, "secret_scanning_push_protection": { "status": "enabled" } } }
JSON
```

Once the site has an address, set `site` to it and make it the repository's homepage:

```sh
gh repo edit "$repo" --homepage "$site"
```

## Releases

1. On a branch cut from an up-to-date `main`, run `./scripts/release.sh`. It suggests the next version from the conventional commits since the last `v*` tag. While Stow is 0.x, a `feat` commit or a breaking change bumps the minor number, and any other commit bumps the patch. To choose another version, pass it, as in `./scripts/release.sh 0.3.0`; it must be higher than the current one. The script sets `MARKETING_VERSION` and raises `CURRENT_PROJECT_VERSION` by one in `project.yml` and the Xcode project, runs `./scripts/test.sh`, and prints the commands for the next steps. It doesn't push, tag, or publish anything.
2. In the same branch, write the release notes in `docs/releases/X.Y.Z.md`, and update the site: the hero's "Alpha · X.Y.Z" line and the `gh attestation verify` command in `site/index.html`. Commit it all as `chore(release): X.Y.Z` and open a pull request with that title. The `ship` workflow's `check release` job fails if the title or notes are missing.
3. Merge the pull request. This is the approval to ship: the `ship` workflow tags the merge commit `vX.Y.Z` and publishes it as a pre-release. A merge that doesn't change `MARKETING_VERSION` never ships.
4. `ship` then starts the `release` workflow at the tag and waits for it. Its `build` job makes the unsigned DMG and its SHA-256 from the tag with read access only and passes them on as an artifact kept for one day. Its `publish` job runs no repository code: it checks the SHA-256, attests build provenance, and attaches both files to the release.

If `ship` fails, fix the cause and rerun it from the Actions page. It keeps a tag, release, or DMG that already exists, and stops if the tag is on another commit. To build an existing release again, run `gh workflow run release.yml --ref vX.Y.Z -f tag=vX.Y.Z`; its attestation then names the tag.

The tag is made with the workflow's own token, so it carries no personal signature. It points at the merge commit, which GitHub signs, and the DMG's attestation names the tag, commit, and workflow. To sign a tag yourself instead, push it on the merge commit and publish by hand, which also starts the `release` workflow:

```sh
git fetch origin
git tag -s vX.Y.Z -m 'Stow X.Y.Z (alpha)' <merge commit>
git push origin vX.Y.Z
gh release create vX.Y.Z --prerelease --verify-tag --title 'Stow X.Y.Z (alpha)' --notes-file docs/releases/X.Y.Z.md
```

Builds stay unsigned until Developer ID signing and notarization are in place; see the [roadmap](roadmap.md). Attestations need the repository to be public.

## Acceptance runs

Add the `acceptance` label to a pull request from a branch in this repository, or run the `acceptance` workflow by hand once it is on `main`, to build a universal Debug app and run its synthetic smoke checks on an Intel runner. The label doesn't start a run for a fork's pull request. Record results in [verification](verification.md).

## Accessibility audit

Before a release, and after UI changes, run `./scripts/accessibility.sh` on a Mac. It runs Xcode's accessibility audit against the Debug app with synthetic state, and CI doesn't run it. macOS may ask an administrator to approve Automation Mode, including again after the Mac sleeps, and the test moves the pointer for about half a minute. Record results in [verification](verification.md).
