---
name: project-brain-skill-manager
description: Discover reusable workflow opportunities, stage skill proposals safely, evaluate skill metrics, and roll back ineffective skills.
---

# Self Skill Management Workflow

1. Call `discover_skill_opportunities` to identify repeatable patterns in a project.
2. Stage proposals with `propose_skill_update(..., auto_apply=False)` so they are validated statically and await user approval.
3. Track outcomes with `evaluate_skill(skill_name, success=True|False)`.
4. Roll back regressions safely with `rollback_skill(skill_name)`.
5. Never modify core agent instructions or global rules without explicit user approval.
