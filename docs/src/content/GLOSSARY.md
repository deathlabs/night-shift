# Glossary

## Daily Issue

A GitHub issue in the Night Shift repository that records findings, outcomes, and repair results for one UTC calendar date. Reruns update the issue for the original run date.

## Draft Pull Request

A proposed change that Night Shift opens for maintainers to review and merge.

## Dry Run

A workflow mode that previews findings and repair outcomes without creating or updating the [daily issue](#daily-issue), comments, or pull requests.

## Episodic Memory

The reports and repair records stored in [daily issues](#daily-issue). Night Shift reads records for 30 UTC calendar dates, including the current run date, to find recurring failures and eligible merged fixes.

## Failure Signature

A stable hash of recognized failure identifiers, such as a lint rule or scanner finding. Night Shift uses matching signatures to group recurring failures. Some failures do not have enough evidence for a signature.

## Pilot Policy

A repository-specific configuration that allows selected lint or formatting repairs. It sets the failure categories, allowed file paths, and verification commands. An optional reuse group allows compatible repairs to share a patch candidate.

## Reader GitHub App

A GitHub App that Night Shift uses to inspect configured repositories. Collection uses an organization installation token with Actions, Checks, and Metadata read access. Repair fetches and historical pull request checks use a separate token scoped to one repository with read access.

## Report-Only Mode

A workflow mode that skips repair planning and records findings in the [daily issue](#daily-issue). The report can include previously recorded repair outcomes.

## Subagent

A named Codex agent that receives delegated work. Night Shift records findings returned by participating subagents under their agent names.

## Writer GitHub App

A separate GitHub App that Night Shift uses to open [draft pull requests](#draft-pull-request) for repositories allowed by a [pilot policy](#pilot-policy). Its installation token has Contents and Pull requests write permissions for one target repository.
