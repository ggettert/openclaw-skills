# pr-review-workflow.lobster — Lobster-orchestrated PR data-gathering pipeline
#
# Fetches PR metadata + diff, CI status, and existing review comments in
# sequence, then merges all source blobs into one pr-context-v0 envelope.
# The agent uses that context to perform the structured review analysis.
#
# Run from the skill root directory:
#
#   lobster run --file scripts/pr-review-workflow.lobster \
#     --args-json '{"pr":"https://github.com/owner/repo/pull/123"}'
#
# With an explicit repo slug (for bare PR numbers):
#
#   lobster run --file scripts/pr-review-workflow.lobster \
#     --args-json '{"pr":"42","repo":"owner/repo"}'
#
# Tool-mode output (for agent integration — JSON envelope on stdout):
#
#   lobster run --mode tool --file scripts/pr-review-workflow.lobster \
#     --args-json '{"pr":"https://github.com/owner/repo/pull/123"}'
#
# Dry-run (no GitHub API calls, validate plan only):
#
#   lobster run --dry-run --file scripts/pr-review-workflow.lobster \
#     --args-json '{"pr":"https://github.com/owner/repo/pull/123"}'
#
# NOTE: scripts must be executable and available relative to cwd.
#       fetch-ci.sh exits 1 when checks are failing/pending (expected signal);
#       fetch-reviews.sh exits 1 when the PR has no review activity yet.
#       Both are wrapped with lobster-safe-run.sh so the workflow continues
#       to the merge step even when those soft signals occur.

name: pr-review-workflow

args:
  pr:
    type: string
    description: "PR URL (https://github.com/owner/repo/pull/N) or bare number"
  repo:
    type: string
    default: ""
    description: "owner/repo — required when pr is a bare number, not a URL"

steps:
  # Step 1: PR metadata and unified diff — required; workflow aborts if this fails.
  - id: fetch_pr
    command: >-
      scripts/fetch-pr.sh "$LOBSTER_ARG_PR"
      ${LOBSTER_ARG_REPO:+--repo "$LOBSTER_ARG_REPO"}

  # Step 2: CI / check-run status.
  # Exits 1 when checks are failing or pending — absorbed by lobster-safe-run.sh
  # so the workflow continues to collect reviews and merge.
  - id: fetch_ci
    command: >-
      scripts/lobster-safe-run.sh
      scripts/fetch-ci.sh "$LOBSTER_ARG_PR"
      ${LOBSTER_ARG_REPO:+--repo "$LOBSTER_ARG_REPO"}

  # Step 3: Existing review comments and inline threads.
  # Exits 1 when the PR has no review activity yet — absorbed by safe-run.
  - id: fetch_reviews
    command: >-
      scripts/lobster-safe-run.sh
      scripts/fetch-reviews.sh "$LOBSTER_ARG_PR"
      ${LOBSTER_ARG_REPO:+--repo "$LOBSTER_ARG_REPO"}

  # Step 4: Merge all source blobs into a single pr-context-v0 envelope.
  # Wrapped with lobster-safe-run.sh so a partial-data exit (rc=1 from
  # merge-pr-context.py when optional blobs are absent) does not abort
  # the workflow; run-pr-review.sh translates the exit code itself.
  - id: merge
    command: "scripts/lobster-safe-run.sh scripts/merge-pr-context.py"
    stdin: "$fetch_pr.stdout\n$fetch_ci.stdout\n$fetch_reviews.stdout"
