# modules/iam - PLACEHOLDER (not implemented)

Reserved for `capabilities.iam` (access grants: which principal may read / write which component of
the environment). The spec will name **components and access levels** (`read`, `write`), never raw
IAM actions; this module will translate them to least-privilege policies. Policy IAM-01 already
denies `"*"` actions on `"*"` resources in any plan.
