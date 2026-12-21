---
name: yagni
description: Use for Knowledge Hub YAGNI decisions, triaging diminishing review findings, questioning a requirement or safeguard, or auditing what could be removed from a PR, branch, or component.
---

# YAGNI for Knowledge Hub

**Read-only.** Recommend what to build, fix, simplify or drop. The owner decides. Return the analysis in chat. Do not edit files, copy or upload captures, change settings, open issues or post comments as part of this skill.

Use **review triage** for findings, proposals and individual decisions. Use **removal audit** for a PR, branch, component or spec inventory. For a single decision, one scored paragraph is enough.

## Score the situation

1. **Check the evidence.** Verify the current caller and behavior at the reviewed revision. Look for actual failures, user reports, regression tests and measurements. Cite evidence beside the score. A reproduction establishes possibility. Estimate frequency separately. A benchmark at the planned size sets performance impact.
2. **Imagine the item is absent.** Write the concrete trigger chain first. Who acts, what else must happen, what protection remains, what does the person see, and how can they recover? For a proposal, imagine never building it. For overlapping safeguards, evaluate each with the other present and prefer the cheapest sufficient protection.
3. **Name the scale.** Use the relevant capture size, number of shares, concurrent operations, network conditions or frequency of use. Cite the source. If an unknown could change the decision, ask. If unavailable, state the assumption and what would change the verdict. A test fixture alone establishes no production scale.

### Trust boundaries

- Assume iOS, the extension host and internal services honor their actual contracts. Mark any step that requires a broken guarantee and set Likelihood to 1 for the entire chain, even if its first step is common. An explicit integration contract counts even before implementation. Verify that every relevant caller passes through a claimed upstream check.
- Score allowed failures at their real frequency. Examples include an item provider failing to load a URL, a user cancelling a share, iOS terminating an extension, an interrupted write or a lost network response. A missing response alone cannot establish whether a write succeeded.
- Treat uncontrolled callers and user or model content as hostile, including content relayed by trusted APIs. For crafted URLs, selected text, filenames or Markdown, use exposure. Assume reachable inputs will be tried. Identify any additional conditions needed for harm.

### Likelihood × Impact

Use the planned lifetime and scale of Knowledge Hub. For a concrete chain within contract, start at the frequency of the first trigger. Lower Likelihood one level per further **independent unusual** condition, down to 1. Count an undecided operating condition once. Do not count consequences of the same event as independent coincidences.

| Level | Likelihood | Impact without the item |
|---|---|---|
| 5 | Normal use, daily or weekly | Irrecoverable loss or corruption, privacy breach, writes outside the chosen destination |
| 4 | Several times a year | Widespread wrong results, extensive manual repair or a binding obligation breached |
| 3 | About once a year | A silent but repairable wrong result for one person or item |
| 2 | Two independent unusual conditions or unplanned use | Visible failure fixed by retrying or restarting |
| 1 | Broken contract, three or more coincidences, implausible scale or no concrete chain | Cosmetic issue, noisy log or negligible overhead |

| Risk | Recommendation |
|---|---|
| 10–25 | **Keep / fix** with proportionate tests. |
| 5–9 | **Reduce**. Name the smallest measure that handles the situation or makes it visible. A clear failure or documented limit may suffice. If already irreducible, mark **Already minimal**. If existing coverage suffices, **Drop** the duplicate. |
| 1–4 | **Drop** the proposal or finding, or recommend removing the existing item. |

Keep the numeric score visible when a decision overrides it.

- **Features and specs.** Score requirements, scenarios and design decisions like code. A running caller, committed integration or need a person stated can justify a low-scoring feature. Name it. Flag unclear provenance. A spec, convention, past investment or test count alone supplies no consumer. If revisiting a rejected option, quote and address the stated reason. Honor an explicit owner ruling until its assumptions change.
- **Repository obligations.** Check `AGENTS.md`, `CONTRIBUTING.md` and the current behavior in `README.md`. Flag conflicts for the owner. Preserve the source and user comment, protect credentials and private captures, respect cancellation and keep shared code safe for app extensions. Score optional machinery separately from the guarantee. The skill cannot waive a required review, regression gate, CI check or release validation.

For example, suppose a diagnostic report could expose a private link. Even at Likelihood 1 × Impact 5 = 5, keeping private content out of reports remains mandatory. If the logger already omits the entire payload, evaluate a second URL filter with that omission still in place.

## Review triage

Check each finding against the cited code. Mark stale or absent findings separately. Combine duplicates and give each distinct situation its trigger chain, evidence, Likelihood and Impact with reasons, risk score, verdict and smallest useful action. Give each Drop a one-line rationale so it stays closed unless evidence changes.

**End optional review rounds when no new finding in a round scores 10 or higher.** Say so plainly. Collect remaining Reduce items once. Carry forward unresolved fixes and required checks separately. A stop decision never declares an outstanding blocker resolved.

## Removal audit

1. Pin the requested head SHA and, for a diff, the base SHA. State paths and sizing with sources. Inspect files at that revision with `git show <sha>:<path>` or equivalent. Keep uncommitted changes separate. Reports and commit messages can point to evidence. Verify what still exists.
2. Start with any in-scope spec. Inventory distinct situations, including implementation beyond the spec. Look for retries, configuration, extra state, compatibility paths, optional parameters and abstractions. For a setting, identify who needs a second value. Collapse repeated scenarios. A non-goal or counterparty-only duty may need just one sentence.
3. Group dependents under the root decision. Separate items only when they serve independent needs. Tests follow the behavior they protect. A test exercising production logic through fake item providers or storage services is useful. Flag tests that exercise only the fake. Leave general tooling alone unless it forces the cost in question.
4. Estimate removable source and test lines, settings, dependencies, persisted fields and documentation separately. Avoid double counting. Reopen each Drop and Reduce location, including adjacent behavior. Cite `path:line` and a short exact quote at the pinned revision. Omit unsupported claims.

### Report for the owner

Lead with revision, sizing and source, counts per verdict and estimated removable size. Spell out Likelihood and Impact. Order major decisions by total removable cost, largest first.

- **Decisions.** For each root with dependents, user-facing or persisted change, or rule conflict, give a short brief. Name the simpler choice, current behavior, a real user story and frequency. Walk through that story without the item, including who notices, repair steps and worst realistic outcome. Identify what stays, what goes, coupled decisions, scores, evidence, size, recommendation and the condition that would reverse it.
- **Smaller removals.** Group by area. Give the situation, what remains, evidence and size.
- **Kept.** Give one reason per group, including minimal safeguards and owner rulings.
- **Spec changes.** If relevant, tie each deletion or proposed replacement wording to its decision.
- **Score table.** List every item, lowest risk first, with trigger chain, Likelihood, Impact, risk, cost, verdict and parent decision.

**Nothing to remove** is a valid result. In that case give only the opening summary, Kept and the score table. Never invent work to fill the report.
