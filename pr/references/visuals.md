# PR Summary Visuals

Load this reference when a visual makes `## Summary` clearer than prose. Pick the smallest combination of views that tells the story in the order easiest for a reviewer to follow, and omit every view that does not apply.

## Choosing between `diff` and complete blocks

- Use a `diff` block when changing an existing shape and surrounding context already exists.
- Show the complete target shape (in a language-specific or `text` block) when most of it is new, when diff notation hides ownership or order, or when a copyable target shape is clearer.

## Views

### Logic or algorithm (pseudocode)

```text
on(save)
  if content is unchanged
    return cached result
  write new content
  return fresh result
```

```diff
 on(save)
-  write content
+  if content is unchanged
+    return cached result
+  write new content
+  invalidate cache
```

### Runtime control flow (call tree)

```diff
 submitForm
   createSession
     persistPrompt
+    expandSkillMention
     launchAgent
-  navigateToSession
+  navigateToSession
+    subscribeToEvents
```

### UI structure (component tree)

Include state, hooks, and package boundaries that matter:

```diff
 <SessionPage> (apps/example/src/routes/session.tsx)
   useSessionEvents()
   <SessionToolbar>
+    <RunSkillButton /> (packages/ui)
   <SessionTimeline>
+    <SkillResultCard />
```

### File responsibility or layout refactor (shallow file tree)

```diff
 src/
 ├── commands/
+│   └── show-me.ts       # expands the slash command
 ├── sessions/
-└── transport.ts
+└── transport/
+    ├── client.ts
+    └── stream.ts
```

### Data structures, SQL schemas, or endpoint contracts

```diff
-POST /v1/sessions { prompt: string }
+POST /v1/sessions { prompt: string, skill?: string }
```

### Component interaction or data flow (Mermaid)

```mermaid
sequenceDiagram
    participant User
    participant UI
    participant Daemon
    User->>UI: choose command
    UI->>Daemon: send expanded prompt
    Daemon-->>UI: stream result
```

## Placement

Place each visual beside the short sentence it supports. Keep only the calls, files, fields, states, and boundaries needed to explain the change. Most PRs need zero, one, or two views; rarely more.
