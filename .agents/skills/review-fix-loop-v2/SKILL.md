---
name: review-fix-loop-v2
description: >
  Use when reviewing and fixing a diff or branch in a loop and the change alters a
  path that already works, encodes a design the author chose, or keeps coming back
  non-dry: "review loop v2", "review-fix loop v2", "review until clean, check the
  design too", /review-fix-loop-v2. Also when rounds keep finding majors in the same
  area, when fixes keep adding rules, or when a reviewer brief was written by the
  author of the design under review.
  Args: rounds=N, hats=a,b,c, agents=N, mode=inline|fanout, model=NAME, quality=off,
  twins=off, gate=off, harness=off.
---

Review AND fix in one loop. Each round: run hats, verify findings, fix, re-verify, commit. Stop when a round finds nothing major, or cap hit.

**What v2 adds.** A loop of hats checks that the code follows the rules it was given. It converges on a wrong rule as happily as on a right one, because every reviewer you brief inherits your framing. v2 adds four things that check the rules themselves:

1. A **design gate** before round 1: one blind reviewer compares the design with the request in the requester's own words.
2. A **regression harness** before round 1, for any change to a path that already works: old code against new code on the same inputs.
3. A **promise twin** in round 1, and again on the dry round: a reviewer told only what must be true for the user, nothing about the rules.
4. A **stop rule**: two non-dry rounds on the same area end the patching. The question becomes "is the rule wrong, or the design?".

Then one **quality pass** over the settled code: two simplification lenses and a typing lens. Correctness loop asks "is this wrong?". Quality pass asks "is this harder to read than it needs to be?". Both are required.

## Defaults

| Setting | Default | Override |
|---|---|---|
| rounds | 3 | `rounds=N` |
| hats | proposed per-change (see below) | `hats=a,b,c` |
| agents | 3 | `agents=N` |
| mode | fanout | `mode=inline` |
| model | inherit | `model=NAME` |
| stop | first dry round (no major, see "What counts as major") | cap agreed with the requester at the start |
| design gate | on, before round 1 | `gate=off` |
| regression harness | on when the change alters a working path | `harness=off` |
| promise twin | on: round 1 and the dry round | `twins=off` |
| same-area stop | 2 non-dry rounds on one area | not overridable |
| quality pass | on, after loop goes dry | `quality=off` |

**Default mode is fanout: one agent per hat, in parallel.** Each hat asks a different question, so they parallelise cleanly, and keeping each hat's file-reading in its own context leaves the main thread free to judge findings instead of drowning in greps and diffs. Context pollution is the main cost of running hats inline.

Use `mode=inline` when the diff is small enough that spawning costs more than it saves, or when a hat needs conversation context an agent cannot be handed.

**Hats are independent in what they look for, NOT in what they touch.** Any hat that mutates the source to test it (`test-quality` breaking code to see which test fires, `adversarial` editing a helper, anyone reverting a line to check coverage) must get its own worktree (`isolation: "worktree"`). Without that, every concurrent hat reads a tree that is briefly, invisibly wrong, and reports on code nobody wrote:

- A mutation caught mid-flight reads as a genuine bug, and it is expensive to disprove.
- A hat measuring before a mutation and asserting after gets a contradiction it cannot explain.
- Stale compiled caches outlive the restore. Anything that imports the mutated module can keep seeing it after the file is correct again, so tell hats to clear caches before measuring.
- A test run that writes or deletes tracked build artifacts makes every sibling's `git status` dirty, and "the tree is dirty" then stops being a signal anyone trusts.

If a mutating hat has to share a tree, run it alone in its own round. A round where one hat mutates and three read is not one round of four results, it is one result and three that need re-running.

Either way: **a silent agent is NO SIGNAL, not a clean bill.** If one returns nothing, say so and either re-run it or cover that hat yourself. Never record an empty return as "found nothing". Agents also die for reasons unrelated to the code (machine sleeps, session ends); treat that as a lost round for that hat, not as a result.

## Before round 1: the design gate

Skip only with `gate=off`, or when the diff carries no design choice (a typo, a rename, a config value).

Spawn ONE fresh agent. Give it exactly three things and nothing else:

1. **The request, verbatim**, in the requester's own words (the ticket text, the message). Not your summary of it. If the requester proposed a concrete design, quote that too.
2. **The code as it was before the change** (a ref it can read).
3. **The design as built** (the diff, or the design note).

Do not give it your reasoning, your eval write-up, or earlier findings. It answers four questions, each with evidence:

| Question | What a bad answer looks like |
|---|---|
| What existing behaviour does this change that the request does not need? | "It also changes how the common case is handled" |
| For each claim "measured" or "the eval shows": what did the measurement compare, and does that cover the claim? | The eval compared A with B; the design relies on A against C |
| What is the smallest design that meets the request? How does this one differ, and what buys the difference? | "More uniform", "cleaner", "handles it generally" |
| Did the requester propose a design? If the built one differs, where was that said and agreed? | Nowhere |

Act on the answers before any hat runs:

- Behaviour changed that the request does not need: **shrink the design, or take the question to the user.** Do not review the larger design into shape.
- A measurement that does not cover its claim: **measure, or drop the claim.** A rule that rests on a guess about how something behaves (a model, a user, a remote system) is not a rule yet.
- The design differs from the requester's own proposal and nobody said so: **say so now**, before more work lands on it.

The gate is cheap: one agent, one read. A design fault found here costs minutes. Found by round 7 it costs every round before it.

## Before round 1: the regression harness

When the change alters a path that already works (not purely new code), build this before the first hat runs. Skip only with `harness=off` or when no old behaviour exists to compare with.

- **Old against new, same inputs.** Export the base ref. Drive both trees with one input family and one stub for whatever is non-deterministic or remote. The stub must answer from only what each request holds, so it cannot hide information one design loses.
- **Report three numbers**: cases where new is worse than old, cases identical, cases where new is better. "Worse" includes "same result, no longer flagged".
- **Wide, cheap inputs.** Generate them: sizes around every threshold the change introduces, every ordering, the boring common case in bulk. Most regressions sit in inputs nobody was targeting.
- **Keep it.** Re-run it after every fix round and the quality pass. It is the one check that does not inherit the design's framing.
- For a refactor or quality pass add a **byte-equal dump**: every request, stored key, stored value and log or trace line for a fixed input set, before and after. Any difference is either intended and listed, or a defect.

A non-zero "worse" count before round 1 is a design finding. Run the design gate again with the harness numbers added to what its agent gets, and act on its answers. Do not open a fix round on it.

## Propose the hats first

**Do not default to a fixed trio.** Read the diff, then propose a hat composition and say why. One line each. Let the user adjust before starting.

> Diff touches auth middleware + token refresh. Proposing 4 hats:
> 1. **security**: authz bypass, token lifetime, privilege boundaries
> 2. **security-crypto**: signing, comparison, randomness (second security hat: this is the blast radius)
> 3. **breakage**: runtime/deploy failure
> 4. **correctness**: does it do what the diff claims
>
> Say `hats=...` or `agents=N` to change it.

Scale the count to risk, not to diff size. A 3-line change to a shared credential path earns more hats than a 300-line rename.

**Weight hats toward the blast radius.** Two security hats on an auth change is normal. Give them different angles (protocol vs. implementation) so they do not collide.

### Hat catalogue

Starting points, not a menu limit. Invent hats that fit.

| Hat | Question it answers |
|---|---|
| `correctness` | does edited code do what the diff claims? target the line that LOOKS fixed but is not |
| `breakage` | will this fail at runtime after deploy, having passed locally and in CI? packaging, imports, scope, undefined vars |
| `adversarial` | attack shared code that much else rests on by EXECUTING it. both directions: bad input slipping through, good input mangled |
| `security` | authz, injection, secret handling, trust boundaries, privilege escalation |
| `data-integrity` | migrations, key changes, backfills. does a changed value reach storage or customer-visible output? |
| `perf` | added latency/allocation on a hot path, with a baseline, never bare "adds Nms" |
| `api-contract` | breaking changes for existing callers, response-shape drift |
| `concurrency` | races, shared mutable state, warm-container reuse, idempotency |
| `test-quality` | do the new tests PIN behavior, or just happen to pass? would they catch the bug they claim to |

Rule: hats must be **disjoint**. Overlap wastes the round. Tell each hat what the others cover and to ignore it.

**Brief hats with the promise first, the rules second.** Every brief opens with what must be true for the user ("no input is handled worse than before", "every row is read once"). The rules the code follows come after, labelled as **claims to test**, not as the standard to check against. A hat told only the rules reports "the code follows the rule". A hat told the promise can report "the rule is wrong".

**Every hat here answers "is this wrong?"** Readability, naming, duplication and weak typing are NOT hats. They run in the terminal quality pass below, on their own gate. Do not propose a `simplify`, `readability`, `naming` or `typing` hat for the loop: its findings would be non-major, so they cannot extend the loop, and putting them here gets them dropped. Tell each hat to ignore style and type shape.

## Loop

```
design gate -> act on its answers           # before any hat
regression harness -> base line numbers     # when a working path changes
propose hats -> user confirms or adjusts
context = {fixed: [], refuted: [], out_of_scope: [], gotchas: []}
areas = {}                                   # area -> count of non-dry rounds
round = 1
while round <= cap:
    findings = run hats (inline or fanout), injecting context
    if round == 1: findings += promise twin  # blind, see below
    verify each finding yourself      # never act on an unverified claim
    for f in findings:
        if false: context.refuted += (f, why)      # record the reason
        if deferred: context.out_of_scope += (f, boundary)
    if no major findings:
        findings = promise twins (see below)       # unless twins=off
    if no major findings: stop        # dry round = done
    for each area with a major this round: areas[area] += 1
    if any areas[area] == 2: SAME-AREA STOP (see below), do not patch that area
    if this round's and last round's majors all sit in the previous fixes: FIX-CHURN STOP
    fix the real ones -> context.fixed += them
    context.gotchas += anything learned that is not in the code
    re-verify: the repo's own gate + the regression harness
    commit round with what it found
    round += 1
```

**Stop on the dry round, not the cap.** Agree the cap with the requester before round 1; it guards runaway.

### What counts as major

A finding is **major** when it is reachable by ordinary use (inputs and acts the product allows, in an order it allows) AND it is one of:

1. **Wrong results reach a user or a downstream system:** data is lost, corrupted, or attached to the wrong record, and nothing on screen or in the output shows it.
2. **A regression:** the old code gives a better result on the same input.
3. **A leak or a security fault.**
4. **A crash, a hang, or work that never finishes.**
5. **A break of a hard rule the requester stated** (for example "with the switch off nothing changes").

Everything else verified as true is **minor**. It is listed, fixed in one batch at the end or handed to the requester, and it does not extend the loop. Typical minors:

- It needs a narrow timing window, or two or more independent rare conditions at once.
- Only advisory output is wrong (a message, a label, a hint, a warning) while the true state stays visible.
- It costs only extra work (a repeated call, more time) and the result is right.
- It heals by itself at the next ordinary run, and the output says so.

Style, naming and type shape are neither: they are the quality pass's job, and it runs once at the end.

**Every finding states its reach:** who meets it and how often, as a measure or an estimate. A finding with no reach estimate counts as minor, unless it is major kind 1 or 3.

**Fix churn ends the patching.** When two rounds in a row find their majors only in code the previous round's fixes added, stop patching that work: revert the newest rule or narrow it, list the rest, and tell the requester. Each new rule has new edges; a loop that only finds them is no longer converging.

**At the cap with majors left, report them**: how many, what each one is (area, scenario, reach), and how severe (which major kind). The requester decides what happens next.

**When the loop stops, run the quality pass.** A dry round means the code is correct, not that it is done.

## The same-area stop

An **area** is one rule or mechanism of the change (how a section is assigned, when a read stops, what a record stores), not a file. You decide what counts as the same area, and you say which area each major belongs to in the round's report, so the count is visible. The two rounds need not be consecutive: the count never resets while the rule stands. A rule replaced after a stop starts a new count.

When a second round finds a major in the same area, **do not write a third patch.** Two failed patches mean the rule is being fitted to cases one at a time. A third will fit the newest case and fail the next.

Do this instead, in order:

1. **Name what the rule guesses.** Most rules that keep failing encode an assumption about something outside the code: what a model answers, what real inputs look like, what a remote system returns. Write the assumption down as one sentence.
2. **Measure it.** Stored outputs, a replay, a small eval on invented inputs. Count how often the assumed thing happens. A rule that guards against something measured at 3 in 7,000 is cost, not protection.
3. **Ask the design question.** Why does this design need this rule at all? Is there a design that does not: leaving the working path alone, doing less, failing visibly? Re-run the design gate's "smallest design" question with what the rounds have taught.
4. **Decide, or escalate.** If the measurement settles it, write the simplest rule the numbers support and say what it cannot do. If the answer is a different design, that is the user's call unless they already gave it: stop and ask.

A reviewer's proposed patch for the area waits for steps 1 to 3. Apply it only when the measurement supports it; otherwise record it as refuted with the numbers.

"The user" in this skill is whoever gave this session the request. If the request came from someone else through them, they relay.

Red flags that you are past the stop and still patching:

| Thought | What it means |
|---|---|
| "One more exception covers this shape" | The rule is a list of cases |
| "The reviewer's case is invented, but so was the last one" | Nobody has measured; measure |
| "This fix is small" | So were the last two |
| "The loop is nearly dry" | It has said that every round |
| "Redesign now wastes the rounds so far" | Sunk cost; each further round wastes more |

## Never fabricate a finding or a verification

The loop's output is only worth what its weakest claim is worth. A confident wrong finding costs more than a missed one, because it gets acted on.

- **Report only what you observed.** A finding needs a file you read or a command you ran. "This pattern usually means X" is not a finding.
- **Never invent a round's results.** If a hat produced nothing, say it produced nothing. If a fan-out agent went silent, that is NO SIGNAL. Never write up what it "would have found", and never let silence stand in for clean.
- **Never claim a verification you did not run.** No "tests pass" without the run. No "no regressions" without the baseline. If you skipped it, say which check you skipped.
- **Separate observed from inferred.** State plainly which findings you confirmed by reading/executing and which are suspicions worth a look. Both are useful; conflating them is not.
- **A reproduction that never imports the code proves nothing about the code.** Retyping a suspect expression into a scratch script and watching it misbehave demonstrates a fact about the language, not a defect in the system. Before claiming a live bug, name the function that evaluates the bad expression and read it. The trap is that the scratch version genuinely fails, which feels like proof: a `str` comparison really does mis-sort, so the only remaining question, whether any caller actually compares strings, is the one that gets skipped. Import the real module, call the real entry point, or downgrade the claim to a hazard.
- **"Fixes a bug" and "removes a hazard" are different claims, and the weaker one is often the true one.** A change can be worth making because the current shape *permits* a defect, with no defect present. That is a real justification; say it that way. Asserting a live bug that never existed sends the next reader hunting for a fixed comparison they will not find, and it survives in the commit message long after the code is settled. When both readings fit, claim the hazard and let the reader upgrade it.
- **Do not pad a dry round.** Downgrading style nits into "findings" to make a round look productive corrupts the stop condition: the loop exists to end when the code is clean.
- **Uncertainty is a real answer.** "I could not determine whether this path is reachable" beats a guess in either direction.

## Carry context forward between rounds

Each round starts fresh reviewers who lack everything the loop has learned. Without a handoff they re-report fixed bugs, re-raise findings you already refuted, and burn the round. **Maintain a running context block and inject it into every subsequent round** (into agent prompts in fan-out; into your own framing inline).

Keep four lists:

1. **Fixed**: what earlier rounds already fixed. "Do not re-report these."
2. **Refuted, with the reason**: findings that looked real and were not. The reason matters more than the verdict: *"that field holds a product name, not a person's name, so it is not PII"*, *"calls on this path sit inside the trust boundary and are not re-authorised by design"*. Without the why, the next round rediscovers it and you re-adjudicate.
3. **Out of scope, with the boundary**: deliberate deferrals and why. Stops re-litigation of a decision already made.
4. **Gotchas**: domain facts learned mid-loop that are not in the code: real record shapes from the live datastore, which fields are customer-visible, what a suite's pre-existing failures are.

You have context reviewers do not: ticket scope, prior rounds, live data, the user's decisions. **Refuting a finding on that basis is correct and expected.** But refute explicitly and record it; do not silently drop it. A finding you ignore without a reason comes back every round.

Feed the block forward verbatim rather than summarising it away. The reason for each refutation is the part the next round needs.

## Promise twins: round 1 and the dry round

On by default. `twins=off` turns off the dry-round twins only. The round 1 promise twin always runs: it is the one round 1 reviewer that was never told the rules.

**Round 1: one promise twin, beside the hats.** A fresh agent, told ONLY what the change must do for the user and where the code is. No rules as you built them, no design note, no hat list. Its job: try to break the promise by running the code, old against new where an old exists. It is the one reviewer in round 1 that can find a wrong rule, because it was never told the rule. Its findings are verified like any other; a verified major about the design goes to the same-area stop's steps, not to a patch.

**The dry round: twins per hat.** A dry round is one set of agents saying "nothing". Run one confirmation round before you stop. It catches two misses the normal rounds cannot see:

- **One hat, one agent.** Hats are disjoint, so each angle has exactly one reviewer. What that agent misses, no other agent looks for.
- **A wrong refutation is permanent.** The context block tells every later round to ignore refuted findings. If your reason was wrong, nothing raises the finding again.

For each hat of the dry round, spawn a twin: a fresh agent with the same charter and the same diff, and **no context block**. Twins run in parallel and see neither each other nor earlier rounds. In `mode=inline` the twins still run as agents: an inline twin shares your context, so it is not blind.

| Twin returns | Action |
|---|---|
| a finding in none of the lists | verify it as usual. One agent is enough: a verified finding is real, whatever the other agents saw |
| a refuted finding, same reason you refuted | drop it, do not re-adjudicate |
| a refuted finding, with evidence against your reason | reopen it, read the evidence, record the outcome |
| a fixed finding | check the fix holds. It holds: drop it. It does not: it is a major finding |
| nothing major | dry round confirmed. Stop |

A verified major finding from a twin means the round was not dry. Fix, commit, continue the loop. The cap still applies.

Dry-round twins never run when the loop stopped on the cap.

Keep twins blind in fact, not only in the prompt: give each its own scratch folder and name the folders and notes of earlier reviewers as off limits.

## Quality pass (terminal, runs once)

The hats above hunt for **wrong**. This pass hunts for **worse than it could be**. Different question, different placement: it runs **once, after the correctness loop goes dry**: not per round. Simplifying code that round 3 rewrites anyway is wasted work, and taste findings must never extend the loop.

```
loop: correctness hats until dry (or cap)
  -> ONE quality pass: simplify-A + simplify-B + typing, in parallel
  -> converge, fix, verify, commit
  -> done
```

Skip it only if the user passed `quality=off`, or the loop never went dry (cap hit with real bugs still open). Fix those first: quality on churning code is premature.

**Quality findings never extend the loop.** They are fixed in their own commit and the loop ends. If a quality fix breaks a test, revert that fix and report it as proposed-not-applied. Do not open a new round, and do not debug it. See the guard band below.

### Three agents, in parallel

| Agent | Angle |
|---|---|
| `simplify-A` | shape and readability, biased toward **removing**: nesting, indirection, derivable state, dead code |
| `simplify-B` | shape and readability, biased toward **naming and locality**: does the code say what it is? is behavior where a reader looks for it? |
| `typing` | contract strength: can a reader know the shape of a value without running the code? |

Two simplify agents on purpose. Simplification is taste-loaded, and one agent's taste is not evidence. Give them **different priors** (above) so they do not collide, and do not tell either what the other is biased toward.

### The convergence gate

| Flagged by | Action |
|---|---|
| both simplify agents, same site | **fix it** |
| one simplify agent only | **propose it, do not edit**: report as suggestion with the diff |
| `typing` agent, naming a boundary crossing | **fix it**: see below |
| `typing` agent, no boundary named | propose only |
| a simplify agent AND `typing` | fix it, cross-lens agreement counts as convergence |

"Same site" means the same mechanism, not the same line number. Two agents flagging one function for the same underlying reason converge even if they cite different lines. Two agents flagging the same line for unrelated reasons do **not**.

**Contested sites are a finding.** When the two simplify agents flag the same site and propose **opposite** fixes (A says extract, B says inline), do not pick and do not drop. Surface it: `contested: <site>, A wants X, B wants Y`. That disagreement is real information about the code, and the call is the user's.

### What simplification means

Not "less code". Usually less code, but that is a side effect, not the target.

The target: **a reader who must understand this code needs less time.** Everything below serves that.

- Code is less clever, more direct. The obvious reading is the correct reading.
- Names say what things are. A name that needs a comment to be understood is the finding.
- Class and function interfaces are graspable without reading the implementation.
- Locality of behavior is respected. Behavior lives where a reader looks for it, not three files away.
- Code is indicative: its shape tells you its purpose.

**Simplification is not free, and the cost is not always performance.** A finding must name what it trades away. Legitimate prices, all of them:

| Price paid | When it is worth paying |
|---|---|
| **CPU cycles / allocations** | the path is not hot, and the clear version is obviously clear. State the baseline. `/simplify`'s efficiency angle would flag this, and it is overruled on purpose |
| **Modularity** | two pieces are always read together and never reused apart. Merging them is locality, not coupling |
| **Duplication** | the two sites look alike by coincidence, not shared knowledge. Extracting would couple them and force the reader to leave the code |
| **Some other readability** | a longer function that reads top-to-bottom beats five small ones you must jump between. Rare, but real |

A finding that claims a free win is suspect. Re-read it. Genuinely free wins exist (dead code, redundant state) but most are trades.

**The reverse direction is also a finding.** Code that pays a price and gets nothing is complexity without purchase: an abstraction with one caller, a helper that only forwards, indirection with no second implementation. Flag it.

### What the typing angle means

The principle, any language: **a value that crosses a boundary with an untyped shape is a finding.** Boundary = function signature, module edge, service call, storage write, anything a reader must trace through.

An untyped bag is worse than it looks. `dict` in, `dict` out, nested three deep, and understanding the code means executing it in your head to learn what keys exist. No definition to open, no symbol to grep. The type is real but written nowhere.

Same defect at smaller scale: a primitive standing in for a value with a grammar. `dict` hides which keys exist; `str` hides which grammar the characters follow. Both are a real type written nowhere.

Flag, in rough order of severity:

1. **Untyped bag crossing a boundary**: dict/map/object with no named shape, passed between functions or across a module edge
2. **Nested untyped bags**: a bag whose values are bags. Severity compounds with depth
3. **Date or time carried as a bare string**: the annotation says string, so the grammar is unstated. Epoch seconds, epoch millis, ISO 8601, offset-aware or naive? Parse to the language's date type at the edge, or name the string type. This one buys correctness, not only clarity: string datetimes sort and compare wrong across formats, and `"2026-08-18"` vs `"2026-08-18T00:00:00Z"` orders by accident. Applies to any primitive standing in for a value with a grammar, dates being the common case: also durations, money as a float, and IDs whose format matters
4. **Escape-hatch types where a concrete type is knowable**: `Any`, `any`, `interface{}`, `object`
5. **Unvalidated shape at a trust boundary**: external JSON, HTTP body, cross-service payload accepted without a validating parse
6. **Missing hints on a new signature**: only when the type is genuinely knowable
7. **A name that lies about its type**: `id` holding an object, `count` holding a list

The ladder runs from a validating model at a trust edge, through a plain value object, down to a named alias over a primitive that must stay a primitive. Pick the rung by the contract needed, not by habit. The static-only rungs (a named dict shape, a named string alias) change nothing at runtime and are the safe default when the only goal is naming the shape.

**A serialisation layer refusing the date type is not a blocker, it is a conversion site.** Plenty of database and RPC clients raise on a date object and hand back a string on read, so the stored form has to be a string. That constrains the **wire**, not the domain: serialise at the write call, parse at the read call. Name the converting function before you accept the constraint. If you can point at it, the objection is discharged; if you cannot find one, that missing conversion is itself the finding. The format is genuinely forced only when the type IS the wire shape, a row exactly as written or read back. The honest move is then a pair: a named alias on the storage shape, plus a domain type carrying the real date, converted once.

**Semantics come from the producer, not the consumer.** A value's type is what it *is*, not what its readers happen to need. If a consumer would behave identically on a hash, a counter, or a timestamp, that consumer's indifference is a fact about the consumer and is evidence of nothing about the value. Counting call sites that compare, sort or subtract answers the safety question ("what breaks if I change this?"), not the typing question ("what is this?"). Do not report the first as an answer to the second.

Each language has its own idiom for the rungs. TypeScript: `interface`/`type` over inline object literals, `unknown` + narrowing over `any`, a validating parse (zod or equivalent) at the API edge over an `as` cast. Go: a struct over `map[string]interface{}`. For date and time in any language, prefer the standard library type over a string. Read what the file already does and match it.

**Document the fields that lie.** Non-obvious field knowledge goes in the type's doc comment, where hover, help and generated docs read it, not in a trailing comment that no tool reads. Only document fields whose names hide something: an opaque ID behind a human-sounding name, a value mutated outside this code path, a field that doubles as a key seed. A field whose name already says it (`email: str`) needs nothing.

### Typing restraint

Types are a readability tool here, not a compliance target. The gate is the same question: **does a reader understand this faster?** Do not flag:

- A local variable whose type is obvious from the line above
- A file with no hints anywhere. Respect the existing style until the file is modernised on purpose
- Anything outside the diff. Untyped code the diff merely touches is pre-existing; note it, do not retrofit
- A dict that stays inside one short function and never crosses a boundary
- Introducing a validation library to a package that does not already depend on it. Propose that, do not do it
- A datetime string inside one short function that never crosses a boundary. Once it crosses one, "nothing compares it today" is NOT a reason to skip: the next caller re-derives the grammar from a producer's docstring, which is the cost this rung exists to remove. Weigh the parse's real failure modes, not the current absence of arithmetic
- A datetime string that must stay a string at the storage or wire edge. Name the string type instead of parsing it. Confirm the edge really forces it first: a storage layer refusing the date type is usually a conversion site, not a forced format

### Reuse and altitude

Two more angles, distributed across the simplify agents (`simplify-A` takes reuse, `simplify-B` takes altitude):

**Reuse**: flag new code that re-implements something the codebase already has. Grep shared and utility modules before calling it new. Weigh against the duplication line above: a real shared-knowledge duplicate is a finding, a coincidental look-alike is not.

**Altitude**: check each change sits at the right depth, not as a fragile bandaid. Special cases layered on shared infrastructure signal the fix is too shallow. Prefer generalizing the underlying mechanism over adding special cases.

### Applying quality fixes

- **Behavior must not change.** A quality fix that alters behavior is out of scope. Skip it and say so.
- **Verify against the same baseline** the correctness rounds used: the repo's own gate, not a generic triple. Re-run the regression harness and the byte-equal dump: same numbers, identical dump except differences you list.
- **Read every line of a scripted rewrite.** Renames and reshapes over-reach. This is where quality passes cause outages.
- **Commit separately** from correctness rounds, so a revert is surgical.
- **Report what you proposed but did not apply**: single-agent findings and contested sites. That list is the pass's real output as much as the diff is.
- Skip any fix that reaches well outside the diff, and note the skip rather than arguing with it.

### Guard band (the pass checks its own work)

Quality fixes are behavior-preserving by construction. "By construction" is not a verification. Run **one** correctness check scoped to what this pass touched, not another loop.

Why not a loop: the correctness loop iterates because fixes to code that much else rests on cause new bugs, an open-ended cycle. Quality fixes intend no behavior change, so any behavior change they cause lives in the lines they rewrote. Bounded risk, targeted check.

After applying, one agent (or you, inline) re-reads **only the lines this pass changed** and answers one question: **does anything here behave differently?** Not "is it simpler": that was the last pass's job.

Feed it the quality diff, the pre-quality state, and the trades each finding declared. It has one job and no licence to hunt for pre-existing bugs.

- Something behaves differently → **revert that fix**. Do not repair it. A quality fix that needs debugging has already failed its own premise. Report it as proposed-not-applied.
- Nothing differs → done. Report and stop.

**The typing angle carries almost all this risk, and it is not theoretical.** A bag-to-model swap, or a string-to-date parse, changes behavior in ways that read as a refactor: a missing key that returned null now raises; a validating model coerces values or drops extra keys; a bag mutated in place somewhere is now a different object and the mutation is lost; a parse raises on legacy rows whose format differs; a value written straight back to storage or a response body now serialises differently; and the round trip is lossy wherever the stored format is narrower than the date type, so equality checks, cache keys and dedup silently flip.

Treat every bag-to-model swap and every string-to-date parse as **behavior-changing until proven otherwise**. Prove it by finding every construction site and every read site, or do not apply it. Propose it instead. The static-only rungs (a named bag shape, a named string alias) are safe precisely because they are zero runtime change; prefer them when the only goal is naming the shape.

For a datetime parse specifically, proving it means three things: the parse handles every format present in real stored data, not only the format the happy path writes; nothing downstream compares the value against a naive datetime; and no write path or response body carries the value back out unchanged. Cannot show all three, propose it.

Same trap in the simplify angles, smaller: reordering a short-circuit condition changes what gets evaluated; a truthiness check treats zero and empty values differently from a null check; and a lazy iterator handed to a consumer that iterates twice yields nothing the second time.

## Rules that make it work

- **Verify before acting.** Reviewer claims (bot, human, agent) are leads, not facts. Read the code. Where cheap, execute it.
- **Keep the fan-out's context benefit.** Ask hats for findings, not transcripts. A hat that pastes back the files it read defeats the point. Verify by re-reading the specific lines a finding names, not by re-running its whole search.
- **Execute over read.** For shared helpers, write throwaway scripts hitting edge cases. Most real bugs surface from inputs you were NOT targeting.
- **Check the blast radius before changing a value.** A field feeding a log may also be a dict key, a filename, or customer-visible text. Grep consumers before swapping it. A "log-only" change that alters an invoice is worse than the leak.
- **A log line must never raise.** Prefer a lookup with a default over one that raises on a missing key, for anything newly referenced in logging.
- **Watch for fix-induced bugs.** A fix to code that much else rests on frequently introduces a new bug its own test does not catch. Each round, re-attack what the previous round changed.
- **A fix can reintroduce the defect it just removed, one layer out.** Deleting a tautological assertion and replacing it with a call that compares a function against itself does not fix anything: it relocates the same emptiness where it is harder to see. After writing a replacement test, mutate the code it claims to cover and watch it fail. A test that cannot fail is worse than a missing one, because it reads as coverage. Same shape in a guard: a check whose condition no reachable input can violate.
- **Run the repo's actual gate, not a generic triple.** "Tests + compile" is not the check: a green test suite says nothing about a type checker or linter the CI requires. Find what CI enforces (its workflow files, and any per-directory allow-list a ratchet uses), then run exactly that. A branch can pass every test and still be unmergeable, and an untyped value the typing lens would have named is often what the checker catches first. Note also which parts of the tree the gate does NOT cover: an annotation in an ungated directory is documentation, and worth less than one a checker verifies.
- **Test both directions.** Not just "is the bad thing caught" but "does the good thing survive". Over-correction is a real defect, just quieter.
- **Baseline before blaming.** Failing tests may predate the branch. Run the same suite on the base ref in a scratch worktree before calling it a regression.
- **Sweep, don't spot-fix.** A reviewer names 2 instances; find all N. The bug class usually recurs.
- **Bulk edits need a diff review.** After any scripted rewrite, read every changed line. Scripts over-reach.
- **Commit per round**, message saying what that round found.

## Reporting

Per round:
- what each hat found (or that it found nothing)
- what you verified by reading/executing vs. what is still a suspicion
- what you refuted and **why**: the reason is the useful part
- what you fixed, what you deferred and why
- test/compile state vs. baseline, naming any check you skipped

Quality pass:
- what each of the three agents found
- what converged (two agents, one site) and got fixed
- what one agent flagged alone, reported as a proposal, not applied
- contested sites, both proposals stated, left for the user
- guard-band result: whether any quality fix changed behavior, and what you reverted
- typing findings you proposed rather than applied, and why (new dependency, construction sites you could not enumerate)

Before round 1:
- design gate: its four answers, and what you changed or escalated because of them
- regression harness: worse / identical / better, and the input family

Same-area stop (when it fired):
- the area, the assumption the rule made, what the measurement showed, the decision and who made it

Promise twins:
- what each twin found, verified vs. dropped
- twin-only findings per hat: a hat whose twin found what it missed has a charter gap; name the gap
- any refutation the twins reopened, and the outcome

At the end: rounds run, why you stopped (dry, confirmed dry, same-area stop, or cap), the harness numbers on the final head, whether the quality pass ran, what remains open.

Be straight about a hat that produced nothing. "Round 3 dry" is a real result. Do not pad it.

Surface any hat that returned nothing, and say whether it found nothing or never reported. Those are different results. A hat that died mid-round leaves that angle uncovered. Re-run it or cover it yourself before calling the round dry, because an empty return reads as assurance when it is absence.
