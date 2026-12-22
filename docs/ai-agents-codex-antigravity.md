# Codex and Antigravity in AI Agents

## Scope

The AI Agents widget covers Codex CLI, Codex desktop, and Google Antigravity App, IDE, and CLI. Each active conversation is one Session, including when several conversations share one desktop process. Views of the same conversation are deduplicated only when their identities match confidently.

Each Session shows its project, state, elapsed time, and a tap target. Tapping opens the exact conversation when a supported target exists; otherwise it activates the owning app. Quotas come from two places: what each tool leaves on disk, and Quota checks, which run the tool's own program for a moment (`claude` with a `get_usage` control request, `codex app-server` with `account/rateLimits/read`, `agy usage --json`) every 5 minutes while the widget is on screen. The program signs in and contacts its provider itself; EdgeDeck sends no prompt and reads no credential. An answer outranks a disk reading for 15 minutes, since an idle session can rewrite its file with old numbers. When checks fail, the Last reading stays visible: it reads as unused once its reset time has passed, and is dimmed with its age when more than an hour old (Stale). Codex's Quota needs no Connect; Disconnecting Codex hides its row. Antigravity's shows while it is connected, and families other than Gemini only once used.

## State and lifetime

Busy means the agent is working; Idle means it waits for a new prompt. Needs you requires a reliable pending user decision. Only Needs you raises a Toast. In particular, a pre-tool event alone is not a permission request.

A desktop Session appears once activity begins and remains visible until a reliable end event or app closure. If neither signal exists, five minutes without an agent event expires the Session. A CLI Session ends when its owning process ends. A conversation retained only as history is not a live Session.

## Connect

Connect installs EdgeDeck hooks only where needed for live state. It preserves other hooks and settings. Disconnect removes only EdgeDeck's additions. An incompatible existing configuration is reported rather than overwritten. Both actions must be reversible and profile aware where the tool supports multiple configurations.

## Implementation notes

Codex documents lifecycle and permission hooks, including `PermissionRequest`; its local rollout files provide conversation metadata. Antigravity documents `SessionStart`, `PreToolUse`, `PostToolUse`, `PreInvocation`, `PostInvocation`, and `Stop`, with conversation IDs and workspace paths. It does not document a dedicated permission-request event, so the Antigravity adapter must not infer Needs you from a tool hook. Antigravity's App, IDE, and CLI have separate data directories. Hook adapters must store only the metadata needed for live Sessions and must not forward transcript content.

References: [Codex hooks](https://developers.openai.com/de-DE/docs/hooks), [Antigravity hooks](https://antigravity.google/docs/hooks).
