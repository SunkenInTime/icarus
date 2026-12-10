# Convex cost budgets

Runs modelled cloud flows on a local open-source Convex backend and checks
what the server would bill against `budgets.json`. CI runs it as the `cost`
lane. Flows are defined in `run.mjs` and `lib/sessions.mjs`. They measure what
the server charges for a given sequence of calls; how many calls the Dart code
makes is guarded by Dart tests instead (`test/library_store/cloud_sender_calls_out_cases.dart`).
convex-test can't stand in here: it has no live queries and doesn't count
reads as the backend bills them.

## What the numbers are on the bill

Convex bills function calls, database I/O, action compute, storage and
egress.

- **Function calls** include cached query answers: the backend logs and bills
  each as a call.
- **Database I/O** is `databaseReadBytes` and `databaseWriteBytes` from each
  execution's `usageStats`. A cached answer reads nothing.
- **Action compute** is barely touched (one scheduled action) and has no
  budget, since run time follows the machine.
- **Storage and egress** are not measured.
- **Bytes sent and returned** are not billed and not wire bytes; they are the
  JSON of arguments and returned values, shown for what a user on a slow
  connection waits for.

## Why the run does what it does

- **Crons are left out of the deploy.** The fold-content-changes job runs on
  the backend's own clock and makes content-version reads vary by a few
  hundred bytes per run. The run folds seed changes itself instead, so
  numbers repeat to the byte.
- **150 ms quiet wait before each marker.** The backend can answer a live
  query over the websocket a moment before it logs that execution, while the
  HTTP marker logs as it answers. Without waiting until no entry has arrived
  for 150 ms, live queries leaked across window edges
  ([#825](https://github.com/SunkenInTime/icarus/issues/825)).

## When a budget fails

Read the per-function table above the message for the function that grew.
Run `--update` only when the extra cost is what the change is for, and say in
the PR why the flow costs more. Budgets carry a quarter headroom for bytes
and a fifth (at least two) for call counts. Write conflicts, single re-runs
and the everyday flows' query re-runs get none: those counts are exact.

**Wire count against backend count.** Query re-runs are counted on the
websocket (`lib/wire.mjs`), because under load the backend re-evaluates live
queries whose rows haven't changed and never sends them. The backend's own
count is printed under each wire count but not budgeted. If the backend count
is over by a few on a slow run and bytes read and function calls are within
budget, leave it. If bytes read or function calls moved too, a write of ours
is likely re-running queries; read the per-function table. The wire counter
fails a flow when it misreads messages, because a counter that no longer
understands them would count nothing and pass every budget.

The numbers belong to `BACKEND_RELEASE` in `lib/backend.mjs`; moving it means
checking them again. On 2026-11-08 a run against a Convex cloud dev
deployment matched the local backend exactly.
