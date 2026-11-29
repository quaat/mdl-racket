# M4 C2 local task record (2026-11-27)

Implement approved ADR-0061 capability 2: a host-owned checkpoint store and
launcher save/resume at the RDCOM prompt boundary. The game's own RESTORE
remains strict pending #172. GitHub issue creation was attempted through the
connected GitHub tool and rejected: “MCP tool call requires approval, but
approval policy is never.” This local record stands in for the issue.

Base: `98ed6c44899836602dea2e31a9de3d52bebf6c39` (`origin/main` in the
supplied checkout). Branch in isolated clone: `feat/172-host-checkpoint`.
Acceptance: tests first, `make test`, reference validation, persistence review,
and a C2 evidence report. M4 acceptance remains a separate later gate.
