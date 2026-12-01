# 0017 Account budget on gross cost, alert recipients out of git

- **Status:** Accepted
- **Date:** 2026-11-30
- **Deciders:** platform engineering

## Context and problem statement

Stack `10-account-roles` creates an AWS Budget so spend can't drift unnoticed ([ADR-0016](0016-cluster-sizing-and-cost.md)
is cost-first). A read-only check of the account on 2026-11-30 found:

- November usage of about **$886** (mostly the Black Belt cluster `rosa-demo1`), fully offset by **credits**: billed $0.
- The account is an AWS Control Tower member, so it **can't activate cost-allocation tags**. Only the organisation's
  management (billing) account can, so tag-filtered budgets and Cost Explorer grouping by our tags don't work yet.
- ROSA's Red Hat fees (cluster and per-vCPU) **don't appear in this account's bill**. They're probably billed through
  the organisation or Red Hat directly (not confirmed), so a budget here covers AWS-side costs only.
- The repository is **public**, so alert email addresses committed to `config/` would be exposed.

## Considered options

1. Account-wide budget on **net** cost (after credits): the original implementation
2. **Account-wide budget on gross cost (before credits and refunds), recipients supplied outside git**
3. Budget filtered by the `project` / `cost-center` tags
4. Recipients via SNS (email, or Slack/Teams via AWS Chatbot)

## Decision outcome

Chosen option: **2**.

| Setting | Value | Why |
|---|---|---|
| Scope | Whole account | Tags can't be activated from this account; also catches untagged and other-team spend |
| Limit | **$1,500/month** | `rosa-demo1` ≈ $1,000 + sandbox AWS-side ≈ $155 + ~25% headroom. Revisit when `platform`/`workloads` are built |
| Cost basis | Gross: `include_credits: false` (credits and refunds excluded) | A net budget reads $0 while credits last and would never alert |
| Alerts | 50 / 80 / 100% of **actual**, 100% **forecast** | The forecast alert warns before the limit is reached |
| Recipients | `TF_VAR_budget_alert_emails` (JSON list, 1-10 addresses), a **shared team mailbox** | No personal data in the repo; a team mailbox survives people moving on |
| Tags | `owner: platform-engineering`, `cost-center: idp-poc` | Team, not a person; placeholder until finance provides a code. Changing tags is in-place, with no rebuild |

### Consequences

- Good: real spend is visible despite credits; nothing personal is committed; alerts reach a stable team address.
- Bad: the budget includes `rosa-demo1`'s spend, so ours is not isolated. Use `make cost-check` and tags for detail.
- Bad: every operator, and later CI, must set `TF_VAR_budget_alert_emails`. `scripts/tf.sh` and `make preflight`
  enforce it.
- Bad: Red Hat ROSA fees are outside this budget; track them where they're billed.

## More information

- Follow-ups: ask the billing/Control Tower owner to activate `project`, `owner` and `cost-center` as cost-allocation
  tags, then add per-project budgets (option 3). Consider SNS + AWS Chatbot (option 4) for chat alerts.
- Pricing: <https://aws.amazon.com/aws-cost-management/aws-budgets/pricing/>
