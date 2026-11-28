#!/usr/bin/env bash
# Structural verification for orchestration-dispatch.yml after Slice 9 changes.
# Validates that:
# 1. repository_dispatch trigger is present with correct event type
# 2. workflow_dispatch trigger is still present (regression check)
# 3. No remaining inputs.* references outside the normalize step
# 4. No remaining github.actor references outside the normalize step
# 5. Normalize step outputs are used by downstream steps
set -euo pipefail

WORKFLOW=".github/workflows/orchestration-dispatch.yml"
FOLLOW_UP_ACTION=".github/actions/capture-follow-ups/action.yml"
CLOSEOUT_ACTION=".github/actions/scaffold-closeout/action.yml"
DISPATCH_ACTION=".github/actions/dispatch-orchestration/action.yml"
DESIGN_STAGE_WORKFLOW=".github/workflows/run-design-stage.yml"
PLAN_STAGE_WORKFLOW=".github/workflows/run-plan-stage.yml"
AGENT_REVIEW_STAGE_WORKFLOW=".github/workflows/run-agent-review-stage.yml"
cd "$(git rev-parse --show-toplevel)"

PASS=0
FAIL=0

check() {
  local label="$1" result="$2"
  if [ "$result" = "pass" ]; then
    PASS=$((PASS + 1))
    echo "  ✓ $label"
  else
    FAIL=$((FAIL + 1))
    echo "  ✗ $label"
  fi
}

echo "=== Workflow Structure Tests ==="

echo ""
echo "1. Workflow parses as YAML"

if python3 - <<'PY' >/dev/null 2>&1
import pathlib, sys, yaml

workflows = {
    p.as_posix(): yaml.safe_load(p.read_text())
    for p in sorted(pathlib.Path(".github/workflows").glob("*.yml"))
}
for path, data in workflows.items():
    on_block = data.get(True) or data.get("on") or {}
    if isinstance(on_block, dict) and "workflow_call" in on_block:
        secrets = (on_block["workflow_call"] or {}).get("secrets") or {}
        for name in secrets:
            if name.lower().startswith("github_"):
                sys.exit(f"{path}: reserved workflow_call secret {name!r}")
    for job in (data.get("jobs") or {}).values():
        uses = job.get("uses") if isinstance(job, dict) else None
        if isinstance(uses, str) and uses.startswith("./.github/workflows/"):
            callee = workflows[uses[2:]]
            callee_on = callee.get(True) or callee.get("on") or {}
            declared = set(((callee_on.get("workflow_call") or {}).get("secrets") or {}).keys())
            passed = job.get("secrets")
            if isinstance(passed, dict) and not set(passed.keys()).issubset(declared):
                sys.exit(f"{path}: passes undeclared secrets to {uses}")
PY
then
  check "workflow YAML parses and reusable secrets are valid" "pass"
else
  check "workflow YAML parses and reusable secrets are valid" "fail"
fi

echo ""
echo "2. Trigger configuration"

if grep -q 'repository_dispatch:' "$WORKFLOW"; then
  check "repository_dispatch trigger present" "pass"
else
  check "repository_dispatch trigger present" "fail"
fi

if grep -q 'types: \[orchestration-start\]' "$WORKFLOW"; then
  check "orchestration-start event type configured" "pass"
else
  check "orchestration-start event type configured" "fail"
fi

if grep -q 'workflow_dispatch:' "$WORKFLOW"; then
  check "workflow_dispatch trigger still present (regression)" "pass"
else
  check "workflow_dispatch trigger still present (regression)" "fail"
fi

echo ""
echo "3. Normalize step present"

if grep -q 'id: normalize' "$WORKFLOW"; then
  check "normalize step exists with id" "pass"
else
  check "normalize step exists with id" "fail"
fi

if grep -q 'steps.normalize.outputs.issue_number' "$WORKFLOW"; then
  check "downstream steps reference normalize.outputs.issue_number" "pass"
else
  check "downstream steps reference normalize.outputs.issue_number" "fail"
fi

if grep -q 'steps.normalize.outputs.requested_stage' "$WORKFLOW"; then
  check "downstream steps reference normalize.outputs.requested_stage" "pass"
else
  check "downstream steps reference normalize.outputs.requested_stage" "fail"
fi

if grep -q 'steps.normalize.outputs.actor' "$WORKFLOW"; then
  check "downstream steps reference normalize.outputs.actor" "pass"
else
  check "downstream steps reference normalize.outputs.actor" "fail"
fi

if grep -q 'steps.normalize.outputs.project_item_id' "$WORKFLOW"; then
  check "downstream steps reference normalize.outputs.project_item_id" "pass"
else
  check "downstream steps reference normalize.outputs.project_item_id" "fail"
fi

echo ""
echo "4. No stale inputs.* references outside normalize step and run-name"

# Count inputs.* references — should only be inside the normalize step
# (lines with WD_ prefix env vars) or the top-level workflow_dispatch run-name.
stale_input_refs=$(grep -n 'inputs\.' "$WORKFLOW" | grep -v 'WD_ISSUE_NUMBER.*inputs\.' | grep -v 'WD_REQUESTED_STAGE.*inputs\.' | grep -v 'github\.event\.inputs\.' | grep -v 'description:' | grep -v 'type:' | grep -v 'required:' | grep -v 'options:' || true)
if [ -z "$stale_input_refs" ]; then
  check "no stale inputs.* references in downstream steps" "pass"
else
  check "no stale inputs.* references in downstream steps" "fail"
  echo "    Found stale references:"
  echo "$stale_input_refs" | sed 's/^/      /'
fi

echo ""
echo "5. No stale github.actor references outside normalize step"

stale_actor_refs=$(grep -n 'github\.actor' "$WORKFLOW" | grep -v 'WD_ACTOR.*github\.actor' || true)
if [ -z "$stale_actor_refs" ]; then
  check "no stale github.actor references in downstream steps" "pass"
else
  check "no stale github.actor references in downstream steps" "fail"
  echo "    Found stale references:"
  echo "$stale_actor_refs" | sed 's/^/      /'
fi

echo ""
echo "6. Run key generation handles both trigger paths"

if grep -q 'TRIGGER.*steps.normalize.outputs.trigger' "$WORKFLOW"; then
  check "run-key step receives trigger from normalize" "pass"
else
  check "run-key step receives trigger from normalize" "fail"
fi

if grep -q 'client_payload.run_key' "$WORKFLOW"; then
  check "run-key step can access gateway-provided run_key" "pass"
else
  check "run-key step can access gateway-provided run_key" "fail"
fi

echo ""
echo "7. Payload validation in normalize step"

if grep -q 'repository_dispatch payload validation failed' "$WORKFLOW"; then
  check "validation error message present" "pass"
else
  check "validation error message present" "fail"
fi

if grep -q 'issue_number must be a positive integer' "$WORKFLOW"; then
  check "issue_number type validation present" "pass"
else
  check "issue_number type validation present" "fail"
fi

if grep -q 'unknown requested_stage' "$WORKFLOW"; then
  check "stage validation present" "pass"
else
  check "stage validation present" "fail"
fi

if grep -q 'run_key does not match canonical format' "$WORKFLOW"; then
  check "run_key format validation present" "pass"
else
  check "run_key format validation present" "fail"
fi

if grep -q 'project_item_id=' "$WORKFLOW"; then
  check "project_item_id normalization present" "pass"
else
  check "project_item_id normalization present" "fail"
fi

echo ""
echo "8. Automatic handoff configuration"

if grep -q 'Resolve next stage' "$WORKFLOW"; then
  check "next-stage resolution step present" "pass"
else
  check "next-stage resolution step present" "fail"
fi

if grep -q 'uses: \./\.github/actions/dispatch-orchestration' "$WORKFLOW" && \
   grep -q 'repos/${GITHUB_REPOSITORY}/dispatches' "$DISPATCH_ACTION"; then
  check "next-stage repository_dispatch present" "pass"
else
  check "next-stage repository_dispatch present" "fail"
fi

if grep -q 'resolve_orchestration_stage.py resolve' "$WORKFLOW" && \
   grep -q '"kickoff"' config/orchestration-stage-map.json && \
   grep -q '"next_stage": "clarification"' config/orchestration-stage-map.json && \
   grep -q '"next_stage": "agent-review"' config/orchestration-stage-map.json && \
   grep -q '"auto-approve"' config/orchestration-stage-map.json && \
   grep -q '"next_stage": "follow-up-capture"' config/orchestration-stage-map.json; then
  check "stage handoff map includes key transitions" "pass"
else
  check "stage handoff map includes key transitions" "fail"
fi

if grep -Fq 'client_payload[project_item_id]' "$DISPATCH_ACTION"; then
  check "handoff preserves project_item_id in repository_dispatch" "pass"
else
  check "handoff preserves project_item_id in repository_dispatch" "fail"
fi

if grep -Fq 'client_payload[feedback_source]' "$DISPATCH_ACTION"; then
  check "feedback source is preserved for agent loops" "pass"
else
  check "feedback source is preserved for agent loops" "fail"
fi

if grep -Fq '<!-- gpa:checkpoint ' "$WORKFLOW"; then
  check "structured checkpoint comments are emitted" "pass"
else
  check "structured checkpoint comments are emitted" "fail"
fi

if grep -Fq '<!-- gpa:checkpoint-v1 ' "$WORKFLOW"; then
  check "canonical checkpoint-v1 comments are emitted" "pass"
else
  check "canonical checkpoint-v1 comments are emitted" "fail"
fi

if grep -Fq 'gpa:artifact-payload:' "$AGENT_REVIEW_STAGE_WORKFLOW"; then
  check "agent-review artifact payload marker is parsed" "pass"
else
  check "agent-review artifact payload marker is parsed" "fail"
fi

if grep -Fq 'stage:"plan-review"' "$PLAN_STAGE_WORKFLOW" && grep -Fq '<!-- gpa:artifact-payload:${artifact_payload} -->' "$PLAN_STAGE_WORKFLOW"; then
  check "plan review emits canonical artifact payload" "pass"
else
  check "plan review emits canonical artifact payload" "fail"
fi

if grep -Fq 'stage:"follow-up-capture"' "$FOLLOW_UP_ACTION" && \
   grep -Fq 'render_orchestration_comment.py followup-complete' "$FOLLOW_UP_ACTION" && \
   grep -Fq '<!-- gpa:artifact-payload:{e("ARTIFACT_PAYLOAD")} -->' scripts/render_orchestration_comment.py; then
  check "follow-up capture emits canonical artifact payload" "pass"
else
  check "follow-up capture emits canonical artifact payload" "fail"
fi

if grep -Fq 'stage:"closeout"' "$CLOSEOUT_ACTION" && \
   grep -Fq 'render_orchestration_comment.py closeout-scaffold-created' "$CLOSEOUT_ACTION" && \
   grep -Fq '<!-- gpa:artifact-payload:{e("ARTIFACT_PAYLOAD")} -->' scripts/render_orchestration_comment.py; then
  check "closeout scaffold emits canonical artifact payload" "pass"
else
  check "closeout scaffold emits canonical artifact payload" "fail"
fi

if grep -q 'REVIEW_NEXT_STAGE: .*needs.stage_agent_review.outputs.next_stage' "$WORKFLOW" && \
   grep -q 'Missing canonical review next-stage; falling back to disposition mapping' "$WORKFLOW"; then
  check "handoff resolves next stage from canonical review payload with fallback" "pass"
else
  check "handoff resolves next stage from canonical review payload with fallback" "fail"
fi

if [ ! -f .github/workflows/operator-review-intake.yml ]; then
  check "operator review intake workflow retired" "pass"
else
  check "operator review intake workflow retired" "fail"
fi

echo ""
echo "9. Project status synchronization"

if grep -q 'python3 scripts/sync_project_status.py' "$WORKFLOW" && \
   grep -q 'updateProjectV2ItemFieldValue' scripts/sync_project_status.py; then
  check "project status mutation present" "pass"
else
  check "project status mutation present" "fail"
fi

if grep -q 'target_status=' "$WORKFLOW" && grep -q 'Project Status target' scripts/render_orchestration_summary.sh; then
  check "project status target mapping and summary present" "pass"
else
  check "project status target mapping and summary present" "fail"
fi

echo ""
echo "10. Agent-backed authoring stages"

if grep -q 'uses: \./\.github/workflows/run-design-stage.yml' "$WORKFLOW" && \
   grep -q 'Codex author design proposal' "$DESIGN_STAGE_WORKFLOW" && \
   grep -q 'openai/codex-action@v1' "$DESIGN_STAGE_WORKFLOW"; then
  check "codex design author step present" "pass"
else
  check "codex design author step present" "fail"
fi

if grep -q 'Publish Claude design review comment (pre-gate)' "$DESIGN_STAGE_WORKFLOW" && \
   grep -q 'anthropics/claude-code-action@v1' "$DESIGN_STAGE_WORKFLOW"; then
  check "claude design review step present" "pass"
else
  check "claude design review step present" "fail"
fi

if grep -q 'uses: \./\.github/workflows/run-plan-stage.yml' "$WORKFLOW" && \
   grep -q 'Codex author implementation plan' "$PLAN_STAGE_WORKFLOW"; then
  check "codex plan author step present" "pass"
else
  check "codex plan author step present" "fail"
fi

if grep -q 'Publish implementation plan review comment (pre-gate)' "$PLAN_STAGE_WORKFLOW"; then
  check "implementation plan review step present" "pass"
else
  check "implementation plan review step present" "fail"
fi

if grep -q 'Validate stage agent credentials' "$DESIGN_STAGE_WORKFLOW" && \
   grep -q 'Validate stage agent credentials' "$PLAN_STAGE_WORKFLOW"; then
  check "stage agent credential validation present" "pass"
else
  check "stage agent credential validation present" "fail"
fi

echo ""
echo "11. Job summary includes trigger source"

if grep -q 'TRIGGER.*steps.normalize.outputs.trigger' "$WORKFLOW" && grep -q 'Trigger' scripts/render_orchestration_summary.sh; then
  check "job summary includes trigger field" "pass"
else
  check "job summary includes trigger field" "fail"
fi

echo ""
echo "=== Results ==="
echo "Passed: $PASS"
echo "Failed: $FAIL"
echo "Total:  $((PASS + FAIL))"

if [ $FAIL -gt 0 ]; then
  exit 1
fi

echo ""
echo "All structure checks passed."
