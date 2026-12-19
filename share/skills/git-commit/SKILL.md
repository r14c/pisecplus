---
name: git-commit
description: Format agent git commits with the harness/model co-author trailer that attributes automated contributions — use when committing, amending, or reviewing commits produced in a pi session.
---

# git-commit

Only commit, amend, or push when explicitly asked.

## Harness/model trailer

When the project attributes automated commits, end each commit message with a
co-author trailer naming the harness and the exact model session that produced
it:

```
Co-authored-by: HARNESS_NAME ft. MODEL_NAME <ai+HARNESS_NAME.MODEL_ID@DOMAIN>
```

Use the values from the session's `[System Info]` metadata (injected by the
`inject-context` extension), plus the attribution domain configured by the
operator or repository:

- **HARNESS_NAME** — the harness identifier, e.g. `PiSec+`
- **MODEL_NAME** — the UI model name, e.g. `DeepSeek V4.1 Flash`
- **MODEL_ID** — the model identifier, e.g. `deepseek-flash`
- **DOMAIN** — the attribution email domain the operator or repository names in
  its instructions/config. If none is configured, ask instead of inventing one.

Shape (with a placeholder domain):

```
Co-authored-by: PiSec+ ft. DeepSeek V4.1 Flash <ai+PiSec+.deepseek-flash@example.org>
```

Put a blank line before the trailer so it is distinct from the message body,
and end the commit message with a newline. Keep the values exactly as the
session reports them; never copy a previous commit's trailer or invent a value.

The trailer is an audit trail: each automated contribution is attributable to
the specific model session that produced it. A commit without a trailer is
assumed to have been produced manually by a human. Do not add `Signed-off-by`
or other trailers unless the project asks for them.

If the project has no attribution convention, follow the project's own commit
format instead.

## Verify before you commit

- Run the project's build/tests/checks first, per its instructions. A committed
  tree that doesn't build is a regression shipped on your watch.
- `git commit` takes the whole index, which can include work staged from another
  shell. Read the staged list back before committing, and confirm the result after.
- Use the harness's git tooling for git operations rather than shelling out when
  the environment provides it.
