# GridCast · How can Resume fail after saving a file?

On Linux, you run `gridcast resume receiver <transfer-id>` for an [Invitation Transfer](https://github.com/GridCastIO/gridcast/blob/86e5b31109fba4a93921ee174c8df166169cf5e5/cmd/gridcast/resume_platform_qualified.go#L1-L36). The standalone CLI asks Host to resume it. Receiver can place a verified `a.txt` at its destination and record delivery in State before selecting a route for the remaining work. Suppose routing fails. Can the caller see the path?

Read down each sequence. Solid arrows show actions and dashed arrows return information. Storage groups the destination and State. The file and its delivery record are distinct.

## Before · A possible path in the December 20 source

Starting at `main` tip `79292d60b924f67f92cc9c57321ede2fe4b5c42a`, the last first-parent commit through 2026-12-20 23:59:59 in `America/New_York` was `86e5b31109fba4a93921ee174c8df166169cf5e5`.

```mermaid
sequenceDiagram
    title December 20, 2026 · Source
    participant C as CLI
    participant H as Host
    participant R as Receiver
    participant S as Storage
    C->>H: Resume
    H->>R: Prepare run
    R->>S: Save a.txt and record delivery
    S-->>R: Recorded
    R->>R: Routing fails
    R-->>H: Error, no run
    H->>S: Inspect preserved items
    H-->>C: Error, details unknown
    C->>C: Warn and fail
```

## Target · What the accepted design requires

The [Receiver program](https://github.com/GridCastIO/gridcast/blob/799989e1ad174c3b2d8e0ff39a115c7adb314ace/docs/adr/2026-12-21-receiver-refactor-program.md#L3-L17) at `799989e1ad174c3b2d8e0ff39a115c7adb314ace` leaves integrated acceptance and production qualification open. Assume an entitled caller and sufficient evidence.

```mermaid
sequenceDiagram
    title Accepted design
    participant C as CLI
    participant H as Host
    participant R as Receiver
    participant S as Storage
    C->>H: Resume
    H->>R: Prepare run
    R->>S: Save a.txt and record delivery
    S-->>R: Recorded
    R->>R: Routing fails
    R-->>H: Facts, error, no run
    H->>H: Match report
    H-->>C: Saved a.txt and error
    C->>C: Show both if allowed
```

Receiver carries the saved path through the error, Host checks that the report belongs to this execution, and the CLI may show both outcomes only while disclosure is authorized.

## Where to check

| Decision | December 20 code | Accepted responsibility |
| --- | --- | --- |
| Can the save precede the failure? | [CLI request](https://github.com/GridCastIO/gridcast/blob/86e5b31109fba4a93921ee174c8df166169cf5e5/cmd/gridcast/resume_receiver.go#L113-L129) reaches [Host](https://github.com/GridCastIO/gridcast/blob/86e5b31109fba4a93921ee174c8df166169cf5e5/host/receiver.go#L330-L342). Receiver [retries local delivery](https://github.com/GridCastIO/gridcast/blob/86e5b31109fba4a93921ee174c8df166169cf5e5/internal/transfer/receiver_retry.go#L847-L869) before [routing can return no run](https://github.com/GridCastIO/gridcast/blob/86e5b31109fba4a93921ee174c8df166169cf5e5/internal/transfer/receiver_retry.go#L163-L204). | [Receiver O2](https://github.com/GridCastIO/gridcast/blob/799989e1ad174c3b2d8e0ff39a115c7adb314ace/docs/adr/2026-12-21-receiver-observations-plan.md#L103-L109) returns established facts alongside the failure after identity checks. |
| Who can report it? | [Host's fallback](https://github.com/GridCastIO/gridcast/blob/86e5b31109fba4a93921ee174c8df166169cf5e5/host/receiver.go#L228-L249) recovers only preservation facts. The CLI [separates those facts from saved paths](https://github.com/GridCastIO/gridcast/blob/86e5b31109fba4a93921ee174c8df166169cf5e5/cmd/gridcast/resume_receiver.go#L360-L375). It [warns about missing details](https://github.com/GridCastIO/gridcast/blob/86e5b31109fba4a93921ee174c8df166169cf5e5/cmd/gridcast/resume_receiver.go#L392-L399) and [has no saved path to print on failure](https://github.com/GridCastIO/gridcast/blob/86e5b31109fba4a93921ee174c8df166169cf5e5/cmd/gridcast/resume_receiver.go#L427-L446). | [Host R19](https://github.com/GridCastIO/gridcast/blob/799989e1ad174c3b2d8e0ff39a115c7adb314ace/docs/adr/2026-12-21-receiver-reporting-plan.md#L247-L253) matches the observations and [checks coverage](https://github.com/GridCastIO/gridcast/blob/799989e1ad174c3b2d8e0ff39a115c7adb314ace/docs/adr/2026-12-21-receiver-reporting-plan.md#L131-L137). [Command R3](https://github.com/GridCastIO/gridcast/blob/799989e1ad174c3b2d8e0ff39a115c7adb314ace/docs/adr/2026-12-21-receiver-reporting-plan.md#L115-L121) withholds protected details if authorization lapses. |

**What the tests establish.** The [baseline Host test](https://github.com/GridCastIO/gridcast/blob/86e5b31109fba4a93921ee174c8df166169cf5e5/host/receiver_invocation_test.go#L840-L871) checks cancellation with a file on disk and unknown details. The [routing refusal test](https://github.com/GridCastIO/gridcast/blob/7c9e6e7d0794e3bbc633a834285fc694513b6ff5/internal/transfer/receiver_observations_internal_test.go#L107-L159) belongs to a later commit, `7c9e6e7d0794e3bbc633a834285fc694513b6ff5`. It checks the saved bytes, reopened row and returned facts. At that same commit [Host discards the observations](https://github.com/GridCastIO/gridcast/blob/7c9e6e7d0794e3bbc633a834285fc694513b6ff5/host/receiver.go#L342-L345). Neither test establishes that the CLI shipped the target report.

**Next explicit Resume.** The December 20 code already [records delivery and the path](https://github.com/GridCastIO/gridcast/blob/86e5b31109fba4a93921ee174c8df166169cf5e5/internal/transferstate/receiver_delivery.go#L287-L293). With that record intact, `a.txt` [no longer needs delivery](https://github.com/GridCastIO/gridcast/blob/86e5b31109fba4a93921ee174c8df166169cf5e5/internal/transferstate/receiver.go#L287-L295). The [local pass](https://github.com/GridCastIO/gridcast/blob/86e5b31109fba4a93921ee174c8df166169cf5e5/internal/transfer/delivery.go#L27-L34) excludes it and the [publication queue](https://github.com/GridCastIO/gridcast/blob/86e5b31109fba4a93921ee174c8df166169cf5e5/internal/transfer/receiver_publication_worker.go#L364-L375) skips [delivered rows](https://github.com/GridCastIO/gridcast/blob/86e5b31109fba4a93921ee174c8df166169cf5e5/internal/transferstate/receiver_eligibility.go#L74-L77). The routing error does not undo the save.

**Additional design guarantees.** During expiry or Forget, [State retains authoritative delivery evidence alongside the failure](https://github.com/GridCastIO/gridcast/blob/799989e1ad174c3b2d8e0ff39a115c7adb314ace/docs/adr/2026-12-21-receiver-lifecycle-plan.md#L300-L304). [Receiver must finish or transfer outstanding duties before automatic retry](https://github.com/GridCastIO/gridcast/blob/799989e1ad174c3b2d8e0ff39a115c7adb314ace/docs/adr/2026-12-21-receiver-recovery-plan.md#L82-L86). In the [two-file recovery case](https://github.com/GridCastIO/gridcast/blob/799989e1ad174c3b2d8e0ff39a115c7adb314ace/docs/adr/2026-12-21-receiver-lifecycle-plan.md#L512-L516), Receiver must exclude a second save of the first file even while confirmation is pending. It must recheck the second file before saving it. Saving one file proves neither completion of the Transfer nor peer acknowledgement.
